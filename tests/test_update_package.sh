#!/bin/bash
# 测试离线包更新（install.sh --update-package）和安装包的三种来源。
# 前置条件：Apple 芯片的 macOS。不联网、不碰真实的 Clash 和废纸篓：HOME 是临时目录，系统命令用替身，
# 替身放在 $HOME/.local/bin，install.sh 会把它排在 PATH 最前。
# 用法：bash tests/test_update_package.sh            全部用例
#       bash tests/test_update_package.sh -s 目录    只用指定工程目录跑“三种来源”，用来和旧版本对照
set -uo pipefail

usage() { sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'; }
ROOT=$(cd "$(dirname "$0")/.." && pwd); SOURCES_ONLY=0
case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  -s) if [ ! -f "${2:-}/install.sh" ]; then echo '-s 后面要写工程目录，用法见 -h' >&2; exit 2; fi
      ROOT=$(cd "$2" && pwd); SOURCES_ONLY=1 ;;
  '') ;;
  *) echo "不认识的参数：$1，用法见 -h" >&2; exit 2 ;;
esac

export AI_TOOLKIT_DL_SLEEP=0.05 AI_TOOLKIT_DL_BACKOFF=0   # 下载的刷新和重试不用真的等
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
BAD=0; N=0; OUT=''; RC=0
want() { N=$((N + 1)); if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: 期望 $3，实际 $2"; printf '%s\n' "$OUT" | sed 's/^/    /'; BAD=1; fi; }
has() { case "$OUT" in *"$2"*) want "$1" 有 有 ;; *) want "$1" "没有这句：$2" 有 ;; esac; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

# 假安装包就是一个文本文件，内容写着包内应用的版本
pkg() { printf 'app-version=%s\n' "$2" > "$1"; }
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$H/.local/bin/$1"; chmod +x "$H/.local/bin/$1"; }

# 准备一个干净环境：官方最新版是 $1，接口带正确的校验值
fresh() {
  rm -rf "$T/c"; H="$T/c/home"; P="$T/c/packages"; S="$T/c/state"; mkdir -p "$H/.local/bin" "$H/.Trash" "$S"
  pkg "$S/dl" "$1"; api "$1" "$(sha "$S/dl")"
  export S
  stub curl 'echo "$*" >> "$S/curl.log"; out=""; url="${!#}"; prev=""
for a in "$@"; do [ "$prev" = -o ] && out="$a"; prev="$a"; done
if [ -n "$out" ]; then
  if [ -e "$S/dl-broken" ]; then printf half > "$out"; exit 18; fi
  cp "$S/dl" "$out"; exit
fi
case "$url" in
  https://api.github.com/*) cat "$S/api" 2>/dev/null || exit 22 ;;
  *) cat "$S/redirect" 2>/dev/null || exit 22 ;;
esac'
  stub hdiutil 'if [ "$1" = attach ]; then
  while [ "$1" != -mountpoint ]; do case "$1" in *.dmg) f="$1" ;; esac; shift; done
  v=$(sed -n "s/^app-version=//p" "$f"); [ -n "$v" ] || exit 1
  mkdir -p "$2/Clash Verge.app/Contents"; echo "$v" > "$2/Clash Verge.app/Contents/Info"
