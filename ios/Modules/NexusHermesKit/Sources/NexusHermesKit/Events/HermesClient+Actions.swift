import Foundation

public extension HermesClient {
    // MARK: - 连接/能力

    /// `runtime.describe`：实例身份、authority_epoch、capabilities、session_create 参数。
    func runtimeDescribe() async throws -> RuntimeDescribeResult {
        guard let gateway else { throw NexusHermesError.notConnected }
        let value = try await withInFlight {
            try await gateway.request(method: GatewayMethod.runtimeDescribe, params: RuntimeDescribeParams(), timeout: self.configuration.requestTimeout)
        }
        return try value.decoded(RuntimeDescribeResult.self)
    }

    // MARK: - Sessions（目录/创建/恢复/切换/transcript/mutate）

    /// session.list（live/stored、分页 cursor）；WS 不支持 -32601 时回退 REST `/api/sessions`。
    @discardableResult
    func refreshSessions(
        scope: String = "live",
        limit: Int = 200,
        includeHidden: Bool? = nil,
        query: String? = nil,
        cursor: String? = nil,
        append: Bool = false
    ) async throws -> SessionListPage {
        do {
            guard let gateway else { throw NexusHermesError.notConnected }
            let params = SessionListParams(
                scope: scope,
                limit: limit,
                includeHidden: includeHidden,
                query: query,
                cursor: cursor
            )
            let value = try await withInFlight {
                try await gateway.request(method: GatewayMethod.sessionList, params: params, timeout: self.configuration.requestTimeout)
            }
            let result = try value.decoded(SessionListResult.self)
            let page = SessionListPage(
                sessions: (result.sessions ?? []).map(SessionSummary.init(row:)),
                scope: result.scope ?? scope,
                nextCursor: result.nextCursor
            )
            await catalog.apply(page: page, append: append || cursor != nil)
            await publishStatus()
            return page
        } catch let error as NexusHermesError where Self.isMethodNotFound(error) {
            return try await refreshSessionsFromHTTP(scope: scope, limit: limit, query: query, append: append)
        }
    }

    /// REST 回退：`GET /api/sessions`。
    @discardableResult
    func refreshSessionsFromHTTP(scope: String = "stored", limit: Int = 60, query: String? = nil, append: Bool = false) async throws -> SessionListPage {
        var queryItems: [String: String] = ["limit": String(limit)]
        if let query, !query.isEmpty { queryItems["q"] = query }
        let value = try await withInFlight {
            try await self.httpClient.jsonValue(path: "api/sessions", query: queryItems, timeout: self.configuration.requestTimeout)
        }
        let rows = Self.parseSessionRows(from: value)
        let page = SessionListPage(sessions: rows, scope: scope, nextCursor: nil)
        await catalog.apply(page: page, append: append)
        await publishStatus()
        return page
    }

    /// 会话搜索：`GET /api/sessions/search?q=`（服务端全文检索）。
    func searchSessions(query: String, profile: String? = nil) async throws -> [SessionSummary] {
        var queryItems: [String: String] = ["q": query]
        if let profile, !profile.isEmpty { queryItems["profile"] = profile }
        let value = try await withInFlight {
            try await self.httpClient.jsonValue(path: "api/sessions/search", query: queryItems, timeout: self.configuration.requestTimeout)
        }
        return Self.parseSessionRows(from: value)
    }

