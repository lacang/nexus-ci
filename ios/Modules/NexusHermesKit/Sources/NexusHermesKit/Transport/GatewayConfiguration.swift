import Foundation

/// Gateway WebSocket 鉴权方式。`description` 固定脱敏，不会泄露 token/ticket。
public enum GatewayAuth: Sendable, Equatable, CustomStringConvertible {
    case token(String)
    case ticket(String)
    case none

    public var description: String {
        switch self {
        case .token: return "token(***)"
        case .ticket: return "ticket(***)"
        case .none: return "none"
        }
    }
}

/// Gateway 连接参数。
public struct GatewayConnectionConfiguration: Sendable, Equatable {
    public var serverURL: URL
    public var auth: GatewayAuth
    /// 官方稳定子协议；本地私有连接可由调用方追加 ticket 子协议。
    public var subprotocol: String
    public var endpointPath: String
    public var headers: [String: String]

    public init(
        serverURL: URL,
        auth: GatewayAuth,
        subprotocol: String = "hermes-gateway-v1",
        endpointPath: String = "api/ws",
        headers: [String: String] = [:]
    ) {
        self.serverURL = serverURL
        self.auth = auth
        self.subprotocol = subprotocol
        self.endpointPath = endpointPath
        self.headers = headers
    }

    public var subprotocols: [String] {
        var values = [subprotocol]
        if case .ticket(let ticket) = auth, !ticket.isEmpty {
            // 兼容只接受子协议票据的网关；query ticket 仍同时提供。
            values.append("hermes-gateway-ticket.\(ticket)")
        }
        return values
    }

    /// 将 http(s) 服务地址转换为 ws(s) `/api/ws`，并附带 token 或一次性 ticket。
    public func resolvedURL() throws -> URL {
        guard var components = URLComponents(url: serverURL, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw NexusHermesError.protocolViolation("Gateway serverURL must be http(s)")
        }
        components.scheme = scheme == "https" ? "wss" : "ws"
        var path = components.path
        if path.hasSuffix("/") { path.removeLast() }
        let endpoint = endpointPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !path.hasSuffix("/" + endpoint) {
            path += "/" + endpoint
        }
        components.path = path
        var queryItems = components.queryItems ?? []
        switch auth {
        case .token(let token):
            queryItems.append(URLQueryItem(name: "token", value: token))
        case .ticket(let ticket):
            queryItems.append(URLQueryItem(name: "ticket", value: ticket))
        case .none:
            break
        }
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        guard let url = components.url else {
            throw NexusHermesError.protocolViolation("Cannot build gateway URL")
        }
        return url
    }

    /// 脱敏后的连接描述，可安全写入日志。
    public var redactedDescription: String {
        guard let url = try? resolvedURL() else { return "invalid gateway url" }
        return SecretRedactor.redact(url: url)
    }
}

/// 重连退避 + 稳定窗口策略；纯函数便于测试。
public struct ReconnectBackoff: Sendable, Equatable {
    public var baseDelayMs: Double
    public var capMs: Double
    public var stableOpenMs: Double
    public var jitter: Bool

    public init(baseDelayMs: Double = 300, capMs: Double = 15_000, stableOpenMs: Double = 5_000, jitter: Bool = true) {
        self.baseDelayMs = baseDelayMs
        self.capMs = capMs
        self.stableOpenMs = stableOpenMs
        self.jitter = jitter
    }

    /// 第 `attempt` 次重试（0 起始）的延迟毫秒。默认 full jitter：uniform [0, ceiling]。
    public func delayMs(attempt: Int, random: @Sendable () -> Double = { Double.random(in: 0..<1) }) -> Double {
        let safeAttempt = max(0, min(attempt, 32))
        let ceiling = min(capMs, baseDelayMs * pow(2, Double(safeAttempt)))
        if jitter {
            let fraction = max(0, min(random(), 1))
            return fraction * ceiling
        }
        return ceiling
    }

    /// 连接从打开到断开是否已达到稳定窗口（达到后重置退避梯子）。
    public func isStableOpen(openedAt: Date?, now: Date = Date()) -> Bool {
        guard let openedAt else { return false }
        return now.timeIntervalSince(openedAt) * 1000 >= stableOpenMs
    }
}
