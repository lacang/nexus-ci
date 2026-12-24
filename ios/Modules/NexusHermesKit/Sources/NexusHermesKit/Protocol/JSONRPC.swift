import Foundation

/// JSON-RPC id：客户端请求使用数字，服务端→客户端请求可能使用字符串（如 `srq-7`）。
public enum RPCID: Hashable, Sendable, Codable {
    case number(Int)
    case string(String)

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Int.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else {
            throw DecodingError.typeMismatch(
                RPCID.self,
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "JSON-RPC id must be number or string")
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        }
    }

    public var stringValue: String {
        switch self {
        case .number(let value): return String(value)
        case .string(let value): return value
        }
    }
}

/// JSON-RPC 2.0 错误对象。
public struct JSONRPCError: Error, Codable, Equatable, Sendable, LocalizedError {
    public var code: Int?
    public var message: String
    public var data: JSONValue?

    public init(code: Int?, message: String, data: JSONValue? = nil) {
        self.code = code
        self.message = message
        self.data = data
    }

    public var errorDescription: String? { message }

    enum CodingKeys: String, CodingKey { case code, message, data }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // code 在规范中必填，但兼容服务端省略/异常类型，避免解码整体失败。
        self.code = try? container.decode(Int.self, forKey: .code)
        self.message = (try? container.decode(String.self, forKey: .message)) ?? "Hermes RPC failed"
        self.data = try? container.decode(JSONValue.self, forKey: .data)
    }
}

/// 客户端→服务端请求。
public struct JSONRPCRequest: Sendable, Equatable, Codable {
    public var id: RPCID?
    public var method: String
    public var params: JSONValue?
    /// 仅用于入站透传：保留原始完整帧；出站编码忽略该字段。
    public var raw: JSONValue?

    public init(id: RPCID?, method: String, params: JSONValue? = nil, raw: JSONValue? = nil) {
        self.id = id
        self.method = method
        self.params = params
        self.raw = raw
    }

    enum CodingKeys: String, CodingKey { case jsonrpc, id, method, params }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(RPCID.self, forKey: .id)
        self.method = try container.decode(String.self, forKey: .method)
        self.params = try container.decodeIfPresent(JSONValue.self, forKey: .params)
        self.raw = nil
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("2.0", forKey: .jsonrpc)
        try container.encodeIfPresent(id, forKey: .id)
        try container.encode(method, forKey: .method)
        try container.encodeIfPresent(params, forKey: .params)
    }
}

/// 服务端→客户端响应。
public struct JSONRPCResponse: Sendable, Equatable, Codable {
    public var id: RPCID?
    public var result: JSONValue?
    public var error: JSONRPCError?
    public var raw: JSONValue?

    public init(id: RPCID?, result: JSONValue? = nil, error: JSONRPCError? = nil, raw: JSONValue? = nil) {
        self.id = id
        self.result = result
        self.error = error
        self.raw = raw
    }

    enum CodingKeys: String, CodingKey { case jsonrpc, id, result, error }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(RPCID.self, forKey: .id)
        self.result = try container.decodeIfPresent(JSONValue.self, forKey: .result)
        self.error = try container.decodeIfPresent(JSONRPCError.self, forKey: .error)
        self.raw = nil
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("2.0", forKey: .jsonrpc)
        try container.encodeIfPresent(id, forKey: .id)
        if let result {
            try container.encode(result, forKey: .result)
        } else if let error {
            try container.encode(error, forKey: .error)
        } else {
            try container.encode(JSONValue.null, forKey: .result)
        }
    }
}

/// 入站 JSON-RPC 帧（请求/响应/通知/无效帧）。
public enum JSONRPCInbound: Sendable, Equatable {
    case request(JSONRPCRequest)
    case response(JSONRPCResponse)
    case notification(method: String, params: JSONValue?, raw: JSONValue)
    case invalid(raw: JSONValue)
}

/// 编解码器：newline-delimited JSON-RPC 2.0。
///
/// 入站解析不丢弃未知顶层字段：请求的 `raw` 与通知的 `raw` 保留原始对象。
public enum JSONRPCCodec {
    public static func encodeLine<T: Encodable>(_ value: T) throws -> String {
        let data = try JSONEncoder().encode(value)
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    public static func decodeInbound(line: String) throws -> JSONRPCInbound {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw = JSONValue(jsonString: trimmed) else {
            throw NexusHermesError.protocolViolation("invalid JSON frame")
        }
        return try decodeInbound(raw: raw)
    }

    public static func decodeInbound(raw: JSONValue) throws -> JSONRPCInbound {
        guard case .object(let object) = raw else {
            return .invalid(raw: raw)
        }
        let method = object["method"]?.stringValue
        let id = try? object["id"]?.decoded(RPCID.self)
        let params = object["params"]
        let hasResult = object.keys.contains("result")
        let hasError = object.keys.contains("error")

        if let method {
            if let id {
                // 服务端→客户端请求（method + id）；event 带 id 的情况按请求透传，不误当通知。
                return .request(JSONRPCRequest(id: id, method: method, params: params, raw: raw))
            }
            return .notification(method: method, params: params, raw: raw)
        }

        if hasResult || hasError {
            let result = object["result"]
            let error: JSONRPCError? = {
                guard let value = object["error"] else { return nil }
                return try? value.decoded(JSONRPCError.self)
            }()
            return .response(JSONRPCResponse(id: id, result: result, error: error, raw: raw))
        }

        return .invalid(raw: raw)
    }
}
