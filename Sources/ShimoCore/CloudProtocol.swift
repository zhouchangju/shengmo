import Foundation

public enum CloudFrame: Equatable {
    case text(String), binary(Data)
}

public enum CloudUpdate: Equatable {
    case ready
    case recognition(RecognitionEvent)
}

public struct CloudProtocol {
    private let config: RecognitionConfiguration
    private let taskID: UUID
    private var sentences: [Int: Sentence] = [:]
    private var doubaoText = ""
    private var lastSequence: Int64 = 0
    private var finished = false

    public init(config: RecognitionConfiguration, taskID: UUID) {
        self.config = config
        self.taskID = taskID
    }

    public var chunkBytes: Int { config.backend.provider == .doubao ? 6_400 : 3_200 }
    public var readyAfterStart: Bool { config.backend.provider == .doubao }

    public func request() throws -> URLRequest {
        var request: URLRequest
        switch config.backend {
        case .qwen(let url, let key, _), .fun(let url, let key, _):
            request = URLRequest(url: url, timeoutInterval: 8)
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case .doubao(let key, let resource):
            guard let url = URL(string: "wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_async") else {
                throw VoiceError("豆包接口地址无效。")
            }
            request = URLRequest(url: url, timeoutInterval: 8)
            request.setValue(key, forHTTPHeaderField: "X-Api-Key")
            request.setValue(resource.rawValue, forHTTPHeaderField: "X-Api-Resource-Id")
            request.setValue(taskID.uuidString.lowercased(), forHTTPHeaderField: "X-Api-Request-Id")
            request.setValue(taskID.uuidString.lowercased(), forHTTPHeaderField: "X-Api-Connect-Id")
            request.setValue("-1", forHTTPHeaderField: "X-Api-Sequence")
        case .apple:
            throw VoiceError("本机识别不使用网络接口。")
        }
        return request
    }

    public func start() throws -> CloudFrame {
        var parameters: [String: Any] = ["format": "pcm", "sample_rate": 16_000]
        var input: [String: Any] = [:]
        let model: String
        switch config.backend {
        case .qwen(_, _, let polish):
            model = "qwen-audio-3.1-asr-flash-message"
            parameters["intermediate_result_enabled"] = true
            parameters["disfluency_removal_enabled"] = polish
            parameters["vad_model"] = "near_meeting_16k"
            if !config.hotwords.isEmpty {
                parameters["vocabulary"] = Dictionary(uniqueKeysWithValues: config.hotwords.map { ($0, 4) })
            }
        case .fun(_, _, let vocabularyID):
            model = "fun-asr-realtime"
            if !vocabularyID.isEmpty { parameters["vocabulary_id"] = vocabularyID }
            if !config.hotwords.isEmpty {
                let terms = String(config.hotwords.joined(separator: "、").prefix(400))
                input["context"] = [["role": "user", "content": [["type": "input_text", "text": terms]]]]
            }
        case .doubao:
            var recognition: [String: Any] = [
                "model_name": "bigmodel", "result_type": "full", "enable_itn": true,
                "enable_punc": true, "show_utterances": true
            ]
            if !config.hotwords.isEmpty {
                let context = try json(["hotwords": config.hotwords.map { ["word": $0] }])
                recognition["corpus"] = ["context": context]
            }
            let body = try JSONSerialization.data(withJSONObject: [
                "user": ["uid": "ShimoVoice"],
                "audio": ["format": "pcm", "codec": "raw", "rate": 16_000, "bits": 16, "channel": 1],
                "request": recognition
            ])
            return .binary(Self.volcFrame(kind: 1, flags: 0, serialization: 1, payload: body))
        case .apple:
            throw VoiceError("本机识别不使用网络接口。")
        }
        return try aliCommand("run-task", payload: [
            "task_group": "audio", "task": "asr", "function": "recognition", "model": model,
            "parameters": parameters, "input": input
        ])
    }

    public func audio(_ pcm: Data) -> CloudFrame {
        if config.backend.provider == .doubao {
            return .binary(Self.volcFrame(kind: 2, flags: 0, serialization: 0, payload: pcm))
        }
        return .binary(pcm)
    }

    public func finish(tail: Data) throws -> [CloudFrame] {
        if config.backend.provider == .doubao {
            return [.binary(Self.volcFrame(kind: 2, flags: 2, serialization: 0, payload: tail))]
        }
        let command = try aliCommand("finish-task", payload: ["input": [:] as [String: String]])
        return tail.isEmpty ? [command] : [audio(tail), command]
    }

    public mutating func receive(_ frame: CloudFrame) throws -> [CloudUpdate] {
        guard !finished else { return [] }
        switch (config.backend.provider, frame) {
        case (.doubao, .binary(let bytes)):
            return try receiveDoubao(bytes)
        case (.qwen, .text(let text)), (.fun, .text(let text)):
            return try receiveAli(Data(text.utf8))
        default:
            throw VoiceError("识别服务返回了无法读取的消息。")
        }
    }

