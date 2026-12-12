# 声墨 ShimoVoice

声墨是原生 macOS 中英语音输入法。说话时，识别结果在当前输入框内更新。结束听写后，声墨提交整段文本。

## 构建与安装

在 macOS 13 或更新版本上准备 Swift 5.10 或更新版本。构建使用系统框架和 macOS SDK 提供的 zlib，生成当前 Mac 架构的应用，并做本机 ad hoc 签名。

```bash
./scripts/build.sh
./scripts/doctor.sh --offline
./scripts/install.sh
```

安装脚本把 `dist/ShimoVoice.app` 放到 `~/Library/Input Methods/`，注册输入源并打开设置。打开 **使用与快捷键**，点 **启用声墨输入源**。默认构建使用 macOS 辅助输入源。激活辅助输入源时，系统保留原有键盘输入源。菜单栏的波形图标可重新打开设置。[Apple 辅助输入源启用说明](https://developer.apple.com/library/archive/qa/qa1810/_index.html)

若辅助输入源已激活但快捷键仍提示输入框未连接，可在退出声墨后按下列步骤换用键盘输入源版本。安装后点 **启用声墨输入源**，再从 macOS 输入菜单手动选中 **声墨**。两种版本使用同一应用标识，切换包类型后若系统仍显示旧类型，退出登录并重新登录。

```bash
./scripts/uninstall.sh
./scripts/build.sh keyboard
./scripts/install.sh
```

## 开始听写

1. 在 **输入试用** 中点进试用框，点 **开始听写**。首次使用时授予麦克风权限。选用 Apple 本机识别时还需授予语音识别权限。授权后重新开始听写。
2. 切到目标应用并把光标放进文本框。按住 **⌃⌥空格** 说话，松开后定稿。需要免按住听写时，按一下 **⌃⌥⇧空格** 开始，再按一下定稿。
3. 按 **Esc** 取消。也可以从声墨的菜单栏菜单选择 **取消听写**。在 **使用与快捷键** 中可重录两种快捷键。

使用辅助输入源时，先结束其他输入法的候选组字再听写。声墨检测到已有组字、输入位置变化或安全键盘输入时会停止本次写入。若已有选区，声墨先验证能读取原文，再开始预编辑。取消时只在仍能确认属于本次听写的标记范围内恢复原内容。输入框若不公开所需文本范围，声墨会拒绝听写或中止回改。不同宿主应用对预编辑的支持可能不同。

麦克风或语音识别权限被拒绝时，从 **使用与快捷键 → 权限** 打开对应的系统设置。若提示快捷键冲突，换一组组合。听写达到时限会结束录音并等待定稿。Apple 本机单次最长 55 秒，云端单次最长 120 秒。

## 选择引擎

在 **识别引擎** 里选择并配置服务。切换从下一次听写生效。

| 引擎 | 设置 |
| --- | --- |
| Apple 本机 | 默认选普通话 `zh-CN`，英语可选 `en-US`。所选语言需支持 Apple 本机识别。 |
| 千问语音 | 选择地域并保存对应 API Key。北京默认业务空间可留空或填 `default`。专属业务空间和新加坡地域需要填写 ID。使用 `qwen-audio-3.1-asr-flash-message`，提供中间结果与即时热词，润色默认关闭。 |
| Fun-ASR | 与千问共用 API Key、地域和业务空间设置。使用 `fun-asr-realtime`。项目可选填百炼控制台创建的 `vocabulary_id`。项目词和常用词作为领域上下文。 |
| 豆包语音 2.0 | 填写新版豆包语音控制台的 API Key。选择已开通的小时版或并发版资源。应用使用优化双向流式接口和直传热词。 |

使用 **保存至钥匙串** 保存服务密钥。千问和 Fun-ASR 共用一份百炼密钥，豆包使用独立密钥。删除时需确认。若初版曾分别保存两个百炼密钥，声墨优先使用原千问密钥，仅在它缺失时读原 Fun-ASR 密钥。可在设置中重新保存要使用的密钥。[管理百炼北京 API Key](https://bailian.console.aliyun.com/cn-beijing/model/settings/api-key)、[管理豆包 API Key](https://console.volcengine.com/speech/new/setting/apikeys)

选用云引擎并开始听写时，所选服务接收音频和配置的词汇提示，服务商可能按量计费。Apple 本机识别要求在设备端处理。应用只持久化设置、用户手写词表及本机汇总指标。音频和听写结果留在会话内存，未读取窗口历史或发送输入框中的原文。应用更新后，macOS 可能会重新请求权限。[Apple 本机识别](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition)、[千问 WebSocket](https://help.aliyun.com/zh/model-studio/qwen-asr-message-websocket-api)、[Fun-ASR WebSocket](https://help.aliyun.com/zh/model-studio/fun-asr-realtime-websocket-api)、[豆包流式识别 2.0 接入必读](https://docs.volcengine.com/docs/doubao-voice/access-must-read-1-1?lang=zh)、[豆包二进制传输协议](https://docs.volcengine.com/docs/doubao-voice/large-model-streaming-automatic-speech-recognition-api-1?lang=zh)

在 **词表与替换** 中逐行添加常用词，也可以新建并手动启用一份项目词表。项目词优先，去重后最多使用 100 项。每项最多 40 个字符，含控制字符的词条会被跳过。可从此页删除所选项目词表，删除需要确认。**输入试用** 显示当前引擎、词表和快捷键。

逐行填写替换规则，例如 `game have action => GitHub Actions`。规则区分大小写，较长的匹配优先，替换结果只处理一遍。英文词可以紧邻中文匹配，但不能命中另一个英文单词的内部。

## 自检、更新和卸载

```bash
swift test
./scripts/doctor.sh --offline
./scripts/doctor.sh --installed
```

`swift test` 检查词表配置、音频缓存及云协议样例。离线自检核对签名和输入法元数据，使用两个真实 `NSTextView` 检查原位回改、选区、定稿及切焦，并验证合成音频转换。已安装自检还读回系统输入源状态。这些命令无需麦克风权限、云密钥或付费请求。验证系统输入源、跨应用注入及真实识别需要安装后的手动测试。

升级时从状态菜单退出声墨，重新运行构建和安装脚本。卸载键盘版时，先切到另一个键盘输入源。准备移除密钥时，在退出声墨前对每个使用过的服务点 **删除已存密钥**。

```bash
./scripts/uninstall.sh
```

卸载脚本停用声墨，再把应用移动到废纸篓。用户偏好和词表保留在本机。
