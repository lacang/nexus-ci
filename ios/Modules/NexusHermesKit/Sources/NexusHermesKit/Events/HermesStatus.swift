import Foundation

public enum HermesConnectionState: Sendable, Equatable {
    case disconnected
    case connecting
    case connected
    case reconnecting(attempt: Int, delayMs: Int)
    case failed(String)
}

public enum HermesRouteMode: String, Sendable, Equatable {
    case legacy
    case canonical
}

/// 六类独立状态中的网络状态。与连接/服务端可用性分开，不互相覆盖。
public enum NetworkStatus: String, Sendable, Equatable {
    case unknown
    case online
    case offline
}

/// 服务端可用性（transport 可达 + 握手/能力协商成功）。
public enum ServerStatus: String, Sendable, Equatable {
    case unknown
    case available
    case degraded
    case unavailable
}

/// 模型生成状态（来自各会话 turn 状态聚合；不因网络/工具/后台事件被覆盖）。
public enum GenerationStatus: String, Sendable, Equatable {
    case idle
    case generating
    case waitingForInput
    case failed
}

/// 工具执行状态（来自运行中工具行聚合）。
public enum ToolExecutionStatus: String, Sendable, Equatable {
    case idle
    case running
    case failed
}

/// 后台任务状态（prompt.background/`background.complete` 跟踪）。
public enum BackgroundTaskStatus: String, Sendable, Equatable {
    case idle
    case running
}

/// 连接诊断快照：六类状态 + 连接状态 + 在途请求/等待交互/活跃会话。
public struct HermesStatusSnapshot: Sendable, Equatable {
    public var connection: HermesConnectionState
    public var network: NetworkStatus
    public var server: ServerStatus
    public var inFlightRequests: Int
    public var modelGeneration: GenerationStatus
    public var toolExecution: ToolExecutionStatus
    public var backgroundTasks: BackgroundTaskStatus
    public var activeSessionID: String?
    public var runningSessionIDs: [String]
    public var waitingInteractionIDs: [String]
    public var backgroundTaskIDs: [String]
    public var updatedAt: Date

    public init(
        connection: HermesConnectionState = .disconnected,
        network: NetworkStatus = .unknown,
        server: ServerStatus = .unknown,
        inFlightRequests: Int = 0,
        modelGeneration: GenerationStatus = .idle,
        toolExecution: ToolExecutionStatus = .idle,
        backgroundTasks: BackgroundTaskStatus = .idle,
        activeSessionID: String? = nil,
        runningSessionIDs: [String] = [],
        waitingInteractionIDs: [String] = [],
        backgroundTaskIDs: [String] = [],
        updatedAt: Date = Date()
    ) {
        self.connection = connection
        self.network = network
        self.server = server
        self.inFlightRequests = inFlightRequests
        self.modelGeneration = modelGeneration
        self.toolExecution = toolExecution
        self.backgroundTasks = backgroundTasks
        self.activeSessionID = activeSessionID
        self.runningSessionIDs = runningSessionIDs
        self.waitingInteractionIDs = waitingInteractionIDs
        self.backgroundTaskIDs = backgroundTaskIDs
        self.updatedAt = updatedAt
    }
}

/// 连接/能力/恢复诊断；不包含 token/ticket 或消息正文。
public struct HermesDiagnostics: Sendable, Equatable {
    public var status: HermesStatusSnapshot
    public var routeMode: HermesRouteMode
    public var readyPayload: GatewayReadyPayload?
    public var capabilities: JSONValue?
    public var replayEpoch: String?
    public var lastError: String?
    public var watermarks: [SessionWatermark]
    public var pendingInteractions: [PendingInteraction]
    public var attachedSessionIDs: [String]
    public var gatewayConnectionState: GatewayConnectionState?

    public init(
        status: HermesStatusSnapshot,
        routeMode: HermesRouteMode = .legacy,
        readyPayload: GatewayReadyPayload? = nil,
        capabilities: JSONValue? = nil,
        replayEpoch: String? = nil,
        lastError: String? = nil,
        watermarks: [SessionWatermark] = [],
        pendingInteractions: [PendingInteraction] = [],
        attachedSessionIDs: [String] = [],
        gatewayConnectionState: GatewayConnectionState? = nil
    ) {
        self.status = status
        self.routeMode = routeMode
        self.readyPayload = readyPayload
        self.capabilities = capabilities
        self.replayEpoch = replayEpoch
        self.lastError = lastError
        self.watermarks = watermarks
        self.pendingInteractions = pendingInteractions
        self.attachedSessionIDs = attachedSessionIDs
        self.gatewayConnectionState = gatewayConnectionState
    }
}
