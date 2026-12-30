import Foundation

/// One JSON value as the server sent it. Integers stay integers, so an ID goes back as the same
/// number; key order is not kept (JSON objects are unordered, and Go's binder agrees).
enum JSONValue: Hashable, Sendable, Codable {
    case null
    case bool(Bool)
    case integer(Int64)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        // Bool before Int64: JSONDecoder refuses 1 as a Bool, and true as an Int64.
        if c.decodeNil() {
            self = .null
        } else if let value = try? c.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? c.decode(Int64.self) {
            self = .integer(value)
        } else if let value = try? c.decode(Double.self) {
            self = .number(value)
        } else if let value = try? c.decode(String.self) {
            self = .string(value)
        } else if let value = try? c.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try c.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let value): try c.encode(value)
        case .integer(let value): try c.encode(value)
        // JSON has no NaN or infinity, and decoding never makes one; null keeps encoding total.
        case .number(let value): value.isFinite ? try c.encode(value) : try c.encodeNil()
        case .string(let value): try c.encode(value)
        case .array(let value): try c.encode(value)
        case .object(let value): try c.encode(value)
        }
    }
}

typealias JSONObject = [String: JSONValue]

extension PhotoRef {
    /// Nil for a missing key too: Meerkat 1.8.0 sends no `image`.
    init?(meerkat value: JSONValue?) {
        guard case .string(let name)? = value else { return nil }
        self.init(meerkat: name)
    }
}
