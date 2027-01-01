# 平台：macOS，Apple 芯片（M1 及以后）。由 install.sh 按 --platform 加载，不能单独运行。
# 支持新系统时照着新增一个同类文件，实现这些函数：
#   platform_check、platform_base、platform_check_python、platform_install_codex、platform_cleanup、has_profile、
#   clash_installed、clash_install、clash_ready、clash_verify、clash_update_package；并设置 PKG_BIN、CLASH_REASON、CLASH_PLANNED。

# shellcheck disable=SC1111  # 提示里的中文引号是有意的
PKG_BIN="${AI_TOOLKIT_PKG_BIN:-/opt/homebrew/bin}"   # 包管理器放命令的目录；环境变量只给测试用

platform_check() {
  [ "$(uname -s)" = Darwin ] && [ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" = 1 ] ||
    die '这台电脑不是 Apple 芯片的 Mac，平台 macos-arm64 不适用' 3
  if [ "$(id -u)" = 0 ]; then die '不要用 sudo 或 root 运行，请用平时登录的用户' 3; fi
  # 只检查、只下载离线包、只开补全都不需要管理员权限
  if [ "$CHECK_ONLY$UPDATE_PACKAGE$SETUP_COMPLETION" = 000 ] && [[ " $(id -Gn) " != *' admin '* ]]; then
    die '当前用户不是管理员，装不了应用和后台服务' 3
  fi
  # 账号刚设为管理员时，之前打开的终端仍没有管理员权限，查账号查不出来，只能实际写一次
  if [ "$CHECK_ONLY$UPDATE_PACKAGE$SETUP_COMPLETION$DRY_RUN" = 0000 ]; then
    local probe; probe="$(dirname "$APP")/.ai-toolkit-probe.$$"
    if ! mkdir "$probe" 2>/dev/null; then
      die "当前终端不能往“应用程序”里写。账号如果是刚设为管理员的，请按 Command+Q 完全退出终端，重新打开后再运行" 3
    fi
    rmdir "$probe"
  fi
}

# 系统询问密码和以管理员身份运行都用系统自带的程序：PATH 里用户目录排在最前，同名命令会被优先使用
as_root() { /usr/bin/sudo "$@"; }

BREW_REPO=Homebrew/brew
BREW_TEAM=927JGANW46                    # Homebrew 官方安装包的苹果开发者编号（7.0.25 实测）；是个人证书，将来可能换人
BREW_USER_FILE=/var/tmp/.homebrew_pkg_user.plist
CLT_DIR=/Library/Developer/CommandLineTools
CLT_FLAG=/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress
CLT_FLAG_MADE=0

# 用官方安装包装 Homebrew。不用官方脚本：它用 git 下载，看不到进度，断了要从头来
install_brew() {
  local os console ver='' url='' sha='' out team
  os=$(sw_vers -productVersion)
  version_ge "$os" 15 || die "Homebrew 需要 macOS 15 以上，这台电脑是 ${os}。请先在“系统设置 → 通用 → 软件更新”里升级，再重新运行" 3
  # 官方安装包装给登录桌面的用户，不是运行命令的用户；两者不同（如远程登录）时会装到别人名下
  console=$(stat -f %Su /dev/console)
  if [ "$console" != "$(id -un)" ] || [ -e "$BREW_USER_FILE" ]; then
    die "Homebrew 会装给登录桌面的用户（${console}$([ ! -e "$BREW_USER_FILE" ] || echo "，且 ${BREW_USER_FILE} 另有指定")），不是当前用户。请在这台电脑的桌面上打开终端运行" 3
  fi
  read -r ver url sha <<EOT
$(release_asset "$BREW_REPO" latest '^Homebrew\.pkg$')
EOT
  if [ -z "$url" ]; then
    ver=$(latest_version "$BREW_REPO")
    if [ -z "$ver" ]; then die '查不到 Homebrew 的最新版本。请确认能打开 github.com 后重新运行'; fi
    url="https://github.com/$BREW_REPO/releases/download/$ver/Homebrew.pkg"
  fi
  download "$url" '' "$sha"
  # 校验值一致说明就是官方发布的那个文件，编号变了只提醒；没有校验值时只能靠编号认人
  if ! out=$(trap - ERR; pkgutil --check-signature "$DL_FILE" 2>&1) || ! grep -q 'Notarization: trusted' <<<"$out"; then
    drop_download; die 'Homebrew 安装包没有通过苹果的签名和公证核对，没有安装'
  fi
  team=$(sed -nE 's/^ *1\. Developer ID Installer: .*\(([A-Z0-9]+)\)$/\1/p' <<<"$out")
  if [ "$team" != "$BREW_TEAM" ]; then
    if [ -z "$sha" ]; then drop_download; die "Homebrew 安装包的签名人不是已知的官方编号（${team:-未知}），又取不到官方校验值，没有安装。请稍后重试"; fi
    warn "Homebrew 安装包换了签名人（${team:-未知}），校验值与官方一致，继续安装"
  fi
  pass 'Homebrew 安装包签名有效，已通过苹果公证'
  say "正在安装 Homebrew ${ver}，可能要几分钟，请按提示输入开机密码"
  as_root /usr/sbin/installer -pkg "$DL_FILE" -target / || die 'Homebrew 没有装上，原因见上面的输出'
  drop_download
}

clt_ready() { xcode-select -p >/dev/null 2>&1 && [ -x "$CLT_DIR/usr/bin/python3" ]; }

# 装命令行工具：先用系统更新（它不显示百分比，所以每分钟报一次用时），不行再弹系统的安装窗口并原地等
install_clt() {
  local label i=0
  say '向苹果查询命令行工具，约 1 分钟'
  # 有这个文件，系统更新的列表里才会出现命令行工具
  CLT_FLAG_MADE=1; touch "$CLT_FLAG"
  label=$({ softwareupdate -l 2>/dev/null || true; } | sed -nE 's/^.*Label: (Command Line Tools.*)$/\1/p' | sort -V | tail -1)
  if [ -n "$label" ]; then
    say "安装 ${label}，要下载几百 MB，请按提示输入开机密码"
    if watch_slow 命令行工具 - 2 0 as_root /usr/sbin/softwareupdate -i "$label" && [ -d "$CLT_DIR" ]; then
      as_root /usr/bin/xcode-select --switch "$CLT_DIR" || true
    fi
  fi
  clear_clt_flag
  if clt_ready; then return 0; fi
  if [ ! -t 0 ]; then die '命令行工具没有装上。请运行 xcode-select --install，装完后重新运行本脚本'; fi
  xcode-select --install || true
  say '请在弹出的窗口里点“安装”。装完会自动继续，不用重新运行；想中止请按 Control+C'
  while ! clt_ready; do
    i=$((i + 1))
    if [ "$i" -gt 720 ]; then die '等了 1 小时命令行工具仍没有装好，请装完后重新运行'; fi
    if [ $((i % 12)) = 0 ]; then say "[进度] 等命令行工具装完，已 $((i / 12)) 分钟"; fi
    sleep "$CLT_SLEEP"
  done
}
CLT_SLEEP=5
clear_clt_flag() { if [ "$CLT_FLAG_MADE" = 1 ]; then rm -f "$CLT_FLAG"; CLT_FLAG_MADE=0; fi; }

platform_base() {
  local fresh=0
  step '安装 Homebrew 和命令行工具'
  if [ -x "$PKG_BIN/brew" ]; then
    skip 'Homebrew 已安装'
  elif todo '安装 Homebrew（要输入开机密码）'; then
    install_brew
    [ -x "$PKG_BIN/brew" ] || die 'Homebrew 没有装上'
    # 刚装的就是最新版；不关掉的话，第一次 brew install 会先做一次看不到进度的更新
    fresh=1
    ok 'Homebrew 已安装'
  fi
  # 放在 Homebrew 之后：先有命令行工具的话，Homebrew 安装包会用 git 联网取一遍更新，没有进度也停不下来。
  # 守护用系统的 /usr/bin/python3 运行，没有命令行工具它就起不来。
  if xcode-select -p >/dev/null 2>&1; then
    skip '命令行工具已安装'
  elif todo '安装命令行工具'; then
    install_clt
    ok '命令行工具已安装'
  fi

  step '安装 pipx'
  if real_cmd pipx >/dev/null; then
    skip 'pipx 已安装'
  elif todo 'brew install pipx'; then
    if [ "$fresh" = 1 ]; then HOMEBREW_NO_AUTO_UPDATE=1 brew_install pipx pipx; else brew_install pipx pipx; fi
    ok 'pipx 已安装'
  fi
}

# 参数：显示名、传给 brew install 的参数……
brew_install() {
  local label="$1"; shift
  watch_slow "$label" "$("$PKG_BIN/brew" --cache)/downloads" 0 60 "$PKG_BIN/brew" install "$@"
}

platform_install_codex() { brew_install Codex --cask codex; }

# pipx 用的 Python 能不能正常工作。系统版本低于 Homebrew 编译它时所用的版本，会缺系统库里的函数，
# pip 一启动就崩，报错看不出原因，所以装之前先试。
platform_check_python() {
  local py
  py=$(pipx environment --value PIPX_DEFAULT_PYTHON 2>/dev/null || true)
  if [ ! -x "$py" ]; then py=$(head -1 "$(real_cmd pipx)" | sed -E 's/^#! *//; s/ .*$//'); fi
  # 首行也可能是 env 或 sh，那就看不出用的是哪个 Python，不判断
  case "$(basename "$py")" in python*) ;; *) return 0 ;; esac
  if [ -x "$py" ] && ! "$py" -c 'import pyexpat' >/dev/null 2>&1; then
    die "这台电脑的系统（macOS $(sw_vers -productVersion)）太旧，新版 Python 在上面不能正常运行。请先在“系统设置 → 通用 → 软件更新”里升级系统，再重新运行，会接着装"
  fi
}