    private func json(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    private func aliCommand(_ action: String, payload: [String: Any]) throws -> CloudFrame {
        .text(try json([
            "header": ["action": action, "task_id": taskID.uuidString.lowercased(), "streaming": "duplex"],
            "payload": payload
        ]))
    }

    private struct Sentence: Decodable {
        let sentence_id: Int
        let text: String
        let sentence_end: Bool?
        let heartbeat: Bool?
    }

    private struct AliMessage: Decodable {
        struct Header: Decodable {
            let task_id: String
            let event: String
            let error_code: String?
        }
        struct Payload: Decodable {
            struct Output: Decodable { let sentence: Sentence? }
            let output: Output?
        }
        let header: Header
        let payload: Payload?
    }

    private mutating func receiveAli(_ data: Data) throws -> [CloudUpdate] {
        let message = try JSONDecoder().decode(AliMessage.self, from: data)
        guard UUID(uuidString: message.header.task_id) == taskID else { return [] }
        switch message.header.event {
        case "task-started":
            return [.ready]
        case "result-generated":
            guard let sentence = message.payload?.output?.sentence, sentence.heartbeat != true,
                  sentence.sentence_id > 0, sentences[sentence.sentence_id]?.sentence_end != true,
                  !sentence.text.isEmpty || sentence.sentence_end == true else { return [] }
            sentences[sentence.sentence_id] = sentence
            return [.recognition(.text(aliText()))]
        case "task-finished":
            finished = true
            return [.recognition(.completed(aliText()))]
        case "task-failed":
            finished = true
            let code = message.header.error_code ?? ""
            let safeCode = code.range(of: "^[a-zA-Z0-9_.-]{1,64}$", options: .regularExpression) != nil
                ? "（\(code)）" : ""
            return [.recognition(.failed("百炼识别任务失败\(safeCode)。请检查 API Key、业务空间和模型权限。"))]
        default:
            return []
        }
    }

    private func aliText() -> String {
        var result = ""
        for sentence in sentences.sorted(by: { $0.key < $1.key }).map(\.value) where !sentence.text.isEmpty {
            if let last = result.unicodeScalars.last, let first = sentence.text.unicodeScalars.first,
               last.isASCII, first.isASCII,
               !CharacterSet.whitespacesAndNewlines.contains(last),
               CharacterSet.alphanumerics.contains(first) {
                result += " "
            }
            result += sentence.text
        }
        return result
    }

    private static func volcFrame(kind: UInt8, flags: UInt8, serialization: UInt8, payload: Data) -> Data {
        var frame = Data([0x11, kind << 4 | flags, serialization << 4, 0])
        var length = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &length) { frame.append(contentsOf: $0) }
        frame.append(payload)
        return frame
    }

    private struct DoubaoMessage: Decodable {
        struct Result: Decodable { let text: String? }
        let result: Result?
    }

    private mutating func receiveDoubao(_ bytes: Data) throws -> [CloudUpdate] {
        let error = VoiceError("豆包返回了无效的语音协议帧。")
        guard bytes.count >= 8 else { throw error }
        let frame = Array(bytes)
        let headerBytes = Int(frame[0] & 0x0f) * 4
        let kind = frame[1] >> 4
        let flags = frame[1] & 0x0f
        guard frame[0] >> 4 == 1, headerBytes >= 4, headerBytes <= frame.count - 4 else { throw error }
        var index = headerBytes
        func word() throws -> UInt32 {
            guard index <= frame.count - 4 else { throw error }
            defer { index += 4 }
            return frame[index..<index + 4].reduce(0) { ($0 << 8) | UInt32($1) }
        }
        if kind == 15 {
            let code = try word()
            let length = try word()
            guard Int(length) == frame.count - index else { throw error }
            finished = true
            return [.recognition(.failed("豆包识别失败（\(code)）。请核对语音服务和计费资源。"))]
        }
        guard kind == 9, flags <= 3, frame[2] == 0x10 else { throw error }
        let last = flags & 2 != 0
        if flags & 1 != 0 {
            let sequence = Int64(Int32(bitPattern: try word()))
            guard last ? sequence < 0 : sequence > 0 else { throw error }
            let order = abs(sequence)
            if order < lastSequence || (!last && order == lastSequence) { return [] }
            lastSequence = order
        }
        let length = try word()
        guard Int(length) == frame.count - index else { throw error }
        if length > 0 {
            let response = try JSONDecoder().decode(DoubaoMessage.self, from: Data(frame[index...]))
            if let text = response.result?.text { doubaoText = text }
        }
        if last {
            finished = true
            return [.recognition(.completed(doubaoText))]
        }
        return doubaoText.isEmpty ? [] : [.recognition(.text(doubaoText))]
    }
}
