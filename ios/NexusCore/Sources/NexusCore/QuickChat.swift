import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import PhotosUI
#endif

struct QuickThread: Identifiable {
    var id = UUID()
    var rows = [ChatMessage]()
    var draft = ""
    var pinned = false
    var archived = false
    var title = ""
    var lastProvider = ""
    var temporary = false
    var attachedImages = [Data]()
    var failedText: String?
    var failedAttachments = [Data]()
    var name: String {
        if !title.isEmpty {return title}
        let enabled=UserDefaults.standard.object(forKey:"nexus.autoQuickTitle") as? Bool ?? true
        guard enabled,let text=rows.first(where:{$0.role=="user" && !$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty})?.text else {return "新对话"}
        let sensitive = #"(?i)(-----BEGIN [A-Z ]*PRIVATE KEY-----|(?:password|密码|密钥|secret|api[_ -]?key|token)\s*[:=]|\b(?:sk-|ghp_|github_pat_)\S+)"#
        if text.range(of:sensitive,options:.regularExpression) != nil {return "新对话"}
        return String(text.split(whereSeparator:{$0.isWhitespace}).joined(separator:" ").prefix(30))
    }
}
@MainActor final class QuickStore: ObservableObject {
    @Published var current = QuickThread() { didSet { scheduleSave() } }
    @Published var history = [QuickThread]() { didSet { scheduleSave() } }
    @Published var provider = ""
    @Published var model = ""
    @Published var effort = ""
    @Published var pending = ""
    @Published var status = ""
    @Published var busy = false
    @Published var error: String?
    @Published var skills = [NexusLocalSkill]()
    @Published var sharedScope: SharedScope?
    @Published var images = [Data]() { didSet { scheduleSave() } }
    @Published var caps = [String:[String:[String]]]()
    @Published var failed: String? { didSet { scheduleSave() } }
    @Published var archiveWarning: String?
    var failedImages = [Data]() { didSet { scheduleSave() } }
    var sid: String?
    var run = UUID()
    private var archiveURL: URL?
    private var archiveServer: String?
    private var restoring = false
    private var saveJob: Task<Void,Never>?
    func activateHistory(_ server: String) {
        guard archiveServer != server, !busy else { return }
        saveJob?.cancel()
        restoring = true; defer { restoring = false }
        archiveServer = server; archiveURL = nil
        current = QuickThread();history = [];images = [];failed = nil;failedImages = [];sharedScope = nil
        do {
            let url = try QuickArchive.url(for:server)
            if let snapshot = try QuickArchive.load(url) {
                current = snapshot.current;history = snapshot.history;images = snapshot.images
                failed = snapshot.failed;failedImages = snapshot.failedImages
            }
            archiveURL = url; archiveWarning = nil
        } catch { archiveWarning = "本机历史读取失败，旧档案未覆盖。" }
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
        guard !busy, !([current] + history).contains(where: { !privacyPermits($0) }) else { archiveWarning = "先解锁受保护的对话，再清除本机历史。"; return }
        saveJob?.cancel()
        restoring = true; defer { restoring = false }
        if let url = archiveURL {
            do { if FileManager.default.fileExists(atPath:url.path) { try FileManager.default.removeItem(at:url) } }
            catch { archiveWarning = "删除本机历史失败"; return }
        }
        current = QuickThread();history = [];images = [];failed = nil;failedImages = [];sharedScope = nil;archiveWarning = nil
    }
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

