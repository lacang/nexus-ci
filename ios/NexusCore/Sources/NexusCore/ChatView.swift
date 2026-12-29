import SwiftUI
import UniformTypeIdentifiers

struct PendingImage: Identifiable, Equatable {
    let id: UUID
    let name: String
    let mime: String
    let data: Data
    init(id:UUID=UUID(),name:String,mime:String,data:Data){self.id=id;self.name=name;self.mime=mime;self.data=data}
}

struct EnginePickerView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    private func choose(_ engine: ChatEngine) {
        dismiss()
        model.selectedTab = .chat
        Task { await model.selectEngine(engine) }
    }
    private func option(_ title: String, _ icon: String, _ engine: ChatEngine) -> some View {
        Button { choose(engine) } label: {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                if model.selectedTab == .chat && model.selectedEngine == engine { Image(systemName: "checkmark") }
            }
        }
    }
    var body: some View {
        NavigationStack {
            List {
                Button { dismiss(); model.selectedTab = .dot } label: {
                    Label("Dot", systemImage: "sparkles")
                }
                ForEach(model.providers) { p in
                    if p.isConfigured {
                        option(p.name, "bubble.left", .provider(p.id))
                    }
                }
                if let id = model.selectedEngine.providerId, model.selectedTab == .chat,
                   model.chatPrivacyPermits("provider:" + id, model.providerCurrentSession[id]),
                   let provider = model.provider(id), let models = provider.models, !models.isEmpty {
                    Section("当前对话的模型") {
                        ForEach(models, id: \.self) { name in
                            Button {
                                dismiss()
                                Task {
                                    if let sid = model.providerCurrentSession[id] {
                                        model.providerError = await model.setProviderSessionModel(id, sid: sid, model: name)
                                    } else {
                                        _ = await model.newProviderSession(id, model: name)
                                    }
                                }
                            } label: {
                                HStack {
                                    Text(name)
                                    Spacer()
                                    if name == (model.providerCurrentSessionInfo(id)?.model ?? provider.selected_model) {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }.disabled(model.providerStreaming[id] == true)
                        }
                    }
                }
                Section {
                    #if os(iOS)
                    ForEach([MobileSite.hermes,.server,.mac]) { site in
                        Button {
                            model.pendingMobile = site
                            dismiss()
                        } label: {
                            Label(site == .hermes ? "Hermes 手机版":"DSH · " + site.name, systemImage:"globe")
                        }
                    }
                    #else
                    option("Hermes", "sparkles", .hermes)
                    option("DSH Server", "server.rack", .dsh)
                    option("DSH Mac", "laptopcomputer", .dshmac)
                    #endif
                    option("Codex", "terminal", .codex)
                }
                if let err = model.providersError {
                    ErrorBanner(err) { Task { await model.refreshProviders() } }
                }
                NavigationLink { ProvidersView(model: model) } label: {
                    Label("管理模型与 API", systemImage: "slider.horizontal.3")
                }
            }
            .tint(.primary)
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
            .nexusNavigationSurface()
            .navigationTitle("切换对话")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .task { if model.providers.isEmpty { await model.refreshProviders() } }
        }
    }
}

// MARK: - 模型对话
struct ModelChatView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    let providerId: String
    var findTarget: UUID? = nil
    @State private var showImagePicker = false
    @State private var showFilePicker = false
    @State private var pendingImages: [PendingImage] = []
    @State private var pendingFiles: [PendingAttachment] = []
    @State private var pickerError: String?
    @State private var sharedScope: SharedScope?
    @State private var reanswer:ReanswerSelection?
    @State private var showShared = false
    @State private var sharedKind: String?
    @State private var sharedQuery = ""
    @State private var sharedMention: SharedMention?
    @State private var sharedSession: String?
    @State private var pickerSid: String?
    @State private var pickerKey:String?
    @State private var pickerOrigin:String?
    @State private var pickerBatchLoading=false
    @State private var pickerBatchProgress=""
    @State private var draftText=""
    @State private var recoveryAttempt:ProviderDraftAttempt?
    @State private var preparingSend=false
    @State private var confirmRestore=false
    @State private var confirmDiscard=false
    @State private var unboundAvailable=false
    @State private var confirmUnbound=false
    @State private var draftStorageReady=false
    @State private var savedReply:NexusSavedDocument?
    @State private var savedReplySession:String?
    @State private var savedReplyServer=""

    private var provider: Provider? { model.provider(providerId) }
    private var session: ChatSessionInfo? { model.providerCurrentSessionInfo(providerId) }
    private var actualModel: String { session?.model ?? provider?.selected_model ?? provider?.models?.first ?? "" }
    private var messages: [ChatMessage] { model.providerMessages[providerId] ?? [] }
    private var streaming: Bool { model.providerStreaming[providerId] == true }
    private func inlineProviderScope()->NexusComposerScope? {
        guard model.authenticated,!model.locked,!streaming,!preparingSend,draftStorageReady,model.chatPrivacyPermits("provider:"+providerId,session?.id) else{return nil}
        return NexusComposerScope(server:model.serverURL,login:model.cookie,session:"provider:"+providerId+":"+(session?.id ?? "new"),turn:model.providerTurns[providerId]?.uuidString ?? "idle",privacyEpoch:privacy.policy.epoch)
    }
    private var draft: Binding<String> {
        $draftText
    }
    private var alternateQuestion:ReanswerSelection? {
        guard let sid=session?.id,let key=model.chatPrivacyKey("provider:"+providerId,sid),!privacy.isProtected(key),
              model.chatPrivacyPermits("provider:"+providerId,sid),messages.count>=2,
              let answer=messages.last,answer.role=="assistant",let question=messages.dropLast().last,question.role=="user",!question.text.isEmpty else{return nil}
        let source=answer.model ?? actualModel
        guard !source.isEmpty else{return nil}
        return ReanswerSelection(server:model.serverURL,session:sid,provider:providerId,model:source,question:question.text,original:answer.text)
    }
    private func canReanswer(_ value:ReanswerSelection)->Bool {
        value.server==model.serverURL && model.providerCurrentSession[providerId]==value.session &&
        model.chatPrivacyPermits("provider:"+providerId,value.session) &&
        model.chatPrivacyKey("provider:"+providerId,value.session).map{!privacy.isProtected($0)}==true
    }
    private var draftEditAction: ((String) -> Void)? {
        guard let sid = session?.id, let key = pickerKey, draftStorageReady, !streaming, !preparingSend,
              draftText.isEmpty, pendingImages.isEmpty, pendingFiles.isEmpty, model.chatPrivacyPermits("provider:"+providerId,sid) else { return nil }
        let server = model.serverURL
        return { text in
            guard model.authenticated, !model.locked, server == model.serverURL, key == pickerKey,
                  model.providerCurrentSession[providerId] == sid, model.chatPrivacyPermits("provider:"+providerId,sid),
                  draftStorageReady, !streaming, !preparingSend, draftText.isEmpty, pendingImages.isEmpty, pendingFiles.isEmpty else { return }
            draftText = text
        }
    }
    private var replySaveAction:((String)->Void)? {
        guard let sid=session?.id,let key=model.chatPrivacyKey("provider:"+providerId,sid),!privacy.isProtected(key),
              model.chatPrivacyPermits("provider:"+providerId,sid) else {return nil}
        return {text in
            guard model.providerCurrentSession[providerId]==sid,!privacy.isProtected(key),model.chatPrivacyPermits("provider:"+providerId,sid) else{return}
            savedReplySession=sid;savedReplyServer=model.serverURL
            savedReply=NexusSavedDocument(title:String(text.prefix(48)),text:text,source:"模型回复")
        }
    }
    private func saveReply(_ doc:NexusSavedDocument)->Bool {
        guard let sid=savedReplySession,model.providerCurrentSession[providerId]==sid,savedReplyServer==model.serverURL,
            let key=model.chatPrivacyKey("provider:"+providerId,sid),!privacy.isProtected(key),model.chatPrivacyPermits("provider:"+providerId,sid) else{return false}
        do{try NexusDocumentStore.add(doc,server:savedReplyServer);return true}
        catch{pickerError="资料保存失败："+error.localizedDescription;return false}
    }
    private func openShared(kind: String? = nil, mention: SharedMention? = nil) {
        guard !streaming, !actualModel.isEmpty, model.chatPrivacyPermits("provider:" + providerId,session?.id) else { return }
        sharedSession = session?.id; sharedKind = kind; sharedQuery = mention?.query ?? ""; sharedMention = mention; showShared = true
    }

    var body: some View {
        VStack(spacing: 0) {
            if let err = model.providerError {
                ErrorBanner(err) { Task { await model.loadProviderSessions(providerId) } }
                    .padding(.horizontal, NexusSpace.md)
                    .padding(.bottom, NexusSpace.sm)
            }
            if let p = provider, p.isConfigured == false {
                HStack(spacing: NexusSpace.sm) {
                    Image(systemName: "key").foregroundStyle(Color.nexusWarning)
                    Text("未配置 API Key，请先在供应商设置中填写。")
                        .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                    Spacer()
                    NavigationLink("去配置") { ProvidersView(model: model) }
                        .font(NexusFont.caption.weight(.medium))
                }
                .padding(.horizontal, NexusSpace.lg)
                .padding(.vertical, NexusSpace.sm)
                .background(Color.nexusWarning.opacity(0.08))
            }
            ConversationFeed(messages: messages, pending: model.providerPendingText[providerId] ?? "",
                             status: model.providerPendingStatus[providerId] ?? "", streaming: streaming,
                             conversationKey:session.map { "provider:"+providerId+":"+$0.id },liveToolRecords:model.providerLiveTools[providerId]?.rows(for:session?.id) ?? [],liveToolTextOffsets:model.providerLiveTools[providerId]?.positions(for:session?.id) ?? [],receiptModel:model,receiptContext:session.map{NexusReceiptContext(scope:"provider:"+providerId,session:$0.id,provider:true)},scrollTarget:findTarget,onEditUserMessage:draftEditAction,onSaveReply:replySaveAction)
                .id(model.providerCurrentSession[providerId])
            composer
        }
        .sheet(isPresented: $model.showChatHistory) {
            ProviderSessionsView(model: model, providerId: providerId)
        }
        .sheet(item:$savedReply){reply in NexusDocumentEditor(draft:reply,model:model,onSave:saveReply)}
        .sheet(item:$reanswer){value in ModelReanswerView(app:model,sourceProvider:value.provider,sourceModel:value.model,question:value.question,originalAnswer:value.original,permits:{canReanswer(value)})}
        .sheet(isPresented:$showShared) {
            SharedCapabilitiesSheet(app:model,provider:providerId,modelID:actualModel,prior:sharedScope,initialSearch:sharedQuery,initialKind:sharedKind) { scope in
                guard sharedSession == session?.id, model.chatPrivacyPermits("provider:" + providerId,session?.id) else { return }
                sharedScope = scope
                if scope != nil, let mention = sharedMention { draft.wrappedValue = mention.removing(from:draft.wrappedValue) }
            }
        }
        .onAppear { movePicker(to: model.providerCurrentSession[providerId]) }
        .onChange(of: model.providerCurrentSession[providerId]) { sid in movePicker(to: sid); sharedScope = nil;savedReply=nil }
        .onDisappear { closeComposer() }
        .onChange(of:model.serverURL){_ in movePicker(to:model.providerCurrentSession[providerId])}
        .onChange(of:draftText){_ in persistDraft()}
        .onChange(of:pendingImages){_ in persistDraft()}
        .onChange(of:pendingFiles){_ in persistDraft()}
        .onChange(of:privacy.policy.epoch){_ in
            if let sid=model.providerCurrentSession[providerId],!model.chatPrivacyPermits("provider:"+providerId,sid) {closeComposer()}
            else{movePicker(to:model.providerCurrentSession[providerId])}
        }
        .confirmationDialog("恢复原输入为新草稿？",isPresented:$confirmRestore,titleVisibility:.visible){
            Button("已核对原会话，恢复草稿（不会发送）"){restoreAttempt()}
            Button("取消",role:.cancel){}
        }message:{Text("原请求可能已提交或计费。恢复仅编辑草稿，不会自动重试；再次发送需要你亲自确认。")}
        .confirmationDialog("恢复未建会话时保存的输入？",isPresented:$confirmUnbound,titleVisibility:.visible){
            Button("恢复到当前会话草稿（不发送）"){restoreUnbound()}
            Button("取消",role:.cancel){}
        }message:{Text("仅在当前草稿为空时恢复本机输入，不会自动提交模型。")}
        .confirmationDialog("删除本机待核对的原输入？",isPresented:$confirmDiscard,titleVisibility:.visible){
            Button("删除保存的副本",role:.destructive){discardAttempt()}
            Button("取消",role:.cancel){}
        }
        .onChange(of:actualModel) { _ in sharedScope = nil }
        .fileImporter(isPresented:$showImagePicker,allowedContentTypes:[.image],allowsMultipleSelection:true) { result in
            handleImagePick(result)
        }
        .fileImporter(isPresented:$showFilePicker,allowedContentTypes:[.item],allowsMultipleSelection:true) { result in
            handleFilePick(result)
        }
    }

    private var composer: some View {
        VStack(spacing: NexusSpace.xs) {
            HStack {
                if let value=alternateQuestion {Button("其他模型回答"){reanswer=value}.disabled(streaming)}
                Button { openShared() } label: { Label("共享权限",systemImage:"lock.doc") }
                    .disabled(streaming || actualModel.isEmpty)
                if let scope = sharedScope {
                    Button("共享 \(scope.labels.count) 项 ×") { sharedScope = nil }
                }
                Spacer()
            }.font(.caption).padding(.horizontal,NexusSpace.md)
            recoveryNotice
            if unboundAvailable,!streaming,!preparingSend {
                Button("恢复未建会话时保存的草稿"){confirmUnbound=true}.font(.caption).disabled(!snapshot().empty)
            }
            if let err = pickerError {
                Text(err).font(NexusFont.caption).foregroundStyle(Color.nexusDanger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, NexusSpace.md)
            }
            if let mention = SharedMention.parse(draft.wrappedValue) {
                Button { openShared(kind:mention.kind,mention:mention) } label: {
                    Label(mention.label, systemImage:mention.kind == "skill" ? "sparkles":"at")
                }.font(.caption).padding(.horizontal,NexusSpace.md).disabled(streaming || actualModel.isEmpty)
            }
            if pickerBatchLoading {ProgressView(pickerBatchProgress).font(.caption).padding(.horizontal)}
            ChatInput(text: draft, streaming: streaming, hasFiles: !pendingImages.isEmpty || !pendingFiles.isEmpty,
                      image: { pickerOrigin=pickerKey; showImagePicker = true }, file: { pickerOrigin=pickerKey; showFilePicker = true }, skills: { openShared(kind:"skill") }, connectors: { openShared(kind:"connector") },dictationScope:inlineProviderScope,attachmentTray:providerAttachmentTray) {
                if streaming {
                    Task { await model.stopProvider(providerId) }
                } else {
                    guard !pickerBatchLoading else{return}
                    Task { await submitProviderDraft() }
                }
            }.disabled(pickerBatchLoading && !streaming)
        }
    }
    private var providerAttachmentTray:AnyView? {
        guard !pendingImages.isEmpty || !pendingFiles.isEmpty else{return nil}
        return AnyView(ScrollView(.horizontal,showsIndicators:false){
            LazyHStack(spacing:8){
                ForEach(pendingImages){img in
                    NexusDraftImagePreview(data:img.data,name:img.name,locked:streaming || preparingSend){
                        guard !streaming,!preparingSend else{return}
                        pendingImages.removeAll{$0.id==img.id}
                    }
                }
                ForEach(pendingFiles){f in
                    NexusDraftChip(name:f.name,icon:"doc",locked:streaming || preparingSend){
                        guard !streaming,!preparingSend else{return}
                        pendingFiles.removeAll{$0.id==f.id}
                    }
                }
            }.padding(.horizontal,7).padding(.top,7)
        }.frame(height:pendingImages.isEmpty ? 48:83))
    }
    @ViewBuilder private var recoveryNotice:some View {
        if let attempt=recoveryAttempt,!streaming,!preparingSend {
            VStack(alignment:.leading,spacing:6){
                Text(attempt.outcome=="not_dispatched" ? "原输入未发送，附件与文字已保留。" : "原请求尚需核实；不会自动重试或重复计费。").font(.caption)
                HStack {
                    Button("核对后恢复原草稿"){confirmRestore=true}
                        .disabled(!draftText.isEmpty || !pendingImages.isEmpty || !pendingFiles.isEmpty)
                    Button("删除原输入副本",role:.destructive){confirmDiscard=true}
                }.font(.caption)
            }.padding(.horizontal,NexusSpace.md).foregroundStyle(.secondary)
        }
    }
    private func snapshot()->ProviderDraftRecord {
        ProviderDraftRecord(text:draftText,images:pendingImages.map{ProviderDraftAttachment(id:$0.id,name:$0.name,mime:$0.mime,data:$0.data)},
                            files:pendingFiles.map{ProviderDraftAttachment(id:$0.id,name:$0.name,mime:$0.mimeType,data:$0.data)},attempt:recoveryAttempt)
    }
    private func apply(_ record:ProviderDraftRecord) {
        draftText=record.text
        pendingImages=record.images.map{PendingImage(id:$0.id,name:$0.name,mime:$0.mime,data:$0.data)}
        pendingFiles=record.files.map{PendingAttachment(id:$0.id,name:$0.name,mimeType:$0.mime,data:$0.data)}
        recoveryAttempt=record.attempt
    }
    private func persistDraft() {
        guard let key=pickerKey,draftStorageReady else{return}
        let value=snapshot()
        do{try ProviderDraftArchive.write(value,key:key);ProviderDraftArchive.clearMemory(key)}
        catch{ProviderDraftArchive.keepInMemory(value,key:key);pickerError="草稿/附件尚未安全保存，暂保留在内存（退出应用可能丢失）；旧记录未覆盖："+error.localizedDescription}
    }
    private func closeComposer() {
        persistDraft()
        pickerKey=nil;pickerSid=nil;draftStorageReady=false;unboundAvailable=false
        apply(ProviderDraftRecord())
    }
    private func movePicker(to sid:String?) {
        let next=ProviderDraftArchive.key(server:model.serverURL,provider:providerId,session:sid)
        if pickerKey==next{return}
        persistDraft()
        pickerKey=nil;draftStorageReady=false
        apply(ProviderDraftRecord())
        pickerSid=sid
        if let sid,!model.chatPrivacyPermits("provider:"+providerId,sid){return}
        pickerKey=next
        do{
            if let retained=ProviderDraftArchive.memory(next){apply(retained)}
            else{apply(try ProviderDraftArchive.read(next))}
            draftStorageReady=true
            refreshUnbound()
        }
        catch{pickerError="原会话草稿读取失败，旧记录未覆盖："+error.localizedDescription}
    }
    @MainActor private func submitProviderDraft() async {
        guard !preparingSend,!streaming,draftStorageReady else{return}
        if recoveryAttempt != nil {pickerError="先核对原请求，恢复或删除原输入副本；不会自动重新发送。";return}
        let original=snapshot()
        guard !original.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !original.images.isEmpty || !original.files.isEmpty else{return}
        let server=model.serverURL
        guard let origin=pickerKey else{return}
        preparingSend=true;defer{preparingSend=false}
        var sid=model.providerCurrentSession[providerId]
        if sid==nil || sid?.isEmpty==true {
            guard let created=await model.newProviderSession(providerId),model.serverURL==server,
                  model.providerCurrentSession[providerId]==created else{return}
            sid=created
            movePicker(to:created)
            guard draftStorageReady,snapshot().empty else{pickerError="新会话已有草稿，原输入仍在未建会话的本机档案；未发送。";return}
            // Move the unsent draft only after the new session was confirmed and persistence succeeds.
            guard let newKey=pickerKey else{return}
            do{
                try ProviderDraftArchive.write(original,key:newKey)
                apply(original)
                if (try ProviderDraftArchive.read(origin))==original{try ProviderDraftArchive.write(ProviderDraftRecord(),key:origin);ProviderDraftArchive.clearMemory(origin)}
                refreshUnbound()
            }catch{pickerError="无法安全转移原输入，未发送："+error.localizedDescription;return}
        }
        guard let sid,let key=pickerKey,model.providerCurrentSession[providerId]==sid,model.serverURL==server,
              model.chatPrivacyPermits("provider:"+providerId,sid) else{return}
        let value=snapshot()
        guard value.attempt==nil else{return}
        let turn=UUID()
        let attempt=ProviderDraftAttempt(id:turn,text:value.text,images:value.images,files:value.files,outcome:"review")
        var pending=ProviderDraftRecord()
        pending.attempt=attempt
        do{try ProviderDraftArchive.write(pending,key:key);ProviderDraftArchive.clearMemory(key)}
        catch{pickerError="发送前无法保存可恢复副本，未发送："+error.localizedDescription;return}
        let scope=sharedScope
        sharedScope=nil
        apply(pending)
        let imageBytes=attempt.images.map(\.data)
        let files=attempt.files.map{PendingAttachment(id:$0.id,name:$0.name,mimeType:$0.mime,data:$0.data)}
        let outcome=await model.sendProviderWithReceipt(providerId,text:attempt.text,files:files,sharedScope:scope,requestID:turn,expectedSession:sid,rawImages:imageBytes)
        do{
            // Complete exactly the original record; a newer draft or another session is never cleared.
            let current:ProviderDraftRecord
            if pickerKey==key {current=snapshot()}
            else if let retained=ProviderDraftArchive.memory(key){current=retained}
            else{current=try ProviderDraftArchive.read(key)}
            let next=ProviderDraftArchive.reconcile(current,id:turn,outcome:outcome)
            try ProviderDraftArchive.write(next,key:key);ProviderDraftArchive.clearMemory(key)
            if pickerKey==key {apply(next)}
        }catch{if pickerKey==key{pickerError="无法更新本机回执，保留原副本，勿直接重发："+error.localizedDescription}}
    }
    private func refreshUnbound(){
        guard pickerSid != nil else{unboundAvailable=false;return}
        let key=ProviderDraftArchive.key(server:model.serverURL,provider:providerId,session:nil)
        let saved=ProviderDraftArchive.memory(key) ?? (try? ProviderDraftArchive.read(key))
        unboundAvailable=saved.map{!$0.empty && $0.attempt==nil} ?? false
    }
    private func restoreUnbound(){
        guard snapshot().empty,let current=pickerKey,let sid=pickerSid,model.providerCurrentSession[providerId]==sid,
              model.chatPrivacyPermits("provider:"+providerId,sid) else{return}
        let key=ProviderDraftArchive.key(server:model.serverURL,provider:providerId,session:nil)
        do{
            let saved:ProviderDraftRecord
            if let retained=ProviderDraftArchive.memory(key){saved=retained}else{saved=try ProviderDraftArchive.read(key)}
            guard saved.attempt==nil,!saved.empty else{return}
            try ProviderDraftArchive.write(saved,key:current);apply(saved)
            try ProviderDraftArchive.write(ProviderDraftRecord(),key:key);ProviderDraftArchive.clearMemory(key)
            refreshUnbound()
        }catch{pickerError="原输入未安全恢复："+error.localizedDescription}
    }
    private func restoreAttempt() {
        guard let key=pickerKey,let restored=ProviderDraftArchive.restore(snapshot()) else{return}
        do{try ProviderDraftArchive.write(restored,key:key);ProviderDraftArchive.clearMemory(key);apply(restored);pickerError=nil}
        catch{pickerError="恢复失败："+error.localizedDescription}
    }
    private func discardAttempt() {
        guard let key=pickerKey else{return}
        var record=snapshot();record.attempt=nil
        do{try ProviderDraftArchive.write(record,key:key);ProviderDraftArchive.clearMemory(key);apply(record);pickerError=nil}
        catch{pickerError="删除未完成："+error.localizedDescription}
    }
    private func handleImagePick(_ result:Result<[URL],Error>){handleProviderBatch(result,imageOnly:true)}
    private func handleFilePick(_ result:Result<[URL],Error>){handleProviderBatch(result,imageOnly:false)}
    private func handleProviderBatch(_ result:Result<[URL],Error>,imageOnly:Bool){
        guard let origin=pickerOrigin,origin==pickerKey,!pickerBatchLoading else{return}
        guard model.providerCurrentSession[providerId]==nil || model.chatPrivacyPermits("provider:"+providerId,model.providerCurrentSession[providerId]) else{return}
        guard case let .success(urls)=result else {pickerOrigin=nil;return}
        guard !urls.isEmpty else{pickerOrigin=nil;return}
        pickerBatchLoading=true;pickerError=nil
        Task { @MainActor in
            defer{pickerBatchLoading=false;pickerBatchProgress="";if pickerOrigin==origin{pickerOrigin=nil}}
            var failures=0
            for (index,url) in urls.enumerated(){
                guard pickerOrigin==origin,origin==pickerKey,!streaming,!preparingSend else{return}
                pickerBatchProgress="正在添加 \(index+1)/\(urls.count) 个附件"
                let limit=imageOnly ? 5*1024*1024:10_000_000
                guard let data=await Task.detached(priority:.utility,operation:{NexusDraftFileRead.read(url,limit:limit)}).value else{failures+=1;continue}
                guard pickerOrigin==origin,origin==pickerKey,!streaming,!preparingSend,
                      model.providerCurrentSession[providerId]==nil || model.chatPrivacyPermits("provider:"+providerId,model.providerCurrentSession[providerId]) else{return}
                if imageOnly{pendingImages.append(PendingImage(name:url.lastPathComponent,mime:nexusImageMimeType(forFileName:url.lastPathComponent),data:data))}
                else{pendingFiles.append(PendingAttachment(name:url.lastPathComponent,mimeType:nexusMimeType(forFileName:url.lastPathComponent),data:data))}
            }
            if failures>0{pickerError="\(failures) 个附件未能读取或超过单个资源限制；已添加附件保留。"}
        }
    }

}

