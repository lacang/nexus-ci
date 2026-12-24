import Foundation

/// Nexus-HermesKit 共享错误模型：HTTP、WebSocket JSON-RPC、鉴权与解码错误统一到此。
/// 调用方不需要区分底层是 URLSession、WebSocket 还是测试替身。
public enum NexusHermesError: Error, LocalizedError, Equatable, Sendable {
    /// 401：未认证或登录过期。
    case unauthorized(String?)
    /// 403：权限不足、CSRF/来源拒绝或敏感操作未解锁。
    case forbidden(String?)
    case notFound(String?)
    case conflict(String?)
    /// 429：附带 Retry-After（秒，若服务端提供）。
    case rateLimited(retryAfter: TimeInterval?, message: String?)
    /// 400/413/415/422/5xx 等非特化 HTTP 状态。
    case server(status: Int, message: String?)
    /// 传输层失败（DNS、连接重置、离线等）；不包含凭据/请求正文。
    case network(String)
    case decoding(String)
    case timeout
    case cancelled
    case notConnected
    /// JSON-RPC 错误响应；保留 code/message/data 以便调用方判断领域码。
    case rpc(code: Int?, message: String, data: JSONValue?)
    /// 鉴权流程失败（非 401 传输错误，如 PKCE、loopback 回调缺失、会话过期）。
    case auth(String)
    case protocolViolation(String)
    case unsupportedPlatform(String)
    case unknown(String)

    public var httpStatusCode: Int? {
        switch self {
        case .unauthorized: return 401
        case .forbidden: return 403
        case .notFound: return 404
        case .conflict: return 409
        case .rateLimited: return 429
        case .server(let status, _): return status
        default: return nil
        }
    }

    public var isUnauthorized: Bool {
        if case .unauthorized = self { return true }
        return false
    }

    public var isCancelled: Bool {
        if case .cancelled = self { return true }
        return false
    }

    public var errorDescription: String? {
        switch self {
        case .unauthorized(let message): return message ?? "未认证或登录已过期"
        case .forbidden(let message): return message ?? "没有权限"
        case .notFound(let message): return message ?? "资源不存在"
        case .conflict(let message): return message ?? "操作冲突"
        case .rateLimited(let retryAfter, let message):
            if let message, !message.isEmpty { return message }
            if let retryAfter { return "请求过于频繁，请 \(Int(retryAfter)) 秒后重试" }
            return "请求过于频繁"
        case .server(let status, let message): return message ?? "服务端错误（HTTP \(status)）"
        case .network(let message): return "网络错误：\(message)"
        case .decoding(let message): return "数据解析失败：\(message)"
        case .timeout: return "请求超时"
        case .cancelled: return "请求已取消"
        case .notConnected: return "尚未连接到 Gateway"
        case .rpc(let code, let message, _):
            if let code { return "\(message)（code \(code)）" }
            return message
        case .auth(let message): return message
        case .protocolViolation(let message): return "协议错误：\(message)"
        case .unsupportedPlatform(let message): return "当前平台不支持：\(message)"
        case .unknown(let message): return message
        }
    }
}
