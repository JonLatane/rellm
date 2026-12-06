import Foundation

/// Errors from reading protobuf / gRPC-Web bytes.
enum WireError: Error, Equatable {
    case truncated
    case malformedVarint
    case unsupportedWireType(Int)
    case compressedFrame
}

/// A minimal, allocation-light protobuf wire-format reader.
///
/// The app only needs a handful of fields out of `ServerConfiguration`, so rather than pull in SwiftProtobuf
/// and a code generator (and make every white-label build depend on them), this reads exactly what it needs and
/// skips everything else. Unknown fields are skipped, which is also what makes it forward-compatible with
/// servers newer than the app.
struct ProtoReader {
    enum Value: Equatable {
        case varint(UInt64)
        case fixed64(UInt64)
        case bytes([UInt8])
        case fixed32(UInt32)
    }

    struct Field: Equatable {
        let number: Int
        let value: Value
    }

    private let bytes: [UInt8]
    private var position = 0

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    /// The next field, or `nil` at the end of the message.
    mutating func next() throws -> Field? {
        guard position < bytes.count else { return nil }
        let tag = try readVarint()
        let number = Int(truncatingIfNeeded: tag >> 3)
        let wireType = Int(tag & 0x7)
        switch wireType {
        case 0:
            return Field(number: number, value: .varint(try readVarint()))
        case 1:
            return Field(number: number, value: .fixed64(try readFixed(byteCount: 8)))
        case 2:
            let length = try readVarint()
            guard length <= UInt64(bytes.count - position) else { throw WireError.truncated }
            let end = position + Int(length)
            defer { position = end }
            return Field(number: number, value: .bytes(Array(bytes[position..<end])))
        case 5:
            return Field(number: number, value: .fixed32(UInt32(truncatingIfNeeded: try readFixed(byteCount: 4))))
        default:
            // Groups (3/4) are long deprecated and never used by Rellm's protos.
            throw WireError.unsupportedWireType(wireType)
        }
    }

    private mutating func readVarint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while true {
            guard position < bytes.count else { throw WireError.truncated }
            let byte = bytes[position]
            position += 1
            if shift == 63 && byte > 1 { throw WireError.malformedVarint }
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return result }
            shift += 7
            if shift > 63 { throw WireError.malformedVarint }
        }
    }

    private mutating func readFixed(byteCount: Int) throws -> UInt64 {
        guard byteCount <= bytes.count - position else { throw WireError.truncated }
        var result: UInt64 = 0
        for offset in 0..<byteCount {
            result |= UInt64(bytes[position + offset]) << UInt64(8 * offset)
        }
        position += byteCount
        return result
    }
}

extension ProtoReader.Value {
    /// The value as a UTF-8 string, if it is a length-delimited field.
    var string: String? {
        guard case .bytes(let bytes) = self else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// The value as an unsigned integer, if it is a varint (booleans and enums are varints too).
    var uint: UInt64? {
        guard case .varint(let value) = self else { return nil }
        return value
    }

    /// The value as a nested message's bytes, if it is length-delimited.
    var message: [UInt8]? {
        guard case .bytes(let bytes) = self else { return nil }
        return bytes
    }
}
