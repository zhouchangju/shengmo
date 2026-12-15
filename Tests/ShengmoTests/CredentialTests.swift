import AppKit
import XCTest
import ShengmoCore
@testable import Shengmo

final class CredentialTests: XCTestCase {
    @MainActor
    func testPendingAuthorizationKeepsMainThreadResponsiveAndBlocksDictation() async throws {
        let started = expectation(description: "fake keychain reached its authorization prompt")
        let release = DispatchSemaphore(value: 0)
        let model = VoiceAppModel(defaults: testDefaults(), credentialStore: CredentialStore { service, _ in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(service, .bailian)
            started.fulfill()
            guard release.wait(timeout: .now() + 5) == .success else { throw VoiceError("假授权超时") }
            return .available("synthetic-bailian")
        }, checkPermissions: { _ in })
        defer { release.signal() }

        model.selectProvider(.qwen)
        let handoff = DictationHandoff(model: model) {}
        var targetLookups = 0
        func pressShortcut() {
            handoff.shortcut(.hold, pressed: true, allowBorrow: false) {
                targetLookups += 1
                return nil
            }
        }

        pressShortcut()
        XCTAssertEqual(targetLookups, 0)
        XCTAssertTrue(model.status.contains("授权使用已存密钥"))
        XCTAssertFalse(handoff.isBusy)
        let runtime = VoiceRuntime(model: model)
        model.status = "就绪"
        runtime.trialToggle()
        XCTAssertTrue(model.status.contains("授权使用已存密钥"))

        let task = try XCTUnwrap(model.updateCredential(.unlock, for: .bailian) {})
        await fulfillment(of: [started], timeout: 2)
        pressShortcut()
        XCTAssertTrue(model.status.contains("请先完成"))
        XCTAssertEqual(targetLookups, 0)
        XCTAssertFalse(handoff.isBusy)
        model.status = "就绪"
        runtime.trialToggle()
        XCTAssertTrue(model.status.contains("请先完成"))
        XCTAssertNil(model.updateCredential(.unlock, for: .bailian) { XCTFail("重复操作") })

        model.selectProvider(.apple)
        XCTAssertThrowsError(try model.checkReadiness())
        model.selectProvider(.doubao)
        release.signal()
        await task.value

        XCTAssertThrowsError(try model.checkReadiness())
        XCTAssertEqual(model.phase, .idle)
        XCTAssertFalse(handoff.isBusy)
        XCTAssertEqual(targetLookups, 0)
        model.selectProvider(.fun)
        XCTAssertNoThrow(try model.checkReadiness())
        XCTAssertFalse(model.credentialBusy)
        XCTAssertFalse(model.needsCredential)
        pressShortcut()
        XCTAssertEqual(targetLookups, 1)
        XCTAssertEqual(model.phase, .idle)
    }

    @MainActor
    func testEditingAndRemovingRevokeTheOldKeyAndNewProcessesStartLocked() async throws {
        let store = CredentialStore { service, action in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(service, .volcengine)
            switch action {
            case .interactive(.unlock): return .available("synthetic-stored")
            case .interactive(.save("synthetic-new")): return .available("synthetic-new")
            case .interactive(.save): throw VoiceError("钥匙串授权已取消")
            case .interactive(.remove): return .removed
            case .restore:
                XCTFail("正常启动入口尚未运行")
                return .missing
            }
        }
        let model = VoiceAppModel(defaults: testDefaults(), credentialStore: store, checkPermissions: { _ in })
        model.selectProvider(.doubao)
        XCTAssertNil(model.updateCredential(.unlock, for: .volcengine) { throw VoiceError("请先切换键盘") })
        XCTAssertTrue(model.credentialStatus(for: .volcengine).contains("切换键盘"))
        XCTAssertThrowsError(try model.checkReadiness())

        let unlock = try XCTUnwrap(model.updateCredential(.unlock, for: .volcengine) {})
        await unlock.value
        XCTAssertNoThrow(try model.checkReadiness())

        let denied = try XCTUnwrap(model.updateCredential(.save("synthetic-denied"), for: .volcengine) {})
        XCTAssertThrowsError(try model.checkReadiness())
        await denied.value
        XCTAssertThrowsError(try model.checkReadiness())
        XCTAssertTrue(model.credentialStatus(for: .volcengine).contains("取消"))

        let save = try XCTUnwrap(model.updateCredential(.save("synthetic-new"), for: .volcengine) {})
        await save.value
        XCTAssertNoThrow(try model.checkReadiness())
        let newProcess = VoiceAppModel(defaults: testDefaults(), credentialStore: store, checkPermissions: { _ in })
        newProcess.selectProvider(.doubao)
        XCTAssertThrowsError(try newProcess.checkReadiness())

        let remove = try XCTUnwrap(model.updateCredential(.remove, for: .volcengine) {})
        XCTAssertThrowsError(try model.checkReadiness())
        await remove.value
        XCTAssertThrowsError(try model.checkReadiness())
        XCTAssertTrue(model.credentialStatus(for: .volcengine).contains("已删除"))
        model.selectProvider(.apple)
        XCTAssertNoThrow(try model.checkReadiness())
    }