    static func parseSessionRows(from value: JSONValue) -> [SessionSummary] {
        let rawRows: [JSONValue]
        if let rows = value["sessions"]?.arrayValue {
            rawRows = rows
        } else if let rows = value["data"]?.arrayValue {
            rawRows = rows
        } else if let rows = value.arrayValue {
            rawRows = rows
        } else {
            rawRows = []
        }
        return rawRows.compactMap { raw in
            if let row = try? raw.decoded(SessionListRow.self), (row.sessionID ?? row.id) != nil {
                return SessionSummary(row: row)
            }
            // 兼容 REST session 摘要字段（id/title/updated_at/...）。
            guard let id = raw["session_id"]?.stringValue ?? raw["id"]?.stringValue else { return nil }
            let title = raw["title"]?.stringValue ?? raw["session_title"]?.stringValue ?? "未命名会话"
            return SessionSummary(
                id: id,
                storedSessionID: raw["stored_session_id"]?.stringValue ?? id,
                title: title,
                source: raw["source"]?.stringValue,
                model: raw["model"]?.stringValue,
                createdAt: raw["created_at"]?.doubleValue.map { Date(timeIntervalSince1970: $0 > 1_000_000_000_000 ? $0 / 1000 : $0) },
                updatedAt: raw["updated_at"]?.doubleValue.map { Date(timeIntervalSince1970: $0 > 1_000_000_000_000 ? $0 / 1000 : $0) },
                lastActiveAt: raw["last_active"]?.doubleValue.map { Date(timeIntervalSince1970: $0 > 1_000_000_000_000 ? $0 / 1000 : $0) },
                messageCount: raw["message_count"]?.intValue,
                running: raw["running"]?.boolValue ?? false,
                archived: raw["archived"]?.boolValue ?? false,
                pinned: raw["pinned"]?.boolValue ?? false,
                preview: raw["preview"]?.stringValue,
                cwd: raw["cwd"]?.stringValue,
                workspace: raw["workspace"]?.stringValue
            )
        }
    }

    /// session.create：request_id 幂等；重复调用同一 requestID 返回已创建会话而不重复发送。
    @discardableResult
    func createSession(
        title: String? = nil,
        cwd: String? = nil,
        model: String? = nil,
        provider: String? = nil,
        requestID: String? = nil,
        profile: String? = nil
    ) async throws -> SessionSummary {
        let rid = requestID ?? "create-\(UUID().uuidString)"
        if let existing = pendingCreates[rid] { return existing }
        guard let gateway else { throw NexusHermesError.notConnected }
        let params = SessionCreateParams(
            requestID: rid,
            source: "gui", // canonical 当前接受 gui；mobile source 待服务端确认
            cwd: cwd,
            model: model,
            provider: provider,
            title: title,
            client: configuration.clientIdentity,
            profile: profile
        )
        let value = try await withInFlight {
            try await gateway.request(method: GatewayMethod.sessionCreate, params: params, timeout: self.configuration.requestTimeout)
        }
        let snapshot = try value.decoded(SessionSnapshot.self)
        guard let sessionID = snapshot.sessionID, !sessionID.isEmpty else {
            throw NexusHermesError.protocolViolation("session.create 未返回 session_id")
        }
        let summary = SessionSummary(sessionID: sessionID, snapshot: snapshot, fallbackTitle: title)
        pendingCreates[rid] = summary
        await catalog.upsert(summary)
        await catalog.apply(page: SessionListPage(sessions: [summary], scope: "live", nextCursor: nil), append: true)
        await sessionStore.apply(snapshot: snapshot, sessionID: sessionID, identity: configuration.clientIdentity)
        await sessionStore.markAttached(sessionID, attached: true)
        await sessionStore.setActive(sessionID)
        if let messages = snapshot.messages, !messages.isEmpty {
            await messageStore.mergeSnapshotMessages(messages, sessionID: sessionID)
        }
        if let open = snapshot.openRequests, !open.isEmpty {
            await restoreOpenRequests(open, sessionID: sessionID)
        }
        await publishStatus()
        return summary
    }

    /// session.resume：合并 messages/open_requests/pending prompts；单会话状态隔离。
    @discardableResult
    func resumeSession(sessionID: String, omitMessages: Bool? = nil) async throws -> SessionSnapshot {
        guard let gateway else { throw NexusHermesError.notConnected }
        let params = SessionResumeParams(sessionID: sessionID, omitMessages: omitMessages)
        let value = try await withInFlight {
            try await gateway.request(method: GatewayMethod.sessionResume, params: params, timeout: self.configuration.requestTimeout)
        }
        let snapshot = try value.decoded(SessionSnapshot.self)
        await applyResumeSnapshot(snapshot, sessionID: sessionID, rawValue: value)
        return snapshot
    }

