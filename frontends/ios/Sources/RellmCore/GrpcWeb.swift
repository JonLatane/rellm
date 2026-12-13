import Foundation

/// gRPC-Web (`application/grpc-web+proto`) framing -- the same wire protocol the Elm SPA uses
/// against a Rellm server's HTTP(S) port, so no HTTP/2 or gRPC library is needed.
enum GrpcWeb {
    static let contentType = "application/grpc-web+proto"

    /// A unary request body: one uncompressed data frame (`0x00`, big-endian length, message).
    static func requestBody(message: [UInt8]) -> Data {
        var body = Data([0x00])
        let length = UInt32(message.count)
        body.append(contentsOf: [
            UInt8(truncatingIfNeeded: length >> 24),
            UInt8(truncatingIfNeeded: length >> 16),
            UInt8(truncatingIfNeeded: length >> 8),
            UInt8(truncatingIfNeeded: length),
        ])
        body.append(contentsOf: message)
        return body
    }

    struct Response: Equatable {
        /// The data frames' messages, in order. A unary call has exactly one.
        var messages: [[UInt8]]
        /// The `grpc-status` from the trailer frame, if the body carried one.
        var status: Int?
        var statusMessage: String?
    }

    static func parseResponseBody(_ body: Data) throws -> Response {
        let bytes = [UInt8](body)
        var response = Response(messages: [])
        var position = 0
        while position < bytes.count {
            guard bytes.count - position >= 5 else { throw WireError.truncated }
            let flag = bytes[position]
            let length =
                (Int(bytes[position + 1]) << 24) | (Int(bytes[position + 2]) << 16)
                | (Int(bytes[position + 3]) << 8) | Int(bytes[position + 4])
            position += 5
            guard length <= bytes.count - position else { throw WireError.truncated }
            let payload = Array(bytes[position..<position + length])
            position += length

            if flag & 0x80 != 0 {
                let trailers = parseTrailers(payload)
                response.status = trailers["grpc-status"].flatMap { Int($0) }
                response.statusMessage = trailers["grpc-message"]
            } else {
                // Bit 0 is "compressed"; we never send `grpc-accept-encoding`, so a server must not use it.
                guard flag & 0x01 == 0 else { throw WireError.compressedFrame }
                response.messages.append(payload)
            }
        }
        return response
    }

    /// Trailers are HTTP-header-style text: `name: value\r\n` lines. (`isNewline`, because Swift treats "\r\n" as one `Character`.)
    static func parseTrailers(_ payload: [UInt8]) -> [String: String] {
        var trailers: [String: String] = [:]
        let text = String(decoding: payload, as: UTF8.self)
        for line in text.split(whereSeparator: \.isNewline) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[line.startIndex..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            trailers[name] = value
        }
        return trailers
    }

    /// One frame of a gRPC-Web response: a message, or the trailers that end it.
    enum Frame: Equatable {
        case message([UInt8])
        case trailers([String: String])
    }

    /// Cuts a stream of bytes (a response body, byte by byte) into whole gRPC-Web frames, *as the consumer asks for them*: nothing
    /// is read ahead, so a consumer that is slow leaves the rest unread in the connection (TCP's own flow control pushes back on
    /// the server) and what the app holds is at most the one frame being assembled (never more than `FrameReader.maxFrame`).
    final class FrameChunks<Bytes: AsyncSequence>: @unchecked Sendable where Bytes.Element == UInt8 {
        private var iterator: Bytes.AsyncIterator
        private let onFinish: @Sendable () -> Void

        /// `onFinish` runs when this is let go of (the request is cancelled there).
        init(_ bytes: Bytes, onFinish: @escaping @Sendable () -> Void = {}) {
            iterator = bytes.makeAsyncIterator()
            self.onFinish = onFinish
        }

        deinit { onFinish() }

        /// The next whole frame's bytes (header included), or nil at the end of the body. A frame cut short by the end of the body
        /// is handed over as it is, for the reader to report.
        func next() async throws -> [UInt8]? {
            // A read waiting on the connection ends the request at once when the consumer is cancelled (not only when this is let
            // go of), so a closed inbox never holds its connection open.
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await readFrame()
            } onCancel: {
                onFinish()
            }
        }

        private func readFrame() async throws -> [UInt8]? {
            var pending: [UInt8] = []
            var needed = 5
            while let byte = try await iterator.next() {
                pending.append(byte)
                guard pending.count == needed else { continue }
                if needed == 5 {
                    let length = (Int(pending[1]) << 24) | (Int(pending[2]) << 16) | (Int(pending[3]) << 8) | Int(pending[4])
                    // (A longer frame is refused before its bytes are collected.)
                    guard length <= FrameReader.maxFrame else { throw WireError.truncated }
                    needed = 5 + length
                    if length > 0 { continue }
                }
                return pending
            }
            return pending.isEmpty ? nil : pending
        }
    }

    /// Reads a response's frames as its bytes arrive (a server stream's do, over minutes): bytes in, the frames they complete out.
    struct FrameReader {
        private var buffer: [UInt8] = []
        /// The largest frame accepted (a whole `Inbox` snapshot is well under this).
        static let maxFrame = 16 * 1024 * 1024

        init() {}

        /// Whether bytes of an unfinished frame are held: a body that ends here was cut off.
        var hasPartialFrame: Bool { !buffer.isEmpty }

        mutating func feed<Bytes: Sequence>(_ bytes: Bytes) throws -> [Frame] where Bytes.Element == UInt8 {
            buffer.append(contentsOf: bytes)
            var frames: [Frame] = []
            var position = 0
            while buffer.count - position >= 5 {
                let flag = buffer[position]
                let length =
                    (Int(buffer[position + 1]) << 24) | (Int(buffer[position + 2]) << 16)
                    | (Int(buffer[position + 3]) << 8) | Int(buffer[position + 4])
                guard length <= Self.maxFrame else { throw WireError.truncated }
                guard buffer.count - position - 5 >= length else { break }
                let payload = Array(buffer[(position + 5)..<(position + 5 + length)])
                position += 5 + length
                if flag & 0x80 != 0 {
                    frames.append(.trailers(parseTrailers(payload)))
                } else {
                    guard flag & 0x01 == 0 else { throw WireError.compressedFrame }
                    frames.append(.message(payload))
                }
            }
            if position > 0 { buffer.removeFirst(position) }
            return frames
        }
    }
}
