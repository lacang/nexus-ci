import Foundation

/// HTTP 鉴权方式。`.sessionToken` 同时提供 Bearer 与 `X-Hermes-Session-Token`（官方两种入口均接受）。
public enum HTTPAuth: Sendable, Equatable, CustomStringConvertible {
    case none
    case bearer(String)
    case sessionToken(String)

    public var headers: [String: String] {
        switch self {
        case .none:
            return [:]
        case .bearer(let token):
            return ["Authorization": "Bearer \(token)"]
        case .sessionToken(let token):
            return [
                "Authorization": "Bearer \(token)",
                "X-Hermes-Session-Token": token,
            ]
        }
    }

    public var description: String {
        switch self {
        case .none: return "none"
        case .bearer: return "bearer(***)"
        case .sessionToken: return "sessionToken(***)"
        }
    }
}

public struct HTTPRequest: Sendable, Equatable {
    public var method: String
    public var url: URL
    public var headers: [String: String]
    public var body: Data?
    public var timeout: TimeInterval?

    public init(method: String = "GET", url: URL, headers: [String: String] = [:], body: Data? = nil, timeout: TimeInterval? = nil) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
        self.timeout = timeout
    }
}

public struct HTTPResponse: Sendable, Equatable {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: Data

    public init(statusCode: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.statusCode = statusCode
        // 统一小写 header 名，避免大小写差异影响读取。
        var normalized: [String: String] = [:]
        for (name, value) in headers {
            normalized[name.lowercased()] = value
        }
        self.headers = normalized
        self.body = body
    }

    public func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }
}

/// HTTP 传输抽象；生产实现为 `URLSessionHTTPTransport`，测试用内存替身。
public protocol HTTPTransport: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

/// 支持逐行流式读取（SSE）的传输。
public protocol HTTPStreamingTransport: HTTPTransport {
    func streamLines(_ request: HTTPRequest) -> AsyncThrowingStream<String, Error>
}
