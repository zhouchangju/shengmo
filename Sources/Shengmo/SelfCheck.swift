import AppKit
import AVFoundation
import ShengmoCore
import Speech

@MainActor
enum SelfCheck {
    static func access() {
        let preferences = VoiceAppModel().preferences
        print(InputSource.status())
        print("当前引擎 · \(preferences.provider.label)")
        print("麦克风 · \(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized ? "已允许" : "未授权")")
        if preferences.provider == .apple {
            print("语音识别 · \(SFSpeechRecognizer.authorizationStatus() == .authorized ? "已允许" : "未授权")")
        }
        print("百炼钥匙串 · \(Secrets.accessStatus(.qwen))")
        print("豆包钥匙串 · \(Secrets.accessStatus(.doubao))")
    }

    private final class CountingTextView: NSTextView {
        var commits = 0

        override func insertText(_ insertString: Any, replacementRange: NSRange) {
            commits += 1
            super.insertText(insertString, replacementRange: replacementRange)
        }
    }

    static func run() throws {
        _ = NSApplication.shared
        let view = CountingTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
        let other = NSTextView(frame: view.frame.offsetBy(dx: 0, dy: 110))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 220),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView?.addSubview(view)
        window.contentView?.addSubview(other)
        try check(window.makeFirstResponder(view), "建立 AppKit 输入焦点")
        let target = TextViewTarget(view) { [weak window] in window?.firstResponder === $0 }
        let session = DictationSession()
        let config = try Preferences().snapshot { throw VoiceError("离线自检触及密钥") }

        view.string = "开始：。"
        view.setSelectedRange(NSRange(location: 3, length: 0))
        let first = try session.begin(target: target, config: config)
        session.listening(first)
        session.receive(.text("🙂声"), id: first)
        try check(view.string == "开始：🙂声。" && view.markedRange() == NSRange(location: 3, length: 3),
                  "首个中间结果原位显示（UTF-16）", details: view.string)
        session.receive(.text("声墨"), id: first)
        try check(view.string == "开始：声墨。" && view.hasMarkedText() && view.commits == 0, "同一处回改")
        session.stop(first)
        session.receive(.completed("声音与墨"), id: first)
        session.receive(.completed("重复"), id: first)
        try check(view.string == "开始：声音与墨。" && !view.hasMarkedText() && view.commits == 1,
                  "整次只定稿一次")

        view.string = "原始选区"
        view.setSelectedRange(NSRange(location: 2, length: 2))
        let canceled = try session.begin(target: target, config: config)
        session.listening(canceled)
        session.receive(.text("草稿"), id: canceled)
        try check(view.string == "原始草稿", "真实选区替换")
        session.cancel()
        try check(view.string == "原始选区" && !view.hasMarkedText()
                  && view.selectedRange() == NSRange(location: 2, length: 2), "取消恢复选区内容及选择")

        let current = try session.begin(target: target, config: config)
        session.receive(.text("过期"), id: canceled)
        session.receive(.completed("过期"), id: first)
        try check(view.string == "原始选区" && session.phase == .starting, "旧会话回调不影响新会话")
        session.receive(.completed("尚未启动"), id: current)
        try check(session.phase == .starting, "未启动时拒绝定稿")
        session.listening(current)
        session.receive(.text("当前"), id: current)
        try check(window.makeFirstResponder(other), "切换 AppKit 输入焦点")
        session.receive(.completed("不得提交"), id: current)
        try check(view.string == "原始选区" && other.string.isEmpty && session.phase == .idle, "切焦取消")

        try check(window.makeFirstResponder(view), "恢复 AppKit 输入焦点")
        view.setSelectedRange(NSRange(location: 0, length: 0))
        let moving = try session.begin(target: target, config: config)
        session.listening(moving)
        view.setSelectedRange(NSRange(location: 1, length: 0))
        session.receive(.completed("不得提交"), id: moving)
        try check(view.string == "原始选区" && session.phase == .idle, "光标移动取消")

        let quick = try session.begin(target: target, config: config)
        let commitsBeforeQuick = view.commits
        session.stop(quick)
        session.listening(quick)
        try check(session.phase == .finishing, "快速停止后迟到的启动回调不会恢复听写")
        session.receive(.completed(""), id: quick)
        try check(view.commits == commitsBeforeQuick && view.string == "原始选区" && session.phase == .idle,
                  "无有效内容时不提交")

        let failed = try session.begin(target: target, config: config)
        session.listening(failed)
        session.receive(.text("临时"), id: failed)
        session.cancel(target: TextViewTarget(other) { _ in false })
        try check(view.hasMarkedText() && session.phase == .listening, "其他输入框不能取消本次会话")
        session.receive(.failed("模拟断连"), id: failed)
        try check(view.string == "原始选区" && !view.hasMarkedText() && session.phase == .idle,
                  "识别失败时回滚预编辑")

        var preferences = Preferences()
        preferences.rules = "game have action => GitHub Actions"
        let corrections = try preferences.snapshot { throw VoiceError("离线自检触及密钥") }
        view.string = ""
        view.setSelectedRange(NSRange(location: 0, length: 0))
        let correction = try session.begin(target: target, config: corrections)
        session.listening(correction)
        let original = "请帮我检查一下game have action的配置，不要推送"
        session.receive(.text(original), id: correction)
        session.stop(correction)
        session.receive(.completed(original), id: correction)
        try check(view.string == "请帮我检查一下GitHub Actions的配置，不要推送" && !view.hasMarkedText(),
                  "真实输入框定稿时只应用用户指定的英文纠错", details: view.string)

        view.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0),
                           replacementRange: NSRange(location: NSNotFound, length: 0))
        let refused = (try? session.begin(target: target, config: config)) == nil
        try check(refused && view.hasMarkedText(), "已有组字保留")
        if let identifier = Bundle.main.bundleIdentifier {
            let info = Bundle.main.infoDictionary ?? [:]
            try check(identifier == applicationID && NSClassFromString("ShengmoInputController") === VoiceInputController.self
                      && info["InputMethodConnectionName"] as? String == applicationID + "_Connection"
                      && info["InputMethodServerControllerClass"] as? String == "ShengmoInputController"
                      && info["TISInputSourceID"] as? String == applicationID,
                      "输入法包标识与 Objective-C 控制器可解析")
            try check(info["InputMethodType"] == nil && info["tsInputModeListKey"] == nil
                      && info["LSUIElement"] as? Bool == true
                      && info["TISIntendedLanguage"] as? String == "zh-Hans"
                      && (info["tsInputMethodCharacterRepertoireKey"] as? [String])?.contains("Hans") == true,
                      "单一标准键盘输入源元数据")
        }
        for (rate, channels) in [(44_100.0, UInt32(2)), (48_000.0, UInt32(1))] {
            let pcm = try Microphone.syntheticConversion(rate: rate, channels: channels)
            try check(abs(pcm.count - 16_000) <= 128 && pcm.count.isMultiple(of: 2)
                      && pcm.contains { $0 != 0 }, "合成音频转换为 16 kHz 单声道 PCM16（\(Int(rate)) Hz / \(channels) 声道）",
                      details: "\(pcm.count) 字节")
        }
        print("自检通过。已验证真实 NSTextView 和合成 PCM 音频。")
    }

    private static func check(_ pass: Bool, _ name: String, details: String = "") throws {
        guard pass else { throw VoiceError("自检失败 · \(name) \(details)") }
        print("通过 · \(name)")
    }
}
