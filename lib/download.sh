# 下载、慢速提示和后台进程的收尾。由 install.sh 加载，不能单独运行；依赖 lib/common.sh。
# 目标：能拿到进度的都显示进度，慢了马上提示换节点，断了接着下。

CACHE_DIR="$HOME/Library/Caches/ai-toolkit"
# 刷新间隔。只有测试会改短；速度和提示时机都按“每次刷新算 2 秒 / 10 秒”计，不受它影响
DL_SLEEP="${AI_TOOLKIT_DL_SLEEP:-2}"
WATCH_SLEEP="${AI_TOOLKIT_WATCH_SLEEP:-10}"
DL_FILE=''      # 本次下载在缓存里的位置，由 download 设置
DL_LOCK=''      # 本进程占着的锁，防止两个安装同时写一个文件
BG_PIDS=' '     # 还在跑的后台进程，前后都留空格，便于整个编号匹配

add_bg()    { BG_PIDS="${BG_PIDS}$1 "; }
# 已经结束的要去掉：编号会被系统分给别的程序，留着就可能误杀
forget_bg() { BG_PIDS="${BG_PIDS/ $1 / }"; }

# 结束全部后台进程。不能只发一次信号就 wait：进程刚启动时信号可能被吞掉，会一直等下去。
# 整个函数丢弃错误输出，否则 bash 会把“Terminated”和后台代码原文打到屏幕上。
stop_bg() {
  {
    local p i
    for p in $BG_PIDS; do
      i=0
      while kill -0 "$p"; do
        i=$((i + 1)); if [ "$i" -gt 20 ]; then kill -9 "$p" || true; break; fi
        kill -TERM "$p" || true
        sleep 0.1
      done
      wait "$p" || true
    done
    BG_PIDS=' '
  } 2>/dev/null
}

file_size() { stat -f %z "$1" 2>/dev/null || echo 0; }

# 字节数写成 KB 或 MB
human() {
  if [ "$1" -lt 1048576 ]; then echo "$(($1 / 1024)) KB"; else echo "$(($1 / 1048576)).$(($1 % 1048576 * 10 / 1048576)) MB"; fi
}
duration() {
  if [ "$1" -lt 60 ]; then echo "$1 秒"; elif [ "$1" -lt 3600 ]; then echo "$(($1 / 60)) 分钟"; else echo "$(($1 / 3600)) 小时 $(($1 % 3600 / 60)) 分钟"; fi
}

# 跳转到最后的文件大小；查不到输出空。只认成功的回应：有的服务器拒绝这种查询，错误页的长度不能当成文件大小
remote_size() {
  { curl -fsSIL -m 20 --proto '=https' --proto-redir '=https' "$1" 2>/dev/null || true; } | tr -d '\r' |
    awk 'tolower($1) ~ /^http\// {n = ""; ok = ($2 ~ /^2/)} ok && tolower($1) == "content-length:" {n = $2} END {if (n + 0 > 0) print n}'
}

