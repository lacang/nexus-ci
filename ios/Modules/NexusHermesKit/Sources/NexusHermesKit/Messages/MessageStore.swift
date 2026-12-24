import Foundation

/// 按 session 隔离的消息/turn 状态机。
///
/// 关键不变量：
/// - 乐观用户消息按 clientMessageID/submissionID 去重；message.start 通过 `user_submission_id` 绑定；
/// - delta 按 `turn_id + segment + offset` 去重并支持跨段/乱序（同段只应用未覆盖尾）；
/// - `message.complete` 不覆盖已失败 turn（错误后 done 不吞错）；
/// - tool 事件按 `tool_id` 归并，失败工具保持 `.failed`，不会显示成完成；
/// - 不同 session 的消息、turn、tool、后台完成完全隔离。
public actor MessageStore {
    private var states: [String: SessionChatState] = [:]
    private let now: @Sendable () -> Date

    private struct SessionChatState {
        var messages: [ChatMessage] = []
        var turnState: TurnState = .idle
        var turnID: String?
        var currentAssistantID: String?
        var currentSegment: Int = 0
        var sealedUpToSegment: Int = -1
        var segmentEnds: [Int: Int] = [:]
        var generatingToolName: String?
        var toolCounter: Int = 0
        var backgroundCompletions: [BackgroundCompletion] = []
        var lastStatusText: String?
    }

    public init(now: @escaping @Sendable () -> Date = Date.init) {
        self.now = now
    }

    // MARK: - 查询

    public func messages(for sessionID: String) -> [ChatMessage] {
        states[sessionID]?.messages ?? []
    }

    public func turnState(for sessionID: String) -> TurnState {
        states[sessionID]?.turnState ?? .idle
    }

    public func allTurnStates() -> [String: TurnState] {
        states.mapValues { $0.turnState }
    }

    public func backgroundCompletions(for sessionID: String) -> [BackgroundCompletion] {
        states[sessionID]?.backgroundCompletions ?? []
    }

    public func backgroundTaskIDs(for sessionID: String) -> [String] {
        (states[sessionID]?.backgroundCompletions ?? []).map(\.taskID)
    }

    public func statusText(for sessionID: String) -> String? {
        states[sessionID]?.lastStatusText
    }

    public func hasRunningTools(sessionID: String) -> Bool {
        states[sessionID]?.messages.contains { message in
            message.toolCalls.contains { $0.phase == .running }
        } ?? false
    }

    public func hasGeneratingTool(sessionID: String) -> Bool {
        states[sessionID]?.generatingToolName != nil
    }

    /// 最近一个工具调用的阶段（用于六类状态里的工具执行状态）。
    public func latestToolPhase(sessionID: String) -> ToolPhase? {
        guard let state = states[sessionID] else { return nil }
        for message in state.messages.reversed() {
            if let tool = message.toolCalls.last { return tool.phase }
        }
        return nil
    }

    public func hasRunningTurn(sessionID: String) -> Bool {
        states[sessionID]?.turnState.isRunning ?? false
    }

    // MARK: - 状态写入

    public func setTurnState(_ state: TurnState, for sessionID: String) {
        var current = ensureState(sessionID)
        current.turnState = state
        states[sessionID] = current
    }

    public func setStatusText(_ text: String?, for sessionID: String) {
        var current = ensureState(sessionID)
        current.lastStatusText = text
        states[sessionID] = current
    }

    // MARK: - 乐观消息

    /// 追加乐观用户消息；同一 clientMessageID 或 submissionID 重复调用返回已有消息。
    @discardableResult
    public func appendOptimisticUser(
        sessionID: String,
        text: String,
        clientMessageID: String? = nil,
        submissionID: String? = nil,
        attachments: [JSONValue] = []
    ) -> ChatMessage {
        var state = ensureState(sessionID)
        if let existing = state.messages.first(where: { message in
            guard message.role == .user else { return false }
            if let clientMessageID, !clientMessageID.isEmpty, message.clientMessageID == clientMessageID { return true }
            if let submissionID, !submissionID.isEmpty, message.submissionID == submissionID { return true }
            return false
        }) {
            return existing
        }
        let identifier = "user-\(clientMessageID ?? submissionID ?? UUID().uuidString)"
        let message = ChatMessage(
            id: identifier,
            role: .user,
            text: text,
            createdAt: now(),
            updatedAt: now(),
            clientMessageID: clientMessageID,
            submissionID: submissionID,
            status: .pending,
            attachments: attachments
        )
        state.messages.append(message)
        states[sessionID] = state
        return message
    }

    /// 收到 prompt.submit 回执后绑定 admission/server 行；按 clientMessageID 或 submissionID 查找。
    @discardableResult
    public func markSubmissionAcknowledged(
        sessionID: String,
        clientMessageID: String? = nil,
        submissionID: String? = nil,
        admissionID: String? = nil,
        serverMessageID: String? = nil
    ) -> Bool {
        guard var state = states[sessionID] else { return false }
        guard let index = indexOfUser(state, clientMessageID: clientMessageID, submissionID: submissionID) else { return false }
        state.messages[index].status = .sent
        state.messages[index].updatedAt = now()
        if let admissionID { state.messages[index].admissionID = admissionID }
        if let serverMessageID { state.messages[index].serverMessageID = serverMessageID }
        states[sessionID] = state
        return true
    }

    @discardableResult
    public func markSubmissionFailed(
        sessionID: String,
        clientMessageID: String? = nil,
        submissionID: String? = nil,
        error: String
    ) -> Bool {
        guard var state = states[sessionID] else { return false }
        guard let index = indexOfUser(state, clientMessageID: clientMessageID, submissionID: submissionID) else { return false }
        state.messages[index].status = .failed
        state.messages[index].error = error
        state.messages[index].updatedAt = now()
        states[sessionID] = state
        return true
    }

    // MARK: - 事件归并

    /// 归并一条已通过 seq 去重的 Gateway 事件；返回是否修改了消息/turn 状态。
    @discardableResult
    public func apply(event: GatewayEvent, fallbackSessionID: String? = nil) -> Bool {
        guard let sessionID = event.sessionID ?? fallbackSessionID else { return false }
        switch event.type {
        case "message.start":
            return handleMessageStart(event, sessionID: sessionID)
        case "message.delta":
            return handleMessageDelta(event, sessionID: sessionID)
        case "message.interim":
            return handleInterim(event, sessionID: sessionID)
        case "message.complete":
            return handleMessageComplete(event, sessionID: sessionID)
        case "reasoning.delta":
            return handleReasoning(event, sessionID: sessionID, thinking: false, available: false)
        case "thinking.delta":
            return handleReasoning(event, sessionID: sessionID, thinking: true, available: false)
        case "reasoning.available":
            return handleReasoning(event, sessionID: sessionID, thinking: false, available: true)
        case "tool.generating":
            return handleToolGenerating(event, sessionID: sessionID)
        case "tool.start":
            return handleToolStart(event, sessionID: sessionID)
        case "tool.progress":
            return handleToolProgress(event, sessionID: sessionID)
        case "tool.complete", "tool.failed":
            return handleToolComplete(event, sessionID: sessionID)
        case "error":
            return handleError(event, sessionID: sessionID)
        case "background.complete", "btw.complete":
            return handleBackgroundComplete(event, sessionID: sessionID)
        case "status.update":
            if let text = event.payload["text"]?.stringValue {
                var current = ensureState(sessionID)
                current.lastStatusText = text
                states[sessionID] = current
                return true
            }
            return false
        default:
            return false
        }
    }

    // MARK: - message 事件

    private func handleMessageStart(_ event: GatewayEvent, sessionID: String) -> Bool {
        var state = ensureState(sessionID)
        let payload = (try? event.payload.decoded(MessageStartPayload.self))
        let turnID = payload?.turnID ?? event.payload["turn_id"]?.stringValue
        let userText = payload?.userText ?? event.payload["user_text"]?.stringValue
        let userSubmissionID = payload?.userSubmissionID ?? event.payload["user_submission_id"]?.stringValue

        // 同一 turn 的重发 start：只补做 user 绑定，不重置流。
        if let turnID, state.turnID == turnID, state.turnState.isRunning || state.turnState == .completed {
            _ = bindUserMessage(&state, userText: userText, userSubmissionID: userSubmissionID, turnID: turnID)
            states[sessionID] = state
            return true
        }

        // 新 turn：上一轮仍在 streaming 的占位视为被新 turn 中断。
        if let currentID = state.currentAssistantID,
           let index = state.messages.firstIndex(where: { $0.id == currentID }),
           state.messages[index].status == .streaming {
            state.messages[index].status = .interrupted
            state.messages[index].interrupted = true
            state.messages[index].updatedAt = now()
        }

        let resolvedTurnID = turnID ?? "turn-\(UUID().uuidString)"
        _ = bindUserMessage(&state, userText: userText, userSubmissionID: userSubmissionID, turnID: resolvedTurnID)
        state.turnID = resolvedTurnID
        state.turnState = .streaming
        state.currentSegment = 0
        state.sealedUpToSegment = -1
        state.segmentEnds = [:]
        state.generatingToolName = nil
        let assistant = ChatMessage(
            id: "assistant-\(sessionID)-\(resolvedTurnID)",
            role: .assistant,
            text: "",
            createdAt: now(),
            updatedAt: now(),
            turnID: resolvedTurnID,
            status: .streaming
        )
        state.messages.append(assistant)
        state.currentAssistantID = assistant.id
        states[sessionID] = state
        return true
    }

    @discardableResult
    private func bindUserMessage(_ state: inout SessionChatState, userText: String?, userSubmissionID: String?, turnID: String) -> Bool {
        if let userSubmissionID, !userSubmissionID.isEmpty {
            if let index = state.messages.firstIndex(where: { message in
                message.role == .user && (message.submissionID == userSubmissionID || message.clientMessageID == userSubmissionID)
            }) {
                state.messages[index].status = .sent
                state.messages[index].turnID = turnID
                state.messages[index].updatedAt = now()
                return true
            }
            if let userText, !userText.isEmpty {
                state.messages.append(ChatMessage(
                    id: "user-server-\(userSubmissionID)",
                    role: .user,
                    text: userText,
                    createdAt: now(),
                    updatedAt: now(),
                    submissionID: userSubmissionID,
                    turnID: turnID,
                    status: .sent
                ))
                return true
            }
            return false
        }
        guard let userText, !userText.isEmpty else { return false }
        // 无 submission_id 的旧后端：只绑定尚未归属 turn 的最后一条同文本乐观用户消息。
        if let index = state.messages.lastIndex(where: { message in
            message.role == .user && message.turnID == nil && message.text == userText && (message.status == .pending || message.status == .sent)
        }) {
            state.messages[index].status = .sent
            state.messages[index].turnID = turnID
            state.messages[index].updatedAt = now()
            return true
        }
        state.messages.append(ChatMessage(
            id: "user-server-\(UUID().uuidString)",
            role: .user,
            text: userText,
            createdAt: now(),
            updatedAt: now(),
            turnID: turnID,
            status: .sent
        ))
        return true
    }

    private func handleMessageDelta(_ event: GatewayEvent, sessionID: String) -> Bool {
        var state = ensureState(sessionID)
        let payload = (try? event.payload.decoded(MessageDeltaPayload.self))
        let turnID = payload?.turnID ?? event.payload["turn_id"]?.stringValue
        if let turnID, let current = state.turnID, turnID != current {
            // 旧 turn 的迟到 delta：不落入当前会话的新 turn。
            return false
        }
        if state.turnState.isFailed || state.turnState == .stopped || state.turnState == .completed || state.turnState == .interrupted {
            return false
        }
        if state.turnID == nil {
            let resolved = turnID ?? "turn-\(UUID().uuidString)"
            state.turnID = resolved
            state.currentSegment = 0
            state.sealedUpToSegment = -1
            state.segmentEnds = [:]
        }
        if state.currentAssistantID == nil {
            let turn = state.turnID ?? "turn"
            let assistant = ChatMessage(
                id: "assistant-\(sessionID)-\(turn)",
                role: .assistant,
                text: "",
                createdAt: now(),
                updatedAt: now(),
                turnID: turn,
                status: .streaming
            )
            state.messages.append(assistant)
            state.currentAssistantID = assistant.id
        }
        guard let assistantID = state.currentAssistantID,
              let index = state.messages.firstIndex(where: { $0.id == assistantID }) else { return false }

        let segment = payload?.segment ?? event.payload["segment"]?.intValue ?? 0
        let offset = payload?.offset ?? event.payload["offset"]?.intValue ?? 0
        let rawText = event.payload["text"]
        let isBoundary = rawText == nil || rawText?.isNull == true
        let text = payload?.text ?? rawText?.stringValue ?? ""

        if segment <= state.sealedUpToSegment {
            return false
        }
        if isBoundary {
            state.segmentEnds[segment] = max(state.segmentEnds[segment] ?? 0, offset)
            state.currentSegment = max(state.currentSegment, segment + 1)
            states[sessionID] = state
            return true
        }
        guard !text.isEmpty else { return false }
        let currentEnd = state.segmentEnds[segment] ?? 0
        let textLength = text.count
        let end = offset + textLength
        if end <= currentEnd { return false }
        let dropCount = max(0, min(textLength, currentEnd - offset))
        let slice = String(text.dropFirst(dropCount))
        state.messages[index].text.append(slice)
        state.messages[index].updatedAt = now()
        if state.messages[index].status == .streaming { /* already streaming */ } else { state.messages[index].status = .streaming }
        state.segmentEnds[segment] = end
        state.currentSegment = max(state.currentSegment, segment)
        if state.turnState != .stopping && state.turnState != .waitingInput {
            state.turnState = state.messages.contains { $0.toolCalls.contains { $0.phase == .running } } ? .toolRunning : .streaming
        }
        states[sessionID] = state
        return true
    }

    private func handleInterim(_ event: GatewayEvent, sessionID: String) -> Bool {
        var state = ensureState(sessionID)
        let payload = (try? event.payload.decoded(MessageInterimPayload.self))
        let text = payload?.text ?? event.payload["text"]?.stringValue ?? ""
        let alreadyStreamed = payload?.alreadyStreamed ?? event.payload["already_streamed"]?.boolValue ?? false
        let turnID = event.payload["turn_id"]?.stringValue ?? state.turnID
        if state.turnState.isFailed || state.turnState == .completed || state.turnState == .stopped || state.turnState == .interrupted {
            return false
        }
        guard !text.isEmpty else { return false }

        // 当前流式 assistant 已有相同文本时视为已流式（无论 alreadyStreamed 标志），不重复建气泡。
        var matchedCurrent = false
        if let currentID = state.currentAssistantID,
           let index = state.messages.firstIndex(where: { $0.id == currentID }) {
            if state.messages[index].text == text {
                matchedCurrent = true
            }
            if !state.messages[index].text.isEmpty {
                state.messages[index].status = .completed
                state.messages[index].updatedAt = now()
            }
            state.currentAssistantID = nil
        }
        if !matchedCurrent && !alreadyStreamed {
            // 同 turn 的重复 interim 不重复绘制。
            let duplicate = state.messages.contains { message in
                message.isInterim && message.text == text && (turnID == nil || message.turnID == turnID)
            }
            if !duplicate {
                let message = ChatMessage(
                    id: "interim-\(sessionID)-\(UUID().uuidString)",
                    role: .assistant,
                    text: text,
                    createdAt: now(),
                    updatedAt: now(),
                    turnID: turnID,
                    status: .completed,
                    isInterim: true
                )
                state.messages.append(message)
            }
        } else if alreadyStreamed && !matchedCurrent {
            // alreadyStreamed 表示这段文字已经出现在当前流中；若没有匹配的当前 assistant（例如
            // 已被前一段封口），不重复追加气泡，只封段。
        }
        let segment = event.payload["segment"]?.intValue ?? state.currentSegment
        state.sealedUpToSegment = max(state.sealedUpToSegment, segment)
        state.segmentEnds[segment] = max(state.segmentEnds[segment] ?? 0, text.count)
        state.currentSegment = max(state.currentSegment, segment + 1)
        if state.turnState == .idle { state.turnState = .streaming }
        states[sessionID] = state
        return true
    }

    private func handleMessageComplete(_ event: GatewayEvent, sessionID: String) -> Bool {
        var state = ensureState(sessionID)
        let payload = (try? event.payload.decoded(MessageCompletePayload.self))
        let finalText = payload?.text
            ?? event.payload["text"]?.stringValue
            ?? event.payload["content"]?.stringValue
            ?? ""
        let statusText = (payload?.status ?? event.payload["status"]?.stringValue ?? "").lowercased()
        let outcomeText = event.payload["outcome"]?.stringValue?.lowercased()
        let payloadError = payload?.error ?? event.payload["error"]
        let failureReason = event.payload["failure_reason"]?.stringValue
        let errorSurface = event.payload["error_surface"]
        let errorText = Self.errorText(payloadError)
            ?? (failureReason?.isEmpty == false ? failureReason : nil)
            ?? (errorSurface != nil && !(errorSurface?.isNull ?? true) ? (Self.errorText(errorSurface) ?? "运行失败") : nil)

        // 错误后 done 不吞错：已失败的 turn 不被完成状态覆盖。
        if state.turnState.isFailed {
            if let currentID = state.currentAssistantID,
               let index = state.messages.firstIndex(where: { $0.id == currentID }) {
                state.messages[index].status = .failed
                if state.messages[index].error == nil { state.messages[index].error = state.turnState.failureMessage }
                state.messages[index].updatedAt = now()
            }
            state.currentAssistantID = nil
            state.generatingToolName = nil
            states[sessionID] = state
            return true
        }

        let terminal: TurnState
        let lifecycle: MessageLifecycle
        let interrupted: Bool
        if statusText == "cancelled" || statusText == "stopped" || outcomeText == "cancelled" || outcomeText == "stopped" {
            terminal = .stopped
            lifecycle = .interrupted
            interrupted = true
        } else if statusText == "interrupted" || statusText == "partial" || outcomeText == "interrupted" {
            terminal = .interrupted
            lifecycle = .interrupted
            interrupted = true
        } else if statusText == "failed" || statusText == "error" || outcomeText == "failed" || errorText != nil {
            terminal = .failed(errorText ?? failureReason ?? "运行失败")
            lifecycle = .failed
            interrupted = false
        } else {
            // 实测成功终态为 status:"complete" + outcome:"completed"；兼容旧 status:"completed"。
            terminal = .completed
            lifecycle = .completed
            interrupted = false
        }

        if let currentID = state.currentAssistantID,
           let index = state.messages.firstIndex(where: { $0.id == currentID }) {
            if !finalText.isEmpty { state.messages[index].text = finalText }
            state.messages[index].status = lifecycle
            state.messages[index].interrupted = interrupted
            if let errorText { state.messages[index].error = errorText }
            if let usage = payload?.usage ?? event.payload["usage"] { state.messages[index].usage = usage }
            state.messages[index].updatedAt = now()
        } else if !finalText.isEmpty || lifecycle == .failed {
            let assistant = ChatMessage(
                id: "assistant-\(sessionID)-\(state.turnID ?? UUID().uuidString)",
                role: .assistant,
                text: finalText,
                createdAt: now(),
                updatedAt: now(),
                turnID: state.turnID,
                status: lifecycle,
                interrupted: interrupted,
                error: errorText
            )
            state.messages.append(assistant)
        }

        // 折叠与 final 文本相同的 interim，避免重复气泡。
        if !finalText.isEmpty {
            if let interimIndex = state.messages.lastIndex(where: { $0.isInterim && $0.text == finalText && ($0.turnID == nil || $0.turnID == state.turnID) }) {
                let hasSameAssistant = state.messages.contains { !$0.isInterim && $0.role == .assistant && $0.text == finalText && ($0.turnID == nil || $0.turnID == state.turnID) }
                if hasSameAssistant {
                    state.messages.remove(at: interimIndex)
                } else {
                    state.messages[interimIndex].isInterim = false
                    state.messages[interimIndex].status = lifecycle
                    state.messages[interimIndex].updatedAt = now()
                }
            }
        }

        // 清理没有任何内容的助手占位（不产生“（本轮未产生文本）”假消息）。
        if let index = state.messages.lastIndex(where: { message in
            message.role == .assistant && message.text.isEmpty && message.toolCalls.isEmpty
                && message.reasoning.isEmpty && message.thinking.isEmpty && message.status == .streaming
                && message.error == nil
        }) {
            state.messages.remove(at: index)
        }

        state.turnState = terminal
        state.currentAssistantID = nil
        state.generatingToolName = nil
        states[sessionID] = state
        return true
    }

    private func handleReasoning(_ event: GatewayEvent, sessionID: String, thinking: Bool, available: Bool) -> Bool {
        var state = ensureState(sessionID)
        if state.turnState.isFailed || state.turnState == .completed || state.turnState == .stopped || state.turnState == .interrupted {
            // reasoning.available 可能在 complete 之后补发；保留到当前 assistant（若存在）。
            if !available { return false }
        }
        let text = event.payload["text"]?.stringValue ?? ""
        guard !text.isEmpty || available else { return false }
        if state.currentAssistantID == nil {
            if state.turnState == .idle {
                // reasoning 先于 message.start 时，先不伪造 assistant；等 start 后再挂载。
                return false
            }
            let turn = state.turnID ?? "turn-\(UUID().uuidString)"
            let assistant = ChatMessage(
                id: "assistant-\(sessionID)-\(turn)",
                role: .assistant,
                text: "",
                createdAt: now(),
                updatedAt: now(),
                turnID: turn,
                status: .streaming
            )
            state.messages.append(assistant)
            state.currentAssistantID = assistant.id
        }
        guard let currentID = state.currentAssistantID,
              let index = state.messages.firstIndex(where: { $0.id == currentID }) else { return false }
        if thinking {
            if available { state.messages[index].thinking = text } else { state.messages[index].thinking.append(text) }
        } else {
            if available { state.messages[index].reasoning = text } else { state.messages[index].reasoning.append(text) }
        }
        state.messages[index].updatedAt = now()
        states[sessionID] = state
        return true
    }

    // MARK: - tool 事件

    private func handleToolGenerating(_ event: GatewayEvent, sessionID: String) -> Bool {
        var state = ensureState(sessionID)
        // tool.generating 只表示参数生成中，不建工具行、不假装工具已开始。
        state.generatingToolName = event.payload["name"]?.stringValue ?? event.payload["tool_name"]?.stringValue
        states[sessionID] = state
        return true
    }

    private func handleToolStart(_ event: GatewayEvent, sessionID: String) -> Bool {
        var state = ensureState(sessionID)
        if state.turnState == .completed || state.turnState == .stopped || state.turnState == .interrupted || state.turnState.isFailed {
            return false
        }
        let payload = (try? event.payload.decoded(ToolStartPayload.self))
        let name = payload?.name ?? event.payload["name"]?.stringValue ?? event.payload["tool_name"]?.stringValue ?? "tool"
        var toolID = payload?.toolID ?? event.payload["tool_id"]?.stringValue ?? event.payload["tool_call_id"]?.stringValue
        if toolID == nil || toolID?.isEmpty == true {
            state.toolCounter += 1
            toolID = "tool-\(state.toolCounter)"
        }
        let resolvedID = toolID ?? "tool"
        let args = payload?.args ?? event.payload["args"]
        let argsText = payload?.argsText ?? event.payload["args_text"]?.stringValue
        let preview = payload?.preview ?? event.payload["preview"]?.stringValue

        if let location = findTool(state: state, toolID: resolvedID, name: name) {
            state.messages[location.message].toolCalls[location.tool].phase = .running
            state.messages[location.message].toolCalls[location.tool].name = name
            if let args { state.messages[location.message].toolCalls[location.tool].args = args }
            if let argsText { state.messages[location.message].toolCalls[location.tool].argsText = argsText }
            if let preview { state.messages[location.message].toolCalls[location.tool].preview = preview }
            state.messages[location.message].updatedAt = now()
        } else {
            if state.currentAssistantID == nil {
                if state.turnID == nil {
                    state.turnID = "turn-\(UUID().uuidString)"
                }
                let turn = state.turnID ?? "turn"
                let assistant = ChatMessage(
                    id: "assistant-\(sessionID)-\(turn)",
                    role: .assistant,
                    text: "",
                    createdAt: now(),
                    updatedAt: now(),
                    turnID: turn,
                    status: .streaming
                )
                state.messages.append(assistant)
                state.currentAssistantID = assistant.id
            }
            guard let assistantID = state.currentAssistantID,
                  let index = state.messages.firstIndex(where: { $0.id == assistantID }) else { return false }
            let tool = ToolCallState(
                toolID: resolvedID,
                name: name,
                phase: .running,
                args: args,
                argsText: argsText,
                preview: preview,
                startedAt: now()
            )
            state.messages[index].toolCalls.append(tool)
            state.messages[index].updatedAt = now()
        }
        state.generatingToolName = nil
        if state.turnState != .stopping && state.turnState != .waitingInput {
            state.turnState = .toolRunning
        }
        states[sessionID] = state
        return true
    }

    private func handleToolProgress(_ event: GatewayEvent, sessionID: String) -> Bool {
        var state = ensureState(sessionID)
        let payload = (try? event.payload.decoded(ToolProgressPayload.self))
        let name = payload?.name ?? event.payload["name"]?.stringValue
        let toolID = payload?.toolID ?? event.payload["tool_id"]?.stringValue
        guard let location = findTool(state: state, toolID: toolID, name: name) else { return false }
        let tool = state.messages[location.message].toolCalls[location.tool]
        if tool.phase == .completed || tool.phase == .failed { return false }
        if let progress = payload?.progress ?? event.payload["progress"] { state.messages[location.message].toolCalls[location.tool].progress = progress }
        if let fraction = event.payload["fraction"]?.doubleValue { state.messages[location.message].toolCalls[location.tool].fraction = fraction }
        if let message = event.payload["message"]?.stringValue ?? payload?.message { state.messages[location.message].toolCalls[location.tool].progressMessage = message }
        state.messages[location.message].updatedAt = now()
        states[sessionID] = state
        return true
    }

    private func handleToolComplete(_ event: GatewayEvent, sessionID: String) -> Bool {
        var state = ensureState(sessionID)
        let payload = (try? event.payload.decoded(ToolCompletePayload.self))
        let name = payload?.name ?? event.payload["name"]?.stringValue ?? event.payload["tool_name"]?.stringValue ?? "tool"
        let toolID = payload?.toolID ?? event.payload["tool_id"]?.stringValue ?? event.payload["tool_call_id"]?.stringValue
        let failure = Self.toolFailureMessage(event)
        let normalizedResult = Self.normalizeJSON(payload?.result ?? event.payload["result"])
        let phase: ToolPhase = failure == nil ? .completed : .failed

        guard let location = findTool(state: state, toolID: toolID, name: name) else {
            // 终态 turn 上忽略迟到且无对应 start 的工具事件；运行中允许补建。
            if state.turnState == .completed || state.turnState == .stopped || state.turnState == .interrupted || state.turnState.isFailed {
                return false
            }
            if state.currentAssistantID == nil {
                if state.turnID == nil { state.turnID = "turn-\(UUID().uuidString)" }
                let assistant = ChatMessage(
                    id: "assistant-\(sessionID)-\(state.turnID ?? UUID().uuidString)",
                    role: .assistant,
                    text: "",
                    createdAt: now(),
                    updatedAt: now(),
                    turnID: state.turnID,
                    status: .streaming
                )
                state.messages.append(assistant)
                state.currentAssistantID = assistant.id
            }
            guard let assistantID = state.currentAssistantID,
                  let index = state.messages.firstIndex(where: { $0.id == assistantID }) else { return false }
            let resolvedID = toolID ?? "tool-\(name)-\(UUID().uuidString)"
            state.messages[index].toolCalls.append(ToolCallState(
                toolID: resolvedID,
                name: name,
                phase: phase,
                args: event.payload["args"],
                result: normalizedResult,
                summary: payload?.summary ?? event.payload["summary"]?.stringValue,
                resultText: payload?.resultText ?? event.payload["result_text"]?.stringValue,
                durationS: payload?.durationS ?? event.payload["duration_s"]?.doubleValue,
                error: failure,
                startedAt: now(),
                completedAt: now()
            ))
            state.messages[index].updatedAt = now()
            state.generatingToolName = nil
            states[sessionID] = state
            return true
        }

        let tool = state.messages[location.message].toolCalls[location.tool]
        if tool.phase == .completed || tool.phase == .failed {
            // 重投的 tool.complete：已终态不重复覆盖。
            return false
        }
        state.messages[location.message].toolCalls[location.tool].phase = phase
        if let result = normalizedResult {
            state.messages[location.message].toolCalls[location.tool].result = result
        }
        if let summary = payload?.summary ?? event.payload["summary"]?.stringValue {
            state.messages[location.message].toolCalls[location.tool].summary = summary
        }
        if let resultText = payload?.resultText ?? event.payload["result_text"]?.stringValue {
            state.messages[location.message].toolCalls[location.tool].resultText = resultText
        }
        if let duration = payload?.durationS ?? event.payload["duration_s"]?.doubleValue {
            state.messages[location.message].toolCalls[location.tool].durationS = duration
        }
        state.messages[location.message].toolCalls[location.tool].error = failure
        state.messages[location.message].toolCalls[location.tool].progress = nil
        state.messages[location.message].toolCalls[location.tool].fraction = nil
        state.messages[location.message].toolCalls[location.tool].progressMessage = nil
        state.messages[location.message].toolCalls[location.tool].completedAt = now()
        state.messages[location.message].updatedAt = now()
        state.generatingToolName = nil
        if state.turnState != .stopping && state.turnState != .waitingInput {
            let anyRunning = state.messages.contains { $0.toolCalls.contains { $0.phase == .running } }
            state.turnState = anyRunning ? .toolRunning : .streaming
        }
        states[sessionID] = state
        return true
    }

    private func handleError(_ event: GatewayEvent, sessionID: String) -> Bool {
        var state = ensureState(sessionID)
        let payload = (try? event.payload.decoded(GatewayErrorPayload.self))
        let message = payload?.message ?? event.payload["message"]?.stringValue ?? "运行失败"
        if let currentID = state.currentAssistantID,
           let index = state.messages.firstIndex(where: { $0.id == currentID }) {
            state.messages[index].status = .failed
            state.messages[index].error = message
            state.messages[index].updatedAt = now()
        } else {
            let assistant = ChatMessage(
                id: "assistant-\(sessionID)-\(state.turnID ?? UUID().uuidString)",
                role: .assistant,
                text: "",
                createdAt: now(),
                updatedAt: now(),
                turnID: state.turnID,
                status: .failed,
                error: message
            )
            state.messages.append(assistant)
        }
        state.turnState = .failed(message)
        state.currentAssistantID = nil
        state.generatingToolName = nil
        states[sessionID] = state
        return true
    }

    private func handleBackgroundComplete(_ event: GatewayEvent, sessionID: String) -> Bool {
        var state = ensureState(sessionID)
        let payload = (try? event.payload.decoded(BackgroundCompletePayload.self))
        let taskID = payload?.taskID ?? event.payload["task_id"]?.stringValue ?? UUID().uuidString
        let text = payload?.text ?? event.payload["text"]?.stringValue ?? ""
        let question = payload?.question ?? event.payload["question"]?.stringValue
        if !state.backgroundCompletions.contains(where: { $0.taskID == taskID }) {
            state.backgroundCompletions.append(BackgroundCompletion(taskID: taskID, sessionID: sessionID, text: text, question: question, receivedAt: now()))
        }
        if !text.isEmpty {
            let exists = state.messages.contains { $0.isBackground && $0.serverMessageID == taskID }
            if !exists {
                state.messages.append(ChatMessage(
                    id: "background-\(sessionID)-\(taskID)",
                    role: .assistant,
                    text: text,
                    createdAt: now(),
                    updatedAt: now(),
                    serverMessageID: taskID,
                    status: .completed,
                    isBackground: true
                ))
            }
        }
        states[sessionID] = state
        return true
    }

    // MARK: - 快照/历史合并

    /// 合并 session.resume/transcript 的服务端消息；保留尚未落库的乐观/失败用户消息。
    public func mergeHistory(
        _ incoming: [ChatMessage],
        sessionID: String,
        replace: Bool = true,
        prepend: Bool = false
    ) {
        var state = ensureState(sessionID)
        var normalized = incoming
        for index in normalized.indices {
            if normalized[index].status == .pending { normalized[index].status = .sent }
            if normalized[index].status == .streaming { normalized[index].status = .completed }
        }
        if !replace {
            let existingIDs = Set(state.messages.map(\.id))
            let existingServerIDs = Set(state.messages.compactMap(\.serverMessageID))
            let newMessages = normalized.filter { message in
                if existingIDs.contains(message.id) { return false }
                if let serverID = message.serverMessageID, existingServerIDs.contains(serverID) { return false }
                return true
            }
            if prepend {
                state.messages.insert(contentsOf: newMessages, at: 0)
            } else {
                state.messages.append(contentsOf: newMessages)
            }
            states[sessionID] = state
            return
        }

        let serverMessages = normalized
        let serverServerIDs = Set(serverMessages.compactMap(\.serverMessageID))
        let serverSubmissionIDs = Set(serverMessages.compactMap(\.submissionID))
        let serverUserTexts = serverMessages.filter { $0.role == .user }.map(\.text)
        var remainingUserTexts = serverUserTexts
        var retainedLocal: [ChatMessage] = []
        for local in state.messages {
            if local.role == .user {
                if let submission = local.submissionID, serverSubmissionIDs.contains(submission) { continue }
                if let client = local.clientMessageID, serverSubmissionIDs.contains(client) { continue }
                if let serverID = local.serverMessageID, serverServerIDs.contains(serverID) { continue }
                if local.status == .pending || local.status == .failed {
                    if let matchIndex = remainingUserTexts.firstIndex(of: local.text) {
                        remainingUserTexts.remove(at: matchIndex)
                        continue
                    }
                    retainedLocal.append(local)
                    continue
                }
                if local.status == .sent, remainingUserTexts.contains(local.text) {
                    if let matchIndex = remainingUserTexts.firstIndex(of: local.text) {
                        remainingUserTexts.remove(at: matchIndex)
                        continue
                    }
                }
            } else if local.role == .assistant {
                if let serverID = local.serverMessageID, serverServerIDs.contains(serverID) { continue }
                if state.turnState.isRunning, local.turnID == state.turnID, local.status == .streaming {
                    // 进行中的 live turn 不能被旧 snapshot 覆盖。
                    retainedLocal.append(local)
                }
            }
        }
        // 保留的内部 live assistant id 可能与新历史 id 重复，按 id 去重。
        var seen = Set<String>()
        var merged: [ChatMessage] = []
        for message in serverMessages + retainedLocal where seen.insert(message.id).inserted {
            merged.append(message)
        }
        state.messages = merged
        states[sessionID] = state
    }

    public func mergeSnapshotMessages(_ raw: [JSONValue], sessionID: String) {
        let parsed = TranscriptMessageParser.messages(from: .object(["messages": .array(raw)]), sessionID: sessionID)
        mergeHistory(parsed, sessionID: sessionID, replace: true)
    }

    public func mergeTranscriptMessages(_ messages: [ChatMessage], sessionID: String, prepend: Bool = false) {
        mergeHistory(messages, sessionID: sessionID, replace: false, prepend: prepend)
    }

    // MARK: - 内部辅助

    private func ensureState(_ sessionID: String) -> SessionChatState {
        if let state = states[sessionID] { return state }
        let state = SessionChatState()
        states[sessionID] = state
        return state
    }

    private func indexOfUser(_ state: SessionChatState, clientMessageID: String?, submissionID: String?) -> Int? {
        state.messages.firstIndex { message in
            guard message.role == .user else { return false }
            if let clientMessageID, !clientMessageID.isEmpty, message.clientMessageID == clientMessageID { return true }
            if let submissionID, !submissionID.isEmpty, message.submissionID == submissionID { return true }
            return false
        }
    }

    private func findTool(state: SessionChatState, toolID: String?, name: String?) -> (message: Int, tool: Int)? {
        if let toolID, !toolID.isEmpty {
            for messageIndex in state.messages.indices.reversed() {
                if let toolIndex = state.messages[messageIndex].toolCalls.lastIndex(where: { $0.toolID == toolID }) {
                    return (messageIndex, toolIndex)
                }
            }
        }
        if let name, !name.isEmpty {
            for messageIndex in state.messages.indices.reversed() {
                if let toolIndex = state.messages[messageIndex].toolCalls.lastIndex(where: { $0.name == name && $0.phase == .running }) {
                    return (messageIndex, toolIndex)
                }
            }
        }
        return nil
    }

    private static func errorText(_ value: JSONValue?) -> String? {
        guard let value, !value.isNull else { return nil }
        if let text = value.stringValue, !text.isEmpty { return text }
        if let text = value["message"]?.stringValue, !text.isEmpty { return text }
        if let text = value["detail"]?.stringValue, !text.isEmpty { return text }
        return value.displayText.isEmpty ? nil : value.displayText
    }

    /// 实测 `tool.complete.result` 可能是字符串化 JSON；成功解析时存解析后的 JSONValue。
    private static func normalizeJSON(_ value: JSONValue?) -> JSONValue? {
        guard let value else { return nil }
        if let text = value.stringValue {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("{") || trimmed.hasPrefix("["), let parsed = JSONValue(jsonString: trimmed) {
                return parsed
            }
        }
        return value
    }

    private static func toolFailureMessage(_ event: GatewayEvent) -> String? {
        if event.type == "tool.failed" {
            return errorText(event.payload["error"]) ?? event.payload["message"]?.stringValue ?? "工具执行失败"
        }
        if event.payload["is_error"]?.boolValue == true || event.payload["isError"]?.boolValue == true {
            return errorText(event.payload["error"]) ?? event.payload["error_text"]?.stringValue ?? "工具执行失败"
        }
        if let status = event.payload["status"]?.stringValue?.lowercased(), status == "failed" || status == "error" {
            return errorText(event.payload["error"]) ?? "工具执行失败"
        }
        if let error = event.payload["error"], !error.isNull { return errorText(error) ?? "工具执行失败" }
        if let result = normalizeJSON(event.payload["result"]) {
            if result["is_error"]?.boolValue == true || result["isError"]?.boolValue == true {
                return errorText(result["error"]) ?? "工具执行失败"
            }
            if let error = result["error"], !error.isNull { return errorText(error) ?? "工具执行失败" }
        }
        return nil
    }
}