else echo detach >> "$S/detach.log"; rm -rf "$2/Clash Verge.app"; fi'
  stub codesign 'if [ -e "$S/bad-sign" ]; then echo "invalid signature" >&2; exit 1; fi; [ "$1" != -dv ] || echo "TeamIdentifier=JPH3Z7PPBB" >&2'
  stub defaults 'cat "$2"'
  stub trash '[ ! -e "$S/no-trash" ] || exit 1; mv "$1" "$HOME/.Trash/"'
  stub pgrep 'exit 1'
  # 这两个会影响真实的 Clash，一旦走到就算失败；记录放在各场景目录之外，换场景时不会被清掉
  stub osascript 'echo osascript >> "$S/../../danger"; exit 1'
  stub launchctl 'echo launchctl >> "$S/../../danger"; exit 1'
}
api() {
  printf '{"tag_name":"v%s","assets":[{"name":"Clash.Verge_%s_aarch64.dmg","digest":"sha256:%s","browser_download_url":"https://github.com/o/r/releases/download/v%s/Clash.Verge_%s_aarch64.dmg"}]}' \
    "$1" "$1" "$2" "$1" "$1" > "$S/api"
}
run() { OUT=$(env HOME="$H" AI_TOOLKIT_PACKAGES="$P" CLASH_APP_PATH="$T/c/none.app" /bin/bash "$ROOT/install.sh" "$@" </dev/null 2>&1); RC=$?; }
files() { if [ -d "$P" ]; then (cd "$P" && find . -mindepth 1 | sed 's#^\./##' | LC_ALL=C sort | tr '\n' ' '); else printf 无目录; fi; }
downloads() { grep -c -- ' -o ' "$S/curl.log" 2>/dev/null || true; }
NEW=Clash.Verge_2.7.0_aarch64.dmg; OLD=Clash.Verge_2.6.0_aarch64.dmg

if [ "$SOURCES_ONLY" = 0 ]; then
fresh 2.7.0; run --update-package
want 'U1 没有 packages 目录也能更新' "$RC $(files)" "0 $NEW "
want 'U1 内容是官方的那份' "$(sha "$P/$NEW")" "$(sha "$S/dl")"
want 'U1 用完卸载了安装包' "$(cat "$S/detach.log" 2>/dev/null)" detach

run --update-package
want 'U2 已是最新时跳过' "$RC $(downloads)" '0 1'; has 'U2 提示' '校验值与官方一致'

fresh 2.10.0; mkdir "$P"; pkg "$P/$OLD" 2.6.0; pkg "$P/Clash.Verge_2.9.0_aarch64.dmg" 2.9.0; echo x > "$P/说明.txt"; echo x > "$P/my.dmg"; run --update-package
want 'U3 换成新版，其它文件不动' "$RC $(files)" '0 Clash.Verge_2.10.0_aarch64.dmg my.dmg 说明.txt '
want 'U3 旧版都在废纸篓' "$(ls "$H/.Trash" | tr '\n' ' ')" "$OLD Clash.Verge_2.9.0_aarch64.dmg "

fresh 2.7.0; mkdir "$P"; echo broken > "$P/$NEW"; run --update-package
want 'U4 同版本但损坏时重新下载' "$RC $(sha "$P/$NEW")" "0 $(sha "$S/dl")"

# 以下失败场景都要保住原有离线包，且不留临时文件
kept() { want "$1：失败退出且原离线包不变" "$RC $(files) $(sha "$P/$OLD")" "1 $OLD  $K"; has "$1：说明原因" "$2"; }
old_only() { fresh 2.7.0; mkdir "$P"; pkg "$P/$OLD" 2.6.0; K=$(sha "$P/$OLD"); }
old_only; api 2.7.0 "$(printf '%064d' 0)"; run --update-package; kept 'U5 校验值不符' '校验值与官方公布的不一致'
old_only; touch "$S/bad-sign"; run --update-package; kept 'U5 签名不对' '没有通过官方签名核对'
want 'U5 签名不对时也卸载了安装包' "$(cat "$S/detach.log" 2>/dev/null)" detach
old_only; pkg "$S/dl" 2.5.0; api 2.7.0 "$(sha "$S/dl")"; run --update-package; kept 'U5 包内版本不符' '安装包里的版本是 2.5.0'
old_only; touch "$S/dl-broken"; run --update-package; kept 'U5 下载中断' '下载失败'
old_only; rm "$S/api"; run --update-package; kept 'U6 查不到最新版' '查不到最新版本'

old_only; rm "$S/api"; printf 'HTTP/2 302\r\nlocation: https://github.com/o/r/releases/tag/v2.7.0\r\n' > "$S/redirect"; run --update-package
want 'U7 只有跳转地址也能更新' "$RC $(files)" "0 $NEW "
run --update-package; want 'U7 同版本跳过' "$RC $(downloads)" '0 1'; has 'U7 说明只比了版本' '只比较了版本号'

