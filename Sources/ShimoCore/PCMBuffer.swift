import Foundation

public final class PCMBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private let capacity: Int
    private var bytes = Data()
    private var closed = false
    private var overflowed = false
    private var received = 0
    private var captureFailed = false

    public init(capacity: Int = 320_000) {
        precondition(capacity >= 4 && capacity.isMultiple(of: 4))
        self.capacity = capacity
    }

    public func append(_ pcm: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        received += pcm.count
        if bytes.count + pcm.count <= capacity {
            bytes.append(pcm)
            return
        }
        overflowed = true
        let half = capacity / 2
        if bytes.count < half {
            bytes.append(pcm.prefix(half - bytes.count))
        }
        var end = Data(bytes.suffix(min(bytes.count, half)))
        end.append(pcm.suffix(half))
        bytes = Data(bytes.prefix(half))
        bytes.append(end.suffix(half))
    }

    public func failCapture() {
        lock.lock()
        captureFailed = true
        lock.unlock()
    }

    public func close() {
        lock.lock()
        closed = true
        lock.unlock()
    }

    public struct Status {
        public let closed: Bool
        public let overflowed: Bool
        public let received: Int
        public let pendingBytes: Int
        public let captureFailed: Bool
    }

    public var status: Status {
        lock.lock()
        defer { lock.unlock() }
        return Status(closed: closed, overflowed: overflowed, received: received,
                      pendingBytes: bytes.count, captureFailed: captureFailed)
    }

    public func take(chunk: Int, reserving reserve: Int = 0) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard chunk > 0, bytes.count >= chunk + reserve else { return nil }
        let result = Data(bytes.prefix(chunk))
        bytes.removeFirst(chunk)
        return result
    }

    public func tail() -> Data {
        lock.lock()
        defer { lock.unlock() }
        let result = bytes
        bytes = Data()
        return result
    }
}
