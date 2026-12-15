# 声墨 Shengmo

[English](README.en.md) · [版本记录](CHANGELOG.md) · [数据与权限](PRIVACY.md) · [安全报告](SECURITY.md) · [MIT 许可证](LICENSE)

声墨是一款原生 macOS 中英语音输入法。把光标放进输入框，按住 **⌃⌥空格** 开始听写。识别结果直接在光标处更新，松开后整句定稿，自动切回原来的键盘。

<picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/dictation.png">
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/dictation-dark.gif">
  <img src="docs/images/dictation-light.gif" width="760" alt="声墨在临时文字中把「给他」回改为 GitHub Actions，然后整句定稿。">
</picture>

演示使用内置编辑器和模拟识别结果，展示原位回改过程。[查看静态图](docs/images/dictation.png)

**0.3.0-beta.2 · 构建 7**　推荐从源码构建。新安装默认使用 Apple 本机识别。千问、Fun-ASR 和豆包需要自备密钥，可能产生费用。云端听写会发送语音，词典提示默认关闭。

| 我想做什么 | 从这里开始 |
| --- | --- |
| 安装后说第一句话 | [构建与安装](#构建与安装) · [开始听写](#开始听写) |
| 改键、换引擎或纠正术语 | [更改快捷键](#更改快捷键) · [选择引擎](#选择引擎) · [个人词典](#个人词典) |
| 检查输入框中断、权限或费用 | [排障指南](docs/troubleshooting.md) · [数据与权限](PRIVACY.md) · [用量](#用量) |
| 查看版本差异和升级方法 | [变更记录](CHANGELOG.md) · [更新和卸载](#更新和卸载) |
| 参与开发 | [贡献指南](CONTRIBUTING.md) · [架构说明](docs/architecture.md) · [开发约定](AGENTS.md) |

## 构建与安装

升级已有安装时，先看[更新和卸载](#更新和卸载)。

在 macOS 13 或更新版本上准备 Swift 5.10 或更新版本和 macOS SDK。在仓库根目录运行以下命令。构建脚本生成当前 Mac 架构的应用，使用本机 ad hoc 签名，未使用 Developer ID 签名或 Apple 公证。

```bash
./scripts/build.sh
./scripts/doctor.sh --offline
./scripts/install.sh
```

安装脚本将应用放到 `~/Library/Input Methods/Shengmo.app`，向系统登记键盘输入源，再打开声墨设置。用 `./scripts/install.sh --no-open` 可跳过打开设置。

1. 在声墨设置的 **快捷键与权限** 中点 **打开键盘设置**。
2. 在 macOS 的 **键盘 → 文本输入 → 编辑** 中点 **＋**。进入 **简体中文**，选择 **声墨**，点 **添加**。
3. 回到声墨点 **刷新状态**，确认显示 **已启用**。**待命** 表示可以从豆包拼音等日常输入法直接按快捷键听写。

若系统设置没有列出声墨，先关闭键盘设置，运行 `./scripts/doctor.sh --installed` 查看注册状态。重新打开键盘设置后，再在简体中文里查找 **声墨** 或 **Shengmo**。若仍是旧输入源，下次登录后再试。要单独启动菜单栏应用，请在终端执行 `open "$HOME/Library/Input Methods/Shengmo.app"`。

## 开始听写

1. 在 **快捷键与权限 → 权限** 的麦克风一行点 **授权**。使用 Apple 本机引擎时，还需授权语音识别。如果曾拒绝授权，可从对应行打开 **系统设置**。
2. 要先试用，可在 **听写** 点 **开始听写**，也可以在试用框中打字。切页或关窗会取消框内正在进行的听写，已输入的草稿会留到应用退出。听写不会自动改写剪贴板。点 **复制** 可复制整段草稿，选中文字后也可用 ⌘C 或 ⌘X。点 **清空** 后可以用 **⌘Z** 撤销。
3. 在目标应用的输入框里按住 **⌃⌥空格**，看到菜单栏麦克风图标后说话，松开定稿。连续听写用 **⌃⌥⇧空格**，按一次开始，再按一次定稿。
4. 按 **Esc** 或从声墨菜单取消听写。可在 **快捷键与权限** 重录两种快捷键，或关闭外部听写浮窗。浮窗显示音量、录音时长和定稿进度，光标位置不可确认时会自动隐藏。

从豆包或其他键盘启动听写时，声墨在当前输入框临时接管输入，完成后切回按键前的输入源。如果你中途选了其他键盘，声墨保留你的选择。试用框和已经手动选中声墨的场景可直接听写。

先结束当前键盘的候选组字再按快捷键。声墨检测到当前客户端已有组字、输入位置变化或安全键盘输入时会停止写入。输入框报告已有选区时，声墨先验证能读取原文，再开始预编辑。取消时只在仍能确认属于本次听写的标记范围内恢复原内容。输入框若无法提供可验证的文本范围，声墨会中止写入。

在 T3 Code 等 Electron 应用里，输入法读取到的正文有时仍是改写前的内容。声墨按当前组字范围和选区核对临时文字，只更新本次组字。若应用刚打开或用代码设置了选区，系统可能暂时没有报告已选文字。需要保留原文时，先点击要插入的位置，让光标落下再听写。

听写达到时限后停止录音并等待定稿。Apple 本机单次最长 55 秒，云端单次最长 120 秒。

声墨跟随系统切换深浅外观。开启「降低透明度」时，侧栏和操作区使用不透明的渐变与高光。开启「减弱动态效果」时，声波保持静止，听写状态由图标和文字表示。

## 更改快捷键

在 **快捷键与权限** 点对应行的键帽或 **更改快捷键**。按住 ⌘、⌃、⌥ 中至少一项，加一个主键，松开主键时保存。也可以单独使用 F1–F20，需让键盘发送标准功能键。单独的修饰键、媒体键和 Esc 不能用作听写快捷键。

录制时点 **取消**、按 **Esc**、切页或离开设置窗口可保留原组合。录制及恢复默认时，系统若报告组合已占用，声墨会保留原绑定。macOS 可能先处理系统保留的按键，遇到这种情况可换一个组合。

## 选择引擎

**已保存云端密钥的用户**　重新启动声墨或 Mac 睡眠后，先切到日常输入法，再打开 **识别引擎**，选择对应服务，点 **授权使用已存密钥**。若 macOS 要求确认，只在系统弹窗中操作。无需再次粘贴密钥。解锁成功后，返回原输入框重新按快捷键。声墨不会自动录音。

听写页右上角显示当前引擎。空闲时点它可快速切换，也可以在 **识别引擎** 里选择并配置服务。准备、听写与定稿期间，当前引擎保持锁定。

| 引擎 | 设置 |
| --- | --- |
| Apple 本机 | 默认选普通话 `zh-CN`，英语可选 `en-US`。所选语言需支持 Apple 本机识别。 |
| 千问语音 | 选择地域并保存对应 API Key。北京默认业务空间可留空或填 `default`。专属业务空间和新加坡地域需要填写 ID。使用 `qwen-audio-3.1-asr-flash-message`，提供中间结果与即时热词，润色默认关闭。 |
| Fun-ASR | 与千问共用 API Key、地域和业务空间设置。使用 `fun-asr-realtime`。项目可选填百炼控制台创建的 `vocabulary_id`。项目词和常用词作为领域上下文。 |
| 豆包语音 2.0 | 在[开通管理](https://console.volcengine.com/speech/new/setting/activate)启用流式语音识别 2.0，填写豆包语音控制台的 API Key。选择已开通的小时版或并发版。声墨开启双向流式和二遍识别，先显示中间结果，再用完整分句复核术语。 |

**向云端发送词典** 是三个云引擎共用的开关。新安装和从旧版首次升级时默认关闭。关闭时不会向云服务提供常用词、项目词或 Fun-ASR 词表 ID。开启前先核对常用词和当前项目。切换云引擎时，此选择会沿用。[查看开关位置](docs/images/cloud-settings.png)

选择云端引擎后，展开 **服务配置与密钥**，用 **保存至钥匙串** 保存密钥。千问和 Fun-ASR 共用一份百炼密钥，豆包使用独立密钥。删除时需确认。若初版曾分别保存两个百炼密钥，声墨优先使用原千问密钥，仅在它缺失时读原 Fun-ASR 密钥。可在设置中重新保存要使用的密钥。[管理百炼北京 API Key](https://bailian.console.aliyun.com/cn-beijing/model/settings/api-key)、[管理豆包 API Key](https://console.volcengine.com/speech/new/setting/apikeys)

选用云引擎并开始听写时，所选服务会接收音频。只有开启词典共享才会附加词汇提示。服务商可能按量计费。Apple 本机识别要求在设备端处理。本机保存的内容和各引擎收到的词汇见[数据与权限](PRIVACY.md)。应用更新后，macOS 可能会重新请求权限。[Apple 本机识别](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition)、[千问 WebSocket](https://help.aliyun.com/zh/model-studio/qwen-asr-message-websocket-api)、[Fun-ASR WebSocket](https://help.aliyun.com/zh/model-studio/fun-asr-realtime-websocket-api)、[豆包流式识别 2.0 接入必读](https://docs.volcengine.com/docs/doubao-voice/access-must-read-1-1?lang=zh)、[豆包二进制传输协议](https://docs.volcengine.com/docs/doubao-voice/large-model-streaming-automatic-speech-recognition-api-1?lang=zh)

## 个人词典

打开 **个人词典**，在 **常用词** 或 **项目词表** 中查找词条。输入一个词并按回车或点加号。点词条旁的减号并确认即可删除。使用 **批量编辑** 粘贴多行，每行一个词，保存后保留输入顺序。

在 **项目词表** 中新建或切换项目。展开 **项目设置** 可改名或填入 Fun-ASR 的 `vocabulary_id`。在 **操作** 中取消选择或删除所选词表。项目词优先，两份词表合并去重后最多使用 100 项。每项最多 40 个字符，含控制字符的词条会被跳过。在 **词汇预览** 中查看合并结果和共享状态。词汇提示不保证识别结果与词条完全一致。[查看词典界面](docs/images/dictionary.png)

在 **精确替换** 中逐行填写规则，例如 `game have action => GitHub Actions`。页面会标出未生效的规则行，也可以输入一段文字查看替换结果。规则区分大小写，较长的匹配优先，替换结果只处理一遍。英文词可以紧邻中文匹配，但不能命中另一个英文单词的内部。

## 用量

设置中的 **用量统计** 按引擎显示今日、本月和累计的听写次数、定稿次数、采集与发送时长、平均延迟。今日和本月按听写结束时的本机自然日统计。上一次听写还显示首字与收尾延迟。首字从开始听写算起，收尾从停止录音算起。

发送时长只计 WebSocket 成功发送的原始 PCM 字节，排除握手、控制帧和压缩开销。Apple 本机的发送时长为 0。千问按任务记录服务返回的累计输入和输出 Token，缺少的值显示「未返回」。本机保留累计、最多 62 个有记录的自然日汇总，以及上一次听写的数字指标。旧版统计保留在累计，只有原来的次数、采集时长和平均延迟。

以下费率来自本版[用量估算代码](Sources/ShengmoCore/Usage.swift)，用于说明本机显示的人民币估算值。估算未扣除免费额度和资源包，账单以服务商控制台为准。北京 Fun-ASR 按已发送音频 0.00033 元/秒估算。北京千问 Message 每百万输入 Token 6 元、输出 Token 4.5 元，需要两项回执。豆包小时版按已发送音频 1 元/小时估算。豆包并发版、其他地域以及缺少计费依据的听写留空。Apple 本机无云端费用。汇总中的「可估部分」只包含能估算的听写。[阿里云百炼模型价格](https://help.aliyun.com/zh/model-studio/model-pricing)、[豆包语音计费说明](https://docs.volcengine.com/docs/doubao-voice/billing-instructions?lang=zh)

## 自检

```bash
swift test
./scripts/doctor.sh --offline
./scripts/doctor.sh --installed
```

`swift test` 检查输入源切换状态、选区安全、词表配置、音频缓存、云协议样例及用量汇总。离线自检核对签名和输入法元数据，使用两个真实 `NSTextView` 检查原位回改、选区、定稿及切焦，并验证合成音频转换。界面自检还检查最小窗口、听写期间引擎锁定、试用框重绘与切页、撤销、浮窗位置及焦点。已安装自检还会读回登记类型、启用和激活状态。这些命令无需麦克风权限、云密钥或付费请求。验证系统输入源、跨应用注入及真实识别需要安装后的手动测试。

窗口与浮窗的离屏渲染命令见[开发指南](CONTRIBUTING.md#验证窗口和浮窗)。

以下命令检查安装版的当前引擎和系统权限。它不会录音、联网或读取密钥。

```bash
"$HOME/Library/Input Methods/Shengmo.app/Contents/MacOS/Shengmo" --check-access
```

请在正在运行的声墨 **识别引擎** 页查看解锁状态。解锁成功表示已取得本机密钥，服务端鉴权在你启动听写后进行。

## 更新和卸载

升级前请先保留试用草稿，切换到日常输入法，从菜单栏退出声墨，再运行构建和安装脚本。安装脚本会识别原来名为 `ShimoVoice.app` 的声墨，并用 `Shengmo.app` 替换它。系统输入源、偏好和钥匙串沿用原标识。首次使用新版时，macOS 可能会再次请求麦克风和钥匙串授权。

卸载前，先切到另一个键盘输入源。准备移除密钥时，在退出声墨前对每个使用过的服务点 **删除已存密钥**。

```bash
./scripts/uninstall.sh
```

卸载脚本停用声墨，再把应用移动到废纸篓。用户偏好和词表保留在本机。

## 参与项目

遇到问题时，请先看[排障指南](docs/troubleshooting.md)。反馈时使用虚构例句。可能涉及录音、凭据或写入错误窗口的问题请[私下报告](SECURITY.md)。

- [贡献指南](CONTRIBUTING.md) · [行为准则](CODE_OF_CONDUCT.md) · [架构说明](docs/architecture.md)
- [构建与发布检查](docs/releasing.md) · [第三方组件与服务](THIRD_PARTY_NOTICES.md)

项目源码采用 [MIT 许可证](LICENSE)。使用第三方识别服务需要遵守对应服务的条款。
