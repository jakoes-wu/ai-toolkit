#!/bin/bash
# 测试下载、慢速提示、安装日志、Homebrew 与命令行工具、权限探测、结尾清单、发布打包。
# 前置条件：Apple 芯片的 macOS，有系统自带的 expect。不联网、不用 sudo、不碰真实的 Clash：HOME 是临时目录，系统命令用替身。
# 用法：bash tests/test_install_experience.sh          全部，各组同时跑，约半分钟
#       bash tests/test_install_experience.sh 组名     只跑一组：download watch brew log misc release
set -uo pipefail

usage() { sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'; }
ROOT=$(cd "$(dirname "$0")/.." && pwd); GROUPS_ALL='download watch brew log misc release'
case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  '') d=$(mktemp -d); pids=''; bad=0
      for g in $GROUPS_ALL; do /bin/bash "$0" "$g" > "$d/$g" 2>&1 & pids="$pids $g:$!"; done
      for x in $pids; do wait "${x#*:}" || bad=1; cat "$d/${x%%:*}"; done
      rm -rf "$d"; exit "$bad" ;;
  download|watch|brew|log|misc|release) ;;
  *) echo "不认识的参数：$1，用法见 -h" >&2; exit 2 ;;
esac

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
BAD=0; N=0; OUT=''; RC=0
want() { N=$((N + 1)); if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: 期望 $3，实际 $2"; printf '%s\n' "$OUT" | sed 's/^/    /'; BAD=1; fi; }
has() { case "$OUT" in *"$2"*) want "$1" 有 有 ;; *) want "$1" "没有这句：$2" 有 ;; esac; }
hasnt() { case "$OUT" in *"$2"*) want "$1" "出现了：$2" 没有 ;; *) want "$1" 没有 没有 ;; esac; }
count() { printf '%s\n' "$OUT" | grep -c -- "$1"; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
alive() { pgrep -f "$T/" >/dev/null && echo 有 || echo 无; }

fresh() {
  rm -rf "$T/c"; H="$T/c/home"; S="$T/c/state"; mkdir -p "$H/.local/bin" "$S" "$T/c/apps"; export S
  export AI_TOOLKIT_DL_SLEEP=0.02 AI_TOOLKIT_DL_BACKOFF=0 AI_TOOLKIT_WATCH_SLEEP=0.05
}
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$H/.local/bin/$1"; chmod +x "$H/.local/bin/$1"; }
# 环境变量从空白开始，命令目录也换掉：否则会找到本机真实的 Clash 和工具，测试就会动到它们
clean() {
  env -i HOME="$H" USER="$(id -un)" TERM=xterm LANG=zh_CN.UTF-8 S="$S" TMPDIR="${TMPDIR:-/tmp}" PATH="$H/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
    AI_TOOLKIT_PKG_BIN="$T/c/pkg" AI_TOOLKIT_PACKAGES="$T/c/包 1" CLASH_APP_PATH="$T/c/apps/Clash Verge.app" AGENT_NET_GUARD_SOCK=/none \
    AI_TOOLKIT_DL_SLEEP=0.02 AI_TOOLKIT_DL_BACKOFF=0 AI_TOOLKIT_WATCH_SLEEP=0.05 "$@"
}
# PTY=1 时带上假键盘和屏幕。加载各部分后运行一段代码；PRE 里可以改写函数。环境与 install.sh 一致：严格模式、退出时清理
PRE=''
part() {
  OUT=$(env HOME="$H" PATH="$H/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin" ROOT="$ROOT" CLASH_APP_PATH="$T/c/apps/Clash Verge.app" PRE="$PRE" ${PTY:+/usr/bin/script -q /dev/null} /bin/bash -c '
    set -Eeuo pipefail; DRY_RUN=0; ASSUME_YES='"${YES:-0}"'; CHECK_ONLY=0; UPDATE_PACKAGE=0; SETUP_COMPLETION=0; CLASH_URL=""; ONLY="${ONLY:-}"
    PKG_DIR="$HOME/packages"; LOCAL_BIN="$HOME/.local/bin"; GUARD_ON=0; PENDING=""; ZSHRC="$HOME/.zshrc"; GUARD_DIR="$HOME/guard"
    . "$ROOT/lib/common.sh"; . "$ROOT/lib/download.sh"; . "$ROOT/platforms/macos-arm64.sh"; . "$ROOT/lib/tools.sh"
    trap "download_cleanup; platform_cleanup" EXIT; eval "$PRE"
    '"$1" </dev/null 2>&1); RC=$?
}

# 会断线、能接着下的假 curl：$S/src 是服务器上的文件，$S/plan 每行是一次请求的表现
#   ok 全部给完；cut N 再给 N 字节后断线；dead 一个字节不给；code N 返回错误码；norange 不支持接着下；slow 分多次慢慢给
fake_curl() {
  stub curl 'out=""; prev=""; head=0; url="${!#}"
for a in "$@"; do [ "$prev" = -o ] && out="$a"; [ "$a" = -fsSIL ] && head=1; prev="$a"; done
if [ "$head" = 1 ]; then [ ! -e "$S/nohead" ] || { printf "HTTP/2 405\r\nContent-Length: 348\r\n"; exit 22; }; [ -e "$S/nosize" ] || printf "HTTP/2 302\r\ncontent-length: 0\r\n\r\nHTTP/2 200\r\nContent-Length: %s\r\n" "$(stat -f %z "$S/src")"; exit; fi
if [ -z "$out" ]; then cat "$S/api" 2>/dev/null || exit 22; exit; fi
echo "$url" >> "$S/requests"
step=$(head -1 "$S/plan" 2>/dev/null); if [ "$(wc -l < "$S/plan" 2>/dev/null || echo 0)" -gt 1 ]; then sed -i "" 1d "$S/plan"; fi
have=$(stat -f %z "$out" 2>/dev/null || echo 0); set -- ${step:-ok}
case "$1" in
  ok) tail -c +$((have + 1)) "$S/src" >> "$out"; printf 200 ;;
  cut) tail -c +$((have + 1)) "$S/src" | head -c "$2" >> "$out"; printf 200; echo "curl: (18) closed" >&2; exit 18 ;;
  dead) printf 000; echo "curl: (28) timeout" >&2; exit 28 ;;
  code) printf "%s" "$2"; [ "$2" != 416 ] || exit 0; exit 22 ;;   # 真的 curl 接着下时遇到 416 退出码是 0
  norange) if [ "$have" -gt 0 ]; then printf 200; exit 33; fi; cat "$S/src" > "$out"; printf 200 ;;
  slow) echo $$ > "$S/pid"; for i in $(seq 40); do head -c 2000 /dev/zero >> "$out"; sleep 0.02; done; exec sleep 30 ;;
