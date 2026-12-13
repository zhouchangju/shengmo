import AppKit
import Carbon
import ShimoCore

func isSecureEventInputEnabled() -> Bool { IsSecureEventInputEnabled() }

extension Hotkey {
    private static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20
    ].map(UInt32.init)

    private static let keyNames: [Int: String] = [
        kVK_Space: "空格", kVK_Tab: "Tab", kVK_Return: "Return", kVK_Escape: "Esc",
        kVK_Delete: "退格", kVK_ForwardDelete: "向前删除", kVK_Help: "Help",
        kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_ANSI_Keypad0: "小键盘 0", kVK_ANSI_Keypad1: "小键盘 1", kVK_ANSI_Keypad2: "小键盘 2",
        kVK_ANSI_Keypad3: "小键盘 3", kVK_ANSI_Keypad4: "小键盘 4", kVK_ANSI_Keypad5: "小键盘 5",
        kVK_ANSI_Keypad6: "小键盘 6", kVK_ANSI_Keypad7: "小键盘 7", kVK_ANSI_Keypad8: "小键盘 8",
        kVK_ANSI_Keypad9: "小键盘 9", kVK_ANSI_KeypadDecimal: "小键盘 .", kVK_JIS_KeypadComma: "小键盘 ,",
        kVK_ANSI_KeypadPlus: "小键盘 +", kVK_ANSI_KeypadMinus: "小键盘 −", kVK_ANSI_KeypadMultiply: "小键盘 ×",
        kVK_ANSI_KeypadDivide: "小键盘 ÷", kVK_ANSI_KeypadEquals: "小键盘 =", kVK_ANSI_KeypadEnter: "小键盘 Enter",
        kVK_ANSI_KeypadClear: "Clear"
    ]

    static func modifierSymbols(_ modifiers: UInt32) -> [String] {
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return symbols.compactMap { modifiers & UInt32($0.0) != 0 ? $0.1 : nil }
    }

    var keycaps: [String] { Self.modifierSymbols(modifiers) + [keyName ?? "键码 \(code)"] }
    var label: String { keycaps.joined() }

    var recordingIssue: String? {
        let command = UInt32(cmdKey)
        let option = UInt32(optionKey)
        let shift = UInt32(shiftKey)
        switch (Int(code), modifiers) {
        case (kVK_Escape, command | option):
            return "⌥⌘Esc 由 macOS 用于强制退出。"
        case (kVK_Escape, _):
            return "Esc 用于取消操作，不能录作听写快捷键。"
        case (kVK_Tab, command), (kVK_Tab, command | shift):
            return "\(label) 由 macOS 用于切换应用。"
        case (kVK_Command, _), (kVK_RightCommand, _), (kVK_Control, _), (kVK_RightControl, _),
             (kVK_Option, _), (kVK_RightOption, _), (kVK_Shift, _), (kVK_RightShift, _), (kVK_CapsLock, _),
             (kVK_Function, _):
            return "单独的修饰键、Caps Lock 和 Fn 不能用作快捷键。"
        case (kVK_VolumeUp, _), (kVK_VolumeDown, _), (kVK_Mute, _):
            return "音量等媒体键不能用作快捷键。"
        default: break
        }

        guard keyName != nil else { return "无法识别该主键。" }
        guard modifiers & UInt32(cmdKey | controlKey | optionKey) != 0 || Self.functionKeys.contains(code) else {
            return "\(label) 需要搭配 ⌘、⌃、⌥ 中至少一项。"
        }
        return nil
    }

    private var keyName: String? {
        if let index = Self.functionKeys.firstIndex(of: code) { return "F\(index + 1)" }
        if let name = Self.keyNames[Int(code)] { return name }
        if let keyCode = UInt16(exactly: code),
           let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
           let address = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) {
            let data = Unmanaged<CFData>.fromOpaque(address).takeUnretainedValue()
            if let bytes = CFDataGetBytePtr(data) {
                let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
                var state: UInt32 = 0
                var length = 0
                var characters = [UniChar](repeating: 0, count: 8)
                let result = UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDisplay), 0,
                                            UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                            &state, characters.count, &length, &characters)
                let name = String(decoding: characters.prefix(length), as: UTF16.self)
                return result == noErr && name.unicodeScalars.allSatisfy({
                    !CharacterSet.controlCharacters.contains($0) && !CharacterSet.illegalCharacters.contains($0)
                }) && !name.isEmpty ? name.uppercased() : nil
            }
        }
        return nil
    }
}

extension InputHandoff.Mode {
    var shortcutTitle: String { self == .hold ? "按住说话" : "连续听写" }
}

@MainActor
final class Hotkeys {
    enum Action {
        case dictation(InputHandoff.Mode, Hotkey)
        case escape
    }

    enum Registration {
        case installed(unregister: () -> Void)
        case failed(OSStatus)
    }

    private struct Binding {
        let id: UInt32
        let unregister: () -> Void
    }

    private static let signature: OSType = 0x5348494D
    private static let escapeKey = Hotkey(code: UInt32(kVK_Escape), modifiers: 0)
    private var register: ((Hotkey, UInt32) -> Registration)?
    private var handler: EventHandlerRef?
    private var bindings: [Hotkey: Binding] = [:]
    private var modes: [Hotkey: InputHandoff.Mode] = [:]
    private var escape: Binding?
    private var nextID: UInt32 = 0
    private var down = Set<UInt32>()
    var didPress: ((Action, Bool) -> Void)?

