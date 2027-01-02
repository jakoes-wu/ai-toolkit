# ai-toolkit 使用手册：Clash、agent-net-guard、multi-claude、multi-codex

> 整理日期：2027-01-01。适用：M1 等 Apple 芯片的 Mac。
> 对应版本：Clash Verge Rev 2.6.0、agent-net-guard 0.3.0、multi-claude 0.25.0、multi-codex 0.15.0。

## 四个工具各做什么

| 工具 | 作用 |
| ---- | ---- |
| Clash（Clash Verge Rev） | 接管全机上网流量，按选定的节点出去 |
| agent-net-guard | 让终端里的 claude、codex 只经 Clash 上网，网络不合规就拒绝启动或暂停 |
| multi-claude | 在一台电脑上同时使用多个 Claude Code 账号 |
| multi-codex | 在一台电脑上同时使用多个 Codex 账号 |

四个都可以选装，第一次没装的以后重新运行就能补装。

## 在新电脑上安装

1. 要沿用旧电脑的 Clash 配置，先在旧电脑的工程目录里导出，没有旧配置就跳过：

   ```sh
   python3 scripts/export_clash_config.py
   ```

   配置导出到 `~/ai-toolkit-private/clash-config`，里面有全部节点的连接凭据和订阅地址。用隔空投送把 `clash-config` 目录传到新电脑，留在“下载”里就能识别。**不要发邮件、传网盘或放进代码仓库。**
2. 在新电脑的“终端”里下载并运行（压缩包约 80 MB，里面带着 Clash 安装包）：

   ```sh
   curl -fLO https://github.com/jakoes-wu/ai-toolkit/releases/latest/download/ai-toolkit-macos-arm64.zip
   unzip -q ai-toolkit-macos-arm64.zip && cd ai-toolkit
   bash install.sh
   ```

   请用上面的命令下载，不要用浏览器。浏览器下载的文件会带“来自互联网”标记，装 Clash 时会停下来问要不要去掉。也可以把旧电脑上的工程目录用隔空投送传过来。

3. 依次回答要不要装四个工具，直接回车就是“是”。
4. 中途会要求输入开机密码（装命令行工具时在终端里输，装 Clash 后台服务时在弹出的窗口里输）。
5. 装完**新开一个终端窗口**，再按手工步骤第 7 步末尾测一次守护能否拦住。

**看进度**：下载 Clash 和 Codex 时显示已下多少、速度和剩余时间，中断后重新运行会接着下。Claude Code 只显示已下多少。命令行工具看不到进度，每分钟报一次用时。出现 `[较慢]` 时可以在 Clash 里换个节点。

**结束时**会列出还没做的事和对应的命令，例如还没建账号、还没登录。

**安装日志**在 `~/Library/Logs/ai-toolkit/`，边装边写，中途关掉窗口也有记录，保留最近 10 份。里面可能有节点服务器地址、出口 IP、账号名和登录信息，发给别人前先看一遍。

新旧电脑默认选中同一个节点。要用不同出口，在新电脑的 Clash 界面里另选即可，重新运行脚本不会改回去。

## Clash 从哪里装、配置从哪里来

安装包按下面的顺序找：

1. `--clash-url` 指定的 https 地址；
2. `packages/` 里的离线包（发布页的压缩包自带，用 `git clone` 下载的没有）；
3. GitHub 上的最新版。

不管从哪里来，都要通过官方签名核对才会安装。已装的版本不比它旧就跳过，不会降级。

导出的配置按下面的顺序找，用第一个找到的：

1. `--clash-config` 指定的目录；
2. `~/ai-toolkit-private/clash-config`；
3. `~/Downloads/clash-config`。

放在工程目录里的不会使用，免得跟着代码传上网。找到以后：

- 找到配置，新电脑上又没有配置：直接导入。
- 都没有：提示后跳过。以后把目录放进来重新运行，或在 Clash 界面里手工导入订阅。
- 新电脑上已经有配置：会问要不要覆盖，直接回车是保留。加 `--force-import` 就不问、直接覆盖。覆盖前都会先备份。

旧电脑上的节点或密钥变了，先在旧电脑上重新导出，传过去后再强制导入：

```sh
python3 scripts/export_clash_config.py          # 旧电脑
bash install.sh --only clash --force-import     # 新电脑
```

## 常用命令