# 查发布信息里的一个文件，输出“版本 地址 sha256”，查不到输出空，没有校验值时第三项为空。
# 参数：发布信息的地址（GitHub 接口的格式，OpenAI 自己的下载站也用这种格式）、文件名的正则
release_asset_at() {
  { curl -fsSL -m 20 --retry 3 --retry-all-errors "$1" 2>/dev/null || true; } |
    ASSET="$2" /usr/bin/perl -MJSON::PP -0777 -ne '
      my $r = eval { decode_json($_) } or exit;
      my ($a) = grep { $_->{name} =~ /$ENV{ASSET}/ } @{ $r->{assets} || [] } or exit;
      my ($v) = ($r->{tag_name} || "") =~ /^(?:rust-)?v?([0-9][0-9A-Za-z.\-]*)$/ or exit;
      my ($s) = ($a->{digest} || "") =~ /^sha256:([0-9a-f]{64})$/;
      my $u = $a->{browser_download_url};
      print "$v $u " . ($s || "") if $u =~ m{^https://(?:github\.com|releases\.openai\.com/codex)/[\w./\-]+$};' || true
}
# 参数：仓库、发布（latest 或 tags/标签）、文件名的正则
release_asset() { release_asset_at "https://api.github.com/repos/$1/releases/$2" "$3"; }

# 接口有访问次数限制，取不到时用发布页的跳转地址查最新版本号（没有校验值）
latest_version() {
  curl -fsSI -m 20 --retry 3 --retry-all-errors "https://github.com/$1/releases/latest" 2>/dev/null |
    tr -d '\r' | sed -nE 's#^[Ll]ocation: .*/tag/v?([0-9][0-9A-Za-z.-]*)$#\1#p' || true
}

# 等后台的 curl，同时显示进度。参数：进程编号、正在写的文件、总大小（可为空）
show_progress() {
  local pid="$1" file="$2" total="$3" cur last=0 speed left line sizes='' n=0 quiet=0 hinted=-60
  while kill -0 "$pid" 2>/dev/null; do
    cur=$(file_size "$file")
    # 速度取最近 8 次刷新（约 16 秒）的平均，比瞬时值稳
    sizes="$sizes $cur"
    # shellcheck disable=SC2086  # 要拆成一个个数
    set -- $sizes
    while [ $# -gt 9 ]; do shift; done
    sizes="$*"; speed=0
    if [ $# -gt 1 ]; then speed=$(((cur - $1) / (($# - 1) * 2))); fi
    if [ "$speed" -lt 0 ]; then speed=0; fi
    left=''
    if [ -n "$total" ]; then
      line="[进度] $(human "$cur") / $(human "$total")，$((cur * 100 / total))%，$(human "$speed")/秒"
      if [ "$speed" -gt 0 ]; then left=$(((total - cur) / speed)); line="${line}，剩余约 $(duration "$left")"; fi
    else
      line="[进度] 已下载 $(human "$cur")，$(human "$speed")/秒"
    fi
    if [ -t 1 ]; then printf '\r%s\033[K' "$line"; elif [ $((n % 8)) = 7 ]; then say "$line"; fi

    if [ "$cur" = "$last" ]; then quiet=$((quiet + 1)); else quiet=0; fi
    last="$cur"; n=$((n + 1))
    # 同样的提示最多每 2 分钟一次；只提示，不打断下载
    if [ $((n - hinted)) -ge 60 ]; then
      line=''
      if [ "$quiet" -ge 15 ]; then line="已经 $((quiet * 2)) 秒没有新数据"
      elif [ "$n" -ge 8 ] && [ -n "$left" ] && [ "$left" -gt 600 ]; then line="现在约 $(human "$speed")/秒，预计还要 $(duration "$left")"; fi
      if [ -n "$line" ]; then
        hinted="$n"; if [ -t 1 ]; then printf '\n'; fi
        say "[较慢] ${line}。可以在 Clash 里换个节点，已下载的部分会保留，不用重来"
      fi
    fi
    sleep "$DL_SLEEP"
  done
  if [ -t 1 ]; then printf '\r\033[K'; fi
}

# 下到缓存，断线自动接着下。参数：地址、缓存文件
fetch_to_cache() {
  local url="$1" shown="${1%%\?*}" file="$2" part="$2.part" total before after rc code idle=0 pid
  if [ -f "$file" ]; then say '[续传] 上次已经下完，直接使用'; return 0; fi
  total=$(remote_size "$url")
  # 地址里问号后面可能有令牌，不显示，也就不会进日志
  say "下载 ${shown}$([ -z "$total" ] || echo "（$(human "$total")）")"
  before=$(file_size "$part")
  if [ "$before" -gt 0 ]; then say "[续传] 接着上次的 $(human "$before") 下载"; fi
  while :; do
    before=$(file_size "$part")
    if [ -n "$total" ] && [ "$before" -eq "$total" ]; then break; fi
    rc=0
    # 60 秒平均不到 1000 字节/秒就断开重连，免得挂在一条死连接上
    curl -fsSL -C - --proto '=https' --proto-redir '=https' --connect-timeout 20 --speed-limit 1000 --speed-time 60 \
      -w '%{http_code}' -o "$part" "$url" > "$part.code" 2> "$part.err" &
    pid=$!; add_bg "$pid"
    show_progress "$pid" "$part" "$total"
    wait "$pid" || rc=$?
    forget_bg "$pid"
    code=$(tr -cd '0-9' < "$part.code"); after=$(file_size "$part")
    case "$rc" in
      23) die "下载失败：写不进磁盘，请检查剩余空间（${CACHE_DIR}）" ;;
      33|36) code=416 ;;   # 服务器不支持从中间接着下
    esac
    # 返回 416（已有的部分比服务器上的文件还长）时 curl 接着下的退出码也是 0，所以先看 416 再看退出码
    if [ "$rc" = 0 ] && [ "$code" != 416 ]; then break; fi
    if [ "$code" = 416 ]; then
      if [ "$before" -gt 0 ]; then say '[续传] 接不上上次的进度，从头下载'; rm -f "$part"; fi
      idle=$((idle + 1))
    else
      case "$rc:$code" in
        22:408|22:429) idle=$((idle + 1)) ;;
        22:4*) die "下载失败：服务器返回 ${code}，地址可能已失效：${shown}" ;;
        *) if [ "$after" -gt "$before" ]; then idle=0; else idle=$((idle + 1)); fi ;;
      esac
    fi
    if [ "$idle" -ge 5 ]; then
      die "下载失败：连续 5 次没有进展（curl 退出码 ${rc}，$(tail -1 "$part.err")）。已下载的部分会保留，换个节点后重新运行即可接着下"
    fi
    say "[续传] 连接断了（curl 退出码 ${rc}），从 $(human "$(file_size "$part")") 接着下"
    sleep $((idle * DL_BACKOFF))
  done
  rm -f "$part.code" "$part.err"
  mv -f "$part" "$file"
}
DL_BACKOFF="${AI_TOOLKIT_DL_BACKOFF:-2}"   # 每次没有进展就多等这么多秒再试

