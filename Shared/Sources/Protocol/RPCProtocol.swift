import Foundation

// MARK: - RPC 信封（参考 DSH Go 的 wire 协议）
// POST /api/<endpoint>
// 请求体: { "endpoint": "session/prompt", "args": {...} }
// 响应体: { "ok": true, "value": {...} } 或 { "ok": false, "error": {code, message} }

public struct RPCRequest: Codable, Sendable {
    public let endpoint: String
    public let args: [String: AnyCodable]

    public init(endpoint: String, args: [String: AnyCodable]) {
        self.endpoint = endpoint
        self.args = args
    }
}

public struct RPCResponse: Codable, Sendable {
    public let ok: Bool
    public let value: AnyCodable?
    public let error: RPCError?

    public struct RPCError: Codable, Sendable {
        public let code: String
        public let message: String
    }
}

// MARK: - 任意 JSON 值（支持 String/Int/Bool/Double/数组/字典）

public enum AnyCodable: Codable, Sendable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([AnyCodable])
    case object([String: AnyCodable])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let v = try? container.decode(String.self) { self = .string(v); return }
        if let v = try? container.decode(Int.self) { self = .int(v); return }
        if let v = try? container.decode(Double.self) { self = .double(v); return }
        if let v = try? container.decode(Bool.self) { self = .bool(v); return }
        if let v = try? container.decode([AnyCodable].self) { self = .array(v); return }
        if let v = try? container.decode([String: AnyCodable].self) { self = .object(v); return }
        self = .null
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let v): try container.encode(v)
        case .int(let v): try container.encode(v)
        case .double(let v): try container.encode(v)
        case .bool(let v): try container.encode(v)
        case .array(let v): try container.encode(v)
        case .object(let v): try container.encode(v)
        case .null: try container.encodeNil()
        }
    }

    // 便利构造
    public static func from(_ value: Any) -> AnyCodable {
        if let v = value as? String { return .string(v) }
        if let v = value as? Int { return .int(v) }
        if let v = value as? Double { return .double(v) }
        if let v = value as? Bool { return .bool(v) }
        if let v = value as? [Any] { return .array(v.map { from($0) }) }
        if let v = value as? [String: Any] { return .object(v.mapValues { from($0) }) }
        return .null
    }

    // 便利提取
    public var stringValue: String? {
        if case .string(let v) = self { return v }
        return nil
    }

    public var intValue: Int? {
        if case .int(let v) = self { return v }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }

    public var objectValue: [String: AnyCodable]? {
        if case .object(let v) = self { return v }
        return nil
    }
}
