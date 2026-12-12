import AppKit
import ShimoCore

@MainActor
final class DictationHandoff {
    private struct Focus: Equatable {
        let pid: pid_t
        let window: CGWindowID?

        init?() {
            guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
            let pid = app.processIdentifier
            self.pid = pid
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
            window = windows?.first {
                ($0[kCGWindowOwnerPID as String] as? pid_t) == pid
                    && ($0[kCGWindowLayer as String] as? Int) == 0
            }?[kCGWindowNumber as String] as? CGWindowID
        }
    }

    private struct Borrow {
        let source: InputSource.Source
        let focus: Focus
        weak var candidate: IMKTarget?
    }

    private let model: VoiceAppModel
    private let activityChanged: () -> Void
    private var state = InputHandoff()
    private var borrow: Borrow?
    private var deadline: Task<Void, Never>?
    private var mouseMonitor: Any?
    private static let activationTimeout: UInt64 = 750_000_000

    init(model: VoiceAppModel, activityChanged: @escaping () -> Void) {
        self.model = model
        self.activityChanged = activityChanged
        model.didEnd = { [weak self] id in self?.ended(id) }
    }

    var isBusy: Bool { state.operation != nil }

    func shortcut(_ mode: InputHandoff.Mode, pressed: Bool, allowBorrow: Bool = true, directTarget: () -> TextTarget?) {
        if let operation = state.operation {
            if state.stops(mode, pressed: pressed) {
                if case .waiting = state.phase {
                    cancel("已在听写开始前结束，请等菜单栏麦克风亮起后再说话。")
                } else {
                    stop(operation.id)
                }
            }
            return
        }
        guard pressed else { return }
        do {
            try model.checkReadiness()
            if let target = directTarget() {
                let operation = InputHandoff.Operation(mode: mode)
                state.start(operation)
                activityChanged()
                begin(operation.id, target: target)
                return
            }
            guard allowBorrow else { throw VoiceError("请先点进试用输入框。") }
            guard let original = InputSource.current, let focus = Focus(), focus.window != nil else {
                throw VoiceError("无法确认当前键盘或输入窗口。请将光标放进输入框后重试。")
            }
            guard original.id != applicationID else {
                throw VoiceError("声墨尚未连接当前输入框。请重新点进输入框后重试。")
            }
            let source = try InputSource.ready()
            let operation = InputHandoff.Operation(mode: mode, originalID: original.id)
            borrow = Borrow(source: original, focus: focus)
            state.start(operation)
            activityChanged()
            model.status = "正在连接输入框…"

            // Mouse monitoring is only active during the switch, before IMK owns a client.
            mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
                [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, case .waiting(let current) = self.state.phase, current.id == operation.id else { return }
                    self.cancel("输入位置已变，本次听写已取消。")
                }
            }
            do {
                try InputSource.select(source, replacing: original)
                sourceChanged()
            } catch {
                ended(operation.id, canRestore: false)
                throw error
            }
            if case .waiting(let pending) = state.phase, pending.id == operation.id {
                deadline = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: Self.activationTimeout)
                    guard !Task.isCancelled, let self,
                          case .waiting(let current) = state.phase, current.id == operation.id else { return }
                    cancel("未能连接当前输入框。请重新点进输入框后重试。")
                    NSSound.beep()
                }
            }
        } catch {
            model.status = error.localizedDescription
            NSSound.beep()
        }
    }

    func activated(_ target: IMKTarget) {
        guard case .waiting(let operation) = state.phase, target.pid == borrow?.focus.pid else { return }
        borrow?.candidate = target
        DispatchQueue.main.async { [weak self] in self?.activateIfReady(operation.id) }
    }

    func interruptPending(_ target: IMKTarget, message: String) -> Bool {
        guard case .waiting = state.phase, borrow?.candidate === target else { return false }
        cancel(message)
        return true
    }

    private func activateIfReady(_ id: UUID) {
        guard case .waiting(let operation) = state.phase, operation.id == id,
              let borrow, let target = borrow.candidate, target.isCurrent else { return }
        guard Focus() == borrow.focus else {
            cancel("输入窗口已变，本次听写已取消。")
            return
        }
        if state.activate(id, selection: selection(for: operation), matchingClient: true) {
            clearWait()
            begin(id, target: target)
        }
    }

    private func begin(_ id: UUID, target: TextTarget) {
        do {
            try model.begin(target: target, id: id) {
                guard case .recording(let current) = state.phase, current.id == id else { return false }
                return target.isCurrent
            }
        } catch {
            guard state.operation?.id == id else { return }
            model.status = error.localizedDescription
            ended(id)
            NSSound.beep()
        }
    }

    func stop() {
        if let id = state.operation?.id { stop(id) }
    }

    private func stop(_ id: UUID) {
        if case .waiting = state.phase {
            cancel("已在听写开始前结束。")
        } else if case .recording = state.phase {
            if model.session.phase == .idle {
                model.status = "听写尚未开始。"
                ended(id)
            } else {
                state.finish(id)
                model.stop()
            }
        }
    }

    func cancel(_ message: String = "听写已取消。") {
        guard let operation = state.operation else { return }
        switch state.phase {
        case .waiting:
            model.status = message
            ended(operation.id)
        case .recording, .finishing:
            if model.session.phase == .idle {
                model.status = message
                ended(operation.id)
            } else {
                model.session.cancel(message: message)
            }
        default: break
        }
    }

    func phaseChanged(_ phase: DictationSession.Phase) {
        if phase == .finishing, let id = state.operation?.id { state.finish(id) }
    }

    func focusChanged() {
        if case .waiting = state.phase, NSWorkspace.shared.frontmostApplication?.processIdentifier != borrow?.focus.pid {
            cancel("输入窗口已变，本次听写已取消。")
        } else {
            model.validateFocus()
        }
    }

    func sourceChanged() {
        guard let operation = state.operation, operation.originalID != nil else { return }
        let selected = selection(for: operation)
        if state.sourceChanged(selected, id: operation.id) {
            cancel("已切换输入源，本次听写已取消。")
        } else if case .returning = state.phase {
            resolveReturn(operation.id, selection: selected)
        } else if selected == .shimo {
            DispatchQueue.main.async { [weak self] in self?.activateIfReady(operation.id) }
        }
    }

    func terminate() -> Bool {
        cancel()
        if let id = state.operation?.id { resolveReturn(id) }
        return !isBusy
    }

    private func selection(for operation: InputHandoff.Operation) -> InputHandoff.Selection {
        guard let selected = InputSource.current?.id else { return .unknown }
        if selected == applicationID { return .shimo }
        return selected == operation.originalID ? .original : .other
    }

    private func ended(_ id: UUID, canRestore: Bool = true) {
        guard state.end(id, canRestore: canRestore) else { return }
        clearWait()
        guard case .returning = state.phase else {
            borrow = nil
            activityChanged()
            return
        }
        // IMK may report deactivation before TIS reflects the new selection.
        DispatchQueue.main.async { [weak self] in self?.resolveReturn(id) }
        deadline = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.activationTimeout)
            if !Task.isCancelled { self?.resolveReturn(id, expired: true) }
        }
    }

    private func resolveReturn(_ id: UUID, selection: InputHandoff.Selection? = nil, expired: Bool = false) {
        guard let operation = state.operation, operation.id == id, let borrow else { return }
        let result = state.resolveReturn(id, selection: selection ?? self.selection(for: operation), expired: expired)
        guard result == .returnSource || result == .completed else { return }
        clearWait()
        self.borrow = nil
        if result == .returnSource {
            do { try InputSource.restore(borrow.source) }
            catch {
                model.status = error.localizedDescription
                NSSound.beep()
            }
            state.completeRestore(id)
        }
        activityChanged()
    }

    private func clearWait() {
        deadline?.cancel()
        deadline = nil
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
    }
}
