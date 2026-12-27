#!/usr/bin/env python3
"""导出本机 Clash Verge Rev 的全部配置，供 install.sh 在新电脑上导入。

前置条件：在已配好 Clash Verge Rev 的旧电脑（macOS）上运行；只用系统 python3，不装第三方库；只读本机配置，不改动。
输出含全部节点的连接凭据和在线订阅地址：目录权限 700、文件 600，不要外传；为防误提交，不允许输出到 git 仓库里。
不带走：历史备份（*.bak.*、clash-verge-rev-backup）、日志、缓存。

用法：
  python3 scripts/export_clash_config.py                导出到 ~/ai-toolkit-private/clash-config（旧的导出会被覆盖）
  python3 scripts/export_clash_config.py --out <目录>    换输出目录
"""
import argparse
import os
import re
import shutil
import sys
from pathlib import Path

APP_DIR = Path.home() / "Library/Application Support/io.github.clash-verge-rev.clash-verge-rev"
# 用来认出“这是本工具的输出目录”，避免误删用户的别的目录
STAMP = ".exported-by-ai-toolkit"


def die(msg):
    sys.exit(f"[失败] {msg}")


def read(path):
    if not path.is_file():
        die(f"缺少文件 {path}")
    return path.read_text("utf-8")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", type=Path, default=Path.home() / "ai-toolkit-private/clash-config")
    out = Path(os.path.realpath(ap.parse_args().out.expanduser()))
    for d in [out, *out.parents]:
        if (d / ".git").exists():
            die(f"{d} 是 git 仓库，配置含节点凭据，不能放在里面；请换个目录")

    profiles = read(APP_DIR / "profiles.yaml")
    if not re.search(r"(?m)^current: (?!null)\S", profiles):
        die("Clash Verge 里没有启用任何订阅，导出后新电脑也用不了；请先在界面里启用一个")
    verge = read(APP_DIR / "verge.yaml")
    if re.search(r"(?mi)^webdav_(url|username|password): (?!null|''|\"\")\S", verge):
        die("应用设置里有网盘备份账号，不应带到别的电脑；请先在 Clash Verge 里清掉再导出")

    # 控制密钥留占位，由新电脑随机生成；控制接口路径含本机用户编号，由应用自己填
    conf = re.sub(r"(?m)^external-controller-unix:.*\n", "", read(APP_DIR / "config.yaml"))
    conf, n = re.subn(r"(?m)^secret:.*$", "secret: __RANDOM_SECRET__", conf)
    if n != 1:
        die("config.yaml 里找不到控制密钥（secret），写法可能变了")

    files = {"profiles.yaml": profiles, "verge.yaml": verge, "config.yaml": conf}
    if (APP_DIR / "dns_config.yaml").is_file():   # 没在界面里改过 DNS 设置的电脑可能没有这个文件
        files["dns_config.yaml"] = read(APP_DIR / "dns_config.yaml")
    names = re.findall(r"(?m)^  file: (\S+)$", profiles)
    for name in names:
        if "/" in name or name.startswith("."):
            die(f"profiles.yaml 里的文件名不正常：{name}")
        files[f"profiles/{name}"] = read(APP_DIR / "profiles" / name)

    os.umask(0o077)
    if out.exists():
        if not (out / STAMP).exists() and any(out.iterdir()):
            die(f"{out} 已存在且不是本工具的输出，不覆盖")
        shutil.rmtree(out)
    (out / "profiles").mkdir(parents=True)
    for name, text in files.items():
        (out / name).write_text(text, "utf-8")
    (out / STAMP).write_text("", "utf-8")

    script = files.get("profiles/Script.js", "")
    nodes = re.findall(r'(?m)^    name: "([^"]+)",', script)
    subs = len(re.findall(r"(?m)^  type: remote$", profiles))
    print(f"[完成] 已导出到 {out}")
    if nodes:   # 只认得一种写法，认不出时不报“0 个”，免得误导
        print(f"  扩展脚本里的节点 {len(nodes)} 个：{'、'.join(nodes)}")
    print(f"  在线订阅 {subs} 个，文件共 {len(files)} 个（含连接凭据，不要外传）")


if __name__ == "__main__":
    main()
