import Foundation

extension AppModel {
    private func enc(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    /// 拉取 Dot 状态 / 简报 / 记忆 / 当前会话消息。记忆只在内存与界面展示，不打印、不落盘。
    public func fetchDot() async {
        await refreshDot()
    }

    public func refreshDot() async {
        guard authenticated, !locked, !dotRefreshing, !dotStreaming else { return }
        dotRefreshing = true
        defer { dotRefreshing = false }
        var errors: [String] = []
        do {
            let s: DotStatus = try await client.decode(DotStatus.self, path: "api/dot/status")
            dotStatus = s
            if let e = s.error, !e.isEmpty { errors.append(e) }
            if !dotStreaming && !dotPreparing, let id = s.session_id, !id.isEmpty {
                if dotSessionId != id { stashDotDraft(dotSessionId,switching:true); dotCompletionStamp = nil }
                dotSessionId = id
            }
            if dotMemory == nil { dotMemory = s.memory }
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            errors.append("Dot 状态：\(e.errorDescription ?? "读取失败")")
        } catch {
            errors.append("Dot 状态：读取失败")
        }
        if let sid = dotSessionId, !sid.isEmpty {
            await loadDotMessages(sid)
        } else {
            dotMessages = []
        }
        dotLoaded = true
        guard authenticated, !locked else { return }
        do {
            let b: DotBriefing = try await client.decode(DotBriefing.self, path: "api/dot/briefing")
            dotBriefing = b
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            errors.append("Briefing：\(e.errorDescription ?? "读取失败")")
        } catch {
            errors.append("Briefing：读取失败")
        }
        do {
            let m: DotMemory = try await client.decode(DotMemory.self, path: "api/dot/memory")
            dotMemory = m
        } catch {
            if dotMemory == nil { dotMemory = dotStatus?.memory }
        }
        if !errors.isEmpty && !dotStreaming { dotCompletionStamp = nil; dotError = errors.joined(separator: "；") }
    }

    public func refreshDotBriefingOnly() async {
        guard authenticated, !locked, !dotStreaming else { return }
        if let b: DotBriefing = try? await client.decode(DotBriefing.self, path: "api/dot/briefing") {
            dotBriefing = b
        }
        if let s: DotStatus = try? await client.decode(DotStatus.self, path: "api/dot/status") {
            dotStatus = s
            
        }
    }

    public func refreshVisibleDotHistory() async {
        guard authenticated,!locked,!dotStreaming else{return}
        if let sid=dotSessionId { await loadDotMessages(sid,manual:true) }
        else { await refreshDot() }
    }
    public func loadDotMessages(_ sid: String, manual:Bool=false) async {
        guard !sid.isEmpty, dotSessionId == sid else { return }
        guard chatPrivacyPermits("hermes", sid) else { if !dotStreaming { dotMessages = [] }; return }
        restoreDotDraft(sid)
        let bound=client
        guard historyLoginMatches(bound) else {return}
        do {
            let r: MessagesResponse = try await bound.decode(MessagesResponse.self, path: "api/agents/hermes/sessions/\(enc(sid))/messages")
            guard historyLoginMatches(bound),r.agent=="hermes",r.session_id==sid,dotSessionId == sid, !dotStreaming, chatPrivacyPermits("hermes", sid) else { return }
            let incoming: [ChatMessage] = (r.messages ?? []).compactMap { $0.presentedMessage }
            // Do not rebuild identical rows or erase a just-sent optimistic turn while storage catches up.
            guard incoming.count >= dotMessages.count || dotMessages.isEmpty else { return }
            let previous = dotMessages
            dotMessages = incoming.enumerated().map { idx, row in
                if previous.indices.contains(idx), previous[idx].role == row.role, previous[idx].text == row.text,
                   previous[idx].attachments == row.attachments, previous[idx].unavailableImage == row.unavailableImage,
                   (previous[idx].id == row.id || !previous[idx].localImages.isEmpty) { return previous[idx] }
                return row
            }
            if incoming.last?.role == "assistant", manual || incoming.count > previous.count { dotError = nil }
            else if manual { dotError="已刷新会话，暂未看到新的回复。没有重新发送。" }
        } catch let e as APIError {
            if historyLoginMatches(bound), e.statusCode == 401 { handleUnauthorized() }
        } catch {}
    }

    @discardableResult
    public func newDotSession(title: String? = nil) async -> String? {
        let initial=dotSessionId,bound=client,run=dotRun
        var payload: [String: Any] = [:]
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { payload["title"] = title }
        do {
            let r: DotSessionResponse = try await decode(DotSessionResponse.self, path: "api/dot/sessions", method: "POST", payload: payload)
            try Task.checkCancellation()
            guard historyLoginMatches(bound),dotSessionId==initial,dotRun==run else{return "会话或登录已变化，本轮未发送"}
            guard let s = r.session, let sid = s.id, !sid.isEmpty else { return "服务端未返回 Dot 会话" }
            stashDotDraft(dotSessionId,switching:true)
            dotCompletionStamp = nil
            dotSessionId = sid
            dotMessages = []
            dotError = nil
            if !dotPreparing { await refreshDot() }
            return nil
        } catch {
            if Task.isCancelled || !historyLoginMatches(bound) || dotSessionId != initial || dotRun != run { return "会话或登录已变化，本轮未发送" }
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            dotError = msg
            return msg
        }
    }

    public func sendDot(_ text: String, photos: [Data] = [], files: [PendingAttachment] = [], requestID: UUID? = nil, consumeComposer: Bool = true, onToolDispatch: ((String) -> Void)? = nil) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let draftEpoch=dotDraftEpoch
        let sentPhotoSlots=consumeComposer && dotPhotos==photos ? Set(dotPhotoSlotIDs):Set<UUID>()
        guard chatPrivacyPermits("hermes", dotSessionId) else { return }
        guard !Task.isCancelled, !trimmed.isEmpty || !photos.isEmpty || !files.isEmpty else { return }
        guard !dotStreaming,!dotPreparing else {
            if consumeComposer {dotError="上一轮还在运行，原输入保留。"}
            return
        }
        if authenticated,!locked,consumeComposer,requestID==nil,photos.isEmpty,files.isEmpty {
            if ["查看模型供应商","查看供应商设置","查看已配置供应商"].contains(trimmed) {
                let rows=providers.map{p in p.name+"："+(p.isConfigured && p.isEnabled ? "已配置并启用（连接状态未在此验证）":"未启用或未配置")}
                NexusDotSettingsInbox.shared.notice=rows.isEmpty ? "当前服务器没有返回可确认的供应商目录。":rows.joined(separator:"\n")
                if dotDraftEpoch==draftEpoch && dotDraft.trimmingCharacters(in:.whitespacesAndNewlines)==trimmed{dotDraft=""}
                return
            }
            if ["确认设置","应用设置","确认应用设置","取消设置","拒绝设置"].contains(trimmed) {
                let inbox=NexusDotSettingsInbox.shared
                if ["取消设置","拒绝设置"].contains(trimmed) {inbox.discard();inbox.notice="本次设置提案已取消，没有更改。"}
                else if !inbox.hasPending {inbox.notice="没有等待确认的设置提案。"}
                else {await inbox.approve(self)}
                if dotDraftEpoch==draftEpoch && dotDraft.trimmingCharacters(in:.whitespacesAndNewlines)==trimmed {dotDraft=""}
                return
            }
        }
        // Only direct owner input enters this typed local settings command path.
        // No assistant message, recovered history, or incoming tool text can execute a write.
        if authenticated,!locked,photos.isEmpty,files.isEmpty,consumeComposer,requestID==nil,
           let receipt=NexusDotSettings.direct(trimmed) {
            NexusDotSettingsInbox.shared.discard()
            NexusDotSettingsInbox.shared.notice=receipt
            if dotDraftEpoch==draftEpoch && dotDraft.trimmingCharacters(in:.whitespacesAndNewlines)==trimmed{dotDraft=""}
            return
        }
        if !consumeComposer && requestID != nil && NexusDotSettings.proposalIntent(trimmed) != nil {
            // Voice/session-generated turns are ordinary chat; settings writes require direct owner UI input.
        } else if NexusDotSettings.proposalIntent(trimmed) != nil,photos.isEmpty,files.isEmpty {
            NexusDotSettingsInbox.shared.discard()
            guard authenticated,!locked else{return}
        }
        let run = requestID ?? UUID()
        dotRun = run
        dotCompletionStamp = nil
        dotPreparing = true
        dotError = nil
        let route = dotRoute
        let job = Task { await performDot(trimmed, photos:photos, files:files, run:run, route:route, consumeComposer:consumeComposer, draftEpoch:draftEpoch,sentPhotoSlots:sentPhotoSlots, allowSettingsProposal:requestID==nil, onToolDispatch:onToolDispatch) }
        dotJob = job
        await job.value
    }

