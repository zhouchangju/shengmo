import Carbon
import Foundation
import ShengmoCore

enum InputSource {
    static let doubaoID = "com.bytedance.inputmethod.doubaoime.pinyin"
    static let selectionChanged = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
    static let enabledChanged = Notification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String)

    struct Source {
        let reference: TISInputSource
        let id: String

        fileprivate init?(_ reference: TISInputSource) {
            let id = InputSource.property(reference, kTISPropertyInputSourceID)
            guard !id.isEmpty else { return nil }
            self.reference = reference
            self.id = id
        }

        var enabled: Bool { InputSource.flag(reference, kTISPropertyInputSourceIsEnabled) }
        var selected: Bool { InputSource.flag(reference, kTISPropertyInputSourceIsSelected) }
        var selectable: Bool { InputSource.flag(reference, kTISPropertyInputSourceIsSelectCapable) }
        var isStandard: Bool {
            InputSource.property(reference, kTISPropertyInputSourceCategory) == kTISCategoryKeyboardInputSource as String
                && InputSource.property(reference, kTISPropertyInputSourceType) == kTISTypeKeyboardInputMethodWithoutModes as String
        }
    }

    enum Registration {
        case registered, pending(OSStatus)
    }

    private static var matching: [Source] {
        let filter = [kTISPropertyBundleID as String: applicationID] as CFDictionary
        return list(filter, includeDisabled: true).filter { $0.id == applicationID }
    }

    private static func list(_ filter: CFDictionary, includeDisabled: Bool) -> [Source] {
        let sources = TISCreateInputSourceList(filter, includeDisabled)?.takeRetainedValue() as? [TISInputSource] ?? []
        return sources.compactMap(Source.init)
    }

    private static func property(_ source: TISInputSource, _ key: CFString) -> String {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return "" }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }

    private static func flag(_ source: TISInputSource, _ key: CFString) -> Bool {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(pointer).takeUnretainedValue())
    }

    static var current: Source? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        return Source(source)
    }

    static var isSelected: Bool { current?.id == applicationID }

    static func status() -> String {
        let sources = matching
        if let source = sources.first(where: \.isStandard) {
            guard source.enabled else { return "键盘输入源 · 未启用" }
            return source.selected ? "键盘输入源 · 已启用 · 当前选中" : "键盘输入源 · 已启用 · 待命"
        }
        if let source = sources.first {
            return "仍登记为旧版输入源 · \(source.enabled ? "已启用" : "未启用") · \(source.selected ? "已激活" : "未激活")。安装新版后请退出登录并重新登录。"
        }
        return "未注册 · 请运行安装脚本。"
    }

    static func assertInstallable() throws {
        let sources = matching
        guard !isSelected, !sources.contains(where: \.selected) else {
            throw VoiceError("声墨正在使用。请先从系统输入菜单切到其他输入源。")
        }
        guard !sources.contains(where: { !$0.isStandard && $0.enabled }) else {
            throw VoiceError("旧版声墨仍已启用。请先停用旧版声墨，再安装新版。")
        }
    }

    static func register(_ url: URL) throws -> Registration {
        try assertInstallable()
        let result = TISRegisterInputSource(url as CFURL)
        let sources = matching
        if result == noErr, sources.contains(where: \.isStandard) { return .registered }
        if result == noErr || sources.contains(where: { !$0.isStandard }) { return .pending(result) }
        throw VoiceError("系统注册声墨失败（\(result)）。")
    }

    static func ready() throws -> Source {
        guard let source = matching.first(where: \.isStandard), source.enabled, source.selectable else {
            throw VoiceError("请在系统设置 → 键盘 → 输入源中添加声墨，再试一次。")
        }
        return source
    }

    static func select(_ source: Source, replacing original: Source) throws {
        guard current?.id == original.id else { throw VoiceError("输入源已变，本次听写已取消。") }
        let result = TISSelectInputSource(source.reference)
        guard result == noErr else { throw VoiceError("切换到声墨失败（\(result)）。") }
    }

    static func restore(_ original: Source) throws {
        guard isSelected else { return }
        let source = original.enabled && original.selectable ? original : enabledSource(original.id) ?? enabledSource(doubaoID)
        guard let source else { throw VoiceError("原输入源已无法使用。请在系统输入菜单选择键盘。") }
        guard isSelected else { return }
        let result = TISSelectInputSource(source.reference)
        guard result == noErr, current?.id == source.id else {
            throw VoiceError("未能切回原输入源（\(result)）。请在系统输入菜单选择键盘。")
        }
    }

    private static func enabledSource(_ id: String) -> Source? {
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        return list(filter, includeDisabled: false).first { $0.id == id && $0.selectable }
    }

    static func disable() throws {
        let sources = matching
        guard !isSelected, !sources.contains(where: \.selected) else {
            throw VoiceError("请在系统输入菜单先切换到另一输入源。")
        }
        for source in sources where source.enabled {
            let result = TISDisableInputSource(source.reference)
            guard result == noErr else { throw VoiceError("停用声墨失败（\(result)）。") }
        }
        guard !matching.contains(where: \.enabled) else {
            throw VoiceError("系统仍将声墨列为已启用。请在系统设置中移除声墨输入源后重试。")
        }
    }
}
