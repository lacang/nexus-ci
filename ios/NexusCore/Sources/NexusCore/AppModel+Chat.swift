import Foundation

extension AppModel {
    private func enc(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    // MARK: 引擎切换
    public func onChatAppear() async {
        if HermesLegacyGating.legacyLoadingEnabled {
            if providers.isEmpty { await fetchProviders() }
            await selectEngine(selectedEngine)
        } else if providers.isEmpty {
            // 新 Hermes 工作区负责 Gateway 连接/会话；这里只补必要数据，
            // 不再触发旧 /api/agents/hermes/sessions 加载。
            await fetchProviders()
        }
    }

    public func selectEngine(_ engine: ChatEngine) async {
        // DSH 已从对话引擎枚举移除：这里只处理 Hermes / 模型 API / Codex，绝不回落 Hermes。
        selectedEngine = engine
        UserDefaults.standard.set(engine.storageKey, forKey: "nexus.selectedEngine")
        chatError = nil
        providerError = nil
        switch engine {
        case .provider(let id):
            await loadProviderSessions(id)
        case .hermes:
            if HermesLegacyGating.legacyLoadingEnabled {
                await loadSessions("hermes")
            }
        case .codex:
            await refreshCodex()
        }
        chatLoadedEngines.insert(engine)
    }

    // MARK: 通用 SSE 流
    func streamSSE(path: String, body: Data?, onEvent: (StreamEvent) -> Void) async throws {
        let req = client.makeRequest(path, method: "POST", body: body, timeout: 3600)
        let (bytes, resp) = try await APIClient.streamSession.bytes(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            let data = try await bytes.reduce(into: Data()) { $0.append($1) }
            throw APIError.http(http.statusCode, APIClient.errorMessage(data, status: http.statusCode))
        }
        let decoder = SSEStreamWorker()
        for try await line in bytes.lines {
            if Task.isCancelled { break }
            if let ev = await decoder.decode(line) {
                onEvent(ev)
            }
        }
    }

    // MARK: 旧版智能体会话（Hermes / DSH；DSH 原生会话走 DSH Tab 的「旧版通道」）
    public func loadSessions(_ agent: String) async {
        guard agent == "hermes" || agent == "dsh" else { return }
        if agent == "hermes" && !HermesLegacyGating.legacyLoadingEnabled { return }
        // Cache first (TTL 45s): fresh entry skips the request entirely; stale entry is
        // rendered immediately and revalidated in the background (stale-while-revalidate).
        if let cached = sessionCache.lookup(agent) {
            chatSessions[agent] = cached.value
            if cached.isFresh {
                if currentSessionId[agent] == nil || !cached.value.contains(where: { $0.id == currentSessionId[agent] }) {
                    let pick = cached.value.first(where: { !sessionArchived(agent, $0) }) ?? cached.value.first
                    currentSessionId[agent] = pick?.id
                }
                if let sid = currentSessionId[agent], (messages[agent] ?? []).isEmpty {
                    await loadMessages(agent, sid: sid)
                }
                return
            }
        }
        do {
            let r: SessionsResponse = try await client.decode(SessionsResponse.self, path: "api/agents/\(agent)/sessions")
            let list = r.sessions ?? []
            await loadOverlay(agent)
            chatSessions[agent] = list
            sessionCache.store(list, for: agent)
            if currentSessionId[agent] == nil || !list.contains(where: { $0.id == currentSessionId[agent] }) {
                let pick = list.first(where: { !sessionArchived(agent, $0) }) ?? list.first
                currentSessionId[agent] = pick?.id
            }
            if let sid = currentSessionId[agent] {
                await loadMessages(agent, sid: sid)
            } else {
                messages[agent] = []
            }
            chatError = nil
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            else if chatSessions[agent] == nil { chatError = ErrorPresenter.humanMessage(e) }
        } catch {
            if chatSessions[agent] == nil {
                chatError = CoreL10n.string("会话列表读取失败，请检查网络后重试。")
            }
        }
    }

    public func loadMessages(_ agent: String, sid: String) async {
        if agent == "hermes" && !HermesLegacyGating.legacyLoadingEnabled { return }
        do {
            let r: MessagesResponse = try await client.decode(MessagesResponse.self, path: "api/agents/\(agent)/sessions/\(enc(sid))/messages")
            messages[agent] = (r.messages ?? []).compactMap { row in
                guard let role = row.role else { return nil }
                let text = row.text ?? ""
                if text.isEmpty && role != "user" { return nil }
                return ChatMessage(role: role, text: text, ts: row.ts ?? 0)
            }
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            else { chatError = ErrorPresenter.humanMessage(e) }
        } catch {
            chatError = CoreL10n.string("消息读取失败，请检查网络后重试。")
        }
    }

    public func loadOverlay(_ agent: String) async {
        do {
            let r: SessionOverlayListResponse = try await client.decode(SessionOverlayListResponse.self, path: "api/sessions/overlay?agent=\(agent)")
            for item in (r.items ?? []) {
                if let sid = item.session_id { sessionOverlay["\(agent):\(sid)"] = item }
            }
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
        } catch {
            // Overlay is cosmetic; keep the previous titles rather than clearing the list.
        }
    }

    public func sessionTitle(_ agent: String, _ s: SessionItem) -> String {
        if let o = sessionOverlay["\(agent):\(s.id)"], let t = o.title, !t.isEmpty { return t }
        let t = (s.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? CoreL10n.string("未命名会话") : t
    }

    public func sessionArchived(_ agent: String, _ s: SessionItem) -> Bool {
        if let o = sessionOverlay["\(agent):\(s.id)"], o.archived_set == true { return o.archived == true }
        return s.archived == true
    }

    public func visibleSessions(_ agent: String, search: String = "") -> [SessionItem] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = (chatSessions[agent] ?? []).filter { s in
            if !showArchivedSessions && sessionArchived(agent, s) { return false }
            if q.isEmpty { return true }
            return sessionTitle(agent, s).lowercased().contains(q) || (s.preview ?? "").lowercased().contains(q)
        }
        return filtered.sorted { a, b in
            if sessionSort == "title" { return sessionTitle(agent, a).localizedCaseInsensitiveCompare(sessionTitle(agent, b)) == .orderedAscending }
            if sessionSort == "created" { return (a.created_at ?? 0) > (b.created_at ?? 0) }
            return (a.updated_at ?? 0) > (b.updated_at ?? 0)
        }
    }

    @discardableResult
    public func renameSession(_ agent: String, _ sid: String, title: String) async -> String? {
        await updateOverlay(agent, sid, title: title, archived: nil)
    }
    @discardableResult
    public func archiveSession(_ agent: String, _ sid: String) async -> String? {
        await updateOverlay(agent, sid, title: nil, archived: true)
    }
    @discardableResult
    public func unarchiveSession(_ agent: String, _ sid: String) async -> String? {
        await updateOverlay(agent, sid, title: nil, archived: false)
    }

    private func updateOverlay(_ agent: String, _ sid: String, title: String?, archived: Bool?) async -> String? {
        var payload: [String: Any] = [:]
        if let title { payload["title"] = title }
        if let archived { payload["archived"] = archived }
        guard !payload.isEmpty else { return nil }
        do {
            let r: SessionOverlayUpdateResponse = try await decode(SessionOverlayUpdateResponse.self, path: "api/agents/\(agent)/sessions/\(enc(sid))/overlay", method: "PATCH", payload: payload)
            if let o = r.overlay, let oid = o.session_id { sessionOverlay["\(agent):\(oid)"] = o }
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: 附件（Hermes / DSH 会话托管）
    public func attachmentsKey(_ agent: String, _ sid: String) -> String { "\(agent):\(sid)" }

    public func loadAttachments(_ agent: String, _ sid: String) async {
        do {
            let r: AttachmentListResponse = try await client.decode(AttachmentListResponse.self, path: "api/agents/\(agent)/sessions/\(enc(sid))/attachments")
            attachments[attachmentsKey(agent, sid)] = r.items ?? []
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
        } catch {
            chatError = CoreL10n.string("附件列表读取失败，请检查网络后重试。")
        }
    }

    public func attachmentPreview(agent: String, sid: String, id: String) async throws -> AttachmentPreview {
        try await client.decode(AttachmentPreview.self, path: "api/agents/\(agent)/sessions/\(enc(sid))/attachments/\(enc(id))/preview")
    }

    public func attachmentData(agent: String, sid: String, id: String, inline: Bool = false) async throws -> Data {
        let suffix = inline ? "?inline=1" : ""
        let (data, _) = try await client.raw("api/agents/\(agent)/sessions/\(enc(sid))/attachments/\(enc(id))/download\(suffix)")
        return data
    }

    public func deleteAttachment(agent: String, sid: String, id: String) async -> String? {
        do {
            _ = try await client.raw("api/agents/\(agent)/sessions/\(enc(sid))/attachments/\(enc(id))", method: "DELETE")
                return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func selectSession(_ agent: String, _ sid: String) async {
        currentSessionId[agent] = sid
        await loadMessages(agent, sid: sid)
        if agent == "dsh" { await refreshDshSessionExtras(sid) }
    }

    public func newSession(_ agent: String, cwd: String? = nil) async -> String? {
        await createAgentSession(agent: agent, title: CoreL10n.string("新会话"), cwd: cwd)
    }

    public func newDshSession(title: String, cwd: String?) async -> String? {
        await createAgentSession(agent: "dsh", title: title.isEmpty ? CoreL10n.string("新会话") : title, cwd: cwd)
    }

    private func createAgentSession(agent: String, title: String, cwd: String?) async -> String? {
        var payload: [String: Any] = ["title": title]
        if let cwd, !cwd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { payload["cwd"] = cwd }
        do {
            let r: CreateSessionResponse = try await decode(CreateSessionResponse.self, path: "api/agents/\(agent)/sessions", method: "POST", payload: payload)
            if let s = r.session {
                var list = chatSessions[agent] ?? []
                list.insert(s, at: 0)
                chatSessions[agent] = list
                sessionCache.store(list, for: agent)
                currentSessionId[agent] = s.id
                messages[agent] = []
                chatError = nil
                return s.id
            }
            chatError = CoreL10n.string("服务端未返回会话")
            return nil
        } catch {
            chatError = ErrorPresenter.humanMessage(error)
            return nil
        }
    }

    public func draft(for agent: String) -> String { drafts[agent] ?? "" }
    public func setDraft(_ text: String, for agent: String) {
        drafts[agent] = text
        UserDefaults.standard.set(text, forKey: "nexus.draft.\(agent)")
    }

    @discardableResult
    public func send(_ agent: String, text: String, images: [Data] = [], files: [PendingAttachment] = []) async -> Bool {
        if agent == "hermes" && !HermesLegacyGating.legacyLoadingEnabled { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !images.isEmpty || !files.isEmpty else { return false }
        guard streaming[agent] != true else { return false }
        if currentSessionId[agent] == nil || currentSessionId[agent]?.isEmpty == true {
            _ = await newSession(agent)
        }
        guard let sid = currentSessionId[agent], !sid.isEmpty else { return false }
        chatError = nil
        var uploaded: [AttachmentItem] = []
        for f in files {
            do {
                let item = try await client.uploadAttachment(agent: agent, sid: sid, name: f.name, mimeType: f.mimeType, data: f.data)
                uploaded.append(item)
            } catch {
                chatError = CoreL10n.format("附件上传失败：%@", String(describing: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription))
                return false
            }
        }
        let refs = uploaded.compactMap { $0.ref }.joined(separator: "\n")
        var sendText = trimmed
        if !refs.isEmpty { sendText = trimmed.isEmpty ? refs : trimmed + "\n\n" + refs }
        let localText = trimmed.isEmpty ? (files.isEmpty ? CoreL10n.string("［图片］") : CoreL10n.string("［附件］")) : trimmed
        messages[agent, default: []].append(ChatMessage(role: "user", text: localText, attachments: uploaded, localImages: images))
        setDraft("", for: agent)
        streaming[agent] = true
        pendingText[agent] = ""
        pendingStatus[agent] = CoreL10n.string("正在连接…")
        Haptics.impact()
        var payload: [String: Any] = ["text": sendText]
        if !images.isEmpty {
            payload["images"] = images.enumerated().map { idx, data in
                ["data": data.base64EncodedString(), "mediaType": "image/jpeg", "name": "image-\(idx + 1).jpg"]
            }
        }
        let body = jsonBody(payload)
        var finished = false
        var streamError: String?
        do {
            try await streamSSE(path: "api/agents/\(agent)/sessions/\(enc(sid))/message", body: body) { ev in
                switch ev.type {
                case "delta":
                    pendingText[agent, default: ""] += ev.text ?? ""
                case "status":
                    pendingStatus[agent] = ev.stage ?? ""
                case "tool":
                    let label = ev.phase == "started" ? CoreL10n.format("正在调用 %@", String(describing: ev.name ?? CoreL10n.string("工具"))) : CoreL10n.format("工具完成 · %@", String(describing: ev.name ?? ""))
                    pendingStatus[agent] = label
                case "deliverable":
                    if let d = nexusDeliverableFrom(ev.deliverable) {
                        dshDeliverables[sid, default: []].append(d)
                    }
                case "done":
                    finished = true
                    var final = pendingText[agent] ?? ""
                    if final.isEmpty { final = ev.text ?? ev.messageText ?? "" }
                    if final.isEmpty { final = CoreL10n.string("（本轮未产生文本）") }
                    messages[agent, default: []].append(ChatMessage(role: "assistant", text: final, model: ev.messageModel))
                    pendingText[agent] = ""; pendingStatus[agent] = ""
                    streaming[agent] = false
                case "error":
                    streamError = ev.messageText ?? ev.text ?? CoreL10n.string("运行失败")
                    pendingStatus[agent] = CoreL10n.format("错误：%@", String(describing: streamError ?? CoreL10n.string("运行失败")))
                default:
                    break
                }
            }
            if !finished && streaming[agent] == true {
                let partial = pendingText[agent] ?? ""
                if let err = streamError {
                    messages[agent, default: []].append(ChatMessage(role: "assistant", text: "⚠️ \(err)"))
                    chatError = err
                } else if !partial.isEmpty {
                    messages[agent, default: []].append(ChatMessage(role: "assistant", text: partial, interrupted: true))
                } else if let st = pendingStatus[agent], !st.isEmpty {
                    messages[agent, default: []].append(ChatMessage(role: "assistant", text: "⚠️ \(st)"))
                } else {
                    messages[agent, default: []].append(ChatMessage(role: "assistant", text: CoreL10n.string("（连接已结束，未收到回复）")))
                }
            }
        } catch {
            if streaming[agent] == true {
                let partial = pendingText[agent] ?? ""
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                if !partial.isEmpty {
                    messages[agent, default: []].append(ChatMessage(role: "assistant", text: partial, interrupted: true))
                }
                messages[agent, default: []].append(ChatMessage(role: "assistant", text: "⚠️ \(msg)"))
                chatError = msg
            }
            if let e = error as? APIError, e.statusCode == 401 { handleUnauthorized() }
        }
        pendingText[agent] = ""; pendingStatus[agent] = ""
        streaming[agent] = false
        Haptics.success()
        // Session list/catalog is refreshed by the event stream; avoid a redundant
        // blocking GET after every send on the legacy chain.
        return finished && streamError == nil && chatError == nil
    }

    public func stop(_ agent: String) async {
        guard let sid = currentSessionId[agent], streaming[agent] == true else { return }
        pendingStatus[agent] = CoreL10n.string("正在请求停止…")
        _ = try? await client.raw("api/agents/\(agent)/sessions/\(enc(sid))/stop", method: "POST", body: Data("{}".utf8))
    }

    // MARK: DSH Server
    public func refreshDshServer() async {
        dshLoading = true
        defer { dshLoading = false }
        var errs: [String: String] = [:]
        do {
            let r: DshStatus = try await client.decode(DshStatus.self, path: "api/dsh-server/status")
            dshStatus = r
            if let e = r.error, !e.isEmpty { errs["status"] = e }
        } catch {
            if let e = error as? APIError, e.statusCode == 401 { handleUnauthorized() }
            errs["status"] = (error as? LocalizedError)?.errorDescription ?? CoreL10n.string("本机 DSH 状态读取失败")
        }
        do {
            let r: WorkspacesResponse = try await client.decode(WorkspacesResponse.self, path: "api/dsh-server/workspaces")
            dshWorkspaces = r.workspaces ?? []
        } catch {
            errs["workspaces"] = (error as? LocalizedError)?.errorDescription ?? CoreL10n.string("工作区读取失败")
        }
        do {
            let r: DshModelsResponse = try await client.decode(DshModelsResponse.self, path: "api/dsh-server/models")
            dshModels = r
        } catch {
            errs["models"] = (error as? LocalizedError)?.errorDescription ?? CoreL10n.string("模型目录读取失败")
        }
        do {
            let r: DshSchedulesResponse = try await client.decode(DshSchedulesResponse.self, path: "api/dsh-server/schedules")
            dshSchedules = r.items ?? []
        } catch {
            errs["schedules"] = (error as? LocalizedError)?.errorDescription ?? CoreL10n.string("定时任务读取失败")
        }
        dshErrors = errs
    }

    public func refreshDshSessionExtras(_ sid: String) async {
        guard !sid.isEmpty else { return }
        await loadDshSessionConfig(sid)
        await refreshDshUsage(sid)
    }

    public func loadDshSessionConfig(_ sid: String) async {
        do {
            let raw: JSONValue = try await client.decode(JSONValue.self, path: "api/dsh-server/sessions/\(enc(sid))/config")
            dshSessionConfigs[sid] = nexusExtractDshConfig(raw)
            dshErrors["config"] = nil
        } catch {
            if let e = error as? APIError, e.statusCode == 401 { handleUnauthorized() }
            dshErrors["config"] = (error as? LocalizedError)?.errorDescription ?? CoreL10n.string("会话模型配置读取失败")
        }
    }

    public func setDshSessionConfig(sid: String, provider: String, model: String, reasoningEffort: String? = nil) async -> String? {
        var payload: [String: Any] = ["provider": provider, "model": model]
        if let reasoningEffort, !reasoningEffort.isEmpty { payload["reasoning_effort"] = reasoningEffort }
        do {
            let raw: JSONValue = try await decode(JSONValue.self, path: "api/dsh-server/sessions/\(enc(sid))/config", method: "POST", payload: payload)
            let cfg = nexusExtractDshConfig(raw)
            if cfg.provider == nil && cfg.model == nil {
                await loadDshSessionConfig(sid)
            } else {
                dshSessionConfigs[sid] = cfg
            }
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func refreshDshUsage(_ sid: String) async {
        do {
            let r: DshUsageResponse = try await client.decode(DshUsageResponse.self, path: "api/dsh-server/usage?sessionId=\(nexusQueryEncode(sid))")
            if let u = r.usage { dshUsage[sid] = u } else { dshUsage.removeValue(forKey: sid) }
            dshErrors["usage"] = nil
        } catch {
            if let e = error as? APIError, e.statusCode == 401 { handleUnauthorized() }
            dshErrors["usage"] = (error as? LocalizedError)?.errorDescription ?? CoreL10n.string("用量读取失败")
        }
    }

    public func deliverablesForDshSession(_ sid: String) -> [TaskResultV2] {
        var out: [TaskResultV2] = []
        out.append(contentsOf: dshDeliverables[sid] ?? [])
        let all = (tasksV2?.tasks ?? []) + (tasksV2?.history ?? []) + (tasksV2?.scheduled ?? [])
        for t in all where (t.agent == "dsh") && (t.id == sid || t.source == sid) {
            out.append(contentsOf: t.deliverables ?? [])
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.id).inserted }
    }

    // MARK: DSH Mac
    public func refreshDshMac() async {
        macLoading = true
        defer { macLoading = false }
        var errs: [String: String] = [:]
        var notes: [String] = []
        do {
            let r: MacStatus = try await client.decode(MacStatus.self, path: "api/dsh-mac/status")
            macStatus = r
            if let e = r.error, !e.isEmpty { errs["status"] = e }
        } catch {
            if let e = error as? APIError, e.statusCode == 401 { handleUnauthorized() }
            errs["status"] = (error as? LocalizedError)?.errorDescription ?? CoreL10n.string("Mac 状态读取失败")
        }
        do {
            let r: MacWorkspacesResponse = try await client.decode(MacWorkspacesResponse.self, path: "api/dsh-mac/workspaces")
            macWorkspaces = r.workspaces ?? []
        } catch { errs["workspaces"] = (error as? LocalizedError)?.errorDescription ?? CoreL10n.string("工作空间读取失败") }
        do {
            let r: MacSessionsResponse = try await client.decode(MacSessionsResponse.self, path: "api/dsh-mac/sessions?limit=30")
            macSessions = r.sessions ?? []
            if let n = r.note, !n.isEmpty { notes.append(n) }
        } catch { errs["sessions"] = (error as? LocalizedError)?.errorDescription ?? CoreL10n.string("会话读取失败") }
        do {
            let r: MacTasksResponse = try await client.decode(MacTasksResponse.self, path: "api/dsh-mac/tasks")
            macTasks = r.tasks ?? []
            if let n = r.note, !n.isEmpty { notes.append(n) }
        } catch { errs["tasks"] = (error as? LocalizedError)?.errorDescription ?? CoreL10n.string("任务读取失败") }
        do {
            let r: MacSchedulesResponse = try await client.decode(MacSchedulesResponse.self, path: "api/dsh-mac/schedules")
            macSchedules = r.items ?? []
        } catch { errs["schedules"] = (error as? LocalizedError)?.errorDescription ?? CoreL10n.string("定时任务读取失败") }
        do {
            let r: MacModelsResponse = try await client.decode(MacModelsResponse.self, path: "api/dsh-mac/models")
            macModels = r
            if let n = r.note, !n.isEmpty { notes.append(n) }
        } catch { errs["models"] = (error as? LocalizedError)?.errorDescription ?? CoreL10n.string("模型读取失败") }
        macErrors = errs
        macError = errs["status"]
        macNote = notes.isEmpty ? nil : notes.joined(separator: "；")
    }

    public func loadMacTaskDetail(_ id: String) async {
        do {
            let r: MacTaskDetail = try await client.decode(MacTaskDetail.self, path: "api/dsh-mac/tasks/\(enc(id))?after=0")
            macTaskDetails[id] = r
            if let t = r.task, let idx = macTasks.firstIndex(where: { $0.id == id }) { macTasks[idx] = t }
            macErrors["task"] = nil
        } catch {
            macErrors["task"] = (error as? LocalizedError)?.errorDescription ?? CoreL10n.string("任务详情读取失败")
        }
    }

    public func createMacTask(prompt: String, cwd: String?, sessionId: String?, timeout: Int?) async -> String? {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return CoreL10n.string("请输入任务内容") }
        macCreatingTask = true
        defer { macCreatingTask = false }
        var payload: [String: Any] = ["prompt": trimmed]
        if let cwd, !cwd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { payload["cwd"] = cwd }
        if let sessionId, !sessionId.isEmpty { payload["session_id"] = sessionId }
        if let timeout, timeout > 0 { payload["timeout"] = timeout }
        do {
            let r: MacTaskDetail = try await decode(MacTaskDetail.self, path: "api/dsh-mac/tasks", method: "POST", payload: payload)
            if let t = r.task {
                macTasks.insert(t, at: 0)
                macTaskDetails[t.id] = r
                macNewTaskPrompt = ""
                macNewTaskSessionId = nil
                macError = nil
                return nil
            }
            return CoreL10n.string("服务端未返回任务")
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func cancelMacTask(_ id: String) async -> String? {
        do {
            _ = try await client.raw("api/dsh-mac/tasks/\(enc(id))/cancel", method: "POST", body: Data("{}".utf8))
            await loadMacTaskDetail(id)
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func refreshMacTasks() async {
        do {
            let r: MacTasksResponse = try await client.decode(MacTasksResponse.self, path: "api/dsh-mac/tasks")
            macTasks = r.tasks ?? []
            macErrors["tasks"] = nil
        } catch {
            macErrors["tasks"] = (error as? LocalizedError)?.errorDescription ?? CoreL10n.string("任务读取失败")
        }
    }

    // MARK: Codex
    public func refreshCodex() async {
        var errs: [String] = []
        do {
            let r: CodexStatus = try await client.decode(CodexStatus.self, path: "api/codex/status")
            codexStatus = r
            if let e = r.error, !e.isEmpty { errs.append(e) }
            if r.online != true, let d = r.detail, !d.isEmpty { errs.append(d) }
        } catch {
            if let e = error as? APIError, e.statusCode == 401 { handleUnauthorized() }
            errs.append(CoreL10n.format("Codex 状态：%@", String(describing: (error as? LocalizedError)?.errorDescription ?? CoreL10n.string("读取失败"))))
        }
        do {
            let r: CodexSessionsResponse = try await client.decode(CodexSessionsResponse.self, path: "api/codex/sessions?limit=20")
            codexSessions = r.sessions ?? []
        } catch {
            errs.append(CoreL10n.format("Codex 会话：%@", String(describing: (error as? LocalizedError)?.errorDescription ?? CoreL10n.string("读取失败"))))
        }
        if codexCurrentSessionId == nil {
            codexCurrentSessionId = codexSessions.first?.id
        }
        if let sid = codexCurrentSessionId { await loadCodexMessages(sid) }
        codexError = errs.isEmpty ? nil : errs.joined(separator: "；")
    }

    public func loadCodexSessions() async {
        do {
            let r: CodexSessionsResponse = try await client.decode(CodexSessionsResponse.self, path: "api/codex/sessions?limit=20")
            codexSessions = r.sessions ?? []
        } catch {
            codexError = (error as? LocalizedError)?.errorDescription ?? CoreL10n.string("会话读取失败")
        }
    }

    public func newCodexSession(title: String? = nil) async -> String? {
        var payload: [String: Any] = [:]
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { payload["title"] = title }
        do {
            let r: CodexSessionResponse = try await decode(CodexSessionResponse.self, path: "api/codex/sessions", method: "POST", payload: payload)
            if let s = r.session {
                codexSessions.insert(s, at: 0)
                codexCurrentSessionId = s.id
                codexMessages = []
                codexActivities = []
                codexError = nil
                return s.id
            }
            codexError = CoreL10n.string("服务端未返回 Codex 会话")
            return nil
        } catch {
            codexError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    public func selectCodexSession(_ sid: String) async {
        codexCurrentSessionId = sid
        await loadCodexMessages(sid)
    }

    public func loadCodexMessages(_ sid: String) async {
        do {
            let r: CodexMessagesResponse = try await client.decode(CodexMessagesResponse.self, path: "api/codex/sessions/\(enc(sid))/messages")
            codexMessages = (r.messages ?? []).compactMap { msg in
                guard let role = msg.role, let content = msg.content, !content.isEmpty else { return nil }
                return ChatMessage(role: role, text: content, ts: msg.ts ?? 0, model: msg.model)
            }
            codexActivities = r.activities ?? []
            codexCurrentSessionId = r.session?.id ?? codexCurrentSessionId
        } catch {
            codexError = (error as? LocalizedError)?.errorDescription ?? CoreL10n.string("记录读取失败")
        }
    }

    public func sendCodex(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !codexStreaming else { return }
        if codexCurrentSessionId == nil || codexCurrentSessionId?.isEmpty == true {
            guard await newCodexSession() != nil else { return }
        }
        guard let sid = codexCurrentSessionId, !sid.isEmpty else { return }
        codexMessages.append(ChatMessage(role: "user", text: trimmed))
        codexDraft = ""
        codexStreaming = true
        codexPendingText = ""
        codexPendingStatus = CoreL10n.string("正在连接 Codex…")
        codexError = nil
        Haptics.impact()
        var finished = false
        var streamError: String?
        let body = jsonBody(["text": trimmed])
        do {
            try await streamSSE(path: "api/codex/sessions/\(enc(sid))/messages", body: body) { ev in
                switch ev.type {
                case "status":
                    codexPendingStatus = ev.stage ?? ev.text ?? ""
                case "delta":
                    codexPendingText += ev.text ?? ""
                case "tool":
                    let label = ev.phase == "started" ? CoreL10n.format("正在调用 %@", String(describing: ev.name ?? CoreL10n.string("工具"))) : CoreL10n.format("工具完成 · %@", String(describing: ev.name ?? ""))
                    codexPendingStatus = label
                    codexActivities.append(.object([
                        "type": .string("tool"),
                        "name": .string(ev.name ?? ""),
                        "phase": .string(ev.phase ?? ""),
                        "detail": .string(ev.text ?? ""),
                    ]))
                case "done":
                    finished = true
                    let final = codexPendingText.isEmpty ? (ev.messageText ?? ev.text ?? "") : codexPendingText
                    codexMessages.append(ChatMessage(role: "assistant", text: final.isEmpty ? CoreL10n.string("（本轮未产生文本）") : final, model: ev.messageModel))
                    codexPendingText = ""
                    codexPendingStatus = ""
                case "error":
                    streamError = ev.messageText ?? ev.text ?? CoreL10n.string("Codex 运行失败")
                    codexPendingStatus = CoreL10n.format("错误：%@", String(describing: streamError ?? CoreL10n.string("运行失败")))
                default:
                    break
                }
            }
            if !finished {
                if let err = streamError {
                    codexError = err
                    codexMessages.append(ChatMessage(role: "assistant", text: "⚠️ \(err)"))
                } else if !codexPendingText.isEmpty {
                    codexMessages.append(ChatMessage(role: "assistant", text: codexPendingText, interrupted: true))
                }
            }
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            codexError = msg
            if !codexPendingText.isEmpty {
                codexMessages.append(ChatMessage(role: "assistant", text: codexPendingText, interrupted: true))
            }
            codexMessages.append(ChatMessage(role: "assistant", text: "⚠️ \(msg)"))
            if let e = error as? APIError, e.statusCode == 401 { handleUnauthorized() }
        }
        codexPendingText = ""
        codexPendingStatus = ""
        codexStreaming = false
        Haptics.success()
        if finished && streamError == nil {
            await loadCodexMessages(sid)
        }
    }

    public func stopCodex() async {
        guard let sid = codexCurrentSessionId, codexStreaming else { return }
        codexPendingStatus = CoreL10n.string("正在请求中断…")
        do {
            _ = try await client.raw("api/codex/sessions/\(enc(sid))/stop", method: "POST", body: Data("{}".utf8))
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            codexError = msg
        }
    }
}


/// Decodes SSE frames off the main actor; only the decoded event crosses back.
private actor SSEStreamWorker {
    private var parser = SSEParser()
    private let decoder = JSONDecoder()

    func decode(_ line: String) -> StreamEvent? {
        guard let frame = parser.feed(line: line),
              let data = frame.data.data(using: .utf8) else { return nil }
        return try? decoder.decode(StreamEvent.self, from: data)
    }
}