    init(register: ((Hotkey, UInt32) -> Registration)? = nil) {
        if let register {
            self.register = register
            return
        }
        let types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, pointer in
            guard let event, let pointer else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let status = GetEventParameter(event, OSType(kEventParamDirectObject), OSType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard status == noErr, key.signature == Hotkeys.signature else { return OSStatus(eventNotHandledErr) }
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            let keys = Unmanaged<Hotkeys>.fromOpaque(pointer).takeUnretainedValue()
            MainActor.assumeIsolated { keys.deliver(key.id, pressed: pressed) }
            return noErr
        }, types.count, types, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if status == noErr {
            self.register = { shortcut, id in
                var ref: EventHotKeyRef?
                let status = RegisterEventHotKey(shortcut.code, shortcut.modifiers,
                                                 EventHotKeyID(signature: Self.signature, id: id),
                                                 GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
                guard status == noErr, let ref else {
                    return .failed(status == noErr ? OSStatus(eventInternalErr) : status)
                }
                return .installed { UnregisterEventHotKey(ref) }
            }
        }
    }

    // On launch, let the available shortcut work even if an earlier preference is now occupied.
    func load(_ preferences: Preferences) -> String {
        let hold = add(preferences.hold, mode: .hold)
        modes[preferences.hold] = .hold
        if preferences.hold == preferences.toggle {
            return [hold, "两项快捷键使用了同一组合，请更改其中一项。"].compactMap { $0 }.joined(separator: " ")
        }
        let toggle = add(preferences.toggle, mode: .toggle)
        modes[preferences.toggle] = .toggle
        return [hold, toggle].compactMap { $0 }.joined(separator: " ")
    }

    // Keep existing registrations while staging new chords, including when the roles are exchanged.
    func replace(_ preferences: Preferences, requiring changedMode: InputHandoff.Mode? = nil) -> String? {
        guard preferences.hold != preferences.toggle else { return "与另一项快捷键重复。" }
        let desired: [(Hotkey, InputHandoff.Mode)] = [(preferences.hold, .hold), (preferences.toggle, .toggle)]
        var added: [Hotkey] = []
        for (shortcut, mode) in desired where bindings[shortcut] == nil && (changedMode == nil || changedMode == mode) {
            if let issue = add(shortcut, mode: mode) {
                for shortcut in added { remove(shortcut) }
                return issue
            }
            added.append(shortcut)
        }
        let nextModes = Dictionary(uniqueKeysWithValues: desired)
        for shortcut in bindings.keys where nextModes[shortcut] == nil { remove(shortcut) }
        modes = nextModes
        return nil
    }

    func unavailableStatus(_ preferences: Preferences) -> String? {
        let missing = [(preferences.hold, InputHandoff.Mode.hold), (preferences.toggle, .toggle)].compactMap { shortcut, mode in
            bindings[shortcut] == nil ? "\(mode.shortcutTitle)的 \(shortcut.label)" : nil
        }
        return missing.isEmpty ? nil : missing.joined(separator: "、") + " 尚未注册。"
    }

    func watchEscape(_ enabled: Bool) -> Bool {
        if enabled, escape == nil {
            nextID += 1
            guard let register, case .installed(let unregister) = register(Self.escapeKey, nextID) else { return false }
            escape = Binding(id: nextID, unregister: unregister)
        } else if !enabled, let escape {
            escape.unregister()
            down.remove(escape.id)
            self.escape = nil
        }
        return true
    }

    private func add(_ shortcut: Hotkey, mode: InputHandoff.Mode) -> String? {
        guard let register else { return "系统快捷键服务不可用。" }
        nextID += 1
        switch register(shortcut, nextID) {
        case .installed(let unregister):
            bindings[shortcut] = Binding(id: nextID, unregister: unregister)
            return nil
        case .failed(let status) where status == OSStatus(eventHotKeyExistsErr):
            return "\(mode.shortcutTitle)的 \(shortcut.label) 已被 macOS 或其他应用占用。"
        case .failed(let status):
            return "无法注册\(mode.shortcutTitle)的 \(shortcut.label)（系统错误 \(status)）。"
        }
    }

    private func remove(_ shortcut: Hotkey) {
        guard let binding = bindings.removeValue(forKey: shortcut) else { return }
        binding.unregister()
        down.remove(binding.id)
        modes.removeValue(forKey: shortcut)
    }

    func deliver(_ id: UInt32, pressed: Bool) {
        let action: Action
        if id == escape?.id {
            action = .escape
        } else if let shortcut = bindings.first(where: { $0.value.id == id })?.key, let mode = modes[shortcut] {
            action = .dictation(mode, shortcut)
        } else {
            return
        }
        if pressed {
            guard down.insert(id).inserted else { return }
        } else {
            guard down.remove(id) != nil else { return }
        }
        didPress?(action, pressed)
    }

    deinit {
        for binding in bindings.values { binding.unregister() }
        escape?.unregister()
        if let handler { RemoveEventHandler(handler) }
    }
}