# ---------------- Clash Verge Rev ----------------

APP="${CLASH_APP_PATH:-/Applications/Clash Verge.app}"   # 环境变量只给测试用
DATA="$HOME/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev"
STATE="$HOME/.config/ai-toolkit"
IMPORT_MARK="$STATE/imported.sha256"
REPO=clash-verge-rev/clash-verge-rev
TEAM=JPH3Z7PPBB                         # 官方发布者的苹果开发者编号，用来确认安装包没被换过
SVC=io.github.clash-verge-rev.clash-verge-rev.service
SVC_BIN="/Library/PrivilegedHelperTools/$SVC.bundle/Contents/MacOS/clash-verge-service"
SOCK="${AGENT_NET_GUARD_SOCK:-/var/run/clash-verge-service/users/$(id -u)/verge-mihomo.sock}"
CLASH_TMP=''; CLASH_MNT=''; SIGN_ERR=''; CLASH_REASON=''; CLASH_PLANNED=0

platform_cleanup() {
  clear_clt_flag
  if [ -n "$CLASH_MNT" ]; then hdiutil detach "$CLASH_MNT" -quiet >/dev/null 2>&1 || true; CLASH_MNT=''; fi
  if [ -n "$CLASH_TMP" ]; then rm -rf "$CLASH_TMP"; CLASH_TMP=''; fi
}