    private func applyResumeSnapshot(_ snapshot: SessionSnapshot, sessionID: String, rawValue: JSONValue?) async {
        await sessionStore.apply(snapshot: snapshot, sessionID: sessionID, identity: configuration.clientIdentity)
        await sessionStore.markAttached(sessionID, attached: true)
        await eventGate.setReplayEpoch(sessionID: sessionID, replayEpoch: snapshot.replayEpoch)
        if let messages = snapshot.messages, !(snapshot.messageCount == 0 && messages.isEmpty) {
            await messageStore.mergeSnapshotMessages(messages, sessionID: sessionID)
        }
        if let last = snapshot.lastSequence, last > 0 {
            await eventGate.advance(sessionID: sessionID, to: last)
        }
        if let open = snapshot.openRequests {
            await interactionStore.restoreOpenRequests(open, sessionID: sessionID)
            await sessionStore.recordOpenRequests(open, sessionID: sessionID)
        }
        if let prompts = snapshot.prompts {
            for prompt in prompts {
                await restoreSnapshotPrompt(prompt, sessionID: sessionID, snapshot: snapshot)
            }
        }
        // 实测 session.resume 没有 inflight 字段；用 running/pending 重建 turn 状态。
        if await messageStore.turnState(for: sessionID) == .idle {
            let pendingStates = (snapshot.pending ?? []).compactMap { $0["status"]?.stringValue?.lowercased() }
            if pendingStates.contains("started") || snapshot.running == true {
                await messageStore.setTurnState(.admitted, for: sessionID)
            } else if pendingStates.contains("queued") {
                await messageStore.setTurnState(.queued, for: sessionID)
            }
        }
        let existingSummary = await catalog.session(id: sessionID)
        let resolvedTitle = snapshot.info?["title"]?.stringValue ?? existingSummary?.title ?? "新会话"
        var updated = existingSummary ?? SessionSummary(sessionID: sessionID, snapshot: snapshot, fallbackTitle: resolvedTitle)
        updated.running = snapshot.running ?? updated.running
        updated.storedSessionID = snapshot.storedSessionID ?? updated.storedSessionID
        updated.title = resolvedTitle
        if let model = snapshot.info?["model"]?.stringValue { updated.model = model }
        await catalog.upsert(updated, moveToFront: false)
        _ = rawValue
        await publishStatus()
    }

    private func restoreSnapshotPrompt(_ prompt: JSONValue, sessionID: String, snapshot: SessionSnapshot) async {
        let id = prompt["prompt_id"]?.stringValue ?? prompt["request_id"]?.stringValue ?? prompt["id"]?.stringValue
        guard let id, !id.isEmpty else { return }
        let generation = prompt["execution_generation"]?.intValue ?? snapshot.executionGeneration
        if prompt["questions"] != nil || prompt["question"] != nil {
            _ = await interactionStore.parkClarify(
                params: prompt,
                sessionID: sessionID,
                source: .canonicalPrompt(promptID: id, executionGeneration: generation),
                isReplayed: true
            )
        } else {
            _ = await interactionStore.parkApproval(
                params: prompt,
                sessionID: sessionID,
                source: .canonicalPrompt(promptID: id, executionGeneration: generation),
                isReplayed: true
            )
        }
    }

    func detachSession(sessionID: String) async throws {
        guard let gateway else { throw NexusHermesError.notConnected }
        _ = try await withInFlight {
            try await gateway.request(method: GatewayMethod.sessionDetach, params: SessionDetachParams(sessionID: sessionID), timeout: self.configuration.requestTimeout)
        }
        await sessionStore.markAttached(sessionID, attached: false)
        await publishStatus()
    }

    /// 切换 active 会话：只改 active；不中断/清空其他会话的流与状态。若未 attach 则先 resume。
    @discardableResult
    func switchSession(_ sessionID: String) async throws -> SessionSnapshot? {
        await sessionStore.setActive(sessionID)
        await publishStatus()
        if await sessionStore.isAttached(sessionID) {
            return nil
        }
        return try await resumeSession(sessionID: sessionID)
    }