    private func performDot(_ trimmed:String, photos:[Data], files:[PendingAttachment], run:UUID, route:RouteChoice, consumeComposer:Bool, draftEpoch:UUID,sentPhotoSlots:Set<UUID>, allowSettingsProposal:Bool, onToolDispatch:((String) -> Void)?) async {
        defer {
            if run == dotRun {
                dotPreparing = false; dotStreaming = false; dotJob = nil
                dotPendingText = ""; dotPendingStatus = ""; dotSteps=[]; dotStepTextOffsets=[]; dotLiveToolEvents=[]
            }
        }
        let originClient=client
        guard run == dotRun, historyLoginMatches(originClient) else { return }
        if dotSessionId == nil || dotSessionId?.isEmpty == true {
            if let err = await newDotSession() { dotError = err; return }
        }
        guard run == dotRun,historyLoginMatches(originClient) else { return }
        guard let sid = dotSessionId, !sid.isEmpty else {
            dotError = "Dot 会话尚未就绪"
            return
        }
        guard chatPrivacyPermits("hermes", sid) else { return }
        var visualPhotos=photos
        do {
            for file in files where NexusVisionInput.imageFile(file) {visualPhotos.append(try NexusVisionInput.normalize(file.data))}
        }catch{dotError=error.localizedDescription;return}
        let vision:NexusVisionTurnPlan
        do {
            vision=try await NexusVisionInput.prepare(visualPhotos,client:originClient,agent:"hermes",session:sid,stillCurrent:{
                run==dotRun && historyLoginMatches(originClient) && dotSessionId==sid && chatPrivacyPermits("hermes",sid)
            },progress:{n,total in dotPendingStatus="正在上传图片 \(n)/\(total)"})
        }catch{
            guard run==dotRun,historyLoginMatches(originClient),dotSessionId==sid else{return}
            dotError=error.localizedDescription;return
        }
        var uploaded: [AttachmentItem] = []
        for file in files where !NexusVisionInput.imageFile(file) {
            do {
                let item = try await originClient.uploadAttachment(agent: "hermes", sid: sid, name: file.name,
                                                             mimeType: file.mimeType, data: file.data)
                guard let ref = item.ref, !ref.isEmpty else {
                    dotError = "附件未返回引用，请重新选择。"
                    return
                }
                guard run==dotRun,historyLoginMatches(originClient),dotSessionId==sid,chatPrivacyPermits("hermes",sid) else{return}
                uploaded.append(item)
            } catch {
                guard run == dotRun else { return }
                dotError = "附件上传失败，请重试。"
                return
            }
        }
        guard run == dotRun,historyLoginMatches(originClient),dotSessionId==sid,chatPrivacyPermits("hermes",sid) else{return}
        let refs = uploaded.compactMap { $0.ref }
        let settingIntent=allowSettingsProposal && visualPhotos.isEmpty && files.isEmpty ? NexusDotSettings.proposalIntent(trimmed):nil
        let settingFence=settingIntent != nil ? NexusDotSettingsInbox.shared.bind(self):nil
        let instruction:String
        var notificationPolicy:NexusDotNotificationPolicy?
        if let intent=settingIntent {
            if NexusDotNotificationPolicy.wanted(intent) {
                do {
                    let policy=try await client.decode(NexusDotNotificationPolicy.self,path:"api/nexus/notification-policy")
                    guard settingFence==NexusDotSettingsInbox.shared.bind(self),run==dotRun,
                          authenticated,!locked,dotSessionId==sid else{return}
                    guard policy.error==nil,policy.compare_and_swap==true else {
                        NexusDotSettingsInbox.shared.notice="服务器通知策略未启用可核实的原值校验，只能读取；未修改。"
                        return
                    }
                    notificationPolicy=policy
                } catch {
                    guard settingFence==NexusDotSettingsInbox.shared.bind(self),run==dotRun else{return}
                    NexusDotSettingsInbox.shared.notice="当前服务器通知策略无法读取；未修改。"
                    return
                }
            }
            instruction = #"用户明确请求本机设置提案，不要调用外部工具，不要改变服务器或权限。只返回 JSON 对象 {"nexus_settings_proposal":[{"key":"注册项 key","value":"合法字符串值"}]}，至多8项；不能执行。"# + "\n用户目标：" + intent + "\n当前允许提案的注册项及实际读取值（仅此范围）：" + (notificationPolicy?.schema ?? NexusDotSettings.schema())
        } else {instruction=trimmed}
        let content = ([instruction] + refs).filter { !$0.isEmpty }.joined(separator: "\n\n")
        let baseline = dotMessages.count
        dotMessages.append(ChatMessage(role: "user", text: trimmed, attachments: uploaded, localImages: visualPhotos, delivery:.init(requestID:run.uuidString)))
        var removedFiles:[PendingAttachment]=[],removedPhotos:[Data]=[]
        if consumeComposer {
            let sentIDs=Set(files.map(\.id));removedFiles=dotFiles.filter{sentIDs.contains($0.id)};dotFiles.removeAll{sentIDs.contains($0.id)}
            removedPhotos=zip(dotPhotoSlotIDs,dotPhotos).filter{sentPhotoSlots.contains($0.0)}.map{$0.1}
            dotPhotos=zip(dotPhotoSlotIDs,dotPhotos).filter{!sentPhotoSlots.contains($0.0)}.map{$0.1}
            if dotDraftEpoch==draftEpoch && dotDraft.trimmingCharacters(in:.whitespacesAndNewlines) == trimmed {dotDraft=""}
            discardStoredDotDraft(sid)
        }
        let consumedEpoch=dotDraftEpoch
        dotPreparing = false
        dotStreaming = true
        dotPendingText = ""
        dotSteps = []; dotStepTextOffsets = []; dotLiveToolEvents=[]
        dotPendingStatus = "正在思考…"
        dotError = nil
        Haptics.impact()
        var accepted = false
        var definitelyRejected = false
        var finished = false
        var streamError: String?
        var data:[String:Any] = ["text":content,"request_id":run.uuidString,"retain_history_images":!chatPrivacyProtected("hermes",sid)]
        data.merge(vision.fields){_,new in new}
        if !route.model.isEmpty {
            data["provider"] = route.provider; data["model"] = route.model; data["effort"] = route.effort
        }
        // Authorize immediately before send, after uploads and request ownership checks.
        if let pref=NexusPersonaContract.payload(server:serverURL,sessionID:sid,agent:"hermes",routed:!route.model.isEmpty,profile:Persona.read(UserDefaults.standard.data(forKey:"dot.face") ?? Data())) {
            data["persona_preferences"]=pref
        }
        let body = jsonBody(data)
        let endpoint = route.model.isEmpty ? "message":"routed-message"
        do {
            try await streamSSE(path: "api/agents/hermes/sessions/\(enc(sid))/\(endpoint)", body: body,boundClient:originClient) { ev in
                guard historyLoginMatches(originClient),chatPrivacyPermits("hermes",sid),dotSessionId==sid,run==dotRun,!finished else{return}
                if ["status","delta","tool","done","meta"].contains(ev.type){accepted=true}
                switch ev.type {
                case "delta":
                    if ev.reasoning != true, let text=ev.text,!text.isEmpty {
                        dotMessages.noteConsumed(run.uuidString)
                        dotPendingStatus = ""; dotPendingText += text
                    }
                case "status":
                    dotPendingStatus = activityLabel(ev.stage)
                case "tool":
                    let tool = ev.name ?? "工具"
                    switch ev.phase ?? "" {
                    case "started":
                        dotMessages.noteConsumed(run.uuidString)
                        dotPendingStatus = "正在调用 " + tool
                        if chatPrivacyPermits("hermes", sid), !Task.isCancelled { onToolDispatch?(tool) }
                    case "pending_confirmation": dotPendingStatus = "待你确认 · " + tool
                    case "completed": dotPendingStatus = "工具完成 · " + tool
                    case "failed": dotPendingStatus = "工具失败 · " + tool
                    case "interrupted": dotPendingStatus = "本机调用已中断 · " + tool
                    default: dotPendingStatus = "工具状态未确认 · " + tool
                    }
                    var trace=NexusLiveToolLog(records:dotSteps,offsets:dotStepTextOffsets)
                    trace.record(dotPendingStatus,textCount:dotPendingText.count)
                    dotSteps=trace.records;dotStepTextOffsets=trace.offsets
                    dotLiveToolEvents.append(.init(name:tool,phase:ev.phase ?? "unknown"))
                case "done":
                    let final = [ev.text, ev.messageText, dotPendingText].compactMap { $0 }.first(where: { !$0.isEmpty }) ?? ""
                    if !final.isEmpty {
                        finished = true
                        let rejected=NexusDotFailureNotice.matches(final)
                        if !rejected {dotMessages.noteConsumed(run.uuidString)}
                        dotMessages.append(ChatMessage(role: "assistant", text: final, model: ev.messageModel, publicReceipt:NexusToolTimeline.receipt(ev.public_receipt,events:dotLiveToolEvents), delivery:.init(requestID:run.uuidString,initiated:false,consumed:!rejected)))
                    }
                case "error":
                    streamError = ev.messageText ?? ev.text ?? "运行失败"
                    dotPendingStatus = "错误：\(streamError ?? "运行失败")"
                default:
                    break
                }
            }
        } catch {
            guard dotRun==run,historyLoginMatches(originClient),dotSessionId==sid,chatPrivacyPermits("hermes",sid),!Task.isCancelled else{return}
            if error is NexusSessionBusyRejection {
                streamError=error.localizedDescription
                definitelyRejected = !accepted
            } else if let http = (error as? APIError)?.statusCode {
                if http == 401 { handleUnauthorized(); return }
                if !route.model.isEmpty && [404,409,504].contains(http) {
                    streamError = "\(route.label) 未获确认（HTTP \(http)）。可切回「跟随 Hermes」或在首页直接使用该模型。"
                } else { streamError = "HTTP \(http) · " + error.localizedDescription }
                // Gateway timeout/connection loss can follow a successful send.
                // Only definitive client rejection restores the draft; 409 may be a duplicate.
                definitelyRejected = !accepted && [400,403,404,413,422].contains(http)

            } else if let network = error as? URLError {
                streamError = nexusStreamTransportError(network)
            } else { streamError = nexusStreamTransportError(error) }
        }
        guard historyLoginMatches(originClient),chatPrivacyPermits("hermes",sid),dotSessionId==sid,dotRun==run else{return}
        if !finished && !definitelyRejected && !visualPhotos.isEmpty {
            definitelyRejected=await NexusVisionInput.rejected(client:originClient,agent:"hermes",session:sid,request:run.uuidString)
        }
        guard historyLoginMatches(originClient),chatPrivacyPermits("hermes",sid),dotSessionId==sid,dotRun==run else{return}
        if !finished && definitelyRejected {
            if consumeComposer, dotMessages.count==baseline+1 {
                dotMessages.removeLast()
                if !trimmed.isEmpty {
                    // Never discard a follow-up typed while the rejected request was in flight.
                    if dotDraftEpoch==consumedEpoch && dotDraft.isEmpty {dotDraft=trimmed}
                    else {dotDraft=trimmed+(dotDraft.isEmpty ? "" : "\n\n"+dotDraft)}
                }
            } else if dotMessages.indices.contains(baseline){dotMessages[baseline].interrupted=true}
            if consumeComposer {
                let existing=Set(dotFiles.map(\.id));dotFiles += removedFiles.filter{!existing.contains($0.id)}
                dotPhotos += removedPhotos
            }
            dotError = (streamError ?? "服务器拒绝了请求。")+(!visualPhotos.isEmpty ? " 本轮图片已保留，可在原草稿中重试。":"")
        } else if !finished {
            // Reconcile even when a timeout occurs before the first SSE event.
            dotPendingStatus = "正在核对本轮回复…"
            if let recovered = await recoverReply(agent: "hermes", sid: sid, sent: content, baseline: baseline, requestID:run.uuidString,
                                                   stillCurrent: { self.historyLoginMatches(originClient) && self.chatPrivacyPermits("hermes",sid) && self.dotSessionId == sid && self.dotStreaming && self.dotRun == run }) {
                dotMessages = recovered
                finished = true
                streamError = nil
            } else if historyLoginMatches(originClient) && chatPrivacyPermits("hermes",sid) && dotSessionId == sid && dotRun == run {
                if !dotPendingText.isEmpty { dotMessages.append(ChatMessage(role: "assistant", text: dotPendingText, interrupted: true, delivery:.init(requestID:run.uuidString,initiated:false))) }
                dotError = streamError ?? "尚未确认服务器回复。请刷新会话；不会自动重复发送。"
            }
        }
        guard historyLoginMatches(originClient),chatPrivacyPermits("hermes",sid),dotSessionId==sid,dotRun==run else{return}
        dotPendingText = ""
        dotPendingStatus = ""
        dotStreaming = false
        if finished { Haptics.success() } else { Haptics.warning() }
        if finished && streamError == nil {
            if settingIntent != nil, let settingFence, settingFence==NexusDotSettingsInbox.shared.bind(self), !locked, chatPrivacyPermits("hermes",sid),
               let reply=dotMessages.last,reply.role=="assistant" {
                NexusDotSettingsInbox.shared.receive(reply.text,model:self,notificationPolicy:notificationPolicy)
            }
            let stamp = Date()
            dotCompletionStamp = stamp
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard let self, self.dotRun == run, self.dotSessionId == sid, self.dotCompletionStamp == stamp else { return }
                self.dotCompletionStamp = nil
            }
            if dotSessionId == sid { Task { await refreshDotBriefingOnly() } }
        }
    }

    public func stopDot() async {
        guard dotPreparing || dotStreaming else { return }
        let job = dotJob, run = dotRun, sid = dotSessionId, sent = dotStreaming
        dotRun = UUID()
        dotCompletionStamp = nil
        let stopped = dotRun
        dotJob = nil
        if !dotPendingText.isEmpty { dotMessages.append(ChatMessage(role:"assistant",text:dotPendingText,interrupted:true)) }
        dotPreparing = false; dotStreaming = false; dotPendingStatus = ""; dotPendingText = ""
        Haptics.impact()
        defer { job?.cancel() }
        guard sent, let sid else { return }
        do {
            let path = "api/agents/hermes/sessions/\(enc(sid))"
            let (data, _) = try await client.raw(path + "/stop",method:"POST",body:jsonBody(["request_id":run.uuidString]),timeout:4)
            var receipt = (try JSONSerialization.jsonObject(with:data)) as? [String:Any] ?? [:]
            // Do not treat HTTP 2xx or a pending request as a confirmed cancellation.
            for _ in 0..<1 {
                guard dotRun == stopped && dotSessionId == sid else { return }
                if receipt["terminal"] as? Bool == true { break }
                try? await Task.sleep(nanoseconds: 250_000_000)
                let (statusData, _) = try await client.raw(path + "/turn-status?request_id=" + run.uuidString, timeout:1.5)
                receipt = (try JSONSerialization.jsonObject(with:statusData)) as? [String:Any] ?? [:]
            }
            guard dotRun == stopped && dotSessionId == sid else { return }
            switch receipt["status"] as? String {
            case "cancelled": dotError = nil
            case "completed": dotError = "停止请求到达时，本轮已完成。请查看会话历史。"
            case "stop_acknowledged": dotError = "服务器已接受停止请求，尚未确认取消完成。"
            default: dotError = "已停止本地等待，服务器尚未确认取消。"
            }
        } catch {
            if dotRun == stopped && dotSessionId == sid { dotError = "已停止本地等待，服务器未确认取消。" }
        }
    }
}


extension AppModel {
    var currentDotMood: DotMood {
        let active = dotStreaming || dotPreparing
        let drafting = !active && !dotDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let completed = !active && dotCompletionStamp != nil
        let approval: Bool
        if let sid = dotSessionId {
            approval = attention.contains { item in
                guard item.need_user == true, item.kind?.lowercased() == "approval",
                      let target = item.target, ["session", "chat"].contains(target.type),
                      ["hermes", "dot"].contains(target.agent ?? "hermes") else { return false }
                return target.id == sid
            }
        } else { approval = false }
        return DotMood.resolve(active: active, status: dotPendingStatus, error: dotError,
                               online: dotStatus?.online, drafting: drafting,
                               completed: completed, requiresApproval: approval)
    }
}