app_running() { pgrep -xq clash-verge; }
quit_app() {
  app_running || return 0
  say '[执行] 退出正在运行的 Clash Verge（会短暂断网）'
  osascript -e 'quit app id "io.github.clash-verge-rev.clash-verge-rev"' >/dev/null 2>&1 || true
  local i=0
  while app_running; do
    i=$((i + 1)); if [ "$i" -gt 20 ]; then die '20 秒内没有退出，请手动退出 Clash Verge 后重跑'; fi
    sleep 1
  done
}

app_version() { defaults read "$1/Contents/Info" CFBundleShortVersionString 2>/dev/null || true; }

# 确认是官方签名、内容完整。不通过时系统给的原因放在 SIGN_ERR。
# 先把输出收进变量再判断：严格模式下“命令 | grep -q”匹配到就提前退出，前面的命令可能因此被判失败，
# 电脑忙的时候会把正常的安装包误判成不是官方的。
verify_app() {
  local out
  SIGN_ERR=$(trap - ERR; codesign --verify --deep --strict "$1" 2>&1) || return 1
  out=$(trap - ERR; codesign -dv "$1" 2>&1) || { SIGN_ERR="$out"; return 1; }
  if grep -qx "TeamIdentifier=$TEAM" <<<"$out"; then return 0; fi
  SIGN_ERR='开发者编号不是官方的'; return 1
}

file_version() { basename "$1" | sed -nE 's/^Clash\.Verge_([0-9][0-9A-Za-z.-]*)_aarch64\.dmg$/\1/p'; }

# 查找安装包的函数共用这四个变量返回结果，每次查找前必须清空，否则会把上一个来源的版本当成这次的结果
clear_source() { SRC_KIND=''; SRC_AT=''; SRC_VER=''; SRC_SHA=''; }

