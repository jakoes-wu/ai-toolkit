#!/bin/bash
# 测试下载、慢速提示、安装日志、命令行工具、三个工具与 Codex 的安装、权限探测、结尾清单、断网开关、发布打包。
# 前置条件：Apple 芯片的 macOS，有系统自带的 expect。不联网、不用 sudo、不碰真实的 Clash：HOME 是临时目录，系统命令用替身。
# 用法：bash tests/test_install_experience.sh          全部，各组同时跑，约半分钟
#       bash tests/test_install_experience.sh 组名     只跑一组：download watch base log misc killswitch ksedge release
set -uo pipefail

usage() { sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'; }
ROOT=$(cd "$(dirname "$0")/.." && pwd); GROUPS_ALL='download watch base log misc killswitch ksedge release'
case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  '') d=$(mktemp -d); pids=''; bad=0
      for g in $GROUPS_ALL; do /bin/bash "$0" "$g" > "$d/$g" 2>&1 & pids="$pids $g:$!"; done
      for x in $pids; do wait "${x#*:}" || bad=1; cat "$d/${x%%:*}"; done
      rm -rf "$d"; exit "$bad" ;;
  download|watch|base|log|misc|killswitch|ksedge|release) ;;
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
  OUT=$(env HOME="$H" PATH="$H/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin" ROOT="$ROOT" CLASH_APP_PATH="$T/c/apps/Clash Verge.app" PRE="$PRE" ${PTY:+/usr/bin/script -q /dev/null} ${SIG:+"$H/.local/bin/sigdef"} /bin/bash -c '
    set -Eeuo pipefail; DRY_RUN=0; ASSUME_YES='"${YES:-0}"'; CHECK_ONLY=0; UPDATE_PACKAGE=0; SETUP_COMPLETION=0; KILLSWITCH='"${KS_ONLY:-0}"'; CLASH_URL=""; ONLY="${ONLY:-}"
    PKG_DIR="$HOME/packages"; LOCAL_BIN="$HOME/.local/bin"; GUARD_ON=0; PENDING=""; ZSHRC="$HOME/.zshrc"; GUARD_DIR="$HOME/guard"
    . "$ROOT/lib/common.sh"; . "$ROOT/lib/download.sh"; . "$ROOT/platforms/macos-arm64.sh"; . "$ROOT/lib/tools.sh"; . "$ROOT/lib/killswitch.sh"
    trap "download_cleanup; platform_cleanup; killswitch_cleanup" EXIT; eval "$PRE"
    '"$1" </dev/null 2>&1); RC=$?
}

# 运行真实的 install.sh 用的环境
logenv() { fresh; mkdir -p "$T/c/pkg"; stub id 'echo "$PPID" >> "$S/ppid"; if [ "$1" = -Gn ]; then cat "$S/groups" 2>/dev/null || echo staff; elif [ "$1" = -u ] && [ -e "$S/uid" ]; then cat "$S/uid"; else /usr/bin/id "$@"; fi'; }
# 账号换成管理员，四个工具都用什么也不做的替身装好
admin() {
  local i
  echo 'staff admin' > "$S/groups"; stub curl 'exit 7'
  for i in agent-net-guard-setup claude codex; do stub "$i" 'exit 0'; done
  stub agent-net-guard 'echo 替身; exit 1'
  for i in multi-claude multi-codex; do stub "$i" 'if [ "$1" = list ]; then echo "{\"accounts\":[]}"; fi'; done
}
run() { OUT=$(clean /bin/bash "$ROOT/install.sh" "$@" </dev/null 2>&1); RC=$?; }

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
# 等提示出现再结束：机器忙时进度刷新很慢，固定等 1 秒会误报失败
for _ in $(seq 100); do if grep -q '秒没有新数据' "$T/slow.log"; then break; fi; sleep 0.2; done
kill -TERM "$p"; wait "$p"; OUT=$(cat "$T/slow.log")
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
base)
# as_root 只记录；系统命令用替身
base_env() {
  fresh
  stub xcode-select 'case "$1" in -p) [ -e "$S/clt" ] ;; --install) echo popup >> "$S/root"; touch "$S/clt" ;; esac'
  stub softwareupdate '[ ! -e "$S/label" ] || echo "* Label: Command Line Tools for Xcode 26.5-26.5"'
  PRE='CLT_DIR=$S/CLT; CLT_FLAG=$S/flag; CLT_SLEEP=0.1
    as_root() { echo "${*/$HOME/~}" >> "$S/root"; case "$1" in
      */softwareupdate) mkdir -p "$CLT_DIR/usr/bin"; printf "#!/bin/bash\n" > "$CLT_DIR/usr/bin/python3"; chmod +x "$CLT_DIR/usr/bin/python3"; touch "$S/clt" ;; esac; }'
}
root_did() { if [ -f "$S/root" ]; then grep -c "$1" "$S/root"; else echo 0; fi; }
base_env; touch "$S/clt"; part platform_base; want '命令行工具已装时跳过' "$RC $(root_did .)" '0 0'; has '跳过提示' '命令行工具已安装'
base_env; touch "$S/label"; part platform_base; want '用系统更新装命令行工具' "$RC $(root_did 'softwareupdate -i Command Line Tools for Xcode 26.5-26.5') $(root_did popup)" '0 1 0'
want '临时标记已删' "$([ -e "$S/flag" ] && echo 还在 || echo 已删)" 已删
base_env; part platform_base; want '没有键盘时不等窗口' "$RC $(root_did popup)" '1 0'; has '给出命令' 'xcode-select --install'
# 系统更新装不上：弹出系统窗口，原地等它装完
base_env; stub xcode-select 'case "$1" in -p) [ -e "$S/clt" ] ;; --install) echo popup >> "$S/root"
  (sleep 2; mkdir -p "$S/CLT/usr/bin"; printf "#!/bin/bash\n" > "$S/CLT/usr/bin/python3"; chmod +x "$S/CLT/usr/bin/python3"; touch "$S/clt") >/dev/null 2>&1 & ;; esac'
