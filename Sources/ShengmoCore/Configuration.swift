import Foundation

public let applicationID = "com.leozhou.inputmethod.ShimoVoice"

public enum Provider: String, CaseIterable, Codable, Identifiable {
    case apple, qwen, fun, doubao

    public var id: Self { self }
    public var maximumListenSeconds: Int { self == .apple ? 55 : 120 }
    public var label: String {
        switch self {
        case .apple: "Apple 本机"
        case .qwen: "阿里云 · 千问语音"
        case .fun: "阿里云 · Fun-ASR"
        case .doubao: "火山引擎 · 豆包语音 2.0"
        }
    }
}

public enum AliRegion: String, CaseIterable, Codable {
    case beijing = "cn-beijing"
    case singapore = "ap-southeast-1"
    public var label: String { self == .beijing ? "北京" : "新加坡" }
}

public enum DoubaoResource: String, CaseIterable, Codable {
    case duration = "volc.seedasr.sauc.duration"
    case concurrent = "volc.seedasr.sauc.concurrent"
}

public enum AppleLanguage: String, CaseIterable, Codable {
    case chinese = "zh-CN"
    case english = "en-US"
    public var label: String { self == .chinese ? "普通话" : "英语（美国）" }
}

public struct Hotkey: Hashable, Codable {
    public var code: UInt32
    public var modifiers: UInt32

    public init(code: UInt32, modifiers: UInt32) {
        self.code = code
        self.modifiers = modifiers
    }
}

public struct WordList: Identifiable, Codable, Equatable {
    public var id = UUID()
    public var name: String
    public var words = ""
    public var funVocabularyID = ""

    public init(name: String) { self.name = name }
}

public struct Vocabulary {
    public static let maxWords = 100
    public static let maxWordLength = 40
    public let words: [String]
    public let invalid: Int
    public let overLimit: Int

    static func isValidWord(_ word: String) -> Bool {
        !word.isEmpty && word.count <= maxWordLength && word.rangeOfCharacter(from: .controlCharacters) == nil
    }

    fileprivate init(project: String, common: String) {
        var seen = Set<String>()
        var valid: [String] = []
        var invalidCount = 0
        for line in (project + "\n" + common).split(whereSeparator: \.isNewline) {
            let word = line.trimmingCharacters(in: .whitespaces)
            guard !word.isEmpty else { continue }
            guard Self.isValidWord(word) else {
                invalidCount += 1
                continue
            }
            if seen.insert(word).inserted { valid.append(word) }
        }
        words = Array(valid.prefix(Self.maxWords))
        invalid = invalidCount
        overLimit = max(0, valid.count - Self.maxWords)
    }
}

