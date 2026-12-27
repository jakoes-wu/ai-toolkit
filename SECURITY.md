# Security Policy / 安全说明

Please report vulnerabilities privately through
[GitHub Security Advisories](https://github.com/jakoes-wu/ai-toolkit/security/advisories/new) instead of a public issue.
Only the latest version on `main` receives fixes.

请通过上面的链接私下报告漏洞，不要公开提 issue。只修复 `main` 上的最新版本。

- Exported Clash configuration contains node credentials and subscription URLs. Never commit or upload it.
  导出的 Clash 配置含节点凭据和订阅地址，不要提交或上传。
- The export tool refuses to write into a git repository, and CI scans every file and commit for IPs and credentials.
  导出工具拒绝写进 git 仓库；自动检查会扫描每个文件和每次提交。
