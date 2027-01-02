# ai-toolkit

**English** | [简体中文](https://github.com/jakoes-wu/ai-toolkit/blob/main/README.zh-CN.md)

[![CI](https://github.com/jakoes-wu/ai-toolkit/actions/workflows/ci.yml/badge.svg)](https://github.com/jakoes-wu/ai-toolkit/actions/workflows/ci.yml)
![Shell](https://img.shields.io/badge/bash-3.2%2B-blue)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](https://github.com/jakoes-wu/ai-toolkit/blob/main/LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%20(Apple%20silicon)-lightgrey)

Set up a new Mac for Claude Code and Codex behind Clash with one command.

```sh
curl -fLO https://github.com/jakoes-wu/ai-toolkit/releases/latest/download/ai-toolkit-macos-arm64.zip
unzip -q ai-toolkit-macos-arm64.zip && cd ai-toolkit
bash install.sh --dry-run    # preview, changes nothing
bash install.sh              # asks before each tool, and for your password when needed
```

Open a new terminal window when it finishes.

The zip includes the Clash Verge package; everything else is downloaded as needed. Use the command above rather than a
browser: macOS marks browser downloads as coming from the internet, and the installer then stops to ask you about it.
`git clone` works too; Clash Verge is then downloaded from its own releases.

- **Four tools, all optional.** Clash Verge Rev, [agent-net-guard](https://github.com/jakoes-wu/agent-net-guard),
  [multi-claude](https://github.com/jakoes-wu/multi-claude) and [multi-codex](https://github.com/jakoes-wu/multi-codex).
  Skip any of them now and add it later.
- **Safe to run again.** Finished steps are skipped, and interrupted Clash Verge and Codex
  downloads pick up where they stopped.
- **Shows where it is.** Clash Verge and Codex downloads show progress and time left. You also get a hint when
  the network is slow, and a list of what is left to do.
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

The last three also install the Xcode command line tools if they are missing, and add a marked block to `~/.zshrc`
(backed up first). They run on the Python that Apple ships with those tools, each in its own environment under
`~/.local/share/ai-toolkit/`. Codex is installed there too, with OpenAI's official installer. Homebrew is not needed,
and tools you already installed with Homebrew or pipx are left as they are.

A full install also turns on Tab completion for `bash install.sh`, and multi-codex gets its own completion turned on.
Each adds a marked block to `~/.zshrc` (backed up first).

## Prerequisites

A Mac with Apple silicon and an administrator account. Claude Code needs macOS 13 or later; on older systems the
installer warns you and carries on. Do not use `sudo`; you are asked for your password when the command line tools and
the Clash background service are installed.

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
| `--killswitch` | Only handle the system-wide killswitch: install it, turn it on, turn on DNS protection. Asks about each one; the default is no |
| `--claude LIST`, `--codex LIST` | Accounts to create |
| `--lang zh\|en` | Message language of agent-net-guard and multi-claude; asked if omitted, Chinese by default |
| `--platform NAME` | Reserved for other systems; only `macos-arm64` exists |
| `--check` | Check only, change nothing |
| `--dry-run` | Show what would run, change nothing |
| `-y`, `--yes` | Use the default answers |

Exit codes: 0 done, 1 a step or check failed, 2 bad option or unsupported system, 3 prerequisites not met.

If Clash is not working, agent-net-guard is installed but not turned on, and multi-claude and multi-codex are not
installed unless you say yes.

**System-wide killswitch (optional)**: once it is on, the whole Mac loses internet access whenever Clash quits. A full
install asks about it at the end; pressing Return, or using `--yes`, means no. After turning it on, the script checks
that you can still get online and turns it off again if you cannot. To add it later, run `bash install.sh --killswitch`.
It can only allow Clash nodes by public IPv4 address. If any node in your subscription uses a domain name, the killswitch cannot
be used; the script checks this first and tells you.

## What has been tested

- On GitHub-hosted macOS 15 and 26 machines, after removing Homebrew and the developer tools: a full install, a second run
  that changed nothing, and `claude` and `codex` being blocked when Clash's TUN was off. It used a made-up Clash
  configuration, and the system password dialog was disabled there.
- Killswitch: installed for real on the same machines. It turned itself off again both when the Mac could not get online
  and when the terminal window was closed during the check. Turning it on and staying online was tested by hand on one Mac
  with macOS 27.
- Not tested on macOS 13 and 14.
- Not tested automatically: typing the password into the dialog, signing in through the browser.
- Not supported: Intel Macs, Linux, Windows.

## Uninstalling

There is no single uninstall command. The [manual](https://github.com/jakoes-wu/ai-toolkit/blob/main/docs/manual/install-guide.md) (Chinese) lists the steps for each
tool and where the backups are.

## Privacy

Each install is logged in `~/Library/Logs/ai-toolkit/`. Only you can read the logs, the last 10 are kept, they are not
uploaded, and passwords you type are not in them.

`--check` and the installer print your node names, exit IP and account names, and a log may also hold node server
addresses and sign-in details. Remove them before you share a log.

## License

[MIT](https://github.com/jakoes-wu/ai-toolkit/blob/main/LICENSE). Not affiliated with Anthropic, OpenAI or the Clash projects. Clash Verge Rev is GPL-3.0 software.
It is not part of this repository; the release zip includes its official package unmodified, with the license and source
links in `packages/`.
