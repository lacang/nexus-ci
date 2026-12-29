import Foundation

extension AppModel {
    private func enc(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    // MARK: 供应商列表
    @discardableResult
    public func fetchProviders() async -> (value: [Provider], error: String?) {
        do {
            let r: ProvidersResponse = try await client.decode(ProvidersResponse.self, path: "api/providers")
            providers = r.providers ?? []
            providerPresets = r.presets ?? []
            providersError = nil
            return (providers, nil)
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            let msg = e.errorDescription ?? "供应商读取失败"
            providersError = msg
            return (providers, msg)
        } catch {
            let msg = "供应商读取失败"
            providersError = msg
            return (providers, msg)
        }
    }

    public func refreshProviders() async {
        _ = await fetchProviders()
    }

    // MARK: 模型会话
    public func loadProviderSessions(_ providerId: String) async {
        guard providerStreaming[providerId] != true else { return }
        let initial = providerCurrentSession[providerId]
        do {
            let r: ChatSessionsResponse = try await client.decode(ChatSessionsResponse.self, path: "api/chat/sessions?provider=\(nexusQueryEncode(providerId))")
            guard providerCurrentSession[providerId] == initial, providerStreaming[providerId] != true else { return }
            let list = r.sessions ?? []
            providerSessions[providerId] = list
            if let cur = providerCurrentSession[providerId], list.contains(where: { $0.id == cur }) {
                await loadProviderMessages(providerId, sid: cur)
            } else if let first = list.first {
                stashProviderDraft(providerId, providerCurrentSession[providerId])
                providerCurrentSession[providerId] = first.id
                await loadProviderMessages(providerId, sid: first.id)
            } else {
                stashProviderDraft(providerId, providerCurrentSession[providerId])
                providerCurrentSession[providerId] = nil
                providerMessages[providerId] = []
            }
            providerError = nil
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() } else { providerError = e.errorDescription }
        } catch { providerError = "模型会话读取失败" }
    }

    public func loadProviderMessages(_ providerId: String, sid: String) async {
        guard providerCurrentSession[providerId] == sid else { return }
        guard chatPrivacyPermits("provider:" + providerId, sid) else {
            if providerCurrentSession[providerId] == sid && providerStreaming[providerId] != true { providerMessages[providerId] = [] }
            return
        }
        restoreProviderDraft(providerId, sid)
        do {
            let r: ChatHistoryResponse = try await client.decode(ChatHistoryResponse.self, path: "api/chat/sessions/\(enc(sid))")
            guard providerCurrentSession[providerId] == sid, providerStreaming[providerId] != true, chatPrivacyPermits("provider:" + providerId, sid) else { return }
            providerMessages[providerId] = (r.messages ?? []).compactMap { m in
                guard let role = m.role, let content = m.content, !content.isEmpty else { return nil }
                let evidence=m.request_id.map {NexusDeliveryEvidence(requestID:$0,initiated:role=="user",accepted:role=="user",consumed:role=="assistant")}
                return ChatMessage(role: role, text: content, ts: m.ts ?? 0, model: m.model,delivery:evidence)
            }
            if let u = r.usage { providerUsage[providerId] = u }
            if let s = r.session, var list = providerSessions[providerId], let idx = list.firstIndex(where: { $0.id == s.id }) {
                list[idx] = s
                providerSessions[providerId] = list
            }
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
        } catch {}
    }

    public func providerCurrentSessionInfo(_ providerId: String) -> ChatSessionInfo? {
        guard let sid = providerCurrentSession[providerId] else { return nil }
        return (providerSessions[providerId] ?? []).first { $0.id == sid }
    }

