# 公用函数：日志、提问、计数、错误处理。由 install.sh 加载，不能单独运行。
# 兼容 macOS 自带的 bash 3.2：不用关联数组，不展开空数组。

N_DONE=0; N_SKIP=0; N_PLAN=0; N_DECLINE=0; N_BAD=0
STEP='启动'

say()  { printf '%s %s\n' "$(date +%H:%M:%S)" "$*"; }
step() { STEP="$1"; printf '\n'; say "==> $1"; }
ok()   { say "[完成] $*"; N_DONE=$((N_DONE + 1)); }
skip() { say "[跳过] $*"; N_SKIP=$((N_SKIP + 1)); }
warn() { say "[注意] $*"; }
# 参数：原因、退出码（缺省 1）
die()  { say "[失败] $1" >&2; trap - ERR; exit "${2:-1}"; }

on_err() {
  local rc=$?
  trap - ERR
  say "[失败] [${STEP}] 没有完成（退出码 ${rc}），原因见上面的输出。处理后重新运行本脚本，已完成的步骤会自动跳过。" >&2
  exit 1
}
trap on_err ERR
on_int() { printf '\n'; say "[中断] 停在[${STEP}]。重新运行本脚本即可接着做。" >&2; exit 130; }
trap on_int INT

# 需要执行时返回 0；预览模式只打印，返回 1。
todo() {
  if [ "$DRY_RUN" = 1 ]; then
    say "[预览] 将执行：$*"; N_PLAN=$((N_PLAN + 1)); return 1
  fi
  say "[执行] $*"
}

# 默认“是”的提问。--yes、预览或没有键盘输入时直接按“是”。
ask_yes() {
  local answer
  if [ "$ASSUME_YES" = 1 ] || [ "$DRY_RUN" = 1 ] || [ ! -t 0 ]; then
    say "[询问] $1 → 按默认：是"; return 0
  fi
  while :; do
    printf '%s [询问] %s [Y/n] ' "$(date +%H:%M:%S)" "$1"
    read -r answer || answer=''
    case "$answer" in
      ''|[Yy]|[Yy][Ee][Ss]|是) return 0 ;;
      [Nn]|[Nn][Oo]|否) return 1 ;;
      *) echo '请输入 y 或 n，直接回车表示 y。' ;;
    esac
  done
}

valid_names() {
  local n
  for n in $(printf '%s' "$1" | tr ',' ' '); do
    [[ "$n" =~ ^[A-Za-z0-9][A-Za-z0-9._@+-]*$ ]] || { echo "账号名不合法：${n}（只能用字母、数字和 . _ @ + -）" >&2; return 1; }
  done
}

# 只认包装脚本里特有的那一行；光搜“agent-net-guard”会把 pipx 或本脚本装的同名命令也当成包装。
is_wrapper() { [ -f "$1" ] && head -c 8000 "$1" 2>/dev/null | LC_ALL=C grep -aF 'guard="$self_dir/agent-net-guard"' >/dev/null; }

# 找真正的程序。必须越过守护的包装脚本，否则“只装了包装、没装程序”会被误判成已安装。
real_cmd() {
  local d IFS=:
  for d in $PATH; do
    if [ -x "$d/$1" ] && [ ! -d "$d/$1" ] && ! is_wrapper "$d/$1"; then
      printf '%s\n' "$d/$1"; return 0
    fi
  done
  return 1
}

# 模拟用户新开一个终端，看命令名会找到哪个文件。脚本自己的 PATH 说明不了新终端的情况。
new_shell_cmd() {
  { env -i HOME="$HOME" USER="${USER:-}" LOGNAME="${USER:-}" SHELL=/bin/zsh TERM=dumb \
      PATH=/usr/bin:/bin:/usr/sbin:/sbin \
      /bin/zsh -lic "print -r -- \"@@\$(whence -p $1)\"" </dev/null 2>/dev/null || true; } | sed -n 's/^.*@@//p' | tail -1
}