// MARK: - 模型会话列表
struct ProviderSessionsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    let providerId: String
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @AppStorage("nexus.autoProviderTitle") private var autoTitle = true
    @State private var showRename = false
    @State private var renameSid = ""
    @State private var renameText = ""
    @State private var deleteTarget: ChatSessionInfo?
    @State private var sheetError: String?

    private var sessions: [ChatSessionInfo] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let list = model.providerSessions[providerId] ?? []
        let filtered = q.isEmpty ? list : list.filter { model.chatPrivacyPermits("provider:" + providerId, $0.id) && (($0.title ?? "").lowercased().contains(q) || ($0.model ?? "").lowercased().contains(q)) }
        return filtered.sorted { ($0.updated_at ?? 0) > ($1.updated_at ?? 0) }
    }

    var body: some View {
        NavigationStack {
            List {
                if let sheetError { ErrorBanner(sheetError) }
                Section {
                    HStack(spacing: NexusSpace.sm) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Color.nexusTextTertiary)
                        TextField("搜索会话标题或模型", text: $search).autocorrectionDisabled()
                    }
                    Toggle("新会话自动使用首条文字标题",isOn:$autoTitle)
                }
                if sessions.isEmpty {
                    Section {
                        EmptyStateView("没有会话", systemImage: "bubble.left", description: "点右上角新建一个模型对话。")
                    }
                } else {
                    Section("会话") {
                        ForEach(sessions) { s in
                            let permitted = model.chatPrivacyPermits("provider:" + providerId, s.id)
                            HStack(spacing: NexusSpace.sm) {
                                Button {
                                    Task { await model.selectProviderSession(providerId, s.id) }
                                    dismiss()
                                } label: {
                                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                        Text(permitted ? (s.title ?? "新对话") : "受保护会话").font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                        if permitted {
                                            Text("\(s.model ?? "未获取到模型") · \(nexusTimeAgo(s.updated_at))\(s.message_count.map { " · \($0) 条" } ?? "")")
                                                .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                                        } else { Label("解锁后查看", systemImage: "lock").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary) }
                                    }
                                    Spacer()
                                    if model.providerCurrentSession[providerId] == s.id {
                                        Image(systemName: "checkmark").font(.caption).foregroundStyle(Color.nexusAccent)
                                    }
                                }
                                .buttonStyle(.plain)
                                Menu {
                                    Button("重命名") {
                                        renameSid = s.id
                                        renameText = s.title ?? ""
                                        showRename = true
                                    }
                                    Button("删除", role: .destructive) { deleteTarget = s }
                                } label: {
                                    Image(systemName: "ellipsis").font(.caption).foregroundStyle(Color.nexusTextSecondary)
                                        .frame(width: 30, height: 30)
                                }.disabled(!permitted)
                            }
                        }
                    }
                }
            }
            .onChange(of: privacy.policy.epoch) { _ in showRename = false; renameText = ""; deleteTarget = nil }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
            .nexusNavigationSurface()
            .navigationTitle("模型会话")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task {
                            let sid = await model.newProviderSession(providerId)
                            if sid != nil { dismiss() } else if let err = model.providerError { sheetError = err }
                        }
                    } label: { Label("新建", systemImage: "plus") }
                }
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .refreshable { await model.loadProviderSessions(providerId) }
            .alert("重命名会话", isPresented: $showRename) {
                TextField("会话标题", text: $renameText)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    let t = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let sid = renameSid
                    Task {
                        if let err = await model.renameProviderSession(providerId, sid: sid, title: t) { sheetError = err }
                    }
                }
            }
            .confirmationDialog("删除这个会话？", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    if let s = deleteTarget {
                        Task {
                            if let err = await model.deleteProviderSession(providerId, sid: s.id) { sheetError = err }
                            deleteTarget = nil
                        }
                    }
                }
                Button("取消", role: .cancel) { deleteTarget = nil }
            } message: {
                Text(deleteTarget.flatMap { model.chatPrivacyPermits("provider:" + providerId, $0.id) ? $0.title : nil } ?? "删除后不可恢复")
            }
        }
    }
}

