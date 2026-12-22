import CryptoKit
import Foundation
import zlib

/// A gzip compressor. Kept open, later chunks reference earlier ones, which is what makes a long event stream of
/// near-identical updates small.
final class GzipStream {
    /// zlib keeps a pointer back to this struct, so it must not move.
    private let stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)

    init?(level: Int32 = Z_DEFAULT_COMPRESSION) {
        stream.initialize(to: z_stream())
        let gzipFormat = MAX_WBITS + 16
        guard
            deflateInit2_(
                stream, level, Z_DEFLATED, gzipFormat, 9, Z_DEFAULT_STRATEGY, ZLIB_VERSION,
                Int32(MemoryLayout<z_stream>.size)) == Z_OK
        else { return nil }
    }

    deinit {
        deflateEnd(stream)
        stream.deallocate()
    }

    /// Ends on a flush boundary, so the receiver can decode everything sent so far.
    func compress(_ data: Data, finish: Bool = false) -> Data {
        var output = Data()
        var chunk = [UInt8](repeating: 0, count: 16_384)
        data.withUnsafeBytes { input in
            stream.pointee.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
            stream.pointee.avail_in = uInt(input.count)
            repeat {
                chunk.withUnsafeMutableBufferPointer { buffer in
                    stream.pointee.next_out = buffer.baseAddress
                    stream.pointee.avail_out = uInt(buffer.count)
                    deflate(stream, finish ? Z_FINISH : Z_SYNC_FLUSH)
                }
                output.append(contentsOf: chunk.prefix(chunk.count - Int(stream.pointee.avail_out)))
            } while stream.pointee.avail_out == 0
        }
        return output
    }
}

enum HTTPCompression {
    static func gzip(_ data: Data) -> Data? {
        GzipStream(level: Z_BEST_COMPRESSION)?.compress(data, finish: true)
    }

    static func strongETag(for data: Data) -> String {
        "\"" + SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined() + "\""
    }
}
