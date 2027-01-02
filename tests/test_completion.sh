#!/bin/bash
# 测试 install.sh 的 Tab 补全：在真实的交互式 zsh 里按 Tab，并检查开启过程对 ~/.zshrc 的改动。
# 前置条件：macOS，系统自带的 zsh 和 expect。不联网，HOME 是临时目录，不碰真实的 ~/.zshrc；multi-claude、multi-codex 用替身。
# 用法：bash tests/test_completion.sh
set -uo pipefail
case "${1:-}" in
  -h|--help) sed -n '2,4p' "$0" | sed 's/^# //'; exit 0 ;;
  '') ;;
  *) echo "不认识的参数：$1，用法见 -h" >&2; exit 2 ;;
esac

ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
BAD=0; N=0; OUT=''; RC=0
want() { N=$((N + 1)); if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: 期望 [$3]，实际 [$2]"; BAD=1; fi; }
said() { case "$OUT" in *"$1"*) echo 有提示 ;; *) echo 没提示 ;; esac; }
yes_no() { if "$@" >/dev/null 2>&1; then echo 是; else echo 否; fi; }

MARK='# >>> ai-toolkit completion >>>'
fresh() { H="$T/$1"; mkdir -p "$H/.local/bin"; }
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$H/.local/bin/$1"; chmod +x "$H/.local/bin/$1"; }
run() { OUT=$(env HOME="$H" /bin/bash "$ROOT/install.sh" "$@" </dev/null 2>&1); RC=$?; }
# 模拟新开终端，执行一条命令，合并错误输出：正常情况下除了命令的结果不该有别的
newterm() { env -i HOME="$H" TERM=dumb SHELL=/bin/zsh PATH=/usr/bin:/bin:/usr/sbin:/sbin /bin/zsh -lic "$1" </dev/null 2>&1; }
registered() { newterm 'print -r -- "${_comps[install.sh]-无} ${_comps[multi-codex]-无}"'; }
backups() { find "$H" -maxdepth 1 -name '.zshrc.bak.*' | wc -l | tr -d ' '; }
# 加载安装脚本的函数，单独执行开启 multi-codex 补全这一步。放在子进程里：lib 里的错误处理会让整个进程退出
codex_step() {
  OUT=$(env HOME="$H" SRC="$ROOT" /bin/bash -c 'set -Eeuo pipefail; DRY_RUN=0; ZSHRC="$HOME/.zshrc"
    . "$SRC/lib/common.sh"; . "$SRC/lib/tools.sh"; setup_codex_completion' </dev/null 2>&1); RC=$?
}
MX_STUB='case "$*" in
  "completion --list-accounts") printf "beta\nbeta2\n" ;;
  "completion zsh") echo "_mx() { :; }; compdef _mx multi-codex" ;;
esac'

# ---------- 开启过程 ----------
fresh new; run --setup-completion
want 'C8 首次开启' "$RC $(registered)" '0 _ai_toolkit_install 无'
want 'C9 原来没有 ~/.zshrc 时不产生备份' "$(backups)" 0
sum=$(cat "$H/.zshrc" | shasum); run --setup-completion
want 'C8 重跑跳过且不改文件' "$RC $(said '[跳过] Tab 补全已开启') $(cat "$H/.zshrc" | shasum)" "0 有提示 $sum"
echo old > "$H/.local/share/ai-toolkit/completion.zsh"; run --setup-completion
want 'C8 旧的补全脚本会更新，设置不重复' "$(yes_no cmp "$ROOT/completions/install.zsh" "$H/.local/share/ai-toolkit/completion.zsh") $(grep -cF "$MARK" "$H/.zshrc")" '是 1'
rm "$H/.local/share/ai-toolkit/completion.zsh"
want 'C10 补全文件被删，新终端没有报错' "$(newterm 'print ok')" ok

fresh dry; run --setup-completion --dry-run
want 'C8 预览不改动' "$RC $(find "$H" -type f | wc -l | tr -d ' ')" '0 0'
mkdir "$T/conf"; touch "$T/conf/profiles.yaml"
for a in --check --force-import --update-package '--only clash' '--clash-url https://e.com/a.dmg' "--clash-config $T/conf" '--claude a' '--codex a' '--lang zh'; do
  # shellcheck disable=SC2086  # 选项和值要拆成两个参数
  run --setup-completion $a; r1=$RC; run $a --setup-completion; want "C8 不能和 ${a%% *} 同用" "$r1 $RC" '2 2'
