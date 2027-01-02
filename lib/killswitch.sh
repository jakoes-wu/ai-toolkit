# 整机断网开关（agent-net-guard 附带，可选）：安装、设置、打开，以及打开查号码保护。由 install.sh 加载，不能单独运行。
# 前置条件：common.sh、download.sh、平台文件、tools.sh 已加载；要用 sudo，由系统在终端里问密码，本脚本不读取、不保存。
# 打开后 Clash 一退出整台电脑就上不了外网，所以每一问缺省都为“否”，--yes 和没有键盘时也不装、不开。
# 要用 root 运行的命令一律写绝对路径：PATH 里用户目录排在最前，同名命令会被优先使用。

KILLSWITCH_BIN=/usr/local/libexec/clash-killswitch/killswitch-root
KILLSWITCH_DOC=https://github.com/jakoes-wu/agent-net-guard/blob/main/docs/manual/killswitch-operations.md
KS_MIN=0.4.2   # 再早的版本打开后，局域网里的其它设备连不进这台电脑
KS_LIBEXEC=/usr/local/libexec
KS_STG=/usr/local/libexec/clash-killswitch.staging   # install-root.sh 只认这个位置
KS_PLIST_NAME=io.github.jakoes-wu.clash-killswitch.plist
KS_PLIST="/Library/LaunchDaemons/$KS_PLIST_NAME"
KS_STATUS=/var/run/clash-killswitch.status           # 每 10 秒自检一次后重写，所有人可读；设置和名单本身只有 root 能读
KS_CLT_PY=/Library/Developer/CommandLineTools/usr/bin/python3
KS_SLEEP=1
KS_TMP=''; KS_LEFT=''; KS_FAILED=0; KS_INT=0; KS_SINCE=0; KS_UNFIT=0

killswitch_cleanup() { if [ -n "$KS_TMP" ]; then rm -rf "$KS_TMP"; KS_TMP=''; fi; }

# 没做成的事：当场说明，并记进最后的清单。不中断安装，前面装好的工具不受影响
ks_problem() {
  warn "$1"; KS_FAILED=1
  KS_LEFT="${KS_LEFT}  bash install.sh --killswitch（断网开关：$1）
"
}

# 条件不满足、还没开始问：专门来装断网开关时算没做成；完整安装时只说明，用户本来就没要求装它
ks_unready() { if [ "$KILLSWITCH" = 1 ]; then ks_problem "$1"; else skip "暂不处理断网开关：$1"; fi; }

# 读状态文件里的一项，读不到输出空；数组输出个数
ks_get() { plutil -extract "$1" raw -o - "$KS_STATUS" 2>/dev/null || true; }

# 等到某个时刻之后的一轮自检，最多约 30 秒。参数：时刻（秒）
ks_wait() {
  local at told=0
  for _ in $(seq 30); do
    at=$(ks_get checked_at)
    case "$at" in ''|*[!0-9]*) ;; *) if [ "$at" -ge "$1" ]; then return 0; fi ;; esac
    if [ "$told" = 0 ]; then told=1; say '[等待] 断网开关的后台自检，最多约 30 秒'; fi
    sleep "$KS_SLEEP"
  done
  return 1
}

ks_can_ask() { [ "$DRY_RUN" = 0 ] && [ "$ASSUME_YES" = 0 ] && [ -t 0 ]; }
ks_sha() { shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1 || true; }
ks_guard_version() { "$1" --version 2>/dev/null | awk 'END{print $NF}' || true; }

