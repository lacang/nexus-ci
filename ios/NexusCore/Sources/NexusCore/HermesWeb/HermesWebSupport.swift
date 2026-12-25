#if os(iOS)
import Foundation
import Security

/// Credentials and entry configuration for the Hermes full web app (WKWebView shell).
///
/// Runtime-confirmed entry (2026-12-26): host nginx port 80 serves the Hermes
/// dashboard (127.0.0.1:9119 -> /hermes/) behind Basic Auth, and the dashboard
/// itself gates pages with a password session cookie. Nothing here is guessed:
/// `/hermes/api/health` and `/hermes/chat?resume=<id>` were both verified live.
public struct HermesWebCredentials: Codable, Equatable {
    public var baseURL: String
    public var basicUsername: String
    public var basicPassword: String
    public var username: String
    public var password: String

    public init(baseURL: String = "", basicUsername: String = "", basicPassword: String = "",
                username: String = "", password: String = "") {
        self.baseURL = baseURL
        self.basicUsername = basicUsername
        self.basicPassword = basicPassword
        self.username = username
        self.password = password
    }

    public var hasDashboardLogin: Bool {
        !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !password.isEmpty
    }

    public var hasBasicAuth: Bool {
        !basicUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !basicPassword.isEmpty
    }
}

public enum HermesWebCredentialStore {
    private static let service = "com.tianshu.nexus.hermes.web"
    private static let account = "credentials"

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public static func load() -> HermesWebCredentials? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(HermesWebCredentials.self, from: data)
    }

    @discardableResult
    public static func save(_ credentials: HermesWebCredentials) -> Bool {
        let data = (try? JSONEncoder().encode(credentials)) ?? Data()
        SecItemDelete(baseQuery as CFDictionary)
        var add = baseQuery
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    public static func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}

public enum HermesWebEndpoint {
    /// Confirmed from the running environment on 2026-12-26:
    /// host nginx :80 `/hermes/` -> 127.0.0.1:9119 (Hermes dashboard + `/chat`).
    public static let runtimeConfirmedDefault = "http://120.53.91.20/hermes/"
    public static let baseURLDefaultsKey = "nexus.hermes.webBaseURL"

    public static func normalize(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil else { return nil }
        var path = components.path
        if path.isEmpty { path = "/" }
        if !path.hasSuffix("/") { path += "/" }
        components.path = path
        components.query = nil
        components.fragment = nil
        return components.url
    }

    /// Derive the confirmed public web entry from the configured Nexus server URL:
    /// same host on port 80, path `/hermes/` (the runtime-mounted dashboard).
    public static func derivedBaseURL(fromNexus serverURL: String) -> URL? {
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed), let host = components.host, !host.isEmpty else {
            return normalize(runtimeConfirmedDefault)
        }
        let authority = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return normalize("http://\(authority)/hermes/") ?? normalize(runtimeConfirmedDefault)
    }

    public static func resolveBaseURL(credentials: HermesWebCredentials, nexusServerURL: String) -> URL {
        if let saved = normalize(credentials.baseURL) { return saved }
        if let override = UserDefaults.standard.string(forKey: baseURLDefaultsKey),
           let saved = normalize(override) { return saved }
        return derivedBaseURL(fromNexus: nexusServerURL) ?? normalize(runtimeConfirmedDefault)!
    }

    public static func defaultCredentials(nexusServerURL: String) -> HermesWebCredentials {
        let base = UserDefaults.standard.string(forKey: baseURLDefaultsKey)
            ?? derivedBaseURL(fromNexus: nexusServerURL)?.absoluteString
            ?? runtimeConfirmedDefault
        return HermesWebCredentials(baseURL: base, basicUsername: "", basicPassword: "", username: "", password: "")
    }

    /// The full web chat entry. Hermes dashboard exposes `/chat?resume=<session_id>`.
    public static func entryURL(base: URL, sessionID: String?, newSession: Bool = false) -> URL {
        let basePath = base.path.hasSuffix("/") ? base.path : base.path + "/"
        let relative = sessionID != nil && !newSession ? "chat" : "chat"
        let fullPath = (basePath == "/" ? "/" : basePath) + relative
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false) ?? URLComponents()
        components.path = fullPath
        components.fragment = nil
        if let sessionID, !sessionID.isEmpty {
            components.queryItems = [URLQueryItem(name: "resume", value: sessionID)]
        } else {
            components.queryItems = nil
        }
        return components.url ?? base
    }

    public static func sessionID(from url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems else { return nil }
        for name in ["resume", "session_id", "session"] {
            if let value = items.first(where: { $0.name == name })?.value, !value.isEmpty {
                return value
            }
        }
        return nil
    }

    public static func pathPrefix(of base: URL) -> String {
        var path = base.path
        while path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// Only URLs inside the configured entry prefix stay in the shell. Everything else
    /// (other hosts, other mounts such as `/nexus/`, external links) opens in Safari.
    public static func isInternal(url: URL, base: URL) -> Bool {
        guard let a = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let b = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return false }
        guard let schemeA = a.scheme?.lowercased(), let schemeB = b.scheme?.lowercased(),
              schemeA == schemeB,
              let hostA = a.host?.lowercased(), let hostB = b.host?.lowercased(),
              hostA == hostB else { return false }
        let defaultPort = schemeB == "https" ? 443 : 80
        guard (a.port ?? defaultPort) == (b.port ?? defaultPort) else { return false }
        let prefix = pathPrefix(of: base)
        guard !prefix.isEmpty else { return true }
        let path = a.path
        return path == prefix || path.hasPrefix(prefix + "/")
    }

    public static func loginPath(in url: URL, base: URL) -> Bool {
        let path = url.path.lowercased()
        if path.hasSuffix("/login") || path == "/login" { return true }
        return false
    }
}

