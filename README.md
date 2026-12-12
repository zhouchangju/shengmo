# 声墨 ShimoVoice

声墨是原生 macOS 中英语音输入法。说话时，识别结果在当前输入框内更新。结束听写后，声墨提交整段文本。

## 构建与安装

在 macOS 13 或更新版本上准备 Swift 5.10 或更新版本。构建使用系统框架和 macOS SDK 提供的 zlib，生成当前 Mac 架构的应用，并做本机 ad hoc 签名。

```bash
./scripts/build.sh
./scripts/doctor.sh --offline
./scripts/install.sh
```

安装脚本将应用放到 `~/Library/Input Methods/ShimoVoice.app`，向系统登记键盘输入源，再打开声墨设置。用 `./scripts/install.sh --no-open` 可跳过打开设置。

1. 在声墨设置的 **使用与快捷键** 中点 **打开键盘设置**。
2. 在 macOS 的 **键盘 → 文本输入 → 编辑** 中点 **＋**。进入 **简体中文**，选择 **声墨**，点 **添加**。
3. 回到声墨点 **刷新状态**，确认显示 **已启用**。**待命** 表示可以从豆包拼音等日常输入法直接按快捷键听写。

若系统设置没有列出声墨，先关闭键盘设置，运行 `./scripts/doctor.sh --installed` 查看注册状态。重新打开键盘设置后，再在简体中文里查找 **声墨** 或 **ShimoVoice**。若仍是旧输入源，下次登录后再试。要单独启动菜单栏应用，请在终端执行 `open "$HOME/Library/Input Methods/ShimoVoice.app"`。

## 开始听写

1. 在 **使用与快捷键 → 权限** 点 **授权麦克风**。使用 Apple 本机引擎时再点 **授权语音识别**。如果曾拒绝授权，同一按钮会打开对应系统设置。
2. 要先试用，可在 **输入试用** 点 **开始听写**。
3. 在目标应用的输入框里按住 **⌃⌥空格**，看到菜单栏麦克风图标后说话，松开定稿。连续听写用 **⌃⌥⇧空格**，按一次开始，再按一次定稿。
4. 按 **Esc** 或从声墨菜单取消听写。可在 **使用与快捷键** 重录两种快捷键。

从豆包或其他键盘启动听写时，声墨在当前输入框临时接管输入，完成后切回按键前的输入源。如果你中途选了其他键盘，声墨保留你的选择。试用框和已经手动选中声墨的场景可直接听写。

先结束当前键盘的候选组字再按快捷键。声墨检测到当前客户端已有组字、输入位置变化或安全键盘输入时会停止写入。已有选区时，声墨先验证能读取原文，再开始预编辑。取消时只在仍能确认属于本次听写的标记范围内恢复原内容。输入框若无法提供可验证的文本范围，声墨会中止写入。

听写达到时限后停止录音并等待定稿。Apple 本机单次最长 55 秒，云端单次最长 120 秒。

## 选择引擎

在 **识别引擎** 里选择并配置服务。切换从下一次听写生效。