    /// session.transcript 分页；默认光标为空时替换历史，否则合并/前置。
    @discardableResult
    func loadTranscript(
        sessionID: String,
        cursor: String? = nil,
        limit: Int? = nil,
        order: String? = nil,
        replace: Bool? = nil
    ) async throws -> TranscriptPage {
        guard let gateway else { throw NexusHermesError.notConnected }
        let params = SessionTranscriptParams(sessionID: sessionID, cursor: cursor, limit: limit, order: order)
        let value = try await withInFlight {
            try await gateway.request(method: GatewayMethod.sessionTranscript, params: params, timeout: self.configuration.requestTimeout)
        }
        let parsed = TranscriptMessageParser.messages(from: value, sessionID: sessionID)
        let nextCursor = value["next_cursor"]?.stringValue ?? value["cursor"]?.stringValue
        let hasMore = value["has_more"]?.boolValue ?? (nextCursor != nil)
        let shouldReplace = replace ?? (cursor == nil)
        if shouldReplace {
            await messageStore.mergeHistory(parsed, sessionID: sessionID, replace: true)
        } else {
            await messageStore.mergeTranscriptMessages(parsed, sessionID: sessionID, prepend: order == "asc")
        }
        await publishStatus()
        return TranscriptPage(messages: parsed, nextCursor: nextCursor, hasMore: hasMore, raw: value)
    }

    /// session.mutate（rename/archive/delete/model/reasoning 等）；带 request_id + expected_revision + expected_generation 栅栏。
    @discardableResult
    func mutateSession(
        sessionID: String,
        operation: String,
        payload: JSONValue = .object([:]),
        expectedRevision: Int? = nil,
        expectedGeneration: Int? = nil,
        requestID: String? = nil
    ) async throws -> SessionMutateResult {
        guard let gateway else { throw NexusHermesError.notConnected }
        let runtime = await sessionStore.runtime(sessionID)
        guard let revision = expectedRevision ?? runtime?.revision else {
            throw NexusHermesError.conflict("会话 revision 未知，请先 resume 获取最新 revision")
        }
        let generation = expectedGeneration ?? runtime?.executionGeneration
        let params = SessionMutateParams(
            sessionID: sessionID,
            requestID: requestID ?? "mutate-\(UUID().uuidString)",
            expectedRevision: revision,
            expectedGeneration: generation,
            operation: operation,
            payload: payload
        )
        let value = try await withInFlight {
            try await gateway.request(method: GatewayMethod.sessionMutate, params: params, timeout: self.configuration.requestTimeout)
        }
        let result = try value.decoded(SessionMutateResult.self)
        await sessionStore.setRevision(sessionID: sessionID, revision: result.revision, generation: nil, title: result.title)
        if operation == "delete" {
            await catalog.remove(id: sessionID)
            await sessionStore.remove(sessionID)
        } else if operation == "archive" {
            await catalog.setArchived(id: sessionID, archived: payload["archived"]?.boolValue ?? true)
        }
        await publishStatus()
        return result
    }

    @discardableResult
    func renameSession(sessionID: String, title: String) async throws -> SessionMutateResult {
        let result = try await mutateSession(sessionID: sessionID, operation: "rename", payload: .object(["title": .string(title)]))
        await catalog.rename(id: sessionID, title: title)
        await sessionStore.setRevision(sessionID: sessionID, revision: result.revision, title: title)
        return result
    }

    @discardableResult
    func archiveSession(sessionID: String, archived: Bool = true) async throws -> SessionMutateResult {
        try await mutateSession(sessionID: sessionID, operation: "archive", payload: .object(["archived": .bool(archived)]))
    }

    func deleteSession(sessionID: String) async throws {
        _ = try await mutateSession(sessionID: sessionID, operation: "delete")
    }

    @discardableResult
    func setSessionModel(sessionID: String, model: String, provider: String? = nil, reasoning: String? = nil) async throws -> SessionMutateResult {
        var payload: [String: JSONValue] = ["model": .string(model)]
        if let provider { payload["provider"] = .string(provider) }
        if let reasoning { payload["reasoning"] = .string(reasoning) }
        return try await mutateSession(sessionID: sessionID, operation: "model", payload: .object(payload))
    }

    @discardableResult
    func setSessionReasoning(sessionID: String, effort: String) async throws -> SessionMutateResult {
        try await mutateSession(sessionID: sessionID, operation: "reasoning", payload: .object(["effort": .string(effort)]))
    }

    // MARK: - Messages / Turn