# 决定安装包从哪来：指定地址 > 离线包 > GitHub。结果放在 SRC_KIND / SRC_AT / SRC_VER / SRC_SHA
find_source() {
  if [ -n "$CLASH_URL" ]; then
    clear_source
    SRC_KIND='指定地址'; SRC_AT="$CLASH_URL"; SRC_VER=$(file_version "${CLASH_URL%%\?*}"); return 0
  fi
  find_offline
  if [ -z "$SRC_AT" ]; then find_latest; fi
}

# packages/ 里版本最高的离线包；没有时 SRC_AT 为空
find_offline() {
  local f v
  clear_source
  for f in "$PKG_DIR"/Clash.Verge_*_aarch64.dmg; do
    if [ ! -f "$f" ]; then continue; fi
    v=$(file_version "$f")
    if [ -n "$v" ] && { [ -z "$SRC_VER" ] || version_ge "$v" "$SRC_VER"; }; then
      SRC_KIND='离线包'; SRC_AT="$f"; SRC_VER="$v"
    fi
  done
}

# GitHub 上的最新版；查不到时 SRC_AT 为空
find_latest() {
  clear_source
  SRC_KIND='GitHub'
  read -r SRC_VER SRC_AT SRC_SHA <<EOT
$(release_asset "$REPO" latest '_aarch64\.dmg$')
EOT
  if [ -z "$SRC_AT" ]; then
    # 没有校验值，靠签名把关
    SRC_VER=$(latest_version "$REPO")
    if [ -n "$SRC_VER" ]; then
      SRC_AT="https://github.com/$REPO/releases/download/v$SRC_VER/Clash.Verge_${SRC_VER}_aarch64.dmg"
    fi
  fi
}

# 把 SRC_* 指向的安装包取到指定文件，有官方校验值就核对。
# 本函数和 open_dmg 必须直接调用，不能放进 $(...)、if 或 ||：否则失败时停不下来，或临时目录清不掉
fetch_dmg() {
  local dmg="$1"
  if [ "$SRC_KIND" = 离线包 ]; then
    # 复制一份再打开：同一个文件如果已在访达里打开，再挂载会拿不到指定的位置
    cp "$SRC_AT" "$dmg" || die '复制离线包失败，请检查磁盘空间'
  else
    download "$SRC_AT" "$dmg" "$SRC_SHA"
  fi
}

# 打开安装包并核对官方签名。成功后应用在 $CLASH_MNT 下，由调用方卸载
open_dmg() {
  mkdir "$CLASH_TMP/mnt"
  hdiutil attach "$1" -nobrowse -readonly -quiet -mountpoint "$CLASH_TMP/mnt" </dev/null || { drop_download; die '打不开安装包，文件可能不完整'; }
  CLASH_MNT="$CLASH_TMP/mnt"
  verify_app "$CLASH_MNT/Clash Verge.app" || { drop_download; die "安装包里的应用没有通过官方签名核对，没有安装。系统给的原因：${SIGN_ERR}"; }
  pass '应用签名是官方的'
}

# 浏览器下载的安装包带系统的“来自互联网”标记，装好后首次打开要在弹窗里确认，还可能从随机位置运行，
# 脚本会一直等到超时。标记是系统的安全提醒，所以只在通过公证核对后问用户，不擅自去掉。
# 要去掉时把 CLEAR_MARK 设为 1；用户不同意就停下，这时还没有动过已安装的应用。
CLEAR_MARK=0
check_download_mark() {
  CLEAR_MARK=0
  if ! xattr -p com.apple.quarantine "$1" >/dev/null 2>&1; then return 0; fi
  spctl --assess --type execute "$CLASH_MNT/Clash Verge.app" 2>/dev/null || die '安装包带“来自互联网”标记，而且没有通过系统的公证核对，没有安装'
  say '这个安装包是用浏览器等方式从网上下载的，系统给它加了“来自互联网”标记。它已通过官方签名和苹果公证核对。'
  if ! ask_no '标记会让 Clash 第一次打开时停在系统弹窗上。是否在装好的应用上去掉这个标记？'; then
    die '没有安装 Clash。不想去掉标记的话，请按 README 里的终端命令重新下载安装包（那样下载的没有这个标记），再运行'
  fi
  CLEAR_MARK=1
}

