import Foundation

/// 连接/恢复编排配置（可注入 clock/sleep/random/auth 以便测试）。
public struct HermesClientConfiguration: Sendable {
    public var serverURL: URL
    public var clientIdentity: ClientIdentity
    /// 每次连接/重连调用以获取最新 WS 鉴权（一次性 ticket 不缓存）。为 nil 时使用 authSession。
    public var gatewayAuthProvider: (@Sendable () async throws -> GatewayAuth)?
    public var preferWSTicket: Bool
    /// true 时 `gateway.ready.resumed_handshake` 优先走 client.hello 折叠；false 强制 legacy
    /// client.capabilities + 每会话 session.events.since（用于真实环境回退/联调验证）。
    public var useHelloHandshake: Bool
    public var autoReconnect: Bool
    public var reconnectBackoff: ReconnectBackoff
    public var requestTimeout: TimeInterval
    public var promptSubmitTimeout: TimeInterval
    public var approvalRespondTimeout: TimeInterval
    public var approvalTimeout: TimeInterval
    public var clarifyTimeout: TimeInterval
    public var connectTimeout: TimeInterval
    public var handshakeTimeout: TimeInterval
    public var replayTimeout: TimeInterval
    public var heartbeatInterval: TimeInterval
    public var deadThreshold: TimeInterval
    public var random: @Sendable () -> Double
    public var sleep: @Sendable (TimeInterval) async throws -> Void
    public var logger: (any GatewayLogger)?

    public init(
        serverURL: URL,
        clientIdentity: ClientIdentity = ClientIdentity(name: "nexus-ios", version: "0.7.0", kind: "mobile"),
        gatewayAuthProvider: (@Sendable () async throws -> GatewayAuth)? = nil,
        preferWSTicket: Bool = true,
        useHelloHandshake: Bool = true,
        autoReconnect: Bool = true,
        reconnectBackoff: ReconnectBackoff = ReconnectBackoff(),
        requestTimeout: TimeInterval = 120,
        promptSubmitTimeout: TimeInterval = 1800,
        approvalRespondTimeout: TimeInterval = 330,
        approvalTimeout: TimeInterval = 300,
        clarifyTimeout: TimeInterval = 3600,
        connectTimeout: TimeInterval = 15,
        handshakeTimeout: TimeInterval = 10,
        replayTimeout: TimeInterval = 10,
        heartbeatInterval: TimeInterval = 15,
        deadThreshold: TimeInterval = 45,
        random: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
            let nanos = UInt64(max(0, seconds) * 1_000_000_000)
            try await Task.sleep(nanoseconds: nanos)
        },
        logger: (any GatewayLogger)? = nil
    ) {
        self.serverURL = serverURL
        self.clientIdentity = clientIdentity
        self.gatewayAuthProvider = gatewayAuthProvider
        self.preferWSTicket = preferWSTicket
        self.useHelloHandshake = useHelloHandshake
        self.autoReconnect = autoReconnect
        self.reconnectBackoff = reconnectBackoff
        self.requestTimeout = requestTimeout
        self.promptSubmitTimeout = promptSubmitTimeout
        self.approvalRespondTimeout = approvalRespondTimeout
        self.approvalTimeout = approvalTimeout
        self.clarifyTimeout = clarifyTimeout
        self.connectTimeout = connectTimeout
        self.handshakeTimeout = handshakeTimeout
        self.replayTimeout = replayTimeout
        self.heartbeatInterval = heartbeatInterval
        self.deadThreshold = deadThreshold
        self.random = random
        self.sleep = sleep
        self.logger = logger
    }
}

struct ReadyWaiter {
    let generation: Int
    let continuation: CheckedContinuation<Void, Error>
}

private struct ReplayRunResult {
    var snapshotRequired: Set<String> = []
}

