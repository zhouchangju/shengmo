# 安全问题报告 · Security policy

## 私下报告

请把安全问题发到 [leozhou.tech@gmail.com](mailto:leozhou.tech@gmail.com)，主题以 `[Shengmo Security]` 开头。若仓库的 **Security** 页面提供 **Report a vulnerability**，也可以从那里私下提交。请勿在公开 Issue、讨论或 PR 中贴出未修复问题的复现细节。

请提供应用版本、macOS 版本、受影响的输入场景、最小复现步骤和可能的后果。用「前文」「测试词」等合成数据举例。不要发送云服务密钥、授权头、钥匙串导出、真实录音、完整听写内容或未打码的桌面截图。邮件也适用这一要求。

如果密钥已经公开，先在服务商控制台撤销或轮换密钥，再联系维护者。只删除本机条目或修改 Git 最新一笔提交，无法使已泄露的凭据失效。

## 处理范围

重点关注意外录音、未经选择的云传输、向错误的输入框写入、密钥泄漏，以及构建或升级时误操作其他文件。普通安装与兼容性问题请先看[排障指南](docs/troubleshooting.md)。

安全修复优先进入 `main` 和下一个测试版。旧版本不承诺单独回补。项目由个人维护，没有固定响应时限。维护者确认问题后，会与报告者协调修复、验证和披露时间。

## Reporting in English

Email [leozhou.tech@gmail.com](mailto:leozhou.tech@gmail.com) privately with the subject prefix `[Shengmo Security]`. Include the affected versions, impact and a minimal example using synthetic data. Do not send secrets, transcripts or recordings. Revoke any exposed credentials with the provider first. Security fixes target `main` and the next beta.