fresh 2.6.0; mkdir "$P"; pkg "$P/$NEW" 2.7.0; run --update-package
want 'U8 本地更新时不降级' "$RC $(files)" "0 $NEW "; has 'U8 提示' '还新'

fresh 2.7.0; run --update-package --dry-run
want 'U9 预览不建目录不下载' "$RC $(files) $(downloads)" '0 无目录 0'; has 'U9 提示' '[预览] 将执行：下载'

fresh 2.7.0; mkdir "$T/conf"; touch "$T/conf/profiles.yaml"
for a in --check --force-import '--only clash' '--clash-url https://e.com/a.dmg' "--clash-config $T/conf" '--claude a' '--codex a' '--lang zh'; do
  # shellcheck disable=SC2086  # 选项和值要拆成两个参数
  run --update-package $a; r1=$RC; run $a --update-package; want "U10 不能和 $a 同用" "$r1 $RC $(files)" '2 2 无目录'
done

fresh 2.7.0; stub id '[ "$1" = -Gn ] && echo staff || /usr/bin/id "$@"'; run --update-package
want '不是管理员也能更新' "$RC $(files)" "0 $NEW "
run --only clash; want '不是管理员仍不能安装' "$RC" 3

old_only; touch "$S/no-trash"; run --update-package
want 'U11 旧版移不走只提醒' "$RC $(files)" "0 $OLD $NEW "; has 'U11 提示' '可以手动删除'
fi

# 安装 Clash 的三种来源。只调用“装应用”这一步：后面的装服务会动真实的系统服务，由端到端测试覆盖
install_only() {
  OUT=$(env HOME="$H" CLASH_APP_PATH="$T/c/Clash Verge.app" PATH="$H/.local/bin:$PATH" SRC="$ROOT" PKG="$P" URL="${1:-}" /bin/bash -c '
    set -Eeuo pipefail; DRY_RUN=0; ASSUME_YES=1; CHECK_ONLY=0; UPDATE_PACKAGE=0; CLASH_URL="$URL"; PKG_DIR="$PKG"
    . "$SRC/lib/common.sh"; [ ! -f "$SRC/lib/download.sh" ] || . "$SRC/lib/download.sh"; . "$SRC/platforms/macos-arm64.sh"; trap platform_cleanup EXIT; install_app' </dev/null 2>&1); RC=$?
}
app() { cat "$T/c/Clash Verge.app/Contents/Info" 2>/dev/null || printf 没装; }
fresh 2.7.0; mkdir "$P"; pkg "$P/$OLD" 2.6.0; install_only
want 'R1 离线包优先，不联网' "$RC $(app) $([ -e "$S/curl.log" ] && echo 联网)" '0 2.6.0 '
install_only; has 'R1 重跑时跳过' '不低于离线包的 2.6.0'
pkg "$P/$NEW" 2.7.0; install_only; want 'R1 离线包更新后升级' "$RC $(app)" '0 2.7.0'
rm "$P/$NEW"; install_only; want 'R1 不降级' "$RC $(app)" '0 2.7.0'
fresh 2.7.0; mkdir "$P"; pkg "$P/$OLD" 2.6.0; install_only 'https://e.com/Clash.Verge_2.7.0_aarch64.dmg?x=1'
want 'R1 指定地址优先' "$RC $(app)" '0 2.7.0'; has 'R1 来源提示' '来源：指定地址'
fresh 2.7.0; install_only; want 'R1 没有离线包时用 GitHub' "$RC $(app)" '0 2.7.0'; has 'R1 核对校验值' '校验值与官方一致'
fresh 2.7.0; touch "$S/bad-sign"; install_only; want 'R1 签名不对时拒装' "$RC $(app)" '1 没装'
fresh 2.7.0; rm "$S/api"; install_only; want 'R1 查不到版本时失败' "$RC $(app)" '1 没装'

want '全程没有碰真实 Clash' "$([ -e "$T/danger" ] && echo 碰了 || echo 没碰)" 没碰

echo "共 ${N} 项，$([ "$BAD" = 0 ] && echo 全部通过 || echo 有失败)"
exit "$BAD"
