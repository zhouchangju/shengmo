import AVFoundation
import ShengmoCore
import Speech

@MainActor
protocol RecognitionDriver: AnyObject {
    func start() throws
    func cancel()
}

private let pcmFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                      channels: 1, interleaved: true)!

final class Microphone {
    private let engine = AVAudioEngine()
    private let inbox: PCMBuffer
    private var conversion: Conversion?
    private var tapInstalled = false

    init(inbox: PCMBuffer) { self.inbox = inbox }

    var isRunning: Bool { engine.isRunning }
    var level: Double { conversion?.level ?? 0 }

    static func syntheticConversion(rate: Double, channels: AVAudioChannelCount) throws -> Data {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels),
              let converter = AVAudioConverter(from: format, to: pcmFormat),
              let chunk = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate / 20)),
              let floats = chunk.floatChannelData else { throw VoiceError("无法构造音频自检样例。") }
        let queue = PCMBuffer()
        let conversion = Conversion(converter: converter, inbox: queue)
        for block in 0..<10 {
            chunk.frameLength = chunk.frameCapacity
            for channel in 0..<Int(channels) {
                for index in 0..<Int(chunk.frameLength) {
                    let time = Double(block * Int(chunk.frameLength) + index) / rate
                    floats[channel][index] = Float(sin(time * 440 * 2 * .pi) * 0.25)
                }
            }
            conversion.receive(chunk)
        }
        conversion.finish()
        guard !queue.status.captureFailed else { throw VoiceError("合成 PCM 自检转换失败。") }
        return queue.tail()
    }

    func start() throws {
        let node = engine.inputNode
        let source = node.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0,
              let converter = AVAudioConverter(from: source, to: pcmFormat) else {
            throw VoiceError("无法打开麦克风。请检查当前声音输入设备。")
        }
        let conversion = Conversion(converter: converter, inbox: inbox)
        self.conversion = conversion
        node.installTap(onBus: 0, bufferSize: 1024, format: source) { input, _ in
            conversion.receive(input)
        }
        tapInstalled = true
        engine.prepare()
        do {
            try engine.start()
        } catch {
            stop()
            throw VoiceError("无法开始录音。请检查麦克风是否可用。")
        }
    }

    func stop() {
        if tapInstalled {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        conversion?.finish()
        conversion = nil
        inbox.close()
    }

    private final class Conversion {
        let converter: AVAudioConverter
        let inbox: PCMBuffer
        let lock = NSLock()
        var closed = false
        private var rms = 0.0

        var level: Double {
            lock.lock()
            defer { lock.unlock() }
            return rms
        }

        init(converter: AVAudioConverter, inbox: PCMBuffer) {
            self.converter = converter
            self.inbox = inbox
        }

        func receive(_ input: AVAudioPCMBuffer) {
            lock.lock()
            defer { lock.unlock() }
            guard !closed else { return }
            let capacity = AVAudioFrameCount(ceil(Double(input.frameLength)
                                                  * pcmFormat.sampleRate / input.format.sampleRate)) + 64
            var consumed = false
            convert(capacity) { _, status in
                status.pointee = consumed ? .noDataNow : .haveData
                defer { consumed = true }
                return consumed ? nil : input
            }
        }

        func finish() {
            lock.lock()
            defer { lock.unlock() }
            guard !closed else { return }
            closed = true
            convert(1024) { _, status in
                status.pointee = .endOfStream
                return nil
            }
        }

        private func convert(_ capacity: AVAudioFrameCount, input: @escaping AVAudioConverterInputBlock) {
            guard let output = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: capacity) else { return }
            var error: NSError?
            let status = converter.convert(to: output, error: &error, withInputFrom: input)
            if status == .error {
                inbox.failCapture()
            } else if output.frameLength > 0, let pointer = output.int16ChannelData?[0] {
                let count = Int(output.frameLength)
                var sum = 0.0
                for index in stride(from: 0, to: count, by: 4) {
                    let sample = Double(pointer[index]) / 32_768
                    sum += sample * sample
                }
                let decibels = 20 * log10(max(0.00001, sqrt(sum / Double((count + 3) / 4))))
                rms = min(1, max(0, (decibels + 50) / 45))
                inbox.append(Data(bytes: pointer, count: count * 2))
            }
        }
    }
}

