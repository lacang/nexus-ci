import Foundation

public enum InteractionKind: String, Sendable, Equatable {
    case approval
    case clarify
}

public enum InteractionSource: Sendable, Equatable {
    /// canonical 事件 `approval.request` / `clarify.request`（回答走 approval.respond/clarify.respond）。
    case canonicalPrompt(promptID: String, executionGeneration: Int?)
    /// legacy 当前连接的 server→client JSON-RPC request（回答经 handler 返回同一 request id）。
    case legacyServerRequest(RPCID)
    /// 重连/恢复时 `open_requests` 重投的请求（回答需要客户端主动回同一 id 的 response）。
    case replayedOpenRequest(RPCID)
}

public enum InteractionState: String, Sendable, Equatable {
    case pending
    case answering
    case answered
    case settledOther
    case cancelled
    case timedOut
}

public struct PendingInteraction: Sendable, Equatable, Identifiable {
    public let id: String
    public let kind: InteractionKind
    public let sessionID: String?
    public var source: InteractionSource
    public var state: InteractionState
    public let promptID: String?
    public let requestID: String?
    public let executionGeneration: Int?
    public let approval: ApprovalRequest?
    public let clarify: ClarifyRequest?
    public let rawParams: JSONValue
    public let createdAt: Date
    public let expiresAt: Date?
    public var isReplayed: Bool
    public var lastError: String?

    public var choices: [String]? { approval?.choices }
    public var questions: [ClarifyQuestion]? { clarify?.questions }

    public init(
        id: String,
        kind: InteractionKind,
        sessionID: String?,
        source: InteractionSource,
        state: InteractionState = .pending,
        promptID: String? = nil,
        requestID: String? = nil,
        executionGeneration: Int? = nil,
        approval: ApprovalRequest? = nil,
        clarify: ClarifyRequest? = nil,
        rawParams: JSONValue = .object([:]),
        createdAt: Date = Date(),
        expiresAt: Date? = nil,
        isReplayed: Bool = false,
        lastError: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.sessionID = sessionID
        self.source = source
        self.state = state
        self.promptID = promptID
        self.requestID = requestID
        self.executionGeneration = executionGeneration
        self.approval = approval
        self.clarify = clarify
        self.rawParams = rawParams
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.isReplayed = isReplayed
        self.lastError = lastError
    }
}

