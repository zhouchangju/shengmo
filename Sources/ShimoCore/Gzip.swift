import CZlib
import Foundation

enum Gzip {
    static let limit = 1_048_576
    private static let windowBits: Int32 = 15 + 16
    private static let streamSize = Int32(MemoryLayout<z_stream>.size)

    static func decode(_ data: Data) throws -> Data {
        let error = VoiceError("豆包 gzip 数据损坏或超过大小上限。")
        guard !data.isEmpty, data.count <= limit else { throw error }
        var stream = z_stream()
        guard inflateInit2_(&stream, windowBits, ZLIB_VERSION, streamSize) == Z_OK else { throw error }
        defer { inflateEnd(&stream) }
        return try data.withUnsafeBytes { input in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
            stream.avail_in = UInt32(input.count)
            var decoded = Data()
            var buffer = [UInt8](repeating: 0, count: 16_384)
            while true {
                let status = buffer.withUnsafeMutableBufferPointer { output in
                    stream.next_out = output.baseAddress
                    stream.avail_out = UInt32(output.count)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let count = buffer.count - Int(stream.avail_out)
                guard count <= limit - decoded.count else { throw error }
                decoded.append(contentsOf: buffer.prefix(count))
                if status == Z_STREAM_END {
                    guard stream.avail_in == 0 else { throw error }
                    return decoded
                }
                guard status == Z_OK else { throw error }
            }
        }
    }

    static func encode(_ data: Data) throws -> Data {
        let error = VoiceError("无法压缩豆包语音协议帧。")
        guard data.count <= limit else { throw error }
        var stream = z_stream()
        guard deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, windowBits, 8,
                            Z_DEFAULT_STRATEGY, ZLIB_VERSION, streamSize) == Z_OK else { throw error }
        defer { deflateEnd(&stream) }
        var encoded = Data(count: Int(deflateBound(&stream, uLong(data.count))))
        let status = data.withUnsafeBytes { input in
            encoded.withUnsafeMutableBytes { output in
                stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
                stream.avail_in = UInt32(input.count)
                stream.next_out = output.bindMemory(to: UInt8.self).baseAddress
                stream.avail_out = UInt32(output.count)
                return deflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END else { throw error }
        return Data(encoded.prefix(Int(stream.total_out)))
    }
}
