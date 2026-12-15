import AppKit
import AVFoundation
import ShengmoCore
import Speech

@MainActor
final class VoiceAppModel: ObservableObject {
    private let defaults: UserDefaults
    private let credentialStore: CredentialStore
    private let checkPermissions: (Provider) throws -> Void
    private var unlockedKeys: [CredentialService: String] = [:]
    @Published private var credentialMessages: [CredentialService: String] = [:]
    @Published private var credentialOperation: CredentialOperation?
    private static let unlockHint = "请在「识别引擎」点「授权使用已存密钥」，或保存 API Key。"
    private static let pendingHint = "请先完成「识别引擎」中的钥匙串操作，再开始听写。"

    private struct CredentialOperation {
        let service: CredentialService
        var expired = false
    }

    var credentialBusy: Bool { credentialOperation != nil }

    var needsCredential: Bool {
        guard let service = CredentialService(preferences.provider) else { return false }
        return unlockedKeys[service] == nil
    }

    private func clearCredentialHint() {
        if status == Self.unlockHint || status == Self.pendingHint { status = "就绪" }
    }

    @Published var preferences: Preferences {
        didSet {
            if let saved = try? JSONEncoder().encode(preferences) { defaults.set(saved, forKey: "preferences") }
        }
    }
    @Published private(set) var usage: UsageLedger
    @Published private(set) var phase = DictationSession.Phase.idle
    @Published var status = "就绪"
    @Published private(set) var audioLevel = 0.0
    private var listeningSince: TimeInterval?
    private var listeningEnded: TimeInterval?

    var voiceDuration: TimeInterval {
        guard let listeningSince else { return 0 }
        return (listeningEnded ?? ProcessInfo.processInfo.systemUptime) - listeningSince
    }
    @Published var shortcutCapture: ShortcutCapture?
    @Published var shortcutStatus = ""
    @Published var sourceStatus = ""

    let session = DictationSession()
    var didEnd: ((UUID) -> Void)?
    var usageSettled: (() -> Void)?
    private var pendingUsage = Set<UUID>()
    var hasPendingUsage: Bool { !pendingUsage.isEmpty }
    private var job: Job?

    private struct Job {
        let id: UUID
        let inbox: PCMBuffer
        let rate: UsageRate
        var microphone: Microphone?
        var driver: RecognitionDriver?
        var setup: Task<Void, Never>?
        var watchdog: Timer?
        var deadline: TimeInterval
    }

    typealias Mode = InputHandoff.Mode

    init(defaults: UserDefaults = .standard, credentialStore: CredentialStore = .system,
         checkPermissions: ((Provider) throws -> Void)? = nil) {
        self.defaults = defaults
        self.credentialStore = credentialStore
        self.checkPermissions = checkPermissions ?? Self.checkSystemPermissions
        preferences = defaults.data(forKey: "preferences")
            .flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
        usage = UsageLedger(saved: defaults.data(forKey: "usage"), legacy: defaults.data(forKey: "summary"))
        session.onStatus = { [weak self] phase, status in
            guard let self else { return }
            if phase != .listening { audioLevel = 0 }
            switch phase {
            case .idle, .starting:
                listeningSince = nil
                listeningEnded = nil
            case .listening:
                listeningSince = ProcessInfo.processInfo.systemUptime
            case .finishing:
                listeningEnded = ProcessInfo.processInfo.systemUptime
            }
            self.phase = phase
            self.status = status
        }
        session.onEnd = { [weak self] id, provider, committed, first, tail in
            self?.end(id: id, provider: provider, committed: committed, first: first, tail: tail)
        }
    }

    func selectProvider(_ provider: Provider) {
        guard phase == .idle, preferences.provider != provider else { return }
        preferences.provider = provider
        clearCredentialHint()
    }

    func setCloudDictionarySharing(_ enabled: Bool) {
        guard phase == .idle, preferences.sendDictionaryToCloud != enabled else { return }
        preferences.sendDictionaryToCloud = enabled
    }

    func credentialStatus(for service: CredentialService) -> String {
        if credentialOperation?.service == service { return "正在等待钥匙串操作完成…" }
        if credentialOperation != nil { return "请先完成另一项钥匙串操作。" }
        if let message = credentialMessages[service] { return message }
        return unlockedKeys[service] == nil ? "未解锁。可授权使用已存密钥。" : "已解锁，本次运行可使用。"
    }

