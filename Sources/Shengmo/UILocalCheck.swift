import AppKit
import ShengmoCore
import SwiftUI

@MainActor
enum UILocalCheck {
    static func run() throws {
        let suite = "com.leozhou.shengmo.offline.\(UUID())"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let runtime = offlineRuntime(suite: suite)
        let navigation = SettingsNavigation()
        let window = VoiceRuntime.makeSettingsWindow(
            SettingsView(model: runtime.model, runtime: runtime, navigation: navigation),
            size: NSSize(width: 720, height: 530)
        )
        layout(window)
        guard let editor = runtime.trialView else { throw VoiceError("最小窗口缺少试用输入框") }
        try require(editor.bounds.width > 300 && editor.bounds.height > 90, "最小窗口的试用输入框被压缩")
        try require(window.makeFirstResponder(editor), "试用输入框未能取得焦点")

        editor.string = "在声墨中输入"
        let selection = NSRange(location: 1, length: 2)
        editor.setSelectedRange(selection)
        let target = TextViewTarget(editor) { window.firstResponder === $0 }
        let session = runtime.model.session
        let config = try Preferences().snapshot { throw VoiceError("离线界面检查触及密钥") }
        let id = try session.begin(target: target, config: config)
        runtime.model.selectProvider(.qwen)
        try require(runtime.model.preferences.provider == .apple, "准备听写时误切换了引擎")
        runtime.model.setCloudDictionarySharing(true)
        try require(!runtime.model.preferences.sendDictionaryToCloud, "准备听写时误开启了云端词典")
        session.listening(id)
        runtime.model.selectProvider(.doubao)
        try require(runtime.model.preferences.provider == .apple, "听写中误切换了引擎")
        runtime.model.setCloudDictionarySharing(true)
        try require(!runtime.model.preferences.sendDictionaryToCloud, "听写中误开启了云端词典")
        session.receive(.text("新草稿"), id: id)
        try require(editor.hasMarkedText() && editor.string == "在新草稿中输入", "试用框没有显示实时组字")
        runtime.model.status = "检查界面更新"
        layout(window)
        try require(runtime.trialView === editor && editor.hasMarkedText() && editor.string == "在新草稿中输入",
                    "观察状态变化丢失试用组字")
        session.stop(id)
        runtime.model.selectProvider(.fun)
        try require(runtime.model.preferences.provider == .apple, "定稿时误切换了引擎")
        runtime.model.setCloudDictionarySharing(true)
        try require(!runtime.model.preferences.sendDictionaryToCloud, "定稿时误开启了云端词典")
        session.cancel()
        runtime.model.selectProvider(.qwen)
        try require(runtime.model.preferences.provider == .qwen, "结束后无法切换引擎")
        runtime.model.setCloudDictionarySharing(true)
        try require(runtime.model.preferences.sendDictionaryToCloud, "结束后无法开启云端词典")
        let defaults = UserDefaults(suiteName: suite)!
        try require(VoiceAppModel(defaults: defaults).preferences.sendDictionaryToCloud, "重新加载后丢失云端词典开启状态")
        runtime.model.setCloudDictionarySharing(false)
        try require(!VoiceAppModel(defaults: defaults).preferences.sendDictionaryToCloud, "重新加载后丢失云端词典关闭状态")
        runtime.model.selectProvider(.apple)
        try require(editor.string == "在声墨中输入" && editor.selectedRange() == selection,
                    "取消听写后没有恢复试用草稿和选区")
        for page in SettingsPage.allCases where page != .trial {
            runtime.leaveSettingsPage(navigation.page)
            navigation.page = page
            layout(window)
            try require(runtime.trialView === editor, "切换到\(page.title)时重建试用输入框")
        }
        navigation.page = .trial
        layout(window)
        try require(editor.string == "在声墨中输入" && editor.selectedRange() == selection,
                    "返回听写后没有恢复试用草稿和选区")

        try require(window.makeFirstResponder(editor), "返回听写后无法重新聚焦试用框")
        editor.insertText("。", replacementRange: NSRange(location: editor.string.utf16.count, length: 0))
        try require(editor.string == "在声墨中输入。", "返回听写后无法继续编辑草稿")
        layout(window)
        editor.clearDraft()
        layout(window)
        try require(editor.string.isEmpty, "清空试用草稿失败")
        editor.undoManager?.undo()
        try require(editor.string == "在声墨中输入。", "试用草稿清空后无法撤销刚输入的内容（\(editor.string)）")

        let overlay = DictationHUD.makePanel(model: runtime.model)
        try require(overlay.ignoresMouseEvents && !overlay.canBecomeKey && !overlay.canBecomeMain && !overlay.isVisible,
                    "听写浮窗可能抢占焦点或覆盖鼠标操作")
        try checkHUDPosition(overlay.frame)
        print("通过 · 最小窗口、听写期间锁定引擎和云端词典、界面重绘保留组字、切页保留草稿与选区、清空可撤销、浮窗避让及焦点")
    }