    @MainActor
    func testSessionLockDiscardsAnInFlightKeyAndAllowsAnExplicitRetry() async throws {
        let started = expectation(description: "fake keychain started")
        let release = DispatchSemaphore(value: 0)
        let store = CredentialStore { _, action in
            if case .interactive(.unlock) = action {
                started.fulfill()
                guard release.wait(timeout: .now() + 5) == .success else { throw VoiceError("假授权超时") }
            }
            return .available("synthetic-key")
        }
        defer { release.signal() }
        let model = VoiceAppModel(defaults: testDefaults(), credentialStore: store, checkPermissions: { _ in })
        model.selectProvider(.qwen)
        let pending = try XCTUnwrap(model.updateCredential(.unlock, for: .bailian) {})
        await fulfillment(of: [started], timeout: 2)
        model.stopCredentialRestoration()
        XCTAssertThrowsError(try model.checkReadiness())
        XCTAssertNil(model.updateCredential(.save("synthetic-new"), for: .bailian) { XCTFail("与旧授权重叠") })
        release.signal()
        await pending.value
        XCTAssertThrowsError(try model.checkReadiness())
        XCTAssertTrue(model.credentialStatus(for: .bailian).contains("重新授权"))

        let retry = try XCTUnwrap(model.updateCredential(.save("synthetic-new"), for: .bailian) {})
        await retry.value
        XCTAssertNoThrow(try model.checkReadiness())
        model.stopCredentialRestoration()
        XCTAssertThrowsError(try model.checkReadiness())
    }

    @MainActor
    func testWakeRestoresSuccessfulSaveAndKeepsDeletedOrRejectedKeysLocked() async throws {
        for (removing, rejected) in [(false, false), (true, false), (false, true), (true, true)] {
            let started = expectation(description: "operation started")
            let release = DispatchSemaphore(value: 0)
            let calls = RestoreCalls()
            defer { release.signal() }
            let store = CredentialStore { service, operation in
                if case .restore = operation {
                    let count = calls.record(service)
                    return count == 1 ? .available("synthetic-old") : .available("synthetic-new")
                }
                started.fulfill()
                guard release.wait(timeout: .now() + 5) == .success else { throw VoiceError("假授权超时") }
                if rejected { throw VoiceError("模拟取消更改") }
                return removing ? .removed : .available("synthetic-new")
            }
            let model = VoiceAppModel(defaults: testDefaults(), credentialStore: store, checkPermissions: { _ in })
            model.selectProvider(.qwen)
            let runtime = VoiceRuntime(model: model)
            let workspace = NotificationCenter()
            await runtime.startCredentialMonitoring(in: workspace)?.value
            XCTAssertNoThrow(try model.checkReadiness())
            let action: CredentialAction = removing ? .remove : .save("synthetic-new")
            let pending = try XCTUnwrap(model.updateCredential(action, for: .bailian) {})
            await fulfillment(of: [started], timeout: 2)
            XCTAssertTrue(model.credentialBusy)
            workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
            workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
            workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
            release.signal()
            await pending.value
            await waitForCredentialOperation(model)
            if removing || rejected {
                XCTAssertEqual(calls.services, [.bailian])
                XCTAssertThrowsError(try model.checkReadiness())
                XCTAssertTrue(model.credentialStatus(for: .bailian).contains(rejected ? "无法确认更改" : "已删除"))
            } else {
                XCTAssertEqual(calls.services, [.bailian, .bailian])
                XCTAssertNoThrow(try model.checkReadiness())
            }
        }
    }

