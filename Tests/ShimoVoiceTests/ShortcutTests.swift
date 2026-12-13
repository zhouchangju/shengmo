import AppKit
import Carbon
import XCTest
import ShimoCore
@testable import ShimoVoice

final class ShortcutTests: XCTestCase {
    private let escape = Hotkey(code: UInt32(kVK_Escape), modifiers: 0)
    private let returnKey = Hotkey(code: UInt32(kVK_Return), modifiers: UInt32(cmdKey))
    private let functionKey = Hotkey(code: UInt32(kVK_F8), modifiers: 0)
    private let pageUp = Hotkey(code: UInt32(kVK_PageUp), modifiers: UInt32(controlKey))

    @MainActor
    func testLiveModifierPreviewAndValidation() throws {
        try withRuntime { runtime, _, _, _ in
            let model = runtime.model
            runtime.captureShortcut(for: .hold)
            let option = try XCTUnwrap(NSEvent.keyEvent(
                with: .flagsChanged, location: .zero, modifierFlags: .option, timestamp: 0,
                windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: UInt16(kVK_Option)
            ))
            runtime.receiveShortcutInput(try XCTUnwrap(ShortcutInput(event: option)))
            XCTAssertEqual(model.shortcutCapture?.mode, .hold)
            XCTAssertEqual(model.shortcutCapture?.preview, ["⌥", "主键"])
            XCTAssertTrue(model.shortcutStatus.contains("请再按"))
            runtime.receiveShortcutInput(.modifiers(0))
            XCTAssertTrue(model.shortcutStatus.contains("单独的修饰键"))

            stroke(Hotkey(code: UInt32(kVK_Space), modifiers: 0), in: runtime)
            XCTAssertTrue(model.shortcutStatus.contains("空格 需要搭配"))
            stroke(Hotkey(code: UInt32(kVK_Tab), modifiers: UInt32(cmdKey)), in: runtime)
            XCTAssertTrue(model.shortcutStatus.contains("macOS 用于切换应用"))
            stroke(Hotkey(code: UInt32.max, modifiers: UInt32(controlKey)), in: runtime)
            XCTAssertTrue(model.shortcutStatus.contains("无法识别该主键"))

            runtime.receiveShortcutInput(.down(functionKey, isRepeat: true))
            runtime.receiveShortcutInput(.up(functionKey.code))
            XCTAssertEqual(model.preferences.hold, Preferences().hold)
            runtime.receiveShortcutInput(.down(functionKey, isRepeat: false))
            runtime.receiveShortcutInput(.down(functionKey, isRepeat: true))
            runtime.receiveShortcutInput(.up(returnKey.code))
            XCTAssertEqual(model.shortcutCapture?.preview, ["F8"])
            XCTAssertEqual(model.preferences.hold, Preferences().hold)
            runtime.receiveShortcutInput(.up(functionKey.code))
            XCTAssertEqual(model.preferences.hold, functionKey)
            XCTAssertTrue(model.shortcutStatus.contains("已保存按住说话快捷键 F8"))
            XCTAssertNil(model.shortcutCapture)
        }
    }

