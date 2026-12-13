import AppKit
import InputMethodKit
import ShengmoCore

@MainActor
final class IMKTarget: TextTarget {
    private let client: IMKTextInput & NSObjectProtocol
    private weak var controller: VoiceInputController?
    let pid: pid_t
    let markedTextReadback: MarkedTextReadback
    private(set) var writing = false

    init?(client: IMKTextInput & NSObjectProtocol, controller: VoiceInputController) {
        guard let front = NSWorkspace.shared.frontmostApplication,
              let identifier = client.bundleIdentifier(), front.bundleIdentifier == identifier else { return nil }
        pid = front.processIdentifier
        let framework = front.bundleURL?.appendingPathComponent("Contents/Frameworks/Electron Framework.framework")
        let electron = framework.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        markedTextReadback = electron ? .inlineOnly : .relativeIfUnreadable
        self.client = client
        self.controller = controller
    }

    var selection: NSRange { client.selectedRange() }
    var marked: NSRange { client.markedRange() }
    var isCurrent: Bool {
        guard let controller, let runtime = VoiceRuntime.current,
              runtime.activeController === controller, controller.target === self, InputSource.isSelected,
              let front = NSWorkspace.shared.frontmostApplication,
              let identifier = client.bundleIdentifier(), front.bundleIdentifier == identifier else { return false }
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

@objc(ShengmoInputController)
final class VoiceInputController: IMKInputController {
    @MainActor private(set) var target: IMKTarget?

    override func activateServer(_ sender: Any!) {
        MainActor.assumeIsolated {
            guard let runtime = VoiceRuntime.current, let client = client() else { return }
            runtime.deactivate(runtime.activeController)
            target = IMKTarget(client: client, controller: self)
            runtime.activeController = self
            if let target { runtime.clientActivated(target) }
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
                _ = VoiceRuntime.current?.clientInterrupted(target, message: "输入位置已变，本次听写已取消。")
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
                  runtime.clientInterrupted(target,
                    message: event.keyCode == 53 ? "听写已取消。" : "开始键盘输入，本次听写已取消。")
            else { return false }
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

