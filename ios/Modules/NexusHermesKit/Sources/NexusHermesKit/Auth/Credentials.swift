import Foundation

/// 本地保存的服务器凭据。`sessionToken` 为部署 session token / basic 会话；`accessToken` /
/// `refreshToken` 为 Native OAuth 令牌。禁止把实例值写入日志。
public struct Credentials: Codable, Sendable, Equatable {
    public var serverURL: URL
    public var sessionToken: String?
    public var accessToken: String?
    public var refreshToken: String?
    public var tokenType: String?
    public var provider: String?
    public var userID: String?
    public var loginID: String?
    public var expiresAt: Date?
    public var issuedAt: Date

    public init(
        serverURL: URL,
        sessionToken: String? = nil,
        accessToken: String? = nil,
        refreshToken: String? = nil,
        tokenType: String? = nil,
        provider: String? = nil,
        userID: String? = nil,
        loginID: String? = nil,
        expiresAt: Date? = nil,
        issuedAt: Date = Date()
    ) {
        self.serverURL = serverURL
        self.sessionToken = sessionToken
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.tokenType = tokenType
        self.provider = provider
        self.userID = userID
        self.loginID = loginID
        self.expiresAt = expiresAt
        self.issuedAt = issuedAt
    }

    /// 过期判断；默认预留 30s 刷新窗口，避免请求发出时刚好过期。
    public func isExpired(now: Date = Date(), leeway: TimeInterval = 30) -> Bool {
        guard let expiresAt else { return false }
        return expiresAt <= now.addingTimeInterval(leeway)
    }

    /// 优先 OAuth access token，其次部署 session token。
    public var bearerToken: String? {
        if let accessToken, !accessToken.isEmpty { return accessToken }
        if let sessionToken, !sessionToken.isEmpty { return sessionToken }
        return nil
    }

    public var hasRefreshToken: Bool {
        guard let refreshToken else { return false }
        return !refreshToken.isEmpty
    }

    /// 脱敏摘要（用于日志/诊断，不包含任何 token 值）。
    public var redactedSummary: String {
        "server=\(SecretRedactor.redact(url: serverURL)) provider=\(provider ?? "-") hasAccess=\(accessToken?.isEmpty == false) hasRefresh=\(refreshToken?.isEmpty == false) hasSession=\(sessionToken?.isEmpty == false)"
    }
}

/// Native OAuth `POST /auth/native/token`、`refresh` 的响应体。
public struct NativeTokenResponse: Codable, Sendable, Equatable {
    public var loginID: String?
    public var accessToken: String?
    public var refreshToken: String?
    public var tokenType: String?
    public var expiresAt: Double?
    public var provider: String?
    public var userID: String?

    public init(loginID: String? = nil, accessToken: String? = nil, refreshToken: String? = nil, tokenType: String? = nil, expiresAt: Double? = nil, provider: String? = nil, userID: String? = nil) {
        self.loginID = loginID
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.tokenType = tokenType
        self.expiresAt = expiresAt
        self.provider = provider
        self.userID = userID
    }

    public enum CodingKeys: String, CodingKey {
        case provider
        case loginID = "login_id"
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case tokenType = "token_type"
        case expiresAt = "expires_at"
        case userID = "user_id"
    }

    /// `expires_at` 官方为 epoch 秒；兼容毫秒。无法解析时返回 nil（不伪造过期时间）。
    public var expiresDate: Date? {
        guard let expiresAt, expiresAt > 0 else { return nil }
        let seconds = expiresAt > 1_000_000_000_000 ? expiresAt / 1000 : expiresAt
        return Date(timeIntervalSince1970: seconds)
    }

    public func credentials(serverURL: URL, issuedAt: Date = Date()) -> Credentials {
        Credentials(
            serverURL: serverURL,
            accessToken: accessToken,
            refreshToken: refreshToken,
            tokenType: tokenType,
            provider: provider,
            userID: userID,
            loginID: loginID,
            expiresAt: expiresDate,
            issuedAt: issuedAt
        )
    }
}

public struct WSTicket: Codable, Sendable, Equatable {
    public var ticket: String
    public var ttlSeconds: Int?

    public init(ticket: String, ttlSeconds: Int? = nil) {
        self.ticket = ticket
        self.ttlSeconds = ttlSeconds
    }

    public enum CodingKeys: String, CodingKey {
        case ticket
        case ttlSeconds = "ttl_seconds"
    }

    public var description: String { "WSTicket(***)" }
}

public struct PasswordLoginResult: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var next: String?

    public init(ok: Bool? = nil, next: String? = nil) {
        self.ok = ok
        self.next = next
    }
}

public struct NativeLogoutResult: Codable, Sendable, Equatable {
    public var revoked: Bool?

    public init(revoked: Bool? = nil) {
        self.revoked = revoked
    }
}
