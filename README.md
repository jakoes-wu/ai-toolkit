# ai-toolkit

**English** | [简体中文](https://github.com/jakoes-wu/ai-toolkit/blob/main/README.zh-CN.md)

[![CI](https://github.com/jakoes-wu/ai-toolkit/actions/workflows/ci.yml/badge.svg)](https://github.com/jakoes-wu/ai-toolkit/actions/workflows/ci.yml)
![Shell](https://img.shields.io/badge/bash-3.2%2B-blue)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](https://github.com/jakoes-wu/ai-toolkit/blob/main/LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%20(Apple%20silicon)-lightgrey)

Set up a new Mac for Claude Code and Codex behind Clash with one command.

```sh
git clone https://github.com/jakoes-wu/ai-toolkit.git && cd ai-toolkit
bash install.sh --dry-run    # preview, changes nothing
bash install.sh              # asks before each tool, and for your password when needed
```

Open a new terminal window when it finishes.

- **Four tools, all optional.** Clash Verge Rev, [agent-net-guard](https://github.com/jakoes-wu/agent-net-guard),
  [multi-claude](https://github.com/jakoes-wu/multi-claude) and [multi-codex](https://github.com/jakoes-wu/multi-codex).
  Skip any of them now and add it later.
- **Safe to run again.** Finished steps are skipped.
- **Brings your Clash settings along.** Export them on the old Mac, import them on the new one.
- **Checks what it installs.** Clash Verge is installed only if it carries the official developer signature.

> The installer's own messages are in Chinese only for now.

## What it changes on your Mac

| Tool | Changes |
| ---- | ---- |
| Clash Verge Rev | Installs the app and its background service. If you import an exported configuration that has TUN turned on, all traffic on the Mac goes through Clash |
| agent-net-guard | Puts wrappers in front of `claude` and `codex`; they refuse to start when Clash is not in charge of the network |
| multi-claude | Installs Claude Code too, and turns on Tab completion in `~/.zshrc` |
| multi-codex | Installs Codex too |

The last three also install Homebrew, the Xcode command line tools and pipx if they are missing, and add a marked
block to `~/.zshrc` (backed up first).

A full install also turns on Tab completion for `bash install.sh`, and multi-codex gets its own completion turned on.
Each adds a marked block to `~/.zshrc` (backed up first).

## Prerequisites

A Mac with Apple silicon and an administrator account. Do not use `sudo`; you are asked for your password when
Homebrew and the Clash background service are installed.

## Bring your Clash settings

On the old Mac:

```sh
python3 scripts/export_clash_config.py    # writes ~/ai-toolkit-private/clash-config
```

Send that `clash-config` directory to the new Mac with AirDrop. The installer looks in `--clash-config DIR`, then
`~/ai-toolkit-private/clash-config`, then `~/Downloads/clash-config`. Without it, Clash is installed but left
unconfigured, and you can add a subscription in its window.

**The export contains your node credentials and subscription URLs.** Do not email it, upload it or put it in a
repository. The export tool refuses to write inside a git repository.

## Options

| Option | Effect |
| ---- | ---- |
| `--only LIST` | Handle only these: `clash`, `agent-net-guard`, `multi-claude`, `multi-codex` |
| `--clash-url URL` | Download Clash Verge from this https address; the signature is still checked |
| `--clash-config DIR` | Where the exported Clash settings are |
| `--force-import` | Replace the current Clash settings, after backing them up |
| `--update-package` | Only download the latest official Clash Verge package into `packages/` for offline installs; the installed Clash is left alone |
| `--setup-completion` | Only turn on Tab completion for this script in zsh. Open a new terminal, type `bash install.sh --` and press Tab |
| `--claude LIST`, `--codex LIST` | Accounts to create |
| `--lang zh\|en` | Message language of agent-net-guard and multi-claude; asked if omitted, Chinese by default |
| `--platform NAME` | Reserved for other systems; only `macos-arm64` exists |
| `--check` | Check only, change nothing |
| `--dry-run` | Show what would run, change nothing |
| `-y`, `--yes` | Use the default answers |

Exit codes: 0 done, 1 a step or check failed, 2 bad option or unsupported system, 3 prerequisites not met.

If Clash is not working, agent-net-guard is installed but not turned on, and multi-claude and multi-codex are not
installed unless you say yes.

## What has been tested

- On a GitHub-hosted macOS 26 machine, after removing Homebrew and the developer tools: a full install, a second run
  that changed nothing, and `claude` and `codex` being blocked when Clash's TUN was off. It used a made-up Clash
  configuration, and the system password dialog was disabled there.
- Not tested automatically: typing the password into the dialog, signing in through the browser.
- Not supported: Intel Macs, Linux, Windows.

## Uninstalling

There is no single uninstall command. The [manual](https://github.com/jakoes-wu/ai-toolkit/blob/main/docs/manual/install-guide.md) (Chinese) lists the steps for each
tool and where the backups are.

## Privacy

`--check` and the installer print your node names, exit IP and account names. Remove them before you share a log.

## License

[MIT](https://github.com/jakoes-wu/ai-toolkit/blob/main/LICENSE). Not affiliated with Anthropic, OpenAI or the Clash projects. Clash Verge Rev is GPL-3.0 software
downloaded from its own releases; it is not included here.
