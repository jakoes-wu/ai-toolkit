#!/bin/bash
# ai-toolkit：为电脑安装 AI 工具套件（Clash、agent-net-guard、multi-claude、multi-codex），每项可选、可补装、可重复运行。
#
# 前置条件：
#   - 目前支持 macOS（Apple 芯片）；用平时登录的管理员用户运行，不要加 sudo；
#   - 在“终端”里直接运行，不要放后台：装命令行工具和 Clash 后台服务时要输入开机密码；
#   - 整个工程目录一起拷过来；packages/ 里的离线包可有可无；
#   - 要导入 Clash 配置的，把导出的 clash-config 目录放在工程外（位置见 -h），它含节点凭据，不要放进仓库。
# 每一步先看是否已完成，已完成就跳过并提示。用法见 -h。兼容 macOS 自带的 bash 3.2。

set -Eeuo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PKG_DIR="${AI_TOOLKIT_PACKAGES:-$ROOT/packages}"      # 环境变量只给测试用
CONF_DIR=''                                            # 导出的 Clash 配置目录，由 find_conf_dir 决定
CONF_DEFAULT="$HOME/ai-toolkit-private/clash-config"
LOCAL_BIN="$HOME/.local/bin"
GUARD_DIR="$HOME/.local/share/agent-net-guard/bin"
ZSHRC="$HOME/.zshrc"
MARK_BEGIN='# >>> ai-toolkit PATH >>>'
MARK_END='# <<< ai-toolkit PATH <<<'
COMPLETION_FILE="$HOME/.local/share/ai-toolkit/completion.zsh"   # 补全脚本放固定位置，工程目录可能被移走或删掉

PLATFORM=macos-arm64
ONLY=''; CLASH_URL=''; FORCE_IMPORT=0; UPDATE_PACKAGE=0; SETUP_COMPLETION=0; KILLSWITCH=0
CHECK_ONLY=0; DRY_RUN=0; ASSUME_YES=0
CLAUDE_NAMES=''; CODEX_NAMES=''; TOOL_LANG=''
GUARD_ON=0; PENDING=''

usage() {
  cat <<'USAGE'
ai-toolkit：安装 Clash、agent-net-guard、multi-claude、multi-codex

用法：
  bash install.sh [选项]

选项：
  --only 名单          只处理列出的项，逗号分隔：clash、agent-net-guard、multi-claude、multi-codex
  --clash-url 地址     从指定的 https 地址下载 Clash 安装包（仍要通过官方签名核对）
  --clash-config 目录  导出的 Clash 配置放在哪；不给时按下面的顺序找
  --force-import       用导出的配置覆盖现有 Clash 配置（先备份）
  --update-package     只把 packages/ 里的 Clash 离线包更新到官方最新版，不动已安装的 Clash
  --setup-completion   只开启本脚本的 Tab 补全（zsh），完整安装时会自动开启
  --killswitch         只处理整机断网开关：安装、打开、打开查号码保护，逐项询问，默认都不做
  --claude 名单        要建的 Claude 账号，逗号分隔；不给时安装中会询问，可回车跳过
  --codex 名单         要建的 Codex 账号，同上
  --lang zh|en         agent-net-guard、multi-claude 的提示语言；不给时询问，默认中文
  --platform 名称      系统，缺省 macos-arm64；目前只支持这一种
  --check              只检查，不改动电脑
  --dry-run            逐步显示哪些会跳过、哪些会执行，不改动电脑
  -y, --yes            不提问，用默认答案；不登录账号，登录命令在最后列出
  -h, --help           显示本说明

示例：
  bash install.sh                                        逐项询问要不要装
  bash install.sh --only clash                           只装 Clash
  bash install.sh --only multi-codex                     以后补装 multi-codex
  bash install.sh --only multi-claude --claude work,personal
  bash install.sh --only clash --clash-url https://example.com/Clash.Verge_2.6.0_aarch64.dmg
  bash install.sh --only clash --force-import            换了新导出的配置后重新导入
  bash install.sh --update-package                       更新离线包，已是最新就跳过
  bash install.sh --setup-completion                     开启后新开终端，输入 bash install.sh -- 再按 Tab
  bash install.sh --killswitch                           以后补装或打开断网开关
  bash install.sh --check
  bash install.sh --dry-run
  bash install.sh --yes --claude work

Clash 安装包来源：--clash-url 指定的地址 > packages/ 里的离线包 > GitHub 最新版。
Clash 配置：--clash-config 指定的目录 > ~/ai-toolkit-private/clash-config > ~/Downloads/clash-config。
都没有就跳过，以后放进来重跑，或在 Clash 界面里手工导入。配置含节点凭据，不要放进工程目录或任何代码仓库。
没有可用的 Clash 时：agent-net-guard 只装不打开；multi-claude、multi-codex 会先提醒，默认不装。

安装日志：~/Library/Logs/ai-toolkit/，只留最近 10 份；里面可能有节点地址、出口 IP 和账号名，发给别人前先看一遍。
下载中断：已下载的部分在 ~/Library/Caches/ai-toolkit/，重新运行会接着下。

退出码：0 完成；1 某一步失败或验证不通过；2 参数错误或系统不支持；3 前置条件不满足。
USAGE
}