PTY=1 part platform_base; want '弹窗口后等到装完' "$RC $(root_did popup)" '0 1'; has '等待时报进度' '等命令行工具装完，已 1 分钟'; has '装完自动继续' '[完成] 命令行工具已安装'

# 三个工具。替身 Python：建环境时放两条命令和一个替身环境 Python；$S/pybad 存在时环境里的 Python 不能用
py_env() {
  fresh; mkdir -p "$S/CLT/usr/bin"; PRE='CLT_DIR=$S/CLT'
  cat > "$S/envpy" <<'PY'
#!/bin/bash
case "$*" in
  *'import pip'*) [ ! -e "$S/pybad" ] ;;
  *'install --index-url'*) echo "装 ${!#}：$*"; [ ! -e "$S/pipfail" ] || exit 1
    for i in "${!#}" "${!#}-extra"; do printf '#!/bin/bash\necho run\n' > "$(dirname "$0")/$i"; chmod +x "$(dirname "$0")/$i"; done ;;
esac
PY
  cat > "$S/CLT/usr/bin/python3" <<'PY'
#!/bin/bash
case "$*" in
  *'import ensurepip'*) [ ! -e "$S/nopy" ] ;;
  *version_info*) [ ! -e "$S/oldpy" ] ;;
  *venv*) echo "建 $*"; d="${!#}"; case "$*" in *--clear*) rm -rf "$d" ;; esac; mkdir -p "$d/bin"; cp "$S/envpy" "$d/bin/python3"; chmod +x "$d/bin/python3"
    touch "$d/bin/pip3" "$d/bin/activate"; chmod +x "$d/bin/pip3"; rm -f "$S/pybad" ;;
esac
PY
  chmod +x "$S/CLT/usr/bin/python3"
}
# 中断留下的半个环境里有多余的文件，--clear 才会清掉
left() { [ -e "$H/.local/share/ai-toolkit/envs/tool-x/junk" ] && echo 还在 || echo 清了; }
bins() { find "$H/.local/bin" -mindepth 1 | sed 's#.*/##' | sort | tr '\n' ' '; }
T1='install_py_tool tool-x tool-x'
py_env; part "$T1"; want '装好，只链接工具自己的命令' "$RC $(bins)" '0 tool-x tool-x-extra '; hasnt '没有误报失败' '[失败]'; has '用官方源、不读用户的 pip 设置' '--isolated --disable-pip-version-check install --index-url https://pypi.org/simple tool-x'
want '命令能运行' "$("$H/.local/bin/tool-x")" run
part "$T1"; want '再次运行时跳过' "$RC $(count '^建')" '0 0'; has '跳过提示' 'tool-x 已安装'
touch "$S/pybad"; part 'tool_ready tool-x || echo 坏了'; has '能看出环境坏了' 坏了; part "$T1"; want '环境坏了会重装' "$RC $(count '^建') $(count '\[完成\]')" '0 1 1'
py_env; mkdir -p "$H/.local/share/ai-toolkit/envs/tool-x"; touch "$H/.local/share/ai-toolkit/envs/tool-x/junk"; part "$T1"; want '中断留下的半个环境会清掉重建' "$RC $(left)" '0 清了'
# 让第二次建链接时出错：用来判断“已安装”的那条必须还没有，重跑才会补齐
py_env; PRE="$PRE; n=0; ln() { n=\$((n + 1)); [ \$n -lt 2 ] && /bin/ln \"\$@\"; }"; part "$T1"; want '链接到一半中断时不算装好' "$RC $(bins)" '1 tool-x-extra '
py_env; stub tool-x 'echo old'; part "$T1"; want '别的方式装的不动' "$RC $(count '^建') $("$H/.local/bin/tool-x")" '0 0 old'
py_env; stub tool-x-extra 'echo mine'; part "$T1"; want '同名的普通文件不覆盖' "$RC $("$H/.local/bin/tool-x-extra")" '0 mine'; has '有提醒' '是别的文件，没有覆盖'
py_env; touch "$S/pipfail"; part "$T1"; want '安装失败时停下，没有留下命令' "$RC $(bins)" '1 '; rm "$S/pipfail"; part "$T1"; want '失败后重跑能装好' "$RC $(bins)" '0 tool-x tool-x-extra '
py_env; touch "$S/oldpy"; part "$T1"; want 'Python 太旧时停在安装之前' "$RC $(count '^建')" '3 0'; has '说明怎么办' '更新命令行工具'
py_env; touch "$S/nopy"; part "$T1"; want 'Python 不能运行时停下' "$RC $(count '^建')" '3 0'; has '提到 Xcode' '同意许可'