    func send(
        sessionID: String,
        text: String,
        clientMessageID: String? = nil,
        submissionID: String? = nil,
        attachments: [JSONValue] = [],
        queued: Bool? = nil,
        interruptAdmissionID: String? = nil
    ) async throws -> ChatMessage {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty else {
            throw NexusHermesError.protocolViolation("消息不能为空")
        }
        guard let gateway else { throw NexusHermesError.notConnected }
        let clientID = clientMessageID ?? "client-\(UUID().uuidString)"
        let submission = submissionID ?? "sub-\(UUID().uuidString)"

        if let existing = await messageStore.messages(for: sessionID).first(where: { message in
            message.role == .user && (message.clientMessageID == clientID || message.submissionID == submission)
        }), existing.status == .sent || existing.status == .completed || existing.status == .streaming {
            return existing
        }
        let optimistic = await messageStore.appendOptimisticUser(
            sessionID: sessionID,
            text: trimmed,
            clientMessageID: clientID,
            submissionID: submission,
            attachments: attachments
        )
        await messageStore.setTurnState(.submitting, for: sessionID)
        await publishStatus()

        let canonicalAttachments: [CanonicalAttachment]? = attachments.isEmpty ? nil : attachments.compactMap { item in
            guard let path = item["path"]?.stringValue, !path.isEmpty else { return nil }
            return CanonicalAttachment(path: path, mime: item["mime"]?.stringValue ?? "application/octet-stream")
        }
        let params = PromptSubmitParams(
            sessionID: sessionID,
            text: trimmed,
            submissionID: submission,
            queued: queued,
            interruptAdmissionID: interruptAdmissionID,
            attachments: canonicalAttachments
        )
        do {
            let value = try await withInFlight {
                try await gateway.request(method: GatewayMethod.promptSubmit, params: params, timeout: self.configuration.promptSubmitTimeout)
            }
            let admission = try? value.decoded(AdmissionStatus.self)
            let userRowID = value["user_row_id"]?.stringValue
                ?? value["ref"]?["user_row_id"]?.stringValue
                ?? value["ref"]?["row_id"]?.stringValue
            await messageStore.markSubmissionAcknowledged(
                sessionID: sessionID,
                clientMessageID: clientID,
                submissionID: submission,
                admissionID: admission?.admissionID,
                serverMessageID: userRowID
            )
            if let generation = admission?.executionGeneration ?? value["execution_generation"]?.intValue {
                await sessionStore.setRevision(
                    sessionID: sessionID,
                    revision: value["revision"]?.intValue,
                    generation: generation
                )
            }
            if (admission?.status ?? value["status"]?.stringValue)?.lowercased() == "queued" {
                await messageStore.setTurnState(.queued, for: sessionID)
            } else {
                await messageStore.setTurnState(.admitted, for: sessionID)
            }
            await publishStatus()
            return await messageStore.messages(for: sessionID).first(where: { $0.id == optimistic.id }) ?? optimistic
        } catch {
            let mapped = mapError(error)
            await messageStore.markSubmissionFailed(sessionID: sessionID, clientMessageID: clientID, submissionID: submission, error: mapped.errorDescription ?? "发送失败")
            await messageStore.setTurnState(.failed(mapped.errorDescription ?? "发送失败"), for: sessionID)
            await publishStatus()
            throw mapped
        }
    }

    /// 复用同一 clientMessageID/submissionID 重试失败的发送（幂等）。
    @discardableResult
    func retrySubmit(sessionID: String, clientMessageID: String) async throws -> ChatMessage {
        guard let message = await messageStore.messages(for: sessionID).first(where: { $0.clientMessageID == clientMessageID }) else {
            throw NexusHermesError.notFound("找不到待重试消息")
        }
        return try await send(
            sessionID: sessionID,
            text: message.text,
            clientMessageID: message.clientMessageID,
            submissionID: message.submissionID,
            attachments: message.attachments
        )
    }

