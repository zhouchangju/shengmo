import Foundation
import XCTest
@testable import ShengmoCore

final class UsageTests: XCTestCase {
    private let shanghai = TimeZone(identifier: "Asia/Shanghai")!

    func testDayAndMonthUseLocalCompletionDateAndKeepProvidersSeparate() {
        var ledger = UsageLedger()
        let january = date("2026-01-31T15:59:59Z")
        let february = date("2026-01-31T16:00:00Z")
        let nextDay = date("2026-02-01T16:00:00Z")
        ledger.record(sample(.fun, at: january), timeZone: shanghai)
        ledger.record(sample(.fun, at: february), timeZone: shanghai)
        ledger.record(sample(.apple, at: february), timeZone: shanghai)
        ledger.record(sample(.fun, at: nextDay), timeZone: shanghai)

        XCTAssertEqual(ledger.summary(for: .fun, in: .today, at: nextDay, timeZone: shanghai).attempts, 1)
        XCTAssertEqual(ledger.summary(for: .fun, in: .month, at: nextDay, timeZone: shanghai).attempts, 2)
        XCTAssertEqual(ledger.summary(for: .fun, in: .lifetime, at: nextDay, timeZone: shanghai).attempts, 3)
        XCTAssertEqual(ledger.summary(for: .apple, in: .today, at: nextDay, timeZone: shanghai).attempts, 0)
        XCTAssertEqual(ledger.summary(for: .apple, in: .month, at: nextDay, timeZone: shanghai).attempts, 1)
        XCTAssertEqual(ledger.latest?.finishedAt, nextDay)
    }

    func testLateReceiptCountsWithoutReplacingTheLatestDictation() {
        var ledger = UsageLedger()
        let earlier = date("2026-02-01T16:00:00Z")
        let later = earlier.addingTimeInterval(5)
        ledger.record(sample(.fun, at: later), timeZone: shanghai)
        ledger.record(sample(.doubao, at: earlier), timeZone: shanghai)
        XCTAssertEqual(ledger.summary(for: .doubao, in: .today, at: later, timeZone: shanghai).attempts, 1)
        XCTAssertEqual(ledger.latest?.provider, .fun)
        XCTAssertEqual(ledger.latest?.finishedAt, later)
    }

    func testLegacyTotalsSurviveReloadWithoutDatedOrCloudUsageBackfill() throws {
        let legacy = Data("""
        {
          "qwen":{"attempts":3,"committed":2,"audioSeconds":14.5,"firstSamples":2,
                  "firstSum":1.5,"tailSamples":1,"tailSum":0.4},
          "apple":{"attempts":2,"committed":2,"audioSeconds":10,"firstSamples":0,
                   "firstSum":0,"tailSamples":0,"tailSum":0}
        }
        """.utf8)
        let now = date("2026-02-10T00:00:00Z")
        var ledger = UsageLedger(legacy: legacy)
        let initial = ledger.summary(for: .qwen, in: .lifetime, at: now)
        XCTAssertEqual(initial.capturedSeconds, 14.5)
        XCTAssertEqual(initial.averageFirstLatency, 0.75)
        XCTAssertEqual(initial.averageTailLatency, 0.4)
        XCTAssertNil(initial.sentSeconds)
        XCTAssertNil(initial.estimatedCNY)
        XCTAssertNil(initial.tokens.input)
        XCTAssertNil(ledger.latest)
        XCTAssertEqual(ledger.summary(for: .apple, in: .lifetime, at: now).sentSeconds, 0)
        XCTAssertEqual(ledger.summary(for: .qwen, in: .today, at: now).attempts, 0)
        XCTAssertEqual(ledger.summary(for: .qwen, in: .month, at: now).attempts, 0)

        ledger.record(sample(.qwen, at: now), timeZone: shanghai)
        let reloaded = UsageLedger(saved: try JSONEncoder().encode(ledger), legacy: legacy)
        let total = reloaded.summary(for: .qwen, in: .lifetime, at: now)
        XCTAssertEqual(total.attempts, 4)
        XCTAssertEqual(total.committed, 3)
        XCTAssertEqual(total.capturedSeconds, 16.5)
        XCTAssertEqual(total.sentSeconds, 1)
        XCTAssertEqual(total.averageFirstLatency, 0.625)
        XCTAssertEqual(total.averageTailLatency, 0.325)
        XCTAssertEqual(reloaded.summary(for: .qwen, in: .month, at: now, timeZone: shanghai).attempts, 1)
        XCTAssertEqual(reloaded.latest, ledger.latest)
    }