install_app() {
  step '安装 Clash Verge'
  local cur='' dmg ver new old
  if [ -d "$APP" ]; then cur=$(app_version "$APP"); fi
  find_source
  if [ -z "$SRC_AT" ]; then
    if [ -z "$cur" ]; then die "查不到最新版本。请确认能打开 github.com，或把安装包放进 ${PKG_DIR} 后重跑"; fi
    skip "查不到最新版本，继续用已安装的 ${cur}"; return 0
  fi
  if [ -n "$cur" ] && [ -n "$SRC_VER" ] && version_ge "$cur" "$SRC_VER"; then
    skip "已安装 Clash Verge ${cur}，不低于${SRC_KIND}的 ${SRC_VER}"; return 0
  fi
  if [ -n "$cur" ] && [ -z "$CLASH_URL" ] && ! ask_yes "已安装 ${cur}，是否升级到 ${SRC_VER}（来自${SRC_KIND}）？"; then
    skip "保留现有版本 ${cur}"; return 0
  fi
  todo "安装 Clash Verge ${SRC_VER:-（版本待确认）}，来源：${SRC_KIND}" || return 0

  CLASH_TMP=$(mktemp -d "${TMPDIR:-/tmp}/ai-toolkit.XXXXXX")
  dmg="$CLASH_TMP/app.dmg"
  fetch_dmg "$dmg"
  open_dmg "$dmg"
  # 文件名可以随便改，以应用自报的版本为准，避免降级
  ver=$(app_version "$CLASH_MNT/Clash Verge.app")
  if [ -n "$cur" ] && version_ge "$cur" "$ver"; then
    platform_cleanup; drop_download; skip "已安装 ${cur}，不低于安装包里的 ${ver}"; return 0
  fi
  check_download_mark "$dmg"

  quit_app
  # 先完整拷好再换名，中途断电也不会留下半个应用
  new="$(dirname "$APP")/.clash-verge-new.$$"; old="$(dirname "$APP")/.clash-verge-old.$$"
  if ! ditto "$CLASH_MNT/Clash Verge.app" "$new" || ! verify_app "$new"; then
    rm -rf "$new"; die '拷贝到“应用程序”失败'
  fi
  if [ "$CLEAR_MARK" = 1 ]; then xattr -dr com.apple.quarantine "$new" || { rm -rf "$new"; die '去不掉“来自互联网”标记，没有安装'; }; fi
  if [ -d "$APP" ] && ! mv "$APP" "$old"; then
    rm -rf "$new"; die '换不下旧版本：请在“系统设置 → 隐私与安全性 → App 管理”里允许“终端”，再重跑'
  fi
  if ! mv "$new" "$APP"; then
    if [ -d "$old" ]; then mv "$old" "$APP" || true; fi
    die '放不进“应用程序”，已还原'
  fi
  rm -rf "$old"
  platform_cleanup; drop_download
  ok "Clash Verge ${ver} 已安装"
}

# 移到废纸篓。macOS 15 起系统自带 trash；更早的系统直接移动，同名的加上时间，不覆盖废纸篓里原有的文件
move_to_trash() {
  if command -v trash >/dev/null; then trash "$1" >/dev/null 2>&1; return; fi
  local to; to="$HOME/.Trash/$(basename "$1")"
  if [ -e "$to" ]; then to="$to.$(date +%Y%m%d_%H%M%S)"; fi
  mv -n "$1" "$to" 2>/dev/null && [ ! -e "$1" ]
}