public struct Preferences: Codable, Equatable {
    public var provider = Provider.apple
    public var appleLanguage = AppleLanguage.chinese
    public var workspace = ""
    public var region = AliRegion.beijing
    public var doubaoResource = DoubaoResource.duration
    public var polish = false
    public var sendDictionaryToCloud = false
    public var words = ""
    public var rules = ""
    public var lists: [WordList] = []
    public var activeList: UUID?
    public var hold = Hotkey(code: 49, modifiers: 0x1800)
    public var toggle = Hotkey(code: 49, modifiers: 0x1A00)

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        provider = try values.decode(Provider.self, forKey: .provider)
        appleLanguage = try values.decode(AppleLanguage.self, forKey: .appleLanguage)
        workspace = try values.decode(String.self, forKey: .workspace)
        region = try values.decode(AliRegion.self, forKey: .region)
        doubaoResource = try values.decode(DoubaoResource.self, forKey: .doubaoResource)
        polish = try values.decode(Bool.self, forKey: .polish)
        sendDictionaryToCloud = try values.decodeIfPresent(Bool.self, forKey: .sendDictionaryToCloud) ?? false
        words = try values.decode(String.self, forKey: .words)
        rules = try values.decode(String.self, forKey: .rules)
        lists = try values.decode([WordList].self, forKey: .lists)
        activeList = try values.decodeIfPresent(UUID.self, forKey: .activeList)
        hold = try values.decode(Hotkey.self, forKey: .hold)
        toggle = try values.decode(Hotkey.self, forKey: .toggle)
    }

    public var selectedList: WordList? { lists.first { $0.id == activeList } }

    public var vocabulary: Vocabulary { Vocabulary(project: selectedList?.words ?? "", common: words) }

    public func snapshot(key: () throws -> String?) throws -> RecognitionConfiguration {
        let backend: Backend
        if provider == .apple {
            backend = .apple(appleLanguage)
        } else {
            guard let secret = try key(), !secret.isEmpty else {
                throw VoiceError("请在设置中保存\(provider.label)的 API Key。")
            }
            if provider == .doubao {
                backend = .doubao(key: secret, resource: doubaoResource)
            } else {
                let id = workspace.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let host: String
                if id.isEmpty || id == "default" {
                    guard region == .beijing else { throw VoiceError("新加坡地域需要填写百炼业务空间 ID。") }
                    host = "dashscope.aliyuncs.com"
                } else {
                    guard id.range(of: "^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$",
                                   options: .regularExpression) != nil else {
                        throw VoiceError("请填写有效的百炼业务空间 ID。")
                    }
                    host = "\(id).\(region.rawValue).maas.aliyuncs.com"
                }
                guard let url = URL(string: "wss://\(host)/api-ws/v1/inference") else {
                    throw VoiceError("百炼接口地址无效。")
                }
                backend = provider == .qwen
                    ? .qwen(url: url, key: secret, polish: polish)
                    : .fun(url: url, key: secret, vocabularyID: sendDictionaryToCloud
                        ? selectedList?.funVocabularyID.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        : "")
            }
        }
        let hotwords = provider == .apple || sendDictionaryToCloud ? vocabulary.words : []
        return RecognitionConfiguration(backend: backend, hotwords: hotwords,
                                        replacements: Replacements(rules))
    }
}

public enum Backend {
    case apple(AppleLanguage)
    case qwen(url: URL, key: String, polish: Bool)
    case fun(url: URL, key: String, vocabularyID: String)
    case doubao(key: String, resource: DoubaoResource)

    public var provider: Provider {
        switch self {
        case .apple: .apple
        case .qwen: .qwen
        case .fun: .fun
        case .doubao: .doubao
        }
    }
}

public struct RecognitionConfiguration {
    public let backend: Backend
    public let hotwords: [String]
    public let replacements: Replacements
}

public struct Replacements {
    private let values: [String: String]
    private let expression: NSRegularExpression?

    public init(_ lines: String) {
        var rules: [String: String] = [:]
        for line in lines.split(whereSeparator: \.isNewline) {
            guard let separator = line.range(of: "=>") else { continue }
            let from = line[..<separator.lowerBound].trimmingCharacters(in: .whitespaces)
            guard !from.isEmpty else { continue }
            rules[from] = line[separator.upperBound...].trimmingCharacters(in: .whitespaces)
        }
        let literals = rules.keys.sorted {
            $0.utf16.count == $1.utf16.count ? $0 < $1 : $0.utf16.count > $1.utf16.count
        }.map { rule in
            let word = "[\\p{Latin}0-9_]"
            let first = rule.prefix(1).range(of: "^" + word, options: .regularExpression) != nil
            let last = rule.suffix(1).range(of: "^" + word, options: .regularExpression) != nil
            return (first ? "(?<!\(word))" : "") + NSRegularExpression.escapedPattern(for: rule)
                + (last ? "(?!\(word))" : "")
        }
        values = rules
        expression = literals.isEmpty ? nil : try? NSRegularExpression(pattern: literals.joined(separator: "|"))
    }

    public func apply(_ input: String) -> String {
        guard let expression else { return input }
        let original = input as NSString
        let result = NSMutableString(string: input)
        let matches = expression.matches(in: input, range: NSRange(location: 0, length: original.length))
        for match in matches.reversed() {
            if let replacement = values[original.substring(with: match.range)] {
                result.replaceCharacters(in: match.range, with: replacement)
            }
        }
        return result as String
    }
}

public struct VoiceError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum RecognitionEvent: Equatable {
    case text(String)
    case completed(String)
    case failed(String)
}