esac'
}
src() { head -c "${1:-300000}" /dev/urandom > "$S/src"; }
plan() { printf '%s\n' "$@" > "$S/plan"; }
cache() { find "$H/Library/Caches/ai-toolkit" -type f 2>/dev/null | wc -l | tr -d ' '; }
got() { if [ -f "$H/got" ]; then if cmp -s "$H/got" "$S/src"; then echo 一致; else echo 不一致; fi; else echo 没有; fi; }
running() { kill -0 "$(cat "$S/pid")" 2>/dev/null && echo 有 || echo 无; }   # slow 那个假 curl 还在不在
partial() { find "$H/Library/Caches" -name '*.part' -size +1k 2>/dev/null | wc -l | tr -d ' '; }
requests() { wc -l < "$S/requests" | tr -d ' '; }
U=https://e.com/a.pkg

case "$1" in
download)
fresh; fake_curl; src; part "download $U \"\$HOME/got\" $(sha "$S/src"); drop_download"
want '下载并核对' "$RC $(got) $(cache)" '0 一致 0'; has '显示大小' '292 KB'
plan 'cut 100000' 'cut 50000' ok; part "download $U \"\$HOME/got\" $(sha "$S/src")"
want '断两次后接着下完' "$RC $(got) $(requests)" '0 一致 4'; has '说明从哪里接着下' '从 97 KB 接着下'
part "download $U \"\$HOME/got\" $(sha "$S/src")"; want '缓存里已下完就不再请求' "$RC $(requests)" '0 4'

fresh; fake_curl; src; plan 'cut 100000' dead; part "download $U \"\$HOME/got\""
want '5 次没有进展才失败' "$RC $(requests)" '1 6'; has '说明原因' 'curl 退出码 28'; has '说明会保留' '已下载的部分会保留'
plan ok; part "download $U \"\$HOME/got\""; want '重新运行接着下' "$RC $(got)" '0 一致'; has '提示接着下' '接着上次的 97 KB'

fresh; fake_curl; src; plan 'cut 100000' norange norange; part "download $U \"\$HOME/got\" $(sha "$S/src")"
want '服务器不支持接着下时从头下' "$RC $(got)" '0 一致'
plan 'cut 1000' 'code 416' ok; rm -rf "$H/Library"; part "download $U \"\$HOME/got\" $(sha "$S/src")"; want '返回 416 时从头下' "$RC $(got)" '0 一致'
plan 'cut 1000' 'code 416' ok; rm -rf "$H/Library"; part "download $U \"\$HOME/got\""; want '返回 416、又没有校验值时也从头下' "$RC $(got)" '0 一致'
plan 'code 404'; rm -rf "$H/Library" "$S/requests"; part "download $U \"\$HOME/got\""; want '404 立即失败' "$RC $(requests)" '1 1'; has '报出错误码' '服务器返回 404'
plan 'code 503' ok; part "download $U \"\$HOME/got\""; want '503 会重试' "$RC $(got)" '0 一致'