# 把 packages/ 里的离线包更新到官方最新版。只动离线包，不碰已安装的 Clash、它的配置和后台服务
clash_update_package() {
  step '更新 Clash 离线包'
  local have have_at got ver to f v
  find_offline; have="$SRC_VER"; have_at="$SRC_AT"
  find_latest
  if [ -z "$SRC_AT" ]; then die '查不到最新版本，离线包没有改动。请确认能打开 github.com 后重跑'; fi
  say "现有离线包：${have:-没有}；官方最新版：${SRC_VER}"
  if [ -n "$have" ] && [ "$have" = "$SRC_VER" ]; then
    if [ -z "$SRC_SHA" ]; then skip '已是最新版（没有取到官方校验值，只比较了版本号）'; return 0; fi
    got=$(shasum -a 256 "$have_at" | cut -d' ' -f1)
    if [ "$got" = "$SRC_SHA" ]; then skip '已是最新版，校验值与官方一致'; return 0; fi
    warn '现有离线包与官方校验值不一致，可能已损坏，需要重新下载'
  elif [ -n "$have" ] && version_ge "$have" "$SRC_VER"; then
    skip "现有离线包 ${have} 比官方最新版 ${SRC_VER} 还新；要换成官方最新版，请先删掉 ${have_at}"; return 0
  fi
  to="$PKG_DIR/Clash.Verge_${SRC_VER}_aarch64.dmg"
  todo "下载 Clash Verge ${SRC_VER} 到 ${to}" || return 0

  say '核对通过之前不会改动原有离线包'
  mkdir -p "$PKG_DIR"
  # 临时目录必须和目标在同一个磁盘：最后改名才是一步到位，中断时不会留下半个安装包
  CLASH_TMP=$(mktemp -d "$PKG_DIR/.update.XXXXXX")
  fetch_dmg "$CLASH_TMP/app.dmg"
  open_dmg "$CLASH_TMP/app.dmg"
  ver=$(app_version "$CLASH_MNT/Clash Verge.app")
  [ "$ver" = "$SRC_VER" ] || die "安装包里的版本是 ${ver:-未知}，不是 ${SRC_VER}，没有放入"
  # 先卸载再改名；不能用 platform_cleanup，它会连刚下载的文件一起删掉
  hdiutil detach "$CLASH_MNT" -quiet >/dev/null 2>&1 || hdiutil detach "$CLASH_MNT" -force -quiet >/dev/null 2>&1 ||
    die '安装包卸载不掉，没有放入，请重跑'
  CLASH_MNT=''
  chmod 644 "$CLASH_TMP/app.dmg"
  mv -f "$CLASH_TMP/app.dmg" "$to" || die "放不进 ${PKG_DIR}，请检查权限"
  platform_cleanup; drop_download
  ok "离线包已更新：${to}"

  # 安装时总是用版本最高的离线包，旧的移不走也不影响使用，所以只提醒
  for f in "$PKG_DIR"/Clash.Verge_*_aarch64.dmg; do
    v=$(file_version "$f")
    if [ ! -f "$f" ] || [ -z "$v" ] || version_ge "$v" "$SRC_VER"; then continue; fi
    if move_to_trash "$f"; then say "旧离线包 ${v} 已移到废纸篓"; else warn "旧离线包移不到废纸篓，可以手动删除：${f}"; fi
  done
  say '要升级已安装的 Clash，请运行：bash install.sh --only clash'
}

svc_running() {
  local out; out=$(launchctl print "system/$SVC" 2>/dev/null || true)
  case "$out" in *'state = running'*) return 0 ;; esac; return 1
}

# 服务必须早于首次启动安装：应用启动时发现没有服务，会自己把 TUN 关掉
install_service() {
  step '安装 Clash 后台服务'
  local res="$APP/Contents/Resources/resources" i=0
  if cmp -s "$SVC_BIN" "$res/clash-verge-service" && svc_running; then
    skip '后台服务已安装，版本与应用一致'; return 0
  fi
  todo '安装后台服务（会弹出系统密码框，请输入开机密码）' || return 0
  quit_app
  # 与应用界面里点“安装服务”是同一个程序、同样的参数
  "$res/clash-verge-service-install" --prepare-install --gid "$(id -g)" \
    --prompt '安装 Clash Verge 服务需要管理员权限' \
    --core verge-mihomo "$APP/Contents/MacOS/verge-mihomo" \
    --core verge-mihomo-alpha "$APP/Contents/MacOS/verge-mihomo-alpha" </dev/null ||
    die '后台服务没装上（密码框点了取消，或密码不对），请重跑'
  while ! svc_running; do
    i=$((i + 1)); if [ "$i" -gt 20 ]; then die '后台服务装上了但没有运行，请重启电脑后重跑'; fi
    sleep 1
  done
  ok '后台服务已安装并运行'
}

pack_hash() {
  (cd "$CONF_DIR" && find . -type f ! -name .DS_Store | LC_ALL=C sort | while IFS= read -r f; do shasum -a 256 "$f"; done) |
    shasum -a 256 | cut -d' ' -f1
}
# Clash 里有没有启用订阅；没有就谈不上代理上网
has_profile() { [ -f "$DATA/profiles.yaml" ] && grep -E '^current: ' "$DATA/profiles.yaml" | grep -vE '^current: *(null|~|"")? *$' >/dev/null; }

