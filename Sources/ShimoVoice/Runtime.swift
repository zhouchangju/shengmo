import AppKit
import AVFoundation
import Combine
import InputMethodKit
import ShimoCore
import Speech
import SwiftUI

@MainActor
final class VoiceRuntime: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static var current: VoiceRuntime?
    let model = VoiceAppModel()
    private var server: IMKServer?
    weak var activeController: VoiceInputController?
    weak var trialView: NSTextView?
    private let keys = Hotkeys()
    private var subscriptions = Set<AnyCancellable>()
    private var activationObserver: NSObjectProtocol?
    private var statusItem: NSStatusItem?
    private var statusMenuItem: NSMenuItem?
    private var settings: NSWindow?
    private var recordingMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let connection = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String {
            _ = VoiceInputController.self
            server = IMKServer(name: connection, bundleIdentifier: applicationID)
            if server == nil { model.sourceStatus = "输入法服务启动失败。请退出声墨后重新打开。"}
        }
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = statusItem
        let menu = NSMenu()
        let summary = NSMenuItem(title: model.status, action: nil, keyEquivalent: "")
        menu.addItem(summary)
        statusMenuItem = summary
        menu.addItem(.separator())
        add("声墨设置…", action: #selector(showSettings), to: menu, key: ",")
        add("结束并定稿", action: #selector(stop), to: menu)
        add("取消听写", action: #selector(cancel), to: menu)
        menu.addItem(.separator())
        add("退出声墨", action: #selector(quit), to: menu, key: "q")
        statusItem.menu = menu

        keys.didPress = { [weak self] id, pressed in
            guard let self else { return }
            switch id {
            case 1: model.shortcut(.hold, pressed: pressed, target: currentTarget())
            case 2: model.shortcut(.toggle, pressed: pressed, target: currentTarget())
            case 3: if pressed { cancel() }
            default: break
            }
        }
        model.$preferences.map { [$0.hold, $0.toggle] }.removeDuplicates().sink { [weak self] shortcuts in
            guard let self, recordingMonitor == nil else { return }
            var prefs = Preferences()
            prefs.hold = shortcuts[0]
            prefs.toggle = shortcuts[1]
            model.shortcutStatus = keys.configure(prefs)
        }.store(in: &subscriptions)
        model.$phase.sink { [weak self] phase in
            guard let self else { return }
            if !keys.watchEscape(phase != .idle) {
                model.shortcutStatus = "Esc 已被占用。请从声墨菜单取消听写。"
            }
            paintStatus(phase)
        }.store(in: &subscriptions)
        model.$status.sink { [weak self] status in
            self?.statusMenuItem?.title = status
            self?.statusItem?.button?.toolTip = "声墨 · \(status)"
        }.store(in: &subscriptions)
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.model.validateFocus()
            }
        }
        if CommandLine.arguments.contains("--settings") { showSettings() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showSettings() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.session.cancel()
        if Bundle.main.object(forInfoDictionaryKey: "InputMethodType") as? String == "palette",
           let server, !server.paletteWillTerminate() { return .terminateCancel }
        return .terminateNow
    }

    func deactivate(_ controller: VoiceInputController?) {
        guard let controller else { return }
        if let target = controller.target, !target.writing { model.session.cancel(target: target) }
        if activeController === controller { activeController = nil }
    }

    func windowWillClose(_ notification: Notification) {
        if recordingMonitor != nil { stopShortcutCapture() }
    }

    func isSettingsWindow(_ window: NSWindow) -> Bool { settings === window }

    func windowDidResignKey(_ notification: Notification) {
        if recordingMonitor != nil { stopShortcutCapture() }
    }

    private func currentTarget() -> TextTarget? {
        if NSApp.isActive, let trialView, trialView.window?.firstResponder === trialView {
            return TextViewTarget(trialView) { view in
                NSApp.isActive && view.window?.isKeyWindow == true && view.window?.firstResponder === view
            }
        }
        if let target = activeController?.target, target.isCurrent { return target }
        return nil
    }

    @objc func showSettings() {
        model.session.cancel()
        if settings == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 640),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "声墨设置"
            window.minSize = NSSize(width: 700, height: 565)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(model: model, runtime: self))
            window.delegate = self
            window.center()
            settings = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }

    func trialToggle() {
        if model.phase == .idle {
            guard let trialView else { return }
            trialView.window?.makeFirstResponder(trialView)
        }
        model.shortcut(.toggle, pressed: true, target: currentTarget())
    }

    func captureShortcut(for mode: VoiceAppModel.Mode) {
        stopShortcutCapture()
        model.session.cancel()
        keys.clear()
        model.shortcutStatus = "请按下新组合。至少包含 ⌘、⌃、⌥ 中的一项。Esc 取消。"
        recordingMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 {
                stopShortcutCapture()
                return nil
            }
            guard let shortcut = Hotkey(event: event) else { return nil }
            let other = mode == .hold ? model.preferences.toggle : model.preferences.hold
            guard shortcut != other else {
                model.shortcutStatus = "与另一项快捷键重复，请按其他组合。Esc 取消。"
                return nil
            }
            if mode == .hold { model.preferences.hold = shortcut }
            else { model.preferences.toggle = shortcut }
            stopShortcutCapture()
            return nil
        }
    }

    func resetShortcuts() {
        if recordingMonitor != nil { stopShortcutCapture() }
        let defaults = Preferences()
        var preferences = model.preferences
        preferences.hold = defaults.hold
        preferences.toggle = defaults.toggle
        model.preferences = preferences
    }

    private func stopShortcutCapture() {
        if let recordingMonitor {
            NSEvent.removeMonitor(recordingMonitor)
            self.recordingMonitor = nil
            model.shortcutStatus = keys.configure(model.preferences)
        }
    }

    func enableSource() {
        do { model.sourceStatus = try InputSource.enable() }
        catch { model.sourceStatus = error.localizedDescription }
    }

    @objc func stop() { model.stop() }
    @objc func cancel() { model.session.cancel() }
    @objc private func quit() { NSApp.terminate(nil) }

    private func add(_ title: String, action: Selector, to menu: NSMenu, key: String = "") {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
    }

    private func paintStatus(_ phase: DictationSession.Phase) {
        let icon: String
        switch phase {
        case .idle: icon = "waveform"
        case .starting, .finishing: icon = "ellipsis.circle"
        case .listening: icon = "mic.fill"
        }
        statusItem?.button?.image = NSImage(systemSymbolName: icon, accessibilityDescription: "声墨")
        statusItem?.button?.contentTintColor = phase == .listening ? .systemRed : nil
    }
}