/// 连接/会话/消息/交互编排器。
///
/// 负责：组装 HTTPClient + GatewayClient + AuthSession；`gateway.ready` → 能力探测/折叠握手
/// （`client.hello`，-32601/超时同 socket 回退 legacy）→ 水位重放（`session.events.since` /
/// `per_session_replay`）→ `session.resume` 恢复；连接状态与六类独立状态；把事件路由到
/// `SessionStore` / `MessageStore` / `InteractionStore`。
public actor HermesClient {
    public let configuration: HermesClientConfiguration
    public let httpClient: HTTPClient
    public let authSession: AuthSession?
    public let sessionStore: SessionStore
    public let catalog: SessionCatalog
    public let messageStore: MessageStore
    public let interactionStore: InteractionStore
    public let eventGate: SessionEventGate
    let engine: any WebSocketEngine
    let now: @Sendable () -> Date

    var gateway: GatewayClient?
    var gatewayGeneration = 0
    var eventsTask: Task<Void, Never>?
    var stateTask: Task<Void, Never>?

    public private(set) var connectionState: HermesConnectionState = .disconnected
    var networkStatus: NetworkStatus = .unknown
    var serverStatus: ServerStatus = .unknown
    var inFlightRequests = 0
    var backgroundTaskIDs: Set<String> = []
    var lastError: String?
    var readyPayload: GatewayReadyPayload?
    var capabilities: JSONValue?
    var routeMode: HermesRouteMode = .legacy
    var replayEpoch: String?
    var handshakeCompleted = false
    var connectedAt: Date?
    var shouldReconnect = false
    var reconnectAttempt = 0
    var reconnectTask: Task<Void, Never>?
    var readyWaiters: [UUID: ReadyWaiter] = [:]
    var readyTimeoutTasks: [UUID: Task<Void, Never>] = [:]
    var eventContinuations: [UUID: AsyncStream<GatewayEvent>.Continuation] = [:]
    var statusContinuations: [UUID: AsyncStream<HermesStatusSnapshot>.Continuation] = [:]
    var connectionContinuations: [UUID: AsyncStream<HermesConnectionState>.Continuation] = [:]
    var interactionExpiryTask: Task<Void, Never>?
    var pendingCreates: [String: SessionSummary] = [:]
    var lastStatusSnapshot: HermesStatusSnapshot?

    public init(
        configuration: HermesClientConfiguration,
        httpClient: HTTPClient,
        authSession: AuthSession? = nil,
        webSocketEngine: any WebSocketEngine,
        sessionStore: SessionStore? = nil,
        catalog: SessionCatalog? = nil,
        messageStore: MessageStore? = nil,
        interactionStore: InteractionStore? = nil,
        eventGate: SessionEventGate? = nil,
        clock: @escaping @Sendable () -> Date = Date.init
    ) {
        let resolvedSessionStore = sessionStore ?? SessionStore()
        let resolvedCatalog = catalog ?? SessionCatalog()
        let resolvedMessageStore = messageStore ?? MessageStore(now: clock)
        let resolvedInteractionStore = interactionStore ?? InteractionStore(
            now: clock,
            approvalTimeout: configuration.approvalTimeout,
            clarifyTimeout: configuration.clarifyTimeout
        )
        let resolvedGate = eventGate ?? SessionEventGate()
        self.configuration = configuration
        self.httpClient = httpClient
        self.authSession = authSession
        self.engine = webSocketEngine
        self.sessionStore = resolvedSessionStore
        self.catalog = resolvedCatalog
        self.messageStore = resolvedMessageStore
        self.interactionStore = resolvedInteractionStore
        self.eventGate = resolvedGate
        self.now = clock
    }

    // MARK: - 状态订阅

    public func events() -> AsyncStream<GatewayEvent> {
        AsyncStream { continuation in
            let id = UUID()
            eventContinuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeEventContinuation(id) }
            }
        }
    }

    public func statusStream() -> AsyncStream<HermesStatusSnapshot> {
        AsyncStream { continuation in
            let id = UUID()
            statusContinuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeStatusContinuation(id) }
            }
        }
    }

    public func connectionStateStream() -> AsyncStream<HermesConnectionState> {
        AsyncStream { continuation in
            let id = UUID()
            connectionContinuations[id] = continuation
            continuation.yield(connectionState)
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeConnectionContinuation(id) }
            }
        }
    }

    func removeEventContinuation(_ id: UUID) { eventContinuations.removeValue(forKey: id) }
    func removeStatusContinuation(_ id: UUID) { statusContinuations.removeValue(forKey: id) }
    func removeConnectionContinuation(_ id: UUID) { connectionContinuations.removeValue(forKey: id) }

    func emitEvent(_ event: GatewayEvent) {
        for continuation in eventContinuations.values { continuation.yield(event) }
    }

    func setConnectionState(_ state: HermesConnectionState) {
        guard connectionState != state else { return }
        connectionState = state
        for continuation in connectionContinuations.values { continuation.yield(state) }
    }

    func publishStatus() async {
        let snapshot = await buildStatusSnapshot()
        lastStatusSnapshot = snapshot
        for continuation in statusContinuations.values { continuation.yield(snapshot) }
    }

    public func status() async -> HermesStatusSnapshot {
        if let lastStatusSnapshot { return lastStatusSnapshot }
        return await buildStatusSnapshot()
    }

    /// 手动设置网络状态（与连接/服务端状态独立；不会被握手或事件覆盖）。
    public func setNetworkStatus(_ status: NetworkStatus) async {
        networkStatus = status
        await publishStatus()
    }

    /// 诊断快照：不包含 token/ticket/消息正文。
    public func diagnostics() async -> HermesDiagnostics {
        let status = await buildStatusSnapshot()
        let watermarks = await eventGate.allWatermarks()
        let pending = await interactionStore.pending()
        let attached = await sessionStore.attachedSessions()
        let gatewayState = await gateway?.connectionState
        return HermesDiagnostics(
            status: status,
            routeMode: routeMode,
            readyPayload: readyPayload,
            capabilities: capabilities,
            replayEpoch: replayEpoch,
            lastError: lastError,
            watermarks: watermarks,
            pendingInteractions: pending,
            attachedSessionIDs: attached,
            gatewayConnectionState: gatewayState
        )
    }

    func buildStatusSnapshot() async -> HermesStatusSnapshot {
        let active = await sessionStore.activeSessionID
        let runtimes = await sessionStore.allRuntimes()
        let turnStates = await messageStore.allTurnStates()
        var runningSessions: [String] = []
        var generation: GenerationStatus = .idle
        for (sessionID, turn) in turnStates {
            if turn.isRunning { runningSessions.append(sessionID) }
            switch turn {
            case .waitingInput:
                if generation != .generating { generation = .waitingForInput }
            case .submitting, .admitted, .queued, .streaming, .toolRunning, .steerQueued, .stopping:
                generation = .generating
            case .failed:
                if generation == .idle { generation = .failed }
            default:
                break
            }
        }
        for runtime in runtimes where runtime.running && !runningSessions.contains(runtime.sessionID) {
            runningSessions.append(runtime.sessionID)
        }
        runningSessions.sort()
        var toolStatus: ToolExecutionStatus = .idle
        var sawFailedTool = false
        let sessionIDs = Set(turnStates.keys).union(runtimes.map(\.sessionID))
        for sessionID in sessionIDs {
            if await messageStore.hasRunningTools(sessionID: sessionID) {
                toolStatus = .running
                break
            }
            if await messageStore.latestToolPhase(sessionID: sessionID) == .failed {
                sawFailedTool = true
            }
        }
        if toolStatus == .idle && sawFailedTool { toolStatus = .failed }
        let pending = await interactionStore.pending()
        let backgroundIDs = backgroundTaskIDs.sorted()
        return HermesStatusSnapshot(
            connection: connectionState,
            network: networkStatus,
            server: serverStatus,
            inFlightRequests: inFlightRequests,
            modelGeneration: generation,
            toolExecution: toolStatus,
            backgroundTasks: backgroundIDs.isEmpty ? .idle : .running,
            activeSessionID: active,
            runningSessionIDs: runningSessions,
            waitingInteractionIDs: pending.map(\.id),
            backgroundTaskIDs: backgroundIDs,
            updatedAt: now()
        )
    }

    // MARK: - 连接

    public func connect() async throws {
        shouldReconnect = true
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectAttempt = 0
        if connectionState == .connected { return }
        try await attemptConnect(isReconnect: false)
    }

    public func disconnect() async {
        shouldReconnect = false
        reconnectTask?.cancel()
        reconnectTask = nil
        interactionExpiryTask?.cancel()
        interactionExpiryTask = nil
        let oldGateway = gateway
        gateway = nil
        gatewayGeneration += 1
        eventsTask?.cancel()
        eventsTask = nil
        stateTask?.cancel()
        stateTask = nil
        await failReadyWaiters(error: .cancelled)
        if let oldGateway { await oldGateway.disconnect() }
        await interactionStore.cancelAll(reason: "disconnected")
        setConnectionState(.disconnected)
        serverStatus = .unknown
        await publishStatus()
    }

    /// 立即触发一次重连（前台/网络恢复时使用）。
    public func reconnectNow() async {
        shouldReconnect = true
        reconnectTask?.cancel()
        reconnectTask = nil
        if connectionState == .connected || connectionState == .connecting { return }
        do {
            try await attemptConnect(isReconnect: true)
        } catch {
            // 失败已由 scheduleReconnect 接管。
        }
    }

    private func resolveGatewayAuth() async throws -> GatewayAuth {
        if let provider = configuration.gatewayAuthProvider {
            return try await provider()
        }
        guard let authSession else {
            throw NexusHermesError.auth("未配置 Gateway 鉴权（authSession 或 gatewayAuthProvider）")
        }
        if configuration.preferWSTicket {
            let ticket = try await authSession.requestWSTicket()
            return .ticket(ticket.ticket)
        }
        return .token(try await authSession.bearerToken())
    }

    private func makeGatewayClient(auth: GatewayAuth) -> GatewayClient {
        let connection = GatewayConnectionConfiguration(serverURL: configuration.serverURL, auth: auth)
        let interactions = interactionStore
        let options = GatewayClientOptions(
            autoReconnect: false,
            requestTimeout: configuration.requestTimeout,
            approvalRespondTimeout: configuration.approvalRespondTimeout,
            heartbeatInterval: configuration.heartbeatInterval,
            deadThreshold: configuration.deadThreshold,
            backoff: configuration.reconnectBackoff,
            serverRequestHandler: { request in
                await interactions.handleServerRequest(request)
            },
            logger: configuration.logger,
            random: configuration.random,
            sleep: configuration.sleep
        )
        return GatewayClient(configuration: connection, engine: engine, options: options)
    }

    private func attemptConnect(isReconnect: Bool) async throws {
        if connectionState == .connected || connectionState == .connecting { return }
        // 重连延迟结束后进入 connecting，避免 awaitReady 把 reconnecting 误判为失败。
        setConnectionState(.connecting)
        handshakeCompleted = false
        readyPayload = nil
        capabilities = nil
        replayEpoch = nil
        routeMode = .legacy
        serverStatus = .unknown

        // 先推进代际，使旧连接的 close/state 回调全部失效；再清理旧连接。
        gatewayGeneration += 1
        let generation = gatewayGeneration
        eventsTask?.cancel()
        stateTask?.cancel()
        if let old = gateway {
            gateway = nil
            await old.disconnect()
        }

        do {
            let auth = try await resolveGatewayAuth()
            let client = makeGatewayClient(auth: auth)
            gateway = client
            let eventStream = await client.events()
            let stateStream = await client.stateUpdates()
            eventsTask = Task { [weak self] in
                for await event in eventStream {
                    await self?.handleGatewayEvent(event, generation: generation)
                }
            }
            stateTask = Task { [weak self] in
                for await state in stateStream {
                    await self?.handleGatewayState(state, generation: generation)
                }
            }
            do {
                try await client.connect()
            } catch {
                let mapped = mapError(error)
                lastError = mapped.errorDescription
                serverStatus = .unavailable
                await failReadyWaiters(error: mapped)
                if shouldReconnect && configuration.autoReconnect {
                    scheduleReconnect()
                } else {
                    setConnectionState(.failed(mapped.errorDescription ?? "连接失败"))
                }
                await publishStatus()
                throw mapped
            }
            try await awaitReady(generation: generation, timeout: configuration.connectTimeout)
        } catch let error as NexusHermesError {
            if error.isCancelled { throw error }
            lastError = error.errorDescription ?? "连接失败"
            serverStatus = .unavailable
            await publishStatus()
            if shouldReconnect && configuration.autoReconnect {
                scheduleReconnect()
            } else if case .reconnecting = connectionState {
                // 保持重连状态。
            } else if connectionState != .connecting {
                setConnectionState(.failed(error.errorDescription ?? "连接失败"))
            }
            throw error
        }
    }

    private func scheduleReconnect() {
        guard shouldReconnect, configuration.autoReconnect, reconnectTask == nil else { return }
        if configuration.reconnectBackoff.isStableOpen(openedAt: connectedAt, now: now()) {
            reconnectAttempt = 0
        }
        let attempt = reconnectAttempt
        reconnectAttempt += 1
        let delay = configuration.reconnectBackoff.delayMs(attempt: attempt, random: configuration.random)
        setConnectionState(.reconnecting(attempt: attempt + 1, delayMs: Int(delay * 1000)))
        let sleep = configuration.sleep
        reconnectTask = Task { [weak self] in
            do {
                try await sleep(delay)
            } catch {
                return
            }
            guard let self else { return }
            await self.performReconnect()
        }
    }

    private func performReconnect() async {
        reconnectTask = nil
        guard shouldReconnect, connectionState != .connected, connectionState != .connecting else { return }
        do {
            try await attemptConnect(isReconnect: true)
        } catch {
            // attemptConnect 已按需再次 scheduleReconnect。
        }
    }

    private func awaitReady(generation: Int, timeout: TimeInterval) async throws {
        if handshakeCompleted && gatewayGeneration == generation {
            return
        }
        if case .failed(let message) = connectionState {
            throw NexusHermesError.network(message)
        }
        if case .reconnecting = connectionState {
            throw NexusHermesError.notConnected
        }
        let id = UUID()
        let timeoutTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(max(0, timeout) * 1_000_000_000))
            } catch {
                return
            }
            guard let self else { return }
            await self.timeoutReady(id: id)
        }
        readyTimeoutTasks[id] = timeoutTask
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                readyWaiters[id] = ReadyWaiter(generation: generation, continuation: continuation)
            }
        }, onCancel: {
            timeoutTask.cancel()
            Task { [weak self] in await self?.cancelReady(id: id) }
        })
    }

    private func timeoutReady(id: UUID) {
        guard let waiter = readyWaiters.removeValue(forKey: id) else { return }
        readyTimeoutTasks.removeValue(forKey: id)?.cancel()
        waiter.continuation.resume(throwing: NexusHermesError.timeout)
    }

    private func cancelReady(id: UUID) {
        guard let waiter = readyWaiters.removeValue(forKey: id) else { return }
        readyTimeoutTasks.removeValue(forKey: id)?.cancel()
        waiter.continuation.resume(throwing: NexusHermesError.cancelled)
    }

    private func satisfyReady(generation: Int) {
        let waiting = readyWaiters
        readyWaiters.removeAll()
        for (id, waiter) in waiting {
            readyTimeoutTasks.removeValue(forKey: id)?.cancel()
            if waiter.generation == generation {
                waiter.continuation.resume()
            } else {
                waiter.continuation.resume(throwing: NexusHermesError.cancelled)
            }
        }
    }

    private func failReadyWaiters(error: NexusHermesError) async {
        let waiting = readyWaiters
        readyWaiters.removeAll()
        for (id, waiter) in waiting {
            readyTimeoutTasks.removeValue(forKey: id)?.cancel()
            waiter.continuation.resume(throwing: error)
        }
        readyTimeoutTasks.removeAll()
    }

    // MARK: - Gateway state/event 入口

    func handleGatewayState(_ state: GatewayConnectionState, generation: Int) async {
        guard generation == gatewayGeneration else { return }
        switch state {
        case .closed, .failed:
            let error: NexusHermesError
            if case .failed(let message) = state {
                error = .network(message)
            } else {
                error = .notConnected
            }
            await failReadyWaiters(error: error)
            serverStatus = .unavailable
            lastError = error.errorDescription
            if shouldReconnect && configuration.autoReconnect {
                scheduleReconnect()
            } else {
                setConnectionState(.disconnected)
            }
            await publishStatus()
        default:
            break
        }
    }

    func handleGatewayEvent(_ event: GatewayEvent, generation: Int) async {
        guard generation == gatewayGeneration else { return }
        if event.type == "gateway.ready" {
            await handleReady(event, generation: generation)
            return
        }
        guard handshakeCompleted else {
            // 握手/重放完成前到达的事件由 events() 流缓存；这里只在 ready 之后处理。
            return
        }
        let active = await sessionStore.activeSessionID
        let fallback = Self.fallbackSessionID(for: event, active: active)
        let decision = await eventGate.accept(event, fallbackSessionID: fallback)
        switch decision {
        case .duplicate:
            return
        case .held:
            return
        case .deliver(let accepted, let sessionID):
            await processAcceptedEvent(accepted, sessionID: sessionID, replayed: false)
            if accepted.type == "session.replay_gap" {
                let sid = accepted.sessionID ?? sessionID
                if let sid {
                    await eventGate.clear(sessionID: sid)
                    await sessionStore.clearWatermark(sessionID: sid)
                    await resyncSession(sessionID: sid, reason: "replay_gap")
                }
            }
            await publishStatus()
        }
    }

    static func fallbackSessionID(for event: GatewayEvent, active: String?) -> String? {
        if let sid = event.sessionID { return sid }
        switch event.type {
        case "message.start", "message.delta", "message.interim", "message.complete",
             "reasoning.delta", "thinking.delta", "reasoning.available",
             "tool.generating", "tool.start", "tool.progress", "tool.complete", "tool.failed",
             "error", "background.complete", "btw.complete", "request.cancel", "approval.cancelled":
            return active
        default:
            return nil
        }
    }

    func processAcceptedEvent(_ event: GatewayEvent, sessionID: String?, replayed: Bool) async {
        await sessionStore.apply(event: event, fallbackSessionID: sessionID)
        switch event.type {
        case "approval.request":
            _ = await interactionStore.parkApproval(params: event.payload, sessionID: event.sessionID ?? sessionID, isReplayed: replayed)
            emitEvent(event)
            return
        case "clarify.request":
            _ = await interactionStore.parkClarify(params: event.payload, sessionID: event.sessionID ?? sessionID, isReplayed: replayed)
            emitEvent(event)
            return
        case "approval.settled", "clarify.settled":
            if let id = event.payload["prompt_id"]?.stringValue ?? event.payload["request_id"]?.stringValue {
                await interactionStore.settle(id: id, reason: "settled_elsewhere")
            }
            emitEvent(event)
            return
        case "approval.cancelled":
            let ids = event.payload["request_ids"]?.arrayValue?.compactMap { $0.stringValue ?? $0.intValue.map(String.init) } ?? []
            if ids.isEmpty {
                if let sid = event.sessionID ?? sessionID {
                    let pending = await interactionStore.pending(sessionID: sid)
                    for item in pending where item.kind == .approval {
                        await interactionStore.cancel(id: item.id, reason: event.payload["reason"]?.stringValue ?? "approval_cancelled")
                    }
                }
            } else {
                for id in ids {
                    await interactionStore.cancel(id: id, reason: event.payload["reason"]?.stringValue ?? "approval_cancelled")
                }
            }
            emitEvent(event)
            return
        case "request.cancel":
            if let idValue = event.payload["id"] {
                let id = idValue.stringValue ?? idValue.intValue.map(String.init)
                if let id {
                    await interactionStore.cancel(id: id, reason: event.payload["reason"]?.stringValue ?? "request_cancel")
                }
            }
            emitEvent(event)
            return
        default:
            break
        }

        _ = await messageStore.apply(event: event, fallbackSessionID: sessionID)
        if event.type == "session.info" || event.type == "session.updated" {
            await applySessionMetadata(event)
        }
        if event.type == "message.complete" || event.type == "error" {
            if let sid = event.sessionID ?? sessionID {
                await interactionStore.cancelAll(sessionID: sid, reason: event.type == "error" ? "turn_error" : "turn_end")
            }
        }
        if event.type == "background.complete" || event.type == "btw.complete" {
            if let taskID = event.payload["task_id"]?.stringValue {
                backgroundTaskIDs.remove(taskID)
            }
        }
        emitEvent(event)
    }

    /// 实测标题/状态更新来自 session.info（无 session.title）；session.updated 更新 pinned/title 等。
    private func applySessionMetadata(_ event: GatewayEvent) async {
        guard let sessionID = event.sessionID, let existing = await catalog.session(id: sessionID) else { return }
        var updated = existing
        if let title = event.payload["title"]?.stringValue, !title.isEmpty { updated.title = title }
        if let model = event.payload["model"]?.stringValue, !model.isEmpty { updated.model = model }
        if let running = event.payload["running"]?.boolValue { updated.running = running }
        if let pinned = event.payload["pinned"]?.boolValue { updated.pinned = pinned }
        if let archived = event.payload["archived"]?.boolValue { updated.archived = archived }
        await catalog.upsert(updated, moveToFront: false)
        if let archived = event.payload["archived"]?.boolValue {
            await catalog.setArchived(id: sessionID, archived: archived)
        }
        var runtime = await sessionStore.ensure(sessionID)
        if let title = event.payload["title"]?.stringValue { runtime.title = title }
        if let running = event.payload["running"]?.boolValue { runtime.running = running }
        await sessionStore.upsert(runtime)
    }

    // MARK: - gateway.ready / 握手 / 重放

    private func handleReady(_ event: GatewayEvent, generation: Int) async {
        guard generation == gatewayGeneration, !handshakeCompleted else { return }
        guard let client = gateway else { return }
        guard let payload = try? event.payload.decoded(GatewayReadyPayload.self) else {
            await failReadyWaiters(error: .protocolViolation("invalid gateway.ready"))
            return
        }
        readyPayload = payload
        routeMode = payload.sessionAuthority?.boolValue == true ? .canonical : .legacy

        if let replayEpochValue = payload.replayEpoch?.stringValue, !replayEpochValue.isEmpty {
            replayEpoch = replayEpochValue
            let cleared = await eventGate.adoptProcessReplayEpoch(replayEpochValue)
            for sessionID in cleared {
                await sessionStore.clearWatermark(sessionID: sessionID)
            }
        }

        // 连接层已建立；握手/重放期间服务端标记为 degraded，避免 UI 误报完全可用。
        serverStatus = .degraded
        networkStatus = .online
        await publishStatus()

        do {
            var runResult = ReplayRunResult()
            let watermarks = await eventGate.allWatermarks().filter { $0.lastSequence > 0 }
            if payload.resumedHandshake == true, configuration.useHelloHandshake {
                do {
                    let helloResult = try await performHello(client: client, watermarks: watermarks)
                    runResult = await applyHelloResult(helloResult)
                } catch let error as NexusHermesError where Self.isMethodNotFound(error) || error == .timeout {
                    // 同 socket 回退 legacy，不重拨。
                    runResult = try await legacyHandshakeAndReplay(client: client, watermarks: watermarks)
                }
            } else {
                runResult = try await legacyHandshakeAndReplay(client: client, watermarks: watermarks)
            }

            var handled: Set<String> = []
            for sessionID in runResult.snapshotRequired.sorted() {
                await resyncSession(sessionID: sessionID, reason: "snapshot_required")
                handled.insert(sessionID)
            }
            let attached = await sessionStore.attachedSessions()
            for sessionID in attached where !handled.contains(sessionID) {
                _ = try? await resumeSession(sessionID: sessionID)
            }

            guard generation == gatewayGeneration else { return }
            handshakeCompleted = true
            connectedAt = now()
            serverStatus = .available
            networkStatus = .online
            lastError = nil
            setConnectionState(.connected)
            satisfyReady(generation: generation)
            await publishStatus()
        } catch {
            let mapped = mapError(error)
            guard generation == gatewayGeneration else { return }
            lastError = mapped.errorDescription
            serverStatus = .unavailable
            await failReadyWaiters(error: mapped)
            setConnectionState(.failed(mapped.errorDescription ?? "握手失败"))
            if shouldReconnect && configuration.autoReconnect {
                scheduleReconnect()
            }
            await publishStatus()
        }
    }

    private func performHello(client: GatewayClient, watermarks: [SessionWatermark]) async throws -> JSONValue {
        var params: [String: JSONValue] = [:]
        var capabilitiesObject: [String: JSONValue] = ["server_requests": .bool(true)]
        if let identity = try? JSONValue.fromEncodable(configuration.clientIdentity) {
            capabilitiesObject["client"] = identity
        }
        params["capabilities"] = .object(capabilitiesObject)
        var watermarkMap: [String: JSONValue] = [:]
        var epochMap: [String: JSONValue] = [:]
        for watermark in watermarks {
            if watermark.lastSequence > 0 {
                watermarkMap[watermark.sessionID] = .int(watermark.lastSequence)
            }
            if let epoch = watermark.epoch, !epoch.isEmpty {
                epochMap[watermark.sessionID] = .string(epoch)
            }
            if let replayEpoch = watermark.replayEpoch, !replayEpoch.isEmpty {
                epochMap[watermark.sessionID] = .string(replayEpoch)
            }
        }
        params["watermarks"] = .object(watermarkMap)
        if !epochMap.isEmpty { params["session_epochs"] = .object(epochMap) }
        if let replayEpoch, !replayEpoch.isEmpty { params["replay_epoch"] = .string(replayEpoch) }
        return try await withInFlight {
            try await client.request(method: GatewayMethod.clientHello, params: .object(params), timeout: self.configuration.handshakeTimeout)
        }
    }

    private func legacyHandshakeAndReplay(client: GatewayClient, watermarks: [SessionWatermark]) async throws -> ReplayRunResult {
        let capsParams = ClientCapabilitiesParams(serverRequests: true)
        if let value = try? await withInFlight({ try await client.request(method: GatewayMethod.clientCapabilities, params: capsParams, timeout: self.configuration.handshakeTimeout) }) {
            capabilities = value
        }
        let identityParams = ClientCapabilitiesParams(client: configuration.clientIdentity)
        _ = try? await withInFlight({ try await client.request(method: GatewayMethod.clientCapabilities, params: identityParams, timeout: self.configuration.handshakeTimeout) })

        var runResult = ReplayRunResult()
        for watermark in watermarks {
            let result = await replaySession(sessionID: watermark.sessionID, watermark: watermark, client: client)
            runResult.snapshotRequired.formUnion(result.snapshotRequired)
        }
        return runResult
    }

    private func replaySession(sessionID: String, watermark: SessionWatermark, client: GatewayClient) async -> ReplayRunResult {
        var runResult = ReplayRunResult()
        let params = SessionEventsSinceParams(
            sessionID: sessionID,
            lastSeen: watermark.lastSequence,
            lastSequence: watermark.lastSequence,
            replayEpoch: watermark.replayEpoch
        )
        do {
            let value = try await withInFlight {
                try await client.request(method: GatewayMethod.sessionEventsSince, params: params, timeout: self.configuration.replayTimeout)
            }
            let decoded = try? value.decoded(SessionEventsResult.self)
            let events = decoded?.events ?? []
            let window = ReplayWindow(
                events: events,
                latestSeq: decoded?.latestSeq,
                lastSequence: decoded?.lastSequence,
                epoch: decoded?.epoch,
                replayEpoch: decoded?.replayEpoch,
                truncated: decoded?.truncated ?? false,
                snapshotRequired: decoded?.snapshotRequired ?? false
            )
            let result = await eventGate.completeReplay(sessionID: sessionID, window: window)
            for event in result.events {
                await processAcceptedEvent(event, sessionID: sessionID, replayed: true)
            }
            switch result.outcome {
            case .snapshotRequired:
                await sessionStore.clearWatermark(sessionID: sessionID)
                runResult.snapshotRequired.insert(sessionID)
            case .truncated:
                // 跳过截断窗口；让会话走一次权威 resume 补齐（不在客户端绘制不完整 tail）。
                runResult.snapshotRequired.insert(sessionID)
            case .notFound:
                await sessionStore.clearWatermark(sessionID: sessionID)
            case .failed(let message):
                lastError = message
            case .applied:
                break
            }
            if let open = decoded?.openRequests, !open.isEmpty {
                await restoreOpenRequests(open, sessionID: sessionID)
            }
        } catch {
            let mapped = mapError(error)
            let text = mapped.errorDescription ?? ""
            if text.lowercased().contains("not_found") || text.lowercased().contains("not found") {
                await eventGate.clear(sessionID: sessionID)
                await sessionStore.clearWatermark(sessionID: sessionID)
            } else {
                // 重放是 best-effort；保留水位，下次重连再试。
                lastError = mapped.errorDescription
            }
        }
        return runResult
    }

    private func applyHelloResult(_ value: JSONValue) async -> ReplayRunResult {
        var runResult = ReplayRunResult()
        if let caps = value["capabilities_result"] ?? value["capabilities"] {
            capabilities = caps
        }
        if let openRaw = value["open_requests"], let entries = try? openRaw.decoded([OpenRequestEntry].self) {
            await restoreOpenRequests(entries, sessionID: nil)
        }
        var windows: [(String, JSONValue)] = []
        if let array = value["per_session_replay"]?.arrayValue {
            for raw in array {
                if let sessionID = raw["session_id"]?.stringValue { windows.append((sessionID, raw)) }
            }
        } else if let object = value["per_session_replay"]?.objectValue {
            for (sessionID, raw) in object { windows.append((sessionID, raw)) }
        }
        for (sessionID, raw) in windows {
            let events: [GatewayEvent] = {
                guard let rawEvents = raw["events"] else { return [] }
                return (try? rawEvents.decoded([GatewayEvent].self)) ?? []
            }()
            let window = ReplayWindow(
                events: events,
                latestSeq: raw["latest_seq"]?.intValue,
                lastSequence: raw["last_sequence"]?.intValue,
                epoch: raw["epoch"]?.stringValue,
                replayEpoch: raw["replay_epoch"]?.stringValue,
                truncated: raw["truncated"]?.boolValue ?? false,
                snapshotRequired: raw["snapshot_required"]?.boolValue ?? false,
                error: raw["error"]?.stringValue
            )
            let result = await eventGate.completeReplay(sessionID: sessionID, window: window)
            for event in result.events {
                await processAcceptedEvent(event, sessionID: sessionID, replayed: true)
            }
            switch result.outcome {
            case .snapshotRequired:
                await sessionStore.clearWatermark(sessionID: sessionID)
                runResult.snapshotRequired.insert(sessionID)
            case .truncated:
                runResult.snapshotRequired.insert(sessionID)
            case .notFound:
                await sessionStore.clearWatermark(sessionID: sessionID)
            case .failed(let message):
                lastError = message
            case .applied:
                break
            }
            if let openRaw = raw["open_requests"], let entries = try? openRaw.decoded([OpenRequestEntry].self) {
                await restoreOpenRequests(entries, sessionID: sessionID)
            }
        }
        return runResult
    }

    func restoreOpenRequests(_ entries: [OpenRequestEntry], sessionID: String?) async {
        let parked = await interactionStore.restoreOpenRequests(entries, sessionID: sessionID)
        if let sessionID {
            await sessionStore.recordOpenRequests(entries, sessionID: sessionID)
        }
        _ = parked
    }

    func resyncSession(sessionID: String, reason: String) async {
        do {
            _ = try await resumeSession(sessionID: sessionID)
        } catch {
            lastError = "resume(\(reason)): \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
        }
    }

    // MARK: - in-flight 包装

    func withInFlight<T>(_ operation: () async throws -> T) async throws -> T {
        inFlightRequests += 1
        await publishStatus()
        do {
            let result = try await operation()
            inFlightRequests = max(0, inFlightRequests - 1)
            await publishStatus()
            return result
        } catch {
            inFlightRequests = max(0, inFlightRequests - 1)
            await publishStatus()
            throw error
        }
    }

    func mapError(_ error: Error) -> NexusHermesError {
        if let error = error as? NexusHermesError { return error }
        if error is CancellationError { return .cancelled }
        if let urlError = error as? URLError {
            if urlError.code == .cancelled { return .cancelled }
            if urlError.code == .timedOut { return .timeout }
            return .network(urlError.localizedDescription)
        }
        return .network((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
    }

    nonisolated static func isMethodNotFound(_ error: NexusHermesError) -> Bool {
        if case .rpc(let code, _, _) = error, code == -32601 { return true }
        return false
    }
}
