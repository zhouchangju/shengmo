import XCTest
@testable import ShimoCore

final class InputHandoffTests: XCTestCase {
    private let doubao = "com.bytedance.inputmethod.doubaoime.pinyin"

    func testHoldReleaseBeforeActivationReturnsLateSelectionWithoutStarting() {
        var handoff = InputHandoff()
        let operation = InputHandoff.Operation(mode: .hold, originalID: doubao)
        handoff.start(operation)

        XCTAssertTrue(handoff.stops(.hold, pressed: false))
        XCTAssertTrue(handoff.end(operation.id))
        XCTAssertFalse(handoff.activate(operation.id, selection: .shimo, matchingClient: true))
        XCTAssertEqual(handoff.resolveReturn(operation.id, selection: .original), .waitForSelection)
        XCTAssertEqual(handoff.resolveReturn(operation.id, selection: .shimo), .returnSource)
        XCTAssertNotNil(handoff.operation)
        XCTAssertEqual(handoff.resolveReturn(operation.id, selection: .shimo), .none)
        handoff.completeRestore(operation.id)
        XCTAssertNil(handoff.operation)
    }

    func testActivationRequiresNewMatchingClientAndCurrentShimoSelection() {
        var handoff = InputHandoff()
        let operation = InputHandoff.Operation(mode: .toggle, originalID: doubao)
        handoff.start(operation)

        XCTAssertFalse(handoff.activate(UUID(), selection: .shimo, matchingClient: true))
        XCTAssertFalse(handoff.activate(operation.id, selection: .original, matchingClient: true))
        XCTAssertFalse(handoff.activate(operation.id, selection: .shimo, matchingClient: false))
        XCTAssertTrue(handoff.activate(operation.id, selection: .shimo, matchingClient: true))
        XCTAssertTrue(handoff.stops(.toggle, pressed: true))
        XCTAssertFalse(handoff.stops(.hold, pressed: false))
        handoff.finish(operation.id)
        XCTAssertFalse(handoff.stops(.toggle, pressed: true))
        XCTAssertTrue(handoff.end(operation.id))
        XCTAssertEqual(handoff.resolveReturn(operation.id, selection: .shimo), .returnSource)
    }

    func testManualSelectionRevokesReturnEvenIfCurrentSourceChangesAgain() {
        for selected in [InputHandoff.Selection.original, .other] {
            var handoff = InputHandoff()
            let operation = InputHandoff.Operation(mode: .toggle, originalID: doubao)
            handoff.start(operation)
            XCTAssertTrue(handoff.activate(operation.id, selection: .shimo, matchingClient: true))
            XCTAssertTrue(handoff.sourceChanged(selected, id: operation.id))
            XCTAssertFalse(handoff.sourceChanged(.shimo, id: operation.id))
            XCTAssertTrue(handoff.end(operation.id))
            XCTAssertEqual(handoff.resolveReturn(operation.id, selection: .shimo), .none)
            XCTAssertNil(handoff.operation)
        }
    }

    func testOtherSourceSelectedDuringTeardownStaysSelected() {
        var handoff = InputHandoff()
        let operation = InputHandoff.Operation(mode: .hold, originalID: doubao)
        handoff.start(operation)
        XCTAssertTrue(handoff.activate(operation.id, selection: .shimo, matchingClient: true))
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
        XCTAssertFalse(handoff.activate(old.id, selection: .shimo, matchingClient: true))
        XCTAssertFalse(handoff.sourceChanged(.other, id: old.id))
        XCTAssertFalse(handoff.end(old.id))
        XCTAssertEqual(handoff.resolveReturn(old.id, selection: .shimo), .none)
        handoff.completeRestore(old.id)
        XCTAssertEqual(handoff.operation, new)
        XCTAssertTrue(handoff.activate(new.id, selection: .shimo, matchingClient: true))
    }

    func testDirectTrialOrManualShimoDoesNotBorrowSource() {
        var handoff = InputHandoff()
        let operation = InputHandoff.Operation(mode: .toggle)
        handoff.start(operation)
        XCTAssertTrue(handoff.stops(.toggle, pressed: true))
        XCTAssertTrue(handoff.end(operation.id))
        XCTAssertEqual(handoff.resolveReturn(operation.id, selection: .shimo), .none)
        XCTAssertNil(handoff.operation)
    }

    func testRejectedSelectionDoesNotTakeOverManualShimoSelection() {
        var handoff = InputHandoff()
        let operation = InputHandoff.Operation(mode: .hold, originalID: doubao)
        handoff.start(operation)
        XCTAssertTrue(handoff.end(operation.id, canRestore: false))
        XCTAssertEqual(handoff.resolveReturn(operation.id, selection: .shimo), .none)
        XCTAssertNil(handoff.operation)
    }
}