# shellcheck source=lib/common.sh
. "$ROOT/lib/common.sh"

# 与 --update-package、--setup-completion、--killswitch 冲突的选项，记下来等参数读完再报错，与先后顺序无关
CONFLICT=''

bad_arg() { echo "$1，用法见 -h" >&2; exit 2; }

# 放在函数里：外面的 "$@" 要原样留着，记录日志时重新启动还要用
parse_args() {
while [ $# -gt 0 ]; do
  case "$1" in --check|--force-import|--only|--clash-url|--clash-config|--claude|--codex|--lang) CONFLICT="$1" ;; esac
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --check) CHECK_ONLY=1 ;;
    --dry-run) DRY_RUN=1 ;;
    --force-import) FORCE_IMPORT=1 ;;
    --update-package) UPDATE_PACKAGE=1 ;;
    --setup-completion) SETUP_COMPLETION=1 ;;
    --killswitch) KILLSWITCH=1 ;;
    -y|--yes) ASSUME_YES=1 ;;
    --only|--clash-url|--clash-config|--claude|--codex|--lang|--platform)
      if [ $# -lt 2 ] || [ -z "$2" ]; then bad_arg "$1 后面要写内容"; fi
      case "$1" in
        --only)
          ONLY="$2"
          for i in $(printf '%s' "$ONLY" | tr ',' ' '); do
            case "$i" in clash|agent-net-guard|multi-claude|multi-codex) ;; *) bad_arg "--only 不认识：$i" ;; esac
          done ;;
        --clash-url)
          case "$2" in https://*) CLASH_URL="$2" ;; *) bad_arg '--clash-url 只接受 https:// 开头的地址' ;; esac ;;
        --clash-config)
          [ -f "$2/profiles.yaml" ] || bad_arg "--clash-config 目录里没有 profiles.yaml：$2"
          CONF_DIR=$(cd "$2" && pwd) ;;
        --lang) case "$2" in zh|en) TOOL_LANG="$2" ;; *) bad_arg '--lang 只能是 zh 或 en' ;; esac ;;
        --claude) valid_names "$2" || exit 2; CLAUDE_NAMES="$2" ;;
        --codex) valid_names "$2" || exit 2; CODEX_NAMES="$2" ;;
        --platform)
          PLATFORM="$2"
          case "$PLATFORM" in *[!a-z0-9-]*) bad_arg "系统名不合法：$PLATFORM" ;; esac
          [ -f "$ROOT/platforms/$PLATFORM.sh" ] || bad_arg "暂不支持系统 $PLATFORM" ;;
      esac
      shift ;;
    *) bad_arg "不认识的参数：$1" ;;
  esac
  shift
done
}
parse_args "$@"
# 这三个选项只做一件事，不做安装；一起写时报错，免得用户以为都做了
if [ "$UPDATE_PACKAGE" = 1 ] && [ "$SETUP_COMPLETION" = 1 ]; then bad_arg '--update-package 不能和 --setup-completion 一起用'; fi
if [ "$KILLSWITCH" = 1 ] && [ "$UPDATE_PACKAGE$SETUP_COMPLETION" != 00 ]; then bad_arg '--killswitch 不能和 --update-package、--setup-completion 一起用'; fi
if [ "$KILLSWITCH" = 1 ] && [ -n "$CONFLICT" ]; then bad_arg "--killswitch 不能和 $CONFLICT 一起用"; fi
if [ "$UPDATE_PACKAGE" = 1 ] && [ -n "$CONFLICT" ]; then bad_arg "--update-package 不能和 $CONFLICT 一起用"; fi
if [ "$SETUP_COMPLETION" = 1 ] && [ -n "$CONFLICT" ]; then bad_arg "--setup-completion 不能和 $CONFLICT 一起用"; fi