    func change(_ thread:QuickThread) {
        guard !busy else { return }
        history.removeAll { $0.id == thread.id }
        if !current.temporary && (!current.rows.isEmpty || !current.draft.isEmpty || !images.isEmpty || failed != nil) {
            var old = current
            old.attachedImages = images;old.failedText = failed;old.failedAttachments = failedImages
            history.insert(old,at:0)
        }
        current = thread
        current.attachedImages = []; current.failedText = nil; current.failedAttachments = []
        failed = thread.failedText; failedImages = thread.failedAttachments; error = nil; skills = []
        images = thread.attachedImages; sharedScope = nil
    }
    func cancel(_ app:AppModel) async {
        let old = run
        run = UUID()
        let cancelled = run
        status = "正在确认取消…"; Haptics.impact()
        if let id = sid {
            sid = nil
            do {
                let (data,_) = try await app.client.raw("api/chat/sessions/\(id)/stop",method:"POST",
                    body:app.jsonBody(["request_id":old.uuidString]),timeout:5.5)
                let ack = try JSONDecoder().decode(SharedStopAck.self,from:data)
                if !ack.confirmed(old) && cancelled == run { error = "已停止本地等待，服务器尚未确认取消。" }
            } catch { if cancelled == run { self.error = "已停止本地等待，服务器尚未确认取消。" } }
        }
        if cancelled == run { busy = false; pending = ""; status = "" }
    }
    func send(_ app:AppModel, allowHistoryTransfer: Bool = false, onToolDispatch: ((String) -> Void)? = nil, requestID: UUID? = nil) async {
        let question = current.draft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard app.chatPrivacyPermits("quick", current.id.uuidString) else { return }
        guard !Task.isCancelled, app.authenticated, !busy, !model.isEmpty, !question.isEmpty || !images.isEmpty else { return }
        if !current.lastProvider.isEmpty && current.lastProvider != provider && !current.rows.isEmpty && !allowHistoryTransfer {
            error = "切换供应商后需要确认是否向新供应商发送历史。请从首页发送并确认。"
            return
        }
        if let scope = sharedScope, !scope.matches(provider, model, app.provider(provider)?.base_url ?? "") {
            sharedScope = nil
            error = "模型已切换，原共享授权失效，请重新选择。"
            return
        }
        let scope = sharedScope
        sharedScope = nil
        let token = requestID ?? UUID(); run = token
        failed = nil; failedImages = []; busy = true; error = nil; status = "正在思考…"
        defer { if run == token { busy = false; pending = ""; status = ""; sid = nil } }
        let limit = UserDefaults.standard.integer(forKey:"quickTurns")
        let tail = Array(current.rows.suffix(2 * (limit == 0 ? 5 : limit)))
        let selection = model
        let route = provider
        let level = effort
        let photos = images
        current.draft = ""; images = []
        current.rows.append(ChatMessage(role:"user",text:question,localImages:photos))
        let instructions = scope?.instructions ?? ""
        current.lastProvider = route
        do {
            let r:ChatSessionResponse = try await app.decode(ChatSessionResponse.self,path:"api/chat/sessions",method:"POST",payload:["provider":route,"model":selection,"title":"短对话"])
            guard let id = r.session?.id else { throw URLError(.badServerResponse) }
            defer { Task { _ = try? await app.client.raw("api/chat/sessions/\(id)",method:"DELETE") } }
            guard token == run else {return}
            guard !Task.isCancelled,app.authenticated else {
                if current.rows.last?.role=="user" && current.draft.isEmpty {
                    current.rows.removeLast();failed=question;failedImages=photos
                }
                return
            }
            sid = id
            var body:[String:Any] = ["text":question,"request_id":token.uuidString]
            if let scope { body["shared_scope"] = scope.payload }
            if !instructions.isEmpty { body["system"] = instructions }
            if caps[route] != nil {
                body["context"] = tail.map { ["role":$0.role,"content":$0.text] }
                if !level.isEmpty { body["reasoning_effort"] = level }
            } else if !tail.isEmpty {
                body["text"] = tail.map { ($0.role == "user" ? "我：" : "助手：") + $0.text }.joined(separator:"\n") + "\n我：" + (body["text"] as? String ?? question)
            }
            if !photos.isEmpty { body["images"] = photos.map { ["data":$0.base64EncodedString(),"media_type":"image/jpeg"] } }

            var done = false
            try await app.streamSSE(path:"api/chat/sessions/\(id)/messages",body:app.jsonBody(body)) { ev in
                guard token == run, !done else { return }
                switch ev.type {
                case "status": status = activityLabel(ev.stage)
                case "delta": if ev.reasoning != true { pending += ev.text ?? ""; status = "" }
                case "tool":
                    if ev.phase == "started" { onToolDispatch?(ev.name ?? "工具") }
                    status = (ev.phase == "failed" ? "工具调用失败 · " : (ev.phase == "completed" ? "工具完成 · " : "正在调用 ")) + (ev.name ?? "工具")
                case "error": error = ev.messageText ?? ev.text ?? "请求失败"
                case "done":
                    let answer = ev.messageText ?? ev.text ?? pending
                    if !answer.isEmpty {
                        current.rows.append(ChatMessage(role:"assistant",text:answer,model:ev.messageModel ?? selection))
                        done = true
                    }
                default: break
                }
            }
            if token == run && !done && error == nil { error = "未收到完整回复，可恢复原文后重试" }
        } catch { if token == run { self.error = error.localizedDescription } }
        if token == run && error != nil && current.rows.last?.role == "user" && current.draft.isEmpty {
            current.rows.removeLast(); failed = question; failedImages = photos
        }
    }
}
struct QuickChat: View {
    @ObservedObject var model:AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    @ObservedObject var q:QuickStore
    @State private var git = false
    @State private var picker = false
    @State private var archive = false
    @State private var compareModels = false
    @State private var reanswer:ReanswerSelection?
    @AppStorage("nexus.autoQuickTitle") private var autoQuickTitle = true
    @State private var savedReply:NexusSavedDocument?
    @State private var savedReplySession:UUID?
    @State private var savedReplyServer=""
    @State private var importing = false