| 命令 | 作用 |
| ---- | ---- |
| `bash install.sh` | 逐项询问后安装，可反复运行 |
| `bash install.sh --only multi-codex` | 只装指定的，可用逗号写多个 |
| `bash install.sh --check` | 只检查，不改动电脑 |
| `bash install.sh --dry-run` | 只显示哪些会跳过、哪些会执行 |
| `bash install.sh --claude work,personal` | 直接指定要建的 Claude 账号，Codex 用 `--codex` |
| `bash install.sh --update-package` | 只把 `packages/` 里的 Clash 离线包更新到官方最新版 |
| `bash install.sh --setup-completion` | 只开启本脚本的 Tab 补全 |
| `bash install.sh --killswitch` | 只处理整机断网开关：安装、打开、打开查号码保护，逐项询问，默认都不做 |
| `bash install.sh --yes` | 不提问，用默认答案；不登录，最后列出登录命令 |
| `bash install.sh -h` | 全部选项 |

`--lang zh` 或 `--lang en` 指定 agent-net-guard 和 multi-claude 的提示语言；不给时会问，默认中文。安装过程本身目前只有中文。

`--platform` 留给以后支持其它系统，目前只有 `macos-arm64`。

**按 Tab 补全**（zsh，macOS 默认的终端）：完整安装时自动开启，用 `--only` 补装时不会，可以单独运行 `bash install.sh --setup-completion`。新开终端后：

- 输入 `bash install.sh --` 再按 Tab，列出全部选项和说明；
- `--only`、`--claude`、`--codex` 后面可以补名字，逗号后接着补；
- 脚本路径不要整段加引号，否则不会补全；路径里有空格时用 `\ ` 转义。

**没有可用的 Clash 时**：agent-net-guard 只装不打开；multi-claude、multi-codex 会先提醒，默认不装。

**账号登录可以跳过**，以后单独运行 `multi-claude login 名称`、`multi-codex login 名称`。

已完成的步骤显示 `[跳过]`。中途失败时，按提示处理后重新运行即可。全部装好后再运行一次的期望结果是“执行 0 步”。

## 哪些测过、哪些没测过

- 测过（2026-12-27）：在真实的交互式终端里按 Tab 补全，以及开启过程对 `~/.zshrc` 的改动。
- 测过（2026-12-27）：更新离线包，包括真实下载 2.6.0，以及下载中断、文件损坏、签名不对时保住原有离线包。
- 测过（在现有电脑的临时目录里）：离线包、指定地址、GitHub 三种来源的安装，升级与不降级，配置导入、保留和强制覆盖，四个工具分开补装，重复运行。
- 端到端测过（2026-12-26 起，GitHub 的空白机器，先清掉 Homebrew 和开发工具；macOS 15 是 2027-01-01 加的）：从空白状态一次装好四个工具，约 4 分钟；后台服务运行，首次启动后全机流量经过节点；重跑执行 0 步；关掉 TUN 后 claude、codex 被拦住，恢复后 claude 又能启动。那里的节点是测试机上的本地代理，系统密码框也事先免掉了。
- 整机断网开关（2027-01-01）：在 GitHub 的 macOS 15、26 机器上真实安装；打开后上不了网、确认期间关掉终端窗口，都自动关回并恢复上网。在一台已装好的 macOS 27 电脑上手工打开断网开关和查号码保护，都能正常上网。
- 没有测过：在密码框里输入开机密码、浏览器登录、在新电脑上用真实节点上网，这几步要在新电脑上确认。

## 手工步骤

脚本出问题或想了解细节时再看。期望结果都标了来源：【实测】是实际运行得到的，用户目录统一写成 `/Users/you`；【示意】没有实际运行，具体文字以屏幕为准。版本号与示例不同是正常的。

命令跑完后立刻执行 `echo $?`，输出 `0` 表示成功。

## 第 1 步：装好 Clash 并接管全部流量


