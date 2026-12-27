#!/bin/bash
# 装完后的核对（真实 Clash）。前置条件：install.sh 已完整跑过一遍。用法：bash tests/e2e/verify.sh <install.sh> basic|toggle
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
