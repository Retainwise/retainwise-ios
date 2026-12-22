import Foundation

/// A JSON value: traits, event properties, answers and survey payloads.
/// Literals work: `["plan": "pro", "seats": 3, "trial": false]`.
public enum RetainwiseValue: Equatable, Sendable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case null
    case array([RetainwiseValue])
    case object([String: RetainwiseValue])

    /// Converts plain Swift values (String, numbers, Bool, Date, URL, arrays, dictionaries, NSNull). Anything else is nil.
    public init?(any value: Any?) {
        guard let value = value else { self = .null; return }
        switch value {
        case let v as RetainwiseValue: self = v
        case let v as String: self = .string(v)
        case let n as NSNumber where type(of: value) is NSNumber.Type:
            // From JSONSerialization or Objective-C: tell booleans, whole numbers and fractions apart.
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                self = .bool(n.boolValue)
            } else if String(cString: n.objCType) == "d" || String(cString: n.objCType) == "f" {
                self = n.doubleValue.isFinite ? .double(n.doubleValue) : .null
            } else {
                self = .int(n.intValue)
            }
        case let v as Bool: self = .bool(v)
        case let v as Int: self = .int(v)
        case let v as Int8: self = .int(Int(v))
        case let v as Int16: self = .int(Int(v))
        case let v as Int32: self = .int(Int(v))
        case let v as Int64: self = .int(Int(truncatingIfNeeded: v))
        case let v as UInt: self = .int(Int(truncatingIfNeeded: v))
        case let v as UInt32: self = .int(Int(v))
        case let v as Double: self = v.isFinite ? .double(v) : .null
        case let v as Float: self = v.isFinite ? .double(Double(v)) : .null
        case let v as Date: self = .string(RetainwiseValue.iso8601(v))
        case let v as URL: self = .string(v.absoluteString)
        case is NSNull: self = .null
        case let v as [Any]: self = .array(v.compactMap { RetainwiseValue(any: $0) })
        case let v as [String: Any]:
            var o: [String: RetainwiseValue] = [:]
            for (k, x) in v { if let j = RetainwiseValue(any: x) { o[k] = j } }
            self = .object(o)
        default: return nil
        }
    }

    static func iso8601(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: d)
    }

    public var stringValue: String? { if case .string(let s) = self { return s }; return nil }
    public var boolValue: Bool? { if case .bool(let b) = self { return b }; return nil }
    public var arrayValue: [RetainwiseValue]? { if case .array(let a) = self { return a }; return nil }
    public var objectValue: [String: RetainwiseValue]? { if case .object(let o) = self { return o }; return nil }
    public var isNull: Bool { if case .null = self { return true }; return false }

    /// A number (Int or Double), as Double.
    public var numberValue: Double? {
        switch self {
        case .int(let i): return Double(i)
        case .double(let d): return d
        default: return nil
        }
    }

    public var intValue: Int? {
        switch self {
        case .int(let i): return i
        case .double(let d) where d.rounded() == d && abs(d) < 1e15: return Int(d)
        default: return nil
        }
    }

    public subscript(key: String) -> RetainwiseValue? { objectValue?[key] }

    /// JavaScript's String(v) for scalars: 3 → "3", 1.5 → "1.5", true → "true".
    var jsString: String? {
        switch self {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .double(let d): return RetainwiseValue.jsNumber(d)
        case .bool(let b): return b ? "true" : "false"
        default: return nil
        }
    }

    static func jsNumber(_ d: Double) -> String {
        if d.rounded() == d && abs(d) < 1e15 { return String(Int(d)) }
        return String(d)
    }

    /// Only flat, plain values travel (strings cut to 500 characters), like the widget's flat().
    static func flat(_ o: [String: RetainwiseValue]) -> [String: RetainwiseValue] {
        var out: [String: RetainwiseValue] = [:]
        for (k, v) in o {
            switch v {
            case .string(let s): out[k] = .string(String(s.prefix(500)))
            case .int, .double, .bool, .null: out[k] = v
            default: continue
            }
        }
        return out
    }
}

extension RetainwiseValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral,
    ExpressibleByBooleanLiteral, ExpressibleByNilLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .int(value) }
    public init(floatLiteral value: Double) { self = .double(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(nilLiteral: ()) { self = .null }
    public init(arrayLiteral elements: RetainwiseValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, RetainwiseValue)...) {
        var o: [String: RetainwiseValue] = [:]
        for (k, v) in elements { o[k] = v }
        self = .object(o)
    }
}

extension RetainwiseValue: Codable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let i = try? c.decode(Int.self) { self = .int(i); return }
        if let d = try? c.decode(Double.self) { self = .double(d); return }
        if let s = try? c.decode(String.self) { self = .string(s); return }
        if let a = try? c.decode([RetainwiseValue].self) { self = .array(a); return }
        if let o = try? c.decode([String: RetainwiseValue].self) { self = .object(o); return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "Not a JSON value")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .int(let i): try c.encode(i)
        case .double(let d): try c.encode(d)
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

typealias JSONObject = [String: RetainwiseValue]
