import Foundation

/// gRPC-Web (`application/grpc-web+proto`) framing -- the same wire protocol the Elm SPA and Tamagui app use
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
}
