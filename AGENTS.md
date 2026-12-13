# 声墨开发约定

这里是原生 macOS 语音输入法 Shengmo。先读 [README](README.md) 了解用户操作，再按改动范围查 [架构说明](docs/architecture.md)。在仓库根目录执行命令。

## 改动入口

| 任务 | 先看 | 回归重点 |
| --- | --- | --- |
| 临时文字、选区、取消 | `Sources/ShengmoCore/Session.swift`、`Sources/Shengmo/InputMethod.swift` | `CompositionSafetyTests`、真实组字 |
| 输入源接管和归还 | `InputHandoff.swift`、`DictationHandoff.swift`、`InputSource.swift` | `InputHandoffTests`、手动切换 |
| 快捷键 | `Hotkeys.swift`、`ShortcutCapture.swift`、`Runtime.swift` | `ShortcutTests`、冲突回滚 |
| 麦克风和识别服务 | `Audio.swift`、`Services.swift`、`CloudProtocol.swift`、`PCMBuffer.swift` | `RecognitionTests`、断流和尾包 |
| 词典与用量 | `Configuration.swift`、`WordEntries.swift`、`Usage.swift` | `WordEntriesTests`、`UsageTests` |
| 窗口和浮窗 | `Settings.swift`、`TrialPage.swift`、`DictionaryPage.swift`、`DictationHUD.swift` | `UILocalCheck.swift`、浅深外观、最小窗口 |

## 保持这些行为

- 识别中间结果回改当前组字区。每次听写至多定稿一次。丢失焦点、目标或组字所有权时停止写入。不要用剪贴板或模拟粘贴兜底。
- 选区和标记范围按 UTF-16 计数。保留普通文本框与 Electron 的不同读回方式。拒绝把上一次会话的迟到结果写入新会话。
- 仅在声墨借用输入源后归还。用户中途手动选择的键盘优先。快捷键注册成功后才保存偏好。
- 保持 `Packaging/Info.plist` 中的输入源标识、连接名、控制器类名和 Swift 入口一致。历史标识 `com.leozhou.inputmethod.ShimoVoice` 关联已安装输入源、偏好和钥匙串，不能随品牌名一起替换。
- 从旧偏好升级时默认关闭云端词典。只在配置快照入口决定是否传递热词与词表 ID。修改服务协议时检查开关两种状态下的实际请求。
- 不在仓库、日志或测试快照中记录 API Key、语音、真实输入框内容或私人词表。测试使用合成数据。提交豆包样例时维护 [样例说明](Tests/ShengmoCoreTests/Fixtures/README.md)。

## 验证与交付

```bash
swift test --jobs 3
./scripts/build.sh
./scripts/doctor.sh --offline
```

改动分发流程时执行 `./scripts/package-release.sh`，核对签名、路径检查和解压结果，详见[发布检查](docs/releasing.md)。不要上传整个 `dist/`。

修改了打包脚本或输入法元数据时，从签名后的 `dist/Shengmo.app` 验证。界面、快捷键和跨应用操作按[开发指南](CONTRIBUTING.md)补测。报告中分开写明单测、模拟回调和真人听写各自覆盖的范围。

默认使用离线验证。只有任务包含相应操作时才安装、切换系统输入源、录音或调用计费服务。系统隐私及钥匙串弹窗由使用者确认。

版本以 `Packaging/Info.plist` 为准。改变用户可见行为时更新 [CHANGELOG](CHANGELOG.md)，需要改变操作步骤时同步 README。不要提交 `.build/`、`dist/` 或本机测试输出。