done
stub id '[ "$1" = -Gn ] && echo staff || /usr/bin/id "$@"'; run --setup-completion
want 'C8 不是管理员也能开启' "$RC $(registered)" '0 _ai_toolkit_install 无'

fresh link; mkdir "$H/dot"; printf 'export A=1\nalias b=c' > "$H/dot/zshrc"; ln -s dot/zshrc "$H/.zshrc"; run --setup-completion
want 'C9 保留软链' "$RC $(readlink "$H/.zshrc")" '0 dot/zshrc'
want 'C9 原内容不变，末尾补了换行' "$(head -3 "$H/.zshrc" | tr '\n' '|')" "export A=1|alias b=c|$MARK|"
want 'C9 备份是改动前的原样' "$(cat "$H"/.zshrc.bak.*)" "$(printf 'export A=1\nalias b=c')"

fresh late; run --setup-completion; echo 'autoload -Uz compinit && compinit -i' >> "$H/.zshrc"; run --setup-completion
want 'C13 补全被后面的 compinit 清掉时提醒' "$RC $(said 'install.sh 的补全没有生效')" '0 有提示'

fresh codex; stub multi-codex "$MX_STUB"; codex_step
want 'C10 只有 multi-codex 一段也能登记' "$RC $(registered)" '0 无 _mx'
codex_step
want 'C11 重跑不重复' "$RC $(grep -cF '# >>> multi-codex completion >>>' "$H/.zshrc") $(said '已有相关设置')" '0 1 有提示'
mkdir "$H/open"; chmod 777 "$H/open"; { echo 'fpath=(~/open $fpath)'; cat "$H/.zshrc"; } > "$H/z"; mv "$H/z" "$H/.zshrc"
want 'C10 有权限不安全的目录时不提问' "$(registered)" '无 _mx'
rm "$H/.local/bin/multi-codex"
want 'C10 multi-codex 卸载后没有报错' "$(newterm 'print ok')" ok
fresh own; echo '# eval "$(multi-codex completion zsh)"' > "$H/.zshrc"; codex_step
want 'C11 用户自己的设置不动' "$RC $(cat "$H/.zshrc")" '0 # eval "$(multi-codex completion zsh)"'