# Codex。替身官方脚本按真脚本的方式下载：地址、参数都一样
CX=https://releases.openai.com/codex/releases/0.180.0/codex-package-aarch64-apple-darwin.tar.gz
codex_env() {
  fresh; fake_curl; src; PRE=''
  printf '{"tag_name":"rust-v0.180.0","assets":[{"name":"codex-package-aarch64-apple-darwin.tar.gz","digest":"sha256:%s","browser_download_url":"%s"}]}' "$(sha "$S/src")" "$CX" > "$S/api"
  cat > "$S/installer" <<'SH'
echo "目录=$CODEX_HOME 不提问=$CODEX_NON_INTERACTIVE 装到=${CODEX_INSTALL_DIR:-缺省} 版本=${CODEX_RELEASE:-缺省} 后台=${CODEX_INSTALL_DAEMON_ONLY:-缺省} 来源=${CODEX_INSTALLER_USE_RELEASES_OPENAI_COM:-缺省}"
[ ! -e "$S/instfail" ] || exit 9
curl -fsSL --connect-timeout 10 --max-time 300 "$(cat "$S/wanturl")" -o "$HOME/pkg" || exit 1
echo "拿到 $(shasum -a 256 "$HOME/pkg" | cut -d' ' -f1)"
[ -e "$S/nocodex" ] || { printf '#!/bin/bash\n' > "$HOME/.local/bin/codex"; chmod +x "$HOME/.local/bin/codex"; }
SH
  echo "$CX" > "$S/wanturl"
  mv "$H/.local/bin/curl" "$H/.local/bin/curl-real"
  # 安装脚本本身也经 curl 下载，单独给
  stub curl 'case "$*" in
  *chatgpt.com/codex/install.sh*) [ ! -e "$S/noinst" ] || exit 7; cp "$S/installer" "${!#}" ;;
  *api.github.com*) cat "$S/ghapi" 2>/dev/null || exit 22 ;;
  *) exec curl-real "$@" ;; esac'
}
tmps() { find "$T/c/tmp" -mindepth 1 2>/dev/null | wc -l | tr -d ' '; }
cx() { mkdir -p "$T/c/tmp"; TMPDIR="$T/c/tmp" part platform_install_codex; }
reqs() { requests 2>/dev/null; }
codex_env; cx; want '用上已经下好的包' "$RC $(reqs) $(count "拿到 $(sha "$S/src")")" '0 1 1'; has '核对过校验值' '校验值与官方一致'; want '装完没有留下缓存和临时文件' "$(cache) $(tmps)" '0 0'
has '装到固定目录、不提问' "目录=$H/.local/share/ai-toolkit/codex 不提问=1"
codex_env; export CODEX_HOME=/x CODEX_INSTALL_DIR=/y CODEX_RELEASE=0.1.0 CODEX_INSTALL_DAEMON_ONLY=1 CODEX_INSTALLER_USE_RELEASES_OPENAI_COM=0; cx; unset CODEX_INSTALL_DAEMON_ONLY CODEX_INSTALLER_USE_RELEASES_OPENAI_COM CODEX_HOME CODEX_INSTALL_DIR CODEX_RELEASE; has '不受用户环境变量影响' "目录=$H/.local/share/ai-toolkit/codex 不提问=1 装到=缺省 版本=缺省 后台=缺省 来源=缺省"
codex_env; echo "${CX/0.180.0/0.181.0}" > "$S/wanturl"; cx; want '官方刚换新版时由官方脚本下载' "$RC $(reqs)" '0 2'
codex_env; mv "$S/api" "$S/ghapi"; cx; want '下载站查不到时用 GitHub 的信息' "$RC $(reqs)" '0 1'
codex_env; rm "$S/api"; cx; want '都查不到时由官方脚本下载' "$RC $(reqs)" '0 1'; has '说明没有进度' '改由官方脚本自己下载'
codex_env; touch "$S/instfail"; cx; want '官方脚本失败时停下，保留下好的包' "$RC $(cache) $(tmps)" '1 1 0'; has '报退出码' '退出码 9'
codex_env; touch "$S/nocodex"; cx; want '没真正装上时保留下好的包' "$RC $(cache)" '0 1'
codex_env; sed -i '' '2s/^/sleep 1; /' "$S/installer"; cx; has '官方脚本运行久了会报用时' '[进度] Codex 还在进行，已 1 分钟'
codex_env; touch "$S/noinst"; cx; want '取不到官方脚本时停下' "$RC $(tmps)" '1 0'; has '提示换节点' '换个节点'