    /// Stop 只停当前 turn（不取消后台任务/子 agent）；失败回滚 turn 状态。
    func stop(sessionID: String, holdQueue: Bool? = nil) async throws {
        guard let gateway else { throw NexusHermesError.notConnected }
        let previous = await messageStore.turnState(for: sessionID)
        guard previous.isRunning || previous == .stopping else {
            return
        }
        await messageStore.setTurnState(.stopping, for: sessionID)
        await publishStatus()
        guard let generation = await sessionStore.runtime(sessionID)?.executionGeneration else {
            await messageStore.setTurnState(previous, for: sessionID)
            await publishStatus()
            throw NexusHermesError.conflict("缺少 execution_generation，请先 resume 会话")
        }
        let params = SessionInterruptParams(sessionID: sessionID, executionGeneration: generation, holdQueue: holdQueue)
        do {
            let value = try await withInFlight {
                try await gateway.request(method: GatewayMethod.sessionInterrupt, params: params, timeout: self.configuration.requestTimeout)
            }
            let handle = try? value.decoded(SessionHandleResult.self)
            if let gen = handle?.executionGeneration {
                await sessionStore.setRevision(sessionID: sessionID, revision: handle?.revision, generation: gen)
            }
            // 停止最终由 message.complete(status=cancelled/interrupted) 或 error 事件落定；期间保持 stopping。
            await publishStatus()
        } catch {
            let mapped = mapError(error)
            await messageStore.setTurnState(previous, for: sessionID)
            await publishStatus()
            throw mapped
        }
    }

    @discardableResult
    func steer(sessionID: String, text: String, attachments: [CanonicalAttachment]? = nil) async throws -> CorrectionAck {
        guard let gateway else { throw NexusHermesError.notConnected }
        let previous = await messageStore.turnState(for: sessionID)
        guard let generation = await sessionStore.runtime(sessionID)?.executionGeneration else {
            throw NexusHermesError.conflict("缺少 execution_generation，请先 resume 会话")
        }
        let params = SessionSteerParams(sessionID: sessionID, executionGeneration: generation, text: text, attachments: attachments)
        do {
            let value = try await withInFlight {
                try await gateway.request(method: GatewayMethod.sessionSteer, params: params, timeout: self.configuration.requestTimeout)
            }
            let ack = try value.decoded(CorrectionAck.self)
            await applyCorrectionAck(ack, sessionID: sessionID, previous: previous)
            return ack
        } catch {
            await messageStore.setTurnState(previous, for: sessionID)
            await publishStatus()
            throw mapError(error)
        }
    }

    @discardableResult
    func redirect(sessionID: String, text: String) async throws -> CorrectionAck {
        guard let gateway else { throw NexusHermesError.notConnected }
        let previous = await messageStore.turnState(for: sessionID)
        guard let generation = await sessionStore.runtime(sessionID)?.executionGeneration else {
            throw NexusHermesError.conflict("缺少 execution_generation，请先 resume 会话")
        }
        let params = SessionSteerParams(sessionID: sessionID, executionGeneration: generation, text: text)
        do {
            let value = try await withInFlight {
                try await gateway.request(method: GatewayMethod.sessionRedirect, params: params, timeout: self.configuration.requestTimeout)
            }
            let ack = try value.decoded(CorrectionAck.self)
            await applyCorrectionAck(ack, sessionID: sessionID, previous: previous)
            return ack
        } catch {
            await messageStore.setTurnState(previous, for: sessionID)
            await publishStatus()
            throw mapError(error)
        }
    }

    private func applyCorrectionAck(_ ack: CorrectionAck, sessionID: String, previous: TurnState) async {
        if let generation = ack.executionGeneration {
            await sessionStore.setRevision(sessionID: sessionID, revision: nil, generation: generation)
        }
        switch (ack.status ?? "").lowercased() {
        case "queued":
            await messageStore.setTurnState(.steerQueued, for: sessionID)
        case "redirected":
            await messageStore.setTurnState(.streaming, for: sessionID)
        case "rejected":
            await messageStore.setTurnState(previous, for: sessionID)
        default:
            break
        }
        await publishStatus()
    }

    @discardableResult
    func cancelQueued(sessionID: String, admissionID: String? = nil, inputID: String? = nil) async throws -> JSONValue {
        guard let gateway else { throw NexusHermesError.notConnected }
        let params = PromptCancelParams(sessionID: sessionID, admissionID: admissionID, inputID: inputID)
        let value = try await withInFlight {
            try await gateway.request(method: GatewayMethod.promptCancel, params: params, timeout: self.configuration.requestTimeout)
        }
        if await messageStore.turnState(for: sessionID) == .queued {
            await messageStore.setTurnState(.idle, for: sessionID)
        }
        await publishStatus()
        return value
    }