import_conf() {
  step '导入 Clash 配置'
  local hash bak secret f
  if [ ! -f "$CONF_DIR/profiles.yaml" ]; then
    if has_profile; then skip '没有导出的配置，沿用 Clash 里现有的配置'; return 0; fi
    skip "没有找到导出的配置（${CONF_DIR}）"
    warn "以后可以把导出的配置放到 ${CONF_DEFAULT} 重新运行本脚本，或在 Clash 界面里手工导入订阅"
    return 0
  fi
  hash=$(pack_hash)
  if [ "$FORCE_IMPORT" = 0 ] && [ -f "$DATA/profiles.yaml" ]; then
    # 导入以后用户换订阅、换节点、改脚本都是正常使用，不能当成“没导入”再覆盖
    if [ "$(cat "$IMPORT_MARK" 2>/dev/null || true)" = "$hash" ]; then
      skip '配置已导入过，之后的改动都保留（要还原请加 --force-import）'; return 0
    fi
    if grep -qE '^  type: (remote|local)$' "$DATA/profiles.yaml"; then
      if ! ask_no '这台电脑的 Clash 里已有别的配置，是否覆盖？（会先备份）'; then
        skip '保留现有配置（要覆盖请加 --force-import）'; return 0
      fi
    fi
  fi
  say "配置来自 ${CONF_DIR}"
  todo '导入配置' || return 0
  quit_app
  if [ -f "$DATA/profiles.yaml" ]; then
    bak="$DATA.bak.$(date +%Y%m%d_%H%M%S)"
    (umask 077; mkdir "$bak") || die '建不了备份目录'
    for f in profiles profiles.yaml verge.yaml config.yaml dns_config.yaml; do
      if [ -e "$DATA/$f" ]; then cp -Rp "$DATA/$f" "$bak/" || die '备份失败，没有改动现有配置'; fi
    done
    say "原配置已备份到 ${bak}"
  fi
  secret=$(openssl rand -hex 16) || die '生成控制密钥失败'
  # profiles.yaml 放最后写：它在，才说明其它文件都已就位
  (
    umask 077
    mkdir -p "$DATA/profiles" "$STATE" &&
      cp "$CONF_DIR"/profiles/* "$DATA/profiles/" &&
      cp "$CONF_DIR/verge.yaml" "$DATA/" &&
      { [ ! -f "$CONF_DIR/dns_config.yaml" ] || cp "$CONF_DIR/dns_config.yaml" "$DATA/"; } &&
      sed "s/__RANDOM_SECRET__/$secret/" "$CONF_DIR/config.yaml" > "$DATA/config.yaml" &&
      cp "$CONF_DIR/profiles.yaml" "$DATA/profiles.yaml" &&
      printf '%s\n' "$hash" > "$IMPORT_MARK"
  ) || die '写配置失败'
  ok '配置已导入'
}

start_app() {
  step '启动 Clash Verge'
  if app_running; then skip 'Clash Verge 已在运行'; return 0; fi
  if [ "$DRY_RUN" = 0 ] && ! has_profile; then skip '还没有配置，暂不启动'; return 0; fi
  todo '启动 Clash Verge' || return 0
  open "$APP" || die '启动失败，请从“应用程序”里手动打开一次后重跑'
  local i=0
  while ! curl -s -m 2 -o /dev/null --unix-socket "$SOCK" http://localhost/version; do
    i=$((i + 1)); if [ "$i" -gt 45 ]; then die '等了 45 秒以上 Clash 仍未就绪，请打开它的窗口看提示，再重跑'; fi
    if [ $((i % 10)) = 0 ]; then say "[进度] 等 Clash 就绪，已 ${i} 秒"; fi
    sleep 1
  done
  sleep 3   # TUN 网卡和路由比控制接口晚一点建好
  ok 'Clash Verge 已启动'
}

clash_installed() { [ -d "$APP" ]; }

clash_install() {
  install_app
  if [ "$DRY_RUN" = 1 ] && ! clash_installed; then
    say '[预览] 将执行：安装后台服务、导入配置并启动'; N_PLAN=$((N_PLAN + 1))
    # shellcheck disable=SC2034  # 在 lib/tools.sh 的 ai_net_ready 里使用
    if [ -f "$CONF_DIR/profiles.yaml" ]; then CLASH_PLANNED=1; fi
    return 0
  fi
  install_service
  import_conf
  start_app
}

clash_api() { curl -s -m 5 --noproxy '*' --unix-socket "$SOCK" "http://localhost$1" || true; }
json_get() { printf '%s' "$1" | plutil -extract "$2" raw -o - - 2>/dev/null || true; }

# Clash 现在能不能接管上网。不能时原因写在 CLASH_REASON；C_MODE、C_DEV 供验证时显示
clash_ready() {
  local conf tun iface
  conf=$(clash_api /configs); CLASH_REASON=''; C_MODE=''; C_DEV=''
  if [ -z "$conf" ]; then CLASH_REASON='连不上 Clash（没有安装、没有运行，或后台服务没装好）'; return 1; fi
  C_MODE=$(json_get "$conf" mode); tun=$(json_get "$conf" tun.enable); C_DEV=$(json_get "$conf" tun.device)
  case "$C_MODE" in
    rule|global) ;;
    direct) CLASH_REASON='Clash 处于直连模式，请改成规则或全局模式'; return 1 ;;
    *) CLASH_REASON="读不到 Clash 运行模式（${C_MODE:-空}）"; return 1 ;;
  esac
  if [ "$tun" != true ]; then CLASH_REASON='Clash 的 TUN（虚拟网卡模式）没有开启'; return 1; fi
  iface=$(route -n get 1.1.1.1 2>/dev/null | awk '/interface:/{print $2}' || true)
  if [ -z "$C_DEV" ] || [ "$iface" != "$C_DEV" ]; then
    CLASH_REASON="上网流量没有经过 Clash（走的是 ${iface:-未知}，应为 ${C_DEV:-未知}），请关掉再打开 TUN"; return 1
  fi
}

# 查出口 IP：几个网站轮流试，避免某一家打不开就误判。查不到输出空
exit_ip() {
  local u ip
  for u in https://api.ipify.org https://icanhazip.com https://ifconfig.me/ip; do
    ip=$(curl -4 -s -m 10 "$@" "$u" 2>/dev/null | tr -d ' \r\n' || true)
    case "$ip" in *[!0-9.]*|'') ;; *.*.*.*) printf '%s' "$ip"; return 0 ;; esac
  done
}

# 从总出口一路找到最终选中的节点
current_node() {
  clash_api /proxies | /usr/bin/perl -MJSON::PP -0777 -ne 'binmode STDOUT, ":utf8";
    my $p = (eval { decode_json($_) } || {})->{proxies} || {}; my $n = "GLOBAL";
    for (1..6) { last unless $p->{$n} && defined $p->{$n}{now}; $n = $p->{$n}{now} } print $n' || true
}

# 全局扩展脚本里的固定端口，每行“端口 名称”。内核没有列端口的接口，只能读脚本
fixed_ports() {
  [ -f "$DATA/profiles/Script.js" ] || return 0
  /usr/bin/perl -ne 'next if m{^\s*//}; next unless /["\x27]?listen["\x27]?\s*:/;
    my ($p) = /["\x27]?port["\x27]?\s*:\s*(\d+)/ or next; my ($n) = /["\x27]?name["\x27]?\s*:\s*"([^"]+)"/;
    print "$p " . ($n || "未命名") . "\n"' "$DATA/profiles/Script.js"
}