# 终端的 PATH：装了 Homebrew 才带它的目录
fresh; PRE='PKG_BIN=$S/brewbin; MARK_BEGIN="# >>> t"; MARK_END="# <<< t"'; part 'setup_path; cat "$ZSHRC"'; want '没有 Homebrew 时不写它的目录' "$RC $(count brewbin)" '0 0'; has '写了自己的目录' 'export PATH="$HOME/.local/bin:$PATH"'
part setup_path; has '再次运行时跳过' '新开终端的 PATH 已正确'
mkdir "$S/brewbin"; printf '#!/bin/bash\n' > "$S/brewbin/brew"; chmod +x "$S/brewbin/brew"; part 'setup_path; cat "$ZSHRC"'; want '有 Homebrew 时补上' "$RC" 0; has '带它的目录' "export PATH=\"\$HOME/.local/bin:$S/brewbin:\$PATH\""
;;
log)
# 用真实的 install.sh 走到会停下的地方：--only clash 且不是管理员，退出码 3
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
stub agent-net-guard-setup '[ "$1" != --version ] || { echo x 0.4.1; exit; }; read -rs -p "测试密码:" p < /dev/tty; echo "收到 ${#p} 个字，标记=${AI_TOOLKIT_LOG-未设置}"'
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

stub sw_vers 'echo 12.7.6'; part platform_check; want '系统低于 macOS 13 只提醒' "$RC" 0; has '提醒' 'Claude Code 要求 macOS 13 以上，这台电脑是 12.7.6'
stub sw_vers 'echo 13.0'; part platform_check; hasnt '13 不提醒' '要求 macOS'; stub sw_vers 'echo 26.1'; part platform_check; hasnt '26.1 不提醒' '要求 macOS'

# 工具环境坏了：文件还在，但跑不起来
broken() { logenv; admin; rm "$H/.local/bin/multi-codex"; d="$H/.local/share/ai-toolkit/envs/multi-codex/bin"; mkdir -p "$d"; for i in python3 multi-codex; do printf '#!/bin/bash\nexit 1\n' > "$d/$i"; chmod +x "$d/$i"; done; ln -s "$d/multi-codex" "$H/.local/bin/multi-codex"; }
broken; run --check --only multi-codex; want '只检查时报不通过' "$RC" 1; has '说明怎么修' 'multi-codex 装了但不能用'
broken; run --dry-run --only multi-codex; want '预览不会中途报错' "$RC" 0; hasnt '没有误报' '[失败]'; has '预览会重装' '将执行：安装 multi-codex'

# 结尾清单
DONE='agent-net-guard() { :; }; multi-claude() { :; }; multi-codex() { :; }; clash_installed() { return 0; }; has_profile() { return 0; }; real_cmd() { echo /x; }; GUARD_ON=1; KILLSWITCH_BIN=/bin/sh; ks_get() { case "$1" in intent) echo on ;; dns_guard.enabled) echo true ;; esac; }'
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
killswitch|ksedge)
# 假的断网开关：程序、安装脚本、状态文件都在临时目录，sudo 换成直接运行。$S/ans 每行是一次“默认否”提问的回答，用完后都答否
ks_env() {
  fresh; K="$H/ks"; mkdir -p "$K/pkg" "$K/data" "$K/state"; echo x > "$K/data/clash-verge.yaml"; : > "$S/ans"; echo 0.4.2 > "$S/ver"
  cat > "$K/pkg/killswitch-root" <<'KS'
#!/bin/bash
[ "$1" = selfcheck ] || echo "$*" >> "$S/ks"; K="$HOME/ks"
get() { cat "$S/st.$1" 2>/dev/null || echo "$2"; }
save() { printf '{"intent":"%s","result":"%s","clash_config":"%s","allow":[%s],"dns_guard":{"enabled":%s},"checked_at":%s}' "$(get intent off)" "$(get result ok)" "$(get conf missing)" "$(get allow '')" "$(get dns false)" "$(date +%s)" > "$K/status"; }
case "$*" in
  selfcheck) ;;
  'config set-lang '*) ;;
  'config set-clash-user '*) echo ok > "$S/st.conf" ;;
  reload) [ ! -e "$S/noyes" ] || { echo 已取消; exit 1; }; echo '{"ip":"192.0.2.1"}' > "$S/st.allow"; echo x > "$K/state/allow.json" ;;
  on) [ ! -e "$S/onfail" ] || { echo 开不了 >&2; exit 1; }; echo on > "$S/st.intent" ;;
  off) n=$(get offfail 0); if [ "$n" -gt 0 ]; then echo $((n - 1)) > "$S/st.offfail"; exit 1; fi; echo off > "$S/st.intent" ;;
  'config dns-guard on '*) [ ! -e "$S/dnsfail" ] || exit 1; echo true > "$S/st.dns" ;;
  'config dns-guard off') [ ! -e "$S/dnsstuck" ] || exit 1; echo false > "$S/st.dns" ;;
  *) exit 2 ;;