# 占住一个缓存文件。链接的内容就是进程号，建链接是一步完成的，不会两边都成功。占用者已经不在时接管
lock_cache() {
  local lock="$1.lock" owner
  if [ "$DL_LOCK" = "$lock" ]; then return 0; fi
  unlock_cache
  if ! ln -sn "$$" "$lock" 2>/dev/null; then
    owner=$(readlink "$lock" || true)
    # 编号可能已经分给别的程序，所以还要看是不是 bash
    case "$(ps -p "${owner:-0}" -o command= 2>/dev/null || true)" in
      *bash*) die "另一个安装正在下载同一个文件（进程 ${owner}）。请到那个终端窗口看进度，或等它结束后再运行" ;;
    esac
    # 脚本被强杀时，它启动的 curl 可能还在写，这时接管会两边一起写坏
    owner=$(/usr/sbin/lsof -t "$1.part" 2>/dev/null | head -1 || true)
    if [ -n "$owner" ]; then die "上次被强制结束的安装还在后台下载（进程 ${owner}）。请等几分钟再运行，会接着用它下好的部分"; fi
    rm -f "$lock"
    ln -sn "$$" "$lock" 2>/dev/null || true
    # 两个安装同时接管时，后一个可能删掉前一个刚建的，所以稍等再确认一次是不是自己的
    sleep 0.3
    if [ "$(readlink "$lock" || true)" != "$$" ]; then die '另一个安装刚刚开始下载同一个文件，请等它结束后再运行'; fi
  fi
  DL_LOCK="$lock"
}
unlock_cache() { if [ -n "$DL_LOCK" ]; then rm -f "$DL_LOCK"; DL_LOCK=''; fi; }
# 退出时调用
download_cleanup() { stop_bg; unlock_cache; }

