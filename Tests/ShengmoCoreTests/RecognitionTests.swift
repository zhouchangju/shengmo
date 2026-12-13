import Foundation
import XCTest
@testable import ShengmoCore

final class RecognitionTests: XCTestCase {
    private let task = UUID(uuidString: "2bf83b9a-baeb-4fda-8d9a-112233445566")!

    func testLocalSnapshotDoesNotReadCredentialsAndReplacementsDoNotCascade() throws {
        var prefs = Preferences()
        prefs.words = "声墨\nNeovim"
        prefs.rules = "声墨 => Shengmo\nShengmo => 其他\n声 => 音\n.? => !"
        var project = WordList(name: "编辑器")
        project.words = "Neovim\nAppKit"
        prefs.lists = [project]
        prefs.activeList = project.id
        let configuration = try prefs.snapshot { XCTFail("local mode reads credentials"); return nil }
        XCTAssertEqual(configuration.backend.provider, .apple)
        XCTAssertEqual(configuration.hotwords, ["Neovim", "AppKit", "声墨"])
        XCTAssertEqual(configuration.replacements.apply("声墨说声.?"), "Shengmo说音!")
        prefs.sendDictionaryToCloud = true
        let enabled = try prefs.snapshot { XCTFail("local mode reads credentials"); return nil }
        XCTAssertEqual(enabled.hotwords, configuration.hotwords)
        XCTAssertEqual(enabled.replacements.apply("声墨说声.?"), "Shengmo说音!")
        prefs.words = "变更"
        XCTAssertEqual(configuration.hotwords, ["Neovim", "AppKit", "声墨"])
    }

    func testLegacyPreferencesKeepAllValuesWithCloudDictionaryOff() throws {
        let legacy = Data("""
        {
          "provider":"fun", "appleLanguage":"en-US", "workspace":"demo", "region":"ap-southeast-1",
          "doubaoResource":"volc.seedasr.sauc.concurrent", "polish":true, "words":"Swift",
          "rules":"Swift => SWIFT", "lists":[{"id":"\(task)","name":"Demo","words":"AppKit","funVocabularyID":"demo-id"}],
          "activeList":"\(task)", "hold":{"code":1,"modifiers":2048}, "toggle":{"code":2,"modifiers":4096}
        }
        """.utf8)
        var prefs = try JSONDecoder().decode(Preferences.self, from: legacy)
        var expected = Preferences()
        expected.provider = .fun
        expected.appleLanguage = .english
        expected.workspace = "demo"
        expected.region = .singapore
        expected.doubaoResource = .concurrent
        expected.polish = true
        expected.words = "Swift"
        expected.rules = "Swift => SWIFT"
        var project = WordList(name: "Demo")
        project.id = task
        project.words = "AppKit"
        project.funVocabularyID = "demo-id"
        expected.lists = [project]
        expected.activeList = task
        expected.hold = Hotkey(code: 1, modifiers: 2048)
        expected.toggle = Hotkey(code: 2, modifiers: 4096)
        XCTAssertEqual(prefs, expected)

        XCTAssertFalse(Preferences().sendDictionaryToCloud)
        for enabled in [true, false] {
            prefs.sendDictionaryToCloud = enabled
            expected.sendDictionaryToCloud = enabled
            let saved = try JSONEncoder().encode(prefs)
            prefs = try JSONDecoder().decode(Preferences.self, from: saved)
            XCTAssertEqual(prefs, expected)
        }
    }

    func testCloudDictionaryOffOmitsVocabularyAndStillSendsAudio() throws {
        var prefs = Preferences()
        prefs.words = "Swift"
        prefs.rules = "Swift => SWIFT"
        var project = WordList(name: "Demo")
        project.words = "AppKit"
        project.funVocabularyID = "demo-id"
        prefs.lists = [project]
        prefs.activeList = project.id

        let pcm = Data([1, 2])
        for provider in [Provider.qwen, .fun, .doubao] {
            prefs.provider = provider
            let config = try prefs.snapshot { "fake-key" }
            XCTAssertEqual(config.replacements.apply("Swift"), "SWIFT")
            var wire = CloudProtocol(config: config, taskID: task)
            if provider == .doubao {
                let body = try outgoingPayload(wire.start(), header: [0x11, 0x11, 0x11, 0], sequence: 1)
                let request = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
                let options = try XCTUnwrap(request["request"] as? [String: Any])
                XCTAssertNil(options["corpus"])
                XCTAssertEqual(try outgoingPayload(wire.audio(pcm), header: [0x11, 0x21, 0x11, 0], sequence: 2), pcm)
            } else {
                let payload = try XCTUnwrap(try object(wire.start())["payload"] as? [String: Any])
                let parameters = try XCTUnwrap(payload["parameters"] as? [String: Any])
                let input = try XCTUnwrap(payload["input"] as? [String: Any])
                XCTAssertNil(parameters["vocabulary"])
                XCTAssertNil(parameters["vocabulary_id"])
                XCTAssertTrue(input.isEmpty)
                XCTAssertEqual(try wire.audio(pcm), .binary(pcm))
            }
        }
    }

