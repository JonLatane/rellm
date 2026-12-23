import Foundation

/// A parsed JSON value that reads leniently: asking for a field that is missing, null or of another type just gives
/// `nil`. Federated servers (Mastodon forks, Bluesky PDSes) differ in what they send, and none of it is under our
/// control, so adapters read what they need through this rather than a strict `Decodable` that fails the whole
/// timeline when one server omits a field.
enum JSON: Equatable, Sendable, Decodable {
    case object([String: JSON])
    case array([JSON])
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSON].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSON].self) {
            self = .object(value)
        } else {
            self = .null
        }
    }

    static func parse(_ data: Data) throws -> JSON {
        try JSONDecoder().decode(JSON.self, from: data)
    }

    subscript(key: String) -> JSON? {
        guard case .object(let fields) = self, let value = fields[key], value != .null else { return nil }
        return value
    }

    subscript(index: Int) -> JSON? {
        guard case .array(let items) = self, items.indices.contains(index), items[index] != .null else { return nil }
        return items[index]
    }

    var string: String? { if case .string(let value) = self { return value } else { return nil } }

    /// A non-empty string.
    var text: String? { string.flatMap { $0.isEmpty ? nil : $0 } }

    var double: Double? {
        switch self {
        case .number(let value): return value
        case .string(let value): return Double(value)  // Mastodon IDs and counts are sometimes strings
        default: return nil
        }
    }

    var int: Int? { double.flatMap { $0.isFinite && abs($0) < 1e15 ? Int($0) : nil } }
    var bool: Bool? { if case .bool(let value) = self { return value } else { return nil } }
    var array: [JSON] { if case .array(let items) = self { return items } else { return [] } }
    var object: [String: JSON]? { if case .object(let fields) = self { return fields } else { return nil } }

    /// The value as `JSONSerialization` takes it, for writing a record back: whole numbers stay integers (AT Protocol has no floats).
    var foundation: Any {
        switch self {
        case .object(let fields): return fields.mapValues(\.foundation)
        case .array(let items): return items.map(\.foundation)
        case .string(let value): return value
        case .number(let value): return value == value.rounded() && abs(value) < 9e15 ? Int(value) as Any : value
        case .bool(let value): return value
        case .null: return NSNull()
        }
    }

    /// An ISO-8601 timestamp, with or without fractional seconds.
    var date: Date? { string.flatMap(JSON.parseDate) }

    static func parseDate(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}
