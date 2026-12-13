import XCTest
import ShengmoCore

final class WordEntriesTests: XCTestCase {
    func testAddingKeepsExistingSpellingWhitespaceAndSeparators() throws {
        let source = "  GitHub Actions \r\n\r\nSwift  "
        XCTAssertEqual(Array(try WordEntries(source).adding("  macOS  ").utf8),
                       Array((source + "\r\nmacOS").utf8))
        XCTAssertEqual(try WordEntries("Swift\r\n").adding("API"), "Swift\r\nAPI")
        XCTAssertEqual(try WordEntries("").adding("API"), "API")
    }

    func testDeletingAFilteredDuplicateOnlyRemovesItsOwnLine() {
        let source = "  API  \r\n\r\nSwift\nAPI\u{2028}JSON "
        let words = WordEntries(source)
        XCTAssertEqual(words.entries.map(\.word), ["API", "Swift", "API", "JSON"])
        XCTAssertEqual(words.entries.map(\.line), [1, 3, 4, 5])
        XCTAssertEqual(Array(words.deleting(line: 4).utf8), Array("  API  \r\n\r\nSwift\nJSON ".utf8))
        XCTAssertEqual(words.deleting(line: 5), "  API  \r\n\r\nSwift\nAPI")
        XCTAssertEqual(words.deleting(line: 2), source)
        XCTAssertEqual(words.deleting(line: 0), source)
        XCTAssertEqual(WordEntries("API").deleting(line: 1), "")
    }

    func testEntryValidationUsesTheVocabularyRules() throws {
        let overlong = String(repeating: "字", count: 41)
        let words = WordEntries("Swift\n带\t控制字符\n\(overlong)")
        XCTAssertEqual(words.entries.map(\.isValid), [true, false, false])
        for (draft, error): (String, WordEntries.AdditionError) in [
            ("   ", .empty),
            ("API\r\nHTTP", .multipleLines),
            (overlong, .tooLong),
            ("a\tbc", .controlCharacter),
            (" Swift ", .duplicate),
        ] {
            XCTAssertThrowsError(try words.adding(draft)) { thrown in
                XCTAssertEqual(thrown as? WordEntries.AdditionError, error)
            }
        }
        XCTAssertTrue(try words.adding("swift").hasSuffix("\nswift"))
    }

    func testEditsAllowOverflowAndKeepProjectPriorityAndMetadata() throws {
        var preferences = Preferences()
        var project = WordList(name: "发布")
        project.words = "GitHub Actions"
        project.funVocabularyID = "fixture-id"
        preferences.lists = [project]
        preferences.activeList = project.id
        preferences.words = (1...100).map { "词\($0)" }.joined(separator: "\n")
        preferences.words = try WordEntries(preferences.words).adding("HTTP")
        XCTAssertEqual(preferences.selectedList, project)
        XCTAssertEqual(preferences.vocabulary.words.first, "GitHub Actions")
        XCTAssertEqual(preferences.vocabulary.words.last, "词99")
        XCTAssertEqual(preferences.vocabulary.overLimit, 2)
        XCTAssertTrue(preferences.words.hasSuffix("\nHTTP"))
    }
}
