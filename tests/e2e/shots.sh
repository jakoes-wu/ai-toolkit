#!/bin/bash
# 在测试机的“终端”窗口里运行安装，边装边截屏。只给 e2e.yml 用，不要在自己的电脑上运行：会截下整个屏幕。
# 前置条件：GitHub 的 macOS 机器（有登录的桌面）。用法：bash tests/e2e/shots.sh <install.sh> <输出目录>
# 产物：输出目录下的 1-install.log 和 shots/*.jpg（文件名是序号和时间）。退出码与安装相同，没跑完为 99。
set -uo pipefail
if [ "${1:-}" = -h ] || [ "${1:-}" = --help ]; then sed -n '2,4p' "$0" | sed 's/^# //'; exit 0; fi
if [ "${GITHUB_ACTIONS:-}" != true ] || [ $# -ne 2 ]; then echo '只能在 GitHub 测试机上运行，用法见 -h' >&2; exit 2; fi
here=$(cd "$(dirname "$0")" && pwd); log="$2/1-install.log"; rc=/tmp/install.rc; cmd=/tmp/install.command; n=0
mkdir -p "$2/shots"; : > "$log"

# 终端打开 .command 文件就会运行它。环境从空白开始，和新电脑一样；先把窗口移到左上角并调大，屏幕宽 1024，再宽右边就截不到
cat > "$cmd" <<EOT
#!/bin/bash
printf '\033[3;0;0t\033[8;42;136t'
env -i HOME="$HOME" USER="$USER" LOGNAME="$USER" TERM=xterm-256color LANG=zh_CN.UTF-8 PATH=/usr/bin:/bin:/usr/sbin:/sbin \\
  /usr/bin/expect '$here/drive.exp' '$1' 2>&1 | tee '$log'
echo "\${PIPESTATUS[0]}" > $rc
EOT
chmod +x "$cmd"
shot() {
  n=$((n + 1))
  # 截不了图不影响安装测试，但要留下原因
  screencapture -x -t jpg "$1/shots/$(printf %03d "$n")-$(date +%H%M%S).jpg" 2>> "$1/shots/errors.txt" || true
}
open -a Terminal "$cmd" || exit 99
last=-1; idle=0
# 每进入新的一步截一张；同一步里每 20 秒再截一张。最长 20 分钟
for _ in $(seq 400); do
  sleep 3
  now=$(grep -c '==> ' "$log"); idle=$((idle + 3))
  if [ "$now" != "$last" ] || [ "$idle" -ge 20 ]; then
    shot "$2"; last="$now"; idle=0
    open -a Terminal   # Clash 启动后窗口会盖住终端，先截到它，再把终端放回最前
  fi
  if [ -e "$rc" ]; then sleep 2; shot "$2"; break; fi
done
cat "$log"
[ -s "$2/shots/errors.txt" ] || rm -f "$2/shots/errors.txt"
echo "截图 $(find "$2/shots" -name '*.jpg' | wc -l | tr -d ' ') 张"
exit "$(cat "$rc" 2>/dev/null || echo 99)"