@MainActor
final class AppleDriver: RecognitionDriver {
    private let service: SFSpeechRecognizer
    private let inbox: PCMBuffer
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private let emit: (RecognitionEvent) -> Void
    private var recognition: SFSpeechRecognitionTask?
    private var pump: Task<Void, Never>?

    init(language: AppleLanguage, hotwords: [String], inbox: PCMBuffer,
         emit: @escaping (RecognitionEvent) -> Void) throws {
        guard let service = SFSpeechRecognizer(locale: Locale(identifier: language.rawValue)),
              service.supportsOnDeviceRecognition else {
            throw VoiceError("这台 Mac 尚不支持\(language.label)的本机听写。请检查系统听写语言，或在设置中选择其他引擎。")
        }
        self.service = service
        self.inbox = inbox
        self.emit = emit
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.contextualStrings = hotwords
        request.taskHint = .dictation
        request.addsPunctuation = true
    }

    func start() {
        recognition = service.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal == true
            DispatchQueue.main.async {
                guard let self, self.recognition != nil else { return }
                if let text, final {
                    self.emit(.completed(text))
                } else if error != nil {
                    self.emit(.failed("Apple 本机听写中断或未识别到语音。请重试。"))
                } else if let text {
                    self.emit(.text(text))
                }
            }
        }
        pump = Task { [weak self] in await self?.stream() }
    }

    private func stream() async {
        while !Task.isCancelled {
            let status = inbox.status
            if status.captureFailed || status.overflowed {
                emit(.failed("音频转换失败或积压，本次听写已取消。"))
                return
            }
            if let chunk = inbox.take(chunk: 1_280) {
                append(chunk)
            } else if status.closed {
                append(inbox.tail())
                request.endAudio()
                return
            } else {
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
    }

    private func append(_ pcm: Data) {
        guard !pcm.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(pcm.count / 2)),
              let pointer = buffer.int16ChannelData?[0] else { return }
        buffer.frameLength = buffer.frameCapacity
        pcm.copyBytes(to: UnsafeMutableRawBufferPointer(start: pointer, count: pcm.count))
        request.append(buffer)
    }

    func cancel() {
        pump?.cancel()
        pump = nil
        let task = recognition
        recognition = nil
        task?.cancel()
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class CloudDriver: RecognitionDriver {
    private var wire: CloudProtocol
    private let sendCounter = PCMSendCounter()
    private let inbox: PCMBuffer
    private let emit: (RecognitionEvent) -> Void
    private let connection: URLSession
    private let socket: URLSessionWebSocketTask
    private var sender: Task<Void, Never>?
    private var receiver: Task<Void, Never>?
    private var ready = false
    private var terminal = false
    private var finishRequested = false

    var tokenUsage: QwenTokenUsage { wire.tokenUsage }

    func settledPCMBytes() async -> Int {
        await sender?.value
        return sendCounter.bytes
    }

    init(config: RecognitionConfiguration, id: UUID, inbox: PCMBuffer,
         emit: @escaping (RecognitionEvent) -> Void) throws {
        wire = CloudProtocol(config: config, taskID: id)
        self.inbox = inbox
        self.emit = emit
        let settings = URLSessionConfiguration.ephemeral
        settings.httpShouldSetCookies = false
        settings.urlCredentialStorage = nil
        settings.urlCache = nil
        connection = URLSession(configuration: settings, delegate: NoRedirects(), delegateQueue: nil)
        socket = connection.webSocketTask(with: try wire.request())
        socket.maximumMessageSize = 1_048_576
    }

    func start() throws {
        let first = try wire.start()
        socket.resume()
        sender = Task { [weak self] in
            do { try await self?.sendAudio(startingWith: first) }
            catch { self?.disconnected() }
        }
        receiver = Task { [weak self] in
            do { try await self?.receive() }
            catch { self?.disconnected() }
        }
    }

    private func sendAudio(startingWith first: CloudFrame) async throws {
        try await send(first)
        let deadline = ProcessInfo.processInfo.systemUptime + 8
        var nextPacket = ProcessInfo.processInfo.systemUptime
        let size = wire.chunkBytes
        let reserve = wire.reservesFinalAudio ? 640 : 0
        while !Task.isCancelled, !terminal {
            if !ready {
                guard ProcessInfo.processInfo.systemUptime < deadline else {
                    end(.failed("识别服务启动超时。请检查网络和云端设置。"))
                    return
                }
                try await Task.sleep(nanoseconds: 20_000_000)
                continue
            }
            let now = ProcessInfo.processInfo.systemUptime
            if nextPacket > now {
                try await Task.sleep(nanoseconds: UInt64((nextPacket - now) * 1_000_000_000))
            }
            try Task.checkCancellation()
            let status = inbox.status
            if status.captureFailed || status.overflowed {
                end(.failed("音频转换失败或网络发送积压，本次听写已取消。"))
                return
            }
            if let pcm = inbox.take(chunk: size, reserving: reserve) {
                let bytesPerSecond = status.pendingBytes >= 2 * size + reserve ? 64_000.0 : 32_000.0
                nextPacket = ProcessInfo.processInfo.systemUptime + Double(pcm.count) / bytesPerSecond
                try await send(wire.audio(pcm), pcmBytes: pcm.count)
            } else if status.closed {
                let tail = inbox.tail()
                let finalFrames = try wire.finish(tail: tail)
                for (index, frame) in finalFrames.enumerated() {
                    try Task.checkCancellation()
                    if index == finalFrames.count - 1 { finishRequested = true }
                    try await send(frame, pcmBytes: index == 0 ? tail.count : 0)
                }
                return
            } else {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
        }
    }

    private func send(_ frame: CloudFrame, pcmBytes: Int = 0) async throws {
        try await sendCounter.send(pcmBytes: pcmBytes) {
            switch frame {
            case .text(let text): try await socket.send(.string(text))
            case .binary(let data): try await socket.send(.data(data))
            }
        }
    }

    private func receive() async throws {
        while !Task.isCancelled, !terminal {
            let frame: CloudFrame
            switch try await socket.receive() {
            case .string(let text): frame = .text(text)
            case .data(let bytes): frame = .binary(bytes)
            @unknown default: throw VoiceError("未知的 WebSocket 消息。")
            }
            try Task.checkCancellation()
            let updates: [CloudUpdate]
            do { updates = try wire.receive(frame) }
            catch {
                end(.failed("识别服务返回了无法解析的协议消息。"))
                return
            }
            for update in updates {
                switch update {
                case .ready:
                    ready = true
                case .recognition(.text(let text)):
                    if !terminal { emit(.text(text)) }
                case .recognition(.completed(let text)):
                    end(finishRequested ? .completed(text) : .failed("云端识别提前结束。请重新开始听写。"))
                case .recognition(let event):
                    end(event)
                }
            }
        }
    }

    private func disconnected() {
        guard !terminal else { return }
        let status = (socket.response as? HTTPURLResponse)?.statusCode
        let description: String
        switch status {
        case 401, 403: description = "云端拒绝鉴权。请核对 API Key、地域和模型权限。"
        case 429: description = "识别服务达到限额。请检查服务用量后重试。"
        default: description = "识别服务连接中断。请检查网络和服务配置。"
        }
        end(.failed(description))
    }

    private func end(_ event: RecognitionEvent) {
        guard !terminal else { return }
        cancel()
        emit(event)
    }

    func cancel() {
        guard !terminal else { return }
        terminal = true
        sender?.cancel()
        receiver?.cancel()
        receiver = nil
        socket.cancel(with: .goingAway, reason: nil)
        connection.invalidateAndCancel()
    }
}
