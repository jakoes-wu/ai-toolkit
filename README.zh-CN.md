# ai-toolkit

[English](README.md) | **简体中文**

[![CI](https://github.com/jakoes-wu/ai-toolkit/actions/workflows/ci.yml/badge.svg)](https://github.com/jakoes-wu/ai-toolkit/actions/workflows/ci.yml)
![Shell](https://img.shields.io/badge/bash-3.2%2B-blue)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%20(Apple%20silicon)-lightgrey)

一条命令，在新 Mac 上装好经 Clash 上网的 Claude Code 和 Codex。

```sh
curl -fLO https://github.com/jakoes-wu/ai-toolkit/releases/latest/download/ai-toolkit-macos-arm64.zip
unzip -q ai-toolkit-macos-arm64.zip && cd ai-toolkit
bash install.sh --dry-run    # 只预览，不改动电脑
bash install.sh              # 每个工具都先问要不要装，需要时会要求输入开机密码
```

装完后新开一个终端窗口再使用。

压缩包里带着 Clash Verge 安装包，其它都在线下载。请用上面的命令下载：用浏览器下载的文件会被 macOS 加上“来自互联网”标记，
安装程序会停下来问你怎么处理。也可以用 `git clone`，这时 Clash Verge 从它自己的发布页下载。

- **四个工具，都可选装。** Clash Verge Rev、[agent-net-guard](https://github.com/jakoes-wu/agent-net-guard)、
  [multi-claude](https://github.com/jakoes-wu/multi-claude)、[multi-codex](https://github.com/jakoes-wu/multi-codex)。
  这次不装的，以后可以补装。
- **可以反复运行。** 已完成的步骤会跳过，Clash Verge 和 Codex 下到一半中断的会接着下。
- **看得到进度。** Clash Verge 和 Codex 显示下载进度和剩余时间，网络慢了会提示，结束时列出还没做的事。
- **带走 Clash 设置。** 在旧电脑上导出，到新电脑上导入。
- **装之前先核对。** Clash Verge 通过官方开发者签名核对才会安装。

> 安装过程的提示目前只有中文。

## 会改动电脑上的什么

| 工具 | 改动 |
| ---- | ---- |
| Clash Verge Rev | 安装应用和后台服务。导入的配置如果开着 TUN，整台电脑的流量都会经过 Clash |
| agent-net-guard | 在 `claude`、`codex` 前面加一层检查；网络不由 Clash 接管时拒绝启动 |
| multi-claude | 同时安装 Claude Code，并在 `~/.zshrc` 里开启 Tab 补全 |
| multi-codex | 同时安装 Codex |

后三个还会在缺少时安装 Xcode 命令行工具，并在 `~/.zshrc` 里加一段带标记的设置（先备份）。它们用命令行工具里苹果自带的
Python 运行，各有独立的环境，放在 `~/.local/share/ai-toolkit/`；Codex 用 OpenAI 官方脚本安装，也放在那里。不需要
Homebrew；已经用 Homebrew 或 pipx 装好的工具不会动。

完整安装还会为 `bash install.sh` 开启 Tab 补全；multi-codex 会开启它自带的补全。两者都会在 `~/.zshrc` 里加一段带标记的设置（先备份）。

## 准备工作

Apple 芯片的 Mac，管理员账户。Claude Code 要求 macOS 13 以上，系统更旧时会提醒，然后继续安装。不要加 `sudo`；安装命令行
工具和 Clash 后台服务时会要求输入开机密码。

## 带走 Clash 设置

在旧电脑上：

```sh
python3 scripts/export_clash_config.py    # 写到 ~/ai-toolkit-private/clash-config
```

用隔空投送把 `clash-config` 目录传到新电脑。安装时依次查找 `--clash-config 目录`、`~/ai-toolkit-private/clash-config`、
`~/Downloads/clash-config`。都没有时，只安装 Clash，不做配置，可以在它的窗口里自己加订阅。

**导出的内容含节点凭据和订阅地址。** 不要发邮件、上传或放进代码仓库。导出工具拒绝写进 git 仓库。

## 选项

| 选项 | 作用 |
| ---- | ---- |
| `--only 名单` | 只处理这些：`clash`、`agent-net-guard`、`multi-claude`、`multi-codex` |
| `--clash-url 地址` | 从这个 https 地址下载 Clash Verge，仍要核对签名 |
| `--clash-config 目录` | 导出的 Clash 设置在哪 |
| `--force-import` | 先备份，再覆盖现有的 Clash 设置 |
| `--update-package` | 只把官方最新版 Clash Verge 安装包下载到 `packages/`，供离线安装；不动已安装的 Clash |
| `--setup-completion` | 只开启本脚本在 zsh 里的 Tab 补全。新开终端后，输入 `bash install.sh --` 再按 Tab |
| `--killswitch` | 只处理整机断网开关：安装、打开、打开查号码保护（DNS 保护），逐项询问，默认都不做 |
| `--claude 名单`、`--codex 名单` | 要建的账号 |
| `--lang zh\|en` | agent-net-guard 和 multi-claude 的提示语言；不给时会问，默认中文 |
| `--platform 名称` | 留给其它系统，目前只有 `macos-arm64` |
| `--check` | 只检查，不改动 |
| `--dry-run` | 只显示会做什么，不改动 |
| `-y`、`--yes` | 用默认答案 |

退出码：0 完成，1 某一步或检查没有通过，2 参数错误或系统不支持，3 前置条件不满足。

Clash 不能正常工作时，agent-net-guard 只装不打开；multi-claude、multi-codex 除非明确选“是”，否则不装。

**整机断网开关（可选）**：打开后 Clash 一退出，整台电脑都上不了外网。完整安装的最后会问要不要装，直接回车和 `--yes` 都是不装。
它只能按公网 IPv4 地址放行 Clash 节点，订阅里有节点的地址是域名时用不了，脚本会先检查并说明。
打开后脚本会马上确认能不能上网，不通就自动关回。以后要装或打开，运行 `bash install.sh --killswitch`。

## 测过什么

- 在 GitHub 的 macOS 15 和 26 机器上，先清掉 Homebrew 和开发工具，再测：完整安装；再运行一次没有任何改动；关掉 Clash 的
  TUN 后 `claude`、`codex` 被拦住。用的是虚构的 Clash 配置，系统密码框在那里是免掉的。
- 断网开关：在同样的测试机上真实安装，并在打开后上不了网、确认期间关掉终端窗口两种情况下，都自动关回；
  打开后正常上网，在一台 macOS 27 的 Mac 上手工测过。
- 没有在 macOS 13、14 上测过。
- 没有自动测过：在密码框里输入密码、在浏览器里登录。
- 不支持：Intel 芯片的 Mac、Linux、Windows。

## 卸载

没有一条命令全部卸载的办法。[使用手册](docs/manual/install-guide.md)里列了每个工具的卸载步骤和备份位置。

## 隐私

安装过程会记录在 `~/Library/Logs/ai-toolkit/`，只有你能读，保留最近 10 份，不会上传，也不含输入的密码。

安装和 `--check` 会显示节点名称、出口 IP 和账号名，日志里可能还有节点服务器地址和登录信息，发给别人前请先删掉。

## 许可证

[MIT](LICENSE)。与 Anthropic、OpenAI 及 Clash 各项目无关。Clash Verge Rev 是 GPL-3.0 软件。本仓库不包含它；发布页的压缩包
原样附带它的官方安装包，许可证和源码地址在 `packages/` 里。
