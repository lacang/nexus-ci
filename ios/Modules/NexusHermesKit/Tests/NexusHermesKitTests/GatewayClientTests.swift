import XCTest
@testable import NexusHermesKit

final class GatewayClientTests: XCTestCase {
    private func makeClient(
        socket: FakeSocket,
        auth: GatewayAuth = .token("secret-token"),
        options: GatewayClientOptions = GatewayClientOptions(autoReconnect: false, heartbeatInterval: 60, deadThreshold: 120)
    ) -> (GatewayClient, FakeWebSocketEngine) {
        let engine = FakeWebSocketEngine(socket: socket)
        let config = GatewayConnectionConfiguration(serverURL: URL(string: "https://example.test/prefix")!, auth: auth)
        let client = GatewayClient(configuration: config, engine: engine, options: options)
        return (client, engine)
    }

    private func requestLineFrom(_ frames: [String], index: Int = 0) throws -> JSONRPCRequest {
        guard frames.indices.contains(index), case .request(let request) = try JSONRPCCodec.decodeInbound(line: frames[index]) else {
            throw NSError(domain: "GatewayClientTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "no request frame at \(index)"])
        }
        return request
    }

    // MARK: 连接参数

    func testGatewayURLAndSubprotocolsAndRedaction() throws {
        let tokenURL = try GatewayConnectionConfiguration(
            serverURL: URL(string: "https://example.test/prefix/")!,
            auth: .token("secret-token")
        ).resolvedURL()
        let tokenComponents = try XCTUnwrap(URLComponents(url: tokenURL, resolvingAgainstBaseURL: false))
        XCTAssertEqual(tokenComponents.scheme, "wss")
        XCTAssertEqual(tokenComponents.host, "example.test")
        XCTAssertEqual(tokenComponents.path, "/prefix/api/ws")
        XCTAssertEqual(tokenComponents.queryItems?.first { $0.name == "token" }?.value, "secret-token")

        let ticketConfig = GatewayConnectionConfiguration(
            serverURL: URL(string: "https://example.test")!,
            auth: .ticket("ticket-123")
        )
        let ticketURL = try ticketConfig.resolvedURL()
        XCTAssertTrue(ticketURL.absoluteString.contains("ticket=ticket-123"))
        XCTAssertTrue(ticketConfig.subprotocols.contains("hermes-gateway-v1"))
        XCTAssertTrue(ticketConfig.subprotocols.contains("hermes-gateway-ticket.ticket-123"))
        XCTAssertFalse(ticketConfig.redactedDescription.contains("ticket-123"))
        XCTAssertTrue(ticketConfig.redactedDescription.contains("ticket=%2A%2A%2A") || ticketConfig.redactedDescription.contains("ticket=***"))

        let httpConfig = GatewayConnectionConfiguration(serverURL: URL(string: "http://localhost:9120")!, auth: .none)
        XCTAssertEqual(try httpConfig.resolvedURL().scheme, "ws")

        let invalid = GatewayConnectionConfiguration(serverURL: URL(string: "ftp://example.test")!, auth: .none)
        XCTAssertThrowsError(try invalid.resolvedURL())
    }

    // MARK: 请求/响应

    func testRequestResponseCorrelationAndIDs() async throws {
        let socket = FakeSocket()
        let (client, engine) = makeClient(socket: socket)
        try await client.connect()
        let openedState = await client.connectionState
        XCTAssertEqual(openedState, .open)
        XCTAssertEqual(engine.connectCount, 1)
        XCTAssertEqual(engine.requests.first?.subprotocols.first, "hermes-gateway-v1")

        let requestTask = Task {
            try await client.sessionCreate(
                SessionCreateParams(requestID: "create-1", source: "gui", client: ClientIdentity(name: "nexus-ios", version: "0.7.0", kind: "mobile"))
            )
        }
        let sent = try await socket.waitForSent(count: 1)
        let request = try requestLineFrom(sent)
        XCTAssertEqual(request.id, .number(1))
        XCTAssertEqual(request.method, "session.create")
        XCTAssertEqual(request.params?["request_id"]?.stringValue, "create-1")
        XCTAssertEqual(request.params?["client"]?["name"]?.stringValue, "nexus-ios")

        let resultJSON = """
        {"session_id":"s1","stored_session_id":"s1","messages":[],"running":false,"authority_epoch":1,"replay_epoch":"e1","last_sequence":0,"subscription_id":"sub1","revision":0,"execution_generation":0,"open_requests":[]}
        """
        let result = try XCTUnwrap(JSONValue(jsonString: resultJSON))
        await socket.pushText(try JSONRPCCodec.encodeLine(JSONRPCResponse(id: request.id, result: result)))
        let snapshot = try await requestTask.value
        XCTAssertEqual(snapshot.sessionID, "s1")
        XCTAssertEqual(snapshot.subscriptionID, "sub1")

        // 第二个请求的 id 递增，互不串扰。
        let secondTask = Task { try await client.runtimeDescribe() }
        let sent2 = try await socket.waitForSent(count: 2)
        let second = try requestLineFrom(sent2, index: 1)
        XCTAssertEqual(second.id, .number(2))
        XCTAssertEqual(second.method, "runtime.describe")
        await socket.pushText(try JSONRPCCodec.encodeLine(JSONRPCResponse(id: second.id, result: .object(["capabilities": .array([.string("session-client-v1")])]))))
        let runtime = try await secondTask.value
        XCTAssertEqual(runtime.capabilities, ["session-client-v1"])
        await client.disconnect()
    }

    func testUnknownResponseIDIsIgnoredAndLaterRequestStillWorks() async throws {
        let socket = FakeSocket()
        let (client, _) = makeClient(socket: socket)
        try await client.connect()
        let task = Task { try await client.request(method: "session.list", params: SessionListParams()) }
        let sent = try await socket.waitForSent(count: 1)
        let request = try requestLineFrom(sent)
        // 先推一个不匹配的响应，再推正确响应。
        await socket.pushText("{\"jsonrpc\":\"2.0\",\"id\":999,\"result\":{}}\n")
        await socket.pushText(try JSONRPCCodec.encodeLine(JSONRPCResponse(id: request.id, result: .object(["sessions": .array([])]))))
        let value = try await task.value
        XCTAssertEqual(value["sessions"]?.arrayValue?.count, 0)
        await client.disconnect()
    }

    func testRPCErrorMapsToSharedError() async throws {
        let socket = FakeSocket()
        let (client, _) = makeClient(socket: socket)
        try await client.connect()
        let task = Task { try await client.request(method: "missing.method", params: .object([:])) }
        let sent = try await socket.waitForSent(count: 1)
        let request = try requestLineFrom(sent)
        let errorResponse = JSONRPCResponse(id: request.id, error: JSONRPCError(code: -32601, message: "Method not found", data: .object(["detail": .string("no such method")])))
        await socket.pushText(try JSONRPCCodec.encodeLine(errorResponse))
        do {
            _ = try await task.value
            XCTFail("expected RPC error")
        } catch let error as NexusHermesError {
            guard case .rpc(let code, let message, let data) = error else {
                return XCTFail("expected .rpc, got \(error)")
            }
            XCTAssertEqual(code, -32601)
            XCTAssertEqual(message, "Method not found")
            XCTAssertEqual(data?["detail"]?.stringValue, "no such method")
        }
        await client.disconnect()
    }

    func testRequestTimeout() async throws {
        let socket = FakeSocket()
        let (client, _) = makeClient(socket: socket)
        try await client.connect()
        let task = Task { try await client.request(method: "slow.method", params: .object([:]), timeout: 0.05) }
        do {
            _ = try await task.value
            XCTFail("expected timeout")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .timeout)
        }
        let sent = try await socket.waitForSent(count: 1)
        XCTAssertEqual(try requestLineFrom(sent).method, "slow.method")
        await client.disconnect()
    }

