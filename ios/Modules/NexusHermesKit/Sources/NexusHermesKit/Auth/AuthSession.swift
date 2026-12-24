import Foundation

/// 任意可提供 Bearer token 的对象（静态 token、`AuthSession` 等）。
public protocol ServerTokenProviding: Sendable {
    func bearerToken() async throws -> String
}

public struct StaticTokenProvider: ServerTokenProviding {
    public let token: String

    public init(token: String) {
        self.token = token
    }

    public func bearerToken() async throws -> String {
        token
    }
}

/// 管理本地凭据生命周期：加载/保存、过期判断、单飞 refresh、WS ticket 获取与 401 重试。
/// 不记录 token；`redactedSummary` 可安全输出。
public actor AuthSession: ServerTokenProviding {
    public let serverURL: URL
    private let client: HermesAuthClient
    private let store: any CredentialStore
    private let now: @Sendable () -> Date
    private let refreshLeeway: TimeInterval

    private var credentials: Credentials?
    private var loaded = false
    private var refreshTask: Task<Credentials, Error>?

    public init(
        serverURL: URL,
        client: HermesAuthClient,
        store: any CredentialStore,
        now: @escaping @Sendable () -> Date = { Date() },
        refreshLeeway: TimeInterval = 30
    ) {
        self.serverURL = serverURL
        self.client = client
        self.store = store
        self.now = now
        self.refreshLeeway = refreshLeeway
    }

    public func load() async throws -> Credentials? {
        if loaded { return credentials }
        let stored = try await store.loadCredentials()
        credentials = stored
        loaded = true
        return stored
    }

    public func currentCredentials() async throws -> Credentials? {
        try await load()
    }

    public func save(_ credentials: Credentials) async throws {
        self.credentials = credentials
        loaded = true
        try await store.saveCredentials(credentials)
    }

    public func clear() async throws {
        credentials = nil
        loaded = true
        try await store.deleteCredentials()
    }

    public func exchangeCode(_ code: String, verifier: String) async throws -> Credentials {
        var creds = try await client.exchangeCode(code: code, verifier: verifier)
        creds.serverURL = serverURL
        try await save(creds)
        return creds
    }

    /// 登录状态下的 access token；过期则刷新（若可刷新）。
    public func bearerToken() async throws -> String {
        guard let current = try await load() else {
            throw NexusHermesError.unauthorized("尚未登录")
        }
        if let access = current.accessToken, !access.isEmpty, !current.isExpired(now: now(), leeway: refreshLeeway) {
            return access
        }
        if current.hasRefreshToken {
            let refreshed = try await refreshIfNeeded(force: true)
            if let access = refreshed.accessToken, !access.isEmpty { return access }
        }
        if let session = current.sessionToken, !session.isEmpty {
            return session
        }
        if let access = current.accessToken, !access.isEmpty {
            // 到这里说明 access token 已过期且没有可用的 refresh/session token。
            throw NexusHermesError.unauthorized("访问令牌已过期，请重新登录")
        }
        throw NexusHermesError.auth("没有可用的访问令牌")
    }

    /// 若凭据即将过期且存在 refresh token，执行单飞刷新并落盘。
    public func refreshIfNeeded() async throws -> Credentials {
        try await refreshIfNeeded(force: false)
    }

    private func refreshIfNeeded(force: Bool) async throws -> Credentials {
        guard let current = try await load() else {
            throw NexusHermesError.unauthorized("尚未登录")
        }
        if !force, !current.isExpired(now: now(), leeway: refreshLeeway) {
            return current
        }
        if let existing = refreshTask {
            return try await existing.value
        }
        guard let refreshToken = current.refreshToken, !refreshToken.isEmpty else {
            throw NexusHermesError.unauthorized("登录已过期，且没有 refresh token")
        }

        let client = self.client
        let provider = current.provider
        let targetServerURL = current.serverURL
        let issuedAt = now()
        let task = Task { () -> Credentials in
            var refreshed = try await client.refresh(refreshToken: refreshToken, provider: provider)
            refreshed.serverURL = targetServerURL
            refreshed.issuedAt = issuedAt
            if refreshed.loginID == nil { refreshed.loginID = current.loginID }
            return refreshed
        }
        refreshTask = task

        do {
            let refreshed = try await task.value
            refreshTask = nil
            credentials = refreshed
            loaded = true
            try await store.saveCredentials(refreshed)
            return refreshed
        } catch let error as NexusHermesError {
            refreshTask = nil
            if error.isUnauthorized {
                credentials = nil
                loaded = true
                try? await store.deleteCredentials()
                throw NexusHermesError.auth("登录已过期，请重新登录")
            }
            throw error
        } catch {
            refreshTask = nil
            throw NexusHermesError.network((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    /// 获取一次性 WS ticket；若现有 token 401 且可刷新，刷新后重试一次。
    public func requestWSTicket() async throws -> WSTicket {
        let token = try await bearerToken()
        do {
            return try await client.requestWSTicket(token: token)
        } catch let error as NexusHermesError where error.isUnauthorized {
            guard let current = try await load(), current.hasRefreshToken else { throw error }
            let refreshed = try await refreshIfNeeded(force: true)
            guard let newToken = refreshed.accessToken ?? refreshed.sessionToken else {
                throw NexusHermesError.auth("刷新后没有可用访问令牌")
            }
            return try await client.requestWSTicket(token: newToken)
        }
    }

    /// 登出：尽力撤销服务端 token，并清除本地凭据（无论远端是否成功）。
    public func logout() async throws {
        if let current = try await load() {
            let token = current.refreshToken ?? current.accessToken ?? current.sessionToken ?? ""
            if !token.isEmpty {
                _ = try? await client.logout(loginID: current.loginID, token: token, accessToken: current.accessToken)
            }
        }
        try await clear()
    }

    /// 脱敏状态摘要，可用于日志/诊断。
    public func redactedSummary() async -> String {
        guard let current = (try? await load()) ?? nil else { return "credentials=none" }
        return current.redactedSummary
    }
}