    @MainActor
    func testRejectedChangeBeforeWakeRequiresExplicitRecoveryForThatService() async throws {
        for action in [CredentialAction.remove, .save("synthetic-new")] {
            let started = expectation(description: "change in progress")
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            let calls = RestoreCalls()
            let store = CredentialStore { service, operation in
                switch operation {
                case .restore:
                    calls.record(service)
                    return .available("synthetic-existing")
                case .interactive(.unlock):
                    return .available("synthetic-confirmed")
                default:
                    started.fulfill()
                    guard release.wait(timeout: .now() + 5) == .success else { throw VoiceError("假授权超时") }
                    throw VoiceError("模拟取消更改")
                }
            }
            let model = VoiceAppModel(defaults: testDefaults(), credentialStore: store, checkPermissions: { _ in })
            model.selectProvider(.qwen)
            await model.startCredentialRestoration()?.value
            let pending = try XCTUnwrap(model.updateCredential(action, for: .bailian) {})
            await fulfillment(of: [started], timeout: 2)
            model.suspendCredentialRestoration(for: .sleep)
            release.signal()
            await pending.value
            model.resumeCredentialRestoration(after: .sleep)
            await waitForCredentialOperation(model)
            XCTAssertThrowsError(try model.checkReadiness())
            XCTAssertTrue(model.credentialStatus(for: .bailian).contains("无法确认更改"))
            model.selectProvider(.doubao)
            await waitForCredentialOperation(model)
            XCTAssertNoThrow(try model.checkReadiness())
            model.selectProvider(.fun)
            await waitForCredentialOperation(model)
            XCTAssertThrowsError(try model.checkReadiness())
            XCTAssertEqual(calls.services, [.bailian, .volcengine])
            let retry = try XCTUnwrap(model.updateCredential(.unlock, for: .bailian) {})
            await retry.value
            model.suspendCredentialRestoration(for: .sleep)
            model.resumeCredentialRestoration(after: .sleep)
            await waitForCredentialOperation(model)
            XCTAssertNoThrow(try model.checkReadiness())
            XCTAssertEqual(calls.services, [.bailian, .volcengine, .bailian])
        }
    }

    @MainActor
    func testLockedAtWakeRetriesOnceWhenSessionBecomesActiveWithoutPriorResign() async throws {
        let calls = RestoreCalls()
        let store = CredentialStore { service, operation in
            guard case .restore = operation else { XCTFail("意外的交互式授权"); return .missing }
            if calls.record(service) == 2 { throw VoiceError("模拟唤醒时钥匙串仍锁定") }
            return .available("synthetic-test")
        }
        let model = VoiceAppModel(defaults: testDefaults(), credentialStore: store, checkPermissions: { _ in })
        model.selectProvider(.qwen)
        await model.startCredentialRestoration()?.value
        model.suspendCredentialRestoration(for: .sleep)
        model.resumeCredentialRestoration(after: .sleep)
        await waitForCredentialOperation(model)
        XCTAssertThrowsError(try model.checkReadiness())
        model.resumeCredentialRestoration(after: .inactiveSession)
        await waitForCredentialOperation(model)
        model.resumeCredentialRestoration(after: .inactiveSession)
        await waitForCredentialOperation(model)
        XCTAssertNoThrow(try model.checkReadiness())
        XCTAssertEqual(calls.services, [.bailian, .bailian, .bailian])
    }

