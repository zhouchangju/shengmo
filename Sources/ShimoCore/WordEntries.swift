import Foundation

/// Edits one line at a time without reserializing the rest of the saved text.
public struct WordEntries {
    public struct Entry: Identifiable {
        public let line: Int
        public let word: String
        public var id: Int { line }
        public var isValid: Bool { Vocabulary.isValidWord(word) }
    }

    public enum AdditionError: Error, Equatable {
        case empty, multipleLines, tooLong, controlCharacter, duplicate
    }

    private let source: String
    private let lines: [Substring]
    public let entries: [Entry]

    public init(_ source: String) {
        self.source = source
        lines = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        entries = lines.enumerated().compactMap { offset, line in
            let word = line.trimmingCharacters(in: .whitespaces)
            return word.isEmpty ? nil : Entry(line: offset + 1, word: word)
        }
    }

    public func adding(_ input: String) throws -> String {
        guard !input.contains(where: \.isNewline) else { throw AdditionError.multipleLines }
        let word = input.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { throw AdditionError.empty }
        guard word.count <= Vocabulary.maxWordLength else { throw AdditionError.tooLong }
        guard Vocabulary.isValidWord(word) else { throw AdditionError.controlCharacter }
        guard !entries.contains(where: { $0.word == word }) else { throw AdditionError.duplicate }

        if source.isEmpty || source.last?.isNewline == true { return source + word }
        let separator = source.last(where: \.isNewline) ?? "\n"
        return source + String(separator) + word
    }

    public func deleting(line: Int) -> String {
        guard entries.contains(where: { $0.line == line }) else { return source }
        let target = lines[line - 1]
        var lower = target.startIndex
        var upper = target.endIndex
        if upper < source.endIndex {
            upper = source.index(after: upper)
        } else if lower > source.startIndex {
            lower = source.index(before: lower)
        }
        var result = source
        result.removeSubrange(lower..<upper)
        return result
    }
}