    @discardableResult
    func updateCredential(_ action: CredentialAction, for service: CredentialService,
                          checkSettingsAccess: () throws -> Void) -> Task<Void, Never>? {
        guard credentialOperation == nil else { return nil }
        do {
            guard CredentialService(preferences.provider) == service else {
                throw VoiceError("识别引擎已切换，请重新选择要操作的服务。")
            }
            guard phase == .idle else { throw VoiceError("请在听写结束后操作钥匙串。") }
            try checkSettingsAccess()
        } catch {
            let ready = unlockedKeys[service] == nil ? "" : "已解锁。"
            credentialMessages[service] = ready + error.localizedDescription
            return nil
        }
        unlockedKeys[service] = nil
        credentialOperation = CredentialOperation(service: service)
        credentialMessages[service] = nil
        return Task { [weak self, credentialStore] in
            let result: Result<CredentialResult, Error>
            if self?.credentialOperation?.expired == false {
                result = await credentialStore.run(action, for: service)
            } else {
                result = .failure(CancellationError())
            }
            self?.finishCredentialOperation(result, action: action, for: service)
        }
    }

    func lockCredentials() {
        unlockedKeys.removeAll()
        credentialOperation?.expired = true
        credentialMessages.removeAll()
    }

    private func finishCredentialOperation(_ result: Result<CredentialResult, Error>,
                                           action: CredentialAction, for service: CredentialService) {
        guard let operation = credentialOperation, operation.service == service else { return }
        credentialOperation = nil
        clearCredentialHint()
        if operation.expired {
            switch (action, result) {
            case (.save, .success(.available)):
                credentialMessages[service] = "密钥已保存。会话已中断，请重新授权。"
            case (.remove, .success(.removed)):
                credentialMessages[service] = "已删除密钥。"
            case (.unlock, _):
                credentialMessages[service] = "会话已中断。请重新授权使用密钥。"
            default:
                credentialMessages[service] = "会话已中断，无法确认更改。请重新检查钥匙串。"
            }
            return
        }
        switch result {
        case .success(.available(let key)) where !key.isEmpty:
            unlockedKeys[service] = key
            credentialMessages[service] = nil
        case .success(.available), .success(.missing):
            credentialMessages[service] = "钥匙串中没有可用密钥。可在下方保存 API Key。"
        case .success(.removed):
            credentialMessages[service] = "已删除密钥。"
        case .failure(let error):
            credentialMessages[service] = error.localizedDescription
        }
    }

    func checkReadiness() throws {
        guard !credentialBusy else { throw VoiceError(Self.pendingHint) }
        guard !needsCredential else { throw VoiceError(Self.unlockHint) }
        try checkPermissions(preferences.provider)
    }

    private static func checkSystemPermissions(_ provider: Provider) throws {
        guard !isSecureEventInputEnabled() else {
            throw VoiceError("系统正在使用安全键盘输入，听写不可用。")
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw VoiceError("请先在声墨设置「快捷键与权限 → 权限」授权麦克风。")
        }
        guard provider != .apple || SFSpeechRecognizer.authorizationStatus() == .authorized else {
            throw VoiceError("请先在声墨设置「快捷键与权限 → 权限」授权语音识别。")
        }
    }

