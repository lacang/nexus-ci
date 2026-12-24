import XCTest
@testable import NexusHermesKit

private final class IntCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func increment() {
        lock.lock(); value += 1; lock.unlock()
    }
    var current: Int {
        lock.lock(); defer { lock.unlock() }
        return value
    }
}

private final class CapturingLogger: GatewayLogger, @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [String] = []
    func log(_ level: NexusHermesLogLevel, _ message: String) {
        lock.lock(); messages.append(message); lock.unlock()
    }
    var all: [String] {
        lock.lock(); defer { lock.unlock() }
        return messages
    }
}

final class AuthTests: XCTestCase {
    private let baseURL = URL(string: "https://example.test/prefix")!

    // MARK: PKCE / SHA-256

    func testSHA256KnownVectors() {
        XCTAssertEqual(
            SHA256.hexString(Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
        XCTAssertEqual(
            SHA256.hexString(Data()),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        )
    }

    func testPKCERFC7636VectorAndVerifierConstraints() {
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        XCTAssertEqual(PKCE.codeChallenge(for: verifier), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")

        let generated = PKCE.generateCodeVerifier()
        XCTAssertEqual(generated.count, 43)
        XCTAssertTrue(generated.allSatisfy { "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_".contains($0) })
        XCTAssertEqual(PKCE.codeChallenge(for: generated).count, 43)
        XCTAssertFalse(PKCE.generateState().isEmpty)
        XCTAssertNotEqual(PKCE.generateCodeVerifier(), PKCE.generateCodeVerifier())
    }

    func testBase64URLHasNoPaddingOrPlusSlash() {
        let data = Data([0xfb, 0xff, 0xfe])
        let encoded = PKCE.base64URL(data)
        XCTAssertFalse(encoded.contains("+"))
        XCTAssertFalse(encoded.contains("/"))
        XCTAssertFalse(encoded.contains("="))
        XCTAssertEqual(encoded, "-__-")
    }

    func testAuthorizeURLAndCallbackValidation() throws {
        let redirect = try LoopbackRedirectURI(port: 53682, path: "/oauth/callback")
        let request = try NativeOAuth.makeAuthorizationRequest(
            baseURL: baseURL,
            provider: "nous",
            redirectURI: redirect.stringValue,
            state: "state-123"
        )
        let components = try XCTUnwrap(URLComponents(url: request.authorizeURL, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, "example.test")
        XCTAssertEqual(components.path, "/prefix/auth/native/authorize")
        let items = components.queryItems ?? []
        XCTAssertEqual(items.first { $0.name == "provider" }?.value, "nous")
        XCTAssertEqual(items.first { $0.name == "code_challenge" }?.value, request.pair.challenge)
        XCTAssertEqual(items.first { $0.name == "code_challenge_method" }?.value, "S256")
        XCTAssertEqual(items.first { $0.name == "redirect_uri" }?.value, redirect.stringValue)
        XCTAssertEqual(items.first { $0.name == "state" }?.value, "state-123")

        let callbackURL = URL(string: "http://127.0.0.1:53682/oauth/callback?code=code-1&state=state-123")!
        let callback = try NativeOAuth.parseCallback(url: callbackURL, expectedState: "state-123")
        XCTAssertEqual(callback.code, "code-1")
        XCTAssertEqual(callback.state, "state-123")

        XCTAssertThrowsError(try NativeOAuth.parseCallback(url: callbackURL, expectedState: "other-state"))
        let errorURL = URL(string: "http://127.0.0.1:53682/oauth/callback?error=access_denied&error_description=denied")!
        XCTAssertThrowsError(try NativeOAuth.parseCallback(url: errorURL, expectedState: "state-123"))
        let missingCode = URL(string: "http://127.0.0.1:53682/oauth/callback?state=state-123")!
        XCTAssertThrowsError(try NativeOAuth.parseCallback(url: missingCode, expectedState: "state-123"))
        let nonLoopback = URL(string: "https://evil.example/callback?code=x&state=state-123")!
        XCTAssertThrowsError(try NativeOAuth.parseCallback(url: nonLoopback, expectedState: "state-123"))
        XCTAssertThrowsError(try LoopbackRedirectURI(port: 0))
        XCTAssertThrowsError(try LoopbackRedirectURI(port: 53682, path: "/callback?x=1"))
    }

    // MARK: 凭据

    func testCredentialsExpiryAndRedaction() {
        let fixedNow = Date(timeIntervalSince1970: 1000)
        var creds = Credentials(
            serverURL: baseURL,
            accessToken: "access-secret",
            refreshToken: "refresh-secret",
            expiresAt: Date(timeIntervalSince1970: 1020),
            issuedAt: fixedNow
        )
        XCTAssertTrue(creds.isExpired(now: fixedNow, leeway: 30))
        XCTAssertFalse(creds.isExpired(now: fixedNow, leeway: 10))
        creds.expiresAt = Date(timeIntervalSince1970: 1100)
        XCTAssertFalse(creds.isExpired(now: fixedNow, leeway: 30))
        XCTAssertEqual(creds.bearerToken, "access-secret")
        XCTAssertTrue(creds.hasRefreshToken)
        XCTAssertFalse(creds.redactedSummary.contains("access-secret"))
        XCTAssertFalse(creds.redactedSummary.contains("refresh-secret"))

        let sessionOnly = Credentials(serverURL: baseURL, sessionToken: "session-secret")
        XCTAssertEqual(sessionOnly.bearerToken, "session-secret")
        XCTAssertFalse(sessionOnly.hasRefreshToken)
        XCTAssertFalse(sessionOnly.isExpired(now: fixedNow))

        let response = NativeTokenResponse(loginID: "login-1", accessToken: "a", refreshToken: "r", tokenType: "Bearer", expiresAt: 1700000000000, provider: "nous", userID: "u1")
        let expiry = response.expiresDate
        XCTAssertEqual(expiry?.timeIntervalSince1970 ?? 0, 1700000000, accuracy: 0.001)
        let converted = response.credentials(serverURL: baseURL)
        XCTAssertEqual(converted.loginID, "login-1")
        XCTAssertEqual(converted.provider, "nous")
        XCTAssertEqual(converted.userID, "u1")

        let seconds = NativeTokenResponse(expiresAt: 1700000000)
        XCTAssertEqual(seconds.expiresDate?.timeIntervalSince1970 ?? 0, 1700000000, accuracy: 0.001)
    }

    // MARK: AuthClient / AuthSession

    func testNativeTokenExchangeAndRefreshBodies() async throws {
        let transport = MockHTTPTransport { request in
            if request.url.path.hasSuffix("/auth/native/token") {
                let body = try JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: Any]
                XCTAssertEqual(body?["code"] as? String, "code-1")
                XCTAssertEqual(body?["code_verifier"] as? String, "verifier-1")
                XCTAssertNil(request.headers["Authorization"])
                return HTTPResponse(statusCode: 200, body: Data("""
                {"login_id":"login-1","access_token":"access-1","refresh_token":"refresh-1","token_type":"Bearer","expires_at":1700000000,"provider":"nous","user_id":"u1"}
                """.utf8))
            }
            if request.url.path.hasSuffix("/auth/native/refresh") {
                let body = try JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: Any]
                XCTAssertEqual(body?["refresh_token"] as? String, "refresh-1")
                XCTAssertEqual(body?["provider"] as? String, "nous")
                return HTTPResponse(statusCode: 200, body: Data("""
                {"login_id":"login-1","access_token":"access-2","refresh_token":"refresh-2","token_type":"Bearer","expires_at":1700000600,"provider":"nous","user_id":"u1"}
                """.utf8))
            }
            return HTTPResponse(statusCode: 500, body: Data("unexpected".utf8))
        }
        let http = HTTPClient(baseURL: baseURL, transport: transport)
        let client = HermesAuthClient(http: http)
        let exchanged = try await client.exchangeCode(code: "code-1", verifier: "verifier-1")
        XCTAssertEqual(exchanged.accessToken, "access-1")
        XCTAssertEqual(exchanged.refreshToken, "refresh-1")
        XCTAssertEqual(exchanged.loginID, "login-1")
        XCTAssertEqual(exchanged.provider, "nous")

        let refreshed = try await client.refresh(refreshToken: "refresh-1", provider: "nous")
        XCTAssertEqual(refreshed.accessToken, "access-2")
        XCTAssertEqual(refreshed.refreshToken, "refresh-2")
        XCTAssertEqual(exchanged.serverURL, baseURL)
    }

    func testWSTicketAndLogoutAndPasswordLoginRoutes() async throws {
        let transport = MockHTTPTransport { request in
            switch request.url.path {
            case let path where path.hasSuffix("/api/auth/ws-ticket"):
                XCTAssertEqual(request.method, "POST")
                XCTAssertEqual(request.headers["Authorization"], "Bearer access-1")
                XCTAssertEqual(String(decoding: request.body ?? Data(), as: UTF8.self), "{}")
                return HTTPResponse(statusCode: 200, body: Data("{\"ticket\":\"tk-1\",\"ttl_seconds\":30}".utf8))
            case let path where path.hasSuffix("/auth/native/logout"):
                let body = try JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: Any]
                XCTAssertEqual(body?["login_id"] as? String, "login-1")
                XCTAssertEqual(body?["token"] as? String, "refresh-1")
                XCTAssertEqual(body?["access_token"] as? String, "access-1")
                return HTTPResponse(statusCode: 200, body: Data("{\"revoked\":true}".utf8))
            case let path where path.hasSuffix("/auth/password-login"):
                let body = try JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: Any]
                XCTAssertEqual(body?["provider"] as? String, "basic")
                XCTAssertEqual(body?["username"] as? String, "u")
                XCTAssertEqual(body?["password"] as? String, "p")
                return HTTPResponse(statusCode: 200, body: Data("{\"ok\":true,\"next\":\"/\"}".utf8))
            default:
                return HTTPResponse(statusCode: 500, body: Data("unexpected".utf8))
            }
        }
        let http = HTTPClient(baseURL: baseURL, transport: transport)
        let client = HermesAuthClient(http: http)
        let ticket = try await client.requestWSTicket(token: "access-1")
        XCTAssertEqual(ticket.ticket, "tk-1")
        XCTAssertEqual(ticket.ttlSeconds, 30)
        let revoked = try await client.logout(loginID: "login-1", token: "refresh-1", accessToken: "access-1")
        XCTAssertTrue(revoked)
        let login = try await client.passwordLogin(provider: "basic", username: "u", password: "p")
        XCTAssertEqual(login.ok, true)
    }