/// 审批/追问挂起队列。兼容 canonical prompt 事件与 legacy server request/open_requests。
/// 超时只标记 `.timedOut`，不会自动代替用户回答。
public actor InteractionStore {
    private var interactions: [String: PendingInteraction] = [:]
    private var order: [String] = []
    private var legacyContinuations: [String: CheckedContinuation<ServerRequestReply, Never>] = [:]
    private let now: @Sendable () -> Date
    private let approvalTimeout: TimeInterval
    private let clarifyTimeout: TimeInterval

    public init(
        now: @escaping @Sendable () -> Date = Date.init,
        approvalTimeout: TimeInterval = 300,
        clarifyTimeout: TimeInterval = 3600
    ) {
        self.now = now
        self.approvalTimeout = approvalTimeout
        self.clarifyTimeout = clarifyTimeout
    }

    // MARK: - 查询

    public func pending(sessionID: String? = nil) -> [PendingInteraction] {
        order.compactMap { interactions[$0] }
            .filter { item in
                (item.state == .pending || item.state == .answering)
                    && (sessionID == nil || item.sessionID == sessionID)
            }
    }

    public func all(sessionID: String? = nil) -> [PendingInteraction] {
        order.compactMap { interactions[$0] }
            .filter { sessionID == nil || $0.sessionID == sessionID }
    }

    public func interaction(id: String) -> PendingInteraction? {
        interactions[id]
    }

    public func waitingCount(sessionID: String? = nil) -> Int {
        pending(sessionID: sessionID).count
    }

    // MARK: - 挂起

    /// canonical `approval.request` 事件 / open_requests / legacy 共用。
    @discardableResult
    public func parkApproval(
        params: JSONValue,
        sessionID: String?,
        source: InteractionSource? = nil,
        isReplayed: Bool = false
    ) -> PendingInteraction {
        let decoded = try? params.decoded(ApprovalRequest.self)
        let key = params["prompt_id"]?.stringValue
            ?? params["request_id"]?.stringValue
            ?? decoded?.promptID
            ?? decoded?.requestID
            ?? params["id"]?.stringValue
            ?? UUID().uuidString
        let generation = params["execution_generation"]?.intValue ?? decoded?.executionGeneration
        let promptID = params["prompt_id"]?.stringValue ?? decoded?.promptID ?? key
        let requestID = params["request_id"]?.stringValue ?? decoded?.requestID
        let resolvedSource = source ?? .canonicalPrompt(promptID: promptID, executionGeneration: generation)

        if var existing = interactions[key] {
            if existing.state == .pending || existing.state == .answering {
                existing.isReplayed = existing.isReplayed || isReplayed
                if case .replayedOpenRequest = existing.source, case .legacyServerRequest = resolvedSource {
                    existing.source = resolvedSource
                }
                interactions[key] = existing
                return existing
            }
            // 旧记录已终结时允许同 id 的新一轮（例如服务端复用 id）。
        }
        let timeout = params["timeout_s"]?.doubleValue ?? approvalTimeout
        let interaction = PendingInteraction(
            id: key,
            kind: .approval,
            sessionID: sessionID ?? decoded?.sessionID,
            source: resolvedSource,
            promptID: promptID,
            requestID: requestID,
            executionGeneration: generation,
            approval: decoded,
            rawParams: params,
            createdAt: now(),
            expiresAt: Self.deadline(params: params, fallback: now().addingTimeInterval(timeout)),
            isReplayed: isReplayed
        )
        store(interaction)
        return interaction
    }

    @discardableResult
    public func parkClarify(
        params: JSONValue,
        sessionID: String?,
        source: InteractionSource? = nil,
        isReplayed: Bool = false
    ) -> PendingInteraction {
        let decoded = try? params.decoded(ClarifyRequest.self)
        let key = params["prompt_id"]?.stringValue
            ?? params["request_id"]?.stringValue
            ?? decoded?.promptID
            ?? decoded?.requestID
            ?? params["id"]?.stringValue
            ?? UUID().uuidString
        let generation = params["execution_generation"]?.intValue ?? decoded?.executionGeneration
        let promptID = params["prompt_id"]?.stringValue ?? decoded?.promptID ?? key
        let requestID = params["request_id"]?.stringValue ?? decoded?.requestID

        var clarify = decoded
        if (clarify?.questions?.isEmpty ?? true), let question = params["question"]?.stringValue, !question.isEmpty {
            let qid = params["qid"]?.stringValue ?? promptID
            let choices = params["choices"]?.arrayValue
            clarify = ClarifyRequest(
                requestID: requestID,
                promptID: promptID,
                sessionID: sessionID ?? decoded?.sessionID,
                executionGeneration: generation,
                questions: [ClarifyQuestion(qid: qid, question: question, choices: choices, multiSelect: params["multi_select"]?.boolValue)],
                answers: nil
            )
        }
        let resolvedSource = source ?? .canonicalPrompt(promptID: promptID, executionGeneration: generation)

        if var existing = interactions[key] {
            if existing.state == .pending || existing.state == .answering {
                existing.isReplayed = existing.isReplayed || isReplayed
                if case .replayedOpenRequest = existing.source, case .legacyServerRequest = resolvedSource {
                    existing.source = resolvedSource
                }
                interactions[key] = existing
                return existing
            }
        }
        let timeout = params["timeout_s"]?.doubleValue ?? clarifyTimeout
        let interaction = PendingInteraction(
            id: key,
            kind: .clarify,
            sessionID: sessionID ?? decoded?.sessionID,
            source: resolvedSource,
            promptID: promptID,
            requestID: requestID,
            executionGeneration: generation,
            approval: nil,
            clarify: clarify,
            rawParams: params,
            createdAt: now(),
            expiresAt: Self.deadline(params: params, fallback: now().addingTimeInterval(timeout)),
            isReplayed: isReplayed
        )
        store(interaction)
        return interaction
    }

    /// 重连/恢复返回的 `open_requests` 重新挂起；已存在的 live 卡不被覆盖。
    @discardableResult
    public func restoreOpenRequests(_ entries: [OpenRequestEntry], sessionID: String?) -> [PendingInteraction] {
        var parked: [PendingInteraction] = []
        for entry in entries {
            guard let id = entry.id, let method = entry.method else { continue }
            let params = entry.params ?? .object([:])
            switch method {
            case ServerRequestMethod.approval:
                if let existing = interactions[id], existing.state == .pending || existing.state == .answering {
                    parked.append(existing)
                } else {
                    parked.append(parkApproval(
                        params: params,
                        sessionID: sessionID ?? params["session_id"]?.stringValue,
                        source: .replayedOpenRequest(.string(id)),
                        isReplayed: true
                    ))
                }
            case ServerRequestMethod.clarify:
                if let existing = interactions[id], existing.state == .pending || existing.state == .answering {
                    parked.append(existing)
                } else {
                    parked.append(parkClarify(
                        params: params,
                        sessionID: sessionID ?? params["session_id"]?.stringValue,
                        source: .replayedOpenRequest(.string(id)),
                        isReplayed: true
                    ))
                }
            default:
                continue
            }
        }
        return parked
    }

    /// 由 GatewayClient 的 serverRequestHandler 调用；approval/clarify 挂起并等待用户回答。
    /// 未实现的 server request 返回 `.unhandled`（GatewayClient 回 -32601）。
    public func handleServerRequest(_ request: ServerRequest) async -> ServerRequestReply {
        switch request.method {
        case ServerRequestMethod.approval:
            let interaction = parkApproval(
                params: request.params,
                sessionID: request.sessionID,
                source: .legacyServerRequest(request.id)
            )
            if legacyContinuations[interaction.id] != nil {
                return .unhandled
            }
            return await withCheckedContinuation { continuation in
                legacyContinuations[interaction.id] = continuation
            }
        case ServerRequestMethod.clarify:
            let interaction = parkClarify(
                params: request.params,
                sessionID: request.sessionID,
                source: .legacyServerRequest(request.id)
            )
            if legacyContinuations[interaction.id] != nil {
                return .unhandled
            }
            return await withCheckedContinuation { continuation in
                legacyContinuations[interaction.id] = continuation
            }
        default:
            return .unhandled
        }
    }

    // MARK: - 回答

    /// 回答前校验：正在回答/已处理/已取消/已超时都拒绝；过期的卡转为 timedOut。
    public func beginAnswer(id: String) throws -> PendingInteraction {
        guard var item = interactions[id] else {
            throw NexusHermesError.conflict("审批/追问不存在或已被清理")
        }
        switch item.state {
        case .pending:
            break
        case .answering:
            throw NexusHermesError.conflict("该审批/追问正在回答中")
        case .answered:
            throw NexusHermesError.conflict("该审批/追问已回答")
        case .settledOther:
            throw NexusHermesError.conflict("该审批/追问已由其他端处理")
        case .cancelled:
            throw NexusHermesError.conflict("该审批/追问已取消")
        case .timedOut:
            throw NexusHermesError.timeout
        }
        if let expiresAt = item.expiresAt, now() >= expiresAt {
            item.state = .timedOut
            item.lastError = "timeout"
            interactions[id] = item
            throw NexusHermesError.timeout
        }
        item.state = .answering
        item.lastError = nil
        interactions[id] = item
        return item
    }

    public func finishAnswer(id: String, state: InteractionState = .answered, error: String? = nil) {
        guard var item = interactions[id] else { return }
        item.state = state
        item.lastError = error
        interactions[id] = item
    }

    /// 回答失败但卡仍可重试：回到 pending。
    public func failAnswer(id: String, error: String? = nil) {
        guard var item = interactions[id], item.state == .answering else { return }
        item.state = .pending
        item.lastError = error
        interactions[id] = item
    }

    /// 回答 legacy live server request：恢复等待中的 handler。
    @discardableResult
    public func resolveLegacy(id: String, result: JSONValue) -> Bool {
        guard let continuation = legacyContinuations.removeValue(forKey: id) else { return false }
        finishAnswer(id: id, state: .answered)
        continuation.resume(returning: .result(result))
        return true
    }

    @discardableResult
    public func rejectLegacy(id: String, code: Int = -32000, message: String) -> Bool {
        guard let continuation = legacyContinuations.removeValue(forKey: id) else { return false }
        finishAnswer(id: id, state: .cancelled, error: message)
        continuation.resume(returning: .error(code: code, message: message, data: nil))
        return true
    }

    // MARK: - 取消/结算/超时

    public func cancel(id: String, reason: String) {
        guard var item = interactions[id] else { return }
        guard item.state == .pending || item.state == .answering || item.state == .timedOut else { return }
        if item.state == .timedOut {
            // 已超时不自动回答；仅当服务端显式撤回/断开时结束等待中的 legacy handler。
            if let continuation = legacyContinuations.removeValue(forKey: id) {
                continuation.resume(returning: .error(code: -32000, message: reason, data: nil))
            }
            return
        }
        item.state = .cancelled
        item.lastError = reason
        interactions[id] = item
        if let continuation = legacyContinuations.removeValue(forKey: id) {
            continuation.resume(returning: .error(code: -32000, message: reason, data: nil))
        }
    }

    /// 多端已处理（approval.settled / clarify.settled）：清卡。
    public func settle(id: String, reason: String = "settled_elsewhere") {
        guard var item = interactions[id] else { return }
        guard item.state == .pending || item.state == .answering || item.state == .timedOut else { return }
        if item.state == .timedOut {
            if let continuation = legacyContinuations.removeValue(forKey: id) {
                continuation.resume(returning: .error(code: -32000, message: reason, data: nil))
            }
            return
        }
        item.state = .settledOther
        item.lastError = reason
        interactions[id] = item
        if let continuation = legacyContinuations.removeValue(forKey: id) {
            continuation.resume(returning: .error(code: -32000, message: reason, data: nil))
        }
    }

    /// 到期的挂起项标记为 timedOut；不自动回答/不自动 resume continuation。
    @discardableResult
    public func expire(now reference: Date? = nil) -> [PendingInteraction] {
        let current = reference ?? now()
        var expired: [PendingInteraction] = []
        for id in order {
            guard var item = interactions[id], item.state == .pending || item.state == .answering else { continue }
            guard let expiresAt = item.expiresAt, current >= expiresAt else { continue }
            item.state = .timedOut
            item.lastError = "timeout"
            interactions[id] = item
            expired.append(item)
        }
        return expired
    }

    /// 批量取消某会话或全部挂起项。
    public func cancelAll(sessionID: String? = nil, reason: String) {
        for id in order {
            guard var item = interactions[id], item.state == .pending || item.state == .answering || item.state == .timedOut else { continue }
            if let sessionID, item.sessionID != sessionID { continue }
            if item.state == .timedOut {
                if let continuation = legacyContinuations.removeValue(forKey: id) {
                    continuation.resume(returning: .error(code: -32000, message: reason, data: nil))
                }
                continue
            }
            item.state = .cancelled
            item.lastError = reason
            interactions[id] = item
            if let continuation = legacyContinuations.removeValue(forKey: id) {
                continuation.resume(returning: .error(code: -32000, message: reason, data: nil))
            }
        }
    }

    private static func deadline(params: JSONValue, fallback: Date) -> Date {
        if let raw = params["deadline_at"]?.doubleValue, raw > 0 {
            let seconds = raw > 1_000_000_000_000 ? raw / 1000 : raw
            return Date(timeIntervalSince1970: seconds)
        }
        return fallback
    }

    private func store(_ interaction: PendingInteraction) {
        if interactions[interaction.id] == nil {
            order.append(interaction.id)
        }
        interactions[interaction.id] = interaction
    }
}
