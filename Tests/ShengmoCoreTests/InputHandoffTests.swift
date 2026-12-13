import XCTest
@testable import ShengmoCore

final class InputHandoffTests: XCTestCase {
    private let doubao = "com.bytedance.inputmethod.doubaoime.pinyin"

    func testHoldReleaseBeforeActivationReturnsLateSelectionWithoutStarting() {
        var handoff = InputHandoff()
        let operation = InputHandoff.Operation(mode: .hold, originalID: doubao)
        handoff.start(operation)

        XCTAssertTrue(handoff.stops(.hold, pressed: false))
        XCTAssertTrue(handoff.end(operation.id))
        XCTAssertFalse(handoff.activate(operation.id, selection: .shengmo, matchingClient: true))
        XCTAssertEqual(handoff.resolveReturn(operation.id, selection: .original), .waitForSelection)
        XCTAssertEqual(handoff.resolveReturn(operation.id, selection: .shengmo), .returnSource)
        XCTAssertNotNil(handoff.operation)
        XCTAssertEqual(handoff.resolveReturn(operation.id, selection: .shengmo), .none)
        handoff.completeRestore(operation.id)
        XCTAssertNil(handoff.operation)
    }

    func testActivationRequiresNewMatchingClientAndCurrentShengmoSelection() {
        var handoff = InputHandoff()
        let operation = InputHandoff.Operation(mode: .toggle, originalID: doubao)
        handoff.start(operation)

        XCTAssertFalse(handoff.activate(UUID(), selection: .shengmo, matchingClient: true))
        XCTAssertFalse(handoff.activate(operation.id, selection: .original, matchingClient: true))
        XCTAssertFalse(handoff.activate(operation.id, selection: .shengmo, matchingClient: false))
        XCTAssertTrue(handoff.activate(operation.id, selection: .shengmo, matchingClient: true))
        XCTAssertTrue(handoff.stops(.toggle, pressed: true))
        XCTAssertFalse(handoff.stops(.hold, pressed: false))
        handoff.finish(operation.id)
        XCTAssertFalse(handoff.stops(.toggle, pressed: true))
        XCTAssertTrue(handoff.end(operation.id))
        XCTAssertEqual(handoff.resolveReturn(operation.id, selection: .shengmo), .returnSource)
    }

    func testManualSelectionRevokesReturnEvenIfCurrentSourceChangesAgain() {
        for selected in [InputHandoff.Selection.original, .other] {
            var handoff = InputHandoff()
            let operation = InputHandoff.Operation(mode: .toggle, originalID: doubao)
            handoff.start(operation)
            XCTAssertTrue(handoff.activate(operation.id, selection: .shengmo, matchingClient: true))
            XCTAssertTrue(handoff.sourceChanged(selected, id: operation.id))
            XCTAssertFalse(handoff.sourceChanged(.shengmo, id: operation.id))
            XCTAssertTrue(handoff.end(operation.id))
            XCTAssertEqual(handoff.resolveReturn(operation.id, selection: .shengmo), .none)
            XCTAssertNil(handoff.operation)
        }
    }

    func testOtherSourceSelectedDuringTeardownStaysSelected() {
        var handoff = InputHandoff()
        let operation = InputHandoff.Operation(mode: .hold, originalID: doubao)
        handoff.start(operation)
        XCTAssertTrue(handoff.activate(operation.id, selection: .shengmo, matchingClient: true))
        XCTAssertTrue(handoff.end(operation.id))
        XCTAssertEqual(handoff.resolveReturn(operation.id, selection: .other), .completed)
        XCTAssertNil(handoff.operation)
    }

    func testOldActivationAndTeardownCannotAffectLaterOperation() {
        var handoff = InputHandoff()
        let old = InputHandoff.Operation(mode: .hold, originalID: doubao)
        handoff.start(old)
        XCTAssertTrue(handoff.end(old.id))
        XCTAssertEqual(handoff.resolveReturn(old.id, selection: .original, expired: true), .completed)

        let new = InputHandoff.Operation(mode: .toggle, originalID: "com.apple.keylayout.ABC")
        handoff.start(new)
        XCTAssertFalse(handoff.activate(old.id, selection: .shengmo, matchingClient: true))
        XCTAssertFalse(handoff.sourceChanged(.other, id: old.id))
        XCTAssertFalse(handoff.end(old.id))
        XCTAssertEqual(handoff.resolveReturn(old.id, selection: .shengmo), .none)
        handoff.completeRestore(old.id)
        XCTAssertEqual(handoff.operation, new)
        XCTAssertTrue(handoff.activate(new.id, selection: .shengmo, matchingClient: true))
    }

    func testDirectTrialOrManualShengmoDoesNotBorrowSource() {
        var handoff = InputHandoff()
        let operation = InputHandoff.Operation(mode: .toggle)
        handoff.start(operation)
        XCTAssertTrue(handoff.stops(.toggle, pressed: true))
        XCTAssertTrue(handoff.end(operation.id))
        XCTAssertEqual(handoff.resolveReturn(operation.id, selection: .shengmo), .none)
        XCTAssertNil(handoff.operation)
    }

    func testRejectedSelectionDoesNotTakeOverManualShengmoSelection() {
        var handoff = InputHandoff()
        let operation = InputHandoff.Operation(mode: .hold, originalID: doubao)
        handoff.start(operation)
        XCTAssertTrue(handoff.end(operation.id, canRestore: false))
        XCTAssertEqual(handoff.resolveReturn(operation.id, selection: .shengmo), .none)
        XCTAssertNil(handoff.operation)
    }
}
