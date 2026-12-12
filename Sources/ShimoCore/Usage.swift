import Foundation

public struct QwenTokenUsage: Codable, Equatable {
    public private(set) var input: Int?
    public private(set) var output: Int?

    public init(input: Int? = nil, output: Int? = nil) {
        self.input = input.flatMap { $0 >= 0 ? $0 : nil }
        self.output = output.flatMap { $0 >= 0 ? $0 : nil }
    }

    mutating func observe(_ receipt: Self) {
        if let input = receipt.input { self.input = max(self.input ?? 0, input) }
        if let output = receipt.output { self.output = max(self.output ?? 0, output) }
    }

    mutating func add(_ other: Self) {
        if let input = other.input { self.input = Self.sum(self.input ?? 0, input) }
        if let output = other.output { self.output = Self.sum(self.output ?? 0, output) }
    }

    private static func sum(_ left: Int, _ right: Int) -> Int {
        let (value, overflow) = left.addingReportingOverflow(right)
        return overflow ? Int.max : value
    }
}

@MainActor
public final class PCMSendCounter {
    public private(set) var bytes = 0

    public init() {}

    public func send(pcmBytes: Int, using transmit: () async throws -> Void) async rethrows {
        try await transmit()
        bytes += pcmBytes
    }
}

public enum UsageRate {
    case onDevice, qwenBeijing, funBeijing, doubaoDuration, unavailable

    public init(backend: Backend, region: AliRegion) {
        switch backend {
        case .apple: self = .onDevice
        case .qwen where region == .beijing: self = .qwenBeijing
        case .fun where region == .beijing: self = .funBeijing
        case .doubao(_, .duration): self = .doubaoDuration
        default: self = .unavailable
        }
    }

    public func estimatedCNY(sentSeconds: Double, tokens: QwenTokenUsage) -> Double? {
        switch self {
        case .onDevice: return 0
        case .qwenBeijing:
            guard let input = tokens.input, let output = tokens.output else { return nil }
            return (Double(input) * 6 + Double(output) * 4.5) / 1_000_000
        case .funBeijing: return sentSeconds > 0 ? sentSeconds * 0.00033 : nil
        case .doubaoDuration: return sentSeconds > 0 ? sentSeconds / 3_600 : nil
        case .unavailable: return nil
        }
    }
}

public struct DictationUsage: Codable, Equatable {
    public let provider: Provider
    public let finishedAt: Date
    public let committed: Bool
    public let capturedSeconds: Double
    public let sentSeconds: Double
    public let firstLatency: Double?
    public let tailLatency: Double?
    public let tokens: QwenTokenUsage
    public let estimatedCNY: Double?

    public init(provider: Provider, finishedAt: Date, committed: Bool,
                capturedPCMBytes: Int, sentPCMBytes: Int, firstLatency: Double?, tailLatency: Double?,
                tokens: QwenTokenUsage = QwenTokenUsage(), rate: UsageRate) {
        self.provider = provider
        self.finishedAt = finishedAt
        self.committed = committed
        capturedSeconds = Double(capturedPCMBytes) / 32_000
        sentSeconds = provider == .apple ? 0 : Double(sentPCMBytes) / 32_000
        self.firstLatency = firstLatency
        self.tailLatency = tailLatency
        self.tokens = provider == .qwen ? tokens : QwenTokenUsage()
        estimatedCNY = rate.estimatedCNY(sentSeconds: sentSeconds, tokens: self.tokens)
    }
}

public struct UsageSummary: Codable, Equatable {
    public private(set) var attempts = 0
    public private(set) var committed = 0
    public private(set) var capturedSeconds = 0.0
    public private(set) var sentSeconds: Double?
    public private(set) var tokens = QwenTokenUsage()
    public private(set) var tokenReceiptCount = 0
    public private(set) var estimatedCNY: Double?
    public private(set) var pricedAttempts = 0

    private var firstSamples = 0
    private var firstSum = 0.0
    private var tailSamples = 0
    private var tailSum = 0.0

    public var averageFirstLatency: Double? { firstSamples > 0 ? firstSum / Double(firstSamples) : nil }
    public var averageTailLatency: Double? { tailSamples > 0 ? tailSum / Double(tailSamples) : nil }

    public init() {}

