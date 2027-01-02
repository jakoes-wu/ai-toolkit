#!/bin/bash
# 装完后的核对（真实 Clash）。前置条件：install.sh 已完整跑过一遍。用法：bash tests/e2e/verify.sh <install.sh> basic|killswitch|toggle
set -uo pipefail
bad=0; S=/var/run/clash-verge-service/users/$(id -u)/verge-mihomo.sock
want() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: 期望 $3，实际 $2"; bad=1; fi; }
newterm() { env -i HOME="$HOME" USER="$USER" LOGNAME="$USER" SHELL=/bin/zsh TERM=dumb PATH=/usr/bin:/bin:/usr/sbin:/sbin /bin/zsh -lic "$1" </dev/null 2>&1; }
api() { curl -s -m 5 --noproxy '*' --unix-socket "$S" "$@"; }
iface() { route -n get 1.1.1.1 | awk '/interface:/{print $2}'; }

if [ "$2" = basic ]; then
launchctl print system/io.github.clash-verge-rev.clash-verge-rev.service | grep 'state = running' >/dev/null; want '后台服务在运行' "$?" 0
want '默认流量走虚拟网卡' "$(iface)" utun1024
before=$(grep -c 'ipify' /tmp/node.log)
curl -4 -s -m 15 --noproxy '*' https://api.ipify.org >/dev/null; want '不设代理也能上网' "$?" 0
sleep 1; after=$(grep -c 'ipify' /tmp/node.log); want '这次访问确实经过了节点' "$([ "$after" -gt "$before" ] && echo 是 || echo 否)" 是