esac
save
KS
  echo '<plist/>' > "$K/pkg/io.github.jakoes-wu.clash-killswitch.plist"
  cat > "$K/pkg/install-root.sh" <<'KS'
[ ! -e "$S/insthalf" ] || half=1; echo 安装 >> "$S/ks"; d="$HOME/ks/lib/clash-killswitch"; mkdir -p "$d"
cat "$HOME/ks/stg/killswitch-root" > "$d/killswitch-root"; chmod 755 "$d/killswitch-root"
cat "$HOME/ks/stg/io.github.jakoes-wu.clash-killswitch.plist" > "$HOME/ks/plist"; [ -z "${half:-}" ] || exit 5; rm -rf "$HOME/ks/stg"; "$d/killswitch-root" selfcheck
KS
  stub agent-net-guard-setup 'case "$1" in --version) echo "agent-net-guard-setup $(cat "$S/ver")" ;;
  killswitch-files) for f in killswitch-root io.github.jakoes-wu.clash-killswitch.plist install-root.sh; do cp "$HOME/ks/pkg/$f" "$3/$f"; echo "  $(shasum -a 256 "$3/$f" | cut -d" " -f1)  $3/$f"; done; echo; echo "  SRC=$3"; if [ -e "$S/tamper" ]; then echo 坏 >> "$3/killswitch-root"; fi ;;
  install-shim) echo "$*" >> "$S/shim" ;; esac'
  # 确认能上网用的 curl；$S/neterr 在时不通
  stub sigdef 'exec /usr/bin/perl -e '"'"'$SIG{INT} = $SIG{QUIT} = "DEFAULT"; exec @ARGV'"'"' "$@"'   # 后台跑的测试会忽略 Control+C，要还原
  stub kcurl 'echo "$*" >> "$S/net"; [ ! -e "$S/slow" ] || sleep 2
    if [ -s "$S/sig" ]; then up=$(ps -o ppid= -p "$PPID"); kill -"$(cat "$S/sig")" "$PPID" $up; fi; [ ! -e "$S/neterr" ]'
  PRE='KILLSWITCH_BIN="$HOME/ks/lib/clash-killswitch/killswitch-root"; KS_LIBEXEC="$HOME/ks/lib"; KS_STG="$HOME/ks/stg"; KS_PLIST="$HOME/ks/plist"; KS_STATUS="$HOME/ks/status"
    KS_CLT_PY=/bin/sh; KS_SLEEP=0.02; DATA="$HOME/ks/data"
    KS_ROOT_SCRIPT=$(printf "%s" "$KS_ROOT_SCRIPT" | sed -e "s|^KS=.*|KS=$KILLSWITCH_BIN|" -e "s|^ALLOW=.*|ALLOW=$HOME/ks/state/allow.json|" -e "s|/usr/bin/curl|$HOME/.local/bin/kcurl|" -e "s|/bin/sleep 2|:|")
    as_root() { if [ "$1" = -v ]; then [ ! -e "$S/nopw" ]; else "$@"; fi; }
    clash_ready() { CLASH_REASON="Clash 没有运行"; [ ! -e "$S/noclash" ]; }; exit_ip() { [ -e "$S/noip" ] || echo 192.0.2.9; }
    ask_no() { local a; a=$(head -1 "$S/ans"); sed -i "" 1d "$S/ans"; echo "问：$1 → ${a:-n}"; [ "${a:-n}" = y ]; }; ks_can_ask() { [ ! -e "$S/nokey" ]; }
    read() { [ ! -e "$S/eof" ] || return 1; builtin read "$@" || eval "$2="; }'   # 没有键盘，当作直接回车
}
answers() { printf '%s\n' "$@" > "$S/ans"; }
ks() { : > "$S/ks"; KS_ONLY=1 part 'setup_killswitch; ks_finish'; }
did() { tr '\n' '|' < "$S/ks"; }
st() { plutil -extract "$1" raw -o - "$K/status" 2>/dev/null || echo 无; }
ME=$(id -un); SETUP="config set-lang zh|config set-clash-user $ME|reload|"
installed() { ks_env; answers y n; ks; }   # 已装好、设置完、没有打开

if [ "$1" = killswitch ]; then
ks_env; ks; want '都按默认：不装' "$RC $(did)" '0 '; has '说明后果' '整台电脑都上不了外网'
ks_env; answers y n; ks; want '只装不开' "$RC $(did) $(st intent)" "0 安装|$SETUP off"; hasnt '没打开就不问查号码保护' '是否打开查号码保护'
want '临时目录和暂存目录都清掉' "$(ls -d "$K/stg" 2>/dev/null | wc -l | tr -d ' ')" 0
answers y y; ks; want '重跑：跳过安装，两个都开' "$RC $(did) $(st intent) $(st dns_guard.enabled)" '0 on|config dns-guard on 1.1.1.1 8.8.8.8| on true'; has '提前给出关闭命令' "killswitch-root off"
ks; want '都做完后重跑什么也不做' "$RC $(did)$(count '^问：')" '0 0'
want '确认上网时不走代理、不读用户的 curl 设置' "$(grep -vc -- '^-q .*--noproxy \*' "$S/net")" 0
ks_env; mkdir "$K/tmp"; PRE="$PRE; mktemp() { echo x >> \"\$S/mk\"; /usr/bin/mktemp -d \"\$HOME/ks/tmp/t.XXXXXX\"; }"; answers y y y; ks; want '一次全部打开' "$RC $(st intent) $(st dns_guard.enabled)" '0 on true'
want '导出两次，临时目录都清掉' "$(wc -l < "$S/mk" | tr -d ' ') $(ls -A "$K/tmp" | wc -l | tr -d ' ')" '2 0'

