import Foundation
import XCTest
@testable import ShengmoCore

final class CompositionSafetyTests: XCTestCase {
    @MainActor
    private final class Editor: TextTarget {
        var selection = NSRange(location: 2, length: 0)
        var marked = NSRange(location: NSNotFound, length: 0)
        var isCurrent = true
        var reportsEntireMark = false
        var supportsRelativeMark = false
        var usesInlineComposition = false
        var markedTextReadback: MarkedTextReadback {
            if usesInlineComposition { return .inlineOnly }
            return supportsRelativeMark ? .relativeIfUnreadable : .document
        }
        var reportedSelectionOrigin: Int?
        var staleSubstring: String?
        var hidesText = false
        var replacementRanges: [NSRange] = []
        var written: [String] = []
        var readsUntilFocusChange: Int?
        var writesAfterFocusChange = 0
        var text = ""

        func substring(in range: NSRange) -> NSAttributedString? {
            if hidesText { return nil }
            if let staleSubstring { return NSAttributedString(string: staleSubstring) }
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
            replacementRanges.append(replacing)
            record(value)
            let start = supportsRelativeMark ? 0 : 2
            marked = NSRange(location: start, length: value.utf16.count)
            selection = reportsEntireMark ? marked : NSRange(location: start + selected.location, length: selected.length)
            if let reportedSelectionOrigin { selection.location = reportedSelectionOrigin }
        }