# 下载并核对。参数：地址、放到哪（空表示只留在缓存，位置见 DL_FILE）、官方 sha256（可为空）。
# 失败时自己停下，必须直接调用，不能放进 $(...)、if 或 ||：否则停不下来。
# 用完后调 drop_download 删缓存；签名不对时也要删，否则坏文件每次重跑都会命中。
download() {
  local url="$1" to="$2" sha="${3:-}" round got
  (umask 077; mkdir -p "$CACHE_DIR") || die "建不了下载目录 ${CACHE_DIR}"
  # 中断后再没接着下的旧文件，一个就有上百 MB，30 天后清掉
  find "$CACHE_DIR" -maxdepth 1 -type f -mtime +30 -delete 2>/dev/null || true
  # 名字里带上地址的哈希：不同来源的同名文件不能接在一起。不带校验值：它有时查不到，名字一变就接不上了
  DL_FILE="$CACHE_DIR/$(printf '%s' "$url" | shasum -a 256 | cut -c1-12)-$(basename "${url%%\?*}")"
  lock_cache "$DL_FILE"
  for round in 1 2; do
    fetch_to_cache "$url" "$DL_FILE"
    if [ -z "$sha" ]; then break; fi
    got=$(shasum -a 256 "$DL_FILE" | cut -d' ' -f1)
    if [ "$got" = "$sha" ]; then pass '安装包校验值与官方一致'; break; fi
    drop_download_file
    if [ "$round" = 2 ]; then die '安装包校验值与官方公布的不一致，已停止'; fi
    warn '下载的文件校验值不对，重新下载一次'
  done
  if [ -n "$to" ]; then cp "$DL_FILE" "$to" || die '复制下载的文件失败，请检查磁盘空间'; fi
}
drop_download_file() { if [ -n "$DL_FILE" ]; then rm -f "$DL_FILE"; fi; }
drop_download() { drop_download_file; DL_FILE=''; unlock_cache; }

# 看着一个目录，太久没有新内容就提示。在后台运行，主脚本不在了就自己退出
watch_loop() {
  local label="$1" dir="$2" report="$3" limit="$4" size last=0 quiet=0 wait_hint=0 secs=0
  trap - ERR; set +e
  while sleep "$WATCH_SLEEP" >/dev/null 2>&1 && kill -0 $$ 2>/dev/null; do
    if [ "$report" = 2 ]; then
      secs=$((secs + 10))
      # 被看着的命令可能停在一行中间，第一次提示前先换行
      if [ "$secs" = 60 ]; then printf '\n'; fi
      if [ $((secs % 60)) = 0 ]; then say "[进度] ${label} 还在进行，已 $((secs / 60)) 分钟。它自己不显示百分比，装完会自动继续"; fi
      continue
    fi
    size=0
    if [ "$dir" != - ]; then size=$(du -sk "$dir" 2>/dev/null | cut -f1); size=${size:-0}; fi
    if [ "$report" = 1 ] && [ "$size" -gt 0 ]; then say "[进度] ${label} 安装中，已下载 $(human $((size * 1024)))"; fi
    # 变小是下完后的清理，不算停滞
    if [ "$size" = "$last" ]; then quiet=$((quiet + 10)); else quiet=0; fi
    last="$size"; wait_hint=$((wait_hint - 10))
    if [ "$quiet" -ge "$limit" ] && [ "$wait_hint" -le 0 ]; then
      say "[较慢] ${label} 有一会儿没有新的下载了。如果还在下载，可以在 Clash 里换个节点；如果在安装，请再等等"
      wait_hint=120
    fi
  done
}

# 运行一个自己管下载的命令（pip、官方脚本），太久没动静时提示。命令的退出码原样返回。
# 参数：显示名、下载目录（没有就写 -）、报什么（1 报已下载量，0 不报，2 看不到下载量、只每分钟报一次用时）、多少秒没动静算慢、命令……
# 命令必须在前台、监视在后台：反过来命令就读不到键盘输入。
watch_slow() {
  local rc=0
  watch_loop "$1" "$2" "$3" "$4" &
  add_bg "$!"
  shift 4
  "$@" || rc=$?
  stop_bg
  return "$rc"
}
