import AppKit
import Carbon
import InputMethodKit
import ShimoCore

@MainActor
final class IMKTarget: TextTarget {
    private let client: IMKTextInput & NSObjectProtocol
    private weak var controller: VoiceInputController?
    private var pid: pid_t?
    private(set) var writing = false

    init(client: IMKTextInput & NSObjectProtocol, controller: VoiceInputController) {
        self.client = client
        self.controller = controller
    }

    var selection: NSRange { client.selectedRange() }
    var marked: NSRange { client.markedRange() }
    var isCurrent: Bool {
        guard let controller, let runtime = VoiceRuntime.current,
              runtime.activeController === controller,
              let front = NSWorkspace.shared.frontmostApplication,
              let identifier = client.bundleIdentifier(), front.bundleIdentifier == identifier else { return false }
        if pid == nil { pid = front.processIdentifier }
        return front.processIdentifier == pid
    }

    func substring(in range: NSRange) -> NSAttributedString? { client.attributedSubstring(from: range) }

    func mark(_ text: String, selected: NSRange, replacing: NSRange) {
        writing = true
        defer { writing = false }
        client.setMarkedText(text, selectionRange: selected, replacementRange: replacing)
    }

    func insert(_ text: Any, replacing: NSRange) {
        writing = true
        defer { writing = false }
        client.insertText(text, replacementRange: replacing)
    }

    func restore(_ text: NSAttributedString, replacing: NSRange, selection: NSRange) {
        guard isCurrent, marked == replacing else { return }
        insert(text, replacing: replacing)
    }
}

@MainActor
final class TextViewTarget: TextTarget {
    weak var textView: NSTextView?
    private let current: (NSTextView) -> Bool

    init(_ textView: NSTextView, current: @escaping (NSTextView) -> Bool) {
        self.textView = textView
        self.current = current
    }

    var selection: NSRange { textView?.selectedRange() ?? NSRange(location: NSNotFound, length: 0) }
    var marked: NSRange { textView?.markedRange() ?? NSRange(location: NSNotFound, length: 0) }

    var isCurrent: Bool {
        guard let textView, textView.isEditable else { return false }
        return current(textView)
    }

    func substring(in range: NSRange) -> NSAttributedString? {
        var actual = NSRange()
        guard let text = textView?.attributedSubstring(forProposedRange: range, actualRange: &actual),
              actual == range else { return nil }
        return text
    }

    func mark(_ text: String, selected: NSRange, replacing: NSRange) {
        textView?.setMarkedText(text, selectedRange: selected, replacementRange: replacing)
    }

    func insert(_ text: Any, replacing: NSRange) {
        textView?.insertText(text, replacementRange: replacing)
    }

    func restore(_ text: NSAttributedString, replacing: NSRange, selection: NSRange) {
        guard let view = textView else { return }
        view.insertText(text, replacementRange: replacing)
        if isCurrent { view.setSelectedRange(selection) }
    }
}

@objc(ShimoInputController)
final class VoiceInputController: IMKInputController {
    @MainActor private(set) var target: IMKTarget?

    override func activateServer(_ sender: Any!) {
        MainActor.assumeIsolated {
            guard let runtime = VoiceRuntime.current, let client = client() else { return }
            runtime.deactivate(runtime.activeController)
            target = IMKTarget(client: client, controller: self)
            runtime.activeController = self
        }
    }

    override func deactivateServer(_ sender: Any!) {
        MainActor.assumeIsolated { VoiceRuntime.current?.deactivate(self) }
    }

    override func inputControllerWillClose() {
        MainActor.assumeIsolated { VoiceRuntime.current?.deactivate(self) }
    }

    override func commitComposition(_ sender: Any!) {
        MainActor.assumeIsolated {
            if let target, !target.writing {
                VoiceRuntime.current?.model.session.cancel(target: target, message: "输入位置已变，本次听写已取消。")
            }
        }
    }

    override func recognizedEvents(_ sender: Any!) -> Int {
        Int(NSEvent.EventTypeMask.keyDown.rawValue)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        MainActor.assumeIsolated {
            guard let event, event.type == .keyDown, let target, !target.writing,
                  let runtime = VoiceRuntime.current, runtime.activeController === self,
                  runtime.model.phase != .idle else { return false }
            runtime.model.session.cancel(target: target,
                message: event.keyCode == 53 ? "听写已取消。" : "开始键盘输入，本次听写已取消。")
            return event.keyCode == 53
        }
    }

    override func menu() -> NSMenu! {
        let menu = NSMenu()
        menu.addItem(withTitle: "声墨设置…", action: #selector(showPreferences(_:)), keyEquivalent: "")
        return menu
    }

    override func showPreferences(_ sender: Any!) {
        MainActor.assumeIsolated { VoiceRuntime.current?.showSettings() }
    }
}

enum InputSource {
    private static var matching: [TISInputSource] {
        let filter = [kTISPropertyBundleID as String: applicationID] as CFDictionary
        return TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] ?? []
    }

    private static func property(_ source: TISInputSource, _ key: CFString) -> String {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return "" }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }

    private static func flag(_ source: TISInputSource, _ key: CFString) -> Bool {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(pointer).takeUnretainedValue())
    }

    private static var primary: TISInputSource? {
        matching.first { property($0, kTISPropertyInputSourceID) == applicationID }
    }

    static func status() -> String {
        guard let source = primary else { return "未注册" }
        let category = property(source, kTISPropertyInputSourceCategory)
        let enabled = flag(source, kTISPropertyInputSourceIsEnabled)
        let selected = flag(source, kTISPropertyInputSourceIsSelected)
        let mode = category == kTISCategoryPaletteInputSource as String ? "辅助输入源" : "键盘输入源"
        return "\(mode) · \(enabled ? "已启用" : "未启用") · \(selected ? "已激活" : "未激活")"
    }

    static func register(_ url: URL) throws {
        let result = TISRegisterInputSource(url as CFURL)
        guard result == noErr, primary != nil else {
            throw VoiceError("系统尚未注册声墨（\(result)）。可退出登录后重新登录，再运行诊断。")
        }
    }

    static func enable() throws -> String {
        guard let source = primary else { throw VoiceError("请先运行安装脚本注册声墨。") }
        let result = TISEnableInputSource(source)
        guard result == noErr else { throw VoiceError("启用输入源失败（\(result)）。") }
        if property(source, kTISPropertyInputSourceCategory) == kTISCategoryPaletteInputSource as String {
            let activated = TISSelectInputSource(source)
            guard activated == noErr else { throw VoiceError("已启用辅助输入源，但激活失败（\(activated)）。") }
            return "已激活声墨辅助输入源。切回目标输入框后即可试用。"
        }
        return "已启用键盘输入源。请从系统输入菜单手动切换到声墨。"
    }

    static func disable() throws {
        guard let source = primary else { return }
        if flag(source, kTISPropertyInputSourceIsSelected),
           property(source, kTISPropertyInputSourceCategory) == kTISCategoryPaletteInputSource as String {
            _ = TISDeselectInputSource(source)
        }
        if flag(source, kTISPropertyInputSourceIsEnabled) {
            let result = TISDisableInputSource(source)
            guard result == noErr else {
                throw VoiceError("停用失败（\(result)）。请在系统输入菜单先切换到另一输入源。")
            }
        }
    }
}
