# 防止 Clash 接管流量后整台测试机断网、日志全丢：连续约 2 分钟上不了网，就留下标记并停掉 Clash 后台服务。
n=0
while sleep 10; do
  if curl -s -m 8 -o /dev/null https://github.com; then n=0; else n=$((n + 1)); echo "$(date +%T) 上不了网 $n"; fi
  if [ "$n" -ge 7 ]; then
    echo "$(date +%T) 停掉 Clash 服务" | tee /tmp/net-dead
    route -n get 1.1.1.1; netstat -rn -f inet | head -40; tail -40 /tmp/node.log
    sudo launchctl bootout system/io.github.clash-verge-rev.clash-verge-rev.service; sudo pkill -f '[v]erge-mihomo'; exit 1
  fi
done
