import Foundation

private struct NativeTokenRequest: Encodable {
    let code: String
    let codeVerifier: String
    enum CodingKeys: String, CodingKey {
        case code
        case codeVerifier = "code_verifier"
    }
}

private struct NativeRefreshRequest: Encodable {
    let refreshToken: String
    let provider: String
    enum CodingKeys: String, CodingKey {
        case provider
        case refreshToken = "refresh_token"
    }
}

private struct NativeLogoutRequest: Encodable {
    let loginID: String
    let token: String
    let accessToken: String
    enum CodingKeys: String, CodingKey {
        case token
        case loginID = "login_id"
        case accessToken = "access_token"
    }
}

private struct PasswordLoginRequest: Encodable {
    let provider: String
    let username: String
    let password: String
    let next: String
}

private struct EmptyBody: Encodable {}

/// Hermes Dashboard/native auth REST 客户端。所有端点均通过 `HTTPClient`，
/// 错误统一为 `NexusHermesError`，不记录 token 值。
public struct HermesAuthClient: Sendable {
    public let http: HTTPClient

    public init(http: HTTPClient) {
        self.http = http
    }

    public var serverURL: URL { http.baseURL }

    /// `GET /auth/native/authorize` 的完整 PKCE 授权请求。
    public func makeAuthorizationRequest(
        provider: String? = nil,
        redirectURI: String,
        state: String? = nil
    ) throws -> PKCEAuthorizationRequest {
        try NativeOAuth.makeAuthorizationRequest(
            baseURL: http.baseURL,
            provider: provider,
            redirectURI: redirectURI,
            state: state
        )
    }

    /// `POST /auth/native/token`：loopback code + PKCE verifier 换取 Bearer token。
    public func exchangeCode(code: String, verifier: String) async throws -> Credentials {
        let body = NativeTokenRequest(code: code, codeVerifier: verifier)
        let response: NativeTokenResponse = try await http.postJSON(
            NativeTokenResponse.self,
            path: "auth/native/token",
            body: body,
            auth: HTTPAuth.none
        )
        return try validatedCredentials(from: response)
    }

    /// `POST /auth/native/refresh`：轮换 refresh token。401 由上层视为登录过期。
    public func refresh(refreshToken: String, provider: String? = nil) async throws -> Credentials {
        let body = NativeRefreshRequest(refreshToken: refreshToken, provider: provider ?? "")
        let response: NativeTokenResponse = try await http.postJSON(
            NativeTokenResponse.self,
            path: "auth/native/refresh",
            body: body,
            auth: HTTPAuth.none
        )
        return try validatedCredentials(from: response)
    }

    /// `POST /auth/native/logout`：撤销该 login 的 token 与连接。
    public func logout(loginID: String?, token: String, accessToken: String? = nil) async throws -> Bool {
        let body = NativeLogoutRequest(loginID: loginID ?? "", token: token, accessToken: accessToken ?? "")
        let response: NativeLogoutResult = try await http.postJSON(
            NativeLogoutResult.self,
            path: "auth/native/logout",
            body: body,
            auth: HTTPAuth.none
        )
        return response.revoked ?? false
    }

    /// `POST /api/auth/ws-ticket`：gated 登录使用。
    public func requestWSTicket(token: String) async throws -> WSTicket {
        try await http.postJSON(
            WSTicket.self,
            path: "api/auth/ws-ticket",
            body: EmptyBody(),
            auth: .bearer(token)
        )
    }

    /// `POST /api/webapp/socket-ticket?socket=gateway`：实测 loopback 实例的有效 socket ticket 端点
    ///（`/api/auth/ws-ticket` 在 loopback session token 下返回 401）。
    public func requestWebappSocketTicket(token: String) async throws -> WSTicket {
        let body = try http.encodeJSON(EmptyBody())
        return try await http.json(
            WSTicket.self,
            path: "api/webapp/socket-ticket",
            method: "POST",
            query: ["socket": "gateway"],
            body: body,
            auth: .bearer(token)
        )
    }

    /// 预留：`POST /auth/password-login`（basic/密码 provider；不推荐公网使用）。
    public func passwordLogin(provider: String, username: String, password: String) async throws -> PasswordLoginResult {
        let body = PasswordLoginRequest(provider: provider, username: username, password: password, next: "")
        return try await http.postJSON(
            PasswordLoginResult.self,
            path: "auth/password-login",
            body: body,
            auth: HTTPAuth.none
        )
    }

    private func validatedCredentials(from response: NativeTokenResponse) throws -> Credentials {
        guard let access = response.accessToken, !access.isEmpty else {
            throw NexusHermesError.auth("token 响应缺少 access_token")
        }
        return response.credentials(serverURL: http.baseURL)
    }
}