    func begin(target: TextTarget, id: UUID, canBegin: () -> Bool) throws {
        try checkReadiness()
        let key = CredentialService(preferences.provider).flatMap { unlockedKeys[$0] }
        let config = try preferences.snapshot { key }
        guard canBegin() else { throw VoiceError("输入位置已变，本次听写已取消。") }
        _ = try session.begin(target: target, config: config, id: id)
        guard canBegin() else {
            session.cancel(target: target, message: "输入位置已变，本次听写已取消。")
            throw VoiceError("输入位置已变，本次听写已取消。")
        }
        job = Job(id: id, inbox: PCMBuffer(), rate: UsageRate(backend: config.backend, region: preferences.region),
                  deadline: ProcessInfo.processInfo.systemUptime + 90)
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(id) }
        }
        job?.watchdog = timer
        RunLoop.main.add(timer, forMode: .common)
        job?.setup = Task { [weak self] in self?.start(id: id, config: config) }
    }

    private func start(id: UUID, config: RecognitionConfiguration) {
        guard job?.id == id, session.checkTarget(id) else { return }
        do {
            guard !isSecureEventInputEnabled() else {
                throw VoiceError("系统正在使用安全键盘输入，听写不可用。")
            }
            guard let inbox = job?.inbox else { return }
            let emit: (RecognitionEvent) -> Void = { [weak self] event in self?.session.receive(event, id: id) }
            let driver: RecognitionDriver
            switch config.backend {
            case .apple(let language):
                driver = try AppleDriver(language: language, hotwords: config.hotwords, inbox: inbox, emit: emit)
            default:
                driver = try CloudDriver(config: config, id: id, inbox: inbox, emit: emit)
            }
            let microphone = Microphone(inbox: inbox)
            job?.microphone = microphone
            job?.driver = driver
            try microphone.start()
            try driver.start()
            job?.deadline = ProcessInfo.processInfo.systemUptime + Double(config.backend.provider.maximumListenSeconds)
            session.listening(id)
        } catch {
            session.receive(.failed(error.localizedDescription), id: id)
        }
    }

    func stop() {
        guard let job, phase != .finishing else { return }
        guard let microphone = job.microphone else {
            session.cancel(message: "听写尚未开始，请稍等麦克风图标亮起再松开。")
            return
        }
        session.stop(job.id)
        guard self.job?.id == job.id else { return }
        microphone.stop()
        if job.inbox.status.received < 3_200 {
            session.cancel(message: "录音太短，请按住快捷键再说话。")
        } else {
            self.job?.deadline = ProcessInfo.processInfo.systemUptime + 12
        }
    }

    private func tick(_ id: UUID) {
        guard let job, job.id == id, session.checkTarget(id) else { return }
        if phase == .listening {
            let level = job.microphone?.level ?? 0
            if abs(level - audioLevel) >= 0.02 || (level == 0 && audioLevel > 0) { audioLevel = level }
        }
        if isSecureEventInputEnabled() {
            session.cancel(message: "已进入安全键盘输入，本次听写已取消。")
        } else if job.inbox.status.captureFailed || job.inbox.status.overflowed {
            session.receive(.failed("音频处理失败或积压，本次听写已取消。"), id: id)
        } else if phase == .listening, job.microphone?.isRunning == false {
            session.receive(.failed("麦克风连接已中断，请检查输入设备后重试。"), id: id)
        } else if ProcessInfo.processInfo.systemUptime >= job.deadline {
            if phase == .listening {
                stop()
            } else {
                session.receive(.failed("听写超时，请重试。"), id: id)
            }
        }
    }

    private func end(id: UUID, provider: Provider, committed: Bool, first: Double?, tail: Double?) {
        guard let done = job, done.id == id else { return }
        job = nil
        done.watchdog?.invalidate()
        done.setup?.cancel()
        done.driver?.cancel()
        done.microphone?.stop()
        let finished = Date()
        let timeZone = TimeZone.current
        let captured = done.inbox.status.received
        let rate = done.rate
        let record = { [weak self] (sent: Int, tokens: QwenTokenUsage) in
            guard let self else { return }
            let sample = DictationUsage(provider: provider, finishedAt: finished, committed: committed,
                                        capturedPCMBytes: captured, sentPCMBytes: sent,
                                        firstLatency: first, tailLatency: tail, tokens: tokens, rate: rate)
            self.usage.record(sample, timeZone: timeZone)
            if let data = try? JSONEncoder().encode(self.usage) { self.defaults.set(data, forKey: "usage") }
        }
        if let cloud = done.driver as? CloudDriver {
            let tokens = cloud.tokenUsage
            pendingUsage.insert(id)
            Task {
                record(await cloud.settledPCMBytes(), tokens)
                pendingUsage.remove(id)
                if pendingUsage.isEmpty { usageSettled?() }
            }
        } else {
            record(0, QwenTokenUsage())
        }
        didEnd?(id)
    }

    func validateFocus() {
        if let job { session.checkTarget(job.id) }
    }
}
