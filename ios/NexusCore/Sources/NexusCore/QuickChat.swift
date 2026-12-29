import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import PhotosUI
#endif

struct QuickRoutePreference:Codable,Equatable {
    let provider:String
    let model:String
    let effort:String
}

struct QuickThread: Identifiable {
    var id = UUID()
    var rows = [ChatMessage]()
    var draft = ""
    var pinned = false
    var archived = false
    var title = ""
    var lastProvider = ""
    var lastProviderEndpointHash:String?
    var historyFloor:UUID?
    var temporary = false
    var attachedImages = [Data]()
    var failedText: String?
    var failedAttachments = [Data]()
    var routePreference:QuickRoutePreference?
    var name: String {
        if !title.isEmpty {return title}
        let enabled=UserDefaults.standard.object(forKey:"nexus.autoQuickTitle") as? Bool ?? true
        guard enabled,let text=rows.first(where:{$0.role=="user" && !$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty})?.text else {return "新对话"}
        let sensitive = #"(?i)(-----BEGIN [A-Z ]*PRIVATE KEY-----|(?:password|密码|密钥|secret|api[_ -]?key|token)\s*[:=]|\b(?:sk-|ghp_|github_pat_)\S+)"#
        if text.range(of:sensitive,options:.regularExpression) != nil {return "新对话"}
        return NexusQuickTitle.make(text)
    }
}
/// This is a local gateway receipt, not a promise about provider-side execution or billing.
private struct QuickGatewayReceipt:Decodable {
    let request_id:String
    let session_id:String
    let gateway_state:String
    let terminal:Bool
    func matches(_ watch:QuickStopWatch)->Bool {
        request_id.lowercased()==watch.id.uuidString.lowercased() && session_id==watch.remote
    }
}
struct QuickStopWatch:Identifiable {
    let id:UUID
    let remote:String
    let thread:UUID
    let server:String
    let owner:String
    var state="unknown"
    var checking=true
    var terminal:Bool { ["not_dispatched","gateway_stopped","gateway_closed","completed"].contains(state) }
    var detail:String {
        switch state {
        case "not_dispatched":return "本轮未转发给模型。"
        case "gateway_stopped":return "天枢服务器已停止本轮连接；供应商最终计费未确认。"
        case "completed":return "本轮在停止前已经生成完毕；停止不撤销已发生的用量。"
        case "gateway_closed":return "本轮服务器连接已结束；未确认供应商是否继续处理或计费。"
        case "running":return "服务器仍在处理，可以再次请求停止。"
        case "stopping":return "服务器正在结束本轮，最终计费尚未确认。"
        default:return "尚未收到本轮服务器回执；不要直接重发同一问题。可重新核对。"
        }
    }
}
@MainActor final class QuickStore: ObservableObject {
    var inlineDraftEpoch=UUID()
    @Published var expertSelection:NexusExpertActivation?
    @Published var current = QuickThread() { didSet {if oldValue.id != current.id {expertSelection=nil};if oldValue.draft != current.draft {inlineDraftEpoch=UUID()};scheduleSave()} }
    @Published var history = [QuickThread]() { didSet { scheduleSave() } }
    @Published var provider = ""
    @Published var model = ""
    @Published var effort = ""
    @Published var pending = ""
    @Published var liveTools=NexusLiveToolLog()
    @Published var status = ""
    @Published var busy = false
    @Published var error: String?
    @Published var skills = [NexusLocalSkill]()
    @Published var sharedScope: SharedScope?
    private var scopeByThread=[UUID:SharedScope]()
    private var imageSlotIDs:[UUID]=[]
    @Published var images = [Data]() { didSet {
        imageSlotIDs=NexusDraftImageSlot.keys(old:oldValue,oldKeys:imageSlotIDs,new:images)
        scheduleSave()
    } }
    var imageSlots:[NexusDraftImageSlot] {
        images.enumerated().compactMap{ index, data in
            guard imageSlotIDs.indices.contains(index) else{return nil}
            return NexusDraftImageSlot(id:imageSlotIDs[index],index:index,data:data)
        }
    }
    @Published var caps = [String:[String:[String]]]()
    @Published var failed: String? { didSet { scheduleSave() } }
    @Published var archiveWarning: String?
    var failedImages = [Data]() { didSet { scheduleSave() } }
    var sid: String?
    private var activeClient:APIClient?
    private var activeRoute:QuickRoutePreference?
    @Published private(set) var stopWatches:[QuickStopWatch]=[]
    var run = UUID()
    private var archiveURL: URL?
    private var archiveServer: String?
    func ownsSyncArchive(_ server:String)->Bool{archiveServer==server && archiveURL != nil}
    private var restoring = false
    private var saveJob: Task<Void,Never>?
    @Published private(set) var historyLoading=false
    private var historyLoadToken=UUID()
    private var requestedArchiveServer:String?
    func activateHistory(_ server: String) async {
        if archiveServer == server{return}
        if historyLoading && requestedArchiveServer==server {
            while historyLoading && requestedArchiveServer==server && !Task.isCancelled {
                try? await Task.sleep(nanoseconds:30_000_000)
            }
            return
        }
        guard !busy else{return}
        saveJob?.cancel();restoring=true
        let token=UUID();historyLoadToken=token;requestedArchiveServer=server;historyLoading=true
        archiveServer=nil;archiveURL=nil;scopeByThread.removeAll()
        current=QuickThread();history=[];images=[];failed=nil;failedImages=[];sharedScope=nil
        restoreRoute(nil)
        defer {
            if historyLoadToken==token {restoring=false;historyLoading=false;requestedArchiveServer=nil}
        }
        do {
            // Read/decode the potentially 64MB local archive away from the UI actor.
            let loaded=try await Task.detached(priority:.utility){
                let url=try QuickArchive.url(for:server)
                return (url,try QuickArchive.load(url))
            }.value
            guard historyLoadToken==token,requestedArchiveServer==server else{return}
            if let snapshot=loaded.1 {
                current=snapshot.current;history=snapshot.history;images=snapshot.images
                failed=snapshot.failed;failedImages=snapshot.failedImages
                restoreRoute(current.routePreference)
            }
            archiveServer=server;archiveURL=loaded.0;archiveWarning=nil
        } catch {
            guard historyLoadToken==token,requestedArchiveServer==server else{return}
            archiveServer=server;archiveWarning="本机历史读取失败，旧档案未覆盖。"
        }
    }
    func scheduleSave() {
        guard !restoring, let url = archiveURL else { return }
        saveJob?.cancel()
        saveJob = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds:350_000_000)
            guard let self, !Task.isCancelled, self.archiveURL == url else { return }
            do {
                try QuickArchive.save(url,current:self.current,history:self.history,images:self.images,failed:self.failed,failedImages:self.failedImages)
                self.archiveWarning = nil
            } catch { self.archiveWarning = "本机历史暂未保存（空间、文件保护或容量限制），旧记录仍保留。" }
        }
    }
    func clearHistory() {
        guard !historyLoading,!busy, !([current] + history).contains(where: { !privacyPermits($0) }) else { archiveWarning = "先解锁受保护的对话，再清除本机历史。"; return }
        saveJob?.cancel()
        restoring = true; defer { restoring = false }
        if let url = archiveURL {
            do { if FileManager.default.fileExists(atPath:url.path) { try FileManager.default.removeItem(at:url) } }
            catch { archiveWarning = "删除本机历史失败"; return }
        }
        current = QuickThread();history = [];images = [];failed = nil;failedImages = [];sharedScope = nil;scopeByThread.removeAll();archiveWarning = nil
    }
    func hasHistory(for server: String) -> Bool { archiveServer == server }
    func privacyKey(_ thread: QuickThread) -> String? {
        guard let server = archiveServer else { return nil }
        return NexusChatPrivacyKey.make(server: server, scope: "quick", session: thread.id.uuidString)
    }
    func privacyPermits(_ thread: QuickThread) -> Bool {
        guard let key = privacyKey(thread) else { return archiveServer == nil && thread.rows.isEmpty }
        return NexusChatPrivacy.shared.permits(key)
    }
    func privacyProtected(_ thread: QuickThread) -> Bool {
        guard let key = privacyKey(thread) else { return false }
        return NexusChatPrivacy.shared.isProtected(key)
    }

    private var activePreference:QuickRoutePreference? {
        guard !provider.isEmpty,!model.isEmpty else{return nil}
        return QuickRoutePreference(provider:provider,model:model,effort:effort)
    }
    private func restoreRoute(_ route:QuickRoutePreference?) {
        provider=route?.provider ?? "";model=route?.model ?? "";effort=route?.effort ?? ""
    }
    func selectRoute(provider:String,model:String,effort:String) {
        let route=QuickRoutePreference(provider:provider,model:model,effort:effort)
        let changed=activePreference != route
        restoreRoute(route);current.routePreference=activePreference
        if changed {sharedScope=nil}
    }
    func change(_ thread:QuickThread) {
        guard !historyLoading,!busy else { return }
        let inherited=activePreference
        if let scope=sharedScope,!scope.containsHealth{scopeByThread[current.id]=scope}
        else{scopeByThread.removeValue(forKey:current.id)}
        if scopeByThread.count>64{scopeByThread.removeAll()}
        history.removeAll { $0.id == thread.id }
        if !current.temporary && (!current.rows.isEmpty || !current.draft.isEmpty || !images.isEmpty || failed != nil) {
            var old = current
            old.routePreference=activePreference ?? old.routePreference
            old.attachedImages = images;old.failedText = failed;old.failedAttachments = failedImages
            history.insert(old,at:0)
        }
        current = thread
        current.attachedImages = []; current.failedText = nil; current.failedAttachments = []
        failed = thread.failedText; failedImages = thread.failedAttachments; error = nil; skills = []
        images = thread.attachedImages
        // Existing threads remember their own chosen route; new/legacy threads inherit
        // current default. No provider/model is silently substituted for a saved route.
        restoreRoute(thread.routePreference ?? inherited)
        current.routePreference=activePreference
        sharedScope = scopeByThread[thread.id]
    }
    func visibleStops(_ app:AppModel)->[QuickStopWatch] {
        guard app.authenticated,!app.locked,let cookie=app.client.cookie,app.chatPrivacyPermits("quick",current.id.uuidString) else{return []}
        return stopWatches.filter{$0.server==app.serverURL && $0.owner==NexusQuickRecipient.hash(cookie) && app.chatPrivacyPermits("quick",$0.thread.uuidString) && ($0.thread==current.id || !$0.terminal)}
    }
    private func ownerMatches(_ app:AppModel,_ watch:QuickStopWatch,_ bound:APIClient)->Bool {
        app.authenticated && !app.locked && app.serverURL==watch.server && app.client.baseURL==bound.baseURL &&
            app.client.cookie==bound.cookie && app.chatPrivacyPermits("quick",watch.thread.uuidString)
    }
    func refreshStop(_ watch:QuickStopWatch,app:AppModel,requestStop:Bool) async {
        let bound=app.client
        guard let cookie=bound.cookie,NexusQuickRecipient.hash(cookie)==watch.owner,
            ownerMatches(app,watch,bound),
            let index=stopWatches.firstIndex(where:{$0.id==watch.id}),
            !stopWatches[index].terminal,!stopWatches[index].checking else{return}
        stopWatches[index].checking=true
        await reconcileStop(watch,app:app,bound:bound,requestStop:requestStop)
    }
    private func reconcileStop(_ watch:QuickStopWatch,app:AppModel,bound:APIClient,requestStop:Bool) async {
        defer {
            if let i=stopWatches.firstIndex(where:{$0.id==watch.id}) {stopWatches[i].checking=false}
        }
        let endpoint="api/chat/sessions/"+watch.remote
        // No automatic re-POST. Only the explicit stop action sends a stop once.
        for attempt in 0..<7 {
            guard !Task.isCancelled,ownerMatches(app,watch,bound) else{return}
            if attempt>0 {try? await Task.sleep(nanoseconds:UInt64(min(attempt,4))*1_000_000_000)}
            guard !Task.isCancelled,ownerMatches(app,watch,bound) else{return}
            do {
                let stop = attempt==0 && requestStop
                let path=stop ? endpoint+"/stop" : endpoint+"/turn-status?request_id="+watch.id.uuidString.lowercased()
                let data=try await NexusQuickSessionWire.request(bound,path:path,method:stop ? "POST":"GET",
                    body:stop ? app.jsonBody(["request_id":watch.id.uuidString]):nil,timeout:stop ? 5.5:4)
                let result=try JSONDecoder().decode(QuickGatewayReceipt.self,from:data)
                guard ownerMatches(app,watch,bound),result.matches(watch),
                      let i=stopWatches.firstIndex(where:{$0.id==watch.id}) else{return}
                let terminalStates=["not_dispatched","gateway_stopped","gateway_closed","completed"]
                guard result.terminal==terminalStates.contains(result.gateway_state) else{continue}
                stopWatches[i].state=result.gateway_state
                if result.terminal {
                    // Delete temporary remote history only after this precise request reached a terminal gateway state.
                    _ = try? await NexusQuickSessionWire.request(bound,path:endpoint,method:"DELETE",body:nil)
                    return
                }
            } catch {continue}
        }
    }
    func cancel(_ app:AppModel) async {
        guard busy else{return}
        let old=run,remote=sid,bound=activeClient,thread=current.id
        if app.authenticated,!app.locked,app.chatPrivacyPermits("quick",thread.uuidString),
           let bound,app.client.baseURL==bound.baseURL,app.client.cookie==bound.cookie {
            retainInterruptedReply(request:old,routeModel:activeRoute?.model)
        }
        run=UUID();sid=nil;activeClient=nil;activeRoute=nil
        busy=false;pending="";status="";Haptics.impact()
        // The main-actor send path only POSTs messages after assigning sid. Without
        // that identity, the pending local create may finish but cannot dispatch.
        guard let remote,let bound,let cookie=bound.cookie else{return}
        let watch=QuickStopWatch(id:old,remote:remote,thread:thread,server:app.serverURL,owner:NexusQuickRecipient.hash(cookie))
        stopWatches.removeAll{$0.id==old}
        stopWatches.append(watch)
        Task { @MainActor [weak self] in
            guard let self else{return}
            await self.reconcileStop(watch,app:app,bound:bound,requestStop:true)
        }
    }
    private func retainInterruptedReply(request:UUID,routeModel:String?) {
        // Preserve actual received text only for the matching visible normal turn.
        // Regeneration has not added a new user row; never attach its partial to an old turn.
        guard !pending.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              let last=current.rows.last,last.role=="user",last.delivery?.sameRequest(request.uuidString)==true else{return}
        current.rows.noteConsumed(request.uuidString)
        current.rows.append(ChatMessage(role:"assistant",text:pending,interrupted:true,model:routeModel,delivery:.init(requestID:request.uuidString,initiated:false,consumed:true)))
    }
    // Build the same bounded text projection used on the wire, including on regeneration.
    private func recentRows(regenerating: Bool)->[ChatMessage] {
        let eligible = Array(current.rows.dropLast(regenerating ? 2 : 0))
        return NexusQuickRecipient.projected(eligible,floor:current.historyFloor,turns:UserDefaults.standard.integer(forKey:"quickTurns"),id:{$0.id},text:{$0.text}).filter { $0.role == "user" || $0.role == "assistant" }
    }
    func recipient(_ app:AppModel, regenerating: Bool)->NexusQuickRecipient? {
        guard app.authenticated,!app.locked, let login=app.client.cookie,!login.isEmpty,
              let remote=app.provider(provider),remote.isConfigured,remote.isEnabled,
              (remote.models ?? []).contains(model), let base=remote.base_url,
              let parts=URLComponents(string:base), let host=parts.host,!host.isEmpty,
              parts.user==nil,parts.password==nil,parts.query==nil,parts.fragment==nil,
              ["http","https"].contains(parts.scheme?.lowercased() ?? "") else{return nil}
        let tail=recentRows(regenerating:regenerating)
        var snapshot=NexusQuickRecipient(thread:current.id,server:app.serverURL,provider:provider,model:model,base:base,ownerHash:NexusQuickRecipient.hash(login),visibleRows:tail.map(\.id),contentMarks:tail.map{NexusQuickRecipient.hash($0.role+"\n"+NexusQuickRecipient.historyText($0.text))},host:host)
        // Freeze the specific user turn the decision concerned, not just its destination.
        if regenerating,let previous=current.rows.dropLast().last {
            snapshot.outgoingMark=NexusQuickRecipient.hash(previous.id.uuidString+"\n"+previous.text)
        }else{
            snapshot.outgoingMark=NexusQuickRecipient.hash(current.draft+"\n"+imageSlotIDs.map(\.uuidString).joined(separator:","))
        }
        return snapshot
    }
    @discardableResult func selectExpert(_ profile:NexusExpertProfile, app:AppModel)->Bool {
        guard let activation=NexusExpertActivation.make(profile,app:app,q:self) else {error="先选择当前普通模型，再召唤专家。";return false}
        expertSelection=activation;return true
    }
    func send(_ app:AppModel, historyGrant: NexusQuickHistoryGrant? = nil, onToolDispatch: ((String) -> Void)? = nil, requestID: UUID? = nil, regenerating answerID: UUID? = nil, standaloneText: String? = nil, voiceChatOnly:Bool=false) async {
        let usesComposer = standaloneText == nil
        guard usesComposer || answerID == nil else { return }
        guard !voiceChatOnly || (!usesComposer && answerID==nil) else {return}
        let original: ChatMessage?
        if let answerID {
            guard current.rows.last?.id == answerID, current.rows.last?.role == "assistant",
                  let previous = current.rows.dropLast().last, previous.role == "user",
                  current.draft.isEmpty, images.isEmpty, failed == nil else { return }
            original = previous
        } else { original = nil }
        let question = (standaloneText ?? original?.text ?? current.draft).trimmingCharacters(in:.whitespacesAndNewlines)
        let photos = usesComposer ? (original?.localImages ?? images) : []
        guard app.chatPrivacyPermits("quick", current.id.uuidString) else { return }
        guard photos.allSatisfy({NexusVisionInput.mime($0) != nil && $0.count<=NexusVisionInput.maxFile}),photos.reduce(0,{$0+$1.count})<=NexusVisionInput.maxTurn else {
            error="本次图片总量或格式超过安全传输容量；全部图片保留，未发送。";return
        }
        guard !Task.isCancelled, app.authenticated, !busy, !model.isEmpty, !question.isEmpty || !photos.isEmpty else { return }
        guard let target = recipient(app,regenerating:original != nil) else {error="所选供应商、模型或地址当前不可用；没有切换到其他渠道。";return}
        if let grant=historyGrant,grant.recipient != target {error="确认后账号、接收端或历史发生了变化，请重新选择。";return}
        if target.needsConsent(lastProvider:current.lastProvider,previousEndpoint:current.lastProviderEndpointHash,hasHistory:original != nil || !target.visibleRows.isEmpty), historyGrant == nil {
            error="请在短对话中确认接收端，以及是否发送之前的对话。";return
        }
        let activation = usesComposer && original == nil ? expertSelection : nil
        if let activation {
            guard activation.matches(app,self) else {expertSelection=nil;error="专家绑定的会话或模型已变化，请重新召唤。";return}
            if activation.profile.isTeam && !photos.isEmpty {error="专家团暂只支持文本；图片保留，未发送。";return}
        }
        let wantsOnlyNew = historyGrant?.includeRecent == false
        let missingFloor = current.historyFloor.map { f in !current.rows.contains(where:{$0.id == f}) } ?? false
        let tail = wantsOnlyNew ? [] : recentRows(regenerating:original != nil)
        var replay:[String:Any]?=nil
        var replayOriginal:UUID?=nil
        if ["继续读取原文","继续读取下一段原文","继续处理下一段原文"].contains(question) {
            guard usesComposer,original==nil,!voiceChatOnly,activation==nil,!wantsOnlyNew,!missingFloor,photos.isEmpty else {
                error="本次不允许跨历史隐私边界续读原文；未发送。";return
            }
            let rows=current.rows
            let floorIndex=current.historyFloor.flatMap{ f in rows.firstIndex(where:{$0.id==f})} ?? 0
            let eligible=rows.dropFirst(floorIndex)
            guard let receipt=eligible.reversed().compactMap({$0.publicReceipt?.current_source}).first,
                  receipt.persistent_session==false,receipt.terminal_response,!receipt.full_source_forwarded,
                  receipt.local_thread_id==current.id.uuidString,receipt.local_endpoint_fingerprint==target.endpointHash,
                  receipt.source_provider==target.provider,receipt.source_model==target.model,
                  receipt.source_endpoint_sha256==NexusQuickRecipient.hash(target.base),
                  let digest=receipt.source_sha256,receipt.sequential_cursor>0,receipt.sequential_cursor<receipt.source_chars,
                  let originalRow=eligible.reversed().first(where:{$0.role=="user" && $0.text.unicodeScalars.count==receipt.source_chars && NexusQuickRecipient.hash($0.text)==digest})
            else {error="本机未找到同一接收线路、同一线程的完整原文和有效末次回执；未发送，也没有重复提交。";return}
            replayOriginal=originalRow.id
            replay=["source_text":originalRow.text,"offset":receipt.sequential_cursor,"sha256":digest,"provider":target.provider,"model":target.model,"endpoint_sha256":NexusQuickRecipient.hash(target.base)]
            if let tail=receipt.tail_start {replay?["tail_start"]=tail}
        }
        guard app.client.baseURL == URL(string:app.serverURL.trimmingCharacters(in:.whitespacesAndNewlines)) else {error="服务器地址未确认。";return}
        if !effort.isEmpty && !(caps[provider]?[model] ?? []).contains(effort) {
            error="此模型没有声明支持所选推理档位。请重新选择，或改为自动；消息尚未发送。";return
        }
        // A selected scope belongs only to the active short conversation. Both text and
        // explicitly connected voice use a fresh one-use nonce; unsent attachments remain composer-only.
        var scope:SharedScope?
        if !voiceChatOnly,let prior=sharedScope {
            guard prior.matches(provider,model,app.provider(provider)?.base_url ?? "",in:app) else {
                sharedScope=nil;error="共享授权已变化，请重新选择。";return
            }
            if prior.containsHealth {scope=prior;sharedScope=nil}
            else if let renewed=prior.renewed(in:app){scope=renewed;sharedScope=renewed}
            else{sharedScope=nil;error="共享授权已变化，请重新选择。";return}
        }
        if usesComposer { failed = nil; failedImages = [] }
        let token = requestID ?? UUID(); run = token
        current.routePreference=activePreference;activeRoute=activePreference
        busy = true; error = nil; status = "正在思考…"
        liveTools=NexusLiveToolLog(session:current.id.uuidString)
        defer { if run == token { busy = false; pending = ""; status = ""; sid = nil; activeClient=nil;activeRoute=nil } }
        let server = app.serverURL, session = current.id, client = app.client, login = app.client.cookie
        func scopeIsCurrent() -> Bool {
            app.authenticated && !app.locked && app.serverURL == server && app.client.cookie == login &&
                current.id == session && app.chatPrivacyPermits("quick", session.uuidString)
        }
        activeClient=client
        let selection = model
        let route = provider
        let level = effort
        var outbound = ChatMessage(role:"user",text:question,localImages:photos,delivery:.init(requestID:token.uuidString))
        if original == nil {
            if usesComposer { current.draft = ""; images = [] }
            current.rows.append(outbound)
        }
        let instructions = scope?.instructions ?? ""
        var messagePostAttempted=false
        var serverRejected=false
        do {
            if let activation {
                let ad=try await client.decode(NexusExpertAdvertisement.self,path:"api/nexus/experts/capability")
                guard ad.allows(activation.profile),token==run,scopeIsCurrent(),activation.matches(app,self),!Task.isCancelled else {throw APIError.http(503,"服务器专家能力尚未就绪，未发起专家请求。")}
            }
            let data = try await NexusQuickSessionWire.request(client,path:"api/chat/sessions",method:"POST",body:app.jsonBody(["provider":route,"model":selection,"title":"短对话"]))
            let r = try JSONDecoder().decode(ChatSessionResponse.self,from:data)
            guard let id = r.session?.id,!id.isEmpty,id.count<=120,
                  id.utf8.allSatisfy({(48...57).contains($0)||(65...90).contains($0)||(97...122).contains($0)||$0==45||$0==95}) else {throw APIError.invalidResponse}
            var cleanRemote=false
            defer {
                if !messagePostAttempted || cleanRemote {
                    let verify=messagePostAttempted
                    Task { @MainActor in
                        let endpoint="api/chat/sessions/"+id
                        for attempt in 0..<(verify ? 4:1) {
                            guard app.authenticated, !app.locked, app.serverURL == server, app.client.cookie == login,
                                  app.chatPrivacyPermits("quick",session.uuidString) else {return}
                            if attempt>0 {try? await Task.sleep(nanoseconds:500_000_000)}
                            if verify {
                                guard let data=try? await NexusQuickSessionWire.request(client,path:endpoint+"/turn-status?request_id="+token.uuidString.lowercased(),method:"GET",body:nil),
                                      let receipt=try? JSONDecoder().decode(QuickGatewayReceipt.self,from:data),receipt.terminal,
                                      receipt.session_id==id,receipt.request_id.lowercased()==token.uuidString.lowercased(),
                                      ["completed","gateway_closed","gateway_stopped","not_dispatched"].contains(receipt.gateway_state) else{continue}
                            }
                            guard app.authenticated,!app.locked,app.serverURL==server,app.client.cookie==login else{return}
                            _ = try? await NexusQuickSessionWire.request(client,path:endpoint,method:"DELETE",body:nil)
                            return
                        }
                    }
                }
            }
            guard token == run, scopeIsCurrent() else {return}
            guard !Task.isCancelled else {
                if original == nil, current.rows.last?.id == outbound.id {
                    current.rows.removeLast(); if usesComposer { failed=question; failedImages=photos }
                }
                return
            }
            sid = id
            // Manual scopes are explicit overrides; otherwise ask the same
            // authenticated server for its supported owner-approved automatic mode.
            // An older server cannot receive an unsupported authorization payload.
            let ad:NexusAutomaticCapabilities.Advertisement? = voiceChatOnly ? nil : (try? await client.decode(NexusAutomaticCapabilities.Advertisement.self,path:"api/nexus/shared-capabilities?kinds=connector"))
            if scope==nil,!voiceChatOnly,NexusAutomaticCapabilities.enabled(),
               ad?.supported == true, token==run, scopeIsCurrent(),!Task.isCancelled {
                scope=SharedScope.automatic(provider:route,model:selection,baseURL:app.provider(route)?.base_url ?? "",in:app)
            }
            guard token==run,scopeIsCurrent(),!Task.isCancelled else{return}
            if scope==nil,!voiceChatOnly,NexusAutomaticCapabilities.enabled(),NexusAutomaticCapabilities.requiresPersonalMemory(question) {
                throw APIError.http(503,"本次没有建立已批准能力连接，消息未发送；重试即可，不需要逐项配置。")
            }
            if let scope, !scope.matches(route,selection,app.provider(route)?.base_url ?? "",in:app) { throw URLError(.userAuthenticationRequired) }
            var body:[String:Any] = ["text":question,"request_id":token.uuidString,"expected_route":target.request,"ephemeral_session":true]
            if let replay {body["source_replay"]=replay}
            if let activation {
                guard activation.matches(app,self) else{throw APIError.http(409,"模型或会话已变化，专家请求未发送。")}
                body["expert_plan"]=activation.profile.payload
            }
            if voiceChatOnly {body["voice_chat_only"]=true;body["max_tokens"]=480}
            if let scope { body["shared_scope"] = scope.payload; body["allow_text_tool_fallback"] = true }
            if !instructions.isEmpty { body["system"] = instructions }
            // Context permissions do not depend on model-metadata discovery. Keep the
            // question distinct and send only correctly attributed, bounded text rows.
            let expandedHistory=(ad?.history_capacity ?? 0)>=NexusQuickRecipient.historyRows && (ad?.history_byte_limit ?? 0)>=NexusQuickRecipient.historyBytes
            let wireRows=expandedHistory ? tail : Array(tail.suffix(20))
            body["context"] = wireRows.filter{($0.role=="user" || $0.role=="assistant") && $0.id != replayOriginal}.map {
                ["role":$0.role, "content":expandedHistory ? NexusQuickRecipient.historyText($0.text) : String($0.text.prefix(20000))]
            }
            if !level.isEmpty && (caps[route]?[selection] ?? []).contains(level) { body["reasoning_effort"] = level }
            if !photos.isEmpty {
                let plan=try await NexusVisionInput.prepare(photos,client:client,agent:"provider:"+route,session:id,stillCurrent:{token==run && scopeIsCurrent()},progress:{n,total in status="正在上传图片 \(n)/\(total)"})
                guard token==run,scopeIsCurrent(),!Task.isCancelled else{return}
                body.merge(plan.fields){_,new in new}
            }

            var done = false
            if let activation,expertSelection==activation {expertSelection=nil}
            messagePostAttempted=true
            try await app.streamSSE(path:"api/chat/sessions/\(id)/messages",body:app.jsonBody(body),boundClient:client) { ev in
                guard token == run, !done, scopeIsCurrent() else { return }
                switch ev.type {
                case "status": status = activityLabel(ev.stage)
                case "delta": if ev.reasoning != true,let text=ev.text,!text.isEmpty {
                    outbound.delivery?.consumed=true; current.rows.noteConsumed(token.uuidString)
                    // Actual streamed text proves this recipient received the turn.
                    // Keep the cross-provider privacy fence even if the user stops or the connection fails.
                    if original==nil {
                        current.lastProvider=route;current.lastProviderEndpointHash=target.endpointHash
                        if wantsOnlyNew || missingFloor {current.historyFloor=outbound.id}
                    }
                    pending += text; status = ""
                }
                case "tool":
                    if ev.phase == "started" { onToolDispatch?(ev.name ?? "工具") }
                    let prefix:String
                    switch ev.phase {
                    case "pending_confirmation":prefix="待你确认 · "
                    case "submitted":prefix="任务已提交，等待执行 · "
                    case "failed":prefix="工具失败 · "
                    case "interrupted":prefix="本机调用已中断 · "
                    case "completed":prefix="工具完成 · "
                    case "started":prefix="正在调用 "
                    default:prefix="工具状态未确认 · "
                    }
                    status=prefix+(ev.name ?? "工具")
                    liveTools.record(NexusToolTimeline.phase(ev.name ?? "工具",ev.phase),textCount:pending.count,name:ev.name ?? "工具",phase:ev.phase)
                case "error": error = ev.messageText ?? ev.text ?? "本轮未完成，请核对连接或模型设置。"
                case "done":
                    let answer = NexusFinalReplyText.resolve(structured:ev.messageText,plain:ev.text,streamed:pending)
                    if !answer.isEmpty {
                        outbound.delivery?.consumed=true
                        if original != nil { current.rows.append(outbound) }
                        current.rows.noteConsumed(token.uuidString)
                        var localReceipt=NexusToolTimeline.receipt(ev.public_receipt,events:liveTools.events)
                        localReceipt?.current_source?.local_endpoint_fingerprint=target.endpointHash
                        localReceipt?.current_source?.local_thread_id=session.uuidString
                        current.rows.append(ChatMessage(role:"assistant",text:answer,model:ev.messageModel ?? selection,publicReceipt:localReceipt,delivery:.init(requestID:token.uuidString,initiated:false,consumed:true)))
                        current.lastProvider = route;current.lastProviderEndpointHash=target.endpointHash
                        if wantsOnlyNew || missingFloor {current.historyFloor=outbound.id}
                        done = true;cleanRemote=true
                    }
                default: break
                }
            }
            if token == run, scopeIsCurrent(), messagePostAttempted,
               let bytes=try? await NexusQuickSessionWire.request(client,path:"api/chat/sessions/"+id+"/turn-status?request_id="+token.uuidString.lowercased(),method:"GET",body:nil),
               let wire=try? JSONDecoder().decode(NexusTurnStatusWire.self,from:bytes),
               let evidence=wire.evidence(requestID:token.uuidString,session:id,provider:true), token==run,scopeIsCurrent() {
                current.rows.noteAccepted(evidence)
            }
            if token == run, scopeIsCurrent(), !done, error == nil {error="本轮回复未完整收到；请先核对网络和供应商，不要直接重复发送。"}
        } catch {
            if token == run && scopeIsCurrent() {
                if error is NexusSessionBusyRejection {serverRejected=true}
                if let code=(error as? APIError)?.statusCode,[400,403,404,413,422].contains(code) {serverRejected=true}
                self.error=(error as? NexusSessionBusyRejection)?.errorDescription ?? (error as? NexusVisionInputError)?.message ?? nexusStreamTransportError(error)
            }
        }
        if token==run,scopeIsCurrent(),error != nil,original==nil {
            retainInterruptedReply(request:token,routeModel:selection)
        }
        if token==run,scopeIsCurrent(),messagePostAttempted,error != nil,!serverRejected,let remote=sid,let cookie=login {
            // Lost responses cannot be treated as not sent. Query the exact receipt;
            // never use a new POST to repair a network error.
            let watch=QuickStopWatch(id:token,remote:remote,thread:session,server:server,owner:NexusQuickRecipient.hash(cookie))
            if !stopWatches.contains(where:{$0.id==token}) {
                stopWatches.append(watch)
                Task { @MainActor [weak self] in
                    await self?.reconcileStop(watch,app:app,bound:client,requestStop:false)
                }
            }
        }
        if token == run, scopeIsCurrent(), error != nil, original == nil, current.rows.last?.id == outbound.id, (!messagePostAttempted || serverRejected) {
            current.rows.removeLast(); if usesComposer { failed = question; failedImages = photos }
        }
    }
}
struct QuickChat: View {
    @ObservedObject private var remoteConfig=NexusRemoteConfigStore.shared
    @ObservedObject private var globalSearch=NexusGlobalSearchNavigation.shared
    @State private var showHandoff=false
    @ObservedObject var model:AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    @ObservedObject var q:QuickStore
    @State private var git = false
    @State private var picker = false
    #if os(iOS)
    @State private var realtime = false
    #endif
    @State private var archive = false
    @State private var showStopDetails = false
    @State private var compareModels = false
    @State private var reanswer:ReanswerSelection?
    @AppStorage("nexus.autoQuickTitle") private var autoQuickTitle = true
    @State private var savedReply:NexusSavedDocument?
    @State private var savedReplySession:UUID?
    @State private var savedReplyServer=""
    @State private var importing = false
    private struct InputTicket: Equatable {
        let nonce: UUID
        let thread: UUID
        let server: String
        let login: String?
        let turn: UUID
        let privacyEpoch: UInt64
    }
    @State private var showExperts=false
    @State private var expertTicket:InputTicket?
    @State private var fileTicket: InputTicket?
    @State private var photoTicket: InputTicket?
    @State private var cameraTicket: InputTicket?
    @State private var speechTicket: InputTicket?
    private func inlineScope()->NexusComposerScope? {
        guard currentPermits,model.authenticated,!model.locked,!q.busy,model.quick,q.hasHistory(for:model.serverURL) else{return nil}
        return NexusComposerScope(server:model.serverURL,login:model.cookie,session:q.current.id.uuidString,turn:q.run.uuidString+":"+q.inlineDraftEpoch.uuidString,privacyEpoch:privacy.policy.epoch)
    }
    private func ticket() -> InputTicket? {
        guard currentPermits, model.quick, model.authenticated, !model.locked, !q.busy, q.hasHistory(for:model.serverURL) else { return nil }
        return InputTicket(nonce:UUID(),thread:q.current.id,server:model.serverURL,login:model.cookie,turn:q.run,privacyEpoch:privacy.policy.epoch)
    }
    private func accepts(_ t: InputTicket?) -> Bool {
        guard let t else { return false }
        return model.quick && model.authenticated && !model.locked && !q.busy && currentPermits &&
            t.server == model.serverURL && t.login == model.cookie && t.thread == q.current.id &&
            t.turn == q.run && t.privacyEpoch == privacy.policy.epoch && q.hasHistory(for:t.server)
    }
    private func invalidatePickers() {
        expertTicket=nil;showExperts=false;fileTicket = nil; photoTicket = nil; cameraTicket = nil; speechTicket = nil; importing = false
        #if os(iOS)
        photos = []; album = false; camera = false; dictating = false;photoLoading=false;photoProgress=""
        #endif
    }

