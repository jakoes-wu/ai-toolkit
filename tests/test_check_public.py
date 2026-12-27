"""隐私扫描的自测。样例都是现拼的虚构内容，免得扫描把本文件也报出来。运行：python3 tests/test_check_public.py"""
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "scripts/check_public.py"
NOREPLY = "1+t@users.noreply.github.com"
BAD = {
    "IPv4 地址": "出口是" + ".".join(["100", "64", "7", "9"]) + "，",
    "节点链接": "vless" + "://abc",
    "UUID": "-".join(["0" * 8, "1" * 4, "2" * 4, "3" * 4, "4" * 12]),
    "私钥": "-----BEGIN " + "RSA PRIVATE KEY-----",
    "邮箱": "someone" + "@" + "mail.test",
    "用户目录": "/Users/" + "somebody/x",
    "本地黑名单词": "前缀Secret-Node后缀",
}


class T(unittest.TestCase):
    def setUp(self):
        self.t = tempfile.TemporaryDirectory()
        self.addCleanup(self.t.cleanup)
        self.d = Path(self.t.name) / "repo"
        self.d.mkdir()
        deny = Path(self.t.name) / "deny"
        deny.write_text("secret-node\n")
        self.env = {**os.environ, "AI_TOOLKIT_DENYLIST": str(deny)}
        self.git("init", "-q")

    def git(self, *a, email=NOREPLY):
        subprocess.run(["git", "-c", "user.name=t", "-c", f"user.email={email}", *a], cwd=self.d, check=True, capture_output=True)

    def scan(self, *a):
        r = subprocess.run([sys.executable, str(SCRIPT), *a], cwd=self.d, env=self.env, capture_output=True, text=True)
        return r.returncode, r.stdout

    def put(self, text, name="a.txt"):
        (self.d / name).write_text(text, "utf-8")
        self.git("add", "-A")

    def test_clean(self):
        self.put("127.0.0.1 203.0.113.5 198.18.0.1/16 版本 1.2.3 https://example.com /Users/you/x a@example.com")
        self.git("commit", "-qm", "ok")
        for a in ([], ["--history"], ["--path", str(self.d)]):
            self.assertEqual(self.scan(*a)[0], 0, self.scan(*a)[1])

    def test_each_kind(self):
        for kind, text in BAD.items():
            with self.subTest(kind):
                self.put(text)
                rc, out = self.scan()
                self.assertEqual(rc, 1)
                self.assertIn(kind, out)
                self.assertNotIn(text, out)

    def test_history_keeps_deleted(self):
        self.put(BAD["UUID"])
        self.git("commit", "-qm", "1")
        self.put("干净")
        self.git("commit", "-qm", "2")
        self.assertEqual(self.scan()[0], 0)
        self.assertEqual(self.scan("--history")[0], 1)

    def test_message_and_author(self):
        self.put("干净")
        self.git("commit", "-qm", BAD["本地黑名单词"])
        self.assertIn("提交说明", self.scan("--history")[1])
        self.git("commit", "--amend", "-qm", "ok", "--reset-author", email=BAD["邮箱"])
        self.assertIn("作者", self.scan("--history")[1])
        self.git("commit", "--amend", "-qm", "ok", "--reset-author", email="noreply" + "@" + "github.com")
        self.assertNotIn("邮箱", self.scan("--history")[1])
        self.git("commit", "--amend", "-qm", "ok", "--reset-author", email="me.noreply" + "@" + "github.com")
        self.assertIn("邮箱", self.scan("--history")[1])


if __name__ == "__main__":
    unittest.main()