    @discardableResult
    func background(sessionID: String, text: String? = nil, question: String? = nil) async throws -> JSONValue {
        guard let gateway else { throw NexusHermesError.notConnected }
        let params = PromptBackgroundParams(sessionID: sessionID, text: text, question: question)
        let value = try await withInFlight {
            try await gateway.request(method: GatewayMethod.promptBackground, params: params, timeout: self.configuration.requestTimeout)
        }
        if let taskID = value["task_id"]?.stringValue ?? value["taskId"]?.stringValue {
            backgroundTaskIDs.insert(taskID)
        }
        await publishStatus()
        return value
    }

    // MARK: - 审批/追问

    /// 回答审批。canonical 走 `approval.respond`（prompt_id + execution_generation 栅栏，330s 客户端超时）；
    /// legacy 恢复等待中的 server request 或回 `open_requests` 的 id。超时只标记 timedOut，不自动回答。
    func answerApproval(
        id: String,
        choice: String,
        include: [Int]? = nil,
        reason: String? = nil,
        expectedGeneration: Int? = nil
    ) async throws {
        guard let existing = await interactionStore.interaction(id: id) else {
            throw NexusHermesError.conflict("审批/追问不存在或已被清理")
        }
        try await validateInteractionFence(existing, expectedGeneration: expectedGeneration)
        let item = try await interactionStore.beginAnswer(id: id)
        do {
            switch item.source {
            case .canonicalPrompt(let promptID, let generation):
                let params = ApprovalRespondParams(
                    sessionID: item.sessionID,
                    executionGeneration: generation,
                    promptID: promptID,
                    requestID: item.requestID,
                    choice: choice,
                    reason: reason,
                    include: include
                )
                guard let gateway else { throw NexusHermesError.notConnected }
                let value = try await withInFlight {
                    try await gateway.request(method: GatewayMethod.approvalRespond, params: params, timeout: self.configuration.approvalRespondTimeout)
                }
                let result = try? value.decoded(PromptResponseResult.self)
                if (result?.status ?? value["status"]?.stringValue)?.lowercased() == "already_resolved" {
                    await interactionStore.finishAnswer(id: id, state: .settledOther, error: "already_resolved")
                } else {
                    await interactionStore.finishAnswer(id: id, state: .answered)
                }
            case .legacyServerRequest:
                let result = Self.approvalResult(choice: choice, include: include, reason: reason)
                let resolved = await interactionStore.resolveLegacy(id: id, result: result)
                if !resolved {
                    await interactionStore.finishAnswer(id: id, state: .answered)
                }
            case .replayedOpenRequest(let rpcID):
                guard let gateway else { throw NexusHermesError.notConnected }
                await gateway.respond(to: rpcID, result: Self.approvalResult(choice: choice, include: include, reason: reason))
                await interactionStore.finishAnswer(id: id, state: .answered)
            }
            await publishStatus()
        } catch let error as NexusHermesError {
            if error == .timeout {
                // 超时：标记 timedOut，不自动回答、不重试。
                await interactionStore.finishAnswer(id: id, state: .timedOut, error: "timeout")
            } else if error.isCancelled {
                await interactionStore.failAnswer(id: id, error: error.errorDescription)
            } else if case .conflict = error {
                await interactionStore.finishAnswer(id: id, state: .settledOther, error: error.errorDescription)
            } else {
                await interactionStore.failAnswer(id: id, error: error.errorDescription)
            }
            await publishStatus()
            throw error
        }
    }

