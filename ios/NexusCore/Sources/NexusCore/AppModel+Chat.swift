import Foundation

// A typed pre-dispatch rejection, not a generic HTTP 409 (duplicates must be reconciled).
struct NexusSessionBusyRejection: LocalizedError {
    var errorDescription: String? { "上一轮仍在运行，本轮未发送。原内容已保留，请在上一轮结束后发送。" }
    static func matches(path:String,status:Int,data:Data)->Bool {
        guard status==409, data.count<=4096,
              let body=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any] else{return false}
        if path.hasPrefix("api/agents/hermes/sessions/") && (path.hasSuffix("/message") || path.hasSuffix("/routed-message")) {
            return body["status"] as? String == "busy"
        }
        return path.hasPrefix("api/chat/sessions/") && path.hasSuffix("/messages") &&
            body["detail"] as? String == "该会话正在生成中"
    }
}

extension AppModel {
    private func enc(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    // MARK: 引擎切换
    public func onChatAppear() async {
        guard !showDSHWebHub else { return }
        if providers.isEmpty { await fetchProviders() }
        await selectEngine(selectedEngine)
    }

    public func selectEngine(_ engine: ChatEngine) async {
        showDSHWebHub = false
        selectedEngine = engine
        UserDefaults.standard.set(engine.storageKey, forKey: "nexus.selectedEngine")
        chatError = nil
        providerError = nil
        switch engine {
        case .provider(let id):
            await loadProviderSessions(id)
        case .hermes:
            await loadSessions("hermes")
        case .dsh:
            await loadSessions("dsh")
            await refreshDshServer()
            if let sid = currentSessionId["dsh"] { await refreshDshSessionExtras(sid) }
        case .dshmac:
            await refreshDshMac()
        case .codex:
            await refreshCodex()
        }
        chatLoadedEngines.insert(engine)
    }

    // MARK: 通用 SSE 流
    func streamSSE(path: String, body: Data?, boundClient:APIClient?=nil, onEvent: (StreamEvent) -> Void) async throws {
        let req = (boundClient ?? client).makeRequest(path, method: "POST", body: body, timeout: 90)
        let delegate:NexusQuickNoRedirect?=boundClient == nil ? nil:NexusQuickNoRedirect()
        let (bytes, resp) = try await APIClient.streamSession.bytes(for:req,delegate:delegate)
        if boundClient != nil {
            guard let http=resp as? HTTPURLResponse,http.url==req.url else{throw APIError.invalidResponse}
            guard (200..<300).contains(http.statusCode) else{
                if http.statusCode==409 {
                    var rejection=Data()
                    for try await byte in bytes { rejection.append(byte); if rejection.count>4096 { break } }
                    if NexusSessionBusyRejection.matches(path:path,status:http.statusCode,data:rejection) {throw NexusSessionBusyRejection()}
                }
                throw APIError.http(http.statusCode,http.statusCode==409 ? "接收端已改变，请重新确认本轮目的地。":"本轮请求失败（HTTP \(http.statusCode)），未自动更换供应商。")
            }
        }
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            let data = try await bytes.reduce(into: Data()) { $0.append($1) }
            throw APIError.http(http.statusCode, APIClient.errorMessage(data, status: http.statusCode))
        }
        var parser = EventBytes()
        for try await byte in bytes {
            if Task.isCancelled { break }
            guard let frame = try parser.feed(byte) else { continue }
            guard let data = frame.data.data(using: .utf8) else { continue }
            if let ev = decodeChatEvent(data, event: frame.event) {
                onEvent(ev)
                if ev.type == "done" || ev.type == "error" { return }
            }
        }
        if let frame = parser.finish(), let data = frame.data.data(using: .utf8),
           let ev = decodeChatEvent(data, event: frame.event) { onEvent(ev) }
    }