out=$(/bin/bash "$1" --yes </dev/null 2>&1); want '重跑退出码' "$?" 0
echo "$out" | grep -E '运行结束|\[执行\]|\[不通过\]|\[失败\]'
case "$out" in *'执行 0 步'*) r=是 ;; *) r=否 ;; esac; want '重跑时没有重复执行' "$r" 是
/bin/bash "$1" --check; want '检查通过' "$?" 0
want '新终端 claude 经过守护' "$(newterm 'whence -p claude' | tail -1)" "$HOME/.local/share/agent-net-guard/bin/claude"
want '新终端 codex 经过守护' "$(newterm 'whence -p codex' | tail -1)" "$HOME/.local/share/agent-net-guard/bin/codex"
want '新终端里两个补全已登记' "$(newterm 'print -r -- "@@${_comps[install.sh]} ${_comps[multi-codex]}"' | sed -n 's/^@@//p')" '_ai_toolkit_install _multi_codex'
newterm 'claude-work --version'; want 'claude-work 能启动' "$?" 0
newterm 'codex-work --version'; want 'codex-work 能启动' "$?" 0
elif [ "$2" = killswitch ]; then
# 真实安装断网开关。先测只装不开；最后打开：本地代理的出口会被拦住，正好是“打开后上不了网”，应当自动关回
KS=/usr/local/libexec/clash-killswitch/killswitch-root; PL=/Library/LaunchDaemons/io.github.jakoes-wu.clash-killswitch.plist
ks() { out=$(/usr/bin/expect "$(dirname "$0")/killswitch.exp" "$1" "$2" "${3:-}" 2>&1); rc=$?; echo "$out"; }
has() { case "$out" in *"$2"*) want "$1" 有 有 ;; *) want "$1" 没有 有 ;; esac; }
st() { plutil -extract "$1" raw -o - /var/run/clash-killswitch.status 2>&1; }
want '开始时没有装' "$([ -e "$KS" ] && echo 有 || echo 没有)" 没有
# 断网开关只读这份文件，Clash 已经在运行、不会重新读它；名单从不生效，地址用哪个都行
Y="$HOME/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/clash-verge.yaml"
node() { sed -i '' "s/server: $1\$/server: $2/" "$Y"; want "节点地址换成 $2" "$(grep -c "server: $2\$" "$Y")" 1; }
echo '--- 断网开关认不了节点地址：不问、不装'
ks "$1" yes; want '节点是内网地址时退出码' "$rc" 1; has '说明原因' '节点 server不是公网地址：127.0.0.1。改好 Clash 配置'
node '127\.0\.0\.1' demo.example.com
ks "$1" yes; want '节点是域名时退出码' "$rc" 1; has '说明是域名' '有 1 个节点，其中 1 个的地址是域名'
want '都没有装' "$([ -e "$KS" ] && echo 有 || echo 没有)" 没有
echo '--- 换成公网地址，装好后核对名单时不同意'
node 'demo\.example\.com' 1.1.1.1
ks "$1" no; want '没同意名单时退出码' "$rc" 1; has '说明停在哪一步' '还没有生成放行名单'
want '没有打开' "$(st intent)" off
echo '--- 重跑，接着设置'
ks "$1" yes; want '接着设置的退出码' "$rc" 0; has '问过是否接着做' '是否接着做'; has '问过是否打开' '是否打开断网开关'
want '仍然没有打开' "$(st intent)" off; want '放行名单 1 条' "$(st allow)" 1
want '程序归 root 所有' "$(stat -f '%Su:%Sg %Lp' "$KS")" 'root:wheel 755'
d=$(mktemp -d); "$HOME/.local/bin/agent-net-guard-setup" killswitch-files --out "$d" >/dev/null
want '程序与工具自带的一致' "$(shasum -a 256 < "$KS")" "$(shasum -a 256 < "$d/killswitch-root")"
want '后台程序与工具自带的一致' "$(shasum -a 256 < "$PL")" "$(shasum -a 256 < "$d/$(basename "$PL")")"; rm -rf "$d"
want '后台自检在运行' "$(a=$(st checked_at); sleep 25; [ "$(st checked_at)" -gt "$a" ] && echo 是 || echo 否)" 是
want '自检之后看到 Clash 用户已设好' "$(st clash_config)" ok   # 这一项由后台自检写，设完后最多晚约 10 秒
want '没有装拦截规则' "$(sudo pfctl -a com.apple/clash-killswitch -s rules 2>/dev/null | wc -l | tr -d ' ')" 0
curl -4 -s -m 15 --noproxy '*' https://api.ipify.org >/dev/null; want '仍能上网' "$?" 0
echo '--- 再跑一次'
ks "$1" yes; want '再跑退出码' "$rc" 0; has '不重复安装' '断网开关已安装，是最新的'; want '还是没有打开' "$(st intent)" off
L=/var/log/clash-killswitch.log
rules() { sudo pfctl -a com.apple/clash-killswitch -s rules 2>/dev/null | wc -l | tr -d ' '; }
onoff() { tail -n "+$((n + 1))" "$L" | grep -oE '\] (on|off)$' | tr -d '] ' | tr '\n' ' '; }   # 这次开了、关了几回
back() {   # 关回之后：状态、规则、上网都要恢复
  want "$1：日志里先开后关" "$(onoff)" 'on off '; want "$1：已关回" "$(st intent)" off; want "$1：拦截规则已清空" "$(rules)" 0
  curl -4 -s -m 15 --noproxy '*' https://api.ipify.org >/dev/null; want "$1：恢复上网" "$?" 0
}
echo '--- 打开后上不了网，应当自动关回'
n=$(wc -l < "$L"); ks "$1" yes open
want '不通时退出码' "$rc" 1; has '不通时说明' '断网开关打开后上不了网，已关回'; back 不通
echo '--- 确认能不能上网时关掉终端窗口，也应当关回'
n=$(wc -l < "$L"); ks "$1" yes hangup; has '关窗口时开关是打开的' 'DRIVE_HANGUP on'
case "$out" in *正在关回*) want '窗口是在关回之前关掉的' 否 是 ;; *) want '窗口是在关回之前关掉的' 是 是 ;; esac
for _ in $(seq 40); do [ "$(st intent)" = on ] || break; sleep 1; done
back 关窗口
if [ "$(st intent)" != off ]; then echo '没有自动关回，由测试关掉'; sudo "$KS" off; fi
tail -n 20 "$L"
else
echo '--- 关掉 TUN'
api -X PATCH http://localhost/configs -d '{"tun":{"enable":false}}'; sleep 3
newterm 'claude-work --version'; want 'TUN 关闭时拒绝 claude-work' "$?" 75
newterm 'codex-work --version'; want 'TUN 关闭时拒绝 codex-work' "$?" 75
/bin/bash "$1" --check | grep 不通过; want 'TUN 关闭时检查不通过' "${PIPESTATUS[0]}" 1
api -X PATCH http://localhost/configs -d '{"tun":{"enable":true}}'; sleep 5
echo '--- 直连模式'
api -X PATCH http://localhost/configs -d '{"mode":"direct"}'; sleep 1
newterm 'claude-work --version' >/dev/null; want '直连模式时拒绝 claude-work' "$?" 75
api -X PATCH http://localhost/configs -d '{"mode":"global"}'; sleep 1
want '恢复后流量又走虚拟网卡' "$(iface)" utun1024
newterm 'claude-work --version' >/dev/null; want '恢复后 claude-work 又能启动' "$?" 0
fi
want '全程没有断网' "$([ -e /tmp/net-dead ] && echo 断过 || echo 没断)" 没断
exit $bad
