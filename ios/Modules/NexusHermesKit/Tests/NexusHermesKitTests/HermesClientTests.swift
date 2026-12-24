import XCTest
@testable import NexusHermesKit

final class HermesClientTests: XCTestCase {
    private let baseURL = URL(string: "http://127.0.0.1:19419")!

    private func makeConfig(
        autoReconnect: Bool = false,
        approvalRespondTimeout: TimeInterval = 1,
        approvalTimeout: TimeInterval = 5,
        clarifyTimeout: TimeInterval = 5
    ) -> HermesClientConfiguration {
        HermesClientConfiguration(
            serverURL: baseURL,
            clientIdentity: ClientIdentity(name: "nexus-ios", version: "0.7.0", kind: "mobile"),
            gatewayAuthProvider: { .token("synthetic-token") },
            preferWSTicket: false,
            autoReconnect: autoReconnect,
            reconnectBackoff: ReconnectBackoff(baseDelayMs: 1, capMs: 1, stableOpenMs: 5, jitter: false),
            approvalRespondTimeout: approvalRespondTimeout,
            approvalTimeout: approvalTimeout,
            clarifyTimeout: clarifyTimeout,
            connectTimeout: 1.5,
            handshakeTimeout: 1,
            replayTimeout: 1,
            heartbeatInterval: 60,
            deadThreshold: 120,
            random: { 0 },
            sleep: { _ in }
        )
    }

    private func makeClient(
        socket: FakeSocket,
        config: HermesClientConfiguration? = nil,
        handler: @escaping FakeGatewayResponder.Handler
    ) -> (client: HermesClient, responder: FakeGatewayResponder, engine: FakeWebSocketEngine) {
        let engine = FakeWebSocketEngine(socket: socket)
        let responder = FakeGatewayResponder(socket: socket, handler: handler)
        let http = HTTPClient(baseURL: baseURL, transport: MockHTTPTransport())
        let client = HermesClient(
            configuration: config ?? makeConfig(),
            httpClient: http,
            authSession: nil,
            webSocketEngine: engine
        )
        return (client, responder, engine)
    }

    private func connect(
        _ client: HermesClient,
        socket: FakeSocket,
        responder: FakeGatewayResponder,
        ready: GatewayEvent
    ) async throws {
        responder.start()
        let task = Task { try await client.connect() }
        await pushEvent(ready, to: socket)
        try await task.value
    }

    private func snapshotJSON(
        sessionID: String = "s1",
        running: Bool = false,
        generation: Int = 0,
        revision: Int = 0,
        lastSequence: Int = 0,
        replayEpoch: String = "sess-e1",
        messages: [JSONValue] = [],
        openRequests: [JSONValue] = [],
        prompts: [JSONValue] = []
    ) -> JSONValue {
        .object([
            "session_id": .string(sessionID),
            "stored_session_id": .string(sessionID),
            "messages": .array(messages),
            "message_count": .int(messages.count),
            "running": .bool(running),
            "authority_epoch": .int(1),
            "replay_epoch": .string(replayEpoch),
            "last_sequence": .int(lastSequence),
            "revision": .int(revision),
            "execution_generation": .int(generation),
            "pending": .array([]),
            "prompts": .array(prompts),
            "open_requests": .array(openRequests),
            "info": .object(["title": .string("测试会话")]),
        ])
    }

    // MARK: 握手

    func testHelloHandshakeCapabilitiesAndDiagnostics() async throws {
        let socket = FakeSocket()
        let (client, responder, engine) = makeClient(socket: socket) { request in
            if request.method == GatewayMethod.clientHello {
                return rpcResult(request, .object([
                    "capabilities_result": .object(["server_requests": .array([.string("approval"), .string("clarify")])]),
                    "per_session_replay": .array([]),
                    "open_requests": .array([]),
                ]))
            }
            return rpcError(request)
        }
        try await connect(client, socket: socket, responder: responder, ready: readyEvent(resumedHandshake: true, heartbeat: true, sessionAuthority: true, replayEpoch: "proc-e1"))

        let state = await client.connectionState
        XCTAssertEqual(state, .connected)
        XCTAssertEqual(engine.connectCount, 1)
        XCTAssertEqual(responder.methods().filter { $0 == GatewayMethod.clientHello }.count, 1)
        let diagnostics = await client.diagnostics()
        XCTAssertEqual(diagnostics.routeMode, .canonical)
        XCTAssertEqual(diagnostics.replayEpoch, "proc-e1")
        XCTAssertEqual(diagnostics.readyPayload?.resumedHandshake, true)
        XCTAssertEqual(diagnostics.status.connection, .connected)
        XCTAssertEqual(diagnostics.status.server, .available)
        XCTAssertEqual(diagnostics.status.network, .online)
        XCTAssertEqual(diagnostics.capabilities?["server_requests"]?.arrayValue?.count, 2)
        await client.disconnect()
        responder.stop()
    }