    /// 回答追问。canonical 走 `clarify.respond`（prompt_id + execution_generation 栅栏）；
    /// legacy 回 `{answers:{qid:...}}` 或空对象表示跳过。
    func answerClarify(
        id: String,
        answers: [String: JSONValue]? = nil,
        answer: String? = nil,
        outcome: String? = nil,
        expectedGeneration: Int? = nil
    ) async throws {
        guard let existing = await interactionStore.interaction(id: id) else {
            throw NexusHermesError.conflict("审批/追问不存在或已被清理")
        }
        try await validateInteractionFence(existing, expectedGeneration: expectedGeneration)
        let item = try await interactionStore.beginAnswer(id: id)
        do {
            switch item.source {
            case .canonicalPrompt(let promptID, let generation):
                let params = ClarifyRespondParams(
                    sessionID: item.sessionID,
                    executionGeneration: generation,
                    promptID: promptID,
                    answer: answer ?? (answers == nil ? "" : nil),
                    answers: answers,
                    outcome: outcome
                )
                guard let gateway else { throw NexusHermesError.notConnected }
                let value = try await withInFlight {
                    try await gateway.request(method: GatewayMethod.clarifyRespond, params: params, timeout: self.configuration.requestTimeout)
                }
                let result = try? value.decoded(PromptResponseResult.self)
                if (result?.status ?? value["status"]?.stringValue)?.lowercased() == "already_resolved" {
                    await interactionStore.finishAnswer(id: id, state: .settledOther, error: "already_resolved")
                } else {
                    await interactionStore.finishAnswer(id: id, state: .answered)
                }
            case .legacyServerRequest:
                let result = Self.clarifyResult(item: item, answers: answers, answer: answer, outcome: outcome)
                let resolved = await interactionStore.resolveLegacy(id: id, result: result)
                if !resolved {
                    await interactionStore.finishAnswer(id: id, state: .answered)
                }
            case .replayedOpenRequest(let rpcID):
                guard let gateway else { throw NexusHermesError.notConnected }
                await gateway.respond(to: rpcID, result: Self.clarifyResult(item: item, answers: answers, answer: answer, outcome: outcome))
                await interactionStore.finishAnswer(id: id, state: .answered)
            }
            await publishStatus()
        } catch let error as NexusHermesError {
            if error == .timeout {
                await interactionStore.finishAnswer(id: id, state: .timedOut, error: "timeout")
            } else if case .conflict = error {
                await interactionStore.finishAnswer(id: id, state: .settledOther, error: error.errorDescription)
            } else {
                await interactionStore.failAnswer(id: id, error: error.errorDescription)
            }
            await publishStatus()
            throw error
        }
    }

    private func validateInteractionFence(_ item: PendingInteraction, expectedGeneration: Int?) async throws {
        if let expectedGeneration, let generation = item.executionGeneration, expectedGeneration != generation {
            throw NexusHermesError.conflict("审批/追问已过期（generation 不匹配）")
        }
        if let itemGeneration = item.executionGeneration, let sessionID = item.sessionID,
           let runtime = await sessionStore.runtime(sessionID),
           let runtimeGeneration = runtime.executionGeneration,
           runtimeGeneration != itemGeneration {
            throw NexusHermesError.conflict("审批/追问已过期（会话 generation 已变化）")
        }
    }

    func cancelInteraction(id: String, reason: String = "user_cancelled") async {
        await interactionStore.cancel(id: id, reason: reason)
        await publishStatus()
    }

    /// 到期挂起项标记为 timedOut（不自动回答）。由 App 定时器或测试调用。
    @discardableResult
    func expireInteractions(now reference: Date? = nil) async -> [PendingInteraction] {
        let expired = await interactionStore.expire(now: reference)
        if !expired.isEmpty { await publishStatus() }
        return expired
    }

    static func approvalResult(choice: String, include: [Int]?, reason: String?) -> JSONValue {
        var object: [String: JSONValue] = ["choice": .string(choice)]
        if let include { object["include"] = .array(include.map { .int($0) }) }
        if let reason, !reason.isEmpty { object["reason"] = .string(reason) }
        return .object(object)
    }

    static func clarifyResult(item: PendingInteraction, answers: [String: JSONValue]?, answer: String?, outcome: String?) -> JSONValue {
        var object: [String: JSONValue] = [:]
        if let answers {
            object["answers"] = .object(answers)
        } else if let answer {
            let qid = item.questions?.first?.qid ?? "answer"
            object["answers"] = .object([qid: .string(answer)])
        } else {
            object["answers"] = .object([:])
        }
        if let outcome, !outcome.isEmpty { object["outcome"] = .string(outcome) }
        return .object(object)
    }
}