public enum HermesWebConnectionState: Equatable {
    case idle
    case connecting
    case reconnecting
    case online
    case offline(String)

    public var isOnline: Bool {
        if case .online = self { return true }
        return false
    }

    public var isBusy: Bool {
        switch self {
        case .connecting, .reconnecting: return true
        default: return false
        }
    }

    public var label: String {
        switch self {
        case .idle: return "未连接"
        case .connecting: return "连接中"
        case .reconnecting: return "重连中"
        case .online: return "在线"
        case .offline(let reason): return reason.isEmpty ? "离线" : "离线 · \(reason)"
        }
    }
}

public struct HermesWebLoadIssue: Equatable {
    public enum Kind: Equatable {
        case network
        case tls
        case http(Int)
        case auth
        case webContent
        case other
    }

    public let kind: Kind
    public let title: String
    public let message: String
    public let guidance: String

    public var badge: String {
        switch kind {
        case .tls: return "证书不受信任"
        case .network: return "无法连接"
        case .auth: return "需要登录"
        case .http(let status):
            if status == 401 || status == 403 { return "需要登录" }
            if (500...599).contains(status) { return "服务不可用" }
            return "无法加载"
        case .webContent: return "页面已停止"
        case .other: return "加载失败"
        }
    }
}

public enum HermesWebLoadError {
    private static let tlsCodes: Set<Int> = [
        NSURLErrorSecureConnectionFailed,
        NSURLErrorServerCertificateHasBadDate,
        NSURLErrorServerCertificateUntrusted,
        NSURLErrorServerCertificateHasUnknownRoot,
        NSURLErrorServerCertificateNotYetValid,
        NSURLErrorClientCertificateRejected,
        NSURLErrorClientCertificateRequired,
    ]

    private static let networkCodes: Set<Int> = [
        NSURLErrorCannotFindHost,
        NSURLErrorCannotConnectToHost,
        NSURLErrorDNSLookupFailed,
        NSURLErrorNotConnectedToInternet,
        NSURLErrorTimedOut,
        NSURLErrorNetworkConnectionLost,
        NSURLErrorResourceUnavailable,
        NSURLErrorInternationalRoamingOff,
        NSURLErrorCallIsActive,
        NSURLErrorDataNotAllowed,
    ]

    static func issue(for error: Error) -> HermesWebLoadIssue {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            if tlsCodes.contains(ns.code) {
                return HermesWebLoadIssue(kind: .tls, title: "无法建立受信任的 HTTPS 连接", message: "服务器证书不受信任、已过期或与地址不匹配。", guidance: "请确认地址正确，且手机已信任对应证书后重试；Nexus 不会跳过证书校验。")
            }
            if ns.code == NSURLErrorAppTransportSecurityRequiresSecureConnection {
                return HermesWebLoadIssue(kind: .tls, title: "系统拒绝了该连接", message: "当前网络策略不允许明文 HTTP。", guidance: "请在设置中改用 HTTPS 入口地址。")
            }
            if networkCodes.contains(ns.code) {
                return HermesWebLoadIssue(kind: .network, title: "无法连接到 Hermes 网页版", message: ns.code == NSURLErrorTimedOut ? "连接超时。" : "网络不可用或服务暂时没有响应。", guidance: "请确认网络与 Hermes 服务在线；网络恢复后会自动重试，也可以点“重试”。")
            }
        }
        return HermesWebLoadIssue(kind: .other, title: "无法加载此页面", message: "Hermes 网页版没有加载完成。", guidance: "点“重试”重新加载；若持续失败，请检查入口地址与 Hermes 服务状态。")
    }

    static func http(status: Int, base: URL) -> HermesWebLoadIssue {
        if status == 401 || status == 403 {
            return HermesWebLoadIssue(kind: .auth, title: "需要登录 Hermes 网页版", message: "入口认证或网页登录已失效（HTTP \(status)）。", guidance: "点“登录”输入网页版账号密码；保存后会自动预注入登录态，重启 App 也不需要再次登录。")
        }
        if status == 404 {
            return HermesWebLoadIssue(kind: .http(status), title: "找不到 Hermes 网页入口", message: "入口地址 \(base.absoluteString) 返回 404。", guidance: "请在设置里核对 Hermes 网页版入口地址（当前运行环境为 http://120.53.91.20/hermes/）。")
        }
        if (500...599).contains(status) {
            return HermesWebLoadIssue(kind: .http(status), title: "Hermes 暂时不可用", message: "服务端返回 HTTP \(status)。", guidance: "请检查 Hermes 服务/反向代理状态后重试。")
        }
        return HermesWebLoadIssue(kind: .http(status), title: "无法加载 Hermes 页面", message: "服务端返回 HTTP \(status)。", guidance: "请稍后重试或检查入口地址。")
    }
}
#endif
