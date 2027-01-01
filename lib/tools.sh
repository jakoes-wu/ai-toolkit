# 三个工具（agent-net-guard、multi-claude、multi-codex）的安装、账号与登录。由 install.sh 加载，不能单独运行。
# 与系统有关的部分（基础工具、Codex 的安装、Clash 是否可用）由 platforms/ 下的平台文件提供。

guard_enabled() {
  is_wrapper "$(new_shell_cmd claude)" && is_wrapper "$(new_shell_cmd codex)"
}

# claude、codex 现在上网会不会经过 Clash。预览时假定前面计划装的 Clash 已经可用。
ai_net_ready() {
  if clash_ready; then return 0; fi
  [ "$DRY_RUN" = 1 ] && [ "$CLASH_PLANNED" = 1 ]
}

# 判断守护以前是否打开过。只装别的工具时也要先查，否则重写 PATH 会把守护那行丢掉。
detect_guard() {
  if guard_enabled; then
    GUARD_ON=1
  elif [ -x "$GUARD_DIR/claude" ] && [ -f "$ZSHRC" ] &&
       awk -v b="$MARK_BEGIN" -v e="$MARK_END" '$0==b{s=1} $0==e{s=0} s' "$ZSHRC" | grep -F 'agent-net-guard/bin' >/dev/null; then
    GUARD_ON=1
  fi
}

# 用户装了 Homebrew 时，它的目录也要在 PATH 里：claude、codex 可能是用它装的
has_brew() { [ -x "$PKG_BIN/brew" ]; }

# 把 PATH 设置放到 ~/.zshrc 最末尾（先删掉本脚本以前写的那段）。守护目录必须排最前，写在后面的 export 才排得到前面。
write_path_block() {
  local tmp
  tmp=$(mktemp)
  if [ -e "$ZSHRC" ]; then
    cp -p "$ZSHRC" "$ZSHRC.bak.$(date +%Y%m%d_%H%M%S)"
    awk -v b="$MARK_BEGIN" -v e="$MARK_END" '$0==b{s=1;next} $0==e{s=0;next} !s' "$ZSHRC" > "$tmp"
  fi
  {
    echo "$MARK_BEGIN"
    if has_brew; then echo "export PATH=\"\$HOME/.local/bin:${PKG_BIN}:\$PATH\""; else echo 'export PATH="$HOME/.local/bin:$PATH"'; fi
    if [ "$GUARD_ON" = 1 ]; then echo 'export PATH="$HOME/.local/share/agent-net-guard/bin:$PATH"'; fi
    echo "$MARK_END"
  } >> "$tmp"
  # 用 cat 写回而不是 mv：~/.zshrc 是软链时保留软链。
  cat "$tmp" > "$ZSHRC"
  rm -f "$tmp"
}

# 在 ~/.zshrc 末尾加一段。只追加、不重写，中途失败不会丢掉用户原来的内容，软链也会保留。参数：要加的整段文字
add_zshrc_block() {
  local bak
  if [ -e "$ZSHRC" ]; then
    # 同一秒内已经备份过就不覆盖，那一份才是改动前的原样
    bak="$ZSHRC.bak.$(date +%Y%m%d_%H%M%S)"
    if [ ! -e "$bak" ]; then cp -p "$ZSHRC" "$bak"; fi
    # 原文件末尾没有换行时先补上，否则会接在用户最后一行后面
    if [ -n "$(tail -c 1 "$ZSHRC")" ]; then echo >> "$ZSHRC"; fi
  fi
  printf '%s\n' "$1" >> "$ZSHRC"
}