    func testHelloMethodNotFoundFallsBackOnSameSocket() async throws {
        let socket = FakeSocket()
        let (client, responder, engine) = makeClient(socket: socket) { request in
            switch request.method {
            case GatewayMethod.clientHello:
                return rpcError(request, code: -32601, message: "unknown method")
            case GatewayMethod.clientCapabilities:
                return rpcResult(request, .object(["server_requests": .array([.string("approval")])]))
            default:
                return rpcError(request)
            }
        }
        try await connect(client, socket: socket, responder: responder, ready: readyEvent(resumedHandshake: true, sessionAuthority: true))

        let state = await client.connectionState
        XCTAssertEqual(state, .connected)
        XCTAssertEqual(engine.connectCount, 1, "fallback must not redial")
        let methods = responder.methods()
        XCTAssertEqual(methods.filter { $0 == GatewayMethod.clientHello }.count, 1)
        XCTAssertEqual(methods.filter { $0 == GatewayMethod.clientCapabilities }.count, 2, "server_requests + client identity")
        await client.disconnect()
        responder.stop()
    }

    func testLegacyReadyWithoutResumedHandshakeUsesCapabilities() async throws {
        let socket = FakeSocket()
        let (client, responder, _) = makeClient(socket: socket) { request in
            if request.method == GatewayMethod.clientCapabilities {
                return rpcResult(request, .object(["server_requests": .array([.string("approval")])]))
            }
            return rpcError(request)
        }
        try await connect(client, socket: socket, responder: responder, ready: readyEvent(resumedHandshake: false, sessionAuthority: false))
        let methods = responder.methods()
        XCTAssertEqual(methods.filter { $0 == GatewayMethod.clientHello }.count, 0)
        XCTAssertEqual(methods.filter { $0 == GatewayMethod.clientCapabilities }.count, 2)
        let diagnostics = await client.diagnostics()
        XCTAssertEqual(diagnostics.routeMode, .legacy)
        await client.disconnect()
        responder.stop()
    }

    // MARK: 会话/发送

    func testResumeSendOptimisticDedupeAndAck() async throws {
        let socket = FakeSocket()
        let (client, responder, _) = makeClient(socket: socket) { request in
            switch request.method {
            case GatewayMethod.clientHello:
                return rpcResult(request, .object(["capabilities_result": .object(["server_requests": .array([])]), "per_session_replay": .array([]), "open_requests": .array([])]))
            case GatewayMethod.sessionResume:
                return rpcResult(request, self.snapshotJSON())
            case GatewayMethod.promptSubmit:
                return rpcResult(request, .object([
                    "admission_id": .string("a1"),
                    "status": .string("queued"),
                    "user_row_id": .string("row-1"),
                    "execution_generation": .int(1),
                    "authority_epoch": .int(1),
                ]))
            default:
                return rpcError(request)
            }
        }
        try await connect(client, socket: socket, responder: responder, ready: readyEvent(resumedHandshake: true, sessionAuthority: true))
        _ = try await client.resumeSession(sessionID: "s1")

        let sent = try await client.send(sessionID: "s1", text: "你好", clientMessageID: "c1", submissionID: "sub1")
        XCTAssertEqual(sent.text, "你好")
        XCTAssertEqual(sent.status, .sent)
        XCTAssertEqual(sent.serverMessageID, "row-1")
        XCTAssertEqual(sent.admissionID, "a1")
        let queuedTurn = await client.messageStore.turnState(for: "s1")
        XCTAssertEqual(queuedTurn, .queued)

        let submitRequests = responder.requests.filter { $0.method == GatewayMethod.promptSubmit }
        XCTAssertEqual(submitRequests.count, 1)
        XCTAssertEqual(submitRequests.first?.params?["submission_id"]?.stringValue, "sub1")
        XCTAssertEqual(submitRequests.first?.params?["text"]?.stringValue, "你好")

        // 同 clientMessageID 重发：返回已有消息，不重复 RPC。
        let duplicate = try await client.send(sessionID: "s1", text: "你好", clientMessageID: "c1", submissionID: "sub1")
        XCTAssertEqual(duplicate.id, sent.id)
        let stillOne = responder.requests.filter { $0.method == GatewayMethod.promptSubmit }.count
        XCTAssertEqual(stillOne, 1)
        let userMessages = await client.messageStore.messages(for: "s1").filter { $0.role == .user }
        XCTAssertEqual(userMessages.count, 1)
        await client.disconnect()
        responder.stop()
    }