    @State private var skills = false
    @State private var sharedKind: String?
    @State private var sharedQuery = ""
    @State private var sharedMention: SharedMention?
    @State private var sharedThread: UUID?
    @State private var crossProvider = false
    @State private var confirmClearHistory = false
    @State private var syncHistory = false
    @State private var naming = false
    @State private var query = ""
    #if os(iOS)
    @State private var photo:PhotosPickerItem?
    @State private var album = false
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
    private var replySaveAction:((String)->Void)? {
        guard currentPermits,let key=currentKey,!privacy.isProtected(key),!q.current.temporary else {return nil}
        return {text in
            guard currentPermits,let currentKey,!privacy.isProtected(currentKey),!q.current.temporary else {return}
            savedReplySession=q.current.id;savedReplyServer=model.serverURL
            savedReply=NexusSavedDocument(title:String(text.prefix(48)),text:text,source:"普通短对话回复")
        }
    }
    private func saveReply(_ doc:NexusSavedDocument)->Bool {
        guard savedReplySession==q.current.id,savedReplyServer==model.serverURL,currentPermits,
              let key=currentKey,!privacy.isProtected(key),!q.current.temporary else {return false}
        do{try NexusDocumentStore.add(doc,server:savedReplyServer);return true}
        catch{q.error="资料保存失败："+error.localizedDescription;return false}
    }
    private func relockCurrent(_ key: String) {
        guard privacy.protect(key) else { q.error = privacy.lastError; return }
        #if os(iOS)
        model.endLiveCall()
        #endif
        NexusReplyReader.shared.stop()
    }
    var label:String { ["":"自动","low":"低","medium":"中","high":"高","xhigh":"极高","none":"关闭","max":"最高","minimal":"极低","no_think":"关闭"][q.effort] ?? q.effort }
    var body: some View {
        VStack(spacing:0) {
            header.zIndex(2)
            if let key = currentKey, !currentPermits {
                NexusChatPrivacyGate(key: key, onUnlocked: {})
            } else if currentPermits {
                ConversationFeed(messages:q.current.rows,pending:q.pending,status:q.status,streaming:q.busy,conversationKey:"quick:"+q.current.id.uuidString,onEditUserMessage:{ text in if q.current.draft.isEmpty && !q.busy { q.current.draft = text } },onSaveReply:replySaveAction)
                    .id(q.current.id).frame(maxWidth:.infinity,maxHeight:.infinity).clipped().contentShape(Rectangle())
                composer.zIndex(1)
            } else { Text("无法确认会话身份，暂不可访问。").foregroundStyle(.secondary) }
        }
            .background(NexusBackdrop())
            .onChange(of: currentPermits) { allowed in
                if !allowed { savedReply=nil; git = false; picker = false; skills = false; syncHistory = false; crossProvider = false; naming = false; importing = false }
            }
            .sheet(isPresented:$git) { NavigationStack { RepositoryHub(model:model).toolbar { Button("完成") { git = false } } } }
            .sheet(isPresented:$picker) { selection }
            .sheet(isPresented:$archive) { threads }
            .sheet(isPresented:$compareModels) { ModelComparisonView(app:model) }
            .sheet(item:$reanswer){value in ModelReanswerView(app:model,sourceProvider:value.provider,sourceModel:value.model,question:value.question,originalAnswer:value.original,permits:{canReanswer(value)})}
            .sheet(item:$savedReply) { reply in NexusDocumentEditor(draft:reply,onSave:saveReply) }
            .sheet(isPresented:$syncHistory) { QuickHistorySyncView(app:model,q:q) }

            .sheet(isPresented:$skills) {
                SharedCapabilitiesSheet(app:model,provider:q.provider,modelID:q.model,prior:q.sharedScope,initialSearch:sharedQuery,initialKind:sharedKind) { scope in
                    guard currentPermits, sharedThread == q.current.id else { return }
                    q.sharedScope = scope
                    if scope != nil, let mention = sharedMention { q.current.draft = mention.removing(from:q.current.draft) }
                }
            }
            .confirmationDialog("向新供应商共享当前会话历史？",isPresented:$crossProvider,titleVisibility:.visible) {
                Button("同意并发送") { Task { await q.send(model,allowHistoryTransfer:true) } }
                Button("取消",role:.cancel) {}
            } message: { Text("接收方：\(model.providerName(q.provider))。历史可能包含此前共享资料的回复。") }
            .confirmationDialog("清除本机短对话历史？",isPresented:$confirmClearHistory,titleVisibility:.visible) {
                Button("清除当前及历史记录",role:.destructive) { q.clearHistory() }
                Button("取消",role:.cancel) {}
            } message: { Text("只删除本机普通短对话，不会删除服务器或 Hermes 会话。") }
            .alert("重命名",isPresented:$naming) { if currentPermits { TextField("标题",text:$q.current.title); Button("完成") {} } }
            .fileImporter(isPresented:$importing,allowedContentTypes:[.text,.json,.sourceCode]) { result in
                guard currentPermits else { return }
                do { q.current.draft += "\n" + (try readNexusText(result.get())) } catch { q.error = error.localizedDescription }
            }
            .task {
                guard model.authenticated else { return }
                q.activateHistory(model.serverURL)
                await model.refreshProviders()
                if q.model.isEmpty {
                    let prefs = ModelPreferences.load()
                    if let saved = prefs.quickChoice {
                        if let p = model.providers.first(where:{$0.id == saved.provider && $0.isConfigured && $0.isEnabled && ($0.models ?? []).contains(saved.model)}) {
                            q.provider = p.id; q.model = saved.model; q.effort = saved.effort
                        } else { q.error = "上次选择的供应商或模型不可用，请重新选择，不会自动切换收费渠道。" }
                    } else if let p = model.providers.first(where:{$0.isConfigured && $0.isEnabled && $0.models?.isEmpty == false}) {
                        q.provider = p.id; q.model = p.selected_model ?? p.models?.first ?? ""
                    }
                }
                typealias Caps = [String:[String:[String]]]
                q.caps = (try? await model.client.decode(Caps.self,path:"api/providers/capabilities")) ?? [:]
                if !(q.caps[q.provider]?[q.model] ?? []).contains(q.effort) { q.effort = "" }
            }
    }
    var header:some View {
        HStack {
            Button { archive = true } label: { Image(systemName:"line.3.horizontal").frame(width:44,height:44).contentShape(Rectangle()).nexusGlass() }.accessibilityLabel("短对话记录").accessibilityIdentifier("home.history")
            Spacer()
            if q.current.temporary { Label("临时",systemImage:"eye.slash").font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button { q.change(QuickThread()); picker = q.model.isEmpty } label: { Image(systemName:"square.and.pencil").frame(width:44,height:44).contentShape(Rectangle()) }.disabled(q.busy).accessibilityLabel("新对话").accessibilityIdentifier("home.new")
                Menu {
                    if currentPermits && q.current.rows.last?.role == "assistant" && q.current.rows.count >= 2 {
                        Button("重新生成") {
                            let question = q.current.rows[q.current.rows.count-2]
                            q.current.rows.removeLast(2)
                            q.current.draft = question.text; q.images = question.localImages; submit()
                        }.disabled(q.busy || !q.current.draft.isEmpty || !q.images.isEmpty)
                    }
                    if let value=alternateQuestion {Button("其他模型重新回答"){reanswer=value}.disabled(q.busy)}
                    if currentPermits {
                        Toggle("自动短对话标题",isOn:$autoQuickTitle)
                        Button("重命名") { naming = true }
                        Button(q.current.pinned ? "取消置顶" : "置顶") { q.current.pinned.toggle() }
                        ShareLink(item:q.current.rows.map{$0.text}.joined(separator:"\n\n")) { Label("分享",systemImage:"square.and.arrow.up") }
                        Button("归档") { q.current.archived = true; q.change(QuickThread()) }.disabled(q.busy || q.current.temporary)
                        if let key = currentKey, !q.current.temporary {
                            Button(privacy.isProtected(key) ? "锁定此会话" : "启用本机会话隐私锁") { relockCurrent(key) }
                                .disabled(q.busy || !privacy.biometricAvailable)
                            if privacy.isProtected(key) {
                                Button("取消此会话隐私锁") { Task { if !(await privacy.disableProtection(key)) { q.error = privacy.lastError } } }.disabled(q.busy)
                            }
                        }
                        Button("跨设备文字历史") { syncHistory = true }.disabled(q.busy)
                    }
                    Button("临时对话（不保存本机记录）") { q.change(QuickThread(temporary:true)) }.disabled(q.busy)
                    Button("清除本机短对话历史",role:.destructive) { confirmClearHistory = true }.disabled(q.busy || ([q.current] + q.history).contains { !q.privacyPermits($0) })
                    Button("模型同题对比") { compareModels=true }.disabled(q.busy)
                    Button("设置") { model.showSettings = true }
                } label: { Image(systemName:"ellipsis").frame(width:44,height:44).contentShape(Rectangle()) }.accessibilityIdentifier("home.more")
            }.padding(.horizontal,6).nexusGlass()
        }.buttonStyle(.plain).padding(.horizontal,18).padding(.vertical,6)
    }
    var composer:some View {
        VStack(alignment:.leading,spacing:3) {
            if let failed = q.failed { Button("恢复未发送的内容") { q.current.draft = failed; q.images = q.failedImages; q.failed = nil }.padding(.horizontal).disabled(!q.current.draft.isEmpty || !q.images.isEmpty) }
            if let warning = q.archiveWarning { Text(warning).font(.footnote).foregroundStyle(.orange).padding(.horizontal) }
            if let error = q.error ?? model.providersError { Text(error).font(.footnote).foregroundStyle(.red).padding(.horizontal) }
            if q.sharedScope != nil || !q.images.isEmpty {
                ScrollView(.horizontal) { HStack {
                    if let scope = q.sharedScope {
                        ForEach(Array(scope.labels.enumerated()),id:\.offset) { _,label in Button(label) { openShared() }.font(.caption).accessibilityLabel("查看共享 "+label) }
                        Button("清除共享 ×") { q.sharedScope = nil }.accessibilityLabel("清除本轮共享授权")
                    }
                    ForEach(Array(q.images.enumerated()),id:\.offset) { idx,data in
                        Button { q.images.remove(at:idx) } label: { nexusImageFromData(data)?.resizable().scaledToFit().frame(height:52) }
                    }
                } }.padding(.horizontal)
            }
            if !model.repoContext.isEmpty {
                Button("移除待选 GitHub · "+String(model.repoContext.prefix(while:{$0 != "\n"}))+" ×") { model.repoContext = "" }.font(.caption).padding(.horizontal)
            }
            if let mention = SharedMention.parse(q.current.draft) {
                Button { openShared(kind:mention.kind,mention:mention) } label: {
                    Label(mention.label, systemImage:mention.kind == "skill" ? "sparkles":"at")
                }.font(.caption).padding(.horizontal).disabled(q.busy || q.model.isEmpty)
            }
            HStack(spacing:0) {
            Button { picker = true } label: {
                HStack(spacing:6) {
                    Text(q.model.isEmpty ? "选择模型" : (ModelPreferences.load().alias(q.provider,q.model) ?? shortModel(q.model))).lineLimit(1)
                    Image(systemName:"chevron.down").font(.caption2)
                }.font(.subheadline.weight(.medium)).padding(.horizontal,16).frame(minHeight:35)
            }.buttonStyle(.plain).disabled(q.busy).accessibilityIdentifier("home.model")
            Menu {
                ForEach([""] + (q.caps[q.provider]?[q.model] ?? []).filter{!$0.isEmpty},id:\.self) { strength in
                    Button {
                        q.effort = strength
                        var prefs = ModelPreferences.load()
                        prefs.select(ModelIdentity(provider:q.provider,model:q.model),effort:strength,dot:false);prefs.save()
                    } label: { Label(effortName(strength),systemImage:q.effort == strength ? "checkmark.circle.fill" : "circle") }
                }
            } label: { Text(label).font(.caption).foregroundStyle(.secondary).frame(minHeight:44) }
                .disabled(q.busy || (q.caps[q.provider]?[q.model] ?? []).isEmpty).accessibilityLabel("当前推理强度 "+label)
            Spacer(minLength:0)
            Button { openShared() } label: { Image(systemName:"lock.doc").frame(width:44,height:44).contentShape(Rectangle()) }.disabled(q.busy || q.model.isEmpty).accessibilityLabel("共享权限").accessibilityIdentifier("home.shared")
            Button { git = true } label: { Image(systemName:"folder.badge.plus").frame(width:44,height:44).contentShape(Rectangle()) }.accessibilityLabel("关联 GitHub 项目")
            #if os(iOS)
            Button { if q.model.isEmpty { picker = true } else { model.beginLiveCall(mode:"quick") } } label: { Image(systemName:"waveform").frame(width:44,height:44).contentShape(Rectangle()) }.accessibilityLabel("模型语音通话").disabled(q.busy)
            #endif
            }.buttonStyle(.plain).padding(.trailing,8)
            #if os(iOS)
            ChatInput(text:$q.current.draft,streaming:q.busy,hasFiles:!q.images.isEmpty,image:{album=true},file:{importing=true},camera:{if UIImagePickerController.isSourceTypeAvailable(.camera) {camera=true} else {q.error="相机不可用"}},skills:{openShared(kind:"skill")},connectors:{openShared(kind:"connector")},microphone:{dictating=true},pasteImage:{ if let image = UIPasteboard.general.image { add(image) } else { q.error = "剪贴板没有图片" } },submit:submit)
                .photosPicker(isPresented:$album,selection:$photo,matching:.images)
                .onChange(of:photo) { item in Task { if let d = try? await item?.loadTransferable(type:Data.self),let im = UIImage(data:d) { add(im) }; photo=nil } }
                .sheet(isPresented:$camera) { NexusCameraPicker { add($0) } }
                .sheet(isPresented:$dictating) { NexusDictationSheet { q.current.draft += $0 } }
            #else
            ChatInput(text:$q.current.draft,streaming:q.busy,skills:{openShared(kind:"skill")},connectors:{openShared(kind:"connector")},submit:submit)
            #endif
        }.padding(.top,5).nexusGlass(radius:28).padding(.horizontal,12).padding(.bottom,5)
    }
    #if os(iOS)
    func add(_ image:UIImage) {
        guard currentPermits else { return }
        guard q.images.count < 4, let data = image.jpegData(compressionQuality:0.72), data.count < 4000000 else { q.error = "最多 4 张，每张小于 4 MB"; return }
        q.images.append(data)
    }
    #endif
    func submit() {
        guard currentPermits else { return }
        if q.model.isEmpty { picker = true; return }
        if !q.busy && !q.current.lastProvider.isEmpty && q.current.lastProvider != q.provider && !q.current.rows.isEmpty { crossProvider = true; return }
        Task { if q.busy { await q.cancel(model) } else { await q.send(model) } }
    }
    var selection:some View {
        ModelPanel(model:model,dot:false,choice:RouteChoice(provider:q.provider,model:q.model,effort:q.effort))
    }
    var threads:some View {
        NavigationStack {
            List {
                Button("新对话") { q.change(QuickThread()); archive = false }
                Button("临时对话（不保存本机记录）") { q.change(QuickThread(temporary:true)); archive = false }
                ForEach(["置顶","最近","归档"],id:\.self) { group in
                    Section(group) {
                        ForEach(q.history.filter { ($0.archived ? "归档" : ($0.pinned ? "置顶" : "最近")) == group && (query.isEmpty || (q.privacyPermits($0) && $0.name.localizedCaseInsensitiveContains(query))) }) { thread in
                            Button(q.privacyPermits(thread) ? thread.name : "受保护会话") { q.change(thread); archive = false }
                                .swipeActions { if q.privacyPermits(thread) { Button("删除",role:.destructive) { q.history.removeAll{$0.id == thread.id} } } }
                        }
                    }
                }
            }.disabled(q.busy).navigationTitle("短对话").searchable(text:$query)
            .toolbar { Button("关闭") { archive = false } }
        }
    }
}
func readNexusText(_ url:URL) throws -> String {
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max) <= 256000 else { throw URLError(.dataLengthExceedsMaximum) }
    return try String(contentsOf:url,encoding:.utf8)
}
