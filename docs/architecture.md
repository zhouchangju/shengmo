# 一次听写如何进入输入框

声墨是一个 macOS 键盘输入源。正常打字时可以继续用豆包拼音等输入法。启动听写后，应用需要先确认当前输入框能接收组字，再把语音逐步转成文字。

## 两个独立的生命周期

| 负责的事 | 状态 | 实现 |
| --- | --- | --- |
| 哪个输入源拥有当前输入会话 | 空闲、等待连接、录音、收尾、等待归还、正在归还 | [InputHandoff](../Sources/ShengmoCore/InputHandoff.swift) |
| 哪一段文字可以继续修改 | 空闲、准备、听写、定稿 | [DictationSession 与 Composition](../Sources/ShengmoCore/Session.swift) |

两者用同一次操作的 UUID 关联。听写可能已经结束，系统还没来得及通知输入源切换。分开处理可以在快速松键后归还迟到的输入源，同时拒绝过期的识别结果。

## 钥匙串与听写

[Credentials.swift](../Sources/Shengmo/Credentials.swift) 在后台串行处理钥匙串操作。自动恢复只在生命周期事件或用户改选云服务时触发，读取时禁止系统交互。需要用户确认时，不会自动改为交互式读取。主动授权、保存和删除仍然只能由用户在日常键盘下从设置页发起。

睡眠和用户会话失活时清空进程内凭据。过期操作的返回值不能解锁新会话。恢复或授权成功只更新凭据状态，不重放旧按键，不自动录音。快捷键处理与输入源接管都不访问钥匙串。

如果唤醒时钥匙串仍锁定，随后第一次会话激活可触发一次静默重试。用户主动操作失败或删除密钥后，本次运行期间暂停该服务的自动恢复，直到用户重新授权或保存成功。千问和 Fun-ASR 共用百炼的授权状态，火山引擎单独管理。

## 从按键到录音

1. [Runtime.swift](../Sources/Shengmo/Runtime.swift) 把 Carbon 按键事件映射到按住说话、连续听写或取消。录制新快捷键时，事件交给 [ShortcutCapture](../Sources/Shengmo/ShortcutCapture.swift)。
2. [DictationHandoff.swift](../Sources/Shengmo/DictationHandoff.swift) 检查权限、安全键盘输入和云端凭据是否已就绪。未解锁时直接返回，避免把钥匙串授权窗口交给正在等待授权的输入法。试用编辑器和已经连接的声墨客户端可以直接开始。其他应用需要记录原输入源、前台进程和窗口。
3. [InputSource.swift](../Sources/Shengmo/InputSource.swift) 通过 TIS 选择声墨。InputMethodKit 激活匹配客户端后，声墨再次核对焦点。等待期间，按住说话模式松键即取消，连续听写模式再次按键才取消。切换窗口或连接超时也会取消启动。
4. [Services.swift](../Sources/Shengmo/Services.swift) 使用已解锁的进程内凭据，用 [Preferences.snapshot](../Sources/ShengmoCore/Configuration.swift) 固定本次引擎、词汇和替换规则。准备到定稿期间，用户不能切换引擎或改变词典共享设置。

## 词典共享边界

配置快照把保存在本机的词表转换成本次识别可用的参数。Apple 本机直接使用有效词汇。对三个云引擎，快照只有在用户开启共享时才包含热词。Fun-ASR 的项目词表 ID 受同一个开关控制。协议编码器只读快照，不能从当前偏好重新取词。旧数据中没有开关时按关闭处理。

精确替换始终在收到文本后执行。它不依赖热词提示，也不需要云端拿到替换规则。

## 音频与返回结果

[Microphone](../Sources/Shengmo/Audio.swift) 把设备输入转换为 16 kHz 单声道 PCM16。[PCMBuffer](../Sources/ShengmoCore/PCMBuffer.swift) 在采集端和识别端之间暂存音频。缓冲区溢出或采集失败会结束会话。音量显示使用同一份采样。

- `AppleDriver` 要求设备支持本机识别，并把有效词汇传给系统识别器。
- `CloudDriver` 管理 WebSocket 连接及收发任务。[CloudProtocol](../Sources/ShengmoCore/CloudProtocol.swift) 处理服务协议、分句、终态和用量回执。
- 豆包使用二进制帧。发送端等待确认并为尾包保留音频。接收端处理明文与 gzip 数据，[Gzip.swift](../Sources/ShengmoCore/Gzip.swift) 限制解压结果不超过 1 MiB。

识别器只向会话交付中间文字、最终文字或失败。精确替换在本机应用于中间结果和最终结果，最长匹配优先，替换结果不会再次参与匹配。

## 为什么不能按字符数退格

宿主负责保存光标、选区和临时文字。中间结果可能从「给他」改成「GitHub」，中文、英文和 emoji 的 UTF-16 长度也不同。声墨通过 [TextTarget 的两类适配器](../Sources/Shengmo/InputMethod.swift) 操作系统标记的组字区。

- 普通客户端能读回临时正文时，声墨核对标记范围和文字。部分客户端只在组字区暴露相对范围。
- Electron 可能返回旧正文。声墨核对当前客户端、标记范围和整段选区，把替换交给系统当前组字区。首次报告的位置是 0 时，第一次回改允许校准一次选区起点，随后锁定。
- 开始时若已存在其他输入法的组字，声墨拒绝接管。宿主报告非空选区时，声墨先读取所选原文。取消时只在能确认当前标记仍属于这次听写时恢复原文。

最终结果只提交一次。若用户在听写中手动选了其他键盘，声墨保留该选择。关于未报告选区的限制，见[跨应用排障](troubleshooting.md)。

## 统计与退出

[Usage.swift](../Sources/ShengmoCore/Usage.swift) 按听写结束时的本地日期归档。采集量来自 PCM 缓冲区，发送量只累加成功发送的 PCM，Token 来自服务端回执。迟到的统计会更新累计值，但不会覆盖时间更晚的「上一次听写」。退出前应用会等待待结算的用量和输入源归还。