    func testMultiSessionStreamingAndSwitchIsolation() async throws {
        let socket = FakeSocket()
        let (client, responder, _) = makeClient(socket: socket) { request in
            switch request.method {
            case GatewayMethod.clientHello:
                return rpcResult(request, .object(["capabilities_result": .object(["server_requests": .array([])]), "per_session_replay": .array([]), "open_requests": .array([])]))
            case GatewayMethod.sessionResume:
                let sid = request.params?["session_id"]?.stringValue ?? "s1"
                return rpcResult(request, self.snapshotJSON(sessionID: sid, generation: 0, revision: 1))
            case GatewayMethod.promptSubmit:
                return rpcResult(request, .object(["admission_id": .string("a1"), "status": .string("queued"), "execution_generation": .int(1)]))
            default:
                return rpcError(request)
            }
        }
        try await connect(client, socket: socket, responder: responder, ready: readyEvent(resumedHandshake: true, sessionAuthority: true))
        _ = try await client.resumeSession(sessionID: "s1")
        _ = try await client.resumeSession(sessionID: "s2")
        _ = try await client.switchSession("s2")

        _ = try await client.send(sessionID: "s1", text: "一号消息", clientMessageID: "c1", submissionID: "sub1")
        await pushEvent(gatewayEvent("message.start", sessionID: "s1", seq: 1, payload: .object(["turn_id": .string("t1")])), to: socket)
        await pushEvent(gatewayEvent("message.delta", sessionID: "s1", seq: 2, payload: .object(["text": .string("一号回复"), "turn_id": .string("t1"), "segment": .int(0), "offset": .int(0)])), to: socket)
        _ = await waitUntilAsync { await client.messageStore.messages(for: "s1").contains { $0.text == "一号回复" } }

        let active = await client.sessionStore.activeSessionID
        XCTAssertEqual(active, "s2")
        let s2Messages = await client.messageStore.messages(for: "s2")
        XCTAssertTrue(s2Messages.isEmpty, "s2 must not receive s1 stream")
        let s1Turn = await client.messageStore.turnState(for: "s1")
        XCTAssertEqual(s1Turn, .streaming)

        _ = try await client.switchSession("s1")
        let s2StillEmpty = await client.messageStore.messages(for: "s2")
        XCTAssertTrue(s2StillEmpty.isEmpty)
        let s1Messages = await client.messageStore.messages(for: "s1")
        XCTAssertTrue(s1Messages.contains { $0.text == "一号回复" })
        let s1User = s1Messages.filter { $0.role == .user }
        XCTAssertEqual(s1User.count, 1)
        await client.disconnect()
        responder.stop()
    }

    // MARK: Stop / steer / redirect

    func testStopInterruptAndSteerRedirectWriteBackState() async throws {
        let socket = FakeSocket()
        let (client, responder, _) = makeClient(socket: socket) { request in
            switch request.method {
            case GatewayMethod.clientHello:
                return rpcResult(request, .object(["capabilities_result": .object(["server_requests": .array([])]), "per_session_replay": .array([]), "open_requests": .array([])]))
            case GatewayMethod.sessionResume:
                return rpcResult(request, self.snapshotJSON(running: true, generation: 7, revision: 2))
            case GatewayMethod.sessionInterrupt:
                return rpcResult(request, .object(["ref": .object([:]), "instance_id": .string("i1"), "authority_epoch": .int(1), "revision": .int(3), "execution_generation": .int(8), "execution_state": .string("running")]))
            case GatewayMethod.sessionSteer:
                return rpcResult(request, .object(["status": .string("queued"), "text": .string("引导"), "execution_generation": .int(8), "authority_epoch": .int(1)]))
            case GatewayMethod.sessionRedirect:
                return rpcResult(request, .object(["status": .string("redirected"), "text": .string("重定向"), "execution_generation": .int(8), "authority_epoch": .int(1)]))
            default:
                return rpcError(request)
            }
        }
        try await connect(client, socket: socket, responder: responder, ready: readyEvent(resumedHandshake: true, sessionAuthority: true))
        _ = try await client.resumeSession(sessionID: "s1")
        await pushEvent(gatewayEvent("message.start", sessionID: "s1", seq: 1, payload: .object(["turn_id": .string("t1")])), to: socket)
        _ = await waitUntilAsync { await client.messageStore.turnState(for: "s1") == .streaming }

        try await client.stop(sessionID: "s1", holdQueue: true)
        let stoppingTurn = await client.messageStore.turnState(for: "s1")
        XCTAssertEqual(stoppingTurn, .stopping)
        let interruptRequest = responder.requests(method: GatewayMethod.sessionInterrupt).first
        XCTAssertEqual(interruptRequest?.params?["execution_generation"]?.intValue, 7)
        XCTAssertEqual(interruptRequest?.params?["hold_queue"]?.boolValue, true)
        await pushEvent(gatewayEvent("message.complete", sessionID: "s1", seq: 2, payload: .object(["text": .string(""), "status": .string("interrupted"), "outcome": .string("interrupted")])), to: socket)
        _ = await waitUntilAsync { await client.messageStore.turnState(for: "s1") == .interrupted }

        // 新一轮后 steer/redirect。
        await pushEvent(gatewayEvent("message.start", sessionID: "s1", seq: 3, payload: .object(["turn_id": .string("t2")])), to: socket)
        _ = await waitUntilAsync { await client.messageStore.turnState(for: "s1") == .streaming }
        _ = try await client.steer(sessionID: "s1", text: "引导")
        let steered = await client.messageStore.turnState(for: "s1")
        XCTAssertEqual(steered, .steerQueued)
        let steerRequest = responder.requests(method: GatewayMethod.sessionSteer).first
        XCTAssertEqual(steerRequest?.params?["execution_generation"]?.intValue, 8)
        XCTAssertEqual(steerRequest?.params?["text"]?.stringValue, "引导")
        _ = try await client.redirect(sessionID: "s1", text: "重定向")
        let redirected = await client.messageStore.turnState(for: "s1")
        XCTAssertEqual(redirected, .streaming)
        await client.disconnect()
        responder.stop()
    }

