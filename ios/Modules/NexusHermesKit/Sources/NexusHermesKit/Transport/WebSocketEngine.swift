import Foundation

/// WebSocket 连接参数。认证 token/ticket 只放在 URL query 或子协议中；
/// `description` 不输出这些敏感值。
public struct WebSocketConnectRequest: Sendable, Equatable {
    public var url: URL
    public var subprotocols: [String]
    public var headers: [String: String]

    public init(url: URL, subprotocols: [String] = [], headers: [String: String] = [:]) {
        self.url = url
        self.subprotocols = subprotocols
        self.headers = headers
    }
}

public enum WebSocketFrame: Sendable, Equatable {
    case text(String)
    case binary(Data)
    case close(code: Int?, reason: String)
}

/// 可替换的 WebSocket 抽象：生产使用 `URLSessionWebSocketEngine`，测试使用内存替身。
public protocol GatewaySocket: Sendable {
    func send(_ text: String) async throws
    func receive() async throws -> WebSocketFrame
    func close() async
}

public protocol WebSocketEngine: Sendable {
    func connect(_ request: WebSocketConnectRequest) async throws -> any GatewaySocket
}

/// Linux 或受限平台上的兜底（测试用替身时不需要真实实现）。
public struct UnsupportedWebSocketEngine: WebSocketEngine {
    public let reason: String

    public init(reason: String = "WebSocketEngine is not available on this platform") {
        self.reason = reason
    }

    public func connect(_ request: WebSocketConnectRequest) async throws -> any GatewaySocket {
        throw NexusHermesError.unsupportedPlatform(reason)
    }
}