# ---------- 在交互式 zsh 里按 Tab ----------
fresh tab; ln -s "$ROOT" "$H/tk"; ln -s "$ROOT" "$H/my dir"; ln -s tk/install.sh "$H/install.sh"; ln -s tk/platforms "$H/platforms"; mkdir "$H/other" "$H/other/sub"; touch "$H/other/subfile"
printf '#!/bin/bash\n# 别的工程\n' > "$H/other/install.sh"
stub multi-claude '[ "$*" = "list --names" ] && printf "alpha\nalpha2\nwork\n"'; stub multi-codex "$MX_STUB"
# Ctrl-X z：把当前命令行写到文件并显示编号，expect 靠它知道这一次补全已经做完
cat > "$H/.zshrc" <<RC
PS1='READY>'; bindkey -e; setopt no_beep; export PATH="\$HOME/.local/bin:\$PATH"
_dump() { (( ++_n )); print -r -- "\$BUFFER" > "$T/out/\$_n.buf"; print -n "<<DONE \$_n>>" }
zle -N _dump; bindkey '^Xz' _dump
RC
run --setup-completion
# 期望的命令行；结尾的空格去掉再比，“-”表示不比命令行
IN="$T/in"; : > "$IN"; mkdir "$T/out"; i=0
tab() { i=$((i + 1)); NAME[$i]="$1"; printf '%s\n' "$2" >> "$IN"; EXP[$i]="$3"; SEE[$i]="${4:-}"; HIDE[$i]="${5:-}"; }
P='bash tk/install.sh'
tab 'C1 bash 加相对路径' "$P --upd" "$P --update-package"
tab 'C1 直接运行' 'tk/install.sh --upd' 'tk/install.sh --update-package'
tab 'C1 当前目录' './install.sh --upd' './install.sh --update-package'
tab 'C1 ~/ 开头' 'bash ~/tk/install.sh --upd' 'bash ~/tk/install.sh --update-package'
tab 'C1 路径带空格' 'bash my\ dir/install.sh --upd' 'bash my\ dir/install.sh --update-package'
tab 'C2 列出全部选项' "$P --" - '--update-package 只更新 --only 逗号分隔 --dry-run'; ALL=$i
# 名单补完一项会带上逗号方便继续补；接着按空格时逗号会自动去掉
tab 'C3 单个项目' "$P --only cl" "$P --only clash,"
tab 'C3 接着按空格时去掉逗号' "$P --only cl"$'\t'" --dr" "$P --only clash --dry-run"
tab 'C3 逗号后继续补' "$P --only clash,ag" "$P --only clash,agent-net-guard,"
tab 'C3 写过的不再出现' "$P --only multi-claude," "$P --only multi-claude," 'multi-codex agent-net-guard' ''
tab 'C3 只剩一个时直接补上' "$P --only multi-claude,m" "$P --only multi-claude,multi-codex,"
tab 'C4 语言' "$P --lang " "$P --lang" 'en zh'
tab 'C4 系统' "$P --platform " "$P --platform macos-arm64"
tab 'C4 目录，不列文件' 'bash tk/install.sh --clash-config other/su' 'bash tk/install.sh --clash-config other/sub/'
tab 'C5 Claude 账号' "$P --claude w" "$P --claude work,"
tab 'C5 多个账号' "$P --claude work,alpha2,a" "$P --claude work,alpha2,alpha,"
tab 'C5 Codex 账号' "$P --codex beta" "$P --codex beta" beta2
tab 'C6 更新离线包时不提示安装选项' "$P --update-package --" - '--dry-run --platform' '--only --lang --setup-completion --check'
tab 'C6 开启补全时不提示安装选项' "$P --setup-completion --" - '--dry-run' '--only --lang --update-package --killswitch'
tab 'C6 处理断网开关时不提示安装选项' "$P --killswitch --" - '--dry-run --yes' '--only --lang --update-package --setup-completion'
tab 'C6 安装时不提示单独用的选项' "$P --only clash --" - '--lang --force-import' '--update-package --setup-completion --killswitch'
tab 'C7 别的工程没有本工程的选项' 'bash other/install.sh --upd' 'bash other/install.sh --upd' '' '--update-package'
tab 'C7 别的工程照常补文件名' 'bash other/install.sh other/subf' 'bash other/install.sh other/subfile'
tab '不执行命令行里的内容' "bash \$(>$T/evil)/install.sh --upd" - ''
E=$(/usr/bin/expect "$ROOT/tests/complete.exp" "$H" "$H" "$IN" "$T/out" 2>&1); want '按键测试跑完' "$? $E" '0 '
k=0
while [ "$k" -lt "$i" ]; do
  k=$((k + 1)); if [ ! -f "$T/out/$k.scr" ]; then want "${NAME[$k]}" 没有测到 对; continue; fi
  buf=$(sed 's/ *$//' "$T/out/$k.buf" 2>/dev/null); r=对
  [ "${EXP[$k]}" = - ] || [ "$buf" = "${EXP[$k]}" ] || r="命令行是：$buf"
  # 只看按 Tab 之后屏幕上新列出的内容：去掉输入的那一行（用户打的字会回显）
  scr=$(sed 1d "$T/out/$k.scr" 2>/dev/null)
  for w in ${SEE[$k]}; do case "$scr" in *"$w"*) ;; *) r="${r}；没有列出 $w" ;; esac; done
  for w in ${HIDE[$k]}; do case "$scr" in *"$w"*) r="${r}；不该列出 $w" ;; esac; done
  case "$scr" in *rror*|*'not found'*) r="${r}；有报错" ;; esac
  want "${NAME[$k]}" "$r" 对
done
want '按 Tab 时没有执行命令行里的内容' "$(yes_no test -e "$T/evil")" 否
# 帮助里的选项和补全列出的选项必须一致，防止以后只改一边
want 'C12 与 -h 的选项一致' "$(sed 1d "$T/out/$ALL.scr" | grep -oE -- '--[a-z][a-z-]+' | sort -u | tr '\n' ' ')" \
  "$(/bin/bash "$ROOT/install.sh" -h | sed -n '/^选项：/,/^示例：/p' | grep -oE '^  (-[a-z], )?--[a-z-]+' | grep -oE -- '--[a-z-]+' | sort -u | tr '\n' ' ')"

# 没装工具时补账号名：没有提示，也不报错
rm "$H/.local/bin/multi-claude"; rm -rf "$T/out"; mkdir "$T/out"; printf '%s\n' "$P --claude w" > "$IN"
/usr/bin/expect "$ROOT/tests/complete.exp" "$H" "$H" "$IN" "$T/out" >/dev/null 2>&1
want 'C5 没装 multi-claude 时不报错' "$(cat "$T/out/1.buf") $(grep -c 'not found' "$T/out/1.scr")" "$P --claude w 0"

echo "共 ${N} 项，$([ "$BAD" = 0 ] && echo 全部通过 || echo 有失败)"
exit "$BAD"