fresh; fake_curl; src; rm -f "$S/requests"; part "download $U \"\$HOME/got\" $(printf '%064d' 0)"
want '校验值不对时重下一次再失败' "$RC $(requests) $(got) $(cache)" '1 2 没有 0'; has '提示' '校验值与官方公布的不一致'
fresh; fake_curl; src; touch "$S/nosize"; part "download $U \"\$HOME/got\""; want '拿不到总大小也能下' "$RC $(got)" '0 一致'
touch "$S/nohead"; rm -rf "$H/Library"; part "download $U \"\$HOME/got\""; want '服务器拒绝查大小也能下' "$RC $(got)" '0 一致'; hasnt '错误页的长度不当成文件大小' '（0 KB）'
fresh; fake_curl; src; part "download '$U?token=abc' ''"; hasnt '地址里的令牌不显示' abc
D="$H/Library/Caches/ai-toolkit"; touch -t 202001010000 "$D/old.part"; part "download $U ''"; want '清掉很久以前的' "$([ -e "$D/old.part" ] && echo 还在 || echo 已删)" 已删
fresh; fake_curl; src; plan 'cut 100000' dead; part "download $U ''"; plan ok; part "download $U \"\$HOME/got\" $(sha "$S/src")"; want '这次才查到校验值也能接着下' "$RC $(got)" '0 一致'; has '接着下' '接着上次的 97 KB'
fresh; fake_curl; src; part "download $U \"\$HOME/got\"; download https://f.com/a.pkg \"\$HOME/got\""; want '不同来源的同名文件分开缓存' "$RC $(cache)" '0 2'

