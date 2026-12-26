import SwiftUI
import UniformTypeIdentifiers

struct PendingImage: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let mime: String
    let data: Data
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
    @State private var savedReply:NexusSavedDocument?
    @State private var savedReplySession:String?
    @State private var savedReplyServer=""

    private var provider: Provider? { model.provider(providerId) }
    private var session: ChatSessionInfo? { model.providerCurrentSessionInfo(providerId) }
    private var actualModel: String { session?.model ?? provider?.selected_model ?? provider?.models?.first ?? "" }
    private var messages: [ChatMessage] { model.providerMessages[providerId] ?? [] }
    private var streaming: Bool { model.providerStreaming[providerId] == true }
    private var draft: Binding<String> {
        Binding(get: { model.providerDraft(for: providerId) }, set: { model.setProviderDraft($0, for: providerId) })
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
                             conversationKey:session.map { "provider:"+providerId+":"+$0.id },onSaveReply:replySaveAction)
                .id(model.providerCurrentSession[providerId])
            composer
        }
        .sheet(isPresented: $model.showChatHistory) {
            ProviderSessionsView(model: model, providerId: providerId)
        }
        .sheet(item:$savedReply){reply in NexusDocumentEditor(draft:reply,onSave:saveReply)}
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
        .onDisappear { movePicker(to: nil) }
        .onChange(of:actualModel) { _ in sharedScope = nil }
        .fileImporter(isPresented: $showImagePicker, allowedContentTypes: [.image]) { result in
            handleImagePick(result)
        }
        .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.item]) { result in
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
            if !pendingImages.isEmpty || !pendingFiles.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: NexusSpace.xs) {
                        ForEach(pendingImages) { img in
                            HStack(spacing: NexusSpace.xxs) {
                                Image(systemName: "photo").font(NexusFont.caption2)
                                Text(img.name).font(NexusFont.caption2).lineLimit(1)
                                Button {
                                    pendingImages.removeAll { $0.id == img.id }
                                } label: {
                                    Image(systemName: "xmark.circle.fill").font(.caption2)
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(.horizontal, NexusSpace.sm)
                            .padding(.vertical, NexusSpace.xs)
                            .background(RoundedRectangle(cornerRadius: NexusRadius.sm, style: .continuous).fill(Color.nexusGroupedFill))
                        }
                        ForEach(pendingFiles) { f in
                            HStack(spacing: NexusSpace.xxs) {
                                Image(systemName: "doc").font(NexusFont.caption2)
                                Text(f.name).font(NexusFont.caption2).lineLimit(1)
                                Button {
                                    pendingFiles.removeAll { $0.id == f.id }
                                } label: {
                                    Image(systemName: "xmark.circle.fill").font(.caption2)
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(.horizontal, NexusSpace.sm)
                            .padding(.vertical, NexusSpace.xs)
                            .background(RoundedRectangle(cornerRadius: NexusRadius.sm, style: .continuous).fill(Color.nexusGroupedFill))
                        }
                    }
                    .padding(.horizontal, NexusSpace.md)
                }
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
            ChatInput(text: draft, streaming: streaming, hasFiles: !pendingImages.isEmpty || !pendingFiles.isEmpty,
                      image: { showImagePicker = true }, file: { showFilePicker = true }, skills: { openShared(kind:"skill") }, connectors: { openShared(kind:"connector") }) {
                if streaming {
                    Task { await model.stopProvider(providerId) }
                } else {
                    let text = model.providerDraft(for: providerId)
                    let imgs = pendingImages.map { ChatImagePayload(media_type: $0.mime, data: $0.data.base64EncodedString()) }
                    let files = pendingFiles
                    let scope = sharedScope
                    sharedScope = nil
                    Task {
                        await model.sendProvider(providerId, text: text, images: imgs, files: files, sharedScope: scope)
                        pendingImages = []
                        pendingFiles = []
                    }
                }
            }
        }
    }

    private func movePicker(to sid: String?) {
        if pickerSid == sid { return }
        if let key = model.chatPrivacyKey("provider:" + providerId, pickerSid) {
            privacy.stashPicker(.init(images: pendingImages, files: pendingFiles), key: key)
        }
        pendingImages = []; pendingFiles = []; pickerSid = sid
        if let key = model.chatPrivacyKey("provider:" + providerId, sid), let saved = privacy.takePicker(key) {
            pendingImages = saved.images; pendingFiles = saved.files
        }
    }
    private func handleImagePick(_ result: Result<URL, Error>) {
        guard model.chatPrivacyPermits("provider:" + providerId, model.providerCurrentSession[providerId]) else { return }
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { pickerError = "图片读取失败"; return }
            guard data.count <= 8_000_000 else { pickerError = "单张图片不能超过 8MB"; return }
            pendingImages.append(PendingImage(name: url.lastPathComponent, mime: nexusImageMimeType(forFileName: url.lastPathComponent), data: data))
            pickerError = nil
        case .failure(let err):
            pickerError = err.localizedDescription
        }
    }

    private func handleFilePick(_ result: Result<URL, Error>) {
        guard model.chatPrivacyPermits("provider:" + providerId, model.providerCurrentSession[providerId]) else { return }
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { pickerError = "文件读取失败"; return }
            guard data.count <= 10_000_000 else { pickerError = "单个文件不能超过 10MB"; return }
            pendingFiles.append(PendingAttachment(name: url.lastPathComponent, mimeType: nexusMimeType(forFileName: url.lastPathComponent), data: data))
            pickerError = nil
        case .failure(let err):
            pickerError = err.localizedDescription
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
    private var draft: Binding<String> {
        Binding(get: { model.draft(for: agent) }, set: { model.setDraft($0, for: agent) })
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
                ErrorBanner(err) { Task { await model.loadSessions(agent) } }
                    .padding(.horizontal, NexusSpace.md)
                    .padding(.bottom, NexusSpace.sm)
            }
            ConversationFeed(messages: messages, pending: model.pendingText[agent] ?? "",
                             status: model.pendingStatus[agent] ?? "", streaming: streaming, conversationKey:model.currentSessionId[agent].map { "hermes:"+$0 },onSaveReply:replySaveAction) { item in
                let sid = item.session_id ?? model.currentSessionId[agent] ?? ""
                selectedAttachment = SelectedAttachment(item: item, agent: item.agent ?? agent, sid: sid)
            }.id(model.currentSessionId[agent])
            composer
        }
        .onAppear { movePicker(to: model.currentSessionId[agent]) }
        .onChange(of: model.currentSessionId[agent]) { movePicker(to: $0);savedReply=nil }
        .onDisappear { movePicker(to: nil) }
        .sheet(isPresented: $model.showChatHistory) { sessionsSheet }
        .sheet(item:$savedReply){reply in NexusDocumentEditor(draft:reply,onSave:saveReply)}
        .sheet(item: $selectedAttachment) { sel in
            AttachmentPreviewSheet(model: model, selection: sel)
        }
        .fileImporter(isPresented: $showImagePicker, allowedContentTypes: [.image]) { result in
            handlePick(result, imageOnly: true)
        }
        .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.item]) { result in
            handlePick(result, imageOnly: false)
        }
    }

    private var composer: some View {
        VStack(spacing: NexusSpace.xs) {
            if !pickerImages.isEmpty || !pickerFiles.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: NexusSpace.xs) {
                        if !pickerImages.isEmpty {
                            HStack(spacing: NexusSpace.xxs) {
                                Label("已选 \(pickerImages.count) 张图片", systemImage: "photo").font(NexusFont.caption2)
                                Button("清除") { pickerImages = [] }.font(NexusFont.caption2)
                            }
                            .padding(.horizontal, NexusSpace.sm).padding(.vertical, NexusSpace.xs)
                            .background(RoundedRectangle(cornerRadius: NexusRadius.sm, style: .continuous).fill(Color.nexusGroupedFill))
                        }
                        ForEach(pickerFiles) { f in
                            HStack(spacing: NexusSpace.xxs) {
                                Text(f.name).font(NexusFont.caption2).lineLimit(1)
                                Button {
                                    pickerFiles.removeAll { $0.id == f.id }
                                } label: {
                                    Image(systemName: "xmark.circle.fill").font(.caption2)
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(.horizontal, NexusSpace.sm).padding(.vertical, NexusSpace.xs)
                            .background(RoundedRectangle(cornerRadius: NexusRadius.sm, style: .continuous).fill(Color.nexusGroupedFill))
                        }
                    }
                    .padding(.horizontal, NexusSpace.md)
                }
            }
            if let err = pickerError {
                Text(err).font(NexusFont.caption).foregroundStyle(Color.nexusDanger)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, NexusSpace.md)
            }
            ChatInput(text: draft, streaming: streaming, hasFiles: !pickerImages.isEmpty || !pickerFiles.isEmpty,
                      image: { showImagePicker = true }, file: { showFilePicker = true }) {
                if streaming {
                    Task { await model.stop(agent) }
                } else {
                    let text = model.draft(for: agent)
                    let imgs = pickerImages
                    let files = pickerFiles
                    Task {
                        await model.send(agent, text: text, images: imgs, files: files)
                        pickerImages = []
                        pickerFiles = []
                    }
                }
            }
        }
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
        if let key = model.chatPrivacyKey(agent, pickerSid) {
            privacy.stashPicker(.init(photos: pickerImages, files: pickerFiles), key: key)
        }
        pickerImages = []; pickerFiles = []; pickerSid = sid
        if let key = model.chatPrivacyKey(agent, sid), let saved = privacy.takePicker(key) {
            pickerImages = saved.photos; pickerFiles = saved.files
        }
    }
    private func handlePick(_ result: Result<URL, Error>, imageOnly: Bool) {
        guard model.chatPrivacyPermits(agent, model.currentSessionId[agent]) else { return }
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { pickerError = "文件读取失败"; return }
            if imageOnly {
                guard data.count <= 8_000_000 else { pickerError = "图片不能超过 8MB"; return }
                pickerImages.append(data)
            } else {
                guard data.count <= 10_000_000 else { pickerError = "单个附件不能超过 10MB"; return }
                pickerFiles.append(PendingAttachment(name: url.lastPathComponent, mimeType: nexusMimeType(forFileName: url.lastPathComponent), data: data))
            }
            pickerError = nil
        case .failure(let err):
            pickerError = err.localizedDescription
        }
    }
}
