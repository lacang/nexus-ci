import Foundation

public enum GatewayConnectionState: Sendable, Equatable {
    case idle
    case connecting
    case open
    case reconnecting(attempt: Int, delayMs: Int)
    case closed
    case failed(String)
}

public struct GatewayNotification: Sendable, Equatable {
    public let method: String
    public let params: JSONValue?
    public let raw: JSONValue
}

public struct GatewayClientOptions: Sendable {
    public var autoReconnect: Bool
    public var requestTimeout: TimeInterval
    public var approvalRespondTimeout: TimeInterval
    public var heartbeatInterval: TimeInterval
    public var deadThreshold: TimeInterval
    public var backoff: ReconnectBackoff
    public var serverRequestHandler: ServerRequestHandler?
    public var onUnknownNotification: (@Sendable (GatewayNotification) async -> Void)?
    public var logger: (any GatewayLogger)?
    public var random: @Sendable () -> Double
    public var sleep: @Sendable (TimeInterval) async throws -> Void

    public init(
        autoReconnect: Bool = true,
        requestTimeout: TimeInterval = 120,
        approvalRespondTimeout: TimeInterval = 300,
        heartbeatInterval: TimeInterval = 15,
        deadThreshold: TimeInterval = 45,
        backoff: ReconnectBackoff = ReconnectBackoff(),
        serverRequestHandler: ServerRequestHandler? = nil,
        onUnknownNotification: (@Sendable (GatewayNotification) async -> Void)? = nil,
        logger: (any GatewayLogger)? = nil,
        random: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) },
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
            let nanos = UInt64(max(0, seconds) * 1_000_000_000)
            try await Task.sleep(nanoseconds: nanos)
        }
    ) {
        self.autoReconnect = autoReconnect
        self.requestTimeout = requestTimeout
        self.approvalRespondTimeout = approvalRespondTimeout
        self.heartbeatInterval = heartbeatInterval
        self.deadThreshold = deadThreshold
        self.backoff = backoff
        self.serverRequestHandler = serverRequestHandler
        self.onUnknownNotification = onUnknownNotification
        self.logger = logger
        self.random = random
        self.sleep = sleep
    }
}