fresh; fake_curl; src 300000000; plan slow
env HOME="$H" PATH="$H/.local/bin:/usr/bin:/bin" ROOT="$ROOT" /bin/bash -c 'set -Eeuo pipefail; . "$ROOT/lib/common.sh"; . "$ROOT/lib/download.sh"; trap download_cleanup EXIT; download '"$U"' ""' > "$T/slow.log" 2>&1 & p=$!
sleep 3; part "download $U ''"; want '另一个安装在下同一个文件时停下' "$RC $(running)" '1 有'; has '说明原因' '另一个安装正在下载'; want '不动别人的占用' "$(find "$H/Library" -name '*.lock' | wc -l | tr -d ' ')" 1
sleep 1; kill -TERM "$p"; wait "$p"; OUT=$(cat "$T/slow.log")
has '太慢时提示要多久' '预计还要'; has '没有数据时提示' '秒没有新数据'; has '提示换节点' '在 Clash 里换个节点'
n=$(count '较慢'); want '同样的提示不刷屏' "$([ "$n" -le 4 ] && echo 是 || echo "否，$n 次")" 是
want '中途结束后没有残留进程' "$(running)" 无; want '中途结束后保留已下载的部分' "$(partial)" 1
want '中途结束后放开占用' "$(find "$H/Library" -name '*.lock' | wc -l | tr -d ' ')" 0
fresh; fake_curl; src; mkdir -p "$H/Library/Caches/ai-toolkit"; (exit 0) & p=$!; wait "$p"
ln -s "$p" "$H/Library/Caches/ai-toolkit/$(printf %s "$U" | shasum -a 256 | cut -c1-12)-a.pkg.lock"; part "download $U \"\$HOME/got\""; want '占用的进程已经不在时接管' "$RC $(got)" '0 一致'
# 脚本被强杀，它的 curl 还在写：不能接管
K="$H/Library/Caches/ai-toolkit/$(printf %s "$U" | shasum -a 256 | cut -c1-12)-a.pkg"; rm -f "$K"; ln -sn "$p" "$K.lock"; sleep 20 >> "$K.part" & q=$!
part "download $U ''"; want '上次的下载还在写时不接管' "$RC" 1; has '说明在等什么' '还在后台下载'; kill "$q"; wait "$q" 2>/dev/null
;;
watch)
fresh; part 'watch_slow 名 - 0 60 true; rc=0; watch_slow 名 - 0 60 sh -c "exit 7" || rc=$?; echo "rc=$rc"'; want '退出码原样返回' "$RC $(count 'rc=7')" '0 1'
part 'watch_slow 工具 - 2 0 sh -c "printf 没换行; sleep 1"'; want '提示另起一行' "$(count '没换行$')" 1; has '看不到下载量时每分钟报用时' '[进度] 工具 还在进行，已 1 分钟'; hasnt '不误报慢' '较慢'
part 'printf "abc\n" | { watch_slow 名 - 0 60 head -1; }'; has '命令能读到键盘输入' abc
mkdir -p "$H/dl"; echo x > "$H/dl/a"; part 'watch_slow 工具 "$HOME/dl" 1 30 sleep 1'
has '报已下载量' '工具 安装中，已下载'; has '没有增长时提示' '[较慢] 工具'
n=$(count '较慢'); want '提示不刷屏' "$([ "$n" -le 3 ] && echo 是 || echo "否，$n 次")" 是
part 'watch_slow 名 "$HOME/dl" 0 1000000 sh -c "sleep 0.2; rm \"$HOME/dl/a\"; sleep 0.3"'; hasnt '目录变小不出错也不提示' '较慢'
part 'for i in $(seq 200); do watch_slow 名 - 0 60 true; done; echo 完'; has '命令立即结束，连跑 200 次不挂' 完; hasnt '没有多余的系统提示' Terminated
part 'i=0; bash -c "trap \"\" TERM; exec -a '"$T"'/stubborn sleep 30" & add_bg $!; sleep 0.3; stop_bg; echo 完'; has '不听话的进程也能结束' 完; want '没有残留进程' "$(alive)" 无
;;
brew)
# PKG_BIN 指到临时目录，as_root 只记录；pkgutil、stat、sw_vers 用替身
brew_env() {
  fresh; fake_curl; src; B="$T/c/brewbin"; mkdir -p "$B"
  printf '{"tag_name":"7.0.25","assets":[{"name":"Homebrew.pkg","digest":"sha256:%s","browser_download_url":"https://github.com/Homebrew/brew/releases/download/7.0.25/Homebrew.pkg"}]}' "$(sha "$S/src")" > "$S/api"
  stub sw_vers 'cat "$S/os" 2>/dev/null || echo 26.1'
  stub stat 'if [ "${!#}" = /dev/console ]; then cat "$S/console" 2>/dev/null || id -un; else exec /usr/bin/stat "$@"; fi'
  stub pkgutil '[ ! -e "$S/badsign" ] || exit 1; [ -e "$S/nonotary" ] || echo "   Notarization: trusted by the Apple notary service"; echo "    1. Developer ID Installer: Some One ($(cat "$S/team" 2>/dev/null || echo 927JGANW46))"'
  stub xcode-select 'case "$1" in -p) [ -e "$S/clt" ] ;; --install) echo popup >> "$S/root"; touch "$S/clt" ;; esac'
  stub softwareupdate '[ ! -e "$S/label" ] || echo "* Label: Command Line Tools for Xcode 26.5-26.5"'
  touch "$S/clt"
  PRE='PKG_BIN='"$B"'; BREW_USER_FILE=$S/plist; CLT_DIR=$S/CLT; CLT_FLAG=$S/flag; CLT_SLEEP=0.1
    as_root() { echo "${*/$HOME/~}" >> "$S/root"; case "$1" in
      */installer) printf "#!/bin/bash\nif [ \"\$1\" = --cache ]; then echo $S/cache; else echo brew \$* noupdate=\${HOMEBREW_NO_AUTO_UPDATE:-}; fi\n" > "$PKG_BIN/brew"; chmod +x "$PKG_BIN/brew" ;;
      */softwareupdate) mkdir -p "$CLT_DIR/usr/bin"; printf "#!/bin/bash\n" > "$CLT_DIR/usr/bin/python3"; chmod +x "$CLT_DIR/usr/bin/python3"; touch "$S/clt" ;; esac; }'
}
root_did() { if [ -f "$S/root" ]; then grep -c "$1" "$S/root"; else echo 0; fi; }
brew_env; PRE="$PRE; export HOMEBREW_NO_AUTO_UPDATE=mine"; part 'platform_base; echo "之后=$HOMEBREW_NO_AUTO_UPDATE"'; has '首次安装后也不动用户自己的设置' '之后=mine'
brew_env; part platform_base
want '装上 Homebrew' "$RC $(root_did installer)" '0 1'; has '核对过校验值' '校验值与官方一致'; has '第一次不做自动更新' 'brew install pipx noupdate=1'
want '装完删掉缓存' "$(cache)" 0
part platform_base; want '已装时跳过' "$RC $(root_did installer)" '0 1'; has '跳过提示' 'Homebrew 已安装'
refused() { want "$1" "$RC $(root_did installer)" "$3 0"; has "$1：原因" "$2"; }
brew_env; echo 14.7.1 > "$S/os"; part platform_base; refused '系统太旧' '需要 macOS 15 以上，这台电脑是 14.7.1' 3
brew_env; echo other > "$S/console"; part platform_base; refused '登录桌面的是别人' '登录桌面的用户（other）' 3
brew_env; touch "$S/plist"; part platform_base; refused '另外指定了安装用户' '另有指定' 3
brew_env; touch "$S/badsign"; part platform_base; refused '签名无效' '没有通过苹果的签名' 1; want '签名无效时删掉缓存' "$(cache)" 0
brew_env; touch "$S/nonotary"; part platform_base; refused '没有公证' '没有通过苹果的签名' 1
brew_env; echo ZZZZ999999 > "$S/team"; part platform_base; want '换了签名人但校验值一致：只提醒' "$RC $(root_did installer)" '0 1'; has '提醒' '换了签名人（ZZZZ999999）'
brew_env; echo ZZZZ999999 > "$S/team"; sed -i '' 's/"digest":"[^"]*",//' "$S/api"; part platform_base; refused '换了签名人又没有校验值' '又取不到官方校验值' 1
brew_env; rm "$S/clt"; touch "$S/label"; part platform_base; want '用系统更新装命令行工具' "$RC $(root_did 'softwareupdate -i Command Line Tools for Xcode 26.5-26.5') $(root_did popup)" '0 1 0'
want '临时标记已删' "$([ -e "$S/flag" ] && echo 还在 || echo 已删)" 已删
want 'Homebrew 先于命令行工具' "$(sed -n '1s/.*installer.*/installer/p' "$S/root")" installer
brew_env; rm "$S/clt"; part platform_base; want '没有键盘时不等窗口' "$RC $(root_did popup)" '1 0'; has '给出命令' 'xcode-select --install'
# 系统更新装不上：弹出系统窗口，原地等它装完
brew_env; rm "$S/clt"; stub xcode-select 'case "$1" in -p) [ -e "$S/clt" ] ;; --install) echo popup >> "$S/root"
  (sleep 2; mkdir -p "$S/CLT/usr/bin"; printf "#!/bin/bash\n" > "$S/CLT/usr/bin/python3"; chmod +x "$S/CLT/usr/bin/python3"; touch "$S/clt") >/dev/null 2>&1 & ;; esac'