clash_verify() {
  step '验证 Clash'
  local ip d p n
  if verify_app "$APP"; then pass "应用完整，版本 $(app_version "$APP")"; else fail '应用签名不对，可能被改动过，请重装'; fi
  if ! has_profile; then warn '还没有导入配置，跳过上网验证'; return 0; fi
  if ! clash_ready; then fail "$CLASH_REASON"; return 0; fi
  pass "后台服务模式，运行模式：${C_MODE}"
  pass "TUN 已接管上网流量（${C_DEV}）"
  # 节点和出口 IP 只显示，不判对错：用哪个节点由用户决定
  say "[信息] 当前节点：$(current_node)"
  d=$(mktemp -d)
  exit_ip --noproxy '*' > "$d/all" &
  while read -r p n; do
    if [ -n "$p" ]; then exit_ip -x "http://127.0.0.1:$p" > "$d/$p" & fi
  done <<EOT
$(fixed_ports)
EOT
  wait
  ip=$(cat "$d/all")
  if [ -n "$ip" ]; then pass "能正常上网，出口 IP：${ip}"; else fail '查不到出口 IP，请在 Clash 里换个节点试试'; fi
  while read -r p n; do
    if [ -z "$p" ]; then continue; fi
    ip=$(cat "$d/$p")
    if [ -n "$ip" ]; then say "[信息] 固定端口 ${p}（${n}）出口 IP：${ip}"; else warn "固定端口 ${p}（${n}）查不到出口 IP"; fi
  done <<EOT
$(fixed_ports)
EOT
  rm -rf "$d"
}