    func testDatedBucketsAreBoundedWhileLifetimeRetainsAllDays() {
        var ledger = UsageLedger()
        let initial = date("2026-01-01T00:00:00Z")
        for offset in 0..<65 {
            ledger.record(sample(.apple, at: initial.addingTimeInterval(Double(offset) * 86_400)), timeZone: shanghai)
        }
        XCTAssertEqual(ledger.summary(for: .apple, in: .today, at: initial, timeZone: shanghai).attempts, 0)
        let earliestRetained = initial.addingTimeInterval(3 * 86_400)
        XCTAssertEqual(ledger.summary(for: .apple, in: .today, at: earliestRetained, timeZone: shanghai).attempts, 1)
        XCTAssertEqual(ledger.summary(for: .apple, in: .lifetime, at: initial).attempts, 65)
    }

    @MainActor
    func testSendFailureCountsOnlyThePreviouslySuccessfulRawPCM() async {
        enum SendFailure: Error { case disconnected }
        let counter = PCMSendCounter()
        await counter.send(pcmBytes: 0) {}
        await counter.send(pcmBytes: 8_000) {}
        do {
            try await counter.send(pcmBytes: 24_000) { throw SendFailure.disconnected }
            XCTFail("A failed send must still throw")
        } catch SendFailure.disconnected {
            XCTAssertEqual(counter.bytes, 8_000)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        let now = date("2026-02-10T00:00:00Z")
        let failed = DictationUsage(provider: .fun, finishedAt: now, committed: false,
                                    capturedPCMBytes: 64_000, sentPCMBytes: counter.bytes,
                                    firstLatency: nil, tailLatency: nil, rate: .funBeijing)
        var ledger = UsageLedger()
        ledger.record(failed, timeZone: shanghai)
        let totals = ledger.summary(for: .fun, in: .today, at: now, timeZone: shanghai)
        XCTAssertEqual(totals.attempts, 1)
        XCTAssertEqual(totals.committed, 0)
        XCTAssertEqual(totals.capturedSeconds, 2)
        XCTAssertEqual(totals.sentSeconds, 0.25)
        XCTAssertNil(totals.averageTailLatency)
        XCTAssertEqual(totals.estimatedCNY ?? -1, 0.0000825, accuracy: 0.00000001)
    }

    func testAppleAndSupportedPriceProfiles() throws {
        let now = date("2026-02-10T00:00:00Z")
        let local = sample(.apple, at: now, rate: .onDevice)
        XCTAssertEqual(local.sentSeconds, 0)
        XCTAssertEqual(local.estimatedCNY, 0)

        let tokens = QwenTokenUsage(input: 500, output: 300)
        XCTAssertEqual(UsageRate.qwenBeijing.estimatedCNY(sentSeconds: 1, tokens: tokens) ?? -1,
                       0.00435, accuracy: 0.00000001)
        XCTAssertEqual(UsageRate.doubaoDuration.estimatedCNY(sentSeconds: 36, tokens: tokens), 0.01)
        XCTAssertEqual(UsageRate.funBeijing.estimatedCNY(sentSeconds: 10, tokens: tokens) ?? -1,
                       0.0033, accuracy: 0.00000001)
        XCTAssertNil(UsageRate.funBeijing.estimatedCNY(sentSeconds: 0, tokens: tokens))
        XCTAssertNil(UsageRate.qwenBeijing.estimatedCNY(sentSeconds: 1, tokens: QwenTokenUsage(input: 500)))

        let concurrent = UsageRate(backend: .doubao(key: "fake-key", resource: .concurrent), region: .beijing)
        XCTAssertNil(concurrent.estimatedCNY(sentSeconds: 10, tokens: tokens))
        var preferences = Preferences()
        preferences.region = .singapore
        preferences.workspace = "sample"
        for provider in [Provider.fun, .qwen] {
            preferences.provider = provider
            let config = try preferences.snapshot { "fake-key" }
            let rate = UsageRate(backend: config.backend, region: preferences.region)
            XCTAssertNil(rate.estimatedCNY(sentSeconds: 10, tokens: tokens))
        }
    }

    private func sample(_ provider: Provider, at date: Date, rate: UsageRate = .unavailable) -> DictationUsage {
        DictationUsage(provider: provider, finishedAt: date, committed: true,
                       capturedPCMBytes: 64_000, sentPCMBytes: 32_000,
                       firstLatency: 0.375, tailLatency: 0.25, rate: rate)
    }

    private func date(_ raw: String) -> Date { ISO8601DateFormatter().date(from: raw)! }
}
