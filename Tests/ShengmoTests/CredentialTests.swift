import Foundation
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
            case .unlock: return .available("synthetic-stored")
            case .save("synthetic-new"): return .available("synthetic-new")
            case .save: throw VoiceError("钥匙串授权已取消")
            case .remove: return .removed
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
            if case .unlock = action {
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
        model.lockCredentials()
        XCTAssertThrowsError(try model.checkReadiness())
        XCTAssertNil(model.updateCredential(.save("synthetic-new"), for: .bailian) { XCTFail("与旧授权重叠") })
        release.signal()
        await pending.value
        XCTAssertThrowsError(try model.checkReadiness())
        XCTAssertTrue(model.credentialStatus(for: .bailian).contains("重新授权"))

        let retry = try XCTUnwrap(model.updateCredential(.save("synthetic-new"), for: .bailian) {})
        await retry.value
        XCTAssertNoThrow(try model.checkReadiness())
        model.lockCredentials()
        XCTAssertThrowsError(try model.checkReadiness())
    }

    @MainActor
    func testPendingSaveAndDeleteReportCompletionWithoutReunlockingAfterSleep() async throws {
        for removing in [false, true] {
            let started = expectation(description: "operation started")
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            let store = CredentialStore { _, _ in
                started.fulfill()
                guard release.wait(timeout: .now() + 5) == .success else { throw VoiceError("假授权超时") }
                return removing ? .removed : .available("synthetic-new")
            }
            let model = VoiceAppModel(defaults: testDefaults(), credentialStore: store, checkPermissions: { _ in })
            model.selectProvider(.qwen)
            let action: CredentialAction = removing ? .remove : .save("synthetic-new")
            let pending = try XCTUnwrap(model.updateCredential(action, for: .bailian) {})
            await fulfillment(of: [started], timeout: 2)
            XCTAssertTrue(model.credentialBusy)
            model.lockCredentials()
            release.signal()
            await pending.value
            XCTAssertFalse(model.credentialBusy)
            XCTAssertTrue(model.needsCredential)
            XCTAssertThrowsError(try model.checkReadiness())
            XCTAssertTrue(model.credentialStatus(for: .bailian).contains(removing ? "已删除" : "已保存"))
        }
    }

    private func testDefaults() -> UserDefaults {
        let name = "ShengmoTests.credentials." + UUID().uuidString
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    func testBailianReadsLegacyFunOnlyWhenSharedAccountIsMissing() throws {
        var reads: [String] = []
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