    public func newProviderSession(_ providerId: String, title: String? = nil, model: String? = nil) async -> String? {
        guard authenticated,!Task.isCancelled else {return nil}
        let origin=providerCurrentSession[providerId], originServer=serverURL
        let p = provider(providerId)
        let chosen = model ?? p?.selected_model ?? p?.models?.first
        var payload: [String: Any] = ["provider": providerId, "auto_title": UserDefaults.standard.object(forKey:"nexus.autoProviderTitle") as? Bool ?? true]
        if let chosen, !chosen.isEmpty { payload["model"] = chosen }
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { payload["title"] = title }
        do {
            let r: ChatSessionResponse = try await decode(ChatSessionResponse.self, path: "api/chat/sessions", method: "POST", payload: payload)
            guard !Task.isCancelled,authenticated,serverURL==originServer,providerCurrentSession[providerId]==origin else {return nil}
            guard let s = r.session else { providerError = "服务端未返回会话"; return nil }
            var list = providerSessions[providerId] ?? []
            list.insert(s, at: 0)
            providerSessions[providerId] = list
            stashProviderDraft(providerId, providerCurrentSession[providerId])
            providerCurrentSession[providerId] = s.id
            providerMessages[providerId] = []
            providerError = nil
            return s.id
        } catch {
            providerError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    public func selectProviderSession(_ providerId: String, _ sid: String) async {
        guard providerStreaming[providerId] != true else { return }
        if providerCurrentSession[providerId] != sid { stashProviderDraft(providerId, providerCurrentSession[providerId]); providerMessages[providerId] = [] }
        providerCurrentSession[providerId] = sid
        await loadProviderMessages(providerId, sid: sid)
    }

    public func renameProviderSession(_ providerId: String, sid: String, title: String) async -> String? {
        guard chatPrivacyPermits("provider:" + providerId, sid) else { return "请先解锁受保护会话" }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 80 else { return "标题不能为空且不超过 80 字" }
        do {
            let r: ChatSessionResponse = try await decode(ChatSessionResponse.self, path: "api/chat/sessions/\(enc(sid))", method: "PATCH", payload: ["title": t])
            if let s = r.session, var list = providerSessions[providerId], let idx = list.firstIndex(where: { $0.id == s.id }) {
                list[idx] = s
                providerSessions[providerId] = list
            }
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func deleteProviderSession(_ providerId: String, sid: String) async -> String? {
        guard chatPrivacyPermits("provider:" + providerId, sid) else { return "请先解锁受保护会话" }
        do {
            _ = try await client.raw("api/chat/sessions/\(enc(sid))", method: "DELETE")
            var list = providerSessions[providerId] ?? []
            list.removeAll { $0.id == sid }
            providerSessions[providerId] = list
            if providerCurrentSession[providerId] == sid {
                providerCurrentSession[providerId] = list.first?.id
                if let next = list.first {
                    await loadProviderMessages(providerId, sid: next.id)
                } else {
                    providerMessages[providerId] = []
                }
            }
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func setProviderSessionModel(_ providerId: String, sid: String, model: String) async -> String? {
        guard chatPrivacyPermits("provider:" + providerId, sid) else { return "请先解锁受保护会话" }
        do {
            let r: ChatSessionResponse = try await decode(ChatSessionResponse.self, path: "api/chat/sessions/\(enc(sid))", method: "PATCH", payload: ["model": model])
            if let s = r.session, var list = providerSessions[providerId], let idx = list.firstIndex(where: { $0.id == s.id }) {
                list[idx] = s
                providerSessions[providerId] = list
            }
            if let idx = providers.firstIndex(where: { $0.id == providerId }) {
                providers[idx].selected_model = model
            }
            _ = try? await client.raw("api/providers/\(enc(providerId))", method: "PATCH", body: jsonBody(["selected_model": model]))
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func providerDraft(for providerId: String) -> String { providerDrafts[providerId] ?? "" }
    public func setProviderDraft(_ text: String, for providerId: String) { providerDrafts[providerId] = text }

    // MARK: 模型对话发送
    public func sendProvider(_ providerId: String, text: String, images: [ChatImagePayload] = [], files: [PendingAttachment] = [], sharedScope: SharedScope? = nil, onToolDispatch: ((String) -> Void)? = nil, requestID: UUID? = nil) async {
        _ = await sendProviderWithReceipt(providerId,text:text,images:images,files:files,sharedScope:sharedScope,onToolDispatch:onToolDispatch,requestID:requestID)
    }

    @discardableResult
    public func sendProviderWithReceipt(_ providerId: String, text: String, images: [ChatImagePayload] = [], files: [PendingAttachment] = [], sharedScope: SharedScope? = nil, onToolDispatch: ((String) -> Void)? = nil, requestID: UUID? = nil, expectedSession:String? = nil, consumeComposer: Bool = true, rawImages:[Data]? = nil) async -> ProviderSendOutcome {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !images.isEmpty || !(rawImages ?? []).isEmpty || !files.isEmpty else { return .notDispatched }
        guard !Task.isCancelled,authenticated,providerStreaming[providerId] != true else { return .notDispatched }
        let targetServer=serverURL
        let targetCookie=cookie
        if let expectedSession,providerCurrentSession[providerId] != expectedSession {return .notDispatched}
        if providerCurrentSession[providerId] == nil || providerCurrentSession[providerId]?.isEmpty == true {
            guard let created=await newProviderSession(providerId),providerCurrentSession[providerId]==created else { return .notDispatched }
        }
        guard !Task.isCancelled,authenticated,serverURL==targetServer,cookie==targetCookie,providerStreaming[providerId] != true,
              let sid = providerCurrentSession[providerId], !sid.isEmpty else { return .notDispatched }
        guard chatPrivacyPermits("provider:" + providerId, sid) else { return .notDispatched }
        let selectedModel = providerCurrentSessionInfo(providerId)?.model ?? provider(providerId)?.selected_model ?? provider(providerId)?.models?.first ?? ""
        if let sharedScope, !sharedScope.matches(providerId,selectedModel,provider(providerId)?.base_url ?? "",in:self) { providerError = "共享授权已失效，请重新选择"; return .notDispatched }
        var effectiveScope=sharedScope
        if effectiveScope==nil,NexusAutomaticCapabilities.enabled() {
            let endpoint=provider(providerId)?.base_url ?? ""
            let ad=try? await client.decode(NexusAutomaticCapabilities.Advertisement.self,path:"api/nexus/shared-capabilities?kinds=connector")
            let refreshedProvider=provider(providerId)
            let refreshedSessionModel=providerCurrentSessionInfo(providerId)?.model
            let refreshedDefaultModel=refreshedProvider?.selected_model
            let refreshedFirstModel=refreshedProvider?.models?.first
            let refreshedModel=refreshedSessionModel ?? refreshedDefaultModel ?? refreshedFirstModel ?? ""
            guard !Task.isCancelled,authenticated,!locked else{return .notDispatched}
            guard serverURL==targetServer,cookie==targetCookie else{return .notDispatched}
            guard providerCurrentSession[providerId]==sid,providerStreaming[providerId] != true else{return .notDispatched}
            guard chatPrivacyPermits("provider:"+providerId,sid) else{return .notDispatched}
            guard (refreshedProvider?.base_url ?? "")==endpoint,refreshedModel==selectedModel else{return .notDispatched}
            if ad?.supported==true {
                effectiveScope=SharedScope.automatic(provider:providerId,model:selectedModel,baseURL:endpoint,in:self)
            }
            if effectiveScope==nil,NexusAutomaticCapabilities.requiresPersonalMemory(trimmed) {
                providerError="本次没有建立已批准能力连接，消息未发送；重试即可，不需要逐项配置。"
                return .notDispatched
            }
        }
        let textFiles=files.filter{!NexusVisionInput.imageFile($0)}
        guard textFiles.allSatisfy({providerCanInlineFile($0)}) else {
            providerError="当前接口只支持可内联的 UTF-8 文本附件，不支持原生二进制文件。附件未发送。";return .notDispatched
        }
        providerError = nil
        var sendText = trimmed
        for f in textFiles {
            let part = nexusFilePromptPayload(name: f.name, mimeType: f.mimeType, data: f.data)
            sendText += (sendText.isEmpty ? "" : "\n\n") + part
        }
        let localText = trimmed.isEmpty ? (files.isEmpty ? "［图片］" : "［附件］") : trimmed
        var localImages = rawImages ?? images.compactMap{Data(base64Encoded:$0.data)}
        guard rawImages != nil || localImages.count==images.count else{providerError="图片编码无效；附件仍保留。";return .notDispatched}
        do{for file in files where NexusVisionInput.imageFile(file){localImages.append(try NexusVisionInput.normalize(file.data))}}
        catch{providerError=error.localizedDescription;return .notDispatched}
        let stageClient=client,targetEndpoint=provider(providerId)?.base_url ?? "",turn=requestID ?? UUID()
        providerTurns[providerId]=turn;providerStreaming[providerId]=true
        let plan:NexusVisionTurnPlan
        do{plan=try await NexusVisionInput.prepare(localImages,client:stageClient,agent:"provider:"+providerId,session:sid,stillCurrent:{self.serverURL==targetServer && self.cookie==targetCookie && self.providerCurrentSession[providerId]==sid && self.providerTurns[providerId]==turn && (self.provider(providerId)?.base_url ?? "")==targetEndpoint && self.chatPrivacyPermits("provider:"+providerId,sid) && self.authenticated && !self.locked},progress:{n,total in self.providerPendingStatus[providerId]="正在上传图片 \(n)/\(total)"})}
        catch{
            if providerTurns[providerId]==turn {providerStreaming[providerId]=false;providerPendingStatus[providerId]="";providerError=error.localizedDescription}
            return .notDispatched
        }
        guard !Task.isCancelled,serverURL==targetServer,cookie==targetCookie,providerCurrentSession[providerId]==sid,providerTurns[providerId]==turn,(provider(providerId)?.base_url ?? "")==targetEndpoint,chatPrivacyPermits("provider:"+providerId,sid),!locked else{if providerTurns[providerId]==turn{providerStreaming[providerId]=false;providerPendingStatus[providerId]=""};return .notDispatched}
        if let scope=effectiveScope,!scope.matches(providerId,selectedModel,targetEndpoint,in:self) {
            providerStreaming[providerId]=false;providerPendingStatus[providerId]="";providerError="共享授权已变化，消息未发送。";return .notDispatched
        }
        providerMessages[providerId, default: []].append(ChatMessage(role: "user", text: localText, localImages: localImages, delivery:.init(requestID:turn.uuidString)))
        if consumeComposer { setProviderDraft("", for: providerId) }
        providerStreaming[providerId] = true
        providerPendingText[providerId] = ""
        providerLiveTools[providerId]=NexusLiveToolLog(session:sid)
        providerPendingStatus[providerId] = "正在思考…"
        Haptics.impact()
        var payload: [String: Any] = ["text": sendText, "auto_title_text":trimmed, "expected_route":["provider":providerId,"model":selectedModel,"base_url":targetEndpoint]]
        if let scope=effectiveScope {
            payload["shared_scope"] = scope.payload
            if scope.scopeVersion==3 { payload["allow_text_tool_fallback"] = true }
            if !scope.instructions.isEmpty { payload["system"] = scope.instructions }
        }
        payload.merge(plan.fields){_,new in new}
        providerTurns[providerId] = turn
        payload["request_id"] = turn.uuidString
        let body = jsonBody(payload)
        var finished = false
        var hasCompleteReply=false
        var preflightRejected=false
        var streamError: String?
        do {
            try await streamSSE(path: "api/chat/sessions/\(enc(sid))/messages", body: body,boundClient:stageClient) { ev in
                guard providerTurns[providerId] == turn, !finished, authenticated, !locked, serverURL==targetServer,cookie==targetCookie,providerCurrentSession[providerId]==sid,chatPrivacyPermits("provider:"+providerId,sid) else { return }
                switch ev.type {
                case "status":
                    providerPendingStatus[providerId] = activityLabel(ev.stage)
                case "delta":
                    if ev.reasoning != true,let text=ev.text,!text.isEmpty { providerMessages[providerId,default:[]].noteConsumed(turn.uuidString);providerPendingText[providerId, default: ""] += text; providerPendingStatus[providerId] = "" }
                case "tool":
                    if ev.phase == "started" { onToolDispatch?(ev.name ?? "工具") }
                    let toolName=ev.name ?? "工具"
                    let label:String
                    switch ev.phase {
                    case "started":label="正在调用 "+toolName
                    case "pending_confirmation":label="待你确认 · "+toolName
                    case "submitted":label="任务已提交，等待执行 · "+toolName
                    case "failed":label="工具失败 · "+toolName
                    case "interrupted":label="本机调用已中断"
                    case "completed":label="工具完成 · "+toolName
                    default:label="工具状态未确认"
                    }
                    providerPendingStatus[providerId] = label
                    providerLiveTools[providerId,default:NexusLiveToolLog(session:sid)].record(NexusToolTimeline.phase(toolName,ev.phase),textCount:(providerPendingText[providerId] ?? "").count,name:toolName,phase:ev.phase)
                case "done":
                    finished = true
                    let answer = NexusFinalReplyText.resolve(structured:ev.messageText,plain:ev.text,streamed:providerPendingText[providerId] ?? "")
                    hasCompleteReply = !answer.isEmpty
                    if hasCompleteReply {providerMessages[providerId,default:[]].noteConsumed(turn.uuidString)}
                    providerMessages[providerId, default: []].append(ChatMessage(role: "assistant", text: answer.isEmpty ? "（本轮未产生文本）" : answer, model: ev.messageModel,publicReceipt:NexusToolTimeline.receipt(ev.public_receipt,events:providerLiveTools[providerId]?.events ?? []),delivery:.init(requestID:turn.uuidString,initiated:false,consumed:hasCompleteReply)))
                    if let u = ev.usage { providerUsage[providerId] = u }
                    providerPendingText[providerId] = ""
                    providerPendingStatus[providerId] = ""
                    providerStreaming[providerId] = false
                case "error":
                    streamError = ev.messageText ?? ev.text ?? "运行失败"
                    providerPendingStatus[providerId] = "错误：\(streamError ?? "运行失败")"
                default:
                    break
                }
            }
            guard providerTurns[providerId] == turn,serverURL==targetServer,cookie==targetCookie,providerCurrentSession[providerId]==sid else { return .needsReview }
            if !finished && providerStreaming[providerId] == true {
                let partial = providerPendingText[providerId] ?? ""
                if let err = streamError {
                    providerError = err
                } else if !partial.isEmpty {
                    providerMessages[providerId, default: []].append(ChatMessage(role: "assistant", text: partial, interrupted: true))
                } else {
                    providerError = "连接已结束，请刷新会话核实回复。未重复发送。"
                }
            }
        } catch {
            guard providerTurns[providerId] == turn,serverURL==targetServer,cookie==targetCookie,providerCurrentSession[providerId]==sid else { return .needsReview }
            if providerStreaming[providerId] == true {
                let partial = providerPendingText[providerId] ?? ""
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                if !partial.isEmpty {
                    providerMessages[providerId, default: []].append(ChatMessage(role: "assistant", text: partial, interrupted: true))
                }
                providerError = msg
            }
            if error is NexusSessionBusyRejection {
                preflightRejected=true
                providerMessages[providerId]?.removeAll{ $0.role=="user" && $0.delivery?.sameRequest(turn.uuidString)==true }
                if consumeComposer,!trimmed.isEmpty {
                    let newer=providerDraft(for:providerId)
                    setProviderDraft(trimmed+(newer.isEmpty ? "" : "\n\n"+newer),for:providerId)
                }
            }
            if let e = error as? APIError {
                if e.statusCode == 401 {handleUnauthorized()}
                if e.statusCode == 400, let message=e.errorDescription, (message.contains("供应商明确声明此模型不支持") || message.contains("本轮授权资料和问题无法完整放入上下文")) {preflightRejected=true}
            }
        }
        providerPendingText[providerId] = ""
        providerPendingStatus[providerId] = ""
        providerStreaming[providerId] = false
        if finished && streamError == nil { Haptics.success() }
        await loadProviderSessions(providerId)
        if preflightRejected {return .notDispatched}
        return finished && hasCompleteReply && streamError == nil ? .completed : .needsReview
    }

    private func providerCanInlineFile(_ file:PendingAttachment)->Bool {
        let ext=(file.name as NSString).pathExtension.lowercased()
        let types:Set<String>=["txt","md","markdown","json","csv","yml","yaml","xml","html","htm","log","swift","py","js","ts","tsx","jsx","sh","sql","toml","ini","conf","css"]
        return (types.contains(ext) || file.mimeType.hasPrefix("text/") || file.mimeType=="application/json") && String(data:file.data,encoding:.utf8) != nil
    }


    public func stopProvider(_ providerId: String) async {
        guard let sid = providerCurrentSession[providerId], providerStreaming[providerId] == true else { return }
        guard let turn = providerTurns[providerId] else { return }
        let originServer=serverURL
        providerTurns[providerId] = nil; providerPendingStatus[providerId] = "正在确认取消…"; Haptics.impact()
        defer {
            if serverURL==originServer,providerCurrentSession[providerId]==sid,providerTurns[providerId]==nil {
                providerStreaming[providerId] = false; providerPendingText[providerId] = ""; providerPendingStatus[providerId] = ""
            }
        }
        do {
            let (data,_) = try await client.raw("api/chat/sessions/\(enc(sid))/stop",method:"POST",
                body:jsonBody(["request_id":turn.uuidString]),timeout:5.5)
            let ack = try JSONDecoder().decode(SharedStopAck.self,from:data)
            if !ack.confirmed(turn),serverURL==originServer,providerCurrentSession[providerId]==sid,providerTurns[providerId]==nil { providerError = "已停止等待，服务器取消尚未确认。" }
        } catch {
            if serverURL==originServer,providerCurrentSession[providerId]==sid,providerTurns[providerId]==nil { providerError = "已停止等待，服务器取消尚未确认。" }
        }
    }

    // MARK: 供应商管理
    public func createProvider(name: String, baseURL: String, apiKey: String, models: [String], selectedModel: String?, id: String? = nil) async -> String? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return "请填写名称" }
        guard b.hasPrefix("http://") || b.hasPrefix("https://") else { return "Base URL 需以 http:// 或 https:// 开头" }
        var payload: [String: Any] = ["name": n, "base_url": b]
        if let id, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { payload["id"] = id.trimmingCharacters(in: .whitespacesAndNewlines) }
        if !apiKey.isEmpty { payload["api_key"] = apiKey }
        if !models.isEmpty { payload["models"] = models }
        if let selectedModel, !selectedModel.isEmpty { payload["selected_model"] = selectedModel }
        do {
            let _: ProviderResponse = try await decode(ProviderResponse.self, path: "api/providers", method: "POST", payload: payload)
            _ = await fetchProviders()
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func updateProvider(id: String, name: String, baseURL: String, apiKey: String?, models: [String], selectedModel: String?, enabled: Bool) async -> String? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return "请填写名称" }
        guard b.hasPrefix("http://") || b.hasPrefix("https://") else { return "Base URL 需以 http:// 或 https:// 开头" }
        var payload: [String: Any] = ["name": n, "base_url": b, "models": models, "enabled": enabled]
        if let apiKey { payload["api_key"] = apiKey }
        if let selectedModel, !selectedModel.isEmpty { payload["selected_model"] = selectedModel }
        do {
            let _: ProviderResponse = try await decode(ProviderResponse.self, path: "api/providers/\(enc(id))", method: "PATCH", payload: payload)
            _ = await fetchProviders()
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func deleteProvider(id: String) async -> String? {
        do {
            _ = try await client.raw("api/providers/\(enc(id))", method: "DELETE")
            _ = await fetchProviders()
            if case .provider(let current) = selectedEngine, current == id {
                selectedEngine = .provider("deepseek")
            }
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func testProvider(id: String) async -> (ok: Bool, message: String) {
        do {
            let r: ProviderTestResponse = try await decode(ProviderTestResponse.self, path: "api/providers/\(enc(id))/test", method: "POST", payload: [:])
            _ = await fetchProviders()
            if r.ok == true {
                let latency = r.latency_ms.map { " · \($0) ms" } ?? ""
                let models = r.models.map { " · \($0.count) 个模型" } ?? ""
                return (true, "连接成功\(latency)\(models)")
            }
            return (false, r.error?.isEmpty == false ? (r.error ?? "连接失败") : "连接失败")
        } catch {
            if let e = error as? APIError, e.statusCode == 401 { handleUnauthorized() }
            return (false, (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    public func syncProviderModels(id: String) async -> (ok: Bool, message: String) {
        do {
            let r: ProviderTestResponse = try await decode(ProviderTestResponse.self, path: "api/providers/\(enc(id))/sync-models", method: "POST", payload: [:])
            _ = await fetchProviders()
            if r.ok == true {
                let count = r.models?.count
                return (true, "已同步\(count.map { " \($0) 个" } ?? "")模型")
            }
            return (false, r.error?.isEmpty == false ? (r.error ?? "同步失败") : "同步失败")
        } catch {
            if let e = error as? APIError, e.statusCode == 401 { handleUnauthorized() }
            return (false, (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }
}