PTY=1 part platform_base; want '弹窗口后等到装完' "$RC $(root_did popup)" '0 1'; has '等待时报进度' '等命令行工具装完，已 1 分钟'; has '装完自动继续' 'brew install pipx'
brew_env; printf '#!/bin/bash\necho "已有 brew noupdate=${HOMEBREW_NO_AUTO_UPDATE:-}"\n' > "$B/brew"; chmod +x "$B/brew"; PRE="$PRE; export HOMEBREW_NO_AUTO_UPDATE=mine"; part 'platform_base; echo "之后=$HOMEBREW_NO_AUTO_UPDATE"'; has '不动用户自己的设置' '之后=mine'
;;
log)
# 用真实的 install.sh 走到会停下的地方：--only clash 且不是管理员，退出码 3
logenv() { fresh; mkdir -p "$T/c/pkg"; stub id 'echo "$PPID" >> "$S/ppid"; if [ "$1" = -Gn ]; then cat "$S/groups" 2>/dev/null || echo staff; elif [ "$1" = -u ] && [ -e "$S/uid" ]; then cat "$S/uid"; else /usr/bin/id "$@"; fi'; }
# 账号换成管理员，四个工具都用什么也不做的替身装好
admin() {
  local i
  echo 'staff admin' > "$S/groups"; stub curl 'exit 7'
  for i in agent-net-guard-setup claude codex; do stub "$i" 'exit 0'; done
  stub agent-net-guard 'echo 替身; exit 1'
  for i in multi-claude multi-codex; do stub "$i" 'if [ "$1" = list ]; then echo "{\"accounts\":[]}"; fi'; done
  for i in brew pipx; do printf '#!/bin/bash\n' > "$T/c/pkg/$i"; chmod +x "$T/c/pkg/$i"; done
}
run() { OUT=$(clean /bin/bash "$ROOT/install.sh" "$@" </dev/null 2>&1); RC=$?; }
logs() { find "$H/Library/Logs/ai-toolkit" -name '*.log' 2>/dev/null | wc -l | tr -d ' '; }
thelog() { cat "$H"/Library/Logs/ai-toolkit/*.log; }
logenv; run --only clash; want '失败时退出码不变' "$RC $(logs)" '3 1'; has '打印日志位置' '安装日志：'
want '日志里有失败原因' "$(thelog | grep -c '不是管理员')" 1
want '只有本人可读' "$(stat -f %Lp "$H/Library/Logs/ai-toolkit") $(stat -f %Lp "$H"/Library/Logs/ai-toolkit/*.log)" '700 600'
for i in $(seq 12); do touch "$H/Library/Logs/ai-toolkit/install-20200101_0000$i-1.log"; done; run --only clash; want '只留 10 份' "$(logs)" 10
logenv; run --dry-run; want '预览不记日志' "$(logs)" 0
logenv; run --check; want '只检查不记日志' "$(logs)" 0
logenv; mkdir -p "$H/Library"; touch "$H/Library/Logs"; run --only clash; want '建不了日志时照常运行' "$RC" 3; has '提示' '这次不记录，继续安装'

logenv; echo 0 > "$S/uid"; run --only clash; want '用 root 运行时不建日志目录' "$RC $([ -e "$H/Library/Logs" ] && echo 建了 || echo 没建)" '3 没建'

# 有键盘和屏幕：经 script 重新启动
tty_run() { OUT=$(clean /usr/bin/expect -c "set timeout 20; spawn /bin/bash $ROOT/install.sh $1; $2; puts \"rc=[lindex [wait] 3]\"" 2>&1); }
logenv; tty_run '--only clash' 'expect eof'; has '终端里退出码不变' 'rc=3'; want '终端里有日志' "$(thelog | grep -c '不是管理员')" 1
# 一直走到结尾：不装 Clash，不建账号
logenv; admin; PW=s3cret-pw
# 这个替身像 sudo 那样不回显地问密码，并报出它看到的内部变量
stub agent-net-guard-setup 'read -rs -p "测试密码:" p < /dev/tty; echo "收到 ${#p} 个字，标记=${AI_TOOLKIT_LOG-未设置}"'
ask='while 1 { expect -re {\[Y/n\]} { send "n\r" } -re {\[y/N\]} { send "n\r" } -re {直接回车跳过：} { send "\r" } -re {测试密码:} { sleep 0.3; send "'"$PW"'\r" } eof { break } timeout { puts HANG; close; break } }'
tty_run '' "$ask"; hasnt '终端里提问能回答' HANG; has '答“否”生效' '已选择不安装 Clash'; has '走到结尾' '运行结束'; has '列出没装的' 'bash install.sh --only clash（Clash 这次选了不装，或按默认没有装）'
hasnt '没有用到本机的命令' "$HOME/.local/"; has '子命令看不到内部变量，密码收到了' '收到 9 个字，标记=未设置'
want '密码不在日志里' "$(thelog | grep -c "$PW") $(thelog | grep -c '收到 9 个字')" '0 1'
# 下载时按 Control+C；同时核对带空格的参数在重新启动后原样传到
logenv; admin; fake_curl; src; plan slow; mkdir -p "$T/c/配置 1"; touch "$T/c/配置 1/profiles.yaml"
tty_run "--only clash --clash-url $U --clash-config {$T/c/配置 1}" 'expect -re {\[进度\].*KB/秒}; sleep 1; send "\003"; expect eof'
has '带空格的参数原样传到' '安装 Clash Verge'; has 'Control+C 有提示' '[中断] 停在'; has 'Control+C 的退出码' 'rc=130'; want 'Control+C 后没有残留进程，已下载的保留' "$(running) $(partial)" '无 1'
# 没有键盘、没有 --yes：限时内结束，不能卡在提问上。装 Clash 缺省为“是”，查不到版本就停
logenv; admin
SECONDS=0; run; want '没有键盘时不会卡住' "$RC $([ "$SECONDS" -lt 15 ] && echo 快 || echo 慢)" '1 快'
# 停在第一个提问时强制结束记录程序，已经输出的都在
logenv; admin
OUT=$(clean /usr/bin/expect -c "set timeout 20; set p [spawn /bin/bash $ROOT/install.sh]; expect -re {\[Y/n\]}; exec kill -9 \$p; exit" 2>&1); sleep 0.5
want '强制结束后日志仍在' "$(thelog | grep -c '是否安装 Clash')" 1; n=0; for p in $(sort -u "$S/ppid"); do if kill -0 "$p" 2>/dev/null; then n=$((n + 1)); fi; done; want '强制结束后没有残留进程' "$n $([ -s "$S/ppid" ] && echo 有记录)" '0 有记录'
;;
misc)
fresh
PRE='id() { if [ "$1" = -Gn ]; then echo "staff admin"; else /usr/bin/id "$@"; fi; }'
part platform_check; want '能写时通过，不留探测目录' "$RC $(ls -A "$T/c/apps")" '0 '
chmod 555 "$T/c/apps"; part platform_check; want '账号是管理员但写不进' "$RC" 3; has '提示重开终端' 'Command+Q'
part 'DRY_RUN=1; platform_check'; want '预览不探测' "$RC" 0; part 'CHECK_ONLY=1; platform_check'; want '只检查不探测' "$RC" 0; chmod 755 "$T/c/apps"

fresh; PRE=''; stub python3-good 'exit 0'; stub python3-bad 'exit 1'; stub sw_vers 'echo 26.1'
stub pipx 'if [ "$1" = environment ]; then cat "$S/py"; else echo "pipx $*"; printf "#!/bin/bash\n" > "$HOME/.local/bin/tool-x"; chmod +x "$HOME/.local/bin/tool-x"; fi'
echo "$H/.local/bin/python3-bad" > "$S/py"; part 'install_pipx_tool tool-x pkg-x'; want 'Python 不能用时停在安装之前' "$RC $(count 'pipx install pkg-x$')" '1 1'; has '报出系统版本' 'macOS 26.1'
echo "$H/.local/bin/python3-good" > "$S/py"; part 'install_pipx_tool tool-x pkg-x'; want 'Python 能用时照常安装' "$RC" 0
: > "$S/py"; rm "$H/.local/bin/tool-x"; part 'install_pipx_tool tool-x pkg-x'; want '看不出用哪个 Python 时不误报' "$RC" 0

# 结尾清单
DONE='agent-net-guard() { :; }; multi-claude() { :; }; multi-codex() { :; }; clash_installed() { return 0; }; has_profile() { return 0; }; real_cmd() { echo /x; }; GUARD_ON=1; KILLSWITCH_BIN=/bin/sh'
fresh; PRE="$DONE; accounts() { echo 'work 1'; }"; part finish; want '都做完' "$RC" 0; has '没有遗留' '没有遗留事项'; hasnt '不提断网开关' '整机断网开关'
PRE="$DONE; accounts() { :; }"; part finish; has '没建账号' 'multi-claude add 名称'; has '没建账号（Codex）' 'multi-codex add 名称'
PRE="$DONE; accounts() { echo 'work 0'; }; PENDING='  multi-claude login work
'"; part finish; has '没登录' 'multi-claude login work（还没登录）'
PRE="$DONE; accounts() { echo 'work 1'; }; GUARD_ON=0; KILLSWITCH_BIN=/none"; part finish; has '守护没打开' '已安装，没有打开'; has '断网开关可选' '可选，没有安装（不影响使用）'
PRE="$DONE; accounts() { echo 'work 1'; }; has_profile() { return 1; }"; part finish; has 'Clash 没有配置' 'Clash 还没有配置'

# “来自互联网”标记：挂载和签名用替身
mark() {
  fresh; mkdir -p "$H/packages"; echo x > "$H/packages/Clash.Verge_2.6.0_aarch64.dmg"
  [ "$1" = 0 ] || xattr -w com.apple.quarantine '0081;0;test;' "$H/packages/Clash.Verge_2.6.0_aarch64.dmg"
  stub spctl '[ ! -e "$S/nospctl" ]'
  PRE='hdiutil() { if [ "$1" = attach ]; then mkdir -p "$CLASH_TMP/mnt/Clash Verge.app/Contents"; echo 2.6.0 > "$CLASH_TMP/mnt/Clash Verge.app/Contents/Info"
      [ '"$1"' = 0 ] || xattr -w com.apple.quarantine "0081;0;test;" "$CLASH_TMP/mnt/Clash Verge.app/Contents/Info"; fi; }
    verify_app() { [ -d "$1" ]; }; app_version() { cat "$1/Contents/Info" 2>/dev/null; }; app_running() { return 1; }; '"${2:-}"
}
flag() { xattr -p com.apple.quarantine "$T/c/apps/Clash Verge.app/Contents/Info" >/dev/null 2>&1 && echo 有 || echo 无; }
mark 0; part install_app; want '没有标记时不问' "$RC $(count '来自互联网')" '0 0'
mark 1; part install_app; want '有标记、没同意：停下，没有装' "$RC $(ls -A "$T/c/apps")" '1 '; has '给出办法' '终端命令重新下载'
YES=1 part install_app; want '--yes 不算同意' "$RC $(ls -A "$T/c/apps")" '1 '
mark 1 'ask_no() { return 0; }'; part install_app; want '同意后去掉标记' "$RC $(flag)" '0 无'
mark 1 'ask_no() { return 0; }'; stub xattr '[ "$1" != -dr ] && exec /usr/bin/xattr "$@"; exit 1'; part install_app; want '标记去不掉时停下，不留拷贝' "$RC $(ls -A "$T/c/apps")" '1 '
mark 1 'ask_no() { return 0; }'; touch "$S/nospctl"; part install_app; want '没通过公证时直接停' "$RC $(ls -A "$T/c/apps")" '1 '; has '说明原因' '没有通过系统的公证核对'
;;
release)
# 在临时仓库里打包；“远端”也是本机目录，查官方信息、挂载、签名都用替身
rel_env() {
  fresh; R="$T/c/repo"; mkdir -p "$R/packages"; G="git -C $R -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c tag.gpgsign=false"
  cp -R "$ROOT/install.sh" "$ROOT/lib" "$ROOT/platforms" "$ROOT/scripts" "$ROOT/.gitignore" "$R/"; mkdir -p "$R/tests/e2e/clash-config"; echo x > "$R/tests/e2e/clash-config/a.yaml"
  git init -q --bare "$T/c/origin"; git init -q -b main "$R"
  $G add -A; $G commit -qm 1; $G tag v9.0.0; $G remote add origin "$T/c/origin"; $G push -q origin main
  echo 旧 > "$R/packages/Clash.Verge_2.5.0_aarch64.dmg"; echo 新 > "$R/packages/Clash.Verge_2.6.0_aarch64.dmg"
  sha "$R/packages/Clash.Verge_2.6.0_aarch64.dmg" > "$S/sha"
  mkdir "$R/clash-config"; echo 凭据 > "$R/clash-config/profiles.yaml"; echo 没跟踪 > "$R/note.txt"
  stub curl 'for a; do case "$a" in
      */releases/tags/v2.6.0) printf "{\"tag_name\":\"v2.6.0\",\"assets\":[{\"name\":\"Clash.Verge_2.6.0_aarch64.dmg\",\"digest\":\"sha256:%s\",\"browser_download_url\":\"https://github.com/x/y.dmg\"}]}" "$(cat "$S/sha")"; exit ;;
      */LICENSE) u="$a" ;; esac; done
    [ -n "${u:-}" ] || exit 22; while [ $# -gt 0 ]; do [ "$1" != -o ] || echo "$(cat "$S/lic" 2>/dev/null || echo GNU GENERAL PUBLIC LICENSE)" > "$2"; shift; done'
  stub hdiutil 'if [ "$1" = attach ]; then d="${!#}/Clash Verge.app/Contents/MacOS"; mkdir -p "$d"
      printf "#!/bin/bash\necho Mihomo Meta v1.2.3 darwin\n" > "$d/verge-mihomo"; printf "#!/bin/bash\necho Mihomo Meta alpha-abc1234 darwin\n" > "$d/verge-mihomo-alpha"; chmod +x "$d"/*; fi'
  stub codesign '[ "$1" != -dv ] || echo "TeamIdentifier=$(cat "$S/team" 2>/dev/null || echo JPH3Z7PPBB)"'
}
rel() { OUT=$(clean /usr/bin/env -u AI_TOOLKIT_PACKAGES /bin/bash "$R/scripts/make_release.sh" "$@" </dev/null 2>&1); RC=$?; }
made() { find "$R/dist" -type f 2>/dev/null | wc -l | tr -d ' '; }
stopped() { want "$1" "$RC $(made)" '1 0'; has "$1：原因" "$2"; }
rel_env; rel v9.0.0; want '打包成功' "$RC $(made)" '0 2'
Z="$R/dist/ai-toolkit-macos-arm64.zip"; want '校验值文件对得上' "$(cd "$R/dist" && shasum -a 256 -c -- *.sha256 >/dev/null 2>&1 && echo 对)" 对
LIST=$(unzip -Z1 "$Z"); inzip() { printf '%s\n' "$LIST" | grep -cF -- "$1"; }
want '只带最新的离线包' "$(inzip .dmg) $(inzip 2.6.0_aarch64.dmg)" '1 1'; want '没跟踪的文件和导出的配置不在包里' "$(inzip note.txt) $(inzip profiles.yaml)" '0 0'
want '带许可证和来源' "$(inzip licenses/clash-verge-rev.txt) $(inzip licenses/mihomo.txt) $(unzip -p "$Z" ai-toolkit/packages/NOTICE.txt | grep -cE 'tree/(v2.6.0|v1.2.3|abc1234)$')" '1 1 3'
# 解开后真的会用包里的 Clash
mkdir "$T/c/un"; unzip -q "$Z" -d "$T/c/un"; echo 'staff admin' > "$S/groups"; stub id 'if [ "$1" = -Gn ]; then cat "$S/groups"; else /usr/bin/id "$@"; fi'
OUT=$(clean /usr/bin/env -u AI_TOOLKIT_PACKAGES /bin/bash "$T/c/un/ai-toolkit/install.sh" --only clash --dry-run </dev/null 2>&1); has '解开后从离线包安装' '安装 Clash Verge 2.6.0，来源：离线包'
rel v9.0.0; want '已有同名文件时不覆盖' "$RC $(made)" '1 2'; has '不覆盖：原因' '已经存在，不覆盖'
rel_env; $G commit -q --allow-empty -m 2; $G tag v9.1.0; rel v9.1.0; stopped '标签没推到 main' '不在 origin 的 main 上'
rel v8.0.0; stopped '没有这个标签' '没有标签 v8.0.0'
rel_env; echo 坏 >> "$R/packages/Clash.Verge_2.6.0_aarch64.dmg"; rel v9.0.0; stopped '校验值不符' '与官方公布的不一致'
rel_env; : > "$S/sha"; rel v9.0.0; stopped '查不到校验值' '查不到 Clash Verge 2.6.0 的官方校验值'
rel_env; echo OTHER > "$S/team"; rel v9.0.0; stopped '签名不对' '没有通过官方签名核对'
rel_env; echo MIT > "$S/lic"; rel v9.0.0; stopped '许可证换了' '不是预期的 GPL'
rel_env; rm "$R"/packages/*.dmg; rel v9.0.0; stopped '没有离线包' '没有离线包'
rel; want '没给标签' "$RC" 2; rel -h; want '帮助' "$RC" 0
;;
esac
echo "[$1] 共 ${N} 项，$([ "$BAD" = 0 ] && echo 全部通过 || echo 有失败)"
exit "$BAD"
