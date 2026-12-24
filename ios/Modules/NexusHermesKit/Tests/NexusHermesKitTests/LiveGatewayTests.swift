import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import NexusHermesKit

/// 隔离 Hermes 1.1.0 真联调测试。
///
/// 默认跳过；设置 `HERMES_LIVE_TEST=1` 后连接 `127.0.0.1:19419` + mock LLM `19420`。
/// 测试凭据只从本地 600 文件读取，绝不打印/写入仓库；所有文本均为合成内容。
final class LiveGatewayTests: XCTestCase {
    private var harness: LiveHarness!

    override func setUpWithError() throws {
        guard ProcessInfo.processInfo.environment["HERMES_LIVE_TEST"] == "1" else {
            throw XCTSkip("live gateway tests disabled (set HERMES_LIVE_TEST=1)")
        }
        guard let harness = try LiveHarness.make() else {
            throw XCTSkip("live gateway credentials file not available")
        }
        self.harness = harness
    }

    override func tearDown() async throws {
        if let harness {
            try? await harness.setScenario("normal")
            self.harness = nil
            // Linux FoundationNetworking 的 WebSocket/HTTP multi handle 清理是异步的；给 task 收尾留出时间。
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    private func makeClient(useHelloHandshake: Bool = true, autoReconnect: Bool = false) -> HermesClient {
        harness.makeClient(useHelloHandshake: useHelloHandshake, autoReconnect: autoReconnect)
    }

    private func waitForTerminalTurn(_ client: HermesClient, _ sessionID: String, timeout: TimeInterval = 45) async -> TurnState {
        let deadline = Date().addingTimeInterval(timeout)
        var state = await client.messageStore.turnState(for: sessionID)
        while Date() < deadline {
            state = await client.messageStore.turnState(for: sessionID)
            if !state.isRunning && state != .idle { return state }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return state
    }

    private func waitForExecutionGeneration(_ client: HermesClient, _ sessionID: String, timeout: TimeInterval = 15) async -> Int? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let generation = await client.sessionStore.runtime(sessionID)?.executionGeneration
            if let generation, generation > 0 { return generation }
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
        return await client.sessionStore.runtime(sessionID)?.executionGeneration
    }

    private func waitForPendingInteraction(_ client: HermesClient, sessionID: String, timeout: TimeInterval = 45) async -> PendingInteraction? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let item = await client.interactionStore.pending(sessionID: sessionID).first {
                return item
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return nil
    }

    // MARK: - 握手 / REST

    func testLiveHandshakeRuntimeAndREST() async throws {
        let client = makeClient()
        try await client.connect()
        let state = await client.connectionState
        XCTAssertEqual(state, .connected)

        let diagnostics = await client.diagnostics()
        XCTAssertEqual(diagnostics.routeMode, .canonical)
        XCTAssertEqual(diagnostics.readyPayload?.resumedHandshake, true)
        XCTAssertEqual(diagnostics.readyPayload?.sessionAuthority?.boolValue, true)
        XCTAssertNotNil(diagnostics.capabilities)
        XCTAssertNotNil(diagnostics.replayEpoch)
        XCTAssertEqual(diagnostics.status.server, .available)
        XCTAssertEqual(diagnostics.status.connection, .connected)

        let runtime = try await client.runtimeDescribe()
        XCTAssertFalse((runtime.instanceID ?? "").isEmpty)
        XCTAssertFalse((runtime.profileID ?? "").isEmpty)
        XCTAssertTrue((runtime.capabilities ?? []).contains("session-client-v1"))
        XCTAssertNotNil(runtime.authorityEpoch)

        // REST /api/health、/api/status（公开）。
        let health = try await client.httpClient.send(path: "api/health", auth: HTTPAuth.none)
        XCTAssertEqual(health.statusCode, 200)
        XCTAssertTrue(JSONValue(data: health.body)?["ok"]?.boolValue == true)
        let status = try await client.httpClient.send(path: "api/status", auth: HTTPAuth.none)
        XCTAssertEqual(status.statusCode, 200)
        XCTAssertNotNil(JSONValue(data: status.body)?["version"]?.stringValue)

        // /api/model/options 需要 session token（实测接受 X-Hermes-Session-Token 或 Bearer）。
        let modelOptions = try await client.httpClient.send(path: "api/model/options", auth: .sessionToken(harness.token))
        XCTAssertEqual(modelOptions.statusCode, 200)
        XCTAssertNotNil(JSONValue(data: modelOptions.body)?["providers"]?.arrayValue)

        // loopback 下 /api/auth/ws-ticket 401；AuthSession 回退到 /api/webapp/socket-ticket?socket=gateway。
        do {
            _ = try await client.httpClient.send(path: "api/auth/ws-ticket", method: "POST", body: Data("{}".utf8), auth: .bearer(harness.token))
            XCTFail("loopback /api/auth/ws-ticket should be 401")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error.httpStatusCode, 401)
        }
        let authSession = harness.makeAuthSession()
        let ticket = try await authSession.requestWSTicket()
        XCTAssertFalse(ticket.ticket.isEmpty)
        XCTAssertEqual(ticket.ttlSeconds, 30)

        await client.disconnect()
    }

    // MARK: - 正常对话 / sse_multi / list / resume / background

    func testLiveNormalAndSseMultiTurns() async throws {
        for scenario in ["normal", "sse_multi"] {
            // 先切场景再连 WS：避免 Linux FoundationNetworking 在 WS 活跃时并发控制面 HTTP。
            try await harness.setScenario(scenario)
            let client = makeClient()
            try await client.connect()
            do {
                let suffix = String(UUID().uuidString.prefix(8))
                let created = try await client.createSession(title: "NEXUS-LIVE \(scenario)-\(suffix)", requestID: "live-\(scenario)-\(UUID().uuidString)")
                let sid = created.id
                let sent = try await client.send(sessionID: sid, text: "NEXUS-LIVE synthetic \(scenario) prompt", clientMessageID: "c-\(scenario)-\(UUID().uuidString)", submissionID: "s-\(scenario)-\(UUID().uuidString)")
                XCTAssertEqual(sent.role, .user)
                let terminal = await waitForTerminalTurn(client, sid, timeout: 45)
                XCTAssertEqual(terminal, .completed, "scenario \(scenario) should complete")
                let messages = await client.messageStore.messages(for: sid)
                let assistants = messages.filter { $0.role == .assistant }
                XCTAssertEqual(assistants.count, 1, "one assistant bubble for \(scenario); got \(assistants.count)")
                let finalText = assistants.last?.text ?? ""
                XCTAssertTrue(finalText.contains("MOCK_OK"), "scenario \(scenario) final text missing MOCK_OK: \(finalText.prefix(80))")
                XCTAssertEqual(messages.filter { $0.role == .user }.count, 1, "optimistic user must not duplicate")

                let page = try await client.refreshSessions(scope: "live", limit: 50)
                XCTAssertTrue(page.sessions.contains { $0.id == sid }, "session.list should include created session")
                _ = try await client.resumeSession(sessionID: sid)
                let resumed = await client.messageStore.messages(for: sid)
                XCTAssertTrue(resumed.contains { $0.role == .user })
                XCTAssertTrue(resumed.contains { $0.role == .assistant && $0.text.contains("MOCK_OK") })
                await client.disconnect()
            } catch {
                await client.disconnect()
                try? await harness.setScenario("normal")
                throw error
            }
        }

        // prompt.background（若支持）：返回 task_id，最终收到 background.complete。
        try await harness.setScenario("normal")
        let bgClient = makeClient()
        try await bgClient.connect()
        do {
            let created = try await bgClient.createSession(title: "NEXUS-LIVE background-\(String(UUID().uuidString.prefix(8)))", requestID: "live-bg-\(UUID().uuidString)")
            let sid = created.id
            let bg = try await bgClient.background(sessionID: sid, text: "NEXUS-LIVE synthetic background task")
            if let taskID = bg["task_id"]?.stringValue {
                XCTAssertFalse(taskID.isEmpty)
                let deadline = Date().addingTimeInterval(30)
                var completed = false
                while Date() < deadline {
                    if await bgClient.status().backgroundTasks == .idle { completed = true; break }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                XCTAssertTrue(completed, "background task should complete")
                let completions = await bgClient.messageStore.backgroundCompletions(for: sid)
                XCTAssertTrue(completions.contains { $0.taskID == taskID })
            } else {
                throw XCTSkip("prompt.background not supported by backend")
            }
            await bgClient.disconnect()
        } catch {
            await bgClient.disconnect()
            try? await harness.setScenario("normal")
            throw error
        }
        try await harness.setScenario("normal")
    }

    // MARK: - slow + interrupt / steer

    func testLiveSlowInterruptAndSteer() async throws {
        // interrupt：slow 场景发起后立即中断。
        try await harness.setScenario("slow", params: ["content": "NEXUS-LIVE slow synthetic reply for interrupt."])
        let interruptClient = makeClient()
        try await interruptClient.connect()
        do {
            let interruptSession = try await interruptClient.createSession(title: "NEXUS-LIVE interrupt-\(String(UUID().uuidString.prefix(8)))", requestID: "live-int-\(UUID().uuidString)")
            let sid = interruptSession.id
            _ = try await interruptClient.send(sessionID: sid, text: "NEXUS-LIVE synthetic slow interrupt prompt", clientMessageID: "ci-\(UUID().uuidString)", submissionID: "si-\(UUID().uuidString)")
            let generation = await waitForExecutionGeneration(interruptClient, sid)
            XCTAssertNotNil(generation)
            let deadline = Date().addingTimeInterval(10)
            var streaming = false
            while Date() < deadline {
                if await interruptClient.messageStore.turnState(for: sid) == .streaming { streaming = true; break }
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
            XCTAssertTrue(streaming)
            try await interruptClient.stop(sessionID: sid)
            let stopped = await waitForTerminalTurn(interruptClient, sid, timeout: 20)
            XCTAssertTrue(stopped == .interrupted || stopped == .stopped || stopped == .completed, "unexpected interrupted state \(stopped)")
            await interruptClient.disconnect()
        } catch {
            await interruptClient.disconnect()
            try? await harness.setScenario("normal")
            throw error
        }

        // steer：slow 场景运行中注入（不同 client，场景切换发生在无 WS 活跃时）。
        try await harness.setScenario("slow", params: ["content": "NEXUS-LIVE slow synthetic reply for steer."])
        let steerClient = makeClient()
        try await steerClient.connect()
        do {
            let steerSession = try await steerClient.createSession(title: "NEXUS-LIVE steer-\(String(UUID().uuidString.prefix(8)))", requestID: "live-steer-\(UUID().uuidString)")
            let steerSID = steerSession.id
            _ = try await steerClient.send(sessionID: steerSID, text: "NEXUS-LIVE synthetic slow steer prompt", clientMessageID: "cs-\(UUID().uuidString)", submissionID: "ss-\(UUID().uuidString)")
            _ = await waitForExecutionGeneration(steerClient, steerSID)
            let steerDeadline = Date().addingTimeInterval(10)
            var steerStreaming = false
            while Date() < steerDeadline {
                if await steerClient.messageStore.turnState(for: steerSID) == .streaming { steerStreaming = true; break }
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
            XCTAssertTrue(steerStreaming)
            let ack = try await steerClient.steer(sessionID: steerSID, text: "NEXUS-LIVE synthetic steer correction")
            XCTAssertTrue(["queued", "redirected"].contains((ack.status ?? "").lowercased()), "unexpected steer status \(ack.status ?? "nil")")
            let steerTerminal = await waitForTerminalTurn(steerClient, steerSID, timeout: 45)
            XCTAssertEqual(steerTerminal, .completed, "steer turn should complete")
            let steerMessages = await steerClient.messageStore.messages(for: steerSID)
            XCTAssertTrue(steerMessages.contains { $0.role == .assistant && !$0.text.isEmpty })
            await steerClient.disconnect()
        } catch {
            await steerClient.disconnect()
            try? await harness.setScenario("normal")
            throw error
        }
        try await harness.setScenario("normal")
    }

    // MARK: - tool_call

    func testLiveToolCall() async throws {
        try await harness.setScenario("tool_call")
        let client = makeClient()
        try await client.connect()
        do {
            let created = try await client.createSession(title: "NEXUS-LIVE tool-\(String(UUID().uuidString.prefix(8)))", requestID: "live-tool-\(UUID().uuidString)")
            let sid = created.id
            _ = try await client.send(sessionID: sid, text: "NEXUS-LIVE synthetic tool_call prompt: read fixture", clientMessageID: "ct-\(UUID().uuidString)", submissionID: "st-\(UUID().uuidString)")
            let terminal = await waitForTerminalTurn(client, sid, timeout: 60)
            let messages = await client.messageStore.messages(for: sid)
            let toolCalls = messages.flatMap(\.toolCalls)
            XCTAssertEqual(terminal, .completed, "tool_call turn should complete, state=\(terminal)")
            XCTAssertTrue(toolCalls.contains { $0.name == "read_file" && $0.phase == .completed }, "expected read_file completed; got \(toolCalls.map { "\($0.name):\($0.phase.rawValue)" })")
            let assistantText = messages.filter { $0.role == .assistant }.map(\.text).joined(separator: "\n")
            XCTAssertTrue(assistantText.contains("MOCK_TOOL_FOLLOWUP_OK"), "final text should contain tool followup: \(assistantText.prefix(120))")
            await client.disconnect()
        } catch {
            await client.disconnect()
            try? await harness.setScenario("normal")
            throw error
        }
        try await harness.setScenario("normal")
    }

    // MARK: - stream_abort / error

    func testLiveStreamAbortError() async throws {
        try await harness.setScenario("stream_abort")
        let client = makeClient()
        try await client.connect()
        do {
            let created = try await client.createSession(title: "NEXUS-LIVE abort-\(String(UUID().uuidString.prefix(8)))", requestID: "live-abort-\(UUID().uuidString)")
            let sid = created.id
            _ = try await client.send(sessionID: sid, text: "NEXUS-LIVE synthetic stream_abort prompt", clientMessageID: "ca-\(UUID().uuidString)", submissionID: "sa-\(UUID().uuidString)")
            let terminal = await waitForTerminalTurn(client, sid, timeout: 90)
            let messages = await client.messageStore.messages(for: sid)
            let assistants = messages.filter { $0.role == .assistant }
            XCTAssertTrue(terminal.isFailed, "stream_abort should end failed, got \(terminal)")
            let assistant = assistants.last
            XCTAssertEqual(assistant?.status, .failed)
            XCTAssertNotNil(assistant?.error, "failed turn must keep error/failure_reason visible")
            await client.disconnect()
        } catch {
            await client.disconnect()
            try? await harness.setScenario("normal")
            throw error
        }
        try await harness.setScenario("normal")
    }

    // MARK: - reconnect + replay（强制 legacy events.since）

    func testLiveReconnectReplayWithLegacyEventsSince() async throws {
        let client = makeClient(useHelloHandshake: false, autoReconnect: false)
        try await harness.setScenario("sse_multi")
        try await client.connect()
        do {
            let created = try await client.createSession(title: "NEXUS-LIVE reconnect-\(String(UUID().uuidString.prefix(8)))", requestID: "live-reconnect-\(UUID().uuidString)")
            let sid = created.id
            _ = try await client.send(sessionID: sid, text: "NEXUS-LIVE synthetic reconnect prompt", clientMessageID: "cr-\(UUID().uuidString)", submissionID: "sr-\(UUID().uuidString)")
            let terminal = await waitForTerminalTurn(client, sid, timeout: 45)
            XCTAssertEqual(terminal, .completed)
            let before = await client.messageStore.messages(for: sid)
            let beforeAssistants = before.filter { $0.role == .assistant }.map(\.text)
            let lastSeqBefore = await client.eventGate.lastSequence(for: sid)
            let watermarkBefore = await client.eventGate.watermark(for: sid)
            XCTAssertGreaterThan(lastSeqBefore, 0)
            XCTAssertNotNil(watermarkBefore.replayEpoch, "per-session replay_epoch should be captured")

            await client.disconnect()
            try await client.connect()
            let state = await client.connectionState
            XCTAssertEqual(state, .connected)
            let lastSeqAfter = await client.eventGate.lastSequence(for: sid)
            XCTAssertGreaterThanOrEqual(lastSeqAfter, lastSeqBefore, "watermark must not regress")
            // 重连后恢复 attached 会话历史，不重复 assistant 气泡。
            let after = await client.messageStore.messages(for: sid)
            let afterAssistants = after.filter { $0.role == .assistant }.map(\.text)
            XCTAssertEqual(afterAssistants, beforeAssistants, "replay/resume must not duplicate assistant messages")
            XCTAssertEqual(after.filter { $0.role == .user }.count, 1)
            await client.disconnect()
        } catch {
            await client.disconnect()
            try? await harness.setScenario("normal")
            throw error
        }
        try await harness.setScenario("normal")
    }

    // MARK: - approval / clarify（合成无害命令与合成问题）

    func testLiveApprovalAndClarify() async throws {
        // approval：mock tool_call 触发无害终端 print 命令。
        try await harness.setScenario("normal", params: [
            "tool_call": [
                "name": "terminal",
                "arguments": ["command": "python3 -c \"print('NEXUS-LIVE-APPROVAL-SYNTHETIC')\""],
            ],
        ])
        let client = makeClient()
        try await client.connect()
        do {
            let created = try await client.createSession(title: "NEXUS-LIVE approval-\(String(UUID().uuidString.prefix(8)))", requestID: "live-approval-\(UUID().uuidString)")
            let sid = created.id
            _ = try await client.send(sessionID: sid, text: "NEXUS-LIVE synthetic approval trigger", clientMessageID: "cap-\(UUID().uuidString)", submissionID: "sap-\(UUID().uuidString)")
            let pendingApproval = await waitForPendingInteraction(client, sessionID: sid, timeout: 45)
            let approval = try XCTUnwrap(pendingApproval, "approval.request was not emitted")
            XCTAssertEqual(approval.kind, .approval)
            XCTAssertNotNil(approval.promptID)
            XCTAssertFalse(approval.choices?.isEmpty ?? true)
            try await client.answerApproval(id: approval.id, choice: "once", expectedGeneration: approval.executionGeneration)
            let approvalDeadline = Date().addingTimeInterval(30)
            while Date() < approvalDeadline {
                if await client.interactionStore.pending(sessionID: sid).isEmpty { break }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            let approvalState = await client.interactionStore.interaction(id: approval.id)?.state
            XCTAssertEqual(approvalState, .answered)
            let approvalTerminal = await waitForTerminalTurn(client, sid, timeout: 60)
            XCTAssertEqual(approvalTerminal, .completed, "approval turn should complete")
            let approvalMessages = await client.messageStore.messages(for: sid)
            XCTAssertTrue(approvalMessages.flatMap(\.toolCalls).contains { $0.name == "terminal" && $0.phase == .completed })
            await client.disconnect()
        } catch {
            await client.disconnect()
            try? await harness.setScenario("normal")
            throw error
        }

        // clarify：mock tool_call 触发合成追问。
        try await harness.setScenario("normal", params: [
            "tool_call": [
                "name": "clarify",
                "arguments": ["questions": [["question": "NEXUS-LIVE synthetic clarify question: choose A or B", "choices": ["A", "B"]]]],
            ],
        ])
        let clarifyClient = makeClient()
        try await clarifyClient.connect()
        do {
            let created = try await clarifyClient.createSession(title: "NEXUS-LIVE clarify-\(String(UUID().uuidString.prefix(8)))", requestID: "live-clarify-\(UUID().uuidString)")
            let sid = created.id
            _ = try await clarifyClient.send(sessionID: sid, text: "NEXUS-LIVE synthetic clarify trigger", clientMessageID: "ccl-\(UUID().uuidString)", submissionID: "scl-\(UUID().uuidString)")
            let pendingClarify = await waitForPendingInteraction(clarifyClient, sessionID: sid, timeout: 45)
            let clarify = try XCTUnwrap(pendingClarify, "clarify.request was not emitted")
            XCTAssertEqual(clarify.kind, .clarify)
            XCTAssertFalse(clarify.questions?.isEmpty ?? true)
            try await clarifyClient.answerClarify(id: clarify.id, answer: "A", expectedGeneration: clarify.executionGeneration)
            let clarifyDeadline = Date().addingTimeInterval(30)
            while Date() < clarifyDeadline {
                if await clarifyClient.interactionStore.pending(sessionID: sid).isEmpty { break }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            let clarifyState = await clarifyClient.interactionStore.interaction(id: clarify.id)?.state
            XCTAssertEqual(clarifyState, .answered)
            let clarifyTerminal = await waitForTerminalTurn(clarifyClient, sid, timeout: 60)
            XCTAssertEqual(clarifyTerminal, .completed, "clarify turn should complete")
            await clarifyClient.disconnect()
        } catch {
            await clarifyClient.disconnect()
            try? await harness.setScenario("normal")
            throw error
        }
        try await harness.setScenario("normal")
    }
}

// MARK: - Live harness

final class LiveHarness {
    let baseURL: URL
    let token: String
    let mockURL: URL
    let mockKey: String
    // 进程级、按用途分开的三个 session：Linux FoundationNetworking 在 shared 上并发 WS + HTTP
    // 或频繁 dealloc 会触发 libcurl multi handle 崩溃；保持不释放且互不复用。
    private static let sharedControl = URLSession(configuration: .default)
    private static let sessionLock = NSLock()
    private static var retainedSessions: [URLSession] = []
    var controlSession: URLSession { Self.sharedControl }

    /// 每个 live 客户端独立 HTTP/WS URLSession，并保留到进程结束：避免 Linux FoundationNetworking
    /// 在同一 session 上复用/释放 WebSocket task 时触发 libcurl multi 递归调用崩溃。
    private static func newRetainedSession() -> URLSession {
        let session = URLSession(configuration: .default)
        sessionLock.lock()
        retainedSessions.append(session)
        sessionLock.unlock()
        return session
    }

    private init(baseURL: URL, token: String, mockURL: URL, mockKey: String) {
        self.baseURL = baseURL
        self.token = token
        self.mockURL = mockURL
        self.mockKey = mockKey
    }

    static func make() throws -> LiveHarness? {
        let env = ProcessInfo.processInfo.environment
        let base = URL(string: env["HERMES_LIVE_BASE_URL"] ?? "http://127.0.0.1:19419")!
        let mock = URL(string: env["HERMES_LIVE_MOCK_URL"] ?? "http://127.0.0.1:19420")!
        let tokenPath = env["HERMES_LIVE_TOKEN_FILE"] ?? "/opt/data/hermes-test-instance/home/webapp/session-token"
        let keyPath = env["HERMES_LIVE_MOCK_KEY_FILE"] ?? "/opt/data/hermes-test-instance/secrets/mock_llm_key"
        guard let token = try? String(contentsOfFile: tokenPath, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else {
            return nil
        }
        guard let key = try? String(contentsOfFile: keyPath, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            return nil
        }
        return LiveHarness(baseURL: base, token: token, mockURL: mock, mockKey: key)
    }

    func setScenario(_ name: String, params: [String: Any] = [:]) async throws {
        var request = URLRequest(url: mockURL.appendingPathComponent("__control/scenario"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(mockKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = ["scenario": name, "params": params]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (_, response) = try await controlSession.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw NexusHermesError.server(status: (response as? HTTPURLResponse)?.statusCode ?? 0, message: "mock scenario switch failed")
        }
    }

    func makeAuthSession() -> AuthSession {
        let http = HTTPClient(baseURL: baseURL, transport: URLSessionHTTPTransport(session: LiveHarness.newRetainedSession()))
        let store = InMemoryCredentialStore(initial: Credentials(serverURL: baseURL, sessionToken: token))
        return AuthSession(serverURL: baseURL, client: HermesAuthClient(http: http), store: store)
    }

    func makeClient(useHelloHandshake: Bool = true, autoReconnect: Bool = false) -> HermesClient {
        let http = HTTPClient(baseURL: baseURL, transport: URLSessionHTTPTransport(session: LiveHarness.newRetainedSession()), authProvider: { .bearer(self.token) })
        let store = InMemoryCredentialStore(initial: Credentials(serverURL: baseURL, sessionToken: token))
        let auth = AuthSession(serverURL: baseURL, client: HermesAuthClient(http: http), store: store)
        let config = HermesClientConfiguration(
            serverURL: baseURL,
            clientIdentity: ClientIdentity(name: "nexus-ios", version: "0.7.0", kind: "mobile"),
            preferWSTicket: true,
            useHelloHandshake: useHelloHandshake,
            autoReconnect: autoReconnect,
            reconnectBackoff: ReconnectBackoff(baseDelayMs: 200, capMs: 2_000, stableOpenMs: 5_000, jitter: true),
            connectTimeout: 15,
            handshakeTimeout: 10,
            replayTimeout: 10,
            heartbeatInterval: 15,
            deadThreshold: 45
        )
        return HermesClient(
            configuration: config,
            httpClient: http,
            authSession: auth,
            webSocketEngine: URLSessionWebSocketEngine(session: LiveHarness.newRetainedSession())
        )
    }
}