    func testCloudConfigurationValidatesKeyAndRestrictsTheWorkspaceHostname() throws {
        var prefs = Preferences()
        prefs.provider = .qwen
        prefs.workspace = "good.evil.example/"
        XCTAssertThrowsError(try prefs.snapshot { "fake-key" })
        prefs.workspace = "llm-12345"
        XCTAssertThrowsError(try prefs.snapshot { nil })
        prefs.region = .singapore
        let cloud = CloudProtocol(config: try prefs.snapshot { "fake-key" }, taskID: task)
        let request = try cloud.request()
        XCTAssertEqual(request.url?.absoluteString, "wss://llm-12345.ap-southeast-1.maas.aliyuncs.com/api-ws/v1/inference")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fake-key")
    }

    func testBothAliModelsUseTheBeijingDefaultEndpointAndRequireSingaporeWorkspace() throws {
        var prefs = Preferences()
        for provider in [Provider.qwen, .fun] {
            prefs.provider = provider
            for workspace in ["", "  DeFaUlT  "] {
                prefs.workspace = workspace
                prefs.region = .beijing
                let cloud = CloudProtocol(config: try prefs.snapshot { "fake-key" }, taskID: task)
                XCTAssertEqual(try cloud.request().url?.absoluteString, "wss://dashscope.aliyuncs.com/api-ws/v1/inference")
                prefs.region = .singapore
                XCTAssertThrowsError(try prefs.snapshot { "fake-key" })
            }
        }
    }

    func testVocabularyLimitsAndWholeEnglishWordsNextToChinese() throws {
        var prefs = Preferences()
        var project = WordList(name: "发布")
        project.words = "GitHub Actions\n" + String(repeating: "长", count: 41)
        prefs.lists = [project]
        prefs.activeList = project.id
        prefs.words = "GitHub Actions\n无\t效\n" + (1...101).map { "词\($0)" }.joined(separator: "\n")
        prefs.rules = "game have action => GitHub Actions\ngit => Git\ncaf => CAF"
        let config = try prefs.snapshot { XCTFail("local mode reads credentials"); return nil }
        XCTAssertEqual(prefs.vocabulary.invalid, 2)
        XCTAssertEqual(prefs.vocabulary.overLimit, 2)
        XCTAssertEqual(config.hotwords.count, 100)
        XCTAssertEqual(config.hotwords.first, "GitHub Actions")
        XCTAssertEqual(config.hotwords.last, "词99")
        XCTAssertEqual(config.replacements.apply("请帮我检查一下game have action的配置，不要推送"),
                       "请帮我检查一下GitHub Actions的配置，不要推送")
        XCTAssertEqual(config.replacements.apply("digital和git的git2、_git、café"), "digital和Git的git2、_git、café")
    }

    func testQwenUsesInstantVocabularyWithIntermediateResultsAndOptInPolish() throws {
        var prefs = Preferences()
        prefs.provider = .qwen
        prefs.workspace = "llm-12345"
        prefs.words = "声墨\nInputMethodKit"
        prefs.sendDictionaryToCloud = true
        let wire = CloudProtocol(config: try prefs.snapshot { "fake-key" }, taskID: task)
        let request = try object(wire.start())
        let payload = try XCTUnwrap(request["payload"] as? [String: Any])
        let parameters = try XCTUnwrap(payload["parameters"] as? [String: Any])
        XCTAssertEqual(payload["model"] as? String, "qwen-audio-3.1-asr-flash-message")
        XCTAssertEqual(parameters["sample_rate"] as? Int, 16_000)
        XCTAssertEqual(parameters["intermediate_result_enabled"] as? Bool, true)
        XCTAssertEqual(parameters["disfluency_removal_enabled"] as? Bool, false)
        XCTAssertEqual(parameters["vocabulary"] as? [String: Int], ["声墨": 4, "InputMethodKit": 4])
        let tail = Data([1, 2])
        let finish = try wire.finish(tail: tail)
        XCTAssertEqual(finish.first, .binary(tail))
        XCTAssertEqual((try object(finish[1])["header"] as? [String: String])?["action"], "finish-task")
    }

