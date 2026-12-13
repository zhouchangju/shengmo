# 声墨开发与验收

在 macOS 13 或更高版本上使用 Swift 5.10 或更高版本。需要包含 macOS SDK 的开发工具、SwiftPM、`iconutil` 和 `codesign`。下列命令均在仓库根目录运行。安装与卸载见 [README](README.md)。

## 改动前

1. 运行 `git status --short`，确认已有改动的范围。
2. 从[架构说明](docs/architecture.md)定位负责行为的模块。用无敏感信息的最小输入复现问题。
3. 修复缺陷时，先写能复现原问题的测试。界面、快捷键和系统输入源还需要记录宿主及操作顺序。

## 离线验证

```bash
swift test --jobs 3
./scripts/build.sh
./scripts/doctor.sh --offline
```

第一条命令运行核心逻辑和应用层测试。构建脚本生成本机架构的 `dist/Shengmo.app`，并进行 ad hoc 签名。自检脚本校验包、签名和输入法元数据，再启动包内程序检查原生文本框、合成音频转换和界面状态。请在可运行 AppKit 的图形登录会话中执行。

迭代时可以只跑相关测试，例如 `swift test --filter CompositionSafetyTests`。涉及识别协议时，优先扩充已有的合成响应样例。保留 [Fixtures 说明](Tests/ShengmoCoreTests/Fixtures/README.md) 中的生成方式与边界条件。

## 验证窗口和浮窗

```bash
out="$(mktemp -d)"
app="dist/Shengmo.app/Contents/MacOS/Shengmo"
"$app" --render-settings trial light "$out/trial.png" --compact
"$app" --render-settings setup dark "$out/shortcuts.png"
"$app" --render-hud finishing dark "$out/finishing.png"
printf '%s\n' "$out"
```

设置页可选 `trial`、`words`、`recognition`、`setup`、`statistics`。浮窗可选 `starting`、`listening`、`finishing`。离屏图使用隔离偏好，不反映真实桌面背景的合成效果。

## 按改动范围补测

在专用测试文档中使用「前文｜后文」作为样例，把光标放在竖线位置并删除竖线。需要云服务时先确认地域、测试内容与费用范围。不要向真实聊天窗口发送测试内容。

| 场景 | 操作与通过条件 |
| --- | --- |
| 输入与归还 | 保持常用键盘选中，按住快捷键，等麦克风亮起再说话。松开后只定稿一次，前后文不变，原键盘恢复 |
| 过期回调 | 听写中换窗口或移动光标，确认旧结果没有写入新位置。中途手动换键盘时保留手动选择 |
| Electron | 在空框、句中和句末各做一次。接着在同一框完整按下并松开组合键两次，检查两次都能结束组字 |
| 选区 | 用键盘选中可恢复的两个字，听写后按 Esc。确认原文恢复。再测试宿主无法报告选区的情况，记录限制 |
| 改键 | 两组快捷键分别改一次。尝试重复或被占用的组合，再按 Esc，确认原键仍有效。退出重开后复查 |
| 界面 | 在最小窗口和深浅外观下检查录制提示、草稿切页、清空撤销和引擎锁定。外部浮窗不能抢占焦点 |
| 统计 | 检查成功、取消和失败会话。采集量、成功发送量和服务端计量应分别记录 |

## 提交与版本

- 将同一行为的实现和回归测试放在一起。检查 `git diff --cached --check` 和 `git diff --cached --stat`。避免提交构建目录、原始音频、密钥和私人词库。
- 用户可见的变化写入 [CHANGELOG](CHANGELOG.md)。修复递增补丁版本，新增能力递增次版本。仅整理文档时保留当前应用版本。
- 打包前核对 [Info.plist](Packaging/Info.plist) 的 `CFBundleShortVersionString` 与 `CFBundleVersion`。每次交付新构建时递增构建号。
- 区分本机签名、安装实测和公开分发。构建脚本不执行开发者签名、公证或发布。