    func testStopFailureRollsBackTurnState() async throws {
        let socket = FakeSocket()
        let (client, responder, _) = makeClient(socket: socket) { request in
            switch request.method {
            case GatewayMethod.clientHello:
                return rpcResult(request, .object(["capabilities_result": .object(["server_requests": .array([])]), "per_session_replay": .array([]), "open_requests": .array([])]))
            case GatewayMethod.sessionResume:
                return rpcResult(request, self.snapshotJSON(running: true, generation: 3))
            case GatewayMethod.sessionInterrupt:
                return rpcError(request, code: 4001, message: "stale_generation")
            default:
                return rpcError(request)
            }
        }
        try await connect(client, socket: socket, responder: responder, ready: readyEvent(resumedHandshake: true, sessionAuthority: true))
        _ = try await client.resumeSession(sessionID: "s1")
        await pushEvent(gatewayEvent("message.start", sessionID: "s1", seq: 1, payload: .object(["turn_id": .string("t1")])), to: socket)
        _ = await waitUntilAsync { await client.messageStore.turnState(for: "s1") == .streaming }
        do {
            try await client.stop(sessionID: "s1")
            XCTFail("expected stop failure")
        } catch let error as NexusHermesError {
            guard case .rpc(let code, let message, _) = error else { return XCTFail("expected rpc error") }
            XCTAssertEqual(code, 4001)
            XCTAssertEqual(message, "stale_generation")
        }
        let restored = await client.messageStore.turnState(for: "s1")
        XCTAssertEqual(restored, .streaming)
        await client.disconnect()
        responder.stop()
    }

    // MARK: 审批/追问

    func testCanonicalApprovalRequestAnswerAndSettled() async throws {
        let socket = FakeSocket()
        let (client, responder, _) = makeClient(socket: socket) { request in
            switch request.method {
            case GatewayMethod.clientHello:
                return rpcResult(request, .object(["capabilities_result": .object(["server_requests": .array([.string("approval")])]), "per_session_replay": .array([]), "open_requests": .array([])]))
            case GatewayMethod.sessionResume:
                return rpcResult(request, self.snapshotJSON(generation: 3, revision: 1))
            case GatewayMethod.approvalRespond:
                return rpcResult(request, .object(["status": .string("resolved"), "prompt_id": .string("p1")]))
            default:
                return rpcError(request)
            }
        }
        try await connect(client, socket: socket, responder: responder, ready: readyEvent(resumedHandshake: true, sessionAuthority: true))
        _ = try await client.resumeSession(sessionID: "s1")
        await pushEvent(gatewayEvent("approval.request", sessionID: "s1", seq: 1, payload: .object([
            "kind": .string("approval"), "prompt_id": .string("p1"), "execution_generation": .int(3),
            "command": .string("ls"), "description": .string("合成审批"), "choices": .array([.string("once"), .string("deny")]), "timeout_s": .double(300),
        ])), to: socket)
        _ = await waitUntilAsync { await client.interactionStore.pending(sessionID: "s1").count == 1 }
        let pending = await client.interactionStore.pending(sessionID: "s1")
        XCTAssertEqual(pending.first?.promptID, "p1")
        XCTAssertEqual(pending.first?.executionGeneration, 3)
        XCTAssertEqual(pending.first?.choices, ["once", "deny"])

        try await client.answerApproval(id: "p1", choice: "once", expectedGeneration: 3)
        let answered = await client.interactionStore.interaction(id: "p1")
        XCTAssertEqual(answered?.state, .answered)
        let request = responder.requests(method: GatewayMethod.approvalRespond).first
        XCTAssertEqual(request?.params?["session_id"]?.stringValue, "s1")
        XCTAssertEqual(request?.params?["execution_generation"]?.intValue, 3)
        XCTAssertEqual(request?.params?["prompt_id"]?.stringValue, "p1")
        XCTAssertEqual(request?.params?["choice"]?.stringValue, "once")

        await pushEvent(gatewayEvent("approval.settled", sessionID: "s1", seq: 2, payload: .object(["prompt_id": .string("p1"), "execution_generation": .int(3)])), to: socket)
        _ = await waitUntilAsync { await client.interactionStore.pending(sessionID: "s1").isEmpty }
        await client.disconnect()
        responder.stop()
    }