    fileprivate init(_ legacy: LegacyUsageSummary, provider: Provider) {
        attempts = legacy.attempts
        committed = legacy.committed
        capturedSeconds = legacy.audioSeconds
        if provider == .apple { sentSeconds = 0 }
        firstSamples = legacy.firstSamples
        firstSum = legacy.firstSum
        tailSamples = legacy.tailSamples
        tailSum = legacy.tailSum
    }

    fileprivate init(_ usage: DictationUsage) {
        attempts = 1
        committed = usage.committed ? 1 : 0
        capturedSeconds = usage.capturedSeconds
        sentSeconds = usage.sentSeconds
        tokens = usage.tokens
        tokenReceiptCount = tokens.input != nil && tokens.output != nil ? 1 : 0
        estimatedCNY = usage.estimatedCNY
        pricedAttempts = estimatedCNY == nil ? 0 : 1
        if let first = usage.firstLatency {
            firstSamples = 1
            firstSum = first
        }
        if let tail = usage.tailLatency {
            tailSamples = 1
            tailSum = tail
        }
    }

    fileprivate mutating func add(_ other: Self) {
        attempts += other.attempts
        committed += other.committed
        capturedSeconds += other.capturedSeconds
        if let sent = other.sentSeconds { sentSeconds = (sentSeconds ?? 0) + sent }
        tokens.add(other.tokens)
        tokenReceiptCount += other.tokenReceiptCount
        if let estimate = other.estimatedCNY { estimatedCNY = (estimatedCNY ?? 0) + estimate }
        pricedAttempts += other.pricedAttempts
        firstSamples += other.firstSamples
        firstSum += other.firstSum
        tailSamples += other.tailSamples
        tailSum += other.tailSum
    }
}

fileprivate struct LegacyUsageSummary: Decodable {
    let attempts: Int
    let committed: Int
    let audioSeconds: Double
    let firstSamples: Int
    let firstSum: Double
    let tailSamples: Int
    let tailSum: Double
}

public enum UsagePeriod: String, CaseIterable, Identifiable {
    case today, month, lifetime

    public var id: Self { self }
    public var label: String {
        switch self {
        case .today: "今日"
        case .month: "本月"
        case .lifetime: "累计"
        }
    }
}

public struct UsageLedger: Codable {
    private static let retainedDays = 62
    private var lifetime: [Provider: UsageSummary] = [:]
    private var days: [Int: [Provider: UsageSummary]] = [:]
    public private(set) var latest: DictationUsage?

    public init(saved: Data? = nil, legacy: Data? = nil) {
        let decoder = JSONDecoder()
        if let saved, let ledger = try? decoder.decode(Self.self, from: saved) {
            self = ledger
        } else if let legacy, let summaries = try? decoder.decode([String: LegacyUsageSummary].self, from: legacy) {
            for (key, summary) in summaries {
                guard let provider = Provider(rawValue: key) else { continue }
                lifetime[provider] = UsageSummary(summary, provider: provider)
            }
        }
    }

    public mutating func record(_ usage: DictationUsage, timeZone: TimeZone = .current) {
        let day = Self.dayKey(for: usage.finishedAt, timeZone: timeZone)
        let summary = UsageSummary(usage)
        lifetime[usage.provider, default: UsageSummary()].add(summary)
        days[day, default: [:]][usage.provider, default: UsageSummary()].add(summary)
        if latest.map({ usage.finishedAt >= $0.finishedAt }) ?? true { latest = usage }
        if days.count > Self.retainedDays, let oldest = days.keys.min() {
            days.removeValue(forKey: oldest)
        }
    }

    public func summary(for provider: Provider, in period: UsagePeriod,
                        at now: Date, timeZone: TimeZone = .current) -> UsageSummary {
        switch period {
        case .lifetime:
            return lifetime[provider] ?? UsageSummary()
        case .today:
            return days[Self.dayKey(for: now, timeZone: timeZone)]?[provider] ?? UsageSummary()
        case .month:
            let month = Self.dayKey(for: now, timeZone: timeZone) / 100
            var summary = UsageSummary()
            for day in days.keys.sorted() where day / 100 == month {
                if let bucket = days[day]?[provider] { summary.add(bucket) }
            }
            return summary
        }
    }

    private static func dayKey(for date: Date, timeZone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return (parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
    }
}