    private static func checkHUDPosition(_ panel: NSRect) throws {
        let marked = NSRange(location: 101, length: "第一行\n下一行".utf16.count)
        try require(DictationHUD.anchorOffset(in: marked) == marked.length - 1 &&
                    DictationHUD.anchorOffset(in: NSRange(location: NSNotFound, length: 0)) == 0,
                    "浮窗没有跟随预编辑末尾")
        let display = NSRect(x: -1280, y: 32, width: 1280, height: 720)
        let caret = NSRect(x: -1160, y: 50, width: 1, height: 19)
        guard let origin = DictationHUD.origin(avoiding: caret, on: display, panel: panel, visible: false)
        else { throw VoiceError("浮窗在副屏没有找到可用位置") }
        let shown = NSRect(origin: origin, size: panel.size)
        try require(display.contains(shown) && !shown.intersects(caret), "浮窗挡住输入位置或超出副屏")
        let moved = caret.offsetBy(dx: 960, dy: 650)
        guard let next = DictationHUD.origin(avoiding: moved, on: display, panel: shown, visible: true)
        else { throw VoiceError("移动光标后浮窗意外隐藏") }
        let relocated = NSRect(origin: next, size: panel.size)
        try require(next != origin && display.contains(relocated) && !relocated.intersects(moved),
                    "浮窗没有避让新的光标位置")
        try require(DictationHUD.origin(avoiding: caret, on: display, panel: shown, visible: true) == origin,
                    "光标未接近浮窗时浮窗不应挪动")
        try require(DictationHUD.origin(avoiding: .zero, on: display, panel: shown, visible: true) == nil,
                    "缺少光标位置时浮窗未隐藏")
    }

    static func renderSettings(_ args: ArraySlice<String>) throws {
        guard args.count == 3 || args.count == 4, let page = SettingsPage(rawValue: args[args.startIndex]),
              let appearance = appearance(named: args[args.startIndex + 1]),
              args.count == 3 || args.last == "--compact" else {
            throw VoiceError("用法 --render-settings [trial|words|recognition|setup|statistics] [light|dark] 输出.png [--compact]")
        }
        let runtime = offlineRuntime()
        runtime.model.sourceStatus = "离屏预览"
        let size = args.count == 4 ? NSSize(width: 720, height: 530) : NSSize(width: 880, height: 620)
        let window = VoiceRuntime.makeSettingsWindow(
            SettingsView(model: runtime.model, runtime: runtime, initialPage: page), size: size
        )
        window.appearance = appearance
        try snapshot(window, to: args[args.startIndex + 2])
    }

    static func renderHUD(_ args: ArraySlice<String>) throws {
        guard args.count == 3, let appearance = appearance(named: args[args.startIndex + 1]) else {
            throw VoiceError("用法 --render-hud [starting|listening|finishing] [light|dark] 输出.png")
        }
        let runtime = offlineRuntime()
        let editor = NSTextView()
        let target = TextViewTarget(editor) { _ in true }
        let session = runtime.model.session
        let config = try Preferences().snapshot { throw VoiceError("离屏预览触及密钥") }
        let id = try session.begin(target: target, config: config)
        switch args.first {
        case "starting": break
        case "listening": session.listening(id)
        case "finishing":
            session.listening(id)
            session.stop(id)
        default: throw VoiceError("浮窗预览阶段应为 starting、listening 或 finishing")
        }
        let panel = DictationHUD.makePanel(model: runtime.model)
        panel.appearance = appearance
        try snapshot(panel, to: args[args.startIndex + 2])
    }

    private static func offlineRuntime(suite: String = "com.leozhou.shengmo.offline.\(UUID())") -> VoiceRuntime {
        _ = NSApplication.shared
        return VoiceRuntime(defaults: UserDefaults(suiteName: suite)!)
    }

    private static func appearance(named name: String) -> NSAppearance? {
        switch name {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil
        }
    }

    private static func layout(_ window: NSWindow) {
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: .now.addingTimeInterval(0.035))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    private static func snapshot(_ window: NSWindow, to path: String) throws {
        layout(window)
        guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { throw VoiceError("无法捕捉离屏窗口") }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw VoiceError("无法编码 PNG") }
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        print("已渲染 \(path) · \(bitmap.pixelsWide) × \(bitmap.pixelsHigh)")
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw VoiceError(message) }
    }
}