    @MainActor
    func testNormalStartupAndOverlappingSessionNotificationsRestoreOnlyOnceEach() async throws {
        let calls = RestoreCalls()
        let started = expectation(description: "startup read started")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let defaults = testDefaults()
        var preferences = Preferences()
        preferences.provider = .qwen
        defaults.set(try JSONEncoder().encode(preferences), forKey: "preferences")
        let model = VoiceAppModel(defaults: defaults, credentialStore: CredentialStore { service, operation in
            XCTAssertFalse(Thread.isMainThread)
            guard case .restore = operation else {
                XCTFail("后台请求了交互式授权")
                return .missing
            }
            if calls.record(service) == 1 {
                started.fulfill()
                guard release.wait(timeout: .now() + 5) == .success else { throw VoiceError("假授权超时") }
            }
            return .available("synthetic-startup")
        }, checkPermissions: { _ in })
        let runtime = VoiceRuntime(model: model)
        let workspace = NotificationCenter()
        let handoff = DictationHandoff(model: model) {}
        var targetLookups = 0
        func pressShortcut() {
            handoff.shortcut(.hold, pressed: true, allowBorrow: false) {
                targetLookups += 1
                return nil
            }
        }

        pressShortcut()
        runtime.trialToggle()
        XCTAssertTrue(calls.services.isEmpty)
        XCTAssertEqual(targetLookups, 0)
        let startup = try XCTUnwrap(runtime.startCredentialMonitoring(in: workspace))
        await fulfillment(of: [started], timeout: 2)
        model.selectProvider(.fun)
        pressShortcut()
        runtime.trialToggle()
        XCTAssertEqual(targetLookups, 0)
        XCTAssertFalse(handoff.isBusy)
        release.signal()
        await startup.value
        XCTAssertNoThrow(try model.checkReadiness())
        XCTAssertEqual(targetLookups, 0)
        XCTAssertEqual(calls.services, [.bailian])

        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertFalse(model.credentialBusy)
        XCTAssertThrowsError(try model.checkReadiness())
        workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        await waitForCredentialOperation(model)
        XCTAssertEqual(calls.services, [.bailian, .bailian])
        XCTAssertNoThrow(try model.checkReadiness())
        XCTAssertEqual(model.phase, .idle)
        XCTAssertEqual(targetLookups, 0)
        pressShortcut()
        XCTAssertEqual(targetLookups, 1)
    }

    @MainActor
    func testDeniedOrMissingKeysRequireExplicitActionAndCanRetryAfterSessionResume() async throws {
        for missing in [false, true] {
            let calls = RestoreCalls()
            let store = CredentialStore { service, operation in
                switch operation {
                case .restore:
                    calls.record(service)
                    if missing { return .missing }
                    throw VoiceError("模拟钥匙串拒绝")
                case .interactive(.unlock):
                    return .available("synthetic-interactive")
                default:
                    XCTFail("意外的钥匙串操作")
                    return .missing
                }
            }
            let model = VoiceAppModel(defaults: testDefaults(), credentialStore: store, checkPermissions: { _ in })
            let runtime = VoiceRuntime(model: model)
            let workspace = NotificationCenter()
            XCTAssertNil(runtime.startCredentialMonitoring(in: workspace))
            XCTAssertNoThrow(try model.checkReadiness())
            XCTAssertTrue(calls.services.isEmpty)
            model.selectProvider(.doubao)
            await waitForCredentialOperation(model)
            XCTAssertEqual(calls.services, [.volcengine])
            XCTAssertTrue(model.credentialStatus(for: .volcengine).contains(missing ? "没有可用密钥" : "手动授权"))

            let handoff = DictationHandoff(model: model) {}
            handoff.shortcut(.toggle, pressed: true, allowBorrow: false) {
                XCTFail("锁定时不应查询输入目标")
                return nil
            }
            runtime.trialToggle()
            XCTAssertFalse(model.credentialBusy)
            XCTAssertEqual(calls.services, [.volcengine])
            XCTAssertThrowsError(try model.checkReadiness())

            workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
            workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
            await waitForCredentialOperation(model)
            XCTAssertEqual(calls.services, [.volcengine, .volcengine])
            XCTAssertThrowsError(try model.checkReadiness())
            let unlocked = try XCTUnwrap(model.updateCredential(.unlock, for: .volcengine) {})
            await unlocked.value
            XCTAssertNoThrow(try model.checkReadiness())
            XCTAssertEqual(model.phase, .idle)
            XCTAssertFalse(handoff.isBusy)
        }
    }

