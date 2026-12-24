import XCTest
@testable import NexusHermesKit

final class ReconnectTests: XCTestCase {
    private let baseURL = URL(string: "http://127.0.0.1:19419")!

    private func config(authProvider: @escaping @Sendable () async throws -> GatewayAuth) -> HermesClientConfiguration {
        HermesClientConfiguration(
            serverURL: baseURL,
            clientIdentity: ClientIdentity(name: "nexus-ios", version: "0.7.0", kind: "mobile"),
            gatewayAuthProvider: authProvider,
            preferWSTicket: true,
            autoReconnect: true,
            reconnectBackoff: ReconnectBackoff(baseDelayMs: 1, capMs: 1, stableOpenMs: 5, jitter: false),
            connectTimeout: 5,
            handshakeTimeout: 3,
            replayTimeout: 3,
            heartbeatInterval: 60,
            deadThreshold: 120,
            random: { 0 },
            sleep: { _ in }
        )
    }

    func testReconnectReplaysEventsSinceWithWatermarkAndPerSessionEpoch() async throws {
        let socket1 = FakeSocket()
        let socket2 = FakeSocket()
        let engine = FakeWebSocketEngine()
        engine.enqueue(socket1)
        engine.enqueue(socket2)

        let responder = FakeGatewayResponder(socket: socket2) { request in
            switch request.method {
            case GatewayMethod.clientCapabilities:
                return rpcResult(request, .object(["server_requests": .array([])]))
            case GatewayMethod.sessionEventsSince:
                return rpcResult(request, .object([
                    "events": .array([
                        .object([
                            "type": .string("message.delta"),
                            "session_id": .string("s1"),
                            "payload": .object(["text": .string("补"), "turn_id": .string("t1"), "segment": .int(0), "offset": .int(2)]),
                            "replay_epoch": .string("sess-e1"),
                            "seq": .int(2),
                        ]),
                    ]),
                    "latest_seq": .int(2),
                    "last_sequence": .int(2),
                    "epoch": .string("sess-e1"),
                    "replay_epoch": .string("sess-e1"),
                    "truncated": .bool(false),
                    "snapshot_required": .bool(false),
                    "count": .int(1),
                    "open_requests": .array([]),
                ]))
            default:
                return rpcError(request)
            }
        }
        let responder1 = FakeGatewayResponder(socket: socket1) { request in
            switch request.method {
            case GatewayMethod.clientCapabilities:
                return rpcResult(request, .object(["server_requests": .array([])]))
            default:
                return rpcError(request)
            }
        }

        let http = HTTPClient(baseURL: baseURL, transport: MockHTTPTransport())
        let client = HermesClient(configuration: config(authProvider: { .token("synthetic-token") }), httpClient: http, authSession: nil, webSocketEngine: engine)
        responder1.start()
        responder.start()
        await pushEvent(readyEvent(resumedHandshake: false, sessionAuthority: false), to: socket1)
        await pushEvent(readyEvent(resumedHandshake: false, sessionAuthority: false), to: socket2)

        try await client.connect()
        // 首条消息建立水位（带会话 replay_epoch）。
        await pushEvent(
            gatewayEvent("message.delta", sessionID: "s1", seq: 1, payload: .object([
                "text": .string("起"), "turn_id": .string("t1"), "segment": .int(0), "offset": .int(0),
            ]), extra: ["replay_epoch": .string("sess-e1")]),
            to: socket1
        )
        _ = await waitUntilAsync { await client.messageStore.messages(for: "s1").contains { $0.text == "起" } }

        // 断开并等待自动重连（新连接需要新的鉴权配置，由 engine 返回 socket2）。
        await socket1.close()
        _ = await waitUntilAsync(timeout: 10) {
            let count = await engine.connectCount
            let state = await client.connectionState
            return count == 2 && state == .connected
        }

        let params = responder.requests(method: GatewayMethod.sessionEventsSince).first?.params
        XCTAssertEqual(params?["session_id"]?.stringValue, "s1")
        XCTAssertEqual(params?["last_sequence"]?.intValue, 1)
        XCTAssertEqual(params?["last_seen"]?.intValue, 1)
        XCTAssertEqual(params?["replay_epoch"]?.stringValue, "sess-e1", "events.since must use per-session replay_epoch")

        _ = await waitUntilAsync { await client.messageStore.messages(for: "s1").last?.text == "起补" }
        // 重连后重复的旧 seq 不应重复应用。
        await pushEvent(
            gatewayEvent("message.delta", sessionID: "s1", seq: 1, payload: .object([
                "text": .string("起"), "turn_id": .string("t1"), "segment": .int(0), "offset": .int(0),
            ])),
            to: socket2
        )
        try await Task.sleep(nanoseconds: 30_000_000)
        let finalText = await client.messageStore.messages(for: "s1").last?.text
        XCTAssertEqual(finalText, "起补")
        await client.disconnect()
        responder.stop()
        responder1.stop()
    }