# 新开的终端里某个命令的补全有没有登记。~/.zshrc 里靠后的 compinit 会把前面登记的清掉，所以不能只看有没有写入
completion_ready() {
  local got
  got=$({ env -i HOME="$HOME" USER="${USER:-}" LOGNAME="${USER:-}" SHELL=/bin/zsh TERM=dumb \
      PATH=/usr/bin:/bin:/usr/sbin:/sbin \
      /bin/zsh -lic "print -r -- \"@@\${_comps[$1]}\"" </dev/null 2>/dev/null || true; } | sed -n 's/^.*@@//p' | tail -1)
  if [ -z "$got" ]; then
    warn "$1 的补全没有生效。多半是 ${ZSHRC} 里更靠后的地方又运行了一次 compinit，请把补全那段移到文件最后"
  fi
}

# 开启 install.sh 自己的补全
setup_completion() {
  step '开启 install.sh 的 Tab 补全'
  local src="$ROOT/completions/install.zsh" mark='# >>> ai-toolkit completion >>>' has=0
  if [ -f "$ZSHRC" ] && grep -Fq "$mark" "$ZSHRC"; then has=1; fi
  if [ "$has" = 1 ] && cmp -s "$src" "$COMPLETION_FILE"; then
    skip 'Tab 补全已开启'
  elif todo "复制补全脚本到 ${COMPLETION_FILE}，并在 ${ZSHRC} 里启用（先备份）"; then
    mkdir -p "$(dirname "$COMPLETION_FILE")"
    # 先复制再改名：这时新开的终端不会读到半个文件
    cp "$src" "$COMPLETION_FILE.new"
    mv -f "$COMPLETION_FILE.new" "$COMPLETION_FILE"
    # compinit 必须带 -i：不带时遇到权限不安全的目录，每个新终端都会停下来提问
    if [ "$has" = 0 ]; then add_zshrc_block "$mark"'
if [[ -r ~/.local/share/ai-toolkit/completion.zsh ]]; then
  (( $+functions[compdef] )) || { autoload -Uz compinit && compinit -i; }
  source ~/.local/share/ai-toolkit/completion.zsh
fi
# <<< ai-toolkit completion <<<'; fi
    ok 'Tab 补全已开启，新开终端后输入 bash install.sh -- 再按 Tab'
  fi
  if [ "$DRY_RUN" = 0 ]; then completion_ready install.sh; fi
}

# 基础工具（命令行工具）：真要装工具时才装，一次运行只做一遍
BASE_READY=0
tools_base() {
  if [ "$BASE_READY" = 1 ]; then return 0; fi
  BASE_READY=1
  platform_base
}

TOOL_ENVS="$HOME/.local/share/ai-toolkit/envs"   # 每个工具一个独立的 Python 环境