1. 从 [Clash Verge Rev 发布页](https://github.com/clash-verge-rev/clash-verge-rev/releases) 下载文件名带 `aarch64` 的 dmg 并安装。
2. 导入订阅，选好节点。
3. 在设置里安装并开启**服务模式**，再打开 **TUN（虚拟网卡）模式**。
4. 运行模式选“规则”或“全局”，不要选“直连”。

检查 TUN 是否接管了上网流量：

```sh
route -n get 1.1.1.1 | grep interface
```

期望结果【示意】，网卡名是 `utun` 开头，不是 `en0`（自己改过网卡名的，以 Clash 里的设置为准）：

```text
  interface: utun1024
```

## 第 2 步：装命令行工具

```sh
xcode-select --install
```

期望结果【示意】：弹出安装窗口，点“安装”并等它完成。提示已经安装过也算正常。

检查：

```sh
xcode-select -p
```

期望结果【实测】：

```text
/Library/Developer/CommandLineTools
```

## 第 3 步：装 Claude Code 和 Codex

```sh
curl -fsSL https://claude.ai/install.sh | bash
curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_HOME=~/.local/share/ai-toolkit/codex sh
```

期望结果【示意】：两条结束时都提示安装成功，没有 `Error`。第二条最后问 `Start Codex now?`，直接回车。

第二条里的 `CODEX_HOME=…` 不能省：省掉的话，程序会装进 `~/.codex`，以后用 multi-codex 换默认账号时，所有账号的 codex 都会启动不了。

**新开一个终端窗口**，检查：

```sh
claude --version
codex --version
```

期望结果【实测】：

```text
2.1.358 (Claude Code)
codex-cli 0.179.0
```

如果提示 `command not found: claude`，先继续，第 5.2 步会把所需目录加进 PATH。

## 第 4 步：装三个工具

每个工具建一个独立的 Python 环境，再把命令链接到 `~/.local/bin`。整段一起粘贴：

```sh
mkdir -p ~/.local/bin ~/.local/share/ai-toolkit/envs
for p in agent-net-guard multi-claude-cli multi-codex; do
  d=~/.local/share/ai-toolkit/envs/$p
  /usr/bin/python3 -m venv --clear "$d" && "$d/bin/python3" -m pip --isolated install --index-url https://pypi.org/simple "$p"
done
cd ~/.local/share/ai-toolkit/envs
ln -sf "$PWD"/agent-net-guard/bin/{agent-net-guard,agent-net-guard-setup,clash-killswitch} ~/.local/bin/
ln -sf "$PWD"/multi-claude-cli/bin/multi-claude "$PWD"/multi-codex/bin/multi-codex ~/.local/bin/
cd
```

第二个的安装名是 `multi-claude-cli`，装好后的命令仍是 `multi-claude`。

期望结果【实测】，三个工具各有一行安装成功，例如：

```text
Successfully installed agent-net-guard-0.4.1
Successfully installed multi-claude-cli-0.25.0
Successfully installed multi-codex-0.15.0
```

## 第 5 步：启用 agent-net-guard

### 5.1 安装守护文件

**新开一个终端窗口**，执行：

```sh
agent-net-guard-setup lang zh
```

期望结果【实测】：

```text
语言已设为 zh（/Users/you/.config/agent-net-guard/lang）。运行中的看门狗要到受守护程序的下一个会话才换语言。
```

```sh
agent-net-guard-setup install-shim
```

期望结果【实测】：

```text
已生成程序名单 /Users/you/.config/agent-net-guard/programs
已安装 /Users/you/.local/share/agent-net-guard/bin/programs.default
已安装 /Users/you/.local/share/agent-net-guard/bin/agent-net-guard
已安装 /Users/you/.local/share/agent-net-guard/bin/clash-killswitch
已安装 /Users/you/.local/share/agent-net-guard/bin/claude
已安装 /Users/you/.local/share/agent-net-guard/bin/codex
已安装 /Users/you/.local/share/agent-net-guard/bin/agy
请把 /Users/you/.local/share/agent-net-guard/bin 放到 PATH 最前、排在真正程序所在目录之前，例如在 ~/.zshrc 里加：
  export PATH="/Users/you/.local/share/agent-net-guard/bin:$PATH"
然后新开终端，运行 agent-net-guard-setup install-shim --check 核对
```

`agy` 是 Antigravity 的命令，没装它也会列出，不用管。

### 5.2 设置 PATH

整段复制执行，它把两行设置加到 `~/.zshrc` 末尾。**只执行一次，两行顺序不能换**：

```sh
cat >> ~/.zshrc <<'ZSHRC'

export PATH="$HOME/.local/bin:$PATH"
export PATH="$HOME/.local/share/agent-net-guard/bin:$PATH"
ZSHRC
```

期望结果：没有输出。

以后若有别的软件往 `~/.zshrc` 后面再加 PATH 设置，可能让守护失效，要重做 5.3 的检查。

### 5.3 检查守护是否生效

**新开一个终端窗口**，执行：

```sh
whence -p claude codex
```

期望结果【实测】，两行都必须在 `agent-net-guard/bin` 下：

```text
/Users/you/.local/share/agent-net-guard/bin/claude
/Users/you/.local/share/agent-net-guard/bin/codex
```

```sh
agent-net-guard-setup install-shim --check
```

期望结果【实测】，每行都是“已是最新”，后面没有别的提醒：

```text
/Users/you/.local/share/agent-net-guard/bin/programs.default：已是最新
/Users/you/.local/share/agent-net-guard/bin/agent-net-guard：已是最新
/Users/you/.local/share/agent-net-guard/bin/clash-killswitch：已是最新
/Users/you/.local/share/agent-net-guard/bin/claude：已是最新
/Users/you/.local/share/agent-net-guard/bin/codex：已是最新
/Users/you/.local/share/agent-net-guard/bin/agy：已是最新
```

```sh
agent-net-guard check; echo "退出码 $?"
```

期望结果【实测】。**网络合规时这个检查本身什么都不输出**，只看到退出码 0：

```text
退出码 0
```

不合规时会逐条列出原因，退出码为 1。

## 第 6 步：建账号并登录

`work`、`personal` 是示例名，可以换成自己的名字或邮箱。

### 6.1 multi-claude

```sh
multi-claude lang zh
```

期望结果【实测】：

```text
[multi-claude] 语言已设为 zh（/Users/you/.config/multi-claude/lang）
```

```sh
multi-claude completion --install
```

作用是按 Tab 自动补全命令。期望结果【实测】：

```text
completion：installed /Users/you/.zshrc（请打开新终端）
```

```sh
multi-claude add work
multi-claude add personal
```

期望结果【实测】：

```text
[multi-claude] create config /Users/you/.config/multi-claude/config.json
[multi-claude] create account-dir /Users/you/.cc/work
[multi-claude] create launcher /Users/you/.local/bin/claude-work
[multi-claude] 下一步：multi-claude login work   （然后启动 claude-work）
[multi-claude] update config /Users/you/.config/multi-claude/config.json
[multi-claude] create account-dir /Users/you/.cc/personal
[multi-claude] create launcher /Users/you/.local/bin/claude-personal
[multi-claude] 下一步：multi-claude login personal   （然后启动 claude-personal）
```

```sh
multi-claude login work
multi-claude login personal
```

期望结果【示意】：浏览器打开 Claude 登录页，登录并授权后，终端提示登录成功。登录第二个账号前，先确认浏览器里登的是对应账号。

### 6.2 multi-codex

```sh
multi-codex add work
multi-codex add personal
```

期望结果【实测】（multi-codex 的提示是英文）：

```text
[multi-codex] create config ~/.config/multi-codex/config.json
[multi-codex] create account-dir ~/.cx/work
[multi-codex] create launcher ~/.local/bin/codex-work
[multi-codex] hint: next: log in with `multi-codex login work`
[multi-codex] update config ~/.config/multi-codex/config.json
[multi-codex] create account-dir ~/.cx/personal
[multi-codex] create launcher ~/.local/bin/codex-personal
[multi-codex] hint: next: log in with `multi-codex login personal`
```

```sh
multi-codex login work
multi-codex login personal
```

期望结果【示意】：浏览器打开 ChatGPT 登录页，完成后终端提示登录成功。

### 6.3 可选：不同账号走不同出口

先在 Clash 里配好对应的本机端口，再建账号时带上它：

```sh
multi-claude add work2 --proxy 7901
```

期望结果【实测】：与 6.1 的 `add` 相同，只是名字不同。用 `multi-claude list --offline` 查看，该账号的 PROXY 一栏是：

```text
http://127.0.0.1:7901
```

已建好的 Codex 账号可以用 `multi-codex set work --proxy 7901` 修改。

## 第 7 步：确认能用

```sh
multi-claude doctor --network
```

期望结果：最后一行是 **0 项错误**，全部登录后也没有登录警告。下面是登录之前的【实测】输出：

```text
正在检查 2 个账号的网络（api.anthropic.com, platform.claude.com）……
[warn] login work: 没有找到登录；请启动 `claude-work` 并登录
[warn] login personal: 没有找到登录；请启动 `claude-personal` 并登录
13 项正常，2 项警告，0 项错误
```

```sh
multi-codex doctor
```

期望结果：最后一行是 **0 fail**，登录后两条 `not logged in` 应消失。下面是登录之前的【实测】输出：

```text
ok    codex             codex-cli 0.179.0 (/Users/you/.local/share/agent-net-guard/bin/codex)
ok    config            loaded 2 account(s)
ok    migration         no unfinished migration or restore
ok    path              /Users/you/.local/bin is in PATH
ok    env               no variables that override per-account isolation
ok    default-dir       ~/.codex is a real directory (not migrated)
ok    drift             files match the configuration
warn  account:work      not logged in
      fix: multi-codex login work
warn  account:personal  not logged in
      fix: multi-codex login personal
ok    duplicates        no two accounts share one ChatGPT login
ok    bindings          0 binding(s)
9 ok, 2 warn, 0 fail
```

分别启动两个工具：

```sh
claude-work
codex-work
```

期望结果【示意】：进入各自的对话界面，发一句“你好”能收到回复。

### 测试守护能否拦住

1. 退出所有 claude 和 codex 会话。
2. 在 Clash 里关掉 TUN。
3. 执行：

   ```sh
   claude-work
   ```

4. 期望结果是**被拒绝启动**，退出码 75。提示格式来自实测，中间的原因为【示意】，可能不止一条：

   ```text
   [agent-net-guard] 网络不合规，已拒绝启动 claude：
     - Clash TUN 未开启
   [agent-net-guard] 恢复 Clash 的 TUN 与代理设置后重试；Clash 本身故障时可临时用 AGENT_NET_GUARD=off 跳过（不推荐）。
   ```

5. 把 TUN 重新打开。

如果关掉 TUN 后仍能启动，说明守护没生效，回到 5.3 检查。

## 可选：带走旧电脑的 Claude 设置

导出的文件不含登录和聊天记录，但设置里若写了密钥会一起带上，请像密码一样保管。

旧电脑上（账号名换成实际的）：

```sh
multi-claude export work ~/work-settings.tar.gz
```

期望结果【实测】，有几项设置就有几行“导出”：

```text
[multi-claude] 导出 settings.json
[multi-claude] 已写入 /Users/you/work-settings.tar.gz
```

用隔空投送把文件传到新电脑，放到用户目录下，再执行：

```sh
multi-claude import ~/work-settings.tar.gz work
```

期望结果【实测】：

```text
[multi-claude] 导入 settings.json：create
[multi-claude] 已把 work 导入 work
```

## 可选：整机断网开关

打开后，Clash 一退出，整台电脑都上不了外网。重启电脑不会自动关闭它。建议先用几天，稳定后再装：

```sh
bash install.sh --killswitch
```

完整安装的最后也会问，直接回车就是不装。需要 agent-net-guard 0.4.2 以上，太旧时会问要不要升级。

**先看节点能不能用**：断网开关只能按 IP 地址放行节点。订阅里只要有一个节点的地址不是公网 IPv4（例如是域名 `hk1.example.com`、内网地址或 IPv6），就用不了；Clash 直连名单（`route-exclude-address`）里有域名或网段也不行。脚本会先检查，用不了就说明原因，不再往下问。

依次问三件事，默认都是“否”：

1. **是否安装**：只安装，不打开。中间要输入开机密码，并核对断网时仍然放行的地址，没问题就输入 `yes`。
2. **是否打开**：Clash 正常、能上网时才会问。打开后马上确认能不能上网，不通就自动关回。确认期间关掉窗口也会做完。
3. **是否打开查号码保护**：断网开关打开后才会问。上网前要先查网址对应的地址（DNS），打开后这一步也只走 Clash。DNS 服务器默认用 1.1.1.1 和 8.8.8.8，可以改。

中途停下的，重新运行会接着做。以后要关掉：

```sh
sudo /usr/local/libexec/clash-killswitch/killswitch-root off
```

上不了网时先运行这一条。手工安装、日常操作和卸载见[断网开关操作手册](https://github.com/jakoes-wu/agent-net-guard/blob/main/docs/manual/killswitch-operations.md)。

## 以后升级

三个工具：

```sh
for d in ~/.local/share/ai-toolkit/envs/*; do "$d/bin/python3" -m pip --isolated install -U --index-url https://pypi.org/simple "$(basename "$d")"; done
agent-net-guard-setup install-shim
agent-net-guard-setup install-shim --check
```

第二条不能省，否则守护用的还是旧版。期望结果：第三条每行都是“已是最新”。以前用 pipx 装的，第一条换成 `pipx upgrade-all`。

Codex：

```sh
curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_HOME=~/.local/share/ai-toolkit/codex CODEX_NON_INTERACTIVE=1 sh
```

`CODEX_HOME=…` 不能省，原因见第 3 步。以前用 Homebrew 装的，改用 `brew upgrade --cask codex`。Claude Code 会自己升级。

Clash 分两步，先更新离线包，再升级已安装的（升级时会短暂断网）：

```sh
bash install.sh --update-package
bash install.sh --only clash
```

第一条只下载，核对校验值和官方签名后放进 `packages/`，旧的离线包移到废纸篓，已是最新就跳过。偶尔取不到官方校验值时，只核对签名。没有离线包时可以省掉第一条，第二条会直接从 GitHub 下载最新版。

下载时如果被强制结束或断电，`packages/` 里可能留下名字以 `.update.` 开头的隐藏目录，可以直接删除。

## 卸载与恢复

按需要做，不用的部分可以保留：

1. **Clash**：先在 Clash 设置里关掉 TUN（虚拟网卡模式），再卸载服务模式，然后退出应用，把“应用程序”里的 Clash Verge 移到废纸篓。关掉 TUN 后，上网恢复成原来的方式。
2. **agent-net-guard**：装过断网开关的，先按它的操作手册卸载断网开关。然后运行：

   ```sh
   rm -r ~/.local/share/agent-net-guard ~/.config/agent-net-guard
   rm -r ~/.local/share/ai-toolkit/envs/agent-net-guard
   rm ~/.local/bin/{agent-net-guard,agent-net-guard-setup,clash-killswitch}
   ```

3. **multi-claude、multi-codex**：账号目录和登录会保留。

   ```sh
   rm -r ~/.local/share/ai-toolkit/envs/{multi-claude-cli,multi-codex}
   rm ~/.local/bin/{multi-claude,multi-codex}
   ```

   以前用 pipx 装的，第 2、3 项里删 `envs` 和 `~/.local/bin` 的命令换成 `pipx uninstall 名称`，其余照做。名称是 agent-net-guard、multi-claude-cli、multi-codex。
4. **终端设置**：删掉 `~/.zshrc` 里 `# >>> ai-toolkit PATH >>>` 到 `# <<< ai-toolkit PATH <<<` 之间的内容。每次改动前的备份在 `~/.zshrc.bak.日期`。
   Tab 补全是另外两段，标记分别是 `ai-toolkit completion` 和 `multi-codex completion`，删掉即可；再删掉 `~/.local/share/ai-toolkit/completion.zsh`。同一目录里还有工具和 Codex 的程序，不要整个删。以后再做完整安装会重新加上。
5. **Clash 配置**：强制导入前的备份在 `~/Library/Application Support/` 下，名字以 `io.github.clash-verge-rev.clash-verge-rev.bak.` 开头。
6. **日志和下载缓存**：删掉 `~/Library/Logs/ai-toolkit/`（里面可能有登录信息）和 `~/Library/Caches/ai-toolkit/`。

7. **Codex**：删掉 `~/.local/share/ai-toolkit/codex`、`~/.local/bin/codex` 和 `~/.local/bin/codex-code-mode-host`。

Claude Code 和命令行工具可能还有别的用途，不在此列。

## 常见问题

| 现象 | 处理 |
| ---- | ---- |
| `command not found` | 新开终端再试；仍不行就检查 `~/.zshrc` 末尾的两行 PATH |
| “连不上 Clash 控制接口” | 确认 Clash Verge Rev 在运行，服务模式已安装并开启 |
| “Clash TUN 未开启” | 在 Clash 里打开 TUN |
| “Clash 处于直连模式” | 改成规则或全局模式 |
| 会话中途卡住不动 | 多半是网络断了被暂停，恢复 Clash 后自动继续 |
| “当前终端不能往‘应用程序’里写” | 账号是打开终端之后才设为管理员的。按 Command+Q 完全退出终端，重新打开再运行 |
| “命令行工具太旧” | 在“系统设置 → 通用 → 软件更新”里更新命令行工具，再重新运行 |
| 运行工具时报 `No module named …` | 苹果更新了自带的 Python。重新运行 `bash install.sh`，会自动重装 |
| 装 Clash 时问“来自互联网”标记 | 安装包是用浏览器下载的。选“是”接着装；不想去掉就按第 2 步的命令重新下载 |
| 登录页打不开 | 先跑 `agent-net-guard check`，再检查 Clash 节点 |

## 注意

- agent-net-guard 只在 Apple 芯片的 macOS 27.3 上人工测过，其它系统版本没测过。
- 它只管终端里启动的程序；桌面版和自带程序的编辑器插件要靠断网开关。
- 登录信息不要从旧电脑拷，在新电脑上重新登录。
