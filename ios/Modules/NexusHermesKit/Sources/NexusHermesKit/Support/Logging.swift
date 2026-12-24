import Foundation

public enum NexusHermesLogLevel: String, Sendable {
    case debug, info, warning, error
}

/// 日志抽象。库本身不直接 `print`，由宿主注入；默认实现不记录任何内容。
public protocol GatewayLogger: Sendable {
    func log(_ level: NexusHermesLogLevel, _ message: String)
}

public struct NoopLogger: GatewayLogger {
    public init() {}
    public func log(_ level: NexusHermesLogLevel, _ message: String) {}
}

/// 脱敏工具：任何需要输出 URL/文本的日志都先经过这里。
/// 不记录 token/ticket/access_token/refresh_token/code_verifier/password 的值。
public enum SecretRedactor {
    private static let sensitiveKeys: Set<String> = [
        "token", "ticket", "access_token", "refresh_token", "id_token",
        "code_verifier", "code", "password", "secret", "authorization",
        "cookie", "api_key", "apikey", "key", "x-hermes-session-token",
    ]

    public static func redact(url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return redact(text: url.absoluteString)
        }
        components.user = nil
        components.password = nil
        if let items = components.queryItems {
            components.queryItems = items.map { item in
                if sensitiveKeys.contains(item.name.lowercased()) {
                    return URLQueryItem(name: item.name, value: "***")
                }
                return URLQueryItem(name: item.name, value: item.value.map(redact(text:)) ?? item.value)
            }
        }
        return components.string ?? "***"
    }

    public static func redact(text: String) -> String {
        var output = text
        // Authorization: Bearer xxx / Basic xxx
        output = replace(pattern: #"(?i)(authorization\s*[:=]\s*(?:bearer\s+)?)([^\s,;]+)"#, in: output, replacement: "$1***")
        // key=value / key: value（仅敏感 key）
        for key in sensitiveKeys {
            let escaped = NSRegularExpression.escapedPattern(for: key)
            output = replace(
                pattern: "(?i)([\"']?\(escaped)[\"']?\\s*[:=]\\s*[\"']?)([^\\s&\"',;}\\]]+)",
                in: output,
                replacement: "$1***"
            )
        }
        return output
    }

    private static func replace(pattern: String, in text: String, replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: replacement)
    }
}

/// 包装任意 logger，输出前统一脱敏。
public struct RedactingLogger: GatewayLogger {
    private let upstream: any GatewayLogger

    public init(upstream: any GatewayLogger) {
        self.upstream = upstream
    }

    public func log(_ level: NexusHermesLogLevel, _ message: String) {
        upstream.log(level, SecretRedactor.redact(text: message))
    }
}
