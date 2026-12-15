import AppKit
import Combine
import InputMethodKit
import ShengmoCore
import SwiftUI

@MainActor
final class VoiceRuntime: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    static var current: VoiceRuntime?
    let model: VoiceAppModel
    private let defaults: UserDefaults
    private let navigation = SettingsNavigation()
    private var trialSession = false
    private var dictationHUD: NSPanel?
    private var hudPositionTimer: Timer?
    var showsDictationHUD: Bool { defaults.object(forKey: "showDictationHUD") as? Bool ?? true }

    init(model: VoiceAppModel? = nil, defaults: UserDefaults = .standard, keys: Hotkeys? = nil) {
        self.defaults = defaults
        self.model = model ?? VoiceAppModel(defaults: defaults)
        self.keys = keys ?? Hotkeys()
        super.init()
    }
    private var server: IMKServer?
    weak var activeController: VoiceInputController?
    weak var trialView: TrialTextView?
    private let keys: Hotkeys
    private var subscriptions = Set<AnyCancellable>()
    private var activationObserver: NSObjectProtocol?
    private var credentialWorkspace: NotificationCenter?
    private var credentialObservers: [NSObjectProtocol] = []
    private var inputSourceObservers: [NSObjectProtocol] = []
    private lazy var handoff = DictationHandoff(model: model) { [weak self] in self?.updateShortcutActivity() }
    private var statusItem: NSStatusItem?
    private var statusMenuItem: NSMenuItem?
    private var settings: NSWindow?
    private var recordingMonitor: Any?
    private var terminationPending = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        installEditMenu()
        model.usageSettled = { [weak self] in self?.finishTerminationIfReady() }
        if let connection = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String {
            _ = VoiceInputController.self
            server = IMKServer(name: connection, bundleIdentifier: applicationID)
        }
        refreshSource()
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = statusItem
        let menu = NSMenu()
        let summary = NSMenuItem(title: model.status, action: nil, keyEquivalent: "")
        menu.addItem(summary)
        statusMenuItem = summary
        menu.addItem(.separator())
        add("声墨设置…", action: #selector(showSettings), to: menu, key: ",")
        let jump = NSMenuItem(title: "打开页面", action: nil, keyEquivalent: "")
        jump.submenu = NSMenu()
        for page in SettingsPage.allCases {
            let item = NSMenuItem(title: page.title, action: #selector(openPage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = page.rawValue
            jump.submenu?.addItem(item)
        }
        menu.addItem(jump)
        menu.addItem(.separator())
        add("结束并定稿", action: #selector(stop), to: menu)
        add("取消听写", action: #selector(cancel), to: menu)
        menu.addItem(.separator())
        add("退出声墨", action: #selector(quit), to: menu, key: "q")
        statusItem.menu = menu

        _ = shortcutRegistration
        model.$phase.sink { [weak self] phase in
            guard let self else { return }
            handoff.phaseChanged(phase)
            if phase == .starting { trialSession = trialTarget() != nil }
            if phase == .idle { trialSession = false }
            updateHUD(phase)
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
                self?.handoff.focusChanged()
            }
        }
        startCredentialMonitoring(in: NSWorkspace.shared.notificationCenter)
        let center = DistributedNotificationCenter.default()
        for notification in [InputSource.selectionChanged, InputSource.enabledChanged] {
            inputSourceObservers.append(center.addObserver(forName: notification, object: nil, queue: .main) {
                [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handoff.sourceChanged()
                    if self?.settings?.isVisible == true { self?.refreshSource() }
                }
            })
        }
        if CommandLine.arguments.contains("--settings") { showSettings() }
    }

    @discardableResult
    func startCredentialMonitoring(in workspace: NotificationCenter) -> Task<Void, Never>? {
        guard credentialWorkspace == nil else { return nil }
        credentialWorkspace = workspace
        let events: [(Notification.Name, Notification.Name, VoiceAppModel.CredentialInterruption)] = [
            (NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification, .sleep),
            (NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification, .inactiveSession),
        ]
        for (suspend, resume, interruption) in events {
            credentialObservers.append(workspace.addObserver(forName: suspend, object: nil, queue: .main) {
                [weak self] _ in
                MainActor.assumeIsolated {
                    self?.model.suspendCredentialRestoration(for: interruption)
                    self?.handoff.cancel("系统会话已中断，本次听写已取消。")
                }
            })
            credentialObservers.append(workspace.addObserver(forName: resume, object: nil, queue: .main) {
                [weak self] _ in
                MainActor.assumeIsolated {
                    self?.model.resumeCredentialRestoration(after: interruption)
                }
            })
        }
        return model.startCredentialRestoration()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // macOS also sends a reopen event when selecting an already running input method.
        guard !handoff.isBusy, !InputSource.isSelected, !terminationPending else { return false }
        if !flag { showSettings() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.stopCredentialRestoration()
        if handoff.terminate(), !model.hasPendingUsage { return .terminateNow }
        terminationPending = true
        return .terminateLater
    }

    func applicationDidResignActive(_ notification: Notification) {
        cancelShortcutCapture()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stopCredentialRestoration()
        cancelShortcutCapture()
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        for observer in credentialObservers { credentialWorkspace?.removeObserver(observer) }
        for observer in inputSourceObservers { DistributedNotificationCenter.default().removeObserver(observer) }
    }

    func clientActivated(_ target: IMKTarget) { handoff.activated(target) }

    @discardableResult
    func clientInterrupted(_ target: IMKTarget, message: String) -> Bool {
        guard handoff.isBusy else { return false }
        if handoff.interruptPending(target, message: message) { return true }
        let wasActive = model.phase != .idle
        model.session.cancel(target: target, message: message)
        return wasActive && model.phase == .idle
    }

    func deactivate(_ controller: VoiceInputController?) {
        guard let controller, activeController === controller else { return }
        if let target = controller.target, !target.writing {
            _ = clientInterrupted(target, message: "输入位置已变，本次听写已取消。")
        }
        if activeController === controller { activeController = nil }
    }

    func windowWillClose(_ notification: Notification) {
        leaveSettingsPage(navigation.page)
    }

    func isSettingsWindow(_ window: NSWindow) -> Bool { settings === window }

    func windowDidResignKey(_ notification: Notification) {
        cancelShortcutCapture()
    }

    private func trialTarget() -> TextTarget? {
        guard navigation.page == .trial, NSApp.isActive, let trialView, trialView.window?.isKeyWindow == true,
              trialView.window?.firstResponder === trialView else { return nil }
        return TextViewTarget(trialView) { view in
            NSApp.isActive && view.window?.isKeyWindow == true && view.window?.firstResponder === view
        }
    }

    private func currentTarget() -> TextTarget? {
        if let target = trialTarget() { return target }
        if let target = activeController?.target, target.isCurrent { return target }
        return nil
    }

    @objc func showSettings() { presentSettings(navigation.page) }

    @objc private func openPage(_ item: NSMenuItem) {
        guard let rawValue = item.representedObject as? String,
              let page = SettingsPage(rawValue: rawValue) else { return }
        presentSettings(page)
    }

    private func presentSettings(_ page: SettingsPage) {
        if !trialSession { cancel() }
        if navigation.page != page {
            leaveSettingsPage(navigation.page)
            navigation.page = page
        }
        if settings == nil {
            let window = Self.makeSettingsWindow(
                SettingsView(model: model, runtime: self, navigation: navigation)
            )
            window.delegate = self
            window.center()
            settings = window
        }
        refreshSource()
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }

    static func makeSettingsWindow(_ root: SettingsView, size: NSSize = NSSize(width: 880, height: 620)) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "声墨设置"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.contentMinSize = NSSize(width: 720, height: 530)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        window.contentView = host
        return window
    }

    func cancelTrial() {
        if trialSession { cancel() }
    }

    func leaveSettingsPage(_ page: SettingsPage) {
        if page == .trial {
            cancelTrial()
            if let trialView, trialView.window?.firstResponder === trialView {
                trialView.window?.makeFirstResponder(nil)
            }
        }
        cancelShortcutCapture()
    }

    func setDictationHUD(_ enabled: Bool) {
        defaults.set(enabled, forKey: "showDictationHUD")
        updateHUD(model.phase)
    }

    private func updateHUD(_ phase: DictationSession.Phase) {
        guard phase != .idle, !trialSession, showsDictationHUD else {
            hudPositionTimer?.invalidate()
            hudPositionTimer = nil
            dictationHUD?.orderOut(nil)
            return
        }
        scheduleHUDPositionUpdates()
    }

    private func scheduleHUDPositionUpdates() {
        guard hudPositionTimer == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.positionHUD() }
        }
        timer.fireDate = .now
        hudPositionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func positionHUD() {
        guard let controller = activeController, let target = controller.target, target.isCurrent,
              let client = controller.client() else {
            dictationHUD?.orderOut(nil)
            return
        }
        let offset = DictationHUD.anchorOffset(in: target.marked)
        var caret = NSRect.zero
        _ = client.attributes(forCharacterIndex: offset, lineHeightRectangle: &caret)
        let point = NSPoint(x: caret.midX, y: caret.midY)
        guard point.x.isFinite, point.y.isFinite, controller.target === target,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }),
              hudPositionTimer != nil, model.session.phase != .idle else {
            dictationHUD?.orderOut(nil)
            return
        }
        let panel = dictationHUD ?? DictationHUD.makePanel(model: model)
        dictationHUD = panel
        guard let origin = DictationHUD.origin(avoiding: caret, on: screen.visibleFrame,
                                                panel: panel.frame, visible: panel.isVisible) else {
            panel.orderOut(nil)
            return
        }
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func installEditMenu() {
        let main = NSMenu()
        let app = NSMenuItem(title: "声墨", action: nil, keyEquivalent: "")
        let appMenu = NSMenu(title: "声墨")
        add("退出声墨", action: #selector(quit), to: appMenu, key: "q")
        app.submenu = appMenu
        main.addItem(app)
        let item = NSMenuItem(title: "编辑", action: nil, keyEquivalent: "")
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        item.submenu = edit
        main.addItem(item)
        NSApp.mainMenu = main
    }

    func trialToggle() {
        guard !terminationPending, !handoff.isBusy || trialSession else { return }
        handoff.shortcut(.toggle, pressed: true, allowBorrow: false) { [self] in
            guard let trialView, let window = trialView.window, window.isKeyWindow,
                  window.makeFirstResponder(trialView) else { return nil }
            return trialTarget()
        }
    }

    @discardableResult
    func updateCredential(_ action: CredentialAction, for service: CredentialService) -> Bool {
        model.updateCredential(action, for: service) {
            guard !handoff.isBusy, !terminationPending else {
                throw VoiceError("请等待听写结束并切回日常键盘，再操作钥匙串。")
            }
            guard let current = InputSource.current, current.id != applicationID else {
                throw VoiceError("请先从系统输入菜单切到日常键盘，再操作钥匙串。")
            }
        } != nil
    }

    private lazy var shortcutRegistration: Void = {
        keys.didPress = { [weak self] action, pressed in
            guard let self, !terminationPending else { return }
            switch action {
            case .dictation(let mode, let shortcut):
                if model.shortcutCapture != nil {
                    receiveShortcutInput(pressed ? .down(shortcut, isRepeat: false) : .up(shortcut.code))
                } else {
                    handoff.shortcut(mode, pressed: pressed, directTarget: currentTarget)
                }
            case .escape:
                if pressed {
                    if model.shortcutCapture != nil { cancelShortcutCapture() }
                    else { cancel() }
                }
            }
        }
        model.shortcutStatus = keys.load(model.preferences)
    }()

    func captureShortcut(for mode: VoiceAppModel.Mode) {
        _ = shortcutRegistration
        cancelShortcutCapture()
        cancel()
        let capture = ShortcutCapture(mode: mode, previousStatus: model.shortcutStatus)
        model.shortcutCapture = capture
        model.shortcutStatus = capture.message
        recordingMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .keyUp]) { [weak self] event in
            guard let self, let input = ShortcutInput(event: event) else { return event }
            if let settings, let window = event.window, window !== settings {
                cancelShortcutCapture()
                return event
            }
            receiveShortcutInput(input)
            return nil
        }
        if recordingMonitor == nil {
            finishShortcutCapture(status: "无法开始快捷键录制。请重新打开设置后重试。")
        }
    }

    func receiveShortcutInput(_ input: ShortcutInput) {
        guard var capture = model.shortcutCapture else { return }
        switch capture.receive(input) {
        case .ignored:
            return
        case .cancel:
            cancelShortcutCapture()
            return
        case .submit(let shortcut):
            var preferences = model.preferences
            if capture.mode == .hold { preferences.hold = shortcut }
            else { preferences.toggle = shortcut }
            if let issue = keys.replace(preferences, requiring: capture.mode) {
                capture.retry(issue)
            } else {
                model.preferences = preferences
                let status = "已保存\(capture.mode.shortcutTitle)快捷键 \(shortcut.label)。"
                finishShortcutCapture(status: [status, keys.unavailableStatus(preferences)].compactMap { $0 }.joined(separator: " "))
                return
            }
        case .update:
            break
        }
        model.shortcutCapture = capture
        model.shortcutStatus = capture.message
    }

    func resetShortcuts() {
        _ = shortcutRegistration
        cancelShortcutCapture()
        let defaults = Preferences()
        var preferences = model.preferences
        preferences.hold = defaults.hold
        preferences.toggle = defaults.toggle
        if let issue = keys.replace(preferences) {
            model.shortcutStatus = "无法恢复默认快捷键。\(issue) 已保留当前快捷键。"
        } else {
            model.preferences = preferences
            model.shortcutStatus = "已恢复默认快捷键。"
        }
    }

    func cancelShortcutCapture() {
        guard let capture = model.shortcutCapture else { return }
        finishShortcutCapture(status: capture.previousStatus)
    }

    private func finishShortcutCapture(status: String) {
        if let recordingMonitor {
            NSEvent.removeMonitor(recordingMonitor)
            self.recordingMonitor = nil
        }
        model.shortcutCapture = nil
        model.shortcutStatus = status
    }

    func refreshSource() {
        model.sourceStatus = server == nil ? "输入法服务启动失败。请退出声墨后重新打开。" : InputSource.status()
    }

    private func updateShortcutActivity() {
        if !keys.watchEscape(handoff.isBusy) {
            model.shortcutStatus = "Esc 已被占用。请从声墨菜单取消听写。"
        }
        paintStatus(model.phase)
        finishTerminationIfReady()
    }

    private func finishTerminationIfReady() {
        if terminationPending, !handoff.isBusy, !model.hasPendingUsage {
            terminationPending = false
            NSApp.reply(toApplicationShouldTerminate: true)
        }
    }

    @objc func stop() { handoff.stop() }
    @objc func cancel() { handoff.cancel() }
    @objc private func quit() { NSApp.terminate(nil) }

    private func add(_ title: String, action: Selector, to menu: NSMenu, key: String = "") {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(stop): return model.phase == .listening
        case #selector(cancel): return handoff.isBusy
        default: return true
        }
    }

    private func paintStatus(_ phase: DictationSession.Phase) {
        let icon = phase == .idle && handoff.isBusy ? "ellipsis.circle" : phase.symbol
        statusItem?.button?.image = NSImage(systemSymbolName: icon, accessibilityDescription: "声墨")
        statusItem?.button?.contentTintColor = phase == .listening ? .systemRed : nil
    }
}
