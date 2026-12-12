import AppKit
import Carbon
import ShimoCore

func isSecureEventInputEnabled() -> Bool { IsSecureEventInputEnabled() }

extension Hotkey {
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        guard !flags.intersection([.command, .control, .option]).isEmpty, event.keyCode != 53 else { return nil }
        self.init(code: UInt32(event.keyCode), modifiers: modifiers)
    }

    var label: String {
        let symbols: [(Int, String)] = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        let key: String
        if code == 49 {
            key = "空格"
        } else if let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
                  let address = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) {
            let data = Unmanaged<CFData>.fromOpaque(address).takeUnretainedValue()
            if let bytes = CFDataGetBytePtr(data) {
                let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
                var state: UInt32 = 0
                var length = 0
                var characters = [UniChar](repeating: 0, count: 8)
                let result = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                                            UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                            &state, characters.count, &length, &characters)
                let name = String(decoding: characters.prefix(length), as: UTF16.self)
                key = result == noErr && name.unicodeScalars.allSatisfy({
                    !CharacterSet.controlCharacters.contains($0) && !CharacterSet.illegalCharacters.contains($0)
                }) && !name.isEmpty ? name.uppercased() : "键码 \(code)"
            } else {
                key = "键码 \(code)"
            }
        } else {
            key = "键码 \(code)"
        }
        return symbols.filter { modifiers & UInt32($0.0) != 0 }.map { $0.1 }.joined() + key
    }
}

@MainActor
final class Hotkeys {
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private var down = Set<UInt32>()
    private static let signature: OSType = 0x5348494D
    var didPress: ((UInt32, Bool) -> Void)?

    init() {
        let types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, pointer in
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
    }

    func configure(_ preferences: Preferences) -> String {
        clear()
        guard handler != nil else { return "系统快捷键服务不可用。" }
        guard preferences.hold != preferences.toggle else { return "两个快捷键需要不同组合。" }
        let hold = install(preferences.hold, id: 1)
        let toggle = install(preferences.toggle, id: 2)
        var conflicts: [String] = []
        if hold != noErr { conflicts.append("按住说话 \(preferences.hold.label)") }
        if toggle != noErr { conflicts.append("连续听写 \(preferences.toggle.label)") }
        return conflicts.isEmpty ? "" : "快捷键注册失败。请修改 " + conflicts.joined(separator: "、") + "。"
    }

    func watchEscape(_ enabled: Bool) -> Bool {
        if enabled, refs[3] == nil {
            return install(Hotkey(code: 53, modifiers: 0), id: 3) == noErr
        } else if !enabled, let ref = refs.removeValue(forKey: 3) {
            UnregisterEventHotKey(ref)
            down.remove(3)
        }
        return true
    }

    private func install(_ shortcut: Hotkey, id: UInt32) -> OSStatus {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(shortcut.code, shortcut.modifiers,
                                         EventHotKeyID(signature: Self.signature, id: id),
                                         GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        if let ref, status == noErr { refs[id] = ref }
        return status
    }

    private func deliver(_ id: UInt32, pressed: Bool) {
        if pressed {
            guard down.insert(id).inserted else { return }
        } else {
            guard down.remove(id) != nil else { return }
        }
        didPress?(id, pressed)
    }

    func clear() {
        for ref in refs.values { UnregisterEventHotKey(ref) }
        refs.removeAll()
        down.removeAll()
    }

    deinit {
        for ref in refs.values { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}