    // MARK: 旧版智能体会话（Hermes / DSH）
    public func loadSessions(_ agent: String) async {
        guard agent == "hermes" || agent == "dsh", streaming[agent] != true else { return }
        let initial = currentSessionId[agent]
        do {
            let r: SessionsResponse = try await client.decode(SessionsResponse.self, path: "api/agents/\(agent)/sessions")
            let list = r.sessions ?? []
            await loadOverlay(agent)
            guard currentSessionId[agent] == initial, streaming[agent] != true else { return }
            chatSessions[agent] = list
            if currentSessionId[agent] == nil || !list.contains(where: { $0.id == currentSessionId[agent] }) {
                let pick = list.first(where: { !sessionArchived(agent, $0) }) ?? list.first
                stashHermesDraft(agent, currentSessionId[agent],switching:true)
                currentSessionId[agent] = pick?.id
            }
            if let sid = currentSessionId[agent] {
                await loadMessages(agent, sid: sid)
            } else {
                messages[agent] = []
            }
            chatError = nil
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() } else { chatError = e.errorDescription }
        } catch { chatError = "会话列表读取失败" }
    }

    public func loadMessages(_ agent: String, sid: String) async {
        guard currentSessionId[agent] == sid else { return }
        guard chatPrivacyPermits(agent, sid) else {
            if currentSessionId[agent] == sid && streaming[agent] != true { messages[agent] = [] }
            return
        }
        restoreHermesDraft(agent, sid)
        let bound=client
        guard historyLoginMatches(bound) else {return}
        do {
            let r: MessagesResponse = try await bound.decode(MessagesResponse.self, path: "api/agents/\(agent)/sessions/\(enc(sid))/messages")
            guard historyLoginMatches(bound),r.agent==agent,r.session_id==sid,currentSessionId[agent] == sid, streaming[agent] != true, chatPrivacyPermits(agent, sid) else { return }
            messages[agent] = (r.messages ?? []).compactMap { $0.presentedMessage }
        } catch let e as APIError {
            if historyLoginMatches(bound), e.statusCode == 401 { handleUnauthorized() }
        } catch {}
    }

    public func loadOverlay(_ agent: String) async {
        guard let r: SessionOverlayListResponse = try? await client.decode(SessionOverlayListResponse.self, path: "api/sessions/overlay?agent=\(agent)") else { return }
        for item in (r.items ?? []) {
            if let sid = item.session_id { sessionOverlay["\(agent):\(sid)"] = item }
        }
    }

    public func sessionTitle(_ agent: String, _ s: SessionItem) -> String {
        guard chatPrivacyPermits(agent, s.id) else { return "受保护会话" }
        if let o = sessionOverlay["\(agent):\(s.id)"], let t = o.title, !t.isEmpty { return t }
        let t = (s.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "未命名会话" : t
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
            guard chatPrivacyPermits(agent, s.id) else { return false }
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
        guard chatPrivacyPermits(agent, sid) else { return "请先解锁受保护会话" }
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
        guard chatPrivacyPermits(agent, sid) else { return }
        do {
            let r: AttachmentListResponse = try await client.decode(AttachmentListResponse.self, path: "api/agents/\(agent)/sessions/\(enc(sid))/attachments")
            guard chatPrivacyPermits(agent, sid) else { return }
            attachments[attachmentsKey(agent, sid)] = r.items ?? []
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
        } catch {}
    }

    public func attachmentPreview(agent: String, sid: String, id: String) async throws -> AttachmentPreview {
        guard chatPrivacyPermits(agent, sid) else { throw URLError(.userAuthenticationRequired) }
        let item = try await client.decode(AttachmentPreview.self, path: "api/agents/\(agent)/sessions/\(enc(sid))/attachments/\(enc(id))/preview")
        guard chatPrivacyPermits(agent, sid) else { throw URLError(.userAuthenticationRequired) }
        return item
    }

    public func attachmentData(agent: String, sid: String, id: String, inline: Bool = false) async throws -> Data {
        guard chatPrivacyPermits(agent, sid) else { throw URLError(.userAuthenticationRequired) }
        let suffix = inline ? "?inline=1" : ""
        let (data, _) = try await client.raw("api/agents/\(agent)/sessions/\(enc(sid))/attachments/\(enc(id))/download\(suffix)")
        guard chatPrivacyPermits(agent, sid) else { throw URLError(.userAuthenticationRequired) }
        return data
    }

    public func deleteAttachment(agent: String, sid: String, id: String) async -> String? {
        guard chatPrivacyPermits(agent, sid) else { return "请先解锁受保护会话" }
        do {
            _ = try await client.raw("api/agents/\(agent)/sessions/\(enc(sid))/attachments/\(enc(id))", method: "DELETE")
            await loadAttachments(agent, sid)
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func selectSession(_ agent: String, _ sid: String) async {
        guard streaming[agent] != true else { return }
        if currentSessionId[agent] != sid { stashHermesDraft(agent, currentSessionId[agent],switching:true); messages[agent] = [] }
        currentSessionId[agent] = sid
        await loadMessages(agent, sid: sid)
        if agent == "dsh" { await refreshDshSessionExtras(sid) }
    }

    public func newSession(_ agent: String, cwd: String? = nil) async -> String? {
        await createAgentSession(agent: agent, title: "新会话", cwd: cwd)
    }

    public func newDshSession(title: String, cwd: String?) async -> String? {
        await createAgentSession(agent: "dsh", title: title.isEmpty ? "新会话" : title, cwd: cwd)
    }

    private func createAgentSession(agent: String, title: String, cwd: String?) async -> String? {
        let initial=currentSessionId[agent],bound=client
        var payload: [String: Any] = ["title": title]
        if let cwd, !cwd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { payload["cwd"] = cwd }
        do {
            let r: CreateSessionResponse = try await decode(CreateSessionResponse.self, path: "api/agents/\(agent)/sessions", method: "POST", payload: payload)
            guard !Task.isCancelled,historyLoginMatches(bound),currentSessionId[agent]==initial else{return nil}
            if let s = r.session {
                var list = chatSessions[agent] ?? []
                list.insert(s, at: 0)
                chatSessions[agent] = list
                stashHermesDraft(agent, currentSessionId[agent],switching:true)
                currentSessionId[agent] = s.id
                messages[agent] = []
                chatError = nil
                return s.id
            }
            chatError = "服务端未返回会话"
            return nil
        } catch {
            if historyLoginMatches(bound),currentSessionId[agent]==initial {chatError=(error as? LocalizedError)?.errorDescription ?? error.localizedDescription}
            return nil
        }
    }

    public func draft(for agent: String) -> String { drafts[agent] ?? "" }
    public func setDraft(_ text: String, for agent: String) {
        drafts[agent] = text
        persistLegacyDraft(agent,text)
    }

    @discardableResult public func send(_ agent: String, text: String, images: [Data] = [], files: [PendingAttachment] = []) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !images.isEmpty || !files.isEmpty else { return false }
        guard authenticated,!locked else{return false}
        guard streaming[agent] != true,!legacyPreparing.contains(agent) else{
            chatError="上一轮还在运行，原输入保留。";return false
        }
        let turn=UUID(),bound=client,epoch=legacyDraftEpochs[agent]
        legacySendTurns[agent]=turn;legacyPreparing.insert(agent)
        defer {if legacySendTurns[agent]==turn {legacyPreparing.remove(agent);streaming[agent]=false;pendingText[agent]="";pendingStatus[agent]=""}}
        if currentSessionId[agent] == nil || currentSessionId[agent]?.isEmpty == true {
            guard await newSession(agent) != nil else{return false}
        }
        guard let sid = currentSessionId[agent], !sid.isEmpty else { return false }
        @MainActor func currentTurn()->Bool {
            historyLoginMatches(bound) && legacySendTurns[agent]==turn && currentSessionId[agent]==sid && chatPrivacyPermits(agent,sid)
        }
        guard currentTurn() else{return false}
        chatError = nil
        var visualPhotos=images
        do {for file in files where NexusVisionInput.imageFile(file){visualPhotos.append(try NexusVisionInput.normalize(file.data))}}
        catch{chatError=error.localizedDescription;return false}
        let vision:NexusVisionTurnPlan
        do {vision=try await NexusVisionInput.prepare(visualPhotos,client:bound,agent:agent,session:sid,stillCurrent:{currentTurn()},progress:{n,total in pendingStatus[agent]="正在上传图片 \(n)/\(total)"})}
        catch{if currentTurn(){chatError=error.localizedDescription};return false}
        var uploaded: [AttachmentItem] = []
        for f in files where !NexusVisionInput.imageFile(f) {
            do {
                let item = try await bound.uploadAttachment(agent: agent, sid: sid, name: f.name, mimeType: f.mimeType, data: f.data)
                guard currentTurn() else{return false}
                uploaded.append(item)
            } catch {
                chatError = "附件上传失败：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
                return false
            }
        }
        guard currentTurn() else{return false}
        let refs = uploaded.compactMap { $0.ref }.joined(separator: "\n")
        var sendText = trimmed
        if !refs.isEmpty { sendText = trimmed.isEmpty ? refs : trimmed + "\n\n" + refs }
        let localText = trimmed.isEmpty ? (visualPhotos.isEmpty ? "［附件］" : "") : trimmed
        let requestID=turn.uuidString
        let baseline = messages[agent]?.count ?? 0
        messages[agent, default: []].append(ChatMessage(role: "user", text: localText, attachments: uploaded, localImages: visualPhotos, delivery:.init(requestID:requestID)))
        if legacyDraftEpochs[agent]==epoch && draft(for:agent).trimmingCharacters(in:.whitespacesAndNewlines)==trimmed {setDraft("",for:agent)}
        let consumedDraftEpoch=legacyDraftEpochs[agent]
        discardStoredHermesDraft(agent,sid)
        streaming[agent] = true
        pendingText[agent] = ""
        legacyLiveTools[agent]=NexusLiveToolLog(session:sid)
        pendingStatus[agent] = "正在思考…"
        Haptics.impact()
        var payload: [String: Any] = ["text": sendText,"request_id":requestID,"retain_history_images":!chatPrivacyProtected(agent,sid)]
        payload.merge(vision.fields){_,new in new}
        let body = jsonBody(payload)
        var finished = false
        var definitelyRejected=false
        var streamError: String?
        do {
            try await streamSSE(path: "api/agents/\(agent)/sessions/\(enc(sid))/message", body: body,boundClient:bound) { ev in
                guard currentTurn(),messages[agent]?.last(where:{$0.role=="user"})?.delivery?.sameRequest(requestID)==true else{return}
                let exact = agent == "hermes" || ev.data?["request_id"]?.stringValue == requestID
                switch ev.type {
                case "delta":
                    if ev.reasoning != true, let text=ev.text,!text.isEmpty {
                        if exact {messages[agent, default:[]].noteConsumed(requestID)}
                        pendingText[agent, default: ""] += text
                    }
                case "status":
                    pendingStatus[agent] = activityLabel(ev.stage)
                case "tool":
                    if exact && ev.phase=="started" {messages[agent,default:[]].noteConsumed(requestID)}
                    let tool=ev.name ?? "工具"
                    let label:String
                    switch ev.phase {
                    case "started":label="正在调用 "+tool
                    case "completed":label="工具完成 · "+tool
                    case "failed":label="工具失败 · "+tool
                    case "interrupted":label="本机已中断 · "+tool
                    default:label="工具状态未确认 · "+tool
                    }
                    pendingStatus[agent] = label
                    if exact {legacyLiveTools[agent,default:NexusLiveToolLog(session:sid)].record(NexusToolTimeline.phase(tool,ev.phase),textCount:(pendingText[agent] ?? "").count,name:tool,phase:ev.phase)}
                case "deliverable":
                    if let d = nexusDeliverableFrom(ev.deliverable) {
                        dshDeliverables[sid, default: []].append(d)
                    }
                case "done":
                    var completedText = pendingText[agent] ?? ""
                    if completedText.isEmpty { completedText = ev.text ?? ev.messageText ?? "" }
                    if !completedText.isEmpty {
                        finished = true
                        if exact {messages[agent,default:[]].noteConsumed(requestID)}
                        messages[agent, default: []].append(ChatMessage(role: "assistant", text: completedText, model: ev.messageModel, publicReceipt:exact ? NexusToolTimeline.receipt(ev.public_receipt,events:legacyLiveTools[agent]?.events ?? []):nil, delivery:exact ? .init(requestID:requestID,initiated:false,consumed:true):nil))
                    }
                case "error":
                    streamError = ev.messageText ?? ev.text ?? "运行失败"
                    pendingStatus[agent] = "错误：\(streamError ?? "运行失败")"
                default:
                    break
                }
            }
        } catch {
            streamError = nexusStreamTransportError(error)
            if error is NexusSessionBusyRejection {definitelyRejected=true;streamError=error.localizedDescription}
            if let code=(error as? APIError)?.statusCode,[400,403,404,413,422].contains(code){definitelyRejected=true}
            if currentTurn(),let e = error as? APIError, e.statusCode == 401 { handleUnauthorized() }
        }
        guard currentTurn() else { return true }
        if !finished && !definitelyRejected && !visualPhotos.isEmpty {definitelyRejected=await NexusVisionInput.rejected(client:bound,agent:agent,session:sid,request:requestID)}
        guard currentTurn() else{return true}
        if !finished && definitelyRejected {
            if messages[agent]?.count==baseline+1 {messages[agent]?.removeLast()}
            if legacyDraftEpochs[agent]==consumedDraftEpoch && draft(for:agent).isEmpty{setDraft(trimmed,for:agent)}
            else if !trimmed.isEmpty {setDraft(trimmed + (draft(for:agent).isEmpty ? "" : "\n\n"+draft(for:agent)),for:agent)}
            chatError=(streamError ?? "原代理拒绝了本轮请求。")+(!visualPhotos.isEmpty ? " 图片仍保留，未发送。":"")
            return false
        }
        if !finished {
            pendingStatus[agent] = "正在核对本轮回复…"
            if let recovered = await recoverReply(agent: agent, sid: sid, sent: sendText, baseline: baseline, requestID:requestID,
                                                   stillCurrent: { currentTurn() && self.streaming[agent] == true }) {
                messages[agent] = recovered
                finished = true
            } else if currentTurn() {
                if let partial = pendingText[agent], !partial.isEmpty {
                    messages[agent, default: []].append(ChatMessage(role: "assistant", text: partial, interrupted: true))
                }
                chatError = streamError ?? "尚未确认回复，请刷新会话。未重复发送。"
            }
        }
        guard currentTurn() else {return true}
        pendingText[agent] = ""; pendingStatus[agent] = ""
        streaming[agent] = false
        if finished { Haptics.success() }
        return true
    }

    public func stop(_ agent: String) async {
        guard let sid = currentSessionId[agent], streaming[agent] == true else { return }
        pendingStatus[agent] = "正在请求停止…"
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
            errs["status"] = (error as? LocalizedError)?.errorDescription ?? "DSH Server 状态读取失败"
        }
        do {
            let r: WorkspacesResponse = try await client.decode(WorkspacesResponse.self, path: "api/dsh-server/workspaces")
            dshWorkspaces = r.workspaces ?? []
        } catch {
            errs["workspaces"] = (error as? LocalizedError)?.errorDescription ?? "工作区读取失败"
        }
        do {
            let r: DshModelsResponse = try await client.decode(DshModelsResponse.self, path: "api/dsh-server/models")
            dshModels = r
        } catch {
            errs["models"] = (error as? LocalizedError)?.errorDescription ?? "模型目录读取失败"
        }
        do {
            let r: DshSchedulesResponse = try await client.decode(DshSchedulesResponse.self, path: "api/dsh-server/schedules")
            dshSchedules = r.items ?? []
        } catch {
            errs["schedules"] = (error as? LocalizedError)?.errorDescription ?? "定时任务读取失败"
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
            dshErrors["config"] = (error as? LocalizedError)?.errorDescription ?? "会话模型配置读取失败"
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
            dshErrors["usage"] = (error as? LocalizedError)?.errorDescription ?? "用量读取失败"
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
            errs["status"] = (error as? LocalizedError)?.errorDescription ?? "Mac 状态读取失败"
        }
        do {
            let r: MacWorkspacesResponse = try await client.decode(MacWorkspacesResponse.self, path: "api/dsh-mac/workspaces")
            macWorkspaces = r.workspaces ?? []
        } catch { errs["workspaces"] = (error as? LocalizedError)?.errorDescription ?? "工作空间读取失败" }
        do {
            let r: MacSessionsResponse = try await client.decode(MacSessionsResponse.self, path: "api/dsh-mac/sessions?limit=30")
            macSessions = r.sessions ?? []
            if let n = r.note, !n.isEmpty { notes.append(n) }
        } catch { errs["sessions"] = (error as? LocalizedError)?.errorDescription ?? "会话读取失败" }
        do {
            let r: MacTasksResponse = try await client.decode(MacTasksResponse.self, path: "api/dsh-mac/tasks")
            macTasks = r.tasks ?? []
            if let n = r.note, !n.isEmpty { notes.append(n) }
        } catch { errs["tasks"] = (error as? LocalizedError)?.errorDescription ?? "任务读取失败" }
        do {
            let r: MacSchedulesResponse = try await client.decode(MacSchedulesResponse.self, path: "api/dsh-mac/schedules")
            macSchedules = r.items ?? []
        } catch { errs["schedules"] = (error as? LocalizedError)?.errorDescription ?? "定时任务读取失败" }
        do {
            let r: MacModelsResponse = try await client.decode(MacModelsResponse.self, path: "api/dsh-mac/models")
            macModels = r
            if let n = r.note, !n.isEmpty { notes.append(n) }
        } catch { errs["models"] = (error as? LocalizedError)?.errorDescription ?? "模型读取失败" }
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
            macErrors["task"] = (error as? LocalizedError)?.errorDescription ?? "任务详情读取失败"
        }
    }

    public func createMacTask(prompt: String, cwd: String?, sessionId: String?, timeout: Int?) async -> String? {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "请输入任务内容" }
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
            return "服务端未返回任务"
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
            macErrors["tasks"] = (error as? LocalizedError)?.errorDescription ?? "任务读取失败"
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
            errs.append("Codex 状态：\((error as? LocalizedError)?.errorDescription ?? "读取失败")")
        }
        do {
            let r: CodexSessionsResponse = try await client.decode(CodexSessionsResponse.self, path: "api/codex/sessions?limit=20")
            codexSessions = r.sessions ?? []
        } catch {
            errs.append("Codex 会话：\((error as? LocalizedError)?.errorDescription ?? "读取失败")")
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
            codexError = (error as? LocalizedError)?.errorDescription ?? "会话读取失败"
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
            codexError = "服务端未返回 Codex 会话"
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
            codexError = (error as? LocalizedError)?.errorDescription ?? "记录读取失败"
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
        codexPendingStatus = "正在连接 Codex…"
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
                    let label = ev.phase == "started" ? "正在调用 \(ev.name ?? "工具")" : "工具完成 · \(ev.name ?? "")"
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
                    codexMessages.append(ChatMessage(role: "assistant", text: final.isEmpty ? "（本轮未产生文本）" : final, model: ev.messageModel))
                    codexPendingText = ""
                    codexPendingStatus = ""
                case "error":
                    streamError = ev.messageText ?? ev.text ?? "Codex 运行失败"
                    codexPendingStatus = "错误：\(streamError ?? "运行失败")"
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
        codexPendingStatus = "正在请求中断…"
        do {
            _ = try await client.raw("api/codex/sessions/\(enc(sid))/stop", method: "POST", body: Data("{}".utf8))
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            codexError = msg
        }
    }
}