# 节点地址断网开关认不了：不问、不装。真正的解析规则在 agent-net-guard 里，这里换成一份最小的，端到端测试用真的
ks_env; cat > "$K/pkg/killswitch-root" <<'KS'
LANG = "en"
class KillswitchError(Exception):
    def text(self): return self.args[0] if LANG == "zh" else "not zh"
def parse_clash_yaml(text): return text.split(), [], "utun1024"
def validate_clash(servers, excludes, device):
    for s in servers:
        if not s.strip("'").startswith("192.0.2."): raise KillswitchError("直连名单里有网段\x1b[31m")
    return servers, excludes
def merge_allow(nodes, excludes, extra):
    if len(nodes) > 2: raise KillswitchError("超过上限")
KS
PRE="$PRE; KS_CLT_PY=/usr/bin/python3"
nodes() { echo "$1" > "$K/data/clash-verge.yaml"; answers n; ks; }
nodes "192.0.2.1 hk.example.com 'jp.example.com'"; want '节点是域名：不问不装' "$RC $(did)$(count '^问：')" '1 0'; has '节点是域名：说明' '有 3 个节点，其中 2 个的地址是域名'
nodes '127.0.0.1/32'; want '别的原因：不问不装' "$RC $(did)$(count '^问：')" '1 0'; has '别的原因：用断网开关给的说法，去掉控制字符' '用不了断网开关：直连名单里有网段 [31m。改好 Clash 配置'; hasnt '别的原因：不让人换订阅' '订阅'
nodes '192.0.2.1 192.0.2.2 192.0.2.3'; has '地址太多：先说明' '用不了断网开关：超过上限'
nodes "192.0.2.1 '192.0.2.2'"; has '节点都是 IP：照常问' '问：是否安装整机断网开关'
LC_ALL=C nodes '127.0.0.1'; has '终端不是中文环境也能说明' '直连名单里有网段'
echo 'raise SystemExit(3)' > "$K/pkg/killswitch-root"; nodes hk.example.com; has '查不出来时照常问' '问：是否安装整机断网开关'
echo 'class KillswitchError(Exception): pass
def parse_clash_yaml(text): raise KillswitchError(text)' > "$K/pkg/killswitch-root"; nodes 127.0.0.1; has '拿不到原因时照常问' '问：是否安装整机断网开关'
PRE="$PRE; ks_node_problem() { echo '其它 原因'; }"; answers n; part 'setup_killswitch; ks_optional; echo "没做成 $KS_FAILED"'
want '完整安装时只说明，结尾不再建议去装' "$RC $(count '^问：')$(count '暂不处理断网开关')$(count '可选，没有安装')$(count '没做成 0')" '0 0101'

installed; answers y; touch "$S/neterr"; ks; want '打开后不通：自动关回' "$RC $(did) $(st intent)" '1 on|off| off'; has '不通：说明' '打开后上不了网，已关回'; hasnt '不通：不接着问' '是否打开查号码保护'
installed; answers y; touch "$S/neterr"; echo 1 > "$S/st.offfail"; ks; want '第一次关回失败，第二次成功' "$RC $(did) $(st intent)" '1 on|off|off| off'; has '最终关回' '已关回'
installed; answers y; touch "$S/neterr"; echo 2 > "$S/st.offfail"; ks; want '两次都关不回' "$RC $(st intent)" '1 on'; has '醒目提示' '[不通过] 断网开关可能仍开着'; has '清单里给关闭命令' 'killswitch-root off（断网开关可能仍开着）'
installed; answers y; touch "$S/onfail"; ks; want '打不开' "$RC $(did) $(st intent)" '1 on|off| off'; has '打不开：说明' '断网开关打不开，已关回'
installed; answers y y; : > "$S/net"; stub kcurl 'echo x >> "$S/net"; [ "$(wc -l < "$S/net")" -le 3 ]'; ks; want '查号码保护不通：只关它，断网开关不动' "$RC $(st intent) $(st dns_guard.enabled)" '1 on false'
installed; answers y; rm "$K/state/allow.json"; ks; want '没有放行名单时不打开' "$RC $(did)" '1 '; has '没有名单：说明' '还没有放行名单'
installed; answers y; touch "$S/nopw"; ks; want '密码没通过时不打开' "$RC $(did)" '1 '
installed; answers y; echo broken > "$S/st.result"; ks; want '打开后自检不正常时提醒' "$RC $(st intent)" '1 on'; has '自检不正常：说明' '自检不正常'
ks; want '重跑时自检仍不正常，不能说做完了' "$RC $(did)$(count '^问：')" '1 0'; hasnt '自检不正常：不说处理完毕' '处理完毕'
for s in INT QUIT; do
  installed; answers y; touch "$S/neterr"; echo 2 > "$S/st.offfail"; echo "$s" > "$S/sig"; SIG=1 ks
  want "确认期间按键中断（${s}）：说清没关回再退出" "$RC $(did) $(count '\[不通过\] 断网开关可能仍开着')" '130 on|off|off| 1'