    @MainActor
    func testWakeBeforeStaleStartupReadFinishesRequiresFreshKey() async throws {
        let calls = RestoreCalls()
        let started = expectation(description: "stale read started")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let model = VoiceAppModel(defaults: testDefaults(), credentialStore: CredentialStore { service, operation in
            guard case .restore = operation else {
                XCTFail("后台请求了交互式授权")
                return .missing
            }
            switch calls.record(service) {
            case 1:
                started.fulfill()
                guard release.wait(timeout: .now() + 5) == .success else { throw VoiceError("假授权超时") }
                return .available("synthetic-stale")
            case 2:
                throw VoiceError("模拟钥匙串仍被锁定")
            default:
                return .available("synthetic-resumed")
            }
        }, checkPermissions: { _ in })
        model.selectProvider(.qwen)
        let runtime = VoiceRuntime(model: model)
        let workspace = NotificationCenter()
        let startup = try XCTUnwrap(runtime.startCredentialMonitoring(in: workspace))
        await fulfillment(of: [started], timeout: 2)
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        release.signal()
        await startup.value
        await waitForCredentialOperation(model)
        XCTAssertEqual(calls.services, [.bailian, .bailian])
        XCTAssertThrowsError(try model.checkReadiness())
        XCTAssertTrue(model.credentialStatus(for: .bailian).contains("手动授权"))
        workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        await waitForCredentialOperation(model)
        XCTAssertEqual(calls.services, [.bailian, .bailian, .bailian])
        XCTAssertNoThrow(try model.checkReadiness())
    }

    @MainActor
    func testSwitchingDuringRestoreKeepsOnlyTheSelectedServiceRequest() async throws {
        let calls = RestoreCalls()
        let started = expectation(description: "bailian read started")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let model = VoiceAppModel(defaults: testDefaults(), credentialStore: CredentialStore { service, operation in
            guard case .restore = operation else {
                XCTFail("后台请求了交互式授权")
                return .missing
            }
            let count = calls.record(service)
            if count == 1 {
                started.fulfill()
                guard release.wait(timeout: .now() + 5) == .success else { throw VoiceError("假授权超时") }
                return .available("synthetic-stale")
            }
            return service == .volcengine ? .available("synthetic-doubao") : .missing
        }, checkPermissions: { _ in })
        model.selectProvider(.qwen)
        let runtime = VoiceRuntime(model: model)
        let startup = try XCTUnwrap(runtime.startCredentialMonitoring(in: NotificationCenter()))
        await fulfillment(of: [started], timeout: 2)
        model.selectProvider(.doubao)
        model.selectProvider(.apple)
        XCTAssertNoThrow(try model.checkReadiness())
        model.selectProvider(.doubao)
        XCTAssertThrowsError(try model.checkReadiness())
        release.signal()
        await startup.value
        await waitForCredentialOperation(model)
        XCTAssertEqual(calls.services, [.bailian, .volcengine])
        XCTAssertNoThrow(try model.checkReadiness())
        model.selectProvider(.fun)
        await waitForCredentialOperation(model)
        XCTAssertEqual(calls.services, [.bailian, .volcengine, .bailian])
        XCTAssertThrowsError(try model.checkReadiness())
    }

    @MainActor
    private func waitForCredentialOperation(_ model: VoiceAppModel) async {
        let deadline = ContinuousClock.now + .seconds(2)
        while model.credentialBusy, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(model.credentialBusy)
    }

    private final class RestoreCalls: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [CredentialService] = []
        var services: [CredentialService] { lock.withLock { recorded } }

        @discardableResult
        func record(_ service: CredentialService) -> Int {
            lock.withLock {
                recorded.append(service)
                return recorded.count
            }
        }
    }

    private func testDefaults() -> UserDefaults {
        let name = "ShengmoTests.credentials." + UUID().uuidString
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    func testBailianReadsLegacyFunOnlyWhenSharedAccountIsMissing() throws {
        var reads: [String] = []
        let shared = try CredentialService.bailian.readStoredKey {
            reads.append($0)
            return "synthetic-shared"
        }
        XCTAssertEqual(shared, "synthetic-shared")
        XCTAssertEqual(reads, ["qwen"])
        reads.removeAll()
        let legacy = try CredentialService.bailian.readStoredKey {
            reads.append($0)
            return $0 == "fun" ? "synthetic-legacy" : nil
        }
        XCTAssertEqual(legacy, "synthetic-legacy")
        XCTAssertEqual(reads, ["qwen", "fun"])
        reads.removeAll()
        XCTAssertThrowsError(try CredentialService.bailian.readStoredKey {
            reads.append($0)
            throw VoiceError("钥匙串授权已取消")
        })
        XCTAssertEqual(reads, ["qwen"])
        reads.removeAll()
        XCTAssertNil(try CredentialService.volcengine.readStoredKey {
            reads.append($0)
            return nil
        })
        XCTAssertEqual(reads, ["doubao"])
    }
}