    func testAuthSessionRefreshesExpiredTokenAndPersists() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1000)
        let refreshCount = IntCounter()
        let store = InMemoryCredentialStore(initial: Credentials(
            serverURL: baseURL,
            accessToken: "old-access",
            refreshToken: "old-refresh",
            provider: "nous",
            loginID: "login-1",
            expiresAt: Date(timeIntervalSince1970: 990)
        ))
        let transport = MockHTTPTransport { request in
            if request.url.path.hasSuffix("/auth/native/refresh") {
                refreshCount.increment()
                return HTTPResponse(statusCode: 200, body: Data("""
                {"access_token":"new-access","refresh_token":"new-refresh","token_type":"Bearer","expires_at":2000,"provider":"nous","user_id":"u1"}
                """.utf8))
            }
            return HTTPResponse(statusCode: 500, body: Data("unexpected".utf8))
        }
        let http = HTTPClient(baseURL: baseURL, transport: transport)
        let authClient = HermesAuthClient(http: http)
        let session = AuthSession(serverURL: baseURL, client: authClient, store: store, now: { fixedNow })
        let token = try await session.bearerToken()
        XCTAssertEqual(token, "new-access")
        XCTAssertEqual(refreshCount.current, 1)
        let stored = try await store.loadCredentials()
        XCTAssertEqual(stored?.accessToken, "new-access")
        XCTAssertEqual(stored?.refreshToken, "new-refresh")
        XCTAssertEqual(stored?.loginID, "login-1")
        XCTAssertEqual(stored?.serverURL, baseURL)
        let summary = await session.redactedSummary()
        XCTAssertFalse(summary.contains("new-access"))
    }

    func testAuthSessionSingleFlightRefresh() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1000)
        let refreshCount = IntCounter()
        let store = InMemoryCredentialStore(initial: Credentials(
            serverURL: baseURL,
            accessToken: "old-access",
            refreshToken: "old-refresh",
            expiresAt: Date(timeIntervalSince1970: 990)
        ))
        let transport = MockHTTPTransport { request in
            if request.url.path.hasSuffix("/auth/native/refresh") {
                refreshCount.increment()
                try await Task.sleep(nanoseconds: 60_000_000)
                return HTTPResponse(statusCode: 200, body: Data("""
                {"access_token":"new-access","refresh_token":"new-refresh","expires_at":2000}
                """.utf8))
            }
            return HTTPResponse(statusCode: 500, body: Data("unexpected".utf8))
        }
        let http = HTTPClient(baseURL: baseURL, transport: transport)
        let session = AuthSession(serverURL: baseURL, client: HermesAuthClient(http: http), store: store, now: { fixedNow })
        async let first = session.bearerToken()
        async let second = session.bearerToken()
        let tokens = try await [first, second]
        XCTAssertEqual(tokens, ["new-access", "new-access"])
        XCTAssertEqual(refreshCount.current, 1)
    }

    func testAuthSessionRefreshRejectedClearsCredentialsAndMapsToAuthError() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1000)
        let store = InMemoryCredentialStore(initial: Credentials(
            serverURL: baseURL,
            accessToken: "old-access",
            refreshToken: "old-refresh",
            expiresAt: Date(timeIntervalSince1970: 990)
        ))
        let transport = MockHTTPTransport { _ in
            HTTPResponse(statusCode: 401, body: Data("{\"error\":\"session_expired\",\"detail\":\"Refresh token expired or invalid\"}".utf8))
        }
        let http = HTTPClient(baseURL: baseURL, transport: transport)
        let session = AuthSession(serverURL: baseURL, client: HermesAuthClient(http: http), store: store, now: { fixedNow })
        do {
            _ = try await session.bearerToken()
            XCTFail("expected auth error")
        } catch let error as NexusHermesError {
            guard case .auth = error else { return XCTFail("expected .auth, got \(error)") }
        }
        let stored = try await store.loadCredentials()
        XCTAssertNil(stored)
    }

    func testAuthSessionWSTicket401TriggersRefreshAndRetry() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1000)
        let ticketCount = IntCounter()
        let refreshCount = IntCounter()
        let store = InMemoryCredentialStore(initial: Credentials(
            serverURL: baseURL,
            accessToken: "old-access",
            refreshToken: "old-refresh",
            expiresAt: Date(timeIntervalSince1970: 2000)
        ))
        let transport = MockHTTPTransport { request in
            if request.url.path.hasSuffix("/api/auth/ws-ticket") {
                ticketCount.increment()
                if request.headers["Authorization"] == "Bearer new-access" {
                    return HTTPResponse(statusCode: 200, body: Data("{\"ticket\":\"tk-new\",\"ttl_seconds\":30}".utf8))
                }
                return HTTPResponse(statusCode: 401, body: Data("{\"error\":\"unauthorized\"}".utf8))
            }
            if request.url.path.hasSuffix("/auth/native/refresh") {
                refreshCount.increment()
                return HTTPResponse(statusCode: 200, body: Data("""
                {"access_token":"new-access","refresh_token":"new-refresh","expires_at":2000}
                """.utf8))
            }
            return HTTPResponse(statusCode: 500, body: Data("unexpected".utf8))
        }
        let http = HTTPClient(baseURL: baseURL, transport: transport)
        let session = AuthSession(serverURL: baseURL, client: HermesAuthClient(http: http), store: store, now: { fixedNow })
        let ticket = try await session.requestWSTicket()
        XCTAssertEqual(ticket.ticket, "tk-new")
        XCTAssertEqual(ticketCount.current, 2)
        XCTAssertEqual(refreshCount.current, 1)
    }

    func testAuthSessionLogoutRevokesAndClears() async throws {
        let transport = MockHTTPTransport { request in
            if request.url.path.hasSuffix("/auth/native/logout") {
                return HTTPResponse(statusCode: 200, body: Data("{\"revoked\":true}".utf8))
            }
            return HTTPResponse(statusCode: 500, body: Data("unexpected".utf8))
        }
        let store = InMemoryCredentialStore(initial: Credentials(
            serverURL: baseURL,
            accessToken: "access-1",
            refreshToken: "refresh-1",
            loginID: "login-1"
        ))
        let http = HTTPClient(baseURL: baseURL, transport: transport)
        let session = AuthSession(serverURL: baseURL, client: HermesAuthClient(http: http), store: store)
        try await session.logout()
        let stored = try await store.loadCredentials()
        XCTAssertNil(stored)
    }

    // MARK: 脱敏

    func testSecretRedactorAndURLRedaction() throws {
        let text = "Authorization: Bearer top-secret token=abc123 ticket=tk-9 refresh_token=\"r-1\" password=pw"
        let redacted = SecretRedactor.redact(text: text)
        XCTAssertFalse(redacted.contains("top-secret"))
        XCTAssertFalse(redacted.contains("abc123"))
        XCTAssertFalse(redacted.contains("tk-9"))
        XCTAssertFalse(redacted.contains("r-1"))
        XCTAssertFalse(redacted.contains("pw"))
        XCTAssertTrue(redacted.contains("***"))

        let url = URL(string: "wss://user:pass@example.test/api/ws?token=secret-token&ticket=secret-ticket&x=1")!
        let redactedURL = SecretRedactor.redact(url: url)
        XCTAssertFalse(redactedURL.contains("secret-token"))
        XCTAssertFalse(redactedURL.contains("secret-ticket"))
        XCTAssertFalse(redactedURL.contains("user:pass"))
        XCTAssertTrue(redactedURL.contains("x=1"))
        XCTAssertFalse(HTTPAuth.bearer("secret").description.contains("secret"))
        XCTAssertFalse(HTTPAuth.sessionToken("secret").description.contains("secret"))
    }

    func testGatewayLoggerNeverLogsToken() async throws {
        let socket = FakeSocket()
        let engine = FakeWebSocketEngine(socket: socket)
        let logger = CapturingLogger()
        let config = GatewayConnectionConfiguration(serverURL: URL(string: "https://example.test")!, auth: .token("super-secret-token"))
        let options = GatewayClientOptions(autoReconnect: false, heartbeatInterval: 60, deadThreshold: 120, logger: RedactingLogger(upstream: logger))
        let client = GatewayClient(configuration: config, engine: engine, options: options)
        try await client.connect()
        await client.disconnect()
        let joined = logger.all.joined(separator: "\n")
        XCTAssertTrue(joined.contains("gateway connected"))
        XCTAssertFalse(joined.contains("super-secret-token"))
        XCTAssertTrue(joined.contains("token=%2A%2A%2A") || joined.contains("token=***"))
    }
}
