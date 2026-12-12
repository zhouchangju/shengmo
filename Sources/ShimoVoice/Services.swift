import AppKit
import AVFoundation
import Security
import ShimoCore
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

    private static func readAccount(_ provider: Provider) throws -> String? {
        var attributes = query(provider)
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

struct Summary: Codable {
    var attempts = 0
    var committed = 0
    var audioSeconds = 0.0
    var firstSamples = 0
    var firstSum = 0.0
    var tailSamples = 0
    var tailSum = 0.0

    var first: String { latency(sum: firstSum, samples: firstSamples) }
    var tail: String { latency(sum: tailSum, samples: tailSamples) }

    private func latency(sum: Double, samples: Int) -> String {
        samples > 0 ? "\(Int(sum * 1000 / Double(samples))) ms" : "—"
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
    @Published private(set) var summaries: [String: Summary]
    @Published private(set) var phase = DictationSession.Phase.idle
    @Published var status = "就绪"
    @Published var shortcutStatus = ""
    @Published var sourceStatus = ""

    let session = DictationSession()
    private var job: Job?

    private struct Job {
        let id: UUID
        let mode: Mode
        let inbox: PCMBuffer
        var microphone: Microphone?
        var driver: RecognitionDriver?
        var setup: Task<Void, Never>?
        var watchdog: Timer?
        var deadline: TimeInterval
    }

    enum Mode { case hold, toggle }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        preferences = defaults.data(forKey: "preferences")
            .flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
        summaries = defaults.data(forKey: "summary")
            .flatMap { try? JSONDecoder().decode([String: Summary].self, from: $0) } ?? [:]
        session.onStatus = { [weak self] phase, status in
            self?.phase = phase
            self?.status = status
        }
        session.onEnd = { [weak self] id, provider, committed, first, tail in
            self?.end(id: id, provider: provider, committed: committed, first: first, tail: tail)
        }
    }

    func shortcut(_ mode: Mode, pressed: Bool, target: TextTarget?) {
        if !pressed {
            if mode == .hold, job?.mode == .hold { stop() }
        } else if let job {
            if mode == .toggle, job.mode == .toggle { stop() }
        } else if let target {
            begin(target: target, mode: mode)
        } else {
            status = "当前输入框未连接。请检查输入源，或打开设置中的试用页。"
        }
    }

    private func begin(target: TextTarget, mode: Mode) {
        do {
            guard !isSecureEventInputEnabled() else {
                throw VoiceError("系统正在使用安全键盘输入，听写不可用。")
            }
            let choice = preferences.provider
            let config = try preferences.snapshot { try Secrets.read(choice) }
            let id = try session.begin(target: target, config: config)
            job = Job(id: id, mode: mode, inbox: PCMBuffer(),
                      deadline: ProcessInfo.processInfo.systemUptime + 90)
            let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick(id) }
            }
            job?.watchdog = timer
            RunLoop.main.add(timer, forMode: .common)
            job?.setup = Task { [weak self] in await self?.start(id: id, config: config) }
        } catch {
            status = error.localizedDescription
        }
    }

    private func start(id: UUID, config: RecognitionConfiguration) async {
        guard job?.id == id else { return }
        do {
            guard !isSecureEventInputEnabled() else {
                throw VoiceError("系统正在使用安全键盘输入，听写不可用。")
            }
            let audioAllowed: Bool
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: audioAllowed = true
            case .notDetermined: audioAllowed = await AVCaptureDevice.requestAccess(for: .audio)
            default: audioAllowed = false
            }
            guard job?.id == id, session.checkTarget(id) else { return }
            guard audioAllowed else {
                throw VoiceError("请在系统设置「隐私与安全性 → 麦克风」中允许声墨。")
            }
            if config.backend.provider == .apple {
                var speech = SFSpeechRecognizer.authorizationStatus()
                if speech == .notDetermined {
                    speech = await withCheckedContinuation { continuation in
                        SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
                    }
                }
                guard job?.id == id, session.checkTarget(id) else { return }
                guard speech == .authorized else {
                    throw VoiceError("请在系统设置「隐私与安全性 → 语音识别」中允许声墨。")
                }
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
            session.cancel(message: "听写尚未启动。完成权限设置后请重试。")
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
        var summary = summaries[provider.rawValue] ?? Summary()
        summary.attempts += 1
        if committed { summary.committed += 1 }
        summary.audioSeconds += Double(done.inbox.status.received) / 32_000
        if let first { summary.firstSamples += 1; summary.firstSum += first }
        if let tail { summary.tailSamples += 1; summary.tailSum += tail }
        summaries[provider.rawValue] = summary
        if let data = try? JSONEncoder().encode(summaries) { defaults.set(data, forKey: "summary") }
    }

    func validateFocus() {
        if let job { session.checkTarget(job.id) }
    }
}