    func testReconnectHelloFoldUsesWatermarksAndSessionEpochs() async throws {
        let socket1 = FakeSocket()
        let socket2 = FakeSocket()
        let engine = FakeWebSocketEngine()
        engine.enqueue(socket1)
        engine.enqueue(socket2)

        let responder2 = FakeGatewayResponder(socket: socket2) { request in
            switch request.method {
            case GatewayMethod.clientHello:
                return rpcResult(request, .object([
                    "capabilities_result": .object(["server_requests": .array([])]),
                    "per_session_replay": .array([
                        .object([
                            "session_id": .string("s1"),
                            "events": .array([
                                .object([
                                    "type": .string("message.delta"), "session_id": .string("s1"),
                                    "payload": .object(["text": .string("折"), "turn_id": .string("t1"), "segment": .int(0), "offset": .int(1)]),
                                    "replay_epoch": .string("sess-e1"), "seq": .int(2),
                                ]),
                            ]),
                            "latest_seq": .int(2),
                            "last_sequence": .int(2),
                            "epoch": .string("sess-e1"),
                            "replay_epoch": .string("sess-e1"),
                            "truncated": .bool(false),
                            "snapshot_required": .bool(false),
                            "count": .int(1),
                            "open_requests": .array([]),
                        ]),
                    ]),
                    "open_requests": .array([]),
                ]))
            default:
                return rpcError(request)
            }
        }
        let responder1 = FakeGatewayResponder(socket: socket1) { request in
            switch request.method {
            case GatewayMethod.clientHello:
                return rpcResult(request, .object([
                    "capabilities_result": .object(["server_requests": .array([])]),
                    "per_session_replay": .array([]),
                    "open_requests": .array([]),
                ]))
            default:
                return rpcError(request)
            }
        }

        let http = HTTPClient(baseURL: baseURL, transport: MockHTTPTransport())
        let client = HermesClient(configuration: config(authProvider: { .token("synthetic-token") }), httpClient: http, authSession: nil, webSocketEngine: engine)
        responder1.start()
        responder2.start()
        await pushEvent(readyEvent(resumedHandshake: true, sessionAuthority: true, replayEpoch: "proc-1"), to: socket1)
        await pushEvent(readyEvent(resumedHandshake: true, sessionAuthority: true, replayEpoch: "proc-1"), to: socket2)

        try await client.connect()
        await pushEvent(
            gatewayEvent("message.delta", sessionID: "s1", seq: 1, payload: .object([
                "text": .string("起"), "turn_id": .string("t1"), "segment": .int(0), "offset": .int(0),
            ]), extra: ["replay_epoch": .string("sess-e1")]),
            to: socket1
        )
        _ = await waitUntilAsync { await client.messageStore.messages(for: "s1").contains { $0.text == "起" } }

        await socket1.close()
        _ = await waitUntilAsync(timeout: 10) {
            let count = await engine.connectCount
            let state = await client.connectionState
            return count == 2 && state == .connected
        }
        let params = responder2.requests(method: GatewayMethod.clientHello).first?.params
        XCTAssertEqual(params?["watermarks"]?["s1"]?.intValue, 1)
        XCTAssertEqual(params?["session_epochs"]?["s1"]?.stringValue, "sess-e1")
        XCTAssertEqual(params?["replay_epoch"]?.stringValue, "proc-1")
        _ = await waitUntilAsync { await client.messageStore.messages(for: "s1").last?.text == "起折" }
        await client.disconnect()
        responder2.stop()
        responder1.stop()
    }