| 引擎 | 设置 |
| --- | --- |
| Apple 本机 | 默认选普通话 `zh-CN`，英语可选 `en-US`。所选语言需支持 Apple 本机识别。 |
| 千问语音 | 选择地域并保存对应 API Key。北京默认业务空间可留空或填 `default`。专属业务空间和新加坡地域需要填写 ID。使用 `qwen-audio-3.1-asr-flash-message`，提供中间结果与即时热词，润色默认关闭。 |
| Fun-ASR | 与千问共用 API Key、地域和业务空间设置。使用 `fun-asr-realtime`。项目可选填百炼控制台创建的 `vocabulary_id`。项目词和常用词作为领域上下文。 |
| 豆包语音 2.0 | 在[开通管理](https://console.volcengine.com/speech/new/setting/activate)启用流式语音识别 2.0，填写豆包语音控制台的 API Key。选择已开通的小时版或并发版。声墨开启双向流式和二遍识别，先显示中间结果，再用完整分句复核术语。 |

使用 **保存至钥匙串** 保存服务密钥。千问和 Fun-ASR 共用一份百炼密钥，豆包使用独立密钥。删除时需确认。若初版曾分别保存两个百炼密钥，声墨优先使用原千问密钥，仅在它缺失时读原 Fun-ASR 密钥。可在设置中重新保存要使用的密钥。[管理百炼北京 API Key](https://bailian.console.aliyun.com/cn-beijing/model/settings/api-key)、[管理豆包 API Key](https://console.volcengine.com/speech/new/setting/apikeys)

选用云引擎并开始听写时，所选服务接收音频和配置的词汇提示，服务商可能按量计费。Apple 本机识别要求在设备端处理。应用只持久化设置、用户手写词表及本机汇总指标。音频和听写结果留在会话内存，未读取窗口历史或发送输入框中的原文。应用更新后，macOS 可能会重新请求权限。[Apple 本机识别](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition)、[千问 WebSocket](https://help.aliyun.com/zh/model-studio/qwen-asr-message-websocket-api)、[Fun-ASR WebSocket](https://help.aliyun.com/zh/model-studio/fun-asr-realtime-websocket-api)、[豆包流式识别 2.0 接入必读](https://docs.volcengine.com/docs/doubao-voice/access-must-read-1-1?lang=zh)、[豆包二进制传输协议](https://docs.volcengine.com/docs/doubao-voice/large-model-streaming-automatic-speech-recognition-api-1?lang=zh)

在 **词表与替换** 中逐行添加常用词，也可以新建并手动启用一份项目词表。项目词优先，去重后最多使用 100 项。每项最多 40 个字符，含控制字符的词条会被跳过。可从此页删除所选项目词表，删除需要确认。**输入试用** 显示当前引擎、词表和快捷键。

逐行填写替换规则，例如 `game have action => GitHub Actions`。规则区分大小写，较长的匹配优先，替换结果只处理一遍。英文词可以紧邻中文匹配，但不能命中另一个英文单词的内部。

## 用量与延迟

设置中的 **用量与延迟** 按引擎显示今日、本月和累计的听写次数、定稿次数、采集与发送时长、平均延迟。今日和本月按听写结束时的本机自然日统计。上一次听写还显示首字与收尾延迟。首字从开始听写算起，收尾从停止录音算起。

发送时长只计 WebSocket 成功发送的原始 PCM 字节，排除握手、控制帧和压缩开销。Apple 本机的发送时长为 0。千问按任务记录服务返回的累计输入和输出 Token，缺少的值显示「未返回」。本机保留累计、最多 62 个有记录的自然日汇总，以及上一次听写的数字指标。旧版统计保留在累计，只有原来的次数、采集时长和平均延迟。

参考费用为人民币粗估，未扣除免费额度和资源包，账单以服务商控制台为准。北京 Fun-ASR 按已发送音频 0.00033 元/秒估算。北京千问 Message 每百万输入 Token 6 元、输出 Token 4.5 元，需要两项回执。豆包小时版按已发送音频 1 元/小时估算。豆包并发版、其他地域以及缺少计费依据的听写留空。Apple 本机无云端费用。汇总中的「可估部分」只包含能估算的听写。[阿里云百炼模型价格](https://help.aliyun.com/zh/model-studio/model-pricing)、[豆包语音计费说明](https://docs.volcengine.com/docs/doubao-voice/billing-instructions?lang=zh)

## 自检、更新和卸载

```bash
swift test
./scripts/doctor.sh --offline
./scripts/doctor.sh --installed
```

`swift test` 检查输入源切换状态、选区安全、词表配置、音频缓存、云协议样例及用量汇总。离线自检核对签名和输入法元数据，使用两个真实 `NSTextView` 检查原位回改、选区、定稿及切焦，并验证合成音频转换。已安装自检还会读回登记类型、启用和激活状态。这些命令无需麦克风权限、云密钥或付费请求。验证系统输入源、跨应用注入及真实识别需要安装后的手动测试。

要检查安装版的当前引擎、麦克风权限和两家服务的钥匙串条目，可以单独运行以下命令。它不录音，不联网，也不输出密钥。

```bash
"$HOME/Library/Input Methods/ShimoVoice.app/Contents/MacOS/ShimoVoice" --check-access
```

升级时从状态菜单退出声墨，重新运行构建和安装脚本。卸载前，先切到另一个键盘输入源。准备移除密钥时，在退出声墨前对每个使用过的服务点 **删除已存密钥**。

```bash
./scripts/uninstall.sh
```

卸载脚本停用声墨，再把应用移动到废纸篓。用户偏好和词表保留在本机。