done
installed; answers y y; touch "$S/dnsfail"; ks; want '查号码保护打不开' "$RC $(st intent) $(st dns_guard.enabled)" '1 on false'; has '打不开：只说查号码保护' '查号码保护打不开，已关回'
installed; answers y y; touch "$S/dnsfail" "$S/dnsstuck"; ks; want '查号码保护关不回' "$RC" 1; has '关不回：给对应的关闭命令' 'config dns-guard off（查号码保护可能仍开着）'
installed; answers y y; touch "$S/eof"; ks; want '填地址时取消就不打开' "$RC $(did)" '0 on|'
installed; answers y n; ks; touch "$S/noip"; answers y; ks; want '开着但上不了网：给关闭命令' "$RC $(did)$(count '急着上网可以先关掉：sudo')" '1 2'

# root 进程被强制结束：看下一轮自检后的状态；$K/status 由后台的假自检刷新
killed() { PRE="$PRE
    KS_ROOT_SCRIPT='$1; kill -9 \$\$'; KS_SLEEP=0.1; (for _ in 1 2 3 4 5 6; do sleep 0.5; \"\$KILLSWITCH_BIN\" selfcheck; done) >/dev/null 2>&1 &"; }
installed; answers y; killed ':'; ks; want '被强制结束、没有打开' "$RC $(count '不通过')" '1 0'; has '被结束：说明' '没有打开（中途被结束'
# 开关已经打开，但状态文件还是打开之前写的：不能据此说“没有打开”
installed; answers y; killed "echo on > \"$S/st.intent\""; ks; want '被强制结束、已经打开' "$RC $(st intent)" '1 on'; has '被结束：提示可能开着' '断网开关可能仍开着'

# 确认上网期间，外面收到结束信号和关窗口信号：root 进程照样做完并关回
installed; answers y; touch "$S/neterr" "$S/slow"; : > "$S/ks"; : > "$S/net"
env HOME="$H" S="$S" /bin/bash -c "$(KS_ONLY=1 part 'printf "%s" "$KS_ROOT_SCRIPT"'; printf '%s' "$OUT")" ks on > /dev/null 2>&1 & p=$!
for _ in $(seq 100); do if [ -s "$S/net" ]; then break; fi; sleep 0.1; done
for s in HUP INT QUIT TERM TSTP; do kill -"$s" "$p"; done; wait "$p"; want '打开期间收到结束信号仍会关回' "$? $(did) $(st intent)" '11 on|off| off'

else
ks_env; answers y; touch "$S/tamper"; ks; want '校验值对不上：不安装，暂存目录删掉' "$RC $(did) $(ls -d "$K/stg" 2>/dev/null)" '1  '; has '校验值不符：说明' 'killswitch-root 的校验值对不上'
ks_env; answers y; touch "$S/noyes"; ks; want '名单没输 yes' "$RC $(st intent)" '1 off'; has '没输 yes：记进清单' '还没有生成放行名单'
P="$PRE"; PRE="$PRE; ks_node_problem() { echo '域名 1 1'; }"; rm "$S/noyes"; answers y; ks; want '没设置完、节点又用不了：不接着问' "$RC $(did)$(count '^问：')" '1 0'; PRE="$P"
answers y n; ks; want '重跑接着做' "$RC $(did) $(st allow)" '0 reload| 1'
ks_env; answers y; touch "$S/noyes"; ks; touch "$S/nokey"; ks; want '没有键盘时不做设置' "$RC $(did)" '1 '
installed; echo '# 新版' >> "$K/pkg/killswitch-root"; ks; want '程序不同、没同意更新' "$RC $(did)" '0 '; has '问更新' '是否更新'
answers y n; ks; want '更新：不重做设置' "$RC $(did)" '0 安装|'
installed; echo invalid > "$S/st.conf"; HOME="$H" "$K/lib/clash-killswitch/killswitch-root" selfcheck; ks; want '设置文件有问题时停下' "$RC $(did)" '1 '; has '设置有问题：说明' '设置文件有问题'
installed; rm "$K/status"; ks; want '后台自检没在运行、没同意重装' "$RC $(did)" '1 '; has '没在运行：说明' '后台自检没有在运行'
answers y n; ks; want '同意后重装' "$RC $(did)" '0 安装|'
ks_env; touch "$S/insthalf"; answers y; ks; want '安装中途失败' "$RC $(did)" '1 安装|'; rm "$S/insthalf"; answers y y n; ks; want '中途失败后重跑能装好' "$RC $(did) $(st allow)" "0 安装|$SETUP 1"
installed; echo '# 新版' >> "$K/pkg/killswitch-root"; touch "$S/insthalf"; answers y; ks; rm "$S/insthalf"; answers y n; ks; want '更新中途失败后马上重跑会重装' "$RC $(did)" '0 安装|'
installed; touch "$S/noclash"; answers y; ks; want 'Clash 不正常时不问打开' "$RC $(did)$(count '^问：')" '1 0'; has '说明原因' 'Clash 没有运行'
installed; touch "$S/noip"; answers y; ks; want '本来就上不了网时不问打开' "$RC $(did)$(count '^问：')" '1 0'

# agent-net-guard 太旧
ks_env; echo 0.4.1 > "$S/ver"; answers y y; ks; want '不是本脚本装的：不替用户升级' "$RC $(did)" '1 '; has '太旧：说明' '请先用原来的方式升级'
old() { ks_env; echo 0.4.1 > "$S/ver"; e="$H/.local/share/ai-toolkit/envs/agent-net-guard/bin"; mkdir -p "$e"; mv "$H/.local/bin/agent-net-guard-setup" "$e/"; ln -s "$e/agent-net-guard-setup" "$H/.local/bin/"
  printf '#!/bin/bash\ncase "$*" in *install\\ -U*) echo %s > "$S/ver" ;; esac\n' "$1" > "$e/python3"; chmod +x "$e/python3"; mkdir -p "$H/guard"; printf '#!/bin/bash\n' > "$H/guard/claude"; chmod +x "$H/guard/claude"; }
old 0.4.2; answers y n; ks; want '没同意升级' "$RC $(did)$(cat "$S/ver")" '0 0.4.1'
old 0.4.2; answers y y n; ks; want '升级后接着装，并更新守护文件' "$RC $(st intent) $(cat "$S/shim")" "0 off install-shim --dir $H/guard"
old 0.4.1; answers y y; ks; want '升级后仍太旧时停下' "$RC $(did)" '1 '; has '仍太旧：说明' '升级后仍低于 0.4.2'

# 条件不满足：单独运行时停下，完整安装时只说明、不列进没做的事
ks_env; rm "$H/.local/bin/agent-net-guard-setup"; ks; want '没装 agent-net-guard' "$RC" 3; part 'setup_killswitch; echo "剩：$KS_LEFT"'; want '完整安装时跳过' "$RC $(count '^剩：$')" '0 1'
ks_env; rm "$K/data/clash-verge.yaml"; ks; want 'Clash 没运行过' "$RC" 1; part 'setup_killswitch; echo "剩：$KS_LEFT"'; want 'Clash 没运行过，完整安装时跳过' "$RC $(count '^剩：$')" '0 1'
ks_env; PRE="$PRE; KS_CLT_PY=/none"; ks; want '没有命令行工具' "$RC" 1

# 真实的提问函数：--yes、预览、没有键盘都不装不开
real="$(sed -n '/^ask_no()/,/^}/p' "$ROOT/lib/common.sh")"
ks_env; PRE="$PRE
$real"; ks; want '没有键盘时不装' "$RC $(did)" '0 '; YES=1 ks; want '--yes 不装' "$RC $(did)" '0 '; PTY=1 YES=1 ks; want '有键盘时 --yes 也不装' "$RC $(did)" '0 '
installed; PRE="$PRE
$real; DRY_RUN=1"; ks; want '预览不改动' "$RC $(did)" '0 '; has '预览：结尾' '没有改动电脑'

for a in '1.1.1.1 1' '1.1.1.1,8.8.8.8 1' '256.1.1.1 0' '1.1.1 0' 'dns.example.com 0' '::1 0' '1.1.1.1;ls 0'; do part "if ks_valid_dns '${a% *}'; then echo 1; else echo 0; fi"; want "查号台地址 ${a% *}" "$OUT" "${a##* }"; done

# 结尾清单与参数
ks_env; part ks_optional; has '清单：没有安装' '可选，没有安装'; installed; part ks_optional; has '清单：没有打开' '可选，没有打开'; answers y; ks; part ks_optional; has '清单：查号码保护' '查号码保护，只在'
logenv; for a in --check --force-import --update-package --setup-completion '--only clash' '--claude a' '--codex a' '--lang zh' '--clash-url https://e.com/a.dmg'; do
  # shellcheck disable=SC2086  # 选项和值要拆成两个参数
  run --killswitch $a; r=$RC; run $a --killswitch; want "不能和 ${a%% *} 同用" "$r $RC" '2 2'; done
logenv; admin; rm "$H/.local/bin/agent-net-guard-setup"; run --killswitch; want '真实入口：只处理断网开关' "$RC $(count '==>')" '3 2'
logenv; admin; run --only agent-net-guard; hasnt '用 --only 时不问断网开关' '整机断网开关'
fi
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