    func testAliStreamingRevisesOneSentenceAndCommitsOnlyOnTaskFinished() throws {
        var prefs = Preferences()
        prefs.provider = .qwen
        prefs.workspace = "llm-12345"
        var wire = CloudProtocol(config: try prefs.snapshot { "fake-key" }, taskID: task)
        XCTAssertEqual(try wire.receive(ali("task-started")), [.ready])
        XCTAssertEqual(try wire.receive(aliSentence(1, "是", finished: false)), [.recognition(.text("是"))])
        XCTAssertEqual(try wire.receive(aliSentence(1, "声墨", finished: false)), [.recognition(.text("声墨"))])
        XCTAssertEqual(try wire.receive(aliSentence(1, "声墨。", finished: true)), [.recognition(.text("声墨。"))])
        XCTAssertEqual(try wire.receive(aliSentence(1, "过期", finished: false)), [])
        XCTAssertEqual(try wire.receive(aliSentence(0, "", finished: false, heartbeat: true)), [])
        XCTAssertEqual(try wire.receive(ali("result-generated", payload: #"{"output":{"sentence":{"heartbeat":true}}}"#)), [])
        XCTAssertEqual(try wire.receive(aliSentence(2, "Hello", finished: true)), [.recognition(.text("声墨。Hello"))])
        XCTAssertEqual(try wire.receive(ali("task-finished", id: UUID())), [])
        XCTAssertEqual(try wire.receive(ali("task-finished")), [.recognition(.completed("声墨。Hello"))])
        XCTAssertEqual(try wire.receive(ali("task-finished")), [])
    }

    func testFunUsesSupportedVocabularyAndContextAndDoesNotExposeErrorBody() throws {
        var prefs = Preferences()
        prefs.provider = .fun
        prefs.workspace = "llm-12345"
        prefs.words = "Swift\n声墨"
        prefs.sendDictionaryToCloud = true
        var project = WordList(name: "项目")
        project.funVocabularyID = " vocab-demo "
        prefs.lists = [project]
        prefs.activeList = project.id
        var wire = CloudProtocol(config: try prefs.snapshot { "fake-key" }, taskID: task)
        let payload = try XCTUnwrap(try object(wire.start())["payload"] as? [String: Any])
        XCTAssertEqual(payload["model"] as? String, "fun-asr-realtime")
        XCTAssertEqual((payload["parameters"] as? [String: Any])?["vocabulary_id"] as? String, "vocab-demo")
        let input = try XCTUnwrap(payload["input"] as? [String: Any])
        let context = try XCTUnwrap(input["context"] as? [[String: Any]])
        XCTAssertEqual(context.first?["role"] as? String, "user")
        XCTAssertEqual((context.first?["content"] as? [[String: String]])?.first,
                       ["type": "input_text", "text": "Swift、声墨"])
        let failure = try wire.receive(ali("task-failed", extra: ",\"error_code\":\"InvalidParameter\",\"error_message\":\"private body\""))
        XCTAssertEqual(failure, [.recognition(.failed("百炼识别任务失败（InvalidParameter）。请检查 API Key、业务空间和模型权限。"))])
    }

    func testQwenAccumulatesTaskReceiptsWithoutCountingEachEvent() throws {
        var prefs = Preferences()
        prefs.provider = .qwen
        var wire = CloudProtocol(config: try prefs.snapshot { "fake-key" }, taskID: task)
        let partial = #"{"usage":{"input_tokens":100,"output_tokens":5}}"#
        _ = try wire.receive(ali("result-generated", id: UUID(), payload: partial))
        XCTAssertEqual(wire.tokenUsage, QwenTokenUsage())
        _ = try wire.receive(ali("result-generated", payload: partial))
        _ = try wire.receive(ali("result-generated", payload: partial))
        _ = try wire.receive(ali("result-generated", payload: #"{"usage":{"input_tokens":200}}"#))
        _ = try wire.receive(ali("result-generated", payload: #"{"usage":{"input_tokens":150,"output_tokens":10}}"#))
        XCTAssertEqual(wire.tokenUsage, QwenTokenUsage(input: 200, output: 10))
        let malformed = #"{"usage":"ignored","output":{"sentence":{"begin_time":0,"text":"声墨"}}}"#
        XCTAssertEqual(try wire.receive(ali("result-generated", payload: malformed)), [.recognition(.text("声墨"))])
        let final = #"{"usage":{"input_tokens":300,"output_tokens":"unknown"}}"#
        XCTAssertEqual(try wire.receive(ali("task-finished", payload: final)), [.recognition(.completed("声墨"))])
        XCTAssertEqual(wire.tokenUsage, QwenTokenUsage(input: 300, output: 10))
        XCTAssertEqual(try wire.receive(ali("task-finished", payload: partial)), [])

        let now = Date(timeIntervalSince1970: 0)
        var ledger = UsageLedger()
        for tokens in [wire.tokenUsage, QwenTokenUsage(input: 2, output: 3), QwenTokenUsage()] {
            let usage = DictationUsage(provider: .qwen, finishedAt: now, committed: true,
                                       capturedPCMBytes: 32_000, sentPCMBytes: 32_000,
                                       firstLatency: nil, tailLatency: nil, tokens: tokens, rate: .qwenBeijing)
            ledger.record(usage)
        }
        let total = ledger.summary(for: .qwen, in: .lifetime, at: now)
        XCTAssertEqual(total.tokens, QwenTokenUsage(input: 302, output: 13))
        XCTAssertEqual(total.tokenReceiptCount, 2)
        XCTAssertEqual(total.pricedAttempts, 2)
        XCTAssertEqual(total.estimatedCNY ?? -1, 0.0018705, accuracy: 0.00000001)
    }

    func testAliUsesDocumentedTimestampsWhenSentenceIDsAreAbsent() throws {
        for provider in [Provider.qwen, .fun] {
            var prefs = Preferences()
            prefs.provider = provider
            var wire = CloudProtocol(config: try prefs.snapshot { "fake-key" }, taskID: task)
            let partial = #"{"output":{"sentence":{"begin_time":0,"end_time":null,"text":"声"}}}"#
            let first = #"{"output":{"sentence":{"begin_time":0,"end_time":500,"text":"声墨。"}}}"#
            let second = #"{"output":{"sentence":{"begin_time":800,"end_time":1000,"text":"很好。"}}}"#
            XCTAssertEqual(try wire.receive(ali("task-started")), [.ready])
            XCTAssertEqual(try wire.receive(ali("result-generated", payload: partial)), [.recognition(.text("声"))])
            XCTAssertEqual(try wire.receive(ali("result-generated", payload: first)), [.recognition(.text("声墨。"))])
            XCTAssertEqual(try wire.receive(ali("result-generated", payload: partial)), [])
            XCTAssertEqual(try wire.receive(ali("result-generated", payload: second)), [.recognition(.text("声墨。很好。"))])
            XCTAssertEqual(try wire.receive(ali("task-finished")), [.recognition(.completed("声墨。很好。"))])
        }
    }

    func testDoubaoBinaryHandshakeAudioTailAndWholeResult() throws {
        var prefs = Preferences()
        prefs.provider = .doubao
        prefs.words = "声墨"
        prefs.sendDictionaryToCloud = true
        var wire = CloudProtocol(config: try prefs.snapshot { "fake-key" }, taskID: task)
        let request = try wire.request()
        XCTAssertEqual(request.url?.path, "/api/v3/sauc/bigmodel_async")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Api-Key"), "fake-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Api-Resource-Id"), "volc.seedasr.sauc.duration")
        let handshake = try outgoingPayload(wire.start(), header: [0x11, 0x11, 0x11, 0], sequence: 1)
        let config = try XCTUnwrap(JSONSerialization.jsonObject(with: handshake) as? [String: Any])
        let options = try XCTUnwrap(config["request"] as? [String: Any])
        XCTAssertEqual(options["result_type"] as? String, "full")
        XCTAssertEqual(options["enable_nonstream"] as? Bool, true)
        let context = try XCTUnwrap((options["corpus"] as? [String: String])?["context"])
        let hotwords = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(context.utf8)) as? [String: [[String: String]]])
        XCTAssertEqual(hotwords["hotwords"], [["word": "声墨"]])
        let first = try outgoingPayload(wire.audio(Data([1, 2])), header: [0x11, 0x21, 0x11, 0], sequence: 2)
        XCTAssertEqual(first, Data([1, 2]))
        let finalFrames = try wire.finish(tail: Data([3, 4]))
        XCTAssertEqual(finalFrames.count, 1)
        let tail = try XCTUnwrap(finalFrames.first)
        XCTAssertEqual(try outgoingPayload(tail, header: [0x11, 0x23, 0x11, 0], sequence: -3), Data([3, 4]))

        XCTAssertEqual(try wire.receive(volc(sequence: 1, body: "{}")), [.ready])
        XCTAssertEqual(try wire.receive(volc(sequence: 3, body: #"{"result":{"text":"声","utterances":[{"definite":true}]}}"#)),
                       [.recognition(.text("声"))])
        XCTAssertEqual(try wire.receive(volc(sequence: 2, body: #"{"result":{"text":"旧"}} "#)), [])
        XCTAssertEqual(try wire.receive(volc(sequence: 4, body: #"{"result":{"text":"声墨"}} "#)),
                       [.recognition(.text("声墨"))])
        XCTAssertEqual(try wire.receive(volc(sequence: -5, body: #"{"result":{"text":"声墨。"}} "#)),
                       [.recognition(.completed("声墨。"))])
        XCTAssertEqual(try wire.receive(volc(sequence: -6, body: "{}")), [])
    }

    func testDoubaoServerMaySendAPositiveFinalSequence() throws {
        var prefs = Preferences()
        prefs.provider = .doubao
        var wire = CloudProtocol(config: try prefs.snapshot { "fake-key" }, taskID: task)
        XCTAssertEqual(try wire.receive(volc(sequence: 1, body: "{}")), [.ready])
        let message = volc(sequence: 12, body: #"{"result":{"text":"GitHub Actions。","utterances":[]}}"#)
        guard case .binary(var final) = message else { return XCTFail("expected binary response") }
        final[1] = 0x93
        XCTAssertEqual(try wire.receive(.binary(final)), [.recognition(.completed("GitHub Actions。"))])
        XCTAssertEqual(try wire.receive(.binary(final)), [])
    }

    func testExplicitEmptyFullTranscriptDiscardsTheDraft() throws {
        var prefs = Preferences()
        prefs.provider = .doubao
        var wire = CloudProtocol(config: try prefs.snapshot { "fake-key" }, taskID: task)
        XCTAssertEqual(try wire.receive(volc(sequence: 1, body: "{}")), [.ready])
        let draft = volc(sequence: 2, body: #"{"result":{"text":"误听"}} "#)
        XCTAssertEqual(try wire.receive(draft), [.recognition(.text("误听"))])
        let final = volc(sequence: -3, body: #"{"result":{"text":"","utterances":[]}}"#)
        XCTAssertEqual(try wire.receive(final), [.recognition(.completed(""))])
    }

    func testDoubaoChecksPayloadLengthAndParsesErrorFrame() throws {
        var prefs = Preferences()
        prefs.provider = .doubao
        var wire = CloudProtocol(config: try prefs.snapshot { "fake-key" }, taskID: task)
        XCTAssertThrowsError(try wire.receive(.binary(Data([0x11, 0x90, 0x10, 0, 0, 0, 0, 9]))))
        let error = Data([0x11, 0xf0, 0x00, 0, 0, 0, 0, 23, 0, 0, 0, 1, 88])
        XCTAssertEqual(try wire.receive(.binary(error)),
                       [.recognition(.failed("豆包识别失败（23）。请核对语音服务和计费资源。"))])
    }

    func testDoubaoReceivesIndependentGzipFrames() throws {
        var prefs = Preferences()
        prefs.provider = .doubao
        var wire = CloudProtocol(config: try prefs.snapshot { "fake-key" }, taskID: task)
        XCTAssertEqual(try wire.receive(fixture("doubao-ready")), [.ready])
        XCTAssertEqual(try wire.receive(fixture("doubao-partial")), [.recognition(.text("声"))])
        XCTAssertEqual(try wire.receive(fixture("doubao-partial")), [])
        XCTAssertEqual(try wire.receive(volc(sequence: 3, body: #"{"result":{"text":"声"}}"#)), [])
        XCTAssertEqual(try wire.receive(volc(sequence: 2, body: #"{"result":{"text":"过期"}} "#)), [])
        XCTAssertEqual(try wire.receive(fixture("doubao-final")), [.recognition(.completed("声墨。你好。"))])
        XCTAssertEqual(try wire.receive(fixture("doubao-final")), [])
    }

    func testDoubaoEmptyFinalKeepsLastTextAndGzipErrorDoesNotExposeBody() throws {
        var prefs = Preferences()
        prefs.provider = .doubao
        let config = try prefs.snapshot { "fake-key" }
        var wire = CloudProtocol(config: config, taskID: task)
        XCTAssertEqual(try wire.receive(fixture("doubao-ready")), [.ready])
        XCTAssertEqual(try wire.receive(fixture("doubao-partial")), [.recognition(.text("声"))])
        XCTAssertEqual(try wire.receive(fixture("doubao-empty-final")), [.recognition(.completed("声"))])
        wire = CloudProtocol(config: config, taskID: task)
        XCTAssertEqual(try wire.receive(fixture("doubao-error")),
                       [.recognition(.failed("豆包识别失败（23）。请核对语音服务和计费资源。"))])
    }

    func testDoubaoRejectsOversizedAndInvalidGzipWithoutConsumingSequence() throws {
        var prefs = Preferences()
        prefs.provider = .doubao
        var wire = CloudProtocol(config: try prefs.snapshot { "fake-key" }, taskID: task)
        XCTAssertEqual(try wire.receive(fixture("doubao-ready")), [.ready])
        XCTAssertThrowsError(try wire.receive(fixture("doubao-too-large")))
        let valid = try fixtureData("doubao-partial")
        var badChecksum = valid
        badChecksum[valid.count - 8] ^= 1
        XCTAssertThrowsError(try wire.receive(.binary(badChecksum)))
        var truncated = Data(valid.dropLast())
        truncated[11] -= 1
        XCTAssertThrowsError(try wire.receive(.binary(truncated)))
        var trailing = valid
        trailing.append(0)
        trailing[11] += 1
        XCTAssertThrowsError(try wire.receive(.binary(trailing)))
        var negativePartial = valid
        negativePartial[4] = 0xff
        XCTAssertThrowsError(try wire.receive(.binary(negativePartial)))
        XCTAssertEqual(try wire.receive(.binary(valid)), [.recognition(.text("声"))])
    }

    private func outgoingPayload(_ frame: CloudFrame, header: [UInt8], sequence: Int32) throws -> Data {
        guard case .binary(let data) = frame, data.count >= 12 else { throw VoiceError("expected binary frame") }
        XCTAssertEqual(Array(data.prefix(4)), header)
        let sequenceBits = data[4..<8].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        XCTAssertEqual(Int32(bitPattern: sequenceBits), sequence)
        let payloadLength = data[8..<12].reduce(0) { ($0 << 8) | Int($1) }
        XCTAssertEqual(payloadLength, data.count - 12)
        return try Gzip.decode(Data(data.dropFirst(12)))
    }

    private func fixture(_ name: String) throws -> CloudFrame {
        .binary(try fixtureData(name))
    }

    private func fixtureData(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "bin", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    func testPCMBufferKeepsHeadAndTailAtCapacityAndRejectsLateAudio() {
        let buffer = PCMBuffer(capacity: 12)
        buffer.append(Data(0..<8))
        buffer.append(Data(8..<20))
        XCTAssertTrue(buffer.status.overflowed)
        XCTAssertEqual(buffer.take(chunk: 6, reserving: 2), Data(0..<6))
        buffer.close()
        buffer.append(Data([20, 21]))
        XCTAssertEqual(buffer.tail(), Data(14..<20))
        XCTAssertTrue(buffer.status.closed)
        XCTAssertEqual(buffer.status.received, 20)
    }

    private func object(_ frame: CloudFrame) throws -> [String: Any] {
        guard case .text(let text) = frame else { throw VoiceError("expected JSON text") }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    private func ali(_ event: String, id: UUID? = nil, extra: String = "", payload: String = "{}") -> CloudFrame {
        .text("""
        {"header":{"event":"\(event)","task_id":"\((id ?? task).uuidString.lowercased())"\(extra)},"payload":\(payload)}
        """)
    }

    private func aliSentence(_ id: Int, _ text: String, finished: Bool, heartbeat: Bool = false) -> CloudFrame {
        ali("result-generated", payload: """
        {"output":{"sentence":{"sentence_id":\(id),"text":"\(text)","sentence_end":\(finished),"heartbeat":\(heartbeat)}}}
        """)
    }

    private func volc(sequence: Int32, body: String) -> CloudFrame {
        let json = Data(body.utf8)
        var frame = Data([0x11, sequence < 0 ? 0x93 : 0x91, 0x10, 0])
        for value in [UInt32(bitPattern: sequence), UInt32(json.count)] {
            var bigEndian = value.bigEndian
            withUnsafeBytes(of: &bigEndian) { frame.append(contentsOf: $0) }
        }
        frame.append(json)
        return .binary(frame)
    }
}