    @MainActor
    func testCommandOptionWithLetterStoresThePhysicalChord() throws {
        try withRuntime { runtime, _, _, defaults in
            runtime.captureShortcut(for: .toggle)
            for type: NSEvent.EventType in [.keyDown, .keyUp] {
                let event = try XCTUnwrap(NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [.command, .option], timestamp: 0,
                    windowNumber: 0, context: nil, characters: "j", charactersIgnoringModifiers: "j",
                    isARepeat: false, keyCode: UInt16(kVK_ANSI_J)
                ))
                runtime.receiveShortcutInput(try XCTUnwrap(ShortcutInput(event: event)))
            }
            let shortcut = VoiceAppModel(defaults: defaults).preferences.toggle
            XCTAssertEqual(shortcut, Hotkey(code: UInt32(kVK_ANSI_J), modifiers: UInt32(cmdKey | optionKey)))
            XCTAssertEqual(Array(shortcut.keycaps.dropLast()), ["⌥", "⌘"])
            XCTAssertFalse(shortcut.label.contains("键码"))
            XCTAssertTrue(runtime.model.shortcutStatus.contains(shortcut.label))
        }
    }

    @MainActor
    func testRegisteredChordDoesNotStartDictationAndConflictKeepsStoredBinding() {
        withRuntime { runtime, keys, backend, defaults in
            let original = Preferences()
            let model = runtime.model
            backend.occupied.insert(returnKey)
            runtime.captureShortcut(for: .hold)

            let toggleID = backend.installed[original.toggle]!
            keys.deliver(toggleID, pressed: true)
            keys.deliver(toggleID, pressed: true)
            keys.deliver(toggleID, pressed: false)
            XCTAssertEqual(model.status, "就绪")
            XCTAssertTrue(model.shortcutStatus.contains("与另一项快捷键重复"))
            XCTAssertEqual(model.shortcutCapture?.mode, .hold)

            stroke(returnKey, in: runtime)
            XCTAssertTrue(model.shortcutStatus.contains("已被 macOS 或其他应用占用"))
            XCTAssertEqual(model.shortcutCapture?.mode, .hold)
            XCTAssertEqual(model.preferences, original)
            XCTAssertEqual(VoiceAppModel(defaults: defaults).preferences, original)
            XCTAssertEqual(Set(backend.installed.keys), [original.hold, original.toggle])

            stroke(pageUp, in: runtime)
            XCTAssertEqual(model.preferences.hold, pageUp)
            XCTAssertEqual(VoiceAppModel(defaults: defaults).preferences.hold, pageUp)
            XCTAssertEqual(Set(backend.installed.keys), [pageUp, original.toggle])
            XCTAssertNil(model.shortcutCapture)
        }
    }

    @MainActor
    func testCancellationAndRerecording() {
        withRuntime { runtime, _, backend, defaults in
            let model = runtime.model
            let original = Preferences()
            let exits: [() -> Void] = [
                { self.stroke(self.escape, in: runtime) },
                { runtime.cancelShortcutCapture() },
                { runtime.leaveSettingsPage(.setup) },
                { runtime.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification)) },
                { runtime.applicationDidResignActive(Notification(name: NSApplication.didResignActiveNotification)) },
                { runtime.windowWillClose(Notification(name: NSWindow.willCloseNotification)) }
            ]
            for exit in exits {
                runtime.captureShortcut(for: .hold)
                runtime.receiveShortcutInput(.down(returnKey, isRepeat: false))
                exit()
                runtime.receiveShortcutInput(.up(returnKey.code))
                XCTAssertNil(model.shortcutCapture)
                XCTAssertEqual(VoiceAppModel(defaults: defaults).preferences, original)
                XCTAssertEqual(Set(backend.installed.keys), [original.hold, original.toggle])
            }

            runtime.captureShortcut(for: .hold)
            runtime.receiveShortcutInput(.down(returnKey, isRepeat: false))
            runtime.captureShortcut(for: .toggle)
            runtime.receiveShortcutInput(.up(returnKey.code))
            stroke(pageUp, in: runtime)
            XCTAssertEqual(model.preferences.hold, original.hold)
            XCTAssertEqual(model.preferences.toggle, pageUp)
        }
    }

    @MainActor
    func testResetRollsBackStagedFirstDefaultOnSecondConflictThenSucceeds() {
        withRuntime { runtime, _, backend, defaults in
            runtime.captureShortcut(for: .hold)
            stroke(returnKey, in: runtime)
            runtime.captureShortcut(for: .toggle)
            stroke(pageUp, in: runtime)
            let edited = runtime.model.preferences
            let expected = Preferences()

            backend.occupied.insert(expected.toggle)
            runtime.resetShortcuts()
            XCTAssertEqual(runtime.model.preferences, edited)
            XCTAssertEqual(VoiceAppModel(defaults: defaults).preferences, edited)
            XCTAssertEqual(Set(backend.installed.keys), [returnKey, pageUp])
            XCTAssertTrue(runtime.model.shortcutStatus.contains("已保留当前快捷键"))

            backend.occupied.remove(expected.toggle)
            runtime.resetShortcuts()
            XCTAssertEqual(VoiceAppModel(defaults: defaults).preferences, expected)
            XCTAssertEqual(Set(backend.installed.keys), [expected.hold, expected.toggle])
            XCTAssertTrue(runtime.model.shortcutStatus.contains("已恢复默认快捷键"))
        }
    }

    @MainActor
    func testResetReusesRegisteredChordsWhenRolesWereExchanged() {
        let expected = Preferences()
        var reversed = expected
        reversed.hold = expected.toggle
        reversed.toggle = expected.hold
        withRuntime(preferences: reversed) { runtime, keys, backend, defaults in
            runtime.resetShortcuts()
            XCTAssertEqual(VoiceAppModel(defaults: defaults).preferences, expected)

            var presses: [InputHandoff.Mode] = []
            keys.didPress = { action, pressed in
                if case .dictation(let mode, _) = action, pressed { presses.append(mode) }
            }
            let id = backend.installed[expected.hold]!
            keys.deliver(id, pressed: true)
            keys.deliver(id, pressed: true)
            keys.deliver(id, pressed: false)
            keys.deliver(id, pressed: true)
            XCTAssertEqual(presses, [.hold, .hold])
        }
    }

    @MainActor
    func testExistingDuplicateCanBeRepairedWithoutDroppingOtherRole() {
        let original = Preferences()
        var duplicate = original
        duplicate.toggle = original.hold
        withRuntime(preferences: duplicate) { runtime, _, backend, defaults in
            runtime.captureShortcut(for: .hold)
            stroke(functionKey, in: runtime)
            let saved = VoiceAppModel(defaults: defaults).preferences
            XCTAssertEqual(saved.hold, functionKey)
            XCTAssertEqual(saved.toggle, original.hold)
            XCTAssertEqual(Set(backend.installed.keys), [functionKey, original.hold])
        }
    }

    @MainActor
    private func stroke(_ shortcut: Hotkey, in runtime: VoiceRuntime) {
        runtime.receiveShortcutInput(.down(shortcut, isRepeat: false))
        runtime.receiveShortcutInput(.up(shortcut.code))
    }

    @MainActor
    private func withRuntime(preferences: Preferences = Preferences(),
                             _ test: (VoiceRuntime, Hotkeys, RegistrationBackend, UserDefaults) throws -> Void) rethrows {
        let name = "ShimoVoiceTests.shortcut." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let model = VoiceAppModel(defaults: defaults)
        model.preferences = preferences
        let backend = RegistrationBackend()
        let keys = Hotkeys(register: backend.register)
        let runtime = VoiceRuntime(model: model, defaults: defaults, keys: keys)
        defer { runtime.cancelShortcutCapture() }
        try test(runtime, keys, backend, defaults)
    }

    @MainActor
    private final class RegistrationBackend {
        var occupied = Set<Hotkey>()
        var installed: [Hotkey: UInt32] = [:]

        func register(_ shortcut: Hotkey, id: UInt32) -> Hotkeys.Registration {
            guard !occupied.contains(shortcut), installed[shortcut] == nil else {
                return .failed(OSStatus(eventHotKeyExistsErr))
            }
            installed[shortcut] = id
            return .installed { [weak self] in self?.installed.removeValue(forKey: shortcut) }
        }
    }
}