// MARK: - Hermes 对话（保留附件/覆盖层/搜索/排序）
struct HermesChatView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    var findTarget: UUID? = nil
    @State private var sessionSearch = ""
    @State private var pickerImages: [Data] = []
    @State private var pickerSid: String?
    @State private var pickerFiles: [PendingAttachment] = []
    @State private var showImagePicker = false
    @State private var showFilePicker = false
    @State private var pickerError: String?
    @State private var selectedAttachment: SelectedAttachment?
    @State private var showRename = false
    @State private var renameSid = ""
    @State private var renameText = ""
    @State private var savedReply:NexusSavedDocument?
    @State private var savedReplySession:String?
    @State private var savedReplyServer=""

    private let agent = "hermes"
    private var messages: [ChatMessage] { model.messages[agent] ?? [] }
    private var streaming: Bool { model.streaming[agent] == true }
    private var session: SessionItem? {
        (model.chatSessions[agent] ?? []).first { $0.id == model.currentSessionId[agent] }
    }
    @State private var composerCommit=UUID()
    @State private var mediaOrigin:NexusComposerScope?
    @State private var pickerBatchLoading=false
    @State private var pickerBatchProgress=""
    @State private var confirmOldDraft=false
    @State private var sendingComposer=false
    private func mediaHermesScope()->NexusComposerScope? {
        guard let s=inlineHermesScope() else{return nil}
        return NexusComposerScope(server:s.server,login:s.login,session:s.session,turn:composerCommit.uuidString,privacyEpoch:s.privacyEpoch)
    }
    private func inlineHermesScope()->NexusComposerScope? {
        guard model.authenticated,!model.locked,!streaming,!sendingComposer,!model.legacyPreparing.contains(agent),model.chatPrivacyPermits(agent,model.currentSessionId[agent]) else{return nil}
        return NexusComposerScope(server:model.serverURL,login:model.cookie,session:model.currentSessionId[agent] ?? "new:hermes",turn:composerCommit.uuidString+":"+(model.legacySendTurns[agent]?.uuidString ?? "idle")+":"+(model.legacyDraftEpochs[agent]?.uuidString ?? "none"),privacyEpoch:privacy.policy.epoch)
    }
    private var draft: Binding<String> {
        Binding(get: { model.draft(for: agent) }, set: { model.setDraft($0, for: agent) })
    }

    private var draftEditAction: ((String) -> Void)? {
        guard let sid = model.currentSessionId[agent], !streaming, draft.wrappedValue.isEmpty,
              pickerImages.isEmpty, pickerFiles.isEmpty, model.chatPrivacyPermits(agent,sid) else { return nil }
        let server = model.serverURL
        return { text in
            guard model.authenticated, !model.locked, server == model.serverURL, sid == model.currentSessionId[agent],
                  model.chatPrivacyPermits(agent,sid), !streaming, draft.wrappedValue.isEmpty,
                  pickerImages.isEmpty, pickerFiles.isEmpty else { return }
            model.setDraft(text, for:agent)
        }
    }
    private var replySaveAction:((String)->Void)? {
        guard let sid=model.currentSessionId[agent],let key=model.chatPrivacyKey(agent,sid),!privacy.isProtected(key),model.chatPrivacyPermits(agent,sid) else{return nil}
        return {text in
            guard model.currentSessionId[agent]==sid,!privacy.isProtected(key),model.chatPrivacyPermits(agent,sid) else{return}
            savedReplySession=sid;savedReplyServer=model.serverURL
            savedReply=NexusSavedDocument(title:String(text.prefix(48)),text:text,source:"Hermes 回复")
        }
    }
    private func saveReply(_ doc:NexusSavedDocument)->Bool {
        guard let sid=savedReplySession,model.currentSessionId[agent]==sid,savedReplyServer==model.serverURL,
            let key=model.chatPrivacyKey(agent,sid),!privacy.isProtected(key),model.chatPrivacyPermits(agent,sid) else{return false}
        do{try NexusDocumentStore.add(doc,server:savedReplyServer);return true}
        catch{pickerError="资料保存失败："+error.localizedDescription;return false}
    }
    var body: some View {
        VStack(spacing: 0) {
            if let err = model.chatError {
                ErrorBanner(err,retryLabel:"刷新会话") { Task { await model.loadSessions(agent) } }
                    .padding(.horizontal, NexusSpace.md)
                    .padding(.bottom, NexusSpace.sm)
            }
            ConversationFeed(messages: messages, pending: model.pendingText[agent] ?? "",
                             status: model.pendingStatus[agent] ?? "", streaming: streaming, conversationKey:model.currentSessionId[agent].map { agent+":"+$0 },liveToolRecords:model.legacyLiveTools[agent]?.rows(for:model.currentSessionId[agent]) ?? [],liveToolTextOffsets:model.legacyLiveTools[agent]?.positions(for:model.currentSessionId[agent]) ?? [],receiptModel:model,receiptContext:model.currentSessionId[agent].map{NexusReceiptContext(scope:agent,session:$0,provider:false)},scrollTarget:findTarget,onEditUserMessage:draftEditAction,onSaveReply:replySaveAction) { item in
                guard let sid=model.currentSessionId[agent],item.session_id==sid,item.agent==agent else{return}
                selectedAttachment = SelectedAttachment(item:item,agent:agent,sid:sid,loginScope:NexusTaskEventCursor.scope(server:model.serverURL,cookie:model.cookie))
            }.environment(\.historyImageLoader,model.historyImageLoader(agent:agent,sid:model.currentSessionId[agent],dot:false))
            .id([model.currentSessionId[agent] ?? "",NexusTaskEventCursor.scope(server:model.serverURL,cookie:model.cookie) ?? "",String(model.locked)])
            composer
        }
        .onAppear { movePicker(to: model.currentSessionId[agent]) }
        .onChange(of: model.currentSessionId[agent]) { movePicker(to: $0);savedReply=nil }
        .onDisappear { movePicker(to: nil) }
        .confirmationDialog("旧版草稿没有会话回执，确认后仅恢复到编辑框，不会自动发送。",isPresented:$confirmOldDraft) {
            Button("恢复到当前输入框"){model.recoverLegacyUnconfirmedDraft(agent)}
            Button("取消",role:.cancel){}
        }
        .sheet(isPresented: $model.showChatHistory) { sessionsSheet }
        .sheet(item:$savedReply){reply in NexusDocumentEditor(draft:reply,model:model,onSave:saveReply)}
        .sheet(item: $selectedAttachment) { sel in
            AttachmentPreviewSheet(model: model, selection: sel)
        }
        .fileImporter(isPresented:$showImagePicker,allowedContentTypes:[.image],allowsMultipleSelection:true) { result in
            handlePick(result, imageOnly: true)
        }
        .fileImporter(isPresented:$showFilePicker,allowedContentTypes:[.item],allowsMultipleSelection:true) { result in
            handlePick(result, imageOnly: false)
        }
    }

    private var composer: some View {
        VStack(spacing: NexusSpace.xs) {
            if let err = pickerError {
                Text(err).font(NexusFont.caption).foregroundStyle(Color.nexusDanger)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, NexusSpace.md)
            }
            if model.legacyUnconfirmedDrafts[agent] != nil,draft.wrappedValue.isEmpty,!streaming,!sendingComposer {
                Button("核对旧版未绑定草稿") {confirmOldDraft=true}.font(.caption).foregroundStyle(.secondary)
            }
            if pickerBatchLoading {ProgressView(pickerBatchProgress).font(.caption).padding(.horizontal)}
            ChatInput(text: draft, streaming: streaming, hasFiles: !pickerImages.isEmpty || !pickerFiles.isEmpty,
                      image: {mediaOrigin=mediaHermesScope();showImagePicker=mediaOrigin != nil}, file: {mediaOrigin=mediaHermesScope();showFilePicker=mediaOrigin != nil},dictationScope:inlineHermesScope,attachmentTray:legacyAttachmentTray) {
                if streaming {
                    Task { await model.stop(agent) }
                } else {
                    guard !sendingComposer,!pickerBatchLoading,let scope=inlineHermesScope() else{return}
                    composerCommit=UUID();sendingComposer=true;mediaOrigin=nil
                    let text = model.draft(for: agent)
                    let imgs = pickerImages
                    let files = pickerFiles
                    let token=composerCommit,epoch=model.legacyDraftEpochs[agent]
                    Task { @MainActor in
                        defer {if composerCommit==token {sendingComposer=false}}
                        guard model.legacyDraftEpochs[agent]==epoch else{return}
                        let submitted=await model.send(agent, text: text, images: imgs, files: files)
                        guard submitted,composerCommit==token,model.authenticated,model.serverURL==scope.server,model.cookie==scope.login,
                              (model.currentSessionId[agent]==scope.session || scope.session=="new:hermes") else{return}
                        if pickerImages.starts(with:imgs) {pickerImages.removeFirst(imgs.count)}
                        let sentIDs=Set(files.map(\.id));pickerFiles.removeAll{sentIDs.contains($0.id)}
                    }
                }
            }.disabled(pickerBatchLoading && !streaming)
        }
    }

    private var legacyAttachmentTray:AnyView? {
        guard !pickerImages.isEmpty || !pickerFiles.isEmpty else{return nil}
        return AnyView(ScrollView(.horizontal,showsIndicators:false){
            LazyHStack(spacing:8){
                ForEach(Array(pickerImages.enumerated()),id:\.offset){index,data in
                    NexusDraftImagePreview(data:data,name:"图片 \(index+1)",locked:streaming || sendingComposer){
                        guard !streaming,!sendingComposer,pickerImages.indices.contains(index),pickerImages[index]==data else{return}
                        pickerImages.remove(at:index)
                    }
                }
                ForEach(pickerFiles){f in
                    NexusDraftChip(name:f.name,icon:"doc",locked:streaming || sendingComposer){
                        guard !streaming,!sendingComposer else{return};pickerFiles.removeAll{$0.id==f.id}
                    }
                }
            }.padding(.horizontal,7).padding(.top,7)
        }.frame(height:pickerImages.isEmpty ? 48:83))
    }
    private var sessionsSheet: some View {
        let list = model.visibleSessions(agent, search: sessionSearch)
        return NavigationStack {
            List {
                if let err = model.chatError { ErrorBanner(err) }
                Section {
                    HStack(spacing: NexusSpace.sm) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Color.nexusTextTertiary)
                        TextField("搜索会话", text: $sessionSearch).autocorrectionDisabled()
                    }
                    HStack(spacing: NexusSpace.md) {
                        Picker("排序", selection: Binding(get: { model.sessionSort }, set: { model.sessionSort = $0 })) {
                            Text("最近活动").tag("updated")
                            Text("创建时间").tag("created")
                            Text("标题").tag("title")
                        }
                        .pickerStyle(.menu)
                        .font(NexusFont.caption)
                        Spacer()
                        Toggle("显示归档", isOn: Binding(get: { model.showArchivedSessions }, set: { model.showArchivedSessions = $0 }))
                            .labelsHidden()
                        Text("显示归档").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                    }
                }
                if list.isEmpty {
                    Section {
                        EmptyStateView("没有会话", systemImage: "bubble.left", description: "可以新建会话，或开启“显示归档”。")
                    }
                } else {
                    Section("会话") {
                        ForEach(list) { s in
                            let archived = model.sessionArchived(agent, s)
                            let permitted = model.chatPrivacyPermits(agent, s.id)
                            HStack(spacing: NexusSpace.sm) {
                                Button {
                                    Task { await model.selectSession(agent, s.id) }
                                    model.showChatHistory = false
                                } label: {
                                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                        HStack(spacing: NexusSpace.xs) {
                                            Text(model.sessionTitle(agent, s)).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                            if archived { StatusPill("已归档", tone: .neutral) }
                                            if s.live == true { StatusPill("运行中", tone: .warning) }
                                        }
                                        if permitted {
                                            Text("\(nexusTimeAgo(s.updated_at))\(s.message_count.map { " · \($0) 条消息" } ?? "")")
                                                .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                                        } else { Label("解锁后查看", systemImage: "lock").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary) }
                                    }
                                    Spacer()
                                    if s.id == model.currentSessionId[agent] {
                                        Image(systemName: "checkmark").font(.caption).foregroundStyle(Color.nexusAccent)
                                    }
                                }
                                .buttonStyle(.plain)
                                .opacity(archived ? 0.65 : 1)
                                Menu {
                                    Button("重命名") {
                                        renameSid = s.id
                                        renameText = model.sessionTitle(agent, s)
                                        showRename = true
                                    }
                                    if archived {
                                        Button("取消归档") { Task { _ = await model.unarchiveSession(agent, s.id) } }
                                    } else {
                                        Button("归档") { Task { _ = await model.archiveSession(agent, s.id) } }
                                    }
                                } label: {
                                    Image(systemName: "ellipsis").font(.caption).foregroundStyle(Color.nexusTextSecondary)
                                        .frame(width: 30, height: 30)
                                }.disabled(!permitted)
                            }
                        }
                    }
                }
            }
            .onChange(of: privacy.policy.epoch) { _ in showRename = false; renameText = "" }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
            .nexusNavigationSurface()
            .navigationTitle("会话历史")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task {
                            _ = await model.newSession(agent)
                            pickerImages = []
                            pickerFiles = []
                            model.showChatHistory = false
                        }
                    } label: { Label("新建", systemImage: "plus") }
                }
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { model.showChatHistory = false } }
            }
            .refreshable { await model.loadSessions(agent) }
            .alert("重命名会话", isPresented: $showRename) {
                TextField("会话标题", text: $renameText)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    let t = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty && t.count <= 80 {
                        let sid = renameSid
                        Task { _ = await model.renameSession(agent, sid, title: t) }
                    }
                }
            } message: {
                Text("仅覆盖本地显示，不修改上游会话")
            }
        }
    }

    private func movePicker(to sid: String?) {
        if pickerSid == sid { return }
        if pickerSid==nil,sid != nil,sendingComposer {pickerSid=sid;return}
        mediaOrigin=nil
        if let key = model.chatPrivacyKey(agent, pickerSid) {
            privacy.stashPicker(.init(photos: pickerImages, files: pickerFiles), key: key)
        }
        pickerImages = []; pickerFiles = []; pickerSid = sid
        if let key = model.chatPrivacyKey(agent, sid), let saved = privacy.takePicker(key) {
            pickerImages = saved.photos; pickerFiles = saved.files
        }
    }
    private func handlePick(_ result:Result<[URL],Error>,imageOnly:Bool){
        guard let origin=mediaOrigin,origin==mediaHermesScope(),!pickerBatchLoading,
              model.chatPrivacyPermits(agent,model.currentSessionId[agent]) else{return}
        guard case let .success(urls)=result,!urls.isEmpty else{mediaOrigin=nil;return}
        pickerBatchLoading=true;pickerError=nil
        Task { @MainActor in
            defer{pickerBatchLoading=false;pickerBatchProgress="";if mediaOrigin==origin{mediaOrigin=nil}}
            var failures=0
            for (index,url) in urls.enumerated(){
                guard mediaOrigin==origin,origin==mediaHermesScope(),!streaming else{return}
                pickerBatchProgress="正在添加 \(index+1)/\(urls.count) 个附件"
                let limit=imageOnly ? 8_000_000:10_000_000
                guard let data=await Task.detached(priority:.utility,operation:{NexusDraftFileRead.read(url,limit:limit)}).value else{failures+=1;continue}
                guard mediaOrigin==origin,origin==mediaHermesScope(),!streaming,model.chatPrivacyPermits(agent,model.currentSessionId[agent]) else{return}
                if imageOnly{pickerImages.append(data)}
                else{pickerFiles.append(PendingAttachment(name:url.lastPathComponent,mimeType:nexusMimeType(forFileName:url.lastPathComponent),data:data))}
            }
            if failures>0{pickerError="\(failures) 个附件未能读取或超过单个资源限制；已添加附件保留。"}
        }
    }

}