# 装好了而且能用。命令由本脚本装的，还要看它的 Python 环境：苹果把 Python 换成新的小版本后，命令文件还在，但已经跑不起来
tool_ready() {
  local cmd to
  # 分两步：写成 cmd=$(…) || return 时，找不到也会在子进程里触发出错提示，多打一行“[失败]”
  real_cmd "$1" >/dev/null || return 1
  cmd=$(real_cmd "$1")
  to=$(readlink "$cmd" || true)
  case "$to" in "$TOOL_ENVS"/*) "$(dirname "$to")/python3" -I -c 'import pip' >/dev/null 2>&1 ;; esac
}

link_tool() {
  if [ -e "$LOCAL_BIN/$2" ] && [ ! -L "$LOCAL_BIN/$2" ]; then warn "${LOCAL_BIN}/$2 是别的文件，没有覆盖"; return 0; fi
  ln -sfn "$1/bin/$2" "$LOCAL_BIN/$2"
}

# 参数：命令名、安装包名
install_py_tool() {
  local env="$TOOL_ENVS/$2" f
  if tool_ready "$1"; then
    skip "$1 已安装"
  elif todo "安装 $2"; then
    platform_check_python
    mkdir -p "$TOOL_ENVS" "$LOCAL_BIN"
    # --clear：上次中断留下的半个环境要清掉重建
    "$SYS_PY" -I -m venv --clear "$env"
    # 固定用官方源：国内镜像可能滞后，装到旧版。--isolated 不读用户的 pip 设置，那里的 user、target 会装到别处
    watch_slow "$1" - 0 60 "$env/bin/python3" -I -m pip --isolated --disable-pip-version-check install --index-url https://pypi.org/simple "$2"
    for f in "$env"/bin/*; do
      f=$(basename "$f")
      case "$f" in python*|pip*|[Aa]ctivate*|"$1") ;; *) link_tool "$env" "$f" ;; esac
    done
    # 判断装没装只看这一条，所以最后放：中断后重跑才会补齐其它命令
    link_tool "$env" "$1"
    tool_ready "$1" || die "$2 装完后命令 $1 不能用"
    ok "$1 已安装"
  fi
}

set_lang() {
  if [ -s "$HOME/.config/$1/lang" ]; then
    skip "$1 提示语言已设置（$(head -1 "$HOME/.config/$1/lang")）"
    return 0
  fi
  # 只问一次，两个工具用同一种
  if [ -z "$TOOL_LANG" ]; then
    if ask_yes 'agent-net-guard、multi-claude 的提示用中文吗？（选否用英文）'; then TOOL_LANG=zh; else TOOL_LANG=en; fi
  fi
  if todo "$1 提示语言设为 ${TOOL_LANG}"; then
    "$2" lang "$TOOL_LANG"
    ok "$1 提示语言已设为 ${TOOL_LANG}"
  fi
}

setup_guard() {
  step '安装 agent-net-guard'
  if ! real_cmd agent-net-guard-setup >/dev/null && ! want_install '是否安装 agent-net-guard？'; then
    decline '已选择不安装 agent-net-guard' agent-net-guard; return 0
  fi
  tools_base
  install_py_tool agent-net-guard-setup agent-net-guard
  set_lang agent-net-guard agent-net-guard-setup

  step '打开 agent-net-guard'
  local dir="$GUARD_DIR"
  if guard_enabled; then
    GUARD_ON=1
    dir=$(dirname "$(new_shell_cmd claude)")
    skip "agent-net-guard 已打开（${dir}）"
  elif ! ai_net_ready; then
    # 守护打开后，Clash 不正常时 claude、codex 会起不来，所以先不打开；以前打开过的不去关它。
    warn "暂不打开 agent-net-guard：${CLASH_REASON}。Clash 正常后重新运行本脚本即可打开"
    return 0
  elif ask_yes '是否打开 agent-net-guard？打开后 claude、codex 只有在 Clash 正常时才能启动'; then
    GUARD_ON=1
  else
    GUARD_ON=0
    decline '已选择不打开：claude、codex 不受守护。以后重新运行本脚本可以再打开。'
    return 0
  fi
  if real_cmd agent-net-guard-setup >/dev/null && \
     PATH="$dir:$PATH" agent-net-guard-setup install-shim --dir "$dir" --check >/dev/null 2>&1; then
    skip '守护文件已是最新'
  elif todo '安装守护文件'; then
    agent-net-guard-setup install-shim --dir "$dir"
    ok '守护文件已安装（上面说的 PATH 由下一步自动设置，不用手工改）'
  fi
  PATH="$dir:$PATH"
}

path_in_new_shell() {
  local p; p=":$(new_shell_path):"
  case "$p" in *":$LOCAL_BIN:"*) ;; *) return 1 ;; esac
  if has_brew; then case "$p" in *":$PKG_BIN:"*) ;; *) return 1 ;; esac; fi
}

PATH_READY=0
setup_path() {
  if [ "$PATH_READY" = 1 ]; then return 0; fi
  PATH_READY=1
  step '设置终端的 PATH'
  local good=1
  # 直接看目录在不在 PATH 里：拿某个工具的命令去试，只装别的工具时会误判。
  path_in_new_shell || good=0
  if [ "$GUARD_ON" = 1 ] && ! guard_enabled; then good=0; fi
  if [ "$good" = 1 ]; then
    skip '新开终端的 PATH 已正确'
  elif todo "在 ${ZSHRC} 末尾写入 PATH 设置（先备份）"; then
    write_path_block
    path_in_new_shell || die "写入后新终端的 PATH 仍不对，请检查 ${ZSHRC}"
    if [ "$GUARD_ON" = 1 ]; then
      guard_enabled || die "守护没有排在最前，请检查 ${ZSHRC} 和 ~/.zlogin 里其它 PATH 设置"
    fi
    ok 'PATH 已写入，并模拟新终端验证通过'
  fi
}

# 输出：每行“账号名 是否已登录(1/0)”。参数：multi-claude 或 multi-codex
accounts() {
  # 预览时不会真的重装，环境坏了的工具跑不起来，按没有账号处理
  tool_ready "$1" || return 0
  if [ "$1" = multi-claude ]; then multi-claude list --offline --json 2>/dev/null; else multi-codex list --json 2>/dev/null; fi |
    /usr/bin/python3 -I -c '
import json, sys
for a in json.load(sys.stdin)["accounts"]:
    v = a["login"]
    out = v["type"] == "logged-out" if isinstance(v, dict) else v == "none"
    print(a["name"], 0 if out else 1)'
}

# 参数：工具名、显示名、命令行给的账号名单
setup_accounts() {
  local tool="$1" label="$2" names="$3" have n
  step "建 ${label} 账号"
  have=$(accounts "$tool")
  if [ -z "$names" ]; then
    if [ -n "$have" ]; then
      skip "已有账号：$(printf '%s\n' "$have" | awk '{printf "%s ", $1}')"
      return 0
    fi
    if [ "$ASSUME_YES" = 0 ] && [ "$DRY_RUN" = 0 ] && [ -t 0 ]; then
      while :; do
        printf '%s [询问] 要建哪些 %s 账号？多个用逗号隔开，如 work,personal；直接回车跳过：' "$(date +%H:%M:%S)" "$label"
        read -r names || names=''
        if valid_names "$names"; then break; fi
      done
    fi
    if [ -z "$names" ]; then
      skip "没有指定账号。以后运行 ${tool} add 名称"
      return 0
    fi
  fi
  for n in $(printf '%s' "$names" | tr ',' ' '); do
    # 账号名不分大小写，按小写比较。
    if printf '%s\n' "$have" | awk '{print tolower($1)}' | grep -Fx -- "$(printf '%s' "$n" | tr '[:upper:]' '[:lower:]')" >/dev/null; then
      skip "${label} 账号 ${n} 已存在"
    elif todo "${tool} add ${n}"; then
      "$tool" add "$n"
      ok "${label} 账号 ${n} 已建好"
    fi
  done
}

# 没有经过 Clash 时，登录默认“否”，免得误用本机网络登录
ask_login() {
  if ai_net_ready; then ask_yes "$1"; else warn "${CLASH_REASON}，登录不会经过 Clash"; ask_no "$1"; fi
}

# 装 claude / codex 前的确认。没有可用 Clash 时要用户明确同意，--yes 和 --only 都不算同意。
want_ai_tool() {
  if ai_net_ready; then want_install "是否安装 $1？"; return; fi
  warn "${CLASH_REASON}，现在装好后 $2 不会经过 Clash 上网"
  ask_no "仍要安装 $1？"
}

setup_login() {
  local tool="$1" label="$2" list n
  step "登录 ${label} 账号"
  list=$(accounts "$tool")
  if [ -z "$list" ]; then skip '没有账号需要登录'; return 0; fi
  for n in $(printf '%s\n' "$list" | awk '$2==1{print $1}'); do skip "${label} 账号 ${n} 已登录"; done
  for n in $(printf '%s\n' "$list" | awk '$2==0{print $1}'); do
    if [ "$DRY_RUN" = 0 ] && [ "$ASSUME_YES" = 0 ] && [ -t 0 ] &&
       ask_login "现在登录 ${label} 账号 ${n}？会打开浏览器，请先确认浏览器里是对应的账号"; then
      # 登录失败不影响其它步骤，留到最后提示。
      if "$tool" login "$n"; then ok "${label} 账号 ${n} 登录完成"; continue; fi
      warn "${label} 账号 ${n} 登录没有完成"
    else
      say "[稍后] ${label} 账号 ${n} 未登录"
    fi
    PENDING="${PENDING}  ${tool} login ${n}
"
  done
}

setup_claude() {
  step '安装 multi-claude'
  if ! real_cmd multi-claude >/dev/null && ! want_ai_tool 'multi-claude（同时安装 Claude Code）' claude; then
    decline '没有安装 multi-claude' multi-claude; return 0
  fi
  tools_base
  setup_path
  install_py_tool multi-claude multi-claude-cli
  set_lang multi-claude multi-claude

  step '安装 Claude Code'
  if real_cmd claude >/dev/null; then
    skip "Claude Code 已安装（$(real_cmd claude)）"
  elif todo '运行 Claude Code 官方安装脚本'; then
    local f; f=$(mktemp)
    curl -fsSL https://claude.ai/install.sh -o "$f"
    # 官方脚本下载时没有任何输出，所以报已下载多少
    local rc=0
    watch_slow 'Claude Code' "$HOME/.claude/downloads" 1 30 /bin/bash "$f" || rc=$?
    rm -f "$f"
    [ "$rc" = 0 ] || die "Claude Code 安装脚本出错（退出码 ${rc}），原因见上面的输出。处理后重新运行本脚本即可"
    real_cmd claude >/dev/null || die 'Claude Code 没有装上'
    ok 'Claude Code 已安装'
  fi

  step '开启 multi-claude 的 Tab 补全'
  if [ -f "$ZSHRC" ] && grep -Fq '# >>> multi-claude completion >>>' "$ZSHRC"; then
    skip 'Tab 补全已开启'
  elif todo 'multi-claude completion --install zsh'; then
    multi-claude completion --install zsh
    ok 'Tab 补全已开启'
  fi
  setup_accounts multi-claude Claude "$CLAUDE_NAMES"
  setup_login multi-claude Claude
}

# 开启 multi-codex 自带的补全。已有相关设置就不动，包括用户自己加的和注释掉的
setup_codex_completion() {
  step '开启 multi-codex 的 Tab 补全'
  if [ -f "$ZSHRC" ] && grep -Fq 'multi-codex completion' "$ZSHRC"; then
    skip "${ZSHRC} 里已有相关设置"
  elif todo "在 ${ZSHRC} 里启用（先备份）"; then
    # PATH 那段以后可能被移到这段后面，所以找不到命令时直接用安装位置
    add_zshrc_block '# >>> multi-codex completion >>>
_mx_bin=${commands[multi-codex]:-$HOME/.local/bin/multi-codex}
if [[ -x $_mx_bin ]]; then
  (( $+functions[compdef] )) || { autoload -Uz compinit && compinit -i; }
  eval "$("$_mx_bin" completion zsh)"
fi
unset _mx_bin
# <<< multi-codex completion <<<'
    ok 'Tab 补全已开启'
    completion_ready multi-codex
  fi
}

setup_codex() {
  step '安装 multi-codex'
  if ! real_cmd multi-codex >/dev/null && ! want_ai_tool 'multi-codex（同时安装 Codex）' codex; then
    decline '没有安装 multi-codex' multi-codex; return 0
  fi
  tools_base
  setup_path
  install_py_tool multi-codex multi-codex

  step '安装 Codex'
  if real_cmd codex >/dev/null; then
    skip "Codex 已安装（$(real_cmd codex)）"
  elif todo '安装 Codex'; then
    platform_install_codex
    real_cmd codex >/dev/null || die 'Codex 没有装上'
    ok 'Codex 已安装'
  fi
  setup_codex_completion
  setup_accounts multi-codex Codex "$CODEX_NAMES"
  setup_login multi-codex Codex
}

KILLSWITCH_BIN=/usr/local/libexec/clash-killswitch/killswitch-root
KILLSWITCH_DOC=https://github.com/jakoes-wu/agent-net-guard/blob/main/docs/manual/killswitch-operations.md

# 没做完的事，每行一条“命令（说明）”。只列本次处理范围内的
todo_list() {
  local i cmd why
  if wanted clash && clash_installed && ! has_profile; then
    echo '  在 Clash 窗口里导入订阅，或放好导出的配置后运行 bash install.sh --only clash（Clash 还没有配置）'
  fi
  for i in clash agent-net-guard multi-claude multi-codex; do
    if ! wanted "$i"; then continue; fi
    case "$DECLINED" in *" $i "*) why='这次选了不装，或按默认没有装' ;; *) why='没有安装' ;; esac
    case "$i" in
      clash) if ! clash_installed; then echo "  bash install.sh --only clash（Clash ${why}）"; fi; continue ;;
      agent-net-guard) cmd=agent-net-guard-setup ;;
      *) cmd="$i" ;;
    esac
    if ! real_cmd "$cmd" >/dev/null; then echo "  bash install.sh --only ${i}（${i} ${why}）"; continue; fi
    case "$i" in
      agent-net-guard) if [ "$GUARD_ON" = 0 ]; then echo '  bash install.sh --only agent-net-guard（已安装，没有打开）'; fi ;;
      multi-claude) if [ -z "$(accounts "$i" || true)" ]; then echo '  multi-claude add 名称（还没有 Claude 账号）'; fi ;;
      multi-codex) if [ -z "$(accounts "$i" || true)" ]; then echo '  multi-codex add 名称（还没有 Codex 账号）'; fi ;;
    esac
  done
  # 登录命令由 setup_login 记下，已带缩进和换行
  if [ -n "$PENDING" ]; then printf '%s' "$PENDING" | sed 's/$/（还没登录）/'; fi
}

finish() {
  if [ "$DRY_RUN" = 1 ]; then
    printf '\n'; say "预览结束，没有改动电脑：将执行 ${N_PLAN} 步，跳过 ${N_SKIP} 步。"
    return 0
  fi
  step '最后检查'
  if [ "$GUARD_ON" = 1 ]; then
    if agent-net-guard check; then pass '网络合规，守护可用'; else fail '守护检查不通过，原因见上面'; fi
  fi
  # doctor 只用来报告：没登录等警告不算安装失败。
  if wanted multi-claude && real_cmd multi-claude >/dev/null; then multi-claude doctor || warn 'multi-claude 有问题要处理，见上面'; fi
  if wanted multi-codex && real_cmd multi-codex >/dev/null; then multi-codex doctor || warn 'multi-codex 有问题要处理，见上面'; fi
  printf '\n'
  say "运行结束：执行 ${N_DONE} 步，跳过 ${N_SKIP} 步，没有装 ${N_DECLINE} 项。"
  local left; left=$(todo_list)
  if [ -n "$left" ]; then
    printf '还没做的事（需要时在新开的终端里运行）：\n%s\n' "$left"
  else
    say '没有遗留事项。'
  fi
  if [ -z "$ONLY" ] && [ ! -e "$KILLSWITCH_BIN" ]; then
    printf '可选，没有安装（不影响使用）：\n  整机断网开关，Clash 一退出就整台电脑断外网。说明见 %s\n' "$KILLSWITCH_DOC"
  fi
  if [ "$PATH_READY" = 1 ]; then echo '请新开一个终端窗口再使用，当前窗口的设置还是旧的。'; fi
  if [ "$N_BAD" -gt 0 ]; then say "有 ${N_BAD} 项检查没有通过，按上面 [不通过] 的提示处理后重新运行。"; exit 1; fi
}