        func insert(_ value: Any, replacing: NSRange) {
            replacementRanges.append(replacing)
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
    func testInlineEditorRevisesInsideExistingTextWithoutReplacingTheSuffix() async throws {
        let editor = Editor()
        editor.usesInlineComposition = true
        editor.reportsEntireMark = true
        editor.staleSubstring = "后文"
        let session = DictationSession()
        let id = try session.begin(target: editor, config: Preferences().snapshot { nil })
        session.listening(id)
        session.receive(.text("好的"), id: id)
        editor.hidesText = true
        session.receive(.text("好的，这个是 GitHub"), id: id)
        session.stop(id)
        session.receive(.completed("好的，这个是 GitHub Actions。"), id: id)
        XCTAssertEqual(editor.written, ["好的", "好的，这个是 GitHub", "好的，这个是 GitHub Actions。"])
        XCTAssertEqual(editor.replacementRanges, Array(repeating: NSRange(location: NSNotFound, length: 0), count: 3))
    }

    @MainActor
    func testInlineEditorReportsDocumentOffsetOnlyAfterSecondRevision() async throws {
        let editor = Editor()
        editor.selection = NSRange(location: 0, length: 0)
        editor.usesInlineComposition = true
        editor.supportsRelativeMark = true
        editor.reportsEntireMark = true
        editor.hidesText = true
        let session = DictationSession()
        let id = try session.begin(target: editor, config: Preferences().snapshot { nil })
        session.listening(id)
        session.receive(.text("好的"), id: id)
        editor.reportedSelectionOrigin = 2
        session.receive(.text("好的这个"), id: id)
        session.receive(.text("好的，这个是"), id: id)
        session.receive(.completed("完成"), id: id)
        XCTAssertEqual(editor.written, ["好的", "好的这个", "好的，这个是", "完成"])
    }

    @MainActor
    func testInlineEditorCanCancelOverAnExistingVerifiedSelection() async throws {
        let editor = Editor()
        editor.selection.length = 2
        editor.usesInlineComposition = true
        editor.reportsEntireMark = true
        editor.staleSubstring = "选中"
        let session = DictationSession()
        let id = try session.begin(target: editor, config: Preferences().snapshot { nil })
        session.listening(id)
        session.receive(.text("好的"), id: id)
        session.receive(.text("好的，这个是"), id: id)
        session.cancel()
        XCTAssertEqual(editor.written, ["好的", "好的，这个是", "选中"])
        XCTAssertTrue(editor.replacementRanges.allSatisfy { $0.location == NSNotFound })
    }

    @MainActor
    func testZeroOffsetRemainsLockedAfterTheSecondInlineRevision() async throws {
        let editor = Editor()
        editor.selection = NSRange(location: 0, length: 0)
        editor.usesInlineComposition = true
        editor.supportsRelativeMark = true
        editor.reportsEntireMark = true
        editor.hidesText = true
        let session = DictationSession()
        let id = try session.begin(target: editor, config: Preferences().snapshot { nil })
        session.listening(id)
        session.receive(.text("首字"), id: id)
        session.receive(.text("首字回改"), id: id)
        XCTAssertEqual(session.phase, .listening)
        editor.reportedSelectionOrigin = 9
        session.receive(.text("位置变化"), id: id)
        session.receive(.completed("不应写入"), id: id)
        XCTAssertEqual(editor.written, ["首字", "首字回改", "位置变化"])
    }

    @MainActor
    func testInlineEditorNeverFollowsAnUnrelatedMarkOrSelection() async throws {
        let changes: [(Editor) -> Void] = [
            { $0.selection.location += 1 }, { $0.marked.location += 1 },
            { $0.isCurrent = false }, { $0.selection.length = 0 }
        ]
        for change in changes {
            let editor = Editor()
            editor.usesInlineComposition = true
            editor.reportsEntireMark = true
            editor.hidesText = true
            let session = DictationSession()
            let id = try session.begin(target: editor, config: Preferences().snapshot { nil })
            session.listening(id)
            session.receive(.text("好的"), id: id)
            XCTAssertEqual(session.phase, .listening)
            change(editor)
            session.receive(.completed("不应写入"), id: id)
            XCTAssertEqual(editor.written, ["好的"])
            XCTAssertEqual(session.phase, .idle)
        }
    }

    @MainActor
    func testCompositionRelativeClientNeverOverwritesTheStartOfTheDocument() async throws {
        let editor = Editor()
        editor.selection = NSRange(location: 0, length: 0)
        editor.reportsEntireMark = true
        editor.supportsRelativeMark = true
        editor.hidesText = true
        let session = DictationSession()
        let id = try session.begin(target: editor, config: Preferences().snapshot { nil })
        session.listening(id)
        session.receive(.text("给他"), id: id)
        session.receive(.text("GitHub"), id: id)
        session.receive(.completed("GitHub Actions"), id: id)
        XCTAssertEqual(editor.written, ["给他", "GitHub", "GitHub Actions"])
        XCTAssertEqual(editor.replacementRanges, Array(repeating: NSRange(location: NSNotFound, length: 0), count: 3))
    }

    @MainActor
    func testRelativeCompositionDoesNotClearADifferentFocusOrSelection() async throws {
        for losesFocus in [true, false] {
            let editor = Editor()
            editor.selection = NSRange(location: 0, length: 0)
            editor.reportsEntireMark = true
            editor.supportsRelativeMark = true
            editor.hidesText = true
            let session = DictationSession()
            let id = try session.begin(target: editor, config: Preferences().snapshot { nil })
            session.listening(id)
            session.receive(.text("语音"), id: id)
            editor.hidesText = false
            if losesFocus { editor.isCurrent = false }
            else { editor.selection = NSRange(location: 1, length: 1) }
            session.cancel()
            XCTAssertEqual(editor.written, ["语音"])
            XCTAssertEqual(session.phase, .idle)
        }
    }

    @MainActor
    func testLosingReadableDocumentTextStopsUpdatesEvenAtOffsetZero() async throws {
        let editor = Editor()
        editor.selection = NSRange(location: 0, length: 0)
        editor.reportsEntireMark = true
        editor.supportsRelativeMark = true
        let session = DictationSession()
        let id = try session.begin(target: editor, config: Preferences().snapshot { nil })
        session.listening(id)
        session.receive(.text("第一段"), id: id)
        editor.hidesText = true
        session.receive(.completed("禁止写入"), id: id)
        XCTAssertEqual(editor.written, ["第一段"])
        XCTAssertEqual(session.phase, .idle)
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