    func testReconnectMintsFreshGatewayAuthEachAttempt() async throws {
        let socket1 = FakeSocket()
        let socket2 = FakeSocket()
        let engine = FakeWebSocketEngine()
        engine.enqueue(socket1)
        engine.enqueue(socket2)
        let counter = RequestCountBox()
        let authProvider: @Sendable () async throws -> GatewayAuth = {
            let n = counter.increment()
            return .ticket("ticket-\(n)")
        }
        let responder1 = FakeGatewayResponder(socket: socket1) { request in
            if request.method == GatewayMethod.clientHello {
                return rpcResult(request, .object(["capabilities_result": .object(["server_requests": .array([])]), "per_session_replay": .array([]), "open_requests": .array([])]))
            }
            return rpcError(request)
        }
        let responder2 = FakeGatewayResponder(socket: socket2) { request in
            if request.method == GatewayMethod.clientHello {
                return rpcResult(request, .object(["capabilities_result": .object(["server_requests": .array([])]), "per_session_replay": .array([]), "open_requests": .array([])]))
            }
            return rpcError(request)
        }
        let http = HTTPClient(baseURL: baseURL, transport: MockHTTPTransport())
        let client = HermesClient(configuration: config(authProvider: authProvider), httpClient: http, authSession: nil, webSocketEngine: engine)
        responder1.start()
        responder2.start()
        await pushEvent(readyEvent(resumedHandshake: true, sessionAuthority: true), to: socket1)
        await pushEvent(readyEvent(resumedHandshake: true, sessionAuthority: true), to: socket2)

        try await client.connect()
        let firstURL = engine.requests.first?.url.absoluteString ?? ""
        XCTAssertTrue(firstURL.contains("ticket-1"))
        XCTAssertTrue(engine.requests.first?.subprotocols.contains("hermes-gateway-ticket.ticket-1") ?? false)

        await socket1.close()
        _ = await waitUntilAsync(timeout: 10) {
            let count = await engine.connectCount
            let state = await client.connectionState
            return count == 2 && state == .connected
        }
        let secondURL = engine.requests.count > 1 ? engine.requests[1].url.absoluteString : ""
        XCTAssertTrue(secondURL.contains("ticket-2"), "reconnect must request a fresh ticket")
        XCTAssertEqual(counter.value, 2)
        await client.disconnect()
        responder2.stop()
        responder1.stop()
    }