/// Gateway WebSocket JSON-RPC 2.0 客户端。
///
/// 负责 newline-delimited 帧收发、请求 id 对应、默认 120s 超时（`approval.respond`
/// 300s）、15s 心跳、45s 无入站判死、300ms–15s full jitter 退避、稳定 5s 重置、
/// 服务端→客户端请求处理与事件分发。网络实现由 `WebSocketEngine` 注入，
/// 测试可在 Linux 使用内存替身；生产使用 `URLSessionWebSocketEngine`。
public actor GatewayClient {
    public let configuration: GatewayConnectionConfiguration
    public let options: GatewayClientOptions
    private let engine: any WebSocketEngine

    public private(set) var connectionState: GatewayConnectionState = .idle
    private var shouldReconnect = false
    private var socket: (any GatewaySocket)?
    private var socketGeneration = 0
    private var receiveTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var openedAt: Date?
    private var lastInboundAt: Date?
    private var lastPingAt: Date?
    private var reconnectAttempt = 0

    private var nextRequestNumber = 0
    private var pending: [RPCID: PendingRequest] = [:]
    private var timeoutTasks: [RPCID: Task<Void, Never>] = [:]

    private var eventContinuations: [UUID: AsyncStream<GatewayEvent>.Continuation] = [:]
    private var stateContinuations: [UUID: AsyncStream<GatewayConnectionState>.Continuation] = [:]

    private struct PendingRequest {
        let continuation: CheckedContinuation<JSONValue, Error>
        let method: String
    }

    public init(
        configuration: GatewayConnectionConfiguration,
        engine: any WebSocketEngine,
        options: GatewayClientOptions = GatewayClientOptions()
    ) {
        self.configuration = configuration
        self.engine = engine
        self.options = options
    }

    /// 方法级默认超时：`approval.respond` 300s（对齐服务端审批窗口），其余 120s。
    public nonisolated static func requestTimeout(
        for method: String,
        options: GatewayClientOptions = GatewayClientOptions()
    ) -> TimeInterval {
        method == GatewayMethod.approvalRespond ? options.approvalRespondTimeout : options.requestTimeout
    }

    // MARK: - 生命周期

    /// 建立连接；失败时抛出，若 `autoReconnect` 为真则由后台退避重连接管。
    public func connect() async throws {
        shouldReconnect = true
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnectAttempt = 0
        try await attemptConnect()
    }

    /// 主动关闭：不触发自动重连，未完成请求以 `.cancelled` 结束。
    public func disconnect() async {
        shouldReconnect = false
        reconnectTask?.cancel()
        reconnectTask = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        let oldSocket = socket
        socket = nil
        socketGeneration += 1
        if let oldSocket { await oldSocket.close() }
        failAllPending(with: .cancelled)
        openedAt = nil
        lastInboundAt = nil
        lastPingAt = nil
        setState(.closed)
    }

    private func attemptConnect() async throws {
        if connectionState == .open || connectionState == .connecting { return }
        setState(.connecting)
        let request: WebSocketConnectRequest
        do {
            let url = try configuration.resolvedURL()
            request = WebSocketConnectRequest(
                url: url,
                subprotocols: configuration.subprotocols,
                headers: configuration.headers
            )
        } catch {
            let mapped = mapError(error)
            setState(.failed(mapped.errorDescription ?? "无效 Gateway 地址"))
            throw mapped
        }

        do {
            let newSocket = try await engine.connect(request)
            let generation = socketGeneration + 1
            socketGeneration = generation
            socket = newSocket
            openedAt = Date()
            lastInboundAt = Date()
            lastPingAt = nil
            setState(.open)
            log(.info, "gateway connected \(configuration.redactedDescription)")
            startReceiveLoop(socket: newSocket, generation: generation)
            startHeartbeat(generation: generation)
        } catch {
            let mapped = mapError(error)
            setState(.failed(mapped.errorDescription ?? "连接失败"))
            log(.warning, "gateway connect failed: \(mapped.errorDescription ?? "unknown")")
            if shouldReconnect && options.autoReconnect {
                scheduleReconnect()
            }
            throw mapped
        }
    }

    private func scheduleReconnect() {
        guard shouldReconnect, options.autoReconnect, reconnectTask == nil else { return }
        if options.backoff.isStableOpen(openedAt: openedAt, now: Date()) {
            reconnectAttempt = 0
        }
        let attempt = reconnectAttempt
        reconnectAttempt += 1
        let delay = options.backoff.delayMs(attempt: attempt, random: options.random)
        setState(.reconnecting(attempt: attempt + 1, delayMs: Int(delay * 1000)))
        let sleep = options.sleep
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
        guard shouldReconnect, connectionState != .open, connectionState != .connecting else { return }
        do {
            try await attemptConnect()
        } catch {
            // attemptConnect 已按需再次 scheduleReconnect。
        }
    }

    // MARK: - 请求/响应

    public func request(method: String, params: JSONValue = .object([:]), timeout: TimeInterval? = nil) async throws -> JSONValue {
        try await performRequest(method: method, params: params, timeout: timeout)
    }

    public func request<P: Encodable>(method: String, params: P, timeout: TimeInterval? = nil) async throws -> JSONValue {
        let json: JSONValue
        do {
            json = try JSONValue.fromEncodable(params)
        } catch {
            throw NexusHermesError.decoding("encode params: \(error)")
        }
        return try await performRequest(method: method, params: json, timeout: timeout)
    }

    private func performRequest(method: String, params: JSONValue, timeout: TimeInterval?) async throws -> JSONValue {
        if Task.isCancelled { throw NexusHermesError.cancelled }
        guard connectionState == .open, socket != nil else {
            throw NexusHermesError.notConnected
        }
        let id = RPCID.number(nextRequestID())
        let line: String
        do {
            line = try JSONRPCCodec.encodeLine(JSONRPCRequest(id: id, method: method, params: params))
        } catch {
            throw NexusHermesError.decoding("encode request: \(error)")
        }
        let effectiveTimeout = max(0, timeout ?? Self.requestTimeout(for: method, options: options))
        let timeoutTask = Task { [weak self] in
            do {
                let nanos = UInt64(effectiveTimeout * 1_000_000_000)
                try await Task.sleep(nanoseconds: nanos)
            } catch {
                return
            }
            guard let self else { return }
            await self.timeout(id: id)
        }
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<JSONValue, Error>) in
                self.pending[id] = PendingRequest(continuation: continuation, method: method)
                self.timeoutTasks[id] = timeoutTask
                Task { [weak self] in
                    await self?.sendRequestLine(line, id: id)
                }
            }
        }, onCancel: {
            timeoutTask.cancel()
            Task { [weak self] in
                await self?.cancelRequest(id: id)
            }
        })
    }

    /// 由调用方直接回复某个服务端→客户端请求（与 `serverRequestHandler` 二选一）。
    public func respond(to id: RPCID, result: JSONValue) async {
        await sendResponse(id: id, result: result)
    }

    public func failRequest(to id: RPCID, code: Int, message: String, data: JSONValue? = nil) async {
        await sendError(id: id, code: code, message: message, data: data)
    }

    private func nextRequestID() -> Int {
        nextRequestNumber += 1
        return nextRequestNumber
    }

    private func sendRequestLine(_ line: String, id: RPCID) async {
        // 已被取消/超时的请求不再发送。
        guard pending[id] != nil else { return }
        guard let socket, connectionState == .open else {
            fail(id: id, with: .notConnected)
            return
        }
        do {
            try await socket.send(line)
        } catch {
            fail(id: id, with: mapError(error))
        }
    }

    private func timeout(id: RPCID) {
        fail(id: id, with: .timeout)
    }

    private func cancelRequest(id: RPCID) {
        fail(id: id, with: .cancelled)
    }

    private func resolve(id: RPCID, result: JSONValue) {
        guard let pending = pending.removeValue(forKey: id) else { return }
        timeoutTasks.removeValue(forKey: id)?.cancel()
        pending.continuation.resume(returning: result)
    }

    private func fail(id: RPCID, with error: NexusHermesError) {
        guard let pending = pending.removeValue(forKey: id) else { return }
        timeoutTasks.removeValue(forKey: id)?.cancel()
        pending.continuation.resume(throwing: error)
    }

    private func failAllPending(with error: NexusHermesError) {
        let items = pending
        pending.removeAll()
        for task in timeoutTasks.values { task.cancel() }
        timeoutTasks.removeAll()
        for item in items.values {
            item.continuation.resume(throwing: error)
        }
    }

    // MARK: - 入站处理

    private func startReceiveLoop(socket: any GatewaySocket, generation: Int) {
        receiveTask?.cancel()
        receiveTask = Task { [weak self] in
            await self?.receiveLoop(socket: socket, generation: generation)
        }
    }

    private func receiveLoop(socket: any GatewaySocket, generation: Int) async {
        var framer = LineFramer()
        do {
            while !Task.isCancelled {
                let frame = try await socket.receive()
                guard generation == socketGeneration else { return }
                lastInboundAt = Date()
                switch frame {
                case .text(let text):
                    for line in framer.appendFrame(text) {
                        handleLine(line, generation: generation)
                    }
                case .binary(let data):
                    for line in framer.appendFrame(data: data) {
                        handleLine(line, generation: generation)
                    }
                case .close(let code, let reason):
                    log(.info, "gateway closed code=\(code.map(String.init) ?? "-") reason=\(SecretRedactor.redact(text: reason))")
                    await handleDisconnect(generation: generation, error: .network("websocket closed"))
                    return
                }
            }
        } catch {
            if Task.isCancelled { return }
            await handleDisconnect(generation: generation, error: mapError(error))
            return
        }
        if !Task.isCancelled {
            await handleDisconnect(generation: generation, error: .notConnected)
        }
    }

    private func handleLine(_ line: String, generation: Int) {
        guard generation == socketGeneration else { return }
        let inbound: JSONRPCInbound
        do {
            inbound = try JSONRPCCodec.decodeInbound(line: line)
        } catch {
            log(.warning, "gateway frame decode failed")
            return
        }
        switch inbound {
        case .response(let response):
            guard let id = response.id else {
                log(.warning, "gateway uncorrelated error frame")
                return
            }
            if let error = response.error {
                fail(id: id, with: .rpc(code: error.code, message: error.message, data: error.data))
            } else {
                resolve(id: id, result: response.result ?? .null)
            }
        case .request(let request):
            guard let id = request.id else { return }
            let serverRequest = ServerRequest(
                id: id,
                method: request.method,
                params: request.params ?? .object([:]),
                raw: request.raw
            )
            Task { [weak self] in
                await self?.handleServerRequest(serverRequest, generation: generation)
            }
        case .notification(let method, let params, let raw):
            if method == "event" {
                if let params, let event = GatewayEvent(params: params) {
                    emit(event)
                } else {
                    log(.warning, "gateway event missing type")
                }
            } else {
                let notification = GatewayNotification(method: method, params: params, raw: raw)
                if let handler = options.onUnknownNotification {
                    Task { await handler(notification) }
                } else {
                    log(.debug, "gateway unknown notification method=\(method)")
                }
            }
        case .invalid(let raw):
            log(.warning, "gateway invalid frame keys=\(raw.objectValue?.keys.sorted().joined(separator: ",") ?? "-")")
        }
    }

    private func handleServerRequest(_ request: ServerRequest, generation: Int) async {
        guard generation == socketGeneration else { return }
        let reply: ServerRequestReply
        if let handler = options.serverRequestHandler {
            reply = await handler(request)
        } else {
            reply = .unhandled
        }
        switch reply {
        case .result(let result):
            await sendResponse(id: request.id, result: result)
        case .error(let code, let message, let data):
            await sendError(id: request.id, code: code, message: message, data: data)
        case .unhandled:
            await sendError(id: request.id, code: -32601, message: "Method not found", data: nil)
        }
    }

    private func sendResponse(id: RPCID, result: JSONValue) async {
        guard let socket, connectionState == .open else { return }
        do {
            let line = try JSONRPCCodec.encodeLine(JSONRPCResponse(id: id, result: result))
            try await socket.send(line)
        } catch {
            log(.warning, "gateway response send failed: \(mapError(error).errorDescription ?? "unknown")")
        }
    }

    private func sendError(id: RPCID, code: Int, message: String, data: JSONValue?) async {
        guard let socket, connectionState == .open else { return }
        do {
            let line = try JSONRPCCodec.encodeLine(
                JSONRPCResponse(id: id, error: JSONRPCError(code: code, message: message, data: data))
            )
            try await socket.send(line)
        } catch {
            log(.warning, "gateway error response send failed: \(mapError(error).errorDescription ?? "unknown")")
        }
    }

    // MARK: - 心跳与断线

    private func startHeartbeat(generation: Int) {
        heartbeatTask?.cancel()
        let tick = max(0.01, min(1.0, options.heartbeatInterval))
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: UInt64(tick * 1_000_000_000))
                } catch {
                    return
                }
                guard let self else { return }
                await self.heartbeatTick(generation: generation)
            }
        }
    }

    private func heartbeatTick(generation: Int) async {
        guard generation == socketGeneration, connectionState == .open else { return }
        let now = Date()
        if let lastInboundAt, now.timeIntervalSince(lastInboundAt) >= options.deadThreshold {
            log(.warning, "gateway liveness deadline exceeded")
            await handleDisconnect(generation: generation, error: .timeout)
            return
        }
        if lastPingAt == nil || now.timeIntervalSince(lastPingAt!) >= options.heartbeatInterval {
            lastPingAt = now
            let pingTimeout = options.deadThreshold
            Task { [weak self] in
                _ = try? await self?.request(method: GatewayMethod.gatewayPing, params: .object([:]), timeout: pingTimeout)
            }
        }
    }

    private func handleDisconnect(generation: Int, error: NexusHermesError) async {
        guard generation == socketGeneration else { return }
        let oldSocket = socket
        socket = nil
        socketGeneration += 1
        receiveTask?.cancel()
        receiveTask = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        if let oldSocket { await oldSocket.close() }
        failAllPending(with: error)
        if options.backoff.isStableOpen(openedAt: openedAt, now: Date()) {
            reconnectAttempt = 0
        }
        openedAt = nil
        lastInboundAt = nil
        lastPingAt = nil
        if shouldReconnect && options.autoReconnect {
            scheduleReconnect()
        } else {
            setState(.closed)
        }
    }

    // MARK: - 事件/状态订阅

    public func events() -> AsyncStream<GatewayEvent> {
        AsyncStream { continuation in
            let id = UUID()
            eventContinuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeEventContinuation(id) }
            }
        }
    }

    public func stateUpdates() -> AsyncStream<GatewayConnectionState> {
        AsyncStream { continuation in
            let id = UUID()
            stateContinuations[id] = continuation
            continuation.yield(connectionState)
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeStateContinuation(id) }
            }
        }
    }

    private func removeEventContinuation(_ id: UUID) {
        eventContinuations.removeValue(forKey: id)
    }

    private func removeStateContinuation(_ id: UUID) {
        stateContinuations.removeValue(forKey: id)
    }

    private func emit(_ event: GatewayEvent) {
        for continuation in eventContinuations.values {
            continuation.yield(event)
        }
    }

    private func setState(_ newState: GatewayConnectionState) {
        guard connectionState != newState else { return }
        connectionState = newState
        for continuation in stateContinuations.values {
            continuation.yield(newState)
        }
    }

    private func log(_ level: NexusHermesLogLevel, _ message: String) {
        options.logger?.log(level, SecretRedactor.redact(text: message))
    }

    private func mapError(_ error: Error) -> NexusHermesError {
        if let error = error as? NexusHermesError { return error }
        if error is CancellationError { return .cancelled }
        if let urlError = error as? URLError {
            if urlError.code == .cancelled { return .cancelled }
            if urlError.code == .timedOut { return .timeout }
            return .network(urlError.localizedDescription)
        }
        return .network((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
    }
}
