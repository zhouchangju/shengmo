import Foundation
import XCTest
@testable import ShimoCore

final class CompositionSafetyTests: XCTestCase {
    @MainActor
    private final class Editor: TextTarget {
        var selection = NSRange(location: 2, length: 0)
        var marked = NSRange(location: NSNotFound, length: 0)
        var isCurrent = true
        var reportsEntireMark = false
        var written: [String] = []
        var readsUntilFocusChange: Int?
        var writesAfterFocusChange = 0
        var text = ""

        func substring(in range: NSRange) -> NSAttributedString? {
            if let remaining = readsUntilFocusChange {
                if remaining == 0 {
                    marked = NSRange(location: NSNotFound, length: 0)
                    selection = NSRange(location: 99, length: 0)
                    return nil
                }
                readsUntilFocusChange = remaining - 1
            }
            return NSAttributedString(string: text)
        }

        func mark(_ value: String, selected: NSRange, replacing: NSRange) {
            record(value)
            marked = NSRange(location: 2, length: value.utf16.count)
            selection = reportsEntireMark ? marked : NSRange(location: 2 + selected.location, length: selected.length)
        }

        func insert(_ value: Any, replacing: NSRange) {
            record((value as? NSAttributedString)?.string ?? value as? String ?? "")
            marked = NSRange(location: NSNotFound, length: 0)
            selection = NSRange(location: 2 + text.utf16.count, length: 0)
        }

        private func record(_ value: String) {
            if selection.location == 99 { writesAfterFocusChange += 1 }
            text = value
            written.append(value)
        }
    }

    @MainActor
    func testIMKClientReportsTheMarkedRangeAsItsSelection() async throws {
        let editor = Editor()
        editor.reportsEntireMark = true
        let session = DictationSession()
        let id = try session.begin(target: editor, config: Preferences().snapshot { nil })
        session.listening(id)
        session.receive(.text("给他"), id: id)
        session.receive(.text("GitHub"), id: id)
        session.stop(id)
        session.receive(.completed("GitHub Actions"), id: id)
        XCTAssertEqual(editor.written, ["给他", "GitHub", "GitHub Actions"])
        XCTAssertEqual(session.phase, .idle)
    }

    @MainActor
    func testSelectionOutsideMarkedRangeStopsTheSession() async throws {
        let editor = Editor()
        let session = DictationSession()
        let id = try session.begin(target: editor, config: Preferences().snapshot { nil })
        session.listening(id)
        session.receive(.text("临时"), id: id)
        editor.selection = NSRange(location: 1, length: 1)
        session.receive(.completed("不应写入"), id: id)
        XCTAssertFalse(editor.written.contains("不应写入"))
        XCTAssertEqual(session.phase, .idle)
    }

    @MainActor
    func testLosingMarkedTextNeverRetargetsTheNextUpdate() async throws {
        let config = try Preferences().snapshot { nil }
        for update in [RecognitionEvent.text("下一段"), .completed("定稿")] {
            for remaining in 0...6 {
                let editor = Editor()
                let session = DictationSession()
                let id = try session.begin(target: editor, config: config)
                session.listening(id)
                session.receive(.text("首字"), id: id)
                XCTAssertEqual(editor.written, ["首字"])
                editor.readsUntilFocusChange = remaining
                session.receive(update, id: id)
                XCTAssertEqual(editor.writesAfterFocusChange, 0)
                if remaining == 0 {
                    XCTAssertEqual(session.phase, .idle)
                    XCTAssertEqual(editor.written, ["首字"])
                }
            }
        }
    }

    @MainActor
    func testEmptyRevisionCanBeCorrectedOverASelection() async throws {
        let editor = Editor()
        editor.text = "原文"
        editor.selection.length = 2
        let session = DictationSession()
        let id = try session.begin(target: editor, config: Preferences().snapshot { nil })
        session.listening(id)
        session.receive(.text("临时"), id: id)
        session.receive(.text(""), id: id)
        XCTAssertEqual(editor.text, "原文")
        XCTAssertEqual(session.phase, .listening)
        session.receive(.completed("确定"), id: id)
        XCTAssertEqual(editor.text, "确定")
        XCTAssertEqual(session.phase, .idle)
    }

    @MainActor
    func testFinalOnlyResultStillHasFirstTextAndTailLatency() async throws {
        let editor = Editor()
        let session = DictationSession()
        var measured = false
        session.onEnd = { _, _, committed, first, tail in
            measured = true
            XCTAssertTrue(committed)
            XCTAssertNotNil(first)
            XCTAssertNotNil(tail)
        }
        let id = try session.begin(target: editor, config: Preferences().snapshot { nil })
        session.listening(id)
        session.stop(id)
        session.receive(.completed("只有定稿"), id: id)
        XCTAssertEqual(editor.written, ["只有定稿"])
        XCTAssertTrue(measured)
    }
}