    func testHelloSnapshotRequiredTriggersResume() async throws {
        let socket1 = FakeSocket()
        let socket2 = FakeSocket()
        let engine = FakeWebSocketEngine()
        engine.enqueue(socket1)
        engine.enqueue(socket2)
        let resumeCounter = RequestCountBox()
        let responder2 = FakeGatewayResponder(socket: socket2) { request in
            switch request.method {
            case GatewayMethod.clientHello:
                return rpcResult(request, .object([
                    "capabilities_result": .object(["server_requests": .array([])]),
                    "per_session_replay": .array([
                        .object([
                            "session_id": .string("s1"),
                            "events": .array([]),
                            "latest_seq": .int(3),
                            "snapshot_required": .bool(true),
                            "replay_epoch": .string("sess-e1"),
                        ]),
                    ]),
                    "open_requests": .array([]),
                ]))
            case GatewayMethod.sessionResume:
                resumeCounter.increment()
                return rpcResult(request, .object([
                    "session_id": .string("s1"), "stored_session_id": .string("s1"),
                    "messages": .array([.object(["id": .string("m1"), "role": .string("assistant"), "text": .string("快照恢复")])]),
                    "message_count": .int(1), "running": .bool(false), "execution_generation": .int(0),
                    "revision": .int(1), "last_sequence": .int(3), "replay_epoch": .string("sess-e2"),
                    "pending": .array([]), "prompts": .array([]), "open_requests": .array([]),
                ]))
            default:
                return rpcError(request)
            }
        }
        let responder1 = FakeGatewayResponder(socket: socket1) { request in
            if request.method == GatewayMethod.clientHello {
                return rpcResult(request, .object(["capabilities_result": .object(["server_requests": .array([])]), "per_session_replay": .array([]), "open_requests": .array([])]))
            }
            return rpcError(request)
        }
        let http = HTTPClient(baseURL: baseURL, transport: MockHTTPTransport())
        let client = HermesClient(configuration: config(authProvider: { .token("synthetic-token") }), httpClient: http, authSession: nil, webSocketEngine: engine)
        responder1.start()
        responder2.start()
        await pushEvent(readyEvent(resumedHandshake: true, sessionAuthority: true, replayEpoch: "proc-1"), to: socket1)
        await pushEvent(readyEvent(resumedHandshake: true, sessionAuthority: true, replayEpoch: "proc-1"), to: socket2)

        try await client.connect()
        await pushEvent(
            gatewayEvent("message.delta", sessionID: "s1", seq: 1, payload: .object(["text": .string("旧"), "turn_id": .string("t1"), "segment": .int(0), "offset": .int(0)]), extra: ["replay_epoch": .string("sess-e1")]),
            to: socket1
        )
        _ = await waitUntilAsync { await client.messageStore.messages(for: "s1").contains { $0.text == "旧" } }

        await socket1.close()
        _ = await waitUntilAsync(timeout: 10) {
            let count = await engine.connectCount
            let state = await client.connectionState
            return count == 2 && state == .connected
        }
        _ = await waitUntilAsync(timeout: 10) { resumeCounter.value >= 1 }
        _ = await waitUntilAsync { await client.messageStore.messages(for: "s1").contains { $0.text == "快照恢复" } }
        let turn = await client.connectionState
        XCTAssertEqual(turn, .connected)
        await client.disconnect()
        responder2.stop()
        responder1.stop()
    }
    func testLoopbackSocketTicketFallbackFromAuthSession() async throws {
        let transport = MockHTTPTransport { request in
            switch request.url.path {
            case let path where path.hasSuffix("/api/auth/ws-ticket"):
                return HTTPResponse(statusCode: 401, body: Data("{\"detail\":\"Unauthorized\"}".utf8))
            case let path where path.hasSuffix("/api/webapp/socket-ticket"):
                XCTAssertEqual(request.method, "POST")
                XCTAssertEqual(request.headers["Authorization"], "Bearer loopback-token")
                XCTAssertTrue(request.url.query?.contains("socket=gateway") == true)
                return HTTPResponse(statusCode: 200, body: Data("{\"ticket\":\"tk-loop\",\"ttl_seconds\":30}".utf8))
            default:
                return HTTPResponse(statusCode: 500, body: Data("unexpected".utf8))
            }
        }
        let http = HTTPClient(baseURL: baseURL, transport: transport)
        let store = InMemoryCredentialStore(initial: Credentials(serverURL: baseURL, sessionToken: "loopback-token"))
        let session = AuthSession(serverURL: baseURL, client: HermesAuthClient(http: http), store: store)
        let ticket = try await session.requestWSTicket()
        XCTAssertEqual(ticket.ticket, "tk-loop")
        XCTAssertEqual(ticket.ttlSeconds, 30)
        let paths = transport.requests.map(\.url.path)
        XCTAssertTrue(paths.contains { $0.hasSuffix("/api/auth/ws-ticket") })
        XCTAssertTrue(paths.contains { $0.hasSuffix("/api/webapp/socket-ticket") })
    }

}
