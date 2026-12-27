#!/usr/bin/env python3
"""公开前隐私扫描：防止真实 IP、节点凭据、邮箱、个人标识进入公开仓库。

前置条件：在本仓库 git 工作区里运行；python3.9+，不装第三方库。只读，不改文件。
检查：
  1. IPv4 只允许回环、文档专用网段、fake-ip 网段和公共 DNS，其余（含局域网地址）都算问题；
  2. 节点链接、UUID、私钥、邮箱、别人电脑上的用户目录；
  3. 本地黑名单（可选）：~/.config/ai-toolkit-dev/denylist，每行一个词，不分大小写。名单放在仓库外，提交它等于公开它。
命中只打印位置和类别，不打印内容，免得日志自己泄密。

用法：
  python3 scripts/check_public.py              扫描已跟踪和已暂存的文件
  python3 scripts/check_public.py --history    扫描全部提交历史、提交说明和作者邮箱
  python3 scripts/check_public.py --path 目录  扫描任意目录（如下载回来的日志）
退出码：0 通过；1 发现问题；2 参数或环境错误。
"""
import argparse
import ipaddress
import os
import re
import subprocess
import sys
from pathlib import Path

DENYLIST = Path(os.environ.get("AI_TOOLKIT_DENYLIST", Path.home() / ".config/ai-toolkit-dev/denylist"))
OK_NETS = [ipaddress.ip_network(n) for n in (
    "127.0.0.0/8", "0.0.0.0/32", "192.0.2.0/24", "198.51.100.0/24", "203.0.113.0/24", "198.18.0.0/15",
    "1.1.1.1/32", "8.8.8.8/32")]
IPV4 = re.compile(r"(?<![\d.])\d{1,3}(?:\.\d{1,3}){3}(?![\d.]*\d)")
RULES = [
    ("节点链接", re.compile(r"\b(?:vless|vmess|trojan|ssr?|hysteria2?|hy2|tuic)://[\w%]", re.I)),
    ("UUID", re.compile(r"\b[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\b", re.I)),
    ("私钥", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY")),
    # noreply@github.com 是 GitHub 自己的公用地址，它为合并请求自动生成的提交都用这个，不算个人信息
    ("邮箱", re.compile(r"\b(?!noreply@github\.com\b)[\w.+-]+@(?!users\.noreply\.github\.com\b|example\.com\b)[\w-]+(?:\.[\w-]+)*\.[a-z]{2,}\b", re.I)),
    ("用户目录", re.compile(r"/(?:Users|home)/(?!you\b|runner\b|Shared\b)\w+")),
]
# 仓库地址里的用户名本来就是公开的，不算个人标识
PUBLIC_WORDS = re.compile(r"jakoes-wu", re.I)


def findings(text, deny):
    text = PUBLIC_WORDS.sub("", text)
    for m in IPV4.finditer(text):
        try:
            ip = ipaddress.ip_address(m.group())
        except ValueError:
            continue
        if not any(ip in n for n in OK_NETS):
            yield "IPv4 地址"
    for name, rule in RULES:
        if rule.search(text):
            yield name
    low = text.lower()
    if any(w in low for w in deny):
        yield "本地黑名单词"


def git(*args):
    r = subprocess.run(["git", *args], capture_output=True)
    if r.returncode:
        print(r.stderr.decode("utf-8", "replace"), file=sys.stderr)
        sys.exit(2)
    return r.stdout.decode("utf-8", "replace")


def file_lines(paths):
    for p in paths:
        yield str(p), str(p)          # 文件名本身也要查
        try:
            data = Path(p).read_bytes()
        except (FileNotFoundError, IsADirectoryError):
            continue
        if b"\0" in data[:8000]:
            print(f"[注意] 二进制文件没有扫描内容，请人工看一眼：{p}")
            continue
        for i, line in enumerate(data.decode("utf-8", "replace").splitlines(), 1):
            yield f"{p}:{i}", line


def history_lines():
    for line in git("log", "--all", "--format=%h%x09%an <%ae> %cn <%ce>").splitlines():
        sha, who = line.split("\t", 1)
        yield f"{sha} 作者", who
    where = "?"
    for line in git("log", "-p", "--all", "--no-textconv", "--format=commit %h%n+%B").splitlines():
        if re.match(r"commit [0-9a-f]+$", line):
            where = line[7:] + " 提交说明"
        elif line.startswith("diff --git "):
            where = where.split()[0] + " " + line.rsplit(" b/", 1)[-1]
        yield where, line


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    g = ap.add_mutually_exclusive_group()
    g.add_argument("--history", action="store_true")
    g.add_argument("--path", type=Path)
    a = ap.parse_args()
    deny = []
    if DENYLIST.is_file():
        deny = [w.strip().lower() for w in DENYLIST.read_text("utf-8").splitlines() if w.strip() and not w.startswith("#")]
    else:
        print("[注意] 没有本地黑名单，只做通用检查")
    if a.path:
        if not a.path.is_dir():
            ap.error(f"没有这个目录：{a.path}")
        lines = file_lines(sorted(p for p in a.path.rglob("*") if p.is_file() and ".git" not in p.parts))
    elif a.history:
        lines = history_lines()
    else:
        os.chdir(git("rev-parse", "--show-toplevel").strip())
        lines = file_lines(p for p in git("ls-files", "--cached", "-z").split("\0") if p)
    bad = 0
    n = 0
    for where, text in lines:
        n += 1
        for kind in findings(text, deny):
            bad += 1
            print(f"[不通过] {where}：{kind}")
    print(f"[{'不通过' if bad else '通过'}] 扫描 {n} 行，黑名单 {len(deny)} 个词，命中 {bad} 处")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