    func testRequestCancellation() async throws {
        let socket = FakeSocket()
        let (client, _) = makeClient(socket: socket)
        try await client.connect()
        let task = Task { try await client.request(method: "deny.method", params: .object([:]), timeout: 10) }
        _ = try await socket.waitForSent(count: 1)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .cancelled)
        }
        await client.disconnect()
    }

    func testDefaultRequestTimeoutPolicy() {
        XCTAssertEqual(GatewayClient.requestTimeout(for: GatewayMethod.approvalRespond), 300)
        XCTAssertEqual(GatewayClient.requestTimeout(for: GatewayMethod.sessionCreate), 120)
        let options = GatewayClientOptions(requestTimeout: 10, approvalRespondTimeout: 20)
        XCTAssertEqual(GatewayClient.requestTimeout(for: GatewayMethod.approvalRespond, options: options), 20)
        XCTAssertEqual(GatewayClient.requestTimeout(for: GatewayMethod.promptSubmit, options: options), 10)
    }

    // MARK: 服务端→客户端请求

    func testServerRequestApprovalHandlerRepliesWithSameID() async throws {
        let socket = FakeSocket()
        let handler: ServerRequestHandler = { request in
            if request.method == ServerRequestMethod.approval, request.approval?.requestID == "req-1" {
                return .result(.object(["choice": .string("once")]))
            }
            return .unhandled
        }
        let options = GatewayClientOptions(autoReconnect: false, heartbeatInterval: 60, deadThreshold: 120, serverRequestHandler: handler)
        let (client, _) = makeClient(socket: socket, options: options)
        try await client.connect()
        let serverRequest = """
        {"jsonrpc":"2.0","id":"srq-7","method":"approval","params":{"request_id":"req-1","session_id":"s1","command":"ls","choices":["once","deny"]}}
        """
        await socket.pushText(serverRequest + "\n")
        let sent = try await socket.waitForSent(count: 1)
        guard case .response(let response) = try JSONRPCCodec.decodeInbound(line: sent[0]) else {
            return XCTFail("expected response")
        }
        XCTAssertEqual(response.id, .string("srq-7"))
        XCTAssertEqual(response.result?["choice"]?.stringValue, "once")
        XCTAssertNil(response.error)
        await client.disconnect()
    }

    func testUnhandledServerRequestReturnsMethodNotFound() async throws {
        let socket = FakeSocket()
        let (client, _) = makeClient(socket: socket)
        try await client.connect()
        await socket.pushText("{\"jsonrpc\":\"2.0\",\"id\":\"srq-8\",\"method\":\"future.request\",\"params\":{\"x\":1}}\n")
        let sent = try await socket.waitForSent(count: 1)
        guard case .response(let response) = try JSONRPCCodec.decodeInbound(line: sent[0]) else {
            return XCTFail("expected error response")
        }
        XCTAssertEqual(response.id, .string("srq-8"))
        XCTAssertEqual(response.error?.code, -32601)
        await client.disconnect()
    }

    // MARK: 事件与未知通知

    func testEventsStreamDeliversTypedAndUnknownEvents() async throws {
        let socket = FakeSocket()
        let (client, _) = makeClient(socket: socket)
        try await client.connect()
        let stream = await client.events()
        let nextTask = Task { () -> (GatewayEvent?, GatewayEvent?) in
            var iterator = stream.makeAsyncIterator()
            let first = await iterator.next()
            let second = await iterator.next()
            return (first, second)
        }
        await socket.pushText("""
        {"jsonrpc":"2.0","method":"event","params":{"type":"message.delta","session_id":"s1","seq":1,"payload":{"text":"hi"}}}
        {"jsonrpc":"2.0","method":"event","params":{"type":"future.event","session_id":"s1","seq":2,"payload":{"x":[1,2]}}}
        """ + "\n")
        let (first, second) = await nextTask.value
        XCTAssertEqual(first?.type, "message.delta")
        XCTAssertEqual(first?.seq, 1)
        guard case .messageDelta(let payload)? = first?.kind else { return XCTFail("expected messageDelta") }
        XCTAssertEqual(payload.text, "hi")
        XCTAssertEqual(second?.type, "future.event")
        guard case .unknown(let type, let payload)? = second?.kind else { return XCTFail("expected unknown") }
        XCTAssertEqual(type, "future.event")
        XCTAssertEqual(payload["x"]?[1]?.intValue, 2)
        await client.disconnect()
    }

    // MARK: 退避/重连/心跳

    func testReconnectBackoffFullJitterAndStableWindow() {
        let backoff = ReconnectBackoff(baseDelayMs: 300, capMs: 15_000, stableOpenMs: 5_000, jitter: true)
        XCTAssertEqual(backoff.delayMs(attempt: 0, random: { 0.5 }), 150, accuracy: 0.001)
        XCTAssertEqual(backoff.delayMs(attempt: 1, random: { 0.5 }), 300, accuracy: 0.001)
        XCTAssertEqual(backoff.delayMs(attempt: 4, random: { 0.5 }), 2400, accuracy: 0.001)
        XCTAssertEqual(backoff.delayMs(attempt: 20, random: { 1.0 }), 15_000, accuracy: 0.001)
        XCTAssertEqual(backoff.delayMs(attempt: -1, random: { 1.0 }), 300, accuracy: 0.001)

        let deterministic = ReconnectBackoff(baseDelayMs: 300, capMs: 15_000, jitter: false)
        XCTAssertEqual(deterministic.delayMs(attempt: 3), 2400, accuracy: 0.001)
        XCTAssertEqual(deterministic.delayMs(attempt: 10), 15_000, accuracy: 0.001)

        let now = Date()
        XCTAssertFalse(backoff.isStableOpen(openedAt: now.addingTimeInterval(-4.9), now: now))
        XCTAssertTrue(backoff.isStableOpen(openedAt: now.addingTimeInterval(-6.0), now: now))
        XCTAssertFalse(backoff.isStableOpen(openedAt: nil, now: now))
    }

    func testAutoReconnectAfterConnectFailure() async throws {
        let socket = FakeSocket()
        let engine = FakeWebSocketEngine()
        engine.enqueueFailure()
        engine.enqueue(socket)
        let config = GatewayConnectionConfiguration(serverURL: URL(string: "https://example.test")!, auth: .token("t"))
        let options = GatewayClientOptions(
            autoReconnect: true,
            heartbeatInterval: 60,
            deadThreshold: 120,
            backoff: ReconnectBackoff(baseDelayMs: 1, capMs: 1, stableOpenMs: 5, jitter: false),
            random: { 0 },
            sleep: { _ in }
        )
        let client = GatewayClient(configuration: config, engine: engine, options: options)
        do {
            try await client.connect()
            XCTFail("initial connect should fail")
        } catch {
            // 首次失败由后台重连接管。
        }
        var opened = false
        for _ in 0..<200 {
            let state = await client.connectionState
            if state == .open {
                opened = true
                break
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        let finalState = await client.connectionState
        XCTAssertTrue(opened, "client should reconnect after failure; state=\(finalState)")
        XCTAssertEqual(engine.connectCount, 2)
        await client.disconnect()
    }

    func testHeartbeatSendsPingAndDeadlineClosesConnection() async throws {
        let socket = FakeSocket()
        let options = GatewayClientOptions(
            autoReconnect: false,
            heartbeatInterval: 0.05,
            deadThreshold: 10
        )
        let (client, _) = makeClient(socket: socket, options: options)
        try await client.connect()
        let sent = try await socket.waitForSent(count: 1, timeout: 2.0)
        let ping = try requestLineFrom(sent)
        XCTAssertEqual(ping.method, GatewayMethod.gatewayPing)
        // 回包更新 lastInbound。
        await socket.pushText(try JSONRPCCodec.encodeLine(JSONRPCResponse(id: ping.id, result: .object(["ok": .bool(true)]))))
        try await Task.sleep(nanoseconds: 120_000_000)
        let stillOpen = await client.connectionState
        XCTAssertEqual(stillOpen, .open)

        // 使用更短 deadThreshold 的新 client 验证 45s 判死的等价缩时行为。
        let socket2 = FakeSocket()
        let options2 = GatewayClientOptions(autoReconnect: false, heartbeatInterval: 0.05, deadThreshold: 0.08)
        let (client2, _) = makeClient(socket: socket2, options: options2)
        try await client2.connect()
        var closed = false
        for _ in 0..<200 {
            if await client2.connectionState == .closed {
                closed = true
                break
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let closedState = await client2.connectionState
        XCTAssertTrue(closed, "client should close after liveness deadline; state=\(closedState)")
        await client.disconnect()
        await client2.disconnect()
    }

    func testDisconnectFailsPendingRequestsAndIsIdempotent() async throws {
        let socket = FakeSocket()
        let (client, _) = makeClient(socket: socket)
        try await client.connect()
        let task = Task { try await client.request(method: "hang", params: .object([:]), timeout: 10) }
        _ = try await socket.waitForSent(count: 1)
        await client.disconnect()
        do {
            _ = try await task.value
            XCTFail("expected cancellation on disconnect")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .cancelled)
        }
        await client.disconnect()
        let finalState = await client.connectionState
        XCTAssertEqual(finalState, .closed)
    }
}