    func testCanonicalApprovalStaleGenerationRejectedAndTimeoutMarkedNoAutoAnswer() async throws {
        let socket = FakeSocket()
        let (client, responder, _) = makeClient(socket: socket, config: makeConfig(approvalRespondTimeout: 0.05, approvalTimeout: 5)) { request in
            switch request.method {
            case GatewayMethod.clientHello:
                return rpcResult(request, .object(["capabilities_result": .object(["server_requests": .array([])]), "per_session_replay": .array([]), "open_requests": .array([])]))
            case GatewayMethod.sessionResume:
                return rpcResult(request, self.snapshotJSON(generation: 3, revision: 1))
            case GatewayMethod.approvalRespond:
                // 不返回响应，触发客户端 330s 等价缩短超时；不应自动重试。
                return nil
            default:
                return rpcError(request)
            }
        }
        try await connect(client, socket: socket, responder: responder, ready: readyEvent(resumedHandshake: true, sessionAuthority: true))
        _ = try await client.resumeSession(sessionID: "s1")
        await pushEvent(gatewayEvent("approval.request", sessionID: "s1", seq: 1, payload: .object([
            "prompt_id": .string("p-stale"), "execution_generation": .int(3), "choices": .array([.string("once"), .string("deny")]),
        ])), to: socket)
        _ = await waitUntilAsync { await client.interactionStore.pending().count == 1 }
        do {
            try await client.answerApproval(id: "p-stale", choice: "once", expectedGeneration: 4)
            XCTFail("expected stale conflict")
        } catch let error as NexusHermesError {
            guard case .conflict = error else { return XCTFail("expected conflict, got \(error)") }
        }
        let afterStale = await client.interactionStore.interaction(id: "p-stale")
        XCTAssertEqual(afterStale?.state, .pending, "stale answer must not consume card")
        let staleRPC = responder.requests.filter { $0.method == GatewayMethod.approvalRespond }.count
        XCTAssertEqual(staleRPC, 0)

        // 短超时：approval.respond 无响应 -> timedOut，不自动回答也不重试。
        await pushEvent(gatewayEvent("approval.request", sessionID: "s1", seq: 2, payload: .object([
            "prompt_id": .string("p-timeout"), "execution_generation": .int(3), "choices": .array([.string("once")]),
        ])), to: socket)
        _ = await waitUntilAsync { await client.interactionStore.pending().count == 2 }
        do {
            try await client.answerApproval(id: "p-timeout", choice: "once", expectedGeneration: 3)
            XCTFail("expected timeout")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .timeout)
        }
        let timedOut = await client.interactionStore.interaction(id: "p-timeout")
        XCTAssertEqual(timedOut?.state, .timedOut)
        let timeoutRPC = responder.requests.filter { $0.method == GatewayMethod.approvalRespond }.count
        XCTAssertEqual(timeoutRPC, 1, "timeout must not auto-retry/auto-answer")
        await client.disconnect()
        responder.stop()
    }

    func testLegacyApprovalServerRequestAnsweredByResponseFrame() async throws {
        let socket = FakeSocket()
        let (client, responder, _) = makeClient(socket: socket) { request in
            if request.method == GatewayMethod.clientHello {
                return rpcResult(request, .object(["capabilities_result": .object(["server_requests": .array([.string("approval")])]), "per_session_replay": .array([]), "open_requests": .array([])]))
            }
            return rpcError(request)
        }
        try await connect(client, socket: socket, responder: responder, ready: readyEvent(resumedHandshake: true, sessionAuthority: true))
        let serverRequest = """
        {"jsonrpc":"2.0","id":"srq-7","method":"approval","params":{"request_id":"req-1","session_id":"s1","command":"ls","choices":["once","deny"]}}
        """
        await socket.pushText(serverRequest + "\n")
        _ = await waitUntilAsync { await client.interactionStore.pending(sessionID: "s1").count == 1 }
        try await client.answerApproval(id: "req-1", choice: "once")
        _ = await waitUntilAsync {
            let frames = await socket.frames()
            return frames.contains { line in
                guard case .response(let response)? = try? JSONRPCCodec.decodeInbound(line: line) else { return false }
                return response.id == .string("srq-7") && response.result?["choice"]?.stringValue == "once"
            }
        }
        await client.disconnect()
        responder.stop()
    }

    func testApprovalCancelledAndRequestCancelClearCards() async throws {
        let socket = FakeSocket()
        let (client, responder, _) = makeClient(socket: socket) { request in
            if request.method == GatewayMethod.clientHello {
                return rpcResult(request, .object(["capabilities_result": .object(["server_requests": .array([])]), "per_session_replay": .array([]), "open_requests": .array([])]))
            }
            return rpcError(request)
        }
        try await connect(client, socket: socket, responder: responder, ready: readyEvent(resumedHandshake: true, sessionAuthority: true))
        await pushEvent(gatewayEvent("approval.request", sessionID: "s1", seq: 1, payload: .object(["prompt_id": .string("p1"), "execution_generation": .int(1)])), to: socket)
        await pushEvent(gatewayEvent("clarify.request", sessionID: "s1", seq: 2, payload: .object(["prompt_id": .string("p2"), "execution_generation": .int(1), "question": .string("继续？"), "choices": .array([.string("是"), .string("否")])])), to: socket)
        _ = await waitUntilAsync { await client.interactionStore.pending(sessionID: "s1").count == 2 }

        await pushEvent(gatewayEvent("approval.cancelled", sessionID: "s1", seq: 3, payload: .object(["request_ids": .array([.string("p1")]), "reason": .string("interrupt")])), to: socket)
        _ = await waitUntilAsync { await client.interactionStore.interaction(id: "p1")?.state == .cancelled }
        await pushEvent(gatewayEvent("request.cancel", sessionID: "s1", seq: 4, payload: .object(["id": .string("p2"), "method": .string("clarify"), "reason": .string("timeout")])), to: socket)
        _ = await waitUntilAsync { await client.interactionStore.interaction(id: "p2")?.state == .cancelled }
        let pending = await client.interactionStore.pending()
        XCTAssertTrue(pending.isEmpty)
        await client.disconnect()
        responder.stop()
    }

    // MARK: 六类状态

    func testSixIndependentStatesDoNotOverwriteEachOther() async throws {
        let socket = FakeSocket()
        let (client, responder, _) = makeClient(socket: socket) { request in
            switch request.method {
            case GatewayMethod.clientHello:
                return rpcResult(request, .object(["capabilities_result": .object(["server_requests": .array([])]), "per_session_replay": .array([]), "open_requests": .array([])]))
            case GatewayMethod.sessionResume:
                return rpcResult(request, self.snapshotJSON(running: false, generation: 1, revision: 1))
            case GatewayMethod.promptBackground:
                return rpcResult(request, .object(["task_id": .string("bg_1")]))
            default:
                return rpcError(request)
            }
        }
        try await connect(client, socket: socket, responder: responder, ready: readyEvent(resumedHandshake: true, sessionAuthority: true))
        _ = try await client.resumeSession(sessionID: "s1")
        _ = try await client.switchSession("s1")

        await client.setNetworkStatus(.offline)
        var status = await client.status()
        XCTAssertEqual(status.network, .offline)
        XCTAssertEqual(status.server, .available)
        XCTAssertEqual(status.connection, .connected)
        XCTAssertEqual(status.inFlightRequests, 0)

        await pushEvent(gatewayEvent("message.start", sessionID: "s1", seq: 1, payload: .object(["turn_id": .string("t1")])), to: socket)
        await pushEvent(gatewayEvent("message.delta", sessionID: "s1", seq: 2, payload: .object(["text": .string("输出"), "turn_id": .string("t1"), "segment": .int(0), "offset": .int(0)])), to: socket)
        _ = await waitUntilAsync { await client.status().modelGeneration == .generating }
        status = await client.status()
        XCTAssertEqual(status.modelGeneration, .generating)
        XCTAssertEqual(status.network, .offline, "network state must not be overwritten by turn state")
        XCTAssertEqual(status.server, .available)

        await pushEvent(gatewayEvent("tool.start", sessionID: "s1", seq: 3, payload: .object(["tool_id": .string("tool-1"), "name": .string("bash")])), to: socket)
        _ = await waitUntilAsync { await client.status().toolExecution == .running }
        status = await client.status()
        XCTAssertEqual(status.toolExecution, .running)
        XCTAssertEqual(status.modelGeneration, .generating)
        XCTAssertEqual(status.network, .offline)
        XCTAssertEqual(status.server, .available)

        _ = try await client.background(sessionID: "s1", text: "后台任务")
        _ = await waitUntilAsync { await client.status().backgroundTasks == .running }
        status = await client.status()
        XCTAssertEqual(status.backgroundTasks, .running)
        XCTAssertEqual(status.backgroundTaskIDs, ["bg_1"])
        XCTAssertEqual(status.toolExecution, .running)
        XCTAssertEqual(status.network, .offline)

        await pushEvent(gatewayEvent("background.complete", sessionID: "s1", seq: 4, payload: .object(["task_id": .string("bg_1"), "text": .string("后台完成")])), to: socket)
        _ = await waitUntilAsync { await client.status().backgroundTasks == .idle }
        let finalStatus = await client.status()
        XCTAssertEqual(finalStatus.backgroundTasks, .idle)
        XCTAssertEqual(finalStatus.network, .offline)
        XCTAssertEqual(finalStatus.server, .available)
        await client.disconnect()
        responder.stop()
    }

    // MARK: replay_gap 重同步

    func testReplayGapTriggersResumeAndRestoresOpenRequests() async throws {
        let socket = FakeSocket()
        let resumeCounter = RequestCountBox()
        let (client, responder, _) = makeClient(socket: socket) { request in
            switch request.method {
            case GatewayMethod.clientHello:
                return rpcResult(request, .object(["capabilities_result": .object(["server_requests": .array([.string("approval")])]), "per_session_replay": .array([]), "open_requests": .array([])]))
            case GatewayMethod.sessionResume:
                let count = resumeCounter.increment()
                let open: [JSONValue] = count >= 2 ? [.object(["id": .string("srq-9"), "method": .string("approval"), "params": .object(["request_id": .string("r9"), "session_id": .string("s1"), "command": .string("ls"), "choices": .array([.string("once")])])])] : []
                return rpcResult(request, self.snapshotJSON(generation: 1, revision: 2, openRequests: open))
            default:
                return rpcError(request)
            }
        }
        try await connect(client, socket: socket, responder: responder, ready: readyEvent(resumedHandshake: true, sessionAuthority: true))
        _ = try await client.resumeSession(sessionID: "s1")
        await pushEvent(gatewayEvent("session.replay_gap", sessionID: "s1", seq: 1, payload: .object(["replay_epoch": .string("e2"), "latest_seq": .int(10)])), to: socket)
        _ = await waitUntilAsync {
            let count = await client.interactionStore.pending(sessionID: "s1").count
            return resumeCounter.value >= 2 && count == 1
        }
        let pending = await client.interactionStore.pending(sessionID: "s1")
        XCTAssertEqual(pending.first?.id, "r9")
        await client.disconnect()
        responder.stop()
    }

    func testConfigTimeoutDefaultsMatchRecordedProtocol() {
        let config = HermesClientConfiguration(serverURL: baseURL)
        XCTAssertEqual(config.requestTimeout, 120)
        XCTAssertEqual(config.promptSubmitTimeout, 1800)
        XCTAssertEqual(config.approvalRespondTimeout, 330)
        XCTAssertEqual(config.approvalTimeout, 300)
        XCTAssertEqual(config.clarifyTimeout, 3600)
        XCTAssertEqual(config.heartbeatInterval, 15)
        XCTAssertEqual(config.deadThreshold, 45)
    }

    func testCreateMutateFencesTranscriptAndSearchREST() async throws {
        let socket = FakeSocket()
        let httpTransport = MockHTTPTransport { request in
            if request.url.path.hasSuffix("/api/sessions/search") {
                XCTAssertEqual(request.url.query?.contains("q=%E9%83%A8%E7%BD%B2") == true || request.url.query?.contains("q=部署") == true, true)
                return HTTPResponse(statusCode: 200, body: Data("{\"sessions\":[{\"session_id\":\"s9\",\"id\":\"s9\",\"title\":\"部署会话\",\"source\":\"gui\",\"message_count\":1,\"running\":false}]}".utf8))
            }
            return HTTPResponse(statusCode: 500, body: Data("unexpected".utf8))
        }
        let createCount = RequestCountBox()
        let responder = FakeGatewayResponder(socket: socket) { request in
            switch request.method {
            case GatewayMethod.clientHello:
                return rpcResult(request, .object(["capabilities_result": .object(["server_requests": .array([])]), "per_session_replay": .array([]), "open_requests": .array([])]))
            case GatewayMethod.sessionCreate:
                createCount.increment()
                return rpcResult(request, self.snapshotJSON(sessionID: "s1", generation: 0, revision: 0, replayEpoch: "sess-e1"))
            case GatewayMethod.sessionMutate:
                return rpcResult(request, .object(["session_id": .string("s1"), "operation": .string("rename"), "revision": .int(1)]))
            case GatewayMethod.sessionTranscript:
                return rpcResult(request, .object([
                    "messages": .array([.object(["id": .string("m1"), "role": .string("assistant"), "text": .string("历史消息")])]),
                    "next_cursor": .string("c2"),
                    "has_more": .bool(true),
                ]))
            default:
                return rpcError(request)
            }
        }
        let engine = FakeWebSocketEngine(socket: socket)
        let http = HTTPClient(baseURL: baseURL, transport: httpTransport)
        let client = HermesClient(configuration: makeConfig(), httpClient: http, authSession: nil, webSocketEngine: engine)
        try await connect(client, socket: socket, responder: responder, ready: readyEvent(resumedHandshake: true, sessionAuthority: true))

        let created = try await client.createSession(title: "测试", requestID: "rid-1")
        XCTAssertEqual(created.id, "s1")
        let createdAgain = try await client.createSession(title: "测试", requestID: "rid-1")
        XCTAssertEqual(createdAgain.id, "s1")
        XCTAssertEqual(createCount.value, 1, "same request_id must be idempotent")

        _ = try await client.renameSession(sessionID: "s1", title: "新标题")
        let mutate = responder.requests(method: GatewayMethod.sessionMutate).first
        XCTAssertEqual(mutate?.params?["operation"]?.stringValue, "rename")
        XCTAssertEqual(mutate?.params?["payload"]?["title"]?.stringValue, "新标题")
        XCTAssertNotNil(mutate?.params?["request_id"]?.stringValue)
        XCTAssertEqual(mutate?.params?["expected_revision"]?.intValue, 0)
        XCTAssertEqual(mutate?.params?["expected_generation"]?.intValue, 0)
        let renamedCatalog = await client.catalog.session(id: "s1")
        XCTAssertEqual(renamedCatalog?.title, "新标题")
        let runtime = await client.sessionStore.runtime("s1")
        XCTAssertEqual(runtime?.revision, 1)

        let page = try await client.loadTranscript(sessionID: "s1")
        XCTAssertEqual(page.messages.first?.text, "历史消息")
        XCTAssertEqual(page.nextCursor, "c2")
        XCTAssertTrue(page.hasMore)
        XCTAssertEqual(responder.requests(method: GatewayMethod.sessionTranscript).first?.params?["session_id"]?.stringValue, "s1")
        let transcriptMessages = await client.messageStore.messages(for: "s1")
        XCTAssertTrue(transcriptMessages.contains { $0.text == "历史消息" })

        let search = try await client.searchSessions(query: "部署")
        XCTAssertEqual(search.first?.id, "s9")
        XCTAssertEqual(search.first?.title, "部署会话")
        await client.disconnect()
        responder.stop()
    }

    func testSessionInfoTitleAndSessionUpdatedPinnedUpdateCatalog() async throws {
        let socket = FakeSocket()
        let (client, responder, _) = makeClient(socket: socket) { request in
            switch request.method {
            case GatewayMethod.clientHello:
                return rpcResult(request, .object(["capabilities_result": .object(["server_requests": .array([])]), "per_session_replay": .array([]), "open_requests": .array([])]))
            case GatewayMethod.sessionResume:
                return rpcResult(request, self.snapshotJSON(generation: 1, revision: 1))
            default:
                return rpcError(request)
            }
        }
        try await connect(client, socket: socket, responder: responder, ready: readyEvent(resumedHandshake: true, sessionAuthority: true))
        _ = try await client.resumeSession(sessionID: "s1")
        await pushEvent(gatewayEvent("session.info", sessionID: "s1", seq: 1, payload: .object([
            "title": .string("自动标题"), "running": .bool(true), "execution_generation": .int(2),
        ])), to: socket)
        _ = await waitUntilAsync { await client.catalog.session(id: "s1")?.title == "自动标题" }
        let runtime = await client.sessionStore.runtime("s1")
        XCTAssertEqual(runtime?.title, "自动标题")
        XCTAssertEqual(runtime?.executionGeneration, 2)

        await pushEvent(gatewayEvent("session.updated", sessionID: "s1", seq: 2, payload: .object(["pinned": .bool(true)])), to: socket)
        _ = await waitUntilAsync { await client.catalog.session(id: "s1")?.pinned == true }
        await client.disconnect()
        responder.stop()
    }
}

final class RequestCountBox: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int {
        lock.lock(); defer { lock.unlock() }
        return count
    }
    @discardableResult
    func increment() -> Int {
        lock.lock(); defer { lock.unlock() }
        count += 1
        return count
    }
}
