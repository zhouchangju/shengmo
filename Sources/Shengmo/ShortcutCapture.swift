import AppKit
import Carbon
import ShengmoCore

enum ShortcutInput {
    case modifiers(UInt32, unsupported: Bool = false)
    case down(Hotkey, isRepeat: Bool)
    case up(UInt32)

    init?(event: NSEvent) {
        let flags = event.modifierFlags
        var modifiers: UInt32 = 0
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }

        switch event.type {
        case .flagsChanged:
            self = .modifiers(modifiers, unsupported: [kVK_CapsLock, kVK_Function].contains(Int(event.keyCode)))
        case .keyDown: self = .down(Hotkey(code: UInt32(event.keyCode), modifiers: modifiers), isRepeat: event.isARepeat)
        case .keyUp: self = .up(UInt32(event.keyCode))
        default: return nil
        }
    }
}

struct ShortcutCapture {
    enum Outcome: Equatable {
        case update
        case submit(Hotkey)
        case cancel
        case ignored
    }

    private enum Phase {
        case waiting
        case modifiers(UInt32)
        case pressed(Hotkey)
        case retry(String)
    }

    let mode: InputHandoff.Mode
    let previousStatus: String
    private var phase = Phase.waiting

    init(mode: InputHandoff.Mode, previousStatus: String) {
        self.mode = mode
        self.previousStatus = previousStatus
    }

    var preview: [String] {
        switch phase {
        case .modifiers(let modifiers): Hotkey.modifierSymbols(modifiers) + ["主键"]
        case .pressed(let shortcut): shortcut.keycaps
        case .waiting, .retry: ["等待按键"]
        }
    }

    var message: String {
        switch phase {
        case .waiting: "按下新组合。至少包含 ⌘、⌃、⌥ 中的一项，或按 F1–F20。Esc 取消。"
        case .modifiers(let modifiers) where modifiers != 0: "已按下 \(Hotkey.modifierSymbols(modifiers).joined())，请再按一个主键。Esc 取消。"
        case .modifiers: "单独的修饰键不能用作快捷键。请同时按下主键。Esc 取消。"
        case .pressed(let shortcut): "已录到 \(shortcut.label)，松开主键确认。Esc 取消。"
        case .retry(let message): "\(message) 请重试，或按 Esc 取消。"
        }
    }

    mutating func retry(_ message: String) {
        phase = .retry(message)
    }

    mutating func receive(_ input: ShortcutInput) -> Outcome {
        switch input {
        case .modifiers(let modifiers, let unsupported):
            if case .pressed = phase { return .ignored }
            if unsupported {
                retry("Caps Lock 和 Fn 不能单独用作快捷键。")
                return .update
            }
            if modifiers == 0 {
                guard case .modifiers = phase else { return .ignored }
            }
            phase = .modifiers(modifiers)
            return .update
        case .down(_, isRepeat: true):
            return .ignored
        case .down(let shortcut, isRepeat: false):
            if shortcut.code == UInt32(kVK_Escape), shortcut.modifiers == 0 { return .cancel }
            if case .pressed = phase { return .ignored }
            if let issue = shortcut.recordingIssue { retry(issue) }
            else { phase = .pressed(shortcut) }
            return .update
        case .up(let code):
            guard case .pressed(let shortcut) = phase, shortcut.code == code else { return .ignored }
            return .submit(shortcut)
        }
    }
}
