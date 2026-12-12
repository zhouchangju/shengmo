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
    private var audioSequence: Int32 = 2
    private var acknowledged = false
    private var finished = false
    public private(set) var tokenUsage = QwenTokenUsage()

    public init(config: RecognitionConfiguration, taskID: UUID) {
        self.config = config
        self.taskID = taskID
    }

    public var chunkBytes: Int { config.backend.provider == .doubao ? 6_400 : 3_200 }
    public var reservesFinalAudio: Bool { config.backend.provider == .doubao }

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
                "enable_punc": true, "show_utterances": true, "enable_nonstream": true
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
            return try doubaoRequest(kind: 1, sequence: 1, payload: body)
        case .apple:
            throw VoiceError("本机识别不使用网络接口。")
        }
        return try aliCommand("run-task", payload: [
            "task_group": "audio", "task": "asr", "function": "recognition", "model": model,
            "parameters": parameters, "input": input
        ])
    }

    public mutating func audio(_ pcm: Data) throws -> CloudFrame {
        if config.backend.provider == .doubao {
            let frame = try doubaoRequest(kind: 2, sequence: audioSequence, payload: pcm)
            audioSequence += 1
            return frame
        }
        return .binary(pcm)
    }

    public func finish(tail: Data) throws -> [CloudFrame] {
        if config.backend.provider == .doubao {
            return [try doubaoRequest(kind: 2, sequence: -audioSequence, payload: tail)]
        }
        let command = try aliCommand("finish-task", payload: ["input": [:] as [String: String]])
        return tail.isEmpty ? [command] : [.binary(tail), command]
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

    private struct Sentence {
        let text: String
        let ended: Bool
    }

    private struct AliMessage: Decodable {
        struct Header: Decodable {
            let task_id: String
            let event: String
            let error_code: String?
        }
        struct Payload: Decodable {
            struct Output: Decodable {
                struct WireSentence: Decodable {
                    let sentence_id: Int?
                    let begin_time: Int?
                    let end_time: Int?
                    let text: String?
                    let sentence_end: Bool?
                    let heartbeat: Bool?
                }
                let sentence: WireSentence?
            }
            let output: Output?
            let usage: Usage?

            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                output = try fields.decodeIfPresent(Output.self, forKey: .output)
                usage = try? fields.decode(Usage.self, forKey: .usage)
            }

            private enum CodingKeys: String, CodingKey { case output, usage }

            struct Usage: Decodable {
                let tokens: QwenTokenUsage

                init(from decoder: Decoder) throws {
                    let fields = try decoder.container(keyedBy: CodingKeys.self)
                    tokens = QwenTokenUsage(input: try? fields.decode(Int.self, forKey: .input_tokens),
                                            output: try? fields.decode(Int.self, forKey: .output_tokens))
                }

                private enum CodingKeys: String, CodingKey { case input_tokens, output_tokens }
            }
        }
        let header: Header
        let payload: Payload?
    }

    private mutating func receiveAli(_ data: Data) throws -> [CloudUpdate] {
        let message = try JSONDecoder().decode(AliMessage.self, from: data)
        guard UUID(uuidString: message.header.task_id) == taskID else { return [] }
        if config.backend.provider == .qwen, let usage = message.payload?.usage {
            tokenUsage.observe(usage.tokens)
        }
        switch message.header.event {
        case "task-started":
            return [.ready]
        case "result-generated":
            guard let sentence = message.payload?.output?.sentence, sentence.heartbeat != true,
                  let id = sentence.sentence_id ?? sentence.begin_time, id >= 0 else { return [] }
            let previous = sentences[id]
            guard previous?.ended != true else { return [] }
            let ended = sentence.sentence_end ?? (sentence.end_time != nil)
            guard let text = sentence.text ?? previous?.text, !text.isEmpty || ended else { return [] }
            sentences[id] = Sentence(text: text, ended: ended)
            guard text != previous?.text else { return [] }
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

    private func doubaoRequest(kind: UInt8, sequence: Int32, payload body: Data) throws -> CloudFrame {
        let payload = try Gzip.encode(body)
        let flags: UInt8 = sequence < 0 ? 3 : 1
        var frame = Data([0x11, kind << 4 | flags, 0x11, 0])
        for var word in [UInt32(bitPattern: sequence).bigEndian, UInt32(payload.count).bigEndian] {
            withUnsafeBytes(of: &word) { frame.append(contentsOf: $0) }
        }
        frame.append(payload)
        return .binary(frame)
    }

    private struct DoubaoMessage: Decodable {
        struct Result: Decodable {
            struct Utterance: Decodable { let text: String? }
            let text: String?
            let utterances: [Utterance]?
        }
        let result: Result?
    }

    private mutating func receiveDoubao(_ bytes: Data) throws -> [CloudUpdate] {
        let error = VoiceError("豆包返回了无效的语音协议帧。")
        guard (8...Gzip.limit).contains(bytes.count) else { throw error }
        let frame = Array(bytes)
        let headerBytes = Int(frame[0] & 0x0f) * 4
        let kind = frame[1] >> 4
        let flags = frame[1] & 0x0f
        let serialization = frame[2] >> 4
        let compression = frame[2] & 0x0f
        guard frame[0] >> 4 == 1, headerBytes >= 4, headerBytes <= frame.count - 4,
              kind == 9 || kind == 15, flags <= 7, serialization <= 1, compression <= 1 else { throw error }
        var index = headerBytes
        func word() throws -> UInt32 {
            guard index <= frame.count - 4 else { throw error }
            defer { index += 4 }
            return frame[index..<index + 4].reduce(0) { ($0 << 8) | UInt32($1) }
        }
        let last = flags & 2 != 0
        var order: Int64?
        if flags & 1 != 0 {
            let sequence = Int64(Int32(bitPattern: try word()))
            // Doubao can return a positive sequence on a terminal 0x93 server frame.
            guard sequence > 0 || (last && sequence < 0) else { throw error }
            order = abs(sequence)
        }
        if flags & 4 != 0 { _ = try word() }
        let errorCode = kind == 15 ? try word() : nil
        let length = try word()
        guard Int(length) == frame.count - index else { throw error }
        if errorCode == nil, let order, order < lastSequence || (!last && order == lastSequence) { return [] }
        let body = Data(frame[index...])
        let payload = compression == 1 && !body.isEmpty ? try Gzip.decode(body) : body
        if let errorCode {
            finished = true
            return [.recognition(.failed("豆包识别失败（\(errorCode)）。请核对语音服务和计费资源。"))]
        }
        let previousText = doubaoText
        if !payload.isEmpty {
            guard serialization == 1 else { throw error }
            let response = try JSONDecoder().decode(DoubaoMessage.self, from: payload)
            if let text = response.result?.text, !text.isEmpty {
                doubaoText = text
            } else if let result = response.result {
                let segments = result.utterances?.compactMap(\.text).joined()
                if let segments, !segments.isEmpty {
                    doubaoText = segments
                } else if result.text != nil {
                    doubaoText = ""
                }
            }
        }
        if let order { lastSequence = order }
        if last {
            finished = true
            return [.recognition(.completed(doubaoText))]
        }
        var updates: [CloudUpdate] = acknowledged ? [] : [.ready]
        acknowledged = true
        if doubaoText != previousText { updates.append(.recognition(.text(doubaoText))) }
        return updates
    }
}