# 默认“否”的提问，用于有风险的选择。--yes、预览或没有键盘输入时一律按“否”。
ask_no() {
  local answer
  if [ "$ASSUME_YES" = 1 ] || [ "$DRY_RUN" = 1 ] || [ ! -t 0 ]; then
    say "[询问] $1 → 按默认：否"; return 1
  fi
  while :; do
    printf '%s [询问] %s [y/N] ' "$(date +%H:%M:%S)" "$1"
    read -r answer || answer=''
    case "$answer" in
      [Yy]|[Yy][Ee][Ss]|是) return 0 ;;
      ''|[Nn]|[Nn][Oo]|否) return 1 ;;
      *) echo '请输入 y 或 n，直接回车表示 n。' ;;
    esac
  done
}

pass() { say "[通过] $*"; }
fail() { say "[不通过] $*"; N_BAD=$((N_BAD + 1)); }
# 参数：说明、项目名（选了不装时给，结尾清单要用）
DECLINED=' '
decline() { say "[不装] $1"; N_DECLINE=$((N_DECLINE + 1)); DECLINED="${DECLINED}${2:-} "; }

# 本次要不要处理某一项。没有 --only 时全部处理（各项自己再询问）。
wanted() { [ -z "$ONLY" ] && return 0; case ",$ONLY," in *",$1,"*) return 0 ;; esac; return 1; }

# 还没装的项要不要装：--only 点了名就不再问。参数：提问内容
want_install() { [ -n "$ONLY" ] || ask_yes "$1"; }

# 版本 a 是否不低于 b
version_ge() { [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" = "$1" ]; }

# 模拟新终端取 PATH，判断目录是否已生效
new_shell_path() {
  { env -i HOME="$HOME" USER="${USER:-}" LOGNAME="${USER:-}" SHELL=/bin/zsh TERM=dumb \
      PATH=/usr/bin:/bin:/usr/sbin:/sbin \
      /bin/zsh -lic 'print -r -- "@@$PATH"' </dev/null 2>/dev/null || true; } | sed -n 's/^.*@@//p' | tail -1
}

LOG_FILE=''   # 安装日志的位置；没有记录时为空

# 开始记录安装日志，边装边写，中途强制结束也有内容。参数：install.sh 收到的全部参数，重新启动时原样传回去。
# 有键盘和屏幕时用系统自带的 script 重新启动自己：用管道的话，提问、密码输入和进度条都会失效。
# 没有时才用管道：那种情况下 script 会让“有没有键盘”的判断变成有，提问会一直等。
start_log() {
  local dir="$HOME/Library/Logs/ai-toolkit" f
  # root 随后就会被拒绝；这里先建目录的话会归 root 所有，以后普通用户写不进
  if [ "$(id -u)" = 0 ]; then return 0; fi
  if [ -n "${AI_TOOLKIT_LOG:-}" ]; then
    LOG_FILE="$AI_TOOLKIT_LOG"; unset AI_TOOLKIT_LOG
    show_log_path; return 0
  fi
  f="$dir/install-$(date +%Y%m%d_%H%M%S)-$$.log"
  # 先试写：下面的 exec 失败会直接退出，那时就来不及改为“不记日志、照常安装”了
  if ! (umask 077; mkdir -p "$dir" && chmod 700 "$dir" && : > "$f") 2>/dev/null; then
    warn "写不了安装日志（${dir}），这次不记录，继续安装"; return 0
  fi
  # 只留最近 10 份
  { ls -1t "$dir"/install-*.log 2>/dev/null || true; } | tail -n +11 | while IFS= read -r old; do rm -f "$old"; done
  if [ -t 0 ] && [ -t 1 ] && [ -x /usr/bin/script ]; then
    export AI_TOOLKIT_LOG="$f"
    # -F 每次输出都立即写盘；不加要攒 30 秒，强制结束时会丢
    exec /usr/bin/script -q -F "$f" /bin/bash "$ROOT/install.sh" "$@"
  fi
  exec > >(tee -a "$f") 2>&1
  LOG_FILE="$f"
  show_log_path
}
show_log_path() {
  if [ -n "$LOG_FILE" ]; then say "安装日志：${LOG_FILE}（里面可能有节点服务器地址、出口 IP、账号名和登录信息，发给别人前先看一遍）"; fi
}
