import AppKit
import AVFoundation
import LocalAuthentication
import Security
import ShengmoCore
import Speech

enum Secrets {
    private static func account(_ provider: Provider) -> Provider { provider == .fun ? .qwen : provider }

    private static func query(_ provider: Provider) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: applicationID,
         kSecAttrAccount as String: provider.rawValue]
    }

    static func read(_ provider: Provider) throws -> String? {
        let shared = try readAccount(account(provider))
        if provider == .qwen || provider == .fun { return try shared ?? readAccount(.fun) }
        return shared
    }

    static func accessStatus(_ provider: Provider) -> String {
        let context = LAContext()
        context.interactionNotAllowed = true
        do {
            guard let key = try readAccount(account(provider), context: context) else { return "未保存" }
            return key.isEmpty ? "内容为空" : "可读取"
        } catch {
            return "无法无交互读取，请在应用中检查授权"
        }
    }

    private static func readAccount(_ provider: Provider, context: LAContext? = nil) throws -> String? {
        var attributes = query(provider)
        if let context { attributes[kSecUseAuthenticationContext as String] = context }
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data,
              let value = String(data: bytes, encoding: .utf8) else {
            throw VoiceError("无法读取钥匙串（\(status)）。请在设置中重新保存密钥。")
        }
        return value
    }

    static func write(_ provider: Provider, key: String) throws {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count < 2048, !value.contains(where: \.isWhitespace) else {
            throw VoiceError("请输入有效的 API Key。")
        }
        var attributes = query(account(provider))
        let update = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(attributes as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            attributes.merge(update) { _, new in new }
            status = SecItemAdd(attributes as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw VoiceError("钥匙串保存失败（\(status)）。") }
        guard try readAccount(account(provider)) == value else {
            throw VoiceError("未能确认钥匙串中的密钥。请先保留原密钥。")
        }
    }

    static func remove(_ provider: Provider) throws {
        let shared = account(provider)
        if shared == .qwen { try removeAccount(.fun) }
        try removeAccount(shared)
    }

    private static func removeAccount(_ provider: Provider) throws {
        let status = SecItemDelete(query(provider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw VoiceError("钥匙串删除失败（\(status)）。")
        }
    }
}

@MainActor
final class VoiceAppModel: ObservableObject {
    private let defaults: UserDefaults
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

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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
    }

    func setCloudDictionarySharing(_ enabled: Bool) {
        guard phase == .idle, preferences.sendDictionaryToCloud != enabled else { return }
        preferences.sendDictionaryToCloud = enabled
    }

    func checkReadiness() throws {
        guard !isSecureEventInputEnabled() else {
            throw VoiceError("系统正在使用安全键盘输入，听写不可用。")
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw VoiceError("请先在声墨设置「快捷键与权限 → 权限」授权麦克风。")
        }
        guard preferences.provider != .apple || SFSpeechRecognizer.authorizationStatus() == .authorized else {
            throw VoiceError("请先在声墨设置「快捷键与权限 → 权限」授权语音识别。")
        }
    }

    func begin(target: TextTarget, id: UUID, canBegin: () -> Bool) throws {
        try checkReadiness()
        let choice = preferences.provider
        let config = try preferences.snapshot { try Secrets.read(choice) }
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