    @State private var skills = false
    @State private var sharedKind: String?
    @State private var sharedQuery = ""
    @State private var sharedMention: SharedMention?
    @State private var sharedThread: UUID?
    @State private var crossProvider = false
    @State private var approvedRecipient:NexusQuickRecipient?
    @State private var regenerateAnswer: UUID?
    @State private var editOrigin: [String]?
    @State private var renameDraft = ""
    private var actionOrigin: [String]? {
        guard currentPermits, model.authenticated, !model.locked, q.hasHistory(for:model.serverURL) else { return nil }
        return [model.serverURL, q.current.id.uuidString]
    }
    private var transferOrigin: [String]? {
        actionOrigin.map { $0 + [q.current.lastProvider, q.provider, q.model, model.provider(q.provider)?.base_url ?? ""] }
    }
    @State private var showHistoryDelete = false
    @State private var pendingHistoryDeletion: UUID?
    @State private var historyActionServer = ""
    @State private var confirmClearHistory = false
    @State private var syncHistory = false
    @State private var naming = false
    @State private var query = ""
    @State private var showConversationExport = false
    @State private var exportOrigin: [String]?
    private var canExportChat: Bool {
        guard let key = currentKey else { return false }
        return actionOrigin != nil && !q.current.temporary && !privacy.isProtected(key)
    }
    @State private var findingMessage = false
    @State private var findServer = ""
    @State private var findThread: UUID?
    @State private var findTarget: UUID?
    private var findScopeValid: Bool {
        currentPermits && model.authenticated && !model.locked && q.hasHistory(for:findServer) && model.serverURL == findServer && q.current.id == findThread
    }
    #if os(iOS)
    @State private var photos:[PhotosPickerItem]=[]
    @State private var album = false
    @State private var photoLoading=false
    @State private var photoProgress=""
    @State private var camera = false
    @State private var dictating = false
    #endif
    init(model:AppModel) { self.model = model; self.q = model.quickStore }
    private var currentKey: String? { model.chatPrivacyKey("quick", q.current.id.uuidString) }
    private var currentPermits: Bool { model.chatPrivacyPermits("quick", q.current.id.uuidString) }
    private func openShared(kind: String? = nil, mention: SharedMention? = nil) {
        guard currentPermits, !q.busy, !q.model.isEmpty else { return }
        sharedThread = q.current.id; sharedKind = kind; sharedQuery = mention?.query ?? ""; sharedMention = mention; skills = true
    }
    private var alternateQuestion:ReanswerSelection? {
        guard currentPermits,let key=currentKey,!privacy.isProtected(key),!q.current.temporary,
              q.current.rows.count>=2,let answer=q.current.rows.last,answer.role=="assistant",
              let question=q.current.rows.dropLast().last,question.role=="user",!question.text.isEmpty,!q.current.lastProvider.isEmpty,
              let sourceModel=answer.model,!sourceModel.isEmpty else{return nil}
        return ReanswerSelection(server:model.serverURL,session:q.current.id.uuidString,provider:q.current.lastProvider,model:sourceModel,question:question.text,original:answer.text)
    }
    private func canReanswer(_ value:ReanswerSelection)->Bool {
        guard value.server==model.serverURL,value.session==q.current.id.uuidString,currentPermits,
              let key=currentKey,!privacy.isProtected(key),!q.current.temporary else {return false}
        return true
    }
    private var draftEditAction: ((String) -> Void)? {
        guard let origin = actionOrigin, !q.busy, q.current.draft.isEmpty, q.images.isEmpty else { return nil }
        return { text in
            guard actionOrigin == origin, !q.busy, q.current.draft.isEmpty, q.images.isEmpty else { return }
            q.current.draft = text
        }
    }
    private var replySaveAction:((String)->Void)? {
        guard currentPermits,let key=currentKey,!privacy.isProtected(key),!q.current.temporary else {return nil}
        return {text in
            guard currentPermits,let currentKey,!privacy.isProtected(currentKey),!q.current.temporary else {return}
            savedReplySession=q.current.id;savedReplyServer=model.serverURL
            savedReply=NexusSavedDocument(title:String(text.prefix(48)),text:text,source:"普通短对话回复")
        }
    }
    private func saveReplyAllowed()->Bool {
        guard savedReplySession==q.current.id,savedReplyServer==model.serverURL,currentPermits,
              let key=currentKey,!privacy.isProtected(key),!q.current.temporary else {return false}
        return true
    }
    private func relockCurrent(_ key: String) {
        guard privacy.protect(key) else { q.error = privacy.lastError; return }
        #if os(iOS)
        model.endLiveCall()
        #endif
        NexusReplyReader.shared.stop()
    }
    private func setEffort(_ strength:String) {
        q.selectRoute(provider:q.provider,model:q.model,effort:strength)
        var prefs=ModelPreferences.load()
        prefs.select(ModelIdentity(provider:q.provider,model:q.model),effort:strength,dot:false);prefs.save()
    }
    var label:String { ["":"自动","low":"低","medium":"中","high":"高","xhigh":"极高","none":"关闭","max":"最高","minimal":"极低","no_think":"关闭"][q.effort] ?? q.effort }
    #if os(iOS)
    private var canOpenDuplex: Bool {
        guard let key = currentKey else { return false }
        return model.quick && model.authenticated && !model.locked && currentPermits &&
            !privacy.isProtected(key) && !q.busy && !LiveCallController.ownsAudio
    }
    #endif
    var body: some View {
        quickDialogs
            #if os(iOS)
            .fullScreenCover(isPresented: $realtime) { NexusRealtimeVoice(model:model) }
            .onChange(of: canOpenDuplex) { _, permitted in if !permitted { realtime = false } }
            .onChange(of: q.current.id) { _,_ in realtime = false }
            #endif
    }
    private var quickContent: some View {
        VStack(spacing:0) {
            header.zIndex(2)
            if q.historyLoading {
                ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if let key = currentKey, !currentPermits {
                NexusChatPrivacyGate(key: key, onUnlocked: {})
            } else if currentPermits {
                ConversationFeed(messages:q.current.rows,pending:q.pending,status:q.status,streaming:q.busy,conversationKey:"quick:"+q.current.id.uuidString,liveToolRecords:q.liveTools.rows(for:q.current.id.uuidString),liveToolTextOffsets:q.liveTools.positions(for:q.current.id.uuidString),receiptModel:model,receiptContext:q.sid.map{NexusReceiptContext(scope:"quick",session:$0,provider:true,privacySession:q.current.id.uuidString)},scrollTarget:findTarget ?? globalSearch.quickAnchor(server:model.serverURL,owner:model.cookie,thread:q.current.id),openingText:remoteConfig.shortWelcome,onEditUserMessage:draftEditAction,onSaveReply:replySaveAction)
                    .id(q.current.id).frame(maxWidth:.infinity,maxHeight:.infinity).clipped().contentShape(Rectangle())
                composer.zIndex(1)
            } else { Text("无法确认会话身份，暂不可访问。").foregroundStyle(.secondary) }
        }
            .background { NexusSharedBackdrop() }
            .onChange(of: currentPermits) { allowed in
                if !allowed { invalidatePickers(); findingMessage = false; findTarget = nil; savedReply=nil; git = false; picker = false; skills = false; syncHistory = false; crossProvider = false; naming = false; importing = false }
            }
            .onChange(of:q.current.id) { _ in invalidatePickers() }
            .onChange(of:model.cookie) { _ in invalidatePickers() }
            .onChange(of:model.serverURL) { _ in invalidatePickers() }
            .onChange(of:model.quick) { shown in if !shown { invalidatePickers() } }
            .onChange(of:model.locked) { locked in if locked { invalidatePickers() } }
    }
    private var quickSheets: some View {
        quickContent
            .sheet(isPresented:$showConversationExport) {
                let allowed = canExportChat && exportOrigin != nil && exportOrigin == actionOrigin
                NexusConversationExportView(messages:allowed ? q.current.rows : [], permitted:allowed) {
                    canExportChat && exportOrigin != nil && exportOrigin == actionOrigin
                }
            }
            .sheet(isPresented:$findingMessage) {
                NexusMessageFinder(messages:findScopeValid ? q.current.rows : [], permitted:findScopeValid) { id in
                    guard findScopeValid, q.current.rows.contains(where:{ $0.id == id }) else { return }
                    findTarget = id; findingMessage = false
                }
            }
    }
    private var quickTools: some View {
        quickSheets
            .sheet(isPresented:$git) { NavigationStack { RepositoryHub(model:model).toolbar { Button("完成") { git = false } } } }
            .sheet(isPresented:$picker) { selection }
            .sheet(isPresented:$showExperts) { [origin=expertTicket] in
                NavigationStack { NexusExpertCatalogView(model:model,route:"quick") { profile in
                    guard accepts(origin) else{return}
                    if q.selectExpert(profile,app:model) {showExperts=false;expertTicket=nil} else {showExperts=false;picker=true}
                }.toolbar { Button("关闭"){showExperts=false} } }
            }
            .sheet(isPresented:$archive) { threads }
            .sheet(isPresented:$compareModels) { ModelComparisonView(app:model) }
            .sheet(item:$reanswer){value in ModelReanswerView(app:model,sourceProvider:value.provider,sourceModel:value.model,question:value.question,originalAnswer:value.original,permits:{canReanswer(value)})}
            .sheet(item:$savedReply) { reply in NexusRemoteDocumentSaveView(document:reply,model:model,allowed:saveReplyAllowed) }
            .sheet(isPresented:$syncHistory) { QuickHistorySyncView(app:model,q:q) }
            .sheet(isPresented:$showHandoff) { NexusWorkbenchHandoffView(model:model,q:q) }

    }
    private var quickSharing: some View {
        quickTools
            .sheet(isPresented:$skills) {
                SharedCapabilitiesSheet(app:model,provider:q.provider,modelID:q.model,prior:q.sharedScope,initialSearch:sharedQuery,initialKind:sharedKind) { scope in
                    guard currentPermits, sharedThread == q.current.id else { return }
                    q.sharedScope = scope
                    if scope != nil, let mention = sharedMention { q.current.draft = mention.removing(from:q.current.draft) }
                }
            }
            .confirmationDialog("本轮是否发送之前的对话？",isPresented:$crossProvider,titleVisibility:.visible,presenting:approvedRecipient) { plan in
                Button("只发本条，不带此前历史"){sendConfirmed(plan,withHistory:false)}
                if !plan.visibleRows.isEmpty {
                    Button("发送最近 \(plan.visibleRows.count) 条历史"){sendConfirmed(plan,withHistory:true)}
                }
                Button("取消",role:.cancel){}
            } message: { plan in
                Text("接收方：\(model.providerName(plan.provider)) · \(plan.host) · \(plan.model)。本条文字及它的附件会发送。只发本条会在屏幕上保留旧对话，也不会在以后自动发出旧内容。")
            }
    }
    private func sendConfirmed(_ plan:NexusQuickRecipient,withHistory:Bool){
        let answer=regenerateAnswer
        Task { @MainActor in
            await q.send(model,historyGrant:.init(recipient:plan,includeRecent:withHistory),regenerating:answer)
        }
    }
    private var quickNaming: some View {
        quickSharing
            .confirmationDialog("清除本机短对话历史？",isPresented:$confirmClearHistory,titleVisibility:.visible) {
                Button("清除当前及历史记录",role:.destructive) {
                    guard let editOrigin, editOrigin == actionOrigin else { return }; q.clearHistory()
                }
                Button("取消",role:.cancel) {}
            } message: { Text("只删除本机普通短对话，不会删除服务器或 Hermes 会话。") }
            .alert("重命名",isPresented:$naming) {
                TextField("标题",text:$renameDraft)
                Button("取消",role:.cancel) { renameDraft = "" }
                Button("保存") {
                    guard let editOrigin, editOrigin == actionOrigin else { return }
                    q.current.title = renameDraft.trimmingCharacters(in:.whitespacesAndNewlines)
                    renameDraft = ""
                }
            }
    }
    private var quickDialogs: some View {
        quickNaming
            .fileImporter(isPresented:$importing,allowedContentTypes:[.text,.json,.sourceCode],allowsMultipleSelection:true) { [origin=fileTicket] result in
                guard accepts(origin), fileTicket == origin else { return }
                defer { if fileTicket == origin { fileTicket = nil } }
                do {
                    let urls=try result.get()
                    var failures=0
                    for url in urls {
                        guard accepts(origin),fileTicket==origin else{return}
                        do {let text=try readNexusText(url);q.current.draft += (q.current.draft.isEmpty ? "" : "\n")+text}
                        catch {failures+=1}
                    }
                    if failures>0{q.error="\(failures) 个文本文件未导入，已读取内容保留。"}
                } catch {
                    let e = error as NSError
                    if accepts(origin), !(e.domain == NSCocoaErrorDomain && e.code == NSUserCancelledError) {
                        q.error = "文件未导入：" + error.localizedDescription
                    }
                }
            }
            .task {
                guard model.authenticated else { return }
                await q.activateHistory(model.serverURL)
                await model.refreshProviders()
                if q.model.isEmpty {
                    let prefs = ModelPreferences.load()
                    if let saved = prefs.quickChoice {
                        if let p = model.providers.first(where:{$0.id == saved.provider && $0.isConfigured && $0.isEnabled && ($0.models ?? []).contains(saved.model)}) {
                            q.selectRoute(provider:p.id,model:saved.model,effort:saved.effort)
                        } else { q.error = "上次选择的供应商或模型不可用，请重新选择，不会自动切换收费渠道。" }
                    } else if let p = model.providers.first(where:{$0.isConfigured && $0.isEnabled && $0.models?.isEmpty == false}) {
                        let validModel=p.selected_model.flatMap{(p.models ?? []).contains($0) ? $0:nil} ?? p.models?.first ?? ""
                        q.selectRoute(provider:p.id,model:validModel,effort:"")
                    }
                }
                if !q.model.isEmpty,!(model.providers.contains(where:{$0.id==q.provider && $0.isConfigured && $0.isEnabled && ($0.models ?? []).contains(q.model)})) {
                    q.error="此对话上次使用的模型当前不可用，未自动切换收费渠道。"
                }
                typealias Caps = [String:[String:[String]]]
                q.caps = (try? await model.client.decode(Caps.self,path:"api/providers/capabilities")) ?? [:]
                if !q.effort.isEmpty && !(q.caps[q.provider]?[q.model] ?? []).contains(q.effort) { q.error = "无法确认已选推理档位。请重新选择或手动改为自动；不会悄悄降低档位。" }
            }
    }
    var header:some View {
        NexusGlassControlGroup(spacing: 8) {
        HStack {
            Button { model.drawerOpen=true } label: { Image(systemName:"line.3.horizontal").frame(width:44,height:44).contentShape(Rectangle()).nexusControlGlass() }.accessibilityLabel("短对话记录").accessibilityIdentifier("home.history")
            if currentPermits {
                Button { Haptics.tick();picker=true } label:{
                    HStack(spacing:4) {
                        Text(q.current.temporary ? "临时对话" : (q.model.isEmpty ? "天枢" : (ModelPreferences.load().alias(q.provider,q.model) ?? shortModel(q.model))))
                            .font(.headline).lineLimit(1).truncationMode(.middle)
                        Image(systemName:"chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    }.frame(minHeight:44).contentShape(Rectangle())
                }.disabled(q.busy).accessibilityLabel("当前模型："+(q.model.isEmpty ? "未选择":q.model))
                  .accessibilityIdentifier("home.model").accessibilityHint("选择模型与推理强度")
            }
            Spacer(minLength:0)
            if currentPermits {
            #if os(iOS)
            Button { if q.model.isEmpty { picker = true } else { Haptics.tick(); model.beginLiveCall(mode:"quick") } } label: {
                Image(systemName:"waveform").font(.headline).foregroundStyle(Color.nexusTextPrimary)
                    .frame(width:44,height:44).contentShape(Rectangle())
                    .nexusControlGlass(radius:22)
            }.accessibilityLabel("模型语音通话").accessibilityIdentifier("home.voice").disabled(q.busy)
            #endif
            }
            HStack {
                Button { q.change(QuickThread()); picker = q.model.isEmpty } label: { Image(systemName:"square.and.pencil").frame(width:44,height:44).contentShape(Rectangle()) }.disabled(q.busy).accessibilityLabel("新对话").accessibilityIdentifier("home.new")
                Menu {
                    #if os(iOS)
                    if currentPermits {
                        Button {
                            if canOpenDuplex { realtime = true }
                        } label: { Label("独立豆包全双工（无聊天上下文）",systemImage:"waveform.circle") }
                            .disabled(!canOpenDuplex).accessibilityIdentifier("home.duplex")
                    }
                    #endif
                    if currentPermits && q.current.rows.last?.role == "assistant" && q.current.rows.count >= 2 {
                        Button("重新生成（保留原回答）") {
                            if let answer = q.current.rows.last { submit(regenerating:answer.id) }
                        }.disabled(q.busy || q.failed != nil || !q.current.draft.isEmpty || !q.images.isEmpty || q.current.rows.dropLast().last?.role != "user")
                    }
                    if let value=alternateQuestion {Button("其他模型重新回答"){reanswer=value}.disabled(q.busy)}
                    if currentPermits {
                        Button("转为长任务"){showHandoff=true}.disabled(!canExportChat || q.busy || q.current.rows.isEmpty)
                        Button("导出本机会话") { exportOrigin = actionOrigin; showConversationExport = canExportChat }
                            .disabled(!canExportChat || q.current.rows.isEmpty)
                        Button("在会话中查找") {
                            findServer = model.serverURL; findThread = q.current.id
                            findTarget = nil; findingMessage = true
                        }.disabled(q.current.rows.isEmpty)
                        Toggle("自动短对话标题",isOn:$autoQuickTitle)
                        Button("重命名") { editOrigin = actionOrigin; renameDraft = q.current.name; naming = editOrigin != nil }
                        Button(q.current.pinned ? "取消置顶" : "置顶") { q.current.pinned.toggle() }
                        ShareLink(item:q.current.rows.map{$0.text}.joined(separator:"\n\n")) { Label("分享",systemImage:"square.and.arrow.up") }
                        Button(q.current.archived ? "取消归档" : "归档") {
                            if q.current.archived { q.current.archived = false }
                            else { q.current.archived = true; q.change(QuickThread()) }
                        }.disabled(q.busy || q.current.temporary)
                        if let key = currentKey, !q.current.temporary {
                            Button(privacy.isProtected(key) ? "锁定此会话" : "启用本机会话隐私锁") { relockCurrent(key) }
                                .disabled(q.busy || !privacy.biometricAvailable)
                            if privacy.isProtected(key) {
                                Button("取消此会话隐私锁") { Task { if !(await privacy.disableProtection(key)) { q.error = privacy.lastError } } }.disabled(q.busy)
                            }
                        }
                        if !q.visibleStops(model).isEmpty {Button("停止与回执记录") {showStopDetails.toggle()}}
                        Button("跨设备文字历史") { syncHistory = true }.disabled(q.busy)
                    }
                    Button("临时对话（不保存本机记录）") { q.change(QuickThread(temporary:true)) }.disabled(q.busy)
                    Button("清除本机短对话历史",role:.destructive) { editOrigin = actionOrigin; confirmClearHistory = editOrigin != nil }.disabled(q.busy || ([q.current] + q.history).contains { !q.privacyPermits($0) })
                    if currentPermits {
                        Button("共享权限"){openShared()}.disabled(q.busy || q.model.isEmpty).accessibilityIdentifier("home.shared")
                        Button("关联 GitHub 项目"){git=true}.disabled(q.busy)
                    }
                    Button("模型同题对比") { compareModels=true }.disabled(q.busy)
                    Button("设置") { model.showSettings = true }
                } label: { Image(systemName:"ellipsis").frame(width:44,height:44).contentShape(Rectangle()) }.accessibilityIdentifier("home.more")
            }.padding(.horizontal,6).nexusControlGlass(interactive:false)
        }.buttonStyle(.plain).padding(.horizontal,18).padding(.vertical,6)
        }
    }
    var composer:some View {
        VStack(alignment:.leading,spacing:3) {
            if let failed = q.failed { Button("恢复未发送的内容") { q.current.draft = failed; q.images = q.failedImages; q.failed = nil }.padding(.horizontal).disabled(!q.current.draft.isEmpty || !q.images.isEmpty) }
            if let warning = q.archiveWarning { Text(warning).font(.footnote).foregroundStyle(.orange).padding(.horizontal) }
            if let error = q.error {
                Text(error).font(.footnote).foregroundStyle(Color.nexusWarning).padding(.horizontal)
                    .accessibilityLabel("需要关注："+error)
            }
            let stops=q.visibleStops(model)
            if stops.contains(where:{!$0.terminal && !$0.checking}) {
                Button {showStopDetails=true} label:{
                    Label("有请求待核对",systemImage:"info.circle").font(.caption)
                        .foregroundStyle(.secondary)
                }.padding(.horizontal)
            }
            if showStopDetails && !stops.isEmpty {
                VStack(alignment:.leading,spacing:4) {
                    HStack { Text("停止与回执记录").font(.caption.weight(.semibold));Spacer()
                        Button("收起"){showStopDetails=false}.font(.caption)
                    }
                    ForEach(Array(stops.suffix(8).reversed())) { watch in
                        Text(watch.checking ? "正在后台核对本轮…" : watch.detail)
                            .font(.caption).foregroundStyle(.secondary)
                        if !watch.terminal && !watch.checking {
                            HStack {
                                Button("重新核对") {Task {await q.refreshStop(watch,app:model,requestStop:false)}}
                                if watch.state=="running" || watch.state=="stopping" {
                                    Button("请求停止") {Task {await q.refreshStop(watch,app:model,requestStop:true)}}
                                }
                            }.font(.caption)
                        }
                    }
                }.padding(.horizontal)
            }
            if !model.repoContext.isEmpty {
                Button("移除待选 GitHub · "+String(model.repoContext.prefix(while:{$0 != "\n"}))+" ×") { model.repoContext = "" }.font(.caption).padding(.horizontal)
            }
            if let mention = SharedMention.parse(q.current.draft) {
                Button { openShared(kind:mention.kind,mention:mention) } label: {
                    Label(mention.label, systemImage:mention.kind == "skill" ? "sparkles":"at")
                }.font(.caption).padding(.horizontal).disabled(q.busy || q.model.isEmpty)
            }
            if let active=q.expertSelection,active.matches(model,q) {
                HStack { Label(active.profile.title,systemImage:active.profile.isTeam ? "person.3.fill":"person.crop.circle").font(.subheadline.weight(.semibold));Spacer();Text(active.profile.budget).font(.caption).foregroundStyle(.secondary);Button {q.expertSelection=nil} label:{Image(systemName:"xmark.circle.fill")}.accessibilityLabel("移除专家") }.padding(.horizontal).disabled(q.busy)
            }
            #if os(iOS)
            if photoLoading {ProgressView(photoProgress).font(.caption).padding(.horizontal)}
            ChatInput(text:$q.current.draft,streaming:q.busy,hasFiles:!q.images.isEmpty,image:{photoTicket=ticket();album=photoTicket != nil},file:{fileTicket=ticket();importing=fileTicket != nil},camera:{
                guard let t = ticket() else { return }
                if UIImagePickerController.isSourceTypeAvailable(.camera) { cameraTicket=t;camera=true } else { q.error="相机不可用" }
            },skills:{openShared(kind:"skill")},connectors:{openShared(kind:"connector")},experts:{expertTicket=ticket();showExperts=expertTicket != nil},microphone:{speechTicket=ticket();dictating=speechTicket != nil},dictationScope:inlineScope,promptText:remoteConfig.chatPlaceholder,attachmentTray:quickAttachmentTray,modelPicker:{picker=true},pasteImage:{ guard let t=ticket() else {return}; if let image = UIPasteboard.general.image { add(image,origin:t) } else { q.error = "剪贴板没有图片" } },submit:submit)
                .disabled(photoLoading && !q.busy)
                .photosPicker(isPresented:$album,selection:$photos,maxSelectionCount:nil,selectionBehavior:.ordered,matching:.images)
                .onChange(of:photos){items in
                    guard !items.isEmpty,!photoLoading,let origin=photoTicket,accepts(origin) else{return}
                    photoLoading=true
                    Task { @MainActor in
                        defer{if photoTicket==origin {photos=[];photoTicket=nil;photoLoading=false;photoProgress=""}}
                        var failures=0
                        for (index,item) in items.enumerated(){
                            guard accepts(origin),photoTicket==origin else{return}
                            photoProgress="正在添加 \(index+1)/\(items.count) 张图片"
                            guard let bytes=try? await item.loadTransferable(type:Data.self),!bytes.isEmpty,bytes.count<=24*1024*1024,
                                  let data=await Task.detached(priority:.utility,operation:{NexusQuickPhotoCodec.jpeg(bytes)}).value else{failures+=1;continue}
                            guard accepts(origin),photoTicket==origin else{return}
                            if data.count<4_000_000 {appendPhoto(data,origin:origin)}else{failures+=1}
                        }
                        if failures>0{q.error="\(failures) 张图片未能读取或超过单张资源限制；已添加图片保留。"}
                    }
                }
                .sheet(isPresented:$camera) { [origin=cameraTicket] in NexusCameraPicker { image in guard origin == cameraTicket, accepts(origin) else { return }; add(image,origin:origin); cameraTicket=nil } }
                .sheet(isPresented:$dictating) { [origin=speechTicket] in NexusDictationSheet(startInRawMode:true) { words in guard origin == speechTicket, accepts(origin) else { return }; speechTicket=nil; q.current.draft += words } }
            #else
            ChatInput(text:$q.current.draft,streaming:q.busy,skills:{openShared(kind:"skill")},connectors:{openShared(kind:"connector")},experts:{expertTicket=ticket();showExperts=expertTicket != nil},promptText:remoteConfig.chatPlaceholder,modelPicker:{picker=true},submit:submit)
            #endif
        }.padding(.top,5).padding(.bottom,3)
    }
    private var quickAttachmentTray:AnyView? {
        guard !q.images.isEmpty || q.sharedScope != nil else{return nil}
        return AnyView(ScrollView(.horizontal,showsIndicators:false) {
            LazyHStack(spacing:8) {
                ForEach(q.imageSlots) { slot in
                    let idx=slot.index,data=slot.data,origin=actionOrigin
                    NexusDraftImagePreview(data:data,name:"图片 \(idx+1)",locked:q.busy){
                        guard let origin,actionOrigin==origin,!q.busy,q.images.indices.contains(idx),q.images[idx]==data else{return}
                        q.images.remove(at:idx)
                    }
                }
                if let scope=q.sharedScope {
                    ForEach(Array(scope.labels.enumerated()),id:\.offset){_,label in
                        Button(label){openShared()}.font(.caption).accessibilityLabel("查看共享 "+label)
                    }
                    Button("恢复默认 ×"){q.sharedScope=nil}.accessibilityLabel("取消本轮覆盖，恢复默认能力")
                }
            }.padding(.horizontal,7).padding(.top,7)
        }.frame(height:q.images.isEmpty ? 48:83))
    }
    #if os(iOS)
    private func appendPhoto(_ data:Data, origin:InputTicket?) {
        guard accepts(origin) else { return }
        guard data.count < 4_000_000 else {q.error="单张图片需小于 4 MB";return}
        q.images.append(data)
    }
    private func add(_ image:UIImage, origin:InputTicket?) {
        guard accepts(origin) else { return }
        guard let data = NexusQuickPhotoCodec.jpeg(image) else { q.error="照片无法读取或压缩"; return }
        appendPhoto(data,origin:origin)
    }
    #endif
    func submit() { submit(regenerating:nil) }
    private func submit(regenerating answer: UUID?) {
        #if os(iOS)
        guard !photoLoading || q.busy else{return}
        #endif
        guard let origin = transferOrigin else { return }
        if q.busy {
            guard answer == nil else { return }
            Task { await q.cancel(model) }; return
        }
        if q.model.isEmpty { picker = true; return }
        invalidatePickers()
        if let target=q.recipient(model,regenerating:answer != nil),target.needsConsent(lastProvider:q.current.lastProvider,previousEndpoint:q.current.lastProviderEndpointHash,hasHistory:answer != nil || !target.visibleRows.isEmpty) {
            approvedRecipient = target; regenerateAnswer = answer; crossProvider = true; return
        }
        Task { @MainActor in
            guard origin == transferOrigin else { return }
            await q.send(model,regenerating:answer)
        }
    }
    var selection:some View {
        ModelPanel(model:model,dot:false,choice:RouteChoice(provider:q.provider,model:q.model,effort:q.effort))
    }
    private func historyIndex(_ id: UUID, server: String) -> Int? {
        guard !q.busy, model.authenticated, server == model.serverURL, q.hasHistory(for:server),
              let i = q.history.firstIndex(where: { $0.id == id }),
              q.privacyPermits(q.history[i]) else { return nil }
        return i
    }

    private func toggleArchive(_ id: UUID, server: String) {
        guard let i = historyIndex(id, server: server) else { return }
        q.history[i].archived.toggle()
    }

    private func confirmHistoryDeletion() {
        defer { pendingHistoryDeletion = nil; historyActionServer = "" }
        guard let id = pendingHistoryDeletion,
              let i = historyIndex(id, server: historyActionServer) else { return }
        q.history.remove(at: i)
    }

    private func matchesHistory(_ thread: QuickThread, term: String) -> Bool {
        guard !term.isEmpty else { return true }
        guard q.privacyPermits(thread) else { return false }
        return thread.name.localizedCaseInsensitiveContains(term)
            || thread.rows.contains(where: { $0.text.localizedCaseInsensitiveContains(term) })
    }

    private func historyRow(_ thread: QuickThread) -> some View {
        let server = model.serverURL
        let allowed = q.privacyPermits(thread)
        return HStack {
            Button {
                guard !q.busy, model.authenticated, q.hasHistory(for:server), server == model.serverURL,
                      let record = q.history.first(where: { $0.id == thread.id }) else { return }
                q.change(record); archive = false
            } label: {
                Text(allowed ? thread.name : "受保护会话")
                    .frame(maxWidth:.infinity, minHeight:44, alignment:.leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
            if allowed {
                Menu {
                    Button(thread.pinned ? "取消置顶" : "置顶") {
                        guard let i = historyIndex(thread.id, server: server) else { return }
                        q.history[i].pinned.toggle()
                    }
                    Button(thread.archived ? "取消归档" : "归档") { toggleArchive(thread.id, server: server) }
                    Button("删除本机记录", role:.destructive) {
                        guard historyIndex(thread.id, server: server) != nil else { return }
                        historyActionServer = server; pendingHistoryDeletion = thread.id; showHistoryDelete = true
                    }
                } label: {
                    Image(systemName:"ellipsis").frame(width:44,height:44).contentShape(Rectangle())
                }.buttonStyle(.borderless).accessibilityLabel("会话操作").accessibilityIdentifier("home.history.actions")
            }
        }
    }

    var threads:some View {
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let visible = q.history.filter { matchesHistory($0, term:term) }
        return NavigationStack {
            List {
                if term.isEmpty {
                    Button("新对话") { q.change(QuickThread()); archive = false }
                    Button("临时对话（不保存本机记录）") { q.change(QuickThread(temporary:true)); archive = false }
                }
                ForEach(["置顶","最近","归档"],id:\.self) { group in
                    let records = visible.filter { ($0.archived ? "归档" : ($0.pinned ? "置顶" : "最近")) == group }
                    if !records.isEmpty {
                        Section(group) { ForEach(records) { thread in historyRow(thread) } }
                    }
                }
                if visible.isEmpty {
                    Text(term.isEmpty ? "还没有本机历史记录" : "没有匹配的本机记录").foregroundStyle(.secondary)
                }
            }
            .disabled(q.busy).nexusNavigationSurface().navigationTitle("短对话")
            .searchable(text:$query, prompt:"搜索本机标题或正文")
            .scrollDismissesKeyboard(.interactively)
            .toolbar { Button("关闭") { archive = false } }
            .alert("删除这条本机短对话？", isPresented:$showHistoryDelete, presenting:pendingHistoryDeletion) { id in
                Button("删除本机记录", role:.destructive) {
                    guard pendingHistoryDeletion == id else { return }
                    confirmHistoryDeletion()
                }
                Button("取消",role:.cancel) { pendingHistoryDeletion = nil; historyActionServer = "" }
            } message: { _ in Text("只删除这条本机历史，不会删除服务器或其他设备上的记录。") }
            .onChange(of:model.serverURL) { _ in archive = false }
            .onDisappear { showHistoryDelete = false; pendingHistoryDeletion = nil; historyActionServer = ""; query = "" }
        }
    }
}
func readNexusText(_ url:URL) throws -> String {
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max) <= 256000 else { throw URLError(.dataLengthExceedsMaximum) }
    return try String(contentsOf:url,encoding:.utf8)
}