# agent-net-guard 太旧时先升级。守护文件是复制出去的，升级后要重装一遍，否则守护用的还是旧版
ks_upgrade_guard() {
  local cmd="$1" to dir=''
  to=$(readlink "$cmd" || true)
  case "$to" in
    "$TOOL_ENVS"/*) ;;
    *) ks_problem "agent-net-guard 低于 ${KS_MIN}，又不是本脚本装的，请先用原来的方式升级"; return 1 ;;
  esac
  if ! ask_no "断网开关要用 agent-net-guard ${KS_MIN} 以上，现在是 $(ks_guard_version "$cmd")。是否升级？"; then
    decline 'agent-net-guard 没有升级，断网开关不处理'; return 1
  fi
  watch_slow agent-net-guard - 0 60 "$(dirname "$to")/python3" -I -m pip --isolated --disable-pip-version-check install -U \
    --index-url https://pypi.org/simple agent-net-guard || { ks_problem 'agent-net-guard 升级失败，原因见上面'; return 1; }
  if guard_enabled; then dir=$(dirname "$(new_shell_cmd claude)"); elif [ -x "$GUARD_DIR/claude" ]; then dir="$GUARD_DIR"; fi
  if [ -n "$dir" ]; then
    "$cmd" install-shim --dir "$dir" || { ks_problem '升级后守护文件没有更新，请运行 agent-net-guard-setup install-shim'; return 1; }
  fi
  if ! version_ge "$(ks_guard_version "$cmd")" "$KS_MIN"; then ks_problem "升级后仍低于 ${KS_MIN}"; return 1; fi
  ok "agent-net-guard 已升级到 $(ks_guard_version "$cmd")"
}

# 导出断网开关的三个文件，记下导出时打印的校验值。之后不重算：临时目录归用户所有，重算就发现不了中途被改
ks_export() {
  local out
  killswitch_cleanup   # 可能是第二次导出：升级前先导出过一次，用来查节点地址
  KS_TMP=$(mktemp -d) || return 1
  out=$("$1" killswitch-files --out "$KS_TMP" || true)
  ks_listed() { printf '%s\n' "$out" | awk -v f="/$1" 'length($1) == 64 && substr($0, length($0) - length(f) + 1) == f {print $1; exit}'; }
  KS_SHA_BIN=$(ks_listed killswitch-root); KS_SHA_PLIST=$(ks_listed "$KS_PLIST_NAME"); KS_SHA_INST=$(ks_listed install-root.sh)
  [ -n "$KS_SHA_BIN" ] && [ -n "$KS_SHA_PLIST" ] && [ -n "$KS_SHA_INST" ]
}

# 查现在的 Clash 配置断网开关认不认。认不了时输出“域名 域名节点数 节点总数”，或“其它 断网开关自己给的原因”；
# 认得了、或没法判断，都不输出。
# 直接用断网开关自己的解析和校验，不另写一份：两边规则不一致，会拦住本来能用的人。只以当前用户运行，不改任何东西
ks_node_problem() {
  "$KS_CLT_PY" -I -c '
import ipaddress, sys
def out(s):   # 原因里可能带配置里的文字，去掉控制字符；直接写 UTF-8，不受终端语言设置影响
    sys.stdout.buffer.write("".join(c if c.isprintable() else " " for c in s).encode("utf-8", "replace"))
m = {"__name__": "ks"}
exec(compile(open(sys.argv[1], encoding="utf-8").read(), "killswitch-root", "exec"), m)
def domain(raw):
    try:
        ipaddress.ip_network(raw.strip().strip("\"\u0027"), strict=False)
    except ValueError:
        return True
    return False
servers = []
try:
    servers, excludes, device = m["parse_clash_yaml"](open(sys.argv[2], encoding="utf-8", errors="replace").read())
    nodes, direct = m["validate_clash"](servers, excludes, device)
    m["merge_allow"](nodes, direct, [])   # 放行地址的数量上限在这一步查
except m["KillswitchError"] as e:
    n = sum(map(domain, servers))
    m["LANG"] = "zh"
    out("域名 %d %d" % (n, len(servers)) if n else "其它 " + e.text())
' "$KS_TMP/killswitch-root" "$DATA/clash-verge.yaml" 2>/dev/null || true
}

# 认不了就不往下问：否则要装完、输过密码，到生成放行名单时才发现用不了
ks_fit() {
  local r
  r=$(ks_node_problem)
  case "$r" in
    '') return 0 ;;
    '域名 '*) r="${r#* }"; r="Clash 有 ${r#* } 个节点，其中 ${r% *} 个的地址是域名，而它只能按 IP 地址放行节点。换成节点地址是公网 IPv4 的订阅后再来" ;;
    *) r="${r#* }。改好 Clash 配置后再来" ;;
  esac
  KS_UNFIT=1; ks_unready "现在的 Clash 配置用不了断网开关：${r}"
  return 1
}

ks_same() { [ "$(ks_sha "$KILLSWITCH_BIN")" = "$KS_SHA_BIN" ] && [ "$(ks_sha "$KS_PLIST")" = "$KS_SHA_PLIST" ]; }

# 安装或更新。与官方手册的步骤一致：先放进 root 所有的暂存目录，在那里核对校验值，再运行其中的安装脚本。
# 直接用 root 运行用户目录里的文件，等于把 root 权限交给任何能改这些文件的程序。
ks_install() {
  local f want got
  as_root /bin/mkdir -p -m 755 "$KS_LIBEXEC" && as_root /bin/rm -rf "$KS_STG" && as_root /bin/mkdir -m 755 "$KS_STG" || {
    ks_problem '没有装上：建不了暂存目录，或密码没有通过'; return 1; }
  for f in install-root.sh killswitch-root "$KS_PLIST_NAME"; do
    case "$f" in install-root.sh) want="$KS_SHA_INST" ;; killswitch-root) want="$KS_SHA_BIN" ;; *) want="$KS_SHA_PLIST" ;; esac
    got=''
    if /bin/cat "$KS_TMP/$f" | as_root /usr/bin/tee "$KS_STG/$f" >/dev/null && as_root /bin/chmod -N "$KS_STG/$f"; then
      got=$(as_root /usr/bin/shasum -a 256 "$KS_STG/$f" | cut -d' ' -f1 || true)
    fi
    if [ "$got" != "$want" ]; then
      as_root /bin/rm -rf "$KS_STG" || true
      ks_problem "没有装上：${f} 的校验值对不上"; return 1
    fi
  done
  KS_SINCE=$(date +%s)   # 密码已输过，从这里算起，免得把旧程序的自检当成新程序的
  if ! as_root /bin/sh "$KS_STG/install-root.sh" || ! ks_same; then
    # 旧程序刚写的状态还很新，留着会让马上重跑时误以为自检正常；自检要是还在运行，10 秒内会重新写
    as_root /bin/rm -f "$KS_STATUS" || true
    ks_problem '没有装上，原因见上面的输出'; return 1
  fi
}

# 首次设置：提示语言、Clash 是谁在用、放行名单。名单由用户自己核对后输入 yes，脚本不代答
ks_configure() {
  local lang
  if [ "$(ks_get clash_config)" = missing ]; then
    lang=$(head -1 "$HOME/.config/agent-net-guard/lang" 2>/dev/null || true)
    case "$lang" in zh|en) ;; *) lang=zh ;; esac
    as_root "$KILLSWITCH_BIN" config set-lang "$lang" || warn '提示语言没有设上，不影响使用'
    as_root "$KILLSWITCH_BIN" config set-clash-user "$(id -un)" || { ks_problem '已装好，但没有设上 Clash 用户，原因见上面'; return 1; }
  fi
  say '下面会列出断网时仍然放行的地址，核对后输入 yes 再按回车。'
  as_root "$KILLSWITCH_BIN" reload || { ks_problem '已装好，但还没有生成放行名单'; return 1; }
}

# 用 root 完成“打开、确认能上网、不通就关回”，中间不需要再输密码。参数：on；或 dns 加查号台地址。
# 放在一个进程里并忽略 Control+C 和关窗口：由外面的脚本负责关回的话，脚本被结束就没人关，电脑会一直上不了网。
# 输出先收下再打印：窗口关掉后直接打印会出错，可能让“关回”半途而废。
# 退出码：0 已打开、能上网；10 打不开，已关回；11 上不了网，已关回；12 没有放行名单；13 没能关回。
# shellcheck disable=SC2016  # 整段交给 root 的 bash 执行，不在这里展开
KS_ROOT_SCRIPT='
trap "" HUP INT QUIT TERM TSTP PIPE
KS=/usr/local/libexec/clash-killswitch/killswitch-root
ALLOW="/Library/Application Support/clash-killswitch/state/allow.json"
what=$1; shift
show() { printf "%s\n" "$*" 2>/dev/null; return 0; }
ks() { local o r=0; o=$("$KS" "$@" 2>&1) || r=$?; show "$o"; return "$r"; }
turn_on() { if [ "$what" = on ]; then ks on; else ks config dns-guard on "$@"; fi; }
turn_off() { if [ "$what" = on ]; then ks off; else ks config dns-guard off; fi; }
stuck() { if [ "$what" = on ]; then show "没能关回，请运行：sudo $KS off"; else show "没能关回，请运行：sudo $KS config dns-guard off"; fi; exit 13; }
back() { turn_off || { /bin/sleep 2; turn_off; } || stuck; exit "$1"; }
[ -s "$ALLOW" ] || exit 12
turn_on "$@" || back 10
show "已打开，正在确认能不能上网（最多约 12 秒）"
p=""; good=0
for u in https://api.ipify.org https://icanhazip.com https://ifconfig.me/ip; do
  /usr/bin/curl -q -4 -fsS -m 12 --noproxy "*" -o /dev/null "$u" 2>/dev/null & p="$p $!"
done
for i in $p; do if wait "$i"; then good=1; fi; done
if [ "$good" = 1 ]; then show "能上网"; exit 0; fi
show "上不了网，正在关回"
back 11
'

# 参数：on 或 dns、名称、关闭命令、（dns 时）查号台地址。返回 0 表示已打开。
# 期间按 Control+C 先记下，等说清楚开关停在什么状态再退出；直接退出的话，“没能关回”就没人告诉用户
ks_turn_on() {
  local r=0
  KS_INT=0; trap 'KS_INT=1' INT QUIT
  ks_turn_on_now "$@" || r=$?
  trap - QUIT; trap on_int INT
  if [ "$KS_INT" = 1 ]; then on_int; fi
  return "$r"
}

ks_turn_on_now() {
  local what="$1" name="$2" off="$3" rc=0 now
  shift 3
  say "以后要关掉，运行：${off}"
  # 先单独过密码：后面的退出码才能说明开关的状态
  as_root -v || { ks_problem "密码没有通过，没有打开${name}"; return 1; }
  as_root /bin/bash -p -c "$KS_ROOT_SCRIPT" ks "$what" "$@" || rc=$?
  case "$rc" in
    0) ok "${name}已打开，能上网"; return 0 ;;
    10) ks_problem "${name}打不开，已关回，原因见上面"; return 1 ;;
    11) ks_problem "${name}打开后上不了网，已关回"; return 1 ;;
    12) ks_problem '还没有放行名单'; return 1 ;;
    13) ;;
    *) # 中途被强制结束。状态文件可能还是打开之前写的，要等下一轮自检之后才作数
      now=$(date +%s)
      if ks_wait "$((now + 1))" && [ "$(if [ "$what" = on ]; then ks_get intent; else ks_get dns_guard.enabled; fi)" = "$(if [ "$what" = on ]; then echo off; else echo false; fi)" ]; then
        ks_problem "${name}没有打开（中途被结束，退出码 ${rc}）。要是上不了网，运行：${off}"; return 1
      fi ;;
  esac
  fail "${name}可能仍开着，没能确认已关回。上不了网时运行：${off}"
  KS_FAILED=1
  KS_LEFT="${KS_LEFT}  ${off}（${name}可能仍开着）
"
  return 1
}

# 只接受 1～4 个 IPv4 地址，用空格或逗号分隔
ks_valid_dns() {
  local n=0 ip o
  for ip in $(printf '%s' "$1" | tr ',' ' '); do
    [[ "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
    for o in $(printf '%s' "$ip" | tr . ' '); do [ "$((10#$o))" -le 255 ] || return 1; done
    n=$((n + 1))
  done
  [ "$n" -ge 1 ] && [ "$n" -le 4 ]
}

# 现在能不能打开：Clash 正常，而且打开之前本来就能上网。否则打开后不通，分不清是谁的问题
ks_net_ok() {
  local why=''
  if ! clash_ready; then why="$CLASH_REASON"; elif [ -z "$(exit_ip --noproxy '*')" ]; then why='现在上不了外网'; fi
  if [ -z "$why" ]; then return 0; fi
  # 开关开着时，上不了网很可能就是它拦的
  if [ "$(ks_get intent)" = on ]; then why="${why}；断网开关开着，急着上网可以先关掉：sudo ${KILLSWITCH_BIN} off"; fi
  ks_unready "$why"; return 1
}

ks_open() {
  case "$(ks_get intent)" in
    on) skip '断网开关已打开' ;;
    off)
      ks_net_ok || return 1
      if ! ask_no '是否打开断网开关？打开后 Clash 一退出，整台电脑都上不了外网；重启电脑不会自动关闭'; then
        decline '断网开关没有打开'; return 1
      fi
      ks_turn_on on 断网开关 "sudo $KILLSWITCH_BIN off" || return 1 ;;
    *) ks_problem "读不到断网开关的状态（${KS_STATUS}）"; return 1 ;;
  esac
  # 以前就开着的也要看：自检不正常说明实际没有拦住，不能当成已经做好
  case "$(ks_get result)" in
    ok|repaired) ;;
    *) ks_problem "断网开关已打开，但自检不正常，查看原因：clash-killswitch status；要关掉：sudo ${KILLSWITCH_BIN} off"; return 1 ;;
  esac
}

ks_open_dns() {
  local ips
  if [ "$(ks_get dns_guard.enabled)" = true ]; then skip '查号码保护已打开'; return 0; fi
  ks_net_ok || return 0
  if ! ask_no '是否打开查号码保护？上网前要先查网址对应的地址（DNS），打开后这一步也只走 Clash'; then
    decline '查号码保护没有打开'; return 0
  fi
  while :; do
    printf '%s [询问] 用哪些 DNS 服务器？只能填公网 IPv4 地址，多个用空格隔开，直接回车用 1.1.1.1 8.8.8.8：' "$(date +%H:%M:%S)"
    read -r ips || { echo; decline '查号码保护没有打开'; return 0; }
    ips="${ips:-1.1.1.1 8.8.8.8}"
    if ks_valid_dns "$ips"; then break; fi
    echo '只能填 1 到 4 个 IPv4 地址，如 1.1.1.1 8.8.8.8。'
  done
  # shellcheck disable=SC2046  # 已核对只有数字和点，要拆成多个参数
  ks_turn_on dns 查号码保护 "sudo $KILLSWITCH_BIN config dns-guard off" $(printf '%s' "$ips" | tr ',' ' ') || return 0
}

# 入口。完整安装的最后问，或用 --killswitch 单独运行；中断后重跑会从没做完的地方接着做
setup_killswitch() {
  step '整机断网开关（可选）'
  local cmd fresh=0 why=''
  if ! tool_ready agent-net-guard-setup; then
    if [ "$KILLSWITCH" = 1 ]; then die '要先装 agent-net-guard：bash install.sh --only agent-net-guard' 3; fi
    skip '没有装 agent-net-guard，不处理断网开关'; return 0
  fi
  cmd=$(real_cmd agent-net-guard-setup)
  if [ ! -x "$KS_CLT_PY" ]; then ks_unready '缺少苹果命令行工具，请先运行 xcode-select --install'; return 0; fi
  if [ ! -f "$DATA/clash-verge.yaml" ]; then ks_unready 'Clash 还没有运行过，请先装好并导入配置'; return 0; fi

  if [ ! -e "$KILLSWITCH_BIN" ]; then
    # 取不出文件时这里不说，同意安装后还会再取一次并说明
    if ks_export "$cmd"; then ks_fit || return 0; fi
    if ! ask_no '是否安装整机断网开关？打开后 Clash 一退出，整台电脑都上不了外网。这一步只安装，打不打开下面再问'; then
      decline '已选择不安装断网开关'; return 0
    fi
    fresh=1
  fi
  if ! version_ge "$(ks_guard_version "$cmd")" "$KS_MIN"; then ks_upgrade_guard "$cmd" || return 0; fi
  if ! ks_export "$cmd"; then ks_problem '取不出断网开关的安装文件'; return 0; fi
  # 文件一样还不够：上次装到一半停下时，文件已经放好，但后台的自检没有启动，只有重装才能修好
  if ! ks_same; then why='断网开关的程序与 agent-net-guard 里的不同，是否更新？'
  elif ! ks_wait "$(($(date +%s) - 30))"; then why='断网开关的后台自检没有在运行，是否重新安装？'; fi
  if [ "$fresh" = 0 ] && [ -z "$why" ]; then
    skip '断网开关已安装，是最新的'
  else
    if [ "$fresh" = 0 ] && ! ask_no "${why}原来的设置和开关状态不变"; then
      # 没同意更新是用户的选择；自检没在运行时，规则被清掉就没人补，要留在清单里
      if ks_same; then ks_problem "后台自检没有在运行，拦截规则被清掉时不会自动补上；要关掉断网开关：sudo ${KILLSWITCH_BIN} off"; else decline '断网开关没有更新'; fi
      return 0
    fi
    ks_install || return 0
    ok '断网开关已安装（没有改变开关状态）'
    ks_wait "$KS_SINCE" || { ks_problem '已装好，但 30 秒内没有自检，稍后重新运行'; return 0; }
  fi

  case "$(ks_get clash_config)" in
    ok|missing) ;;
    invalid) ks_problem '断网开关的设置文件有问题，按手册处理：'"$KILLSWITCH_DOC"; return 0 ;;
    *) ks_problem "读不到断网开关的状态（${KS_STATUS}）"; return 0 ;;
  esac
  case "$(ks_get clash_config) $(ks_get allow)" in
    'ok '[1-9]*) ;;
    *)
      if ! ks_can_ask; then ks_problem '已装好，还没有设置完，要在终端里运行'; return 0; fi
      if [ "$fresh" = 0 ]; then ks_fit || return 0; fi
      if [ "$fresh" = 0 ] && ! ask_no '断网开关装好了但还没有设置完，是否接着做？'; then decline '断网开关没有设置完'; return 0; fi
      ks_configure || return 0 ;;
  esac
  ks_open || return 0
  ks_open_dns
}

# 结尾清单里“可选”的部分
ks_optional() {
  local s=''
  if [ "$KS_UNFIT" = 1 ]; then return 0; fi   # 前面已说明用不了，不再建议去装
  if [ ! -e "$KILLSWITCH_BIN" ]; then s='没有安装'
  elif [ "$(ks_get intent)" != on ]; then s='没有打开'
  elif [ "$(ks_get dns_guard.enabled)" != true ]; then
    printf '可选，没有打开（不影响使用）：\n  bash install.sh --killswitch（查号码保护，只在断网开关打开时起作用）\n'; return 0
  else return 0; fi
  printf '可选，%s（不影响使用）：\n  bash install.sh --killswitch（整机断网开关，Clash 一退出就整台电脑断外网）\n  说明见 %s\n' "$s" "$KILLSWITCH_DOC"
}

# --killswitch 单独运行时的结尾
ks_finish() {
  printf '\n'
  if [ "$DRY_RUN" = 1 ]; then say '预览结束，没有改动电脑。'; return 0; fi
  if [ -n "$KS_LEFT" ]; then printf '还没做完的事：\n%s' "$KS_LEFT"; fi
  if [ "$KS_FAILED" = 1 ]; then say '断网开关没有全部做完，处理后重新运行，会接着做。'; exit 1; fi
  say '断网开关处理完毕。'
}