# shellcheck source=lib/download.sh
. "$ROOT/lib/download.sh"
# shellcheck source=platforms/macos-arm64.sh
. "$ROOT/platforms/$PLATFORM.sh"
# shellcheck source=lib/tools.sh
. "$ROOT/lib/tools.sh"
# shellcheck source=lib/killswitch.sh
. "$ROOT/lib/killswitch.sh"
# 先收拾再打印：关窗口时打印可能失败，不能因此留下后台进程或没卸载的安装包
cleanup() { trap - ERR; set +e; download_cleanup; platform_cleanup; killswitch_cleanup; show_log_path; }
trap cleanup EXIT

export PATH="$LOCAL_BIN:$PKG_BIN:$PATH"

# 配置含节点凭据，只在工程外找，避免跟着代码一起传上网
find_conf_dir() {
  local d
  if [ -n "$CONF_DIR" ]; then return 0; fi
  CONF_DIR="$CONF_DEFAULT"
  for d in "$CONF_DEFAULT" "$HOME/Downloads/clash-config"; do   # 隔空投送默认放进“下载”
    if [ -f "$d/profiles.yaml" ]; then CONF_DIR="$d"; return 0; fi
  done
  if [ -f "$ROOT/clash-config/profiles.yaml" ]; then
    warn "工程目录里的 clash-config 不会使用。它含节点凭据，请移到 ${CONF_DEFAULT} 后重跑"
  fi
}

do_check() {
  local i
  if wanted clash; then
    if clash_installed; then clash_verify
    elif [ -n "$ONLY" ]; then step '验证 Clash'; fail 'Clash 没有安装'
    else step '验证 Clash'; warn 'Clash 没有安装'; fi
  fi
  step '检查工具'
  for i in agent-net-guard multi-claude multi-codex; do
    if ! wanted "$i"; then continue; fi
    if [ "$i" = agent-net-guard ]; then set -- agent-net-guard-setup; else set -- "$i"; fi
    if tool_ready "$1"; then pass "${i} 已安装"
    elif real_cmd "$1" >/dev/null; then fail "${i} 装了但不能用，重新运行 bash install.sh 会修好"
    elif [ -n "$ONLY" ]; then fail "${i} 没有安装"
    else warn "${i} 没有安装"; fi
  done
  if wanted agent-net-guard && real_cmd agent-net-guard-setup >/dev/null; then
    detect_guard
    if [ "$GUARD_ON" = 0 ]; then warn 'agent-net-guard 没有打开'
    elif PATH="$GUARD_DIR:$PATH" agent-net-guard check; then pass 'agent-net-guard 已打开，网络合规'
    else fail 'agent-net-guard 检查不通过，原因见上面'; fi
  fi
  printf '\n'
  if [ "$N_BAD" -gt 0 ]; then say "有 ${N_BAD} 项没有通过，按上面 [不通过] 的提示处理后重新运行。"; exit 1; fi
  say '检查通过。'
}

# 只有真正安装时才记日志；其它模式承诺不改动电脑，或者只做一件小事
if [ "$CHECK_ONLY$DRY_RUN$UPDATE_PACKAGE$SETUP_COMPLETION" = 0000 ]; then start_log "$@"; fi

step "检查电脑（${PLATFORM}）"
platform_check
pass '系统符合要求'
if [ "$CHECK_ONLY" = 1 ]; then do_check; exit 0; fi
if [ "$UPDATE_PACKAGE" = 1 ]; then clash_update_package; exit 0; fi
if [ "$SETUP_COMPLETION" = 1 ]; then setup_completion; exit 0; fi
if [ "$KILLSWITCH" = 1 ]; then setup_killswitch; ks_finish; exit 0; fi

find_conf_dir
if wanted clash; then
  if clash_installed || want_install '是否安装 Clash？'; then
    clash_install
    if [ "$DRY_RUN" = 0 ]; then clash_verify; fi
  else
    decline '已选择不安装 Clash' clash
  fi
fi
detect_guard
if wanted agent-net-guard; then
  setup_guard
  if real_cmd agent-net-guard-setup >/dev/null; then setup_path; fi
fi
if wanted multi-claude; then setup_claude; fi
if wanted multi-codex; then setup_codex; fi
# 用 --only 补装某一项时不顺带改终端设置，也不问断网开关
if [ -z "$ONLY" ]; then setup_completion; setup_killswitch; fi
finish
