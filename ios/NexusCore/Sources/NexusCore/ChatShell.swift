import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
import PhotosUI
import ImageIO
#endif

struct DrawerButton: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Button {
            #if os(iOS)
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            #endif
            model.drawerOpen = true
        } label: {
            NexusControlIcon(symbol: "line.3.horizontal")
        }.buttonStyle(NexusPressStyle()).accessibilityLabel("打开侧栏").accessibilityIdentifier("chat.drawer")
    }
}

struct ChatDrawer: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    @ObservedObject private var quickHistory: QuickStore
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage("nexus.displayDensity") private var densityValue = 1
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var includeArchived = false
    @AppStorage("nexus.drawer.pinnedNative.v1") private var pinnedNative = ""
    // The root's reference gate arbitrates a horizontal drag and a Button's
    // release synchronously, even when SwiftUI retains an old closure.
    private let allowAction: () -> Bool
    init(model: AppModel, allowAction: (() -> Bool)? = nil) {
        self.model = model; self.quickHistory = model.quickStore
        self.allowAction = allowAction ?? { model.drawerOpen }
    }
    private var density: NexusDisplayDensity { .resolve(densityValue, accessibility: dynamicTypeSize.isAccessibilitySize) }
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func row(_ title: String, _ symbol: String, active: Bool = false,
                     subtitle: String? = nil, action: @escaping () -> Void) -> some View {
        Button {
            guard allowAction() else { return }
            model.drawerOpen = false
            model.showFeatureHub = false
            action()
        } label: {
            HStack(spacing: 13) {
                NexusGlyph(symbol: symbol, size: 20, selected: active).frame(width: 23)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    if let subtitle {
                        Text(subtitle).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 4 : 0).frame(minHeight: density.rowHeight)
            .background(RoundedRectangle(cornerRadius: 13).fill(active ? Color.chatFill : .clear))
            .contentShape(Rectangle())
        }.buttonStyle(NexusPressStyle()).accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityLabel(subtitle.map { title + "，" + $0 } ?? title)
    }

    var body: some View {
        VStack(spacing: 6) {
            drawerSearchControls
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if query.isEmpty {
                        row("Dot", "sparkles", active: model.selectedTab == .dot && !model.quick && !model.showNativeWorkbench) { model.selectedTab = .dot }
                        row("工作台", "rectangle.stack", active: model.showNativeWorkbench) { model.openNativeWorkbench() }
                        #if os(iOS)
                        row("Hermes 原版网页", "globe", subtitle: "不受本机隐私锁保护") { model.openWeb(.hermes) }
                        row("DSH", "laptopcomputer") { model.openDSHWebHub() }
                        #endif
                        row("任务", "checklist", active: model.selectedTab == .tasks) { model.selectedTab = .tasks }
                        row("工程", "folder", active: model.selectedTab == .projects) { model.selectedTab = .projects }
                        row("设备", "desktopcomputer", active: model.selectedTab == .devices) { model.selectedTab = .devices }
                        Divider().padding(.vertical, 10)
                    } else {
                        Text("搜索已加载的原生短对话、Hermes 与普通模型会话；独立原版网页不在此范围。")
                            .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).padding(12)
                    }
                    recent
                }
            }.scrollDismissesKeyboard(.interactively)
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 0) {
                    row("设置", "gearshape") { model.showSettings = true }
                    if model.authenticated { Text("本机已登录").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).padding(.leading, 48) }
                }
                Button {
                    guard allowAction() else { return }
                    model.drawerOpen = false
                    model.presentOps(.attention)
                } label: {
                    NexusControlIcon(symbol: model.unread > 0 ? "bell.badge" : "bell").nexusControlGlass(radius: 22)
                }.buttonStyle(NexusPressStyle()).accessibilityLabel(model.unread > 0 ? "运维消息，未读 \(model.unread) 条" : "运维消息，无未读")
            }
        }
        .padding(.horizontal, 14).padding(.top, 10)
        .foregroundStyle(Color.primary)
        .accessibilityAction(.escape) { searchFocused = false; model.drawerOpen = false }
        .onChange(of:model.drawerOpen) { open in
            if !open { searchFocused = false }
        }
        .onDisappear { searchFocused = false }
        .task(id: model.drawerOpen) {
            // A canceled partial edge reveal must not load sessions or make
            // new network calls. Fetch only once the logical drawer opens.
            guard model.drawerOpen, model.authenticated, !model.locked else { return }
            quickHistory.activateHistory(model.serverURL)
            if model.chatSessions["hermes"] == nil { await model.loadSessions("hermes") }
        }
    }

    private var drawerSearchControls: some View {
        NexusGlassControlGroup(spacing: 6) {
            HStack(spacing: 5) {
                HStack(spacing: 6) {
                    NexusGlyph(symbol: "magnifyingglass", size: 18).foregroundStyle(Color.nexusTextSecondary)
                    TextField("搜索对话", text: $search,
                              prompt: Text("搜索对话").foregroundColor(Color.nexusTextSecondary))
                        .textFieldStyle(.plain).focused($searchFocused).accessibilityLabel("搜索已加载的原生对话")
                    if !search.isEmpty {
                        Button { if allowAction() { search = "" } } label: { NexusControlIcon(symbol: "xmark.circle.fill", size: 15) }
                            .buttonStyle(NexusPressStyle()).accessibilityLabel("清空对话搜索")
                    }
                }
                .padding(.leading, 12).padding(.trailing, 4).frame(minHeight: 44)
                .nexusControlGlass(radius: 24, interactive: false)
                Button { if allowAction() { model.drawerOpen = false } } label: {
                    NexusControlIcon(symbol: "xmark", size: 17).nexusControlGlass(radius: 22)
                }.buttonStyle(NexusPressStyle()).accessibilityLabel("关闭侧栏")
                    .accessibilityIdentifier("drawer.close").keyboardShortcut(.cancelAction)
            }
        }
    }

    private func periodLabel(_ title: String) -> some View {
        Text(title).font(NexusFont.caption.weight(.medium)).foregroundStyle(Color.nexusTextSecondary)
            .padding(.leading, 12).padding(.top, NexusSpace.sm)
            .accessibilityAddTraits(.isHeader)
    }
    private func matched(_ text: String) -> Bool { text.localizedCaseInsensitiveContains(query) }
    private var historyItems: [NexusDrawerHistoryItem] {
        guard model.authenticated, !model.locked else { return [] }
        let pins = Set(pinnedNative.split(separator:"\n").map(String.init))
        var items = [NexusDrawerHistoryItem]()
        if quickHistory.hasHistory(for:model.serverURL) {
            let unique = [quickHistory.current] + quickHistory.history.filter { $0.id != quickHistory.current.id }
            for t in unique where !t.temporary {
                let current = t.id == quickHistory.current.id
                guard !t.rows.isEmpty || !t.draft.isEmpty || !t.attachedImages.isEmpty || t.failedText != nil ||
                        (current && (!quickHistory.images.isEmpty || quickHistory.failed != nil)) else { continue }
                if t.archived && !includeArchived { continue }
                let ok = quickHistory.privacyPermits(t)
                guard query.isEmpty || (ok && (matched(t.name) || t.rows.contains { matched($0.text) })) else { continue }
                items.append(.init(id:.quick(t.id),title:ok ? t.name : "受保护会话",source:"自由对话",
                                   stamp:ok ? t.rows.last?.ts : nil,pinned:ok && t.pinned,archived:ok && t.archived,permitted:ok))
            }
        }
        for p in model.providerSessions.keys.sorted() {
            for sess in model.providerSessions[p] ?? [] {
                let ok = model.chatPrivacyPermits("provider:" + p, sess.id)
                guard query.isEmpty || (ok && matched(sess.title ?? "")) else { continue }
                items.append(.init(id:.provider(p,sess.id),title:ok ? (sess.title ?? "新对话") : "受保护会话",
                                   source:model.providerName(p),stamp:ok ? (sess.updated_at ?? sess.created_at) : nil,
                                   pinned:ok && !pins.isEmpty && nativePinKey(.provider(p,sess.id),server:model.serverURL).map(pins.contains) == true,archived:false,permitted:ok))
            }
        }
        for sess in model.chatSessions["hermes"] ?? [] {
            let archived = model.sessionArchived("hermes",sess)
            if archived && !includeArchived { continue }
            let ok = model.chatPrivacyPermits("hermes",sess.id)
            guard query.isEmpty || (ok && (matched(model.sessionTitle("hermes",sess)) || matched(sess.preview ?? ""))) else { continue }
            items.append(.init(id:.hermes(sess.id),title:ok ? model.sessionTitle("hermes",sess) : "受保护会话",source:"Hermes",
                               stamp:ok ? (sess.updated_at ?? sess.created_at) : nil,pinned:ok && !pins.isEmpty && nativePinKey(.hermes(sess.id),server:model.serverURL).map(pins.contains) == true,archived:ok && archived,permitted:ok))
        }
        return items
    }

    private func selected(_ id: NexusHistoryRoute) -> Bool {
        switch id {
        case .quick(let q): return model.quick && quickHistory.current.id == q
        case .hermes(let s): return model.selectedTab == .chat && !model.showDSHWebHub && model.selectedEngine == .hermes && model.currentSessionId["hermes"] == s
        case .provider(let p,let s): return model.selectedTab == .chat && !model.showDSHWebHub && model.selectedEngine == .provider(p) && model.providerCurrentSession[p] == s
        }
    }
    private func busy(_ route: NexusHistoryRoute) -> Bool {
        switch route {
        case .quick: return quickHistory.busy
        case .hermes: return model.streaming["hermes"] == true
        case .provider(let p,_): return model.providerStreaming[p] == true
        }
    }
    private func open(_ id: NexusHistoryRoute, server: String, login: String?) {
        guard model.cookie == login, model.authenticated, !model.locked, server == model.serverURL, !busy(id) else { return }
        switch id {
        case .quick(let q):
            guard quickHistory.hasHistory(for:server), let t = ([quickHistory.current] + quickHistory.history).first(where:{ $0.id == q && !$0.temporary }) else { return }
            if quickHistory.current.id != q { quickHistory.change(t) }
            model.selectedTab = .dot; model.quick = true
        case .hermes(let sid):
            guard (model.chatSessions["hermes"] ?? []).contains(where:{ $0.id == sid }) else { return }
            model.selectedTab = .chat; model.showDSHWebHub = false; model.selectedEngine = .hermes; model.chatError = nil
            UserDefaults.standard.set(ChatEngine.hermes.storageKey,forKey:"nexus.selectedEngine")
            Task { guard model.cookie == login, model.authenticated, !model.locked, model.serverURL == server, model.selectedEngine == .hermes else { return }
                await model.selectSession("hermes",sid) }
        case .provider(let p,let sid):
            guard (model.providerSessions[p] ?? []).contains(where:{ $0.id == sid }) else { return }
            model.selectedTab = .chat; model.showDSHWebHub = false; model.selectedEngine = .provider(p); model.providerError = nil
            UserDefaults.standard.set(ChatEngine.provider(p).storageKey,forKey:"nexus.selectedEngine")
            Task { guard model.cookie == login, model.authenticated, !model.locked, model.serverURL == server, model.selectedEngine == .provider(p) else { return }
                await model.selectProviderSession(p,sid) }
        }
    }
    private func nativePinKey(_ route: NexusHistoryRoute, server: String) -> String? {
        switch route {
        case .quick: return nil // QuickArchive already owns this state; don't duplicate it.
        case .hermes(let sid): return NexusChatPrivacyKey.make(server:server,scope:"hermes",session:sid)
        case .provider(let p,let sid): return NexusChatPrivacyKey.make(server:server,scope:"provider:" + p,session:sid)
        }
    }
    private func setPin(_ value: Bool, for id: NexusHistoryRoute, server: String, login: String?) {
        guard allowAction(), model.cookie == login, model.authenticated, !model.locked, model.serverURL == server, !busy(id) else { return }
        switch id {
        case .quick(let q):
            guard quickHistory.hasHistory(for:server) else { return }
            if quickHistory.current.id == q {
                guard !quickHistory.current.temporary, !quickHistory.current.archived, quickHistory.privacyPermits(quickHistory.current) else { return }
                quickHistory.current.pinned = value
            } else if let i = quickHistory.history.firstIndex(where:{ $0.id == q }) {
                let t = quickHistory.history[i]
                guard !t.temporary, !t.archived, quickHistory.privacyPermits(t) else { return }
                quickHistory.history[i].pinned = value
            }
            return
        case .hermes(let sid):
            guard let s = (model.chatSessions["hermes"] ?? []).first(where:{ $0.id == sid }),
                  !model.sessionArchived("hermes",s), model.chatPrivacyPermits("hermes",sid) else { return }
        case .provider(let p,let sid):
            guard (model.providerSessions[p] ?? []).contains(where:{ $0.id == sid }), model.chatPrivacyPermits("provider:" + p,sid) else { return }
        }
        guard let key = nativePinKey(id,server:server) else { return }
        var saved = Set(pinnedNative.split(separator:"\n").map(String.init))
        if value { saved.insert(key) } else { saved.remove(key) }
        pinnedNative = saved.sorted().joined(separator:"\n")
    }
    @ViewBuilder private func historyRow(_ item:NexusDrawerHistoryItem, server:String) -> some View {
        let login = model.cookie
        let control = row(item.title,item.permitted ? (item.pinned ? "pin.fill":"bubble.left") : "lock",
                          active:selected(item.id),subtitle:item.source) { open(item.id,server:server,login:login) }
        if item.permitted && !item.archived {
            let label = item.pinned ? "取消置顶" : "在本机置顶"
            control.contextMenu {
                Button { setPin(!item.pinned,for:item.id,server:server,login:login) } label: {
                    Label(label,systemImage:item.pinned ? "pin.slash" : "pin")
                }
            }.accessibilityAction(named:Text(label)) { setPin(!item.pinned,for:item.id,server:server,login:login) }
                .disabled(busy(item.id))
        } else { control.disabled(busy(item.id)) }
    }
    @ViewBuilder private var recent: some View {
        let groups = NexusDrawerHistoryItem.groups(historyItems)
        let server = model.serverURL
        let buckets = NexusDrawerHistoryItem.Bucket.allCases
        HStack {
            periodLabel(query.isEmpty ? "最近对话" : "搜索结果")
            Spacer()
            Button { guard allowAction() else { return }; includeArchived.toggle() } label: {
                Image(systemName:includeArchived ? "archivebox.fill" : "archivebox").frame(width:44,height:44)
            }.buttonStyle(NexusPressStyle()).accessibilityLabel(includeArchived ? "隐藏归档" : "包含归档")
                .accessibilityAddTraits(includeArchived ? .isSelected : [])
        }
        if groups.isEmpty {
            Text(query.isEmpty ? "暂无已加载的原生对话" : "已加载的对话中没有匹配项")
                .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).padding(12)
        }
        ForEach(buckets,id:\.self) { bucket in
            if let entries = groups[bucket], !entries.isEmpty {
                periodLabel(bucket.rawValue)
                ForEach(entries) { item in
                    historyRow(item,server:server)
                }
            }
        }
    }
}

/// Native detail screens report their depth to the app shell; the root
/// drawer and a NavigationStack back gesture must not compete for the edge.
struct NexusNativeChatDepthKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

struct ChatRootView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    @AppStorage("dot.face") private var face = Data()
    @Environment(\.dynamicTypeSize) private var chatDynamicType
    @State private var creating = false
    @State private var showBriefing = false
    @State private var showFaceStudio = false
    @State private var showActivity = false
    @State private var showProviders = false
    #if os(iOS)
    @State private var showDotVoiceEntry = false
    @State private var classicVoiceContext:[String]?
    #endif

    @State private var showConversationExport = false
    @State private var exportOrigin: [String]?
    private var canExportChat: Bool {
        guard let key = privacyKey else { return false }
        return findContext != nil && !privacy.isProtected(key)
    }
    @State private var findChat = false
    @State private var findOrigin: [String]?
    @State private var findTarget: UUID?
    @State private var showFiles = false
    @State private var filesOrigin:[String]?
    @State private var filesLogin:String?
    @State private var rename = false
    @State private var renameValue = ""
    @State private var actionOrigin: [String]?
    @State private var archive = false
    @State private var menuError: String?
    private var privacyScope: String? {
        if dot || model.selectedEngine == .hermes { return "hermes" }
        if let id = model.selectedEngine.providerId { return "provider:" + id }
        return nil
    }
    private var privacyKey: String? {
        guard let scope = privacyScope else { return nil }
        return model.chatPrivacyKey(scope, currentID)
    }
    private var currentPermits: Bool {
        guard let scope = privacyScope else { return true }
        return model.chatPrivacyPermits(scope, currentID)
    }
    private func relockSelected(_ key: String) {
        guard privacy.protect(key) else { menuError = privacy.lastError; return }
        #if os(iOS)
        model.endLiveCall()
        #endif
        NexusReplyReader.shared.stop()
        if dot || model.selectedEngine == .hermes {
            if model.dotSessionId == currentID { model.stashDotDraft(currentID) }
            if model.currentSessionId["hermes"] == currentID { model.stashHermesDraft("hermes", currentID) }
        } else if let id = model.selectedEngine.providerId { model.stashProviderDraft(id, currentID) }
    }
    private func reloadUnlocked() {
        guard let sid = currentID, currentPermits else { return }
        Task {
            if dot { await model.loadDotMessages(sid) }
            else if let id = model.selectedEngine.providerId { await model.loadProviderMessages(id, sid: sid) }
            else if model.selectedEngine == .hermes { await model.loadMessages("hermes", sid: sid) }
        }
    }
    private var currentMessages: [ChatMessage] {
        guard currentPermits else { return [] }
        if dot { return model.dotMessages }
        if let id = model.selectedEngine.providerId { return model.providerMessages[id] ?? [] }
        return model.selectedEngine == .hermes ? (model.messages["hermes"] ?? []) : []
    }
    private var currentID: String? {
        if dot { return model.dotSessionId }
        if let id = model.selectedEngine.providerId { return model.providerCurrentSession[id] }
        return model.selectedEngine == .hermes ? model.currentSessionId["hermes"] : nil
    }
    private var findContext: [String]? {
        guard model.authenticated, !model.locked, currentPermits, let sid = currentID, let scope = privacyScope else { return nil }
        return [model.serverURL, dot ? "dot" : scope, sid]
    }
    private var finderAllowed: Bool { findOrigin != nil && findOrigin == findContext }
    private var dot: Bool { model.selectedTab == .dot }
    private var title: String {
        guard currentPermits else { return "受保护会话" }
        if dot { return Persona.read(face).name }
        switch model.selectedEngine {
        case .provider(let id): return model.providerCurrentSessionInfo(id)?.model ?? model.provider(id)?.selected_model ?? model.providerName(id)
        case .hermes: return "Hermes"
        case .dsh: return "DSH Server"
        case .dshmac: return "DSH Mac"
        case .codex: return "Codex"
        }
    }
    private var busy: Bool {
        if dot { return model.dotStreaming || model.dotPreparing || !model.dotLoaded }
        if let id = model.selectedEngine.providerId { return model.providerStreaming[id] == true }
        return model.streaming["hermes"] == true
    }

    var body: some View {
        NavigationStack {
            Group {
                if dot {
                    GeometryReader { geo in
                        let metrics=NexusChatGeometry(width:geo.size.width,accessibility:chatDynamicType.isAccessibilitySize)
                        ZStack(alignment:.top) {
                            content.frame(maxWidth:.infinity,maxHeight:.infinity)
                                .padding(.top,currentPermits ? 0:metrics.headerClearance)
                                .environment(\.nexusChatGeometry,metrics)
                            floatingDotHeader(metrics)
                        }
                    }
                }else{
                    VStack(spacing:0) {
                        chatTopBar
                        if model.selectedEngine == .dsh || model.selectedEngine == .dshmac {
                            Picker("工作区", selection: Binding(get: { model.selectedEngine }, set: { model.openNode($0) })) {
                                Text("服务器").tag(ChatEngine.dsh)
                                Text("家中 Mac").tag(ChatEngine.dshmac)
                            }.pickerStyle(.segmented).padding(.horizontal)
                        }
                        content.frame(maxWidth:.infinity,maxHeight:.infinity)
                    }
                }
            }
            .background(NexusSharedBackdrop(followPersona: dot))
            .onChange(of: currentPermits) { allowed in
                if !allowed { findChat = false; showFiles = false; rename = false; renameValue = ""; showBriefing = false; showFaceStudio = false; showActivity = false; archive = false; model.showChatHistory = false }
            }
            .navigationDestination(isPresented: $showBriefing) { DotView(model: model).nexusVisibleNavigationBar() }
            .navigationDestination(isPresented: $showActivity) {
                NexusDotActivityView(model: model).nexusVisibleNavigationBar()
            }
            .sheet(isPresented: $showFaceStudio) {
                if dot && currentPermits {
                    NavigationStack { FaceStudio(model: model) }.interactiveDismissDisabled()
                }
            }
            #if os(iOS)
            .fullScreenCover(isPresented:$showDotVoiceEntry,onDismiss:{
                let requested=classicVoiceContext
                classicVoiceContext=nil
                if requested != nil && requested == [model.serverURL,model.cookie ?? "",model.dotSessionId ?? ""] &&
                    dot && currentPermits && model.authenticated && !model.locked {
                    model.beginLiveCall()
                }
            }) {
                if dot && currentPermits {
                    NexusRealtimeVoice(model:model,classicCall:{
                        classicVoiceContext=[model.serverURL,model.cookie ?? "",model.dotSessionId ?? ""]
                        showDotVoiceEntry=false
                    })
                }
            }
            #endif
            .navigationDestination(isPresented: $showProviders) { ProvidersView(model: model).nexusVisibleNavigationBar() }
            .sheet(isPresented:$showConversationExport) {
                let allowed = canExportChat && exportOrigin != nil && exportOrigin == findContext
                NexusConversationExportView(messages:allowed ? currentMessages : [], permitted:allowed) {
                    canExportChat && exportOrigin != nil && exportOrigin == findContext
                }
            }
            .sheet(isPresented: $findChat) {
                NexusMessageFinder(messages:finderAllowed ? currentMessages : [], permitted:finderAllowed) { id in
                    guard finderAllowed, currentMessages.contains(where: { $0.id == id }) else { return }
                    findTarget = id; findChat = false
                }
            }
            .sheet(isPresented: $showFiles) {
                if let origin=filesOrigin, let login=filesLogin, login==model.cookie, origin==findContext,
                   let sid=currentID, dot || model.selectedEngine == .hermes {
                    NavigationStack { ConversationFiles(model:model,sid:sid,addQuote:{ text in
                        guard currentPermits,!busy,filesOrigin==origin,filesLogin==login,model.cookie==login,
                              findContext==origin,currentID==sid,!text.isEmpty else {return false}
                        if dot { model.dotDraft += (model.dotDraft.isEmpty ? "" : "\n\n") + text }
                        else {
                            let draft=model.draft(for:"hermes")
                            model.setDraft(draft + (draft.isEmpty ? "" : "\n\n") + text,for:"hermes")
                        }
                        showFiles=false;return true
                    }) }
                }
            }
            .alert("重命名会话", isPresented: $rename) {
                TextField("名称", text: $renameValue)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    guard let origin = actionOrigin, origin == findContext, let sid = currentID else { return }
                    let name = renameValue.trimmingCharacters(in:.whitespacesAndNewlines)
                    let provider = dot ? nil : model.selectedEngine.providerId
                    guard !name.isEmpty else { return }
                    Task { @MainActor in
                        guard origin == findContext else { return }
                        let result: String?
                        if let provider { result = await model.renameProviderSession(provider, sid: sid, title: name) }
                        else { result = await model.renameSession("hermes", sid, title: name) }
                        if origin == findContext { menuError = result }
                    }
                }
            }
            .confirmationDialog("归档当前会话？", isPresented: $archive) {
                Button("归档", role: .destructive) {
                    guard let origin = actionOrigin, origin == findContext, !dot,
                          model.selectedEngine == .hermes, let sid = currentID else { return }
                    Task { @MainActor in
                        guard origin == findContext else { return }
                        let result = await model.archiveSession("hermes", sid)
                        guard origin == findContext else { return }
                        menuError = result
                        if result == nil { await model.loadSessions("hermes") }
                    }
                }
            }
            .alert("操作未完成", isPresented: Binding(get: { menuError != nil }, set: { if !$0 { menuError = nil } })) { Button("好") { menuError = nil } } message: { Text(menuError ?? "") }
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif

        }
        // Outside the NavigationStack so the value survives child pushes.
        .preference(key:NexusNativeChatDepthKey.self, value:showBriefing || showActivity || showProviders)
    }

    private func floatingDotHeader(_ geometry:NexusChatGeometry)->some View {
        NexusDotFloatingHeader(geometry:geometry){
            Button {
                #if os(iOS)
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to:nil,from:nil,for:nil)
                #endif
                model.drawerOpen=true
            } label:{
                ZStack(alignment:.topTrailing){
                    NexusGlyph(symbol:"line.3.horizontal",size:21)
                    if busy {
                        Circle().fill(Color.nexusThemePigment).frame(width:9,height:9)
                            .offset(x:6,y:-3).accessibilityHidden(true)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity).contentShape(Rectangle())
            }.accessibilityLabel("打开侧栏").accessibilityValue(busy ? "当前处理中":"").accessibilityIdentifier("chat.drawer")
        } avatar:{
            if currentPermits {
                Button {showFaceStudio=true} label:{
                    DotFace(active:model.dotStreaming || model.dotPreparing,mood:model.currentDotMood,
                            toolPose:DotToolPose.resolve(status:model.dotPendingStatus),connectionOnline:model.dotStatus?.online)
                        .frame(maxWidth:.infinity,maxHeight:.infinity).allowsHitTesting(false)
                }.accessibilityLabel("编辑 Dot 形象").accessibilityIdentifier("chat.avatar")
            } else {Image(systemName:"lock.shield").font(.title2).foregroundStyle(Color.nexusTextSecondary).accessibilityHidden(true)}
        } name:{
            options(dotHeader:true)
        } trailing:{
            #if os(iOS)
            Button {
                if model.liveCall != nil {model.resumeLiveCall()}else{model.beginLiveCall()}
            }label:{
                NexusGlyph(symbol:"phone",size:22)
                    .frame(maxWidth:.infinity,maxHeight:.infinity).contentShape(Rectangle())
            }.disabled(!currentPermits).accessibilityLabel(model.liveCall==nil ? "与 Dot 语音通话":"返回当前通话").accessibilityIdentifier("chat.dot.phone")
            #else
            Button {model.showEngines=true}label:{
                NexusGlyph(symbol:"slider.horizontal.3",size:20)
                    .frame(maxWidth:.infinity,maxHeight:.infinity).contentShape(Rectangle())
            }.accessibilityLabel("切换智能体")
            #endif
        }
    }

    private var chatTopBar: some View {
        NexusGlassControlGroup(spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    DrawerButton(model: model)
                    engineButton
                }
                .padding(.trailing, 7).frame(minHeight: 50)
                .nexusControlGlass(radius: 25)
                Spacer(minLength: 0)
                if hasTopActions { chatTopActions }
            }
        }
        .buttonStyle(NexusPressStyle())
        .padding(.horizontal, 10).padding(.vertical, 4)
    }

    private var engineButton: some View {
        Button { model.showEngines = true } label: {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(NexusFont.headline).lineLimit(1).minimumScaleFactor(0.8)
                    if dot && busy {
                        Text(model.dotPreparing ? "准备中" : "处理中")
                            .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                    }
                }
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.nexusTextSecondary)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("切换模型或智能体，当前为 " + title)
        .accessibilityIdentifier("chat.engine")
    }

    private var hasTopActions: Bool {
        if dot || model.selectedEngine.isProvider || model.selectedEngine == .hermes { return true }
        #if os(iOS)
        return model.selectedEngine == .dsh || model.selectedEngine == .dshmac || currentPermits
        #else
        return false
        #endif
    }

    private var chatTopActions: some View {
        HStack(spacing: 2) {
            chatVoiceOrDSH
            if dot && currentPermits { avatarControl }
            if dot || model.selectedEngine.isProvider || model.selectedEngine == .hermes {
                Button { create() } label: { NexusControlIcon(symbol: "square.and.pencil") }
                    .disabled(creating || busy).accessibilityLabel("新对话").accessibilityIdentifier("chat.new")
                options()
            }
        }
        .padding(.horizontal, 4).frame(minHeight: 50)
        .nexusControlGlass(radius: 25)
    }

    @ViewBuilder private var chatVoiceOrDSH: some View {
        #if os(iOS)
        if dot && currentPermits {
            Button {
                if model.liveCall != nil { model.resumeLiveCall() }
                else { classicVoiceContext=nil;showDotVoiceEntry=true }
            } label: { NexusControlIcon(symbol: "waveform") }
                // This voice conversation has an isolated direct-model route. The
                // original agent may continue an explicitly handed-off task.
                .disabled(!currentPermits)
                .accessibilityLabel(model.liveCall == nil ? "与 Dot 语音通话" : "返回当前通话")
        } else if model.selectedEngine == .dshmac || model.selectedEngine == .dsh {
            Button("DSH 手机版") { model.openDSHWebHub() }.frame(minHeight:44)
        } else if let id = model.selectedEngine.providerId, currentPermits {
            Button {
                if model.liveCall != nil { model.resumeLiveCall() }
                else { model.beginLiveCall(mode: "provider", provider: id) }
            } label: { NexusControlIcon(symbol: "waveform") }
                .disabled(model.liveCall == nil && (busy || !(model.providerDrafts[id] ?? "").isEmpty))
                .accessibilityLabel(model.liveCall == nil ? "与当前模型语音通话" : "返回当前通话")
        } else if currentPermits && model.selectedEngine != .dsh && model.selectedEngine != .dshmac {
            Button { model.openDSHWebHub() } label: {
                Text("DSH").font(.subheadline.weight(.semibold)).padding(.horizontal, 11)
                    .frame(height: 44).contentShape(Rectangle())
            }.accessibilityLabel("打开 DSH 工作区")
        }
        #endif
    }

    private var avatarControl: some View {
        Button {
            guard dot, currentPermits else { return }
            showFaceStudio = true
        } label: {
            DotFace(active: model.dotStreaming || model.dotPreparing,
                    mood: model.currentDotMood,
                    toolPose: DotToolPose.resolve(status: model.dotPendingStatus),
                    connectionOnline: model.dotStatus?.online)
                .frame(width: 46, height: 46).allowsHitTesting(false)
                .frame(width: 44, height: 46).contentShape(Rectangle())
        }
        .accessibilityLabel("编辑 Dot 形象")
        .accessibilityIdentifier("chat.avatar")
    }

    @ViewBuilder private var content: some View {
        if let key = privacyKey, !currentPermits {
            NexusChatPrivacyGate(key: key, onUnlocked: reloadUnlocked)
        } else if !currentPermits {
            Text("无法确认会话身份，暂不可访问。").foregroundStyle(Color.nexusTextSecondary)
        } else if dot {
            DotChat(model: model, findTarget: findTarget)
        } else {
            switch model.selectedEngine {
            case .provider(let id): ModelChatView(model: model, providerId: id, findTarget:findTarget).id(id)
            case .hermes: HermesChatView(model: model, findTarget:findTarget)
            case .dsh: DSHServerView(model: model)
            case .dshmac: DSHMacView(model: model)
            case .codex: CodexView(model: model)
            }
        }
    }

    private func options(dotHeader:Bool=false)->some View {
        Menu {
            if dotHeader {
                Button {model.showEngines=true} label:{Label("切换模型或智能体",systemImage:"slider.horizontal.3")}
            }
            #if os(iOS)
            if (dot || model.selectedEngine == .hermes) && currentPermits {
                Button { model.openWeb(.hermes) } label: { Label("Hermes 原版网页（不受隐私锁保护）",systemImage:"globe") }
            }
            #endif
            Button { create() } label: { Label("新对话", systemImage: "square.and.pencil") }.disabled(busy)
            if let key = privacyKey, currentPermits {
                Button { relockSelected(key) } label: {
                    Label(privacy.isProtected(key) ? "锁定此会话" : "启用本机会话隐私锁", systemImage: "lock.fill")
                }.disabled(busy || !privacy.biometricAvailable)
                if privacy.isProtected(key) {
                    Button { Task { if !(await privacy.disableProtection(key)) { menuError = privacy.lastError } } } label: {
                        Label("取消此会话隐私锁", systemImage: "lock.open")
                    }.disabled(busy)
                }
            }
            if currentID != nil && currentPermits {
                Button { actionOrigin = findContext; renameValue = ""; rename = actionOrigin != nil } label: { Label("重命名", systemImage: "pencil") }.disabled(busy)
                if !currentMessages.isEmpty {
                    ShareLink(item: currentMessages.map { ($0.role == "user" ? "我：" : "回复：") + $0.text }.joined(separator: "\n\n")) { Label("分享会话", systemImage: "square.and.arrow.up") }
                    Button { exportOrigin = findContext; showConversationExport = canExportChat } label: {
                        Label("导出本机会话",systemImage:"square.and.arrow.down")
                    }.disabled(!canExportChat)
                    Button { findOrigin = findContext; findTarget = nil; findChat = findOrigin != nil } label: { Label("在会话中查找", systemImage: "magnifyingglass") }
                }
                if dot || model.selectedEngine == .hermes {
                    Button { filesOrigin=findContext; filesLogin=model.cookie; showFiles=filesOrigin != nil && filesLogin != nil } label: { Label("已上传的文件", systemImage: "paperclip") }
                    if !dot { Button { actionOrigin = findContext; archive = actionOrigin != nil } label: { Label("归档", systemImage: "archivebox") }.disabled(busy) }
                }
            }
            if model.checkBiometric() { Button { model.setBiometric(true) } label: { Label("锁定天枢", systemImage: "lock.shield") } }
            if dot && currentPermits {
                Button { showActivity = true } label: { Label("活动", systemImage: "list.bullet.rectangle") }
                Button { showBriefing = true } label: { Label("简报与记忆", systemImage: "book") }
            } else {
                Button { model.showChatHistory = true } label: {
                    Label("管理会话", systemImage: "clock")
                }.disabled(busy)
                if let id = model.selectedEngine.providerId {
                    if currentPermits, let u = model.providerUsage[id] {
                        Text("输入 \(nexusTokens(u.input.map { Double($0) })) · 输出 \(nexusTokens(u.output.map { Double($0) }))")
                    }
                    Button { showProviders = true } label: { Label("供应商设置", systemImage: "slider.horizontal.3") }
                }
            }
            Button { model.showSettings = true } label: { Label("设置", systemImage: "gearshape") }
        } label: {
            if dotHeader {
                Text(String(title.prefix(14))).font(.system(.headline,design:.default).weight(.semibold))
                    .foregroundStyle(Color.nexusTextPrimary).lineLimit(1).fixedSize(horizontal:true,vertical:false)
            }else{NexusControlIcon(symbol:"ellipsis")}
        }.accessibilityLabel(dotHeader ? title+"，更多操作":"更多").accessibilityIdentifier("chat.more")
    }

    private func create() {
        guard !creating, !busy else { return }
        creating = true
        let isDot = dot
        let engine = model.selectedEngine
        Task {
            defer { creating = false }
            if isDot {
                if await model.newDotSession() == nil {
                    model.dotDraft = ""
                    model.dotPhotos = []
                    model.dotFiles = []
                }
            }
            else if let id = engine.providerId { _ = await model.newProviderSession(id) }
            else if engine == .hermes { _ = await model.newSession("hermes") }
        }
    }
}

private struct DotReplySaveRequest: Identifiable {
    let id = UUID()
    let document: NexusSavedDocument
    let session: String
    let server: String
}

struct DotChat: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    var findTarget: UUID? = nil
    @State private var selected: SelectedAttachment?
    @State private var saveRequest: DotReplySaveRequest?
    @State private var saveError: String?
    private func sameAllowedSession(_ sid: String, _ server: String) -> Bool {
        model.authenticated && !model.locked && model.serverURL == server && model.dotSessionId == sid &&
            model.chatPrivacyPermits("hermes", sid) && !model.chatPrivacyProtected("hermes", sid)
    }
    private var saveReply: ((String) -> Void)? {
        guard let sid = model.dotSessionId, sameAllowedSession(sid, model.serverURL) else { return nil }
        let server = model.serverURL
        return { text in
            guard sameAllowedSession(sid, server), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let title = String((text.split(separator: "\n").first.map { String($0) } ?? "Dot 回复").prefix(80))
            saveRequest = .init(document: NexusSavedDocument(title: title, text: text, source: "Dot 回复"),
                                session: sid, server: server)
        }
    }
    private var draftEditAction: ((String) -> Void)? {
        guard let sid = model.dotSessionId, model.chatPrivacyPermits("hermes",sid),
              model.dotDraft.isEmpty, model.dotFiles.isEmpty, model.dotPhotos.isEmpty else { return nil }
        let server = model.serverURL
        return { text in
            guard model.authenticated, !model.locked, model.serverURL == server, model.dotSessionId == sid,
                  model.chatPrivacyPermits("hermes",sid), model.dotFiles.isEmpty, model.dotPhotos.isEmpty else { return }
            if model.dotDraft.isEmpty { model.dotDraft = text }
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            ConversationFeed(messages: model.dotMessages, pending: model.dotPendingText,
                             status: model.dotPendingStatus, streaming: model.dotStreaming || model.dotPreparing,
                             conversationKey: model.dotSessionId.map { "dot:" + $0 },
                             liveToolRecords:model.dotStreaming ? model.dotSteps : [],
                             receiptModel:model, receiptContext:model.dotSessionId.map{NexusReceiptContext(scope:"hermes",session:$0,provider:false)},
                             bannerText:model.dotError,bannerRetry:{Task{await model.refreshVisibleDotHistory()}},
                             scrollTarget: findTarget, onEditUserMessage:draftEditAction, onSaveReply: saveReply) { item in
                guard let sid=model.dotSessionId,item.agent=="hermes",item.session_id==sid,model.chatPrivacyPermits("hermes",sid) else{return}
                selected = SelectedAttachment(item:item,agent:"hermes",sid:sid,loginScope:NexusTaskEventCursor.scope(server:model.serverURL,cookie:model.cookie))
            }.environment(\.historyImageLoader,model.historyImageLoader(agent:"hermes",sid:model.dotSessionId,dot:true))
            .id([model.dotSessionId ?? "",NexusTaskEventCursor.scope(server:model.serverURL,cookie:model.cookie) ?? "",String(model.locked)])
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing:6) {
                    NexusDotSettingsChatCard(model:model)
                    DotInput(model: model).disabled(!model.dotLoaded && !model.dotPreparing && !model.dotStreaming)
                }
            }
        }
        .sheet(item: $selected) { AttachmentPreviewSheet(model: model, selection: $0) }
        .sheet(item: $saveRequest) { request in
            if sameAllowedSession(request.session, request.server) {
                NexusDocumentEditor(draft: request.document,model:model) { document in
                    guard sameAllowedSession(request.session, request.server) else { return false }
                    do { try NexusDocumentStore.add(document, server: request.server); return true }
                    catch { saveError = "本机资料空间写入失败。"; return false }
                }
            }
        }
        .alert("保存未完成", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
            Button("知道了") { saveError = nil }
        } message: { Text(saveError ?? "") }
        .onChange(of: model.dotSessionId) { _ in saveRequest = nil; NexusDotSettingsInbox.shared.discard() }
        .onChange(of: model.locked) { locked in if locked { saveRequest = nil; NexusDotSettingsInbox.shared.discard() } }
        .onChange(of: model.authenticated) { signedIn in if !signedIn { saveRequest = nil; NexusDotSettingsInbox.shared.discard() } }
        .onChange(of:model.serverURL) { _ in NexusDotSettingsInbox.shared.discard() }
        .onChange(of:model.cookie) { _ in NexusDotSettingsInbox.shared.discard() }
        .onChange(of: privacy.policy.epoch) { _ in
            if let request = saveRequest, !sameAllowedSession(request.session, request.server) { saveRequest = nil }
        }
        .task {
            if !model.dotLoaded && !model.dotRefreshing { await model.refreshDot() }
            while !Task.isCancelled && model.authenticated {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { break }
                if !model.dotStreaming, !model.dotPreparing, !model.dotRefreshing, let sid = model.dotSessionId {
                    await model.loadDotMessages(sid)
                }
            }
        }
    }
}

private struct FeedRowGeometry: Equatable, Sendable {
    let index: Int
    let minY: CGFloat
    let maxY: CGFloat
}
private struct FeedGeometry: Equatable, Sendable {
    var rows: [FeedRowGeometry] = []
    var end: CGFloat?
}
private struct FeedGeometryKey: PreferenceKey {
    static var defaultValue = FeedGeometry()
    static func reduce(value: inout FeedGeometry, nextValue: () -> FeedGeometry) {
        let next = nextValue()
        value.rows.append(contentsOf: next.rows)
        if let end = next.end { value.end = end }
    }
}

// Keep only position metadata, not conversation content, in RAM. This persists
// while switching tabs, avoids stale generated UUIDs on a history refresh,
// and is explicitly cleared on logout. It is not disk or cross-device storage.
@MainActor
enum ConversationScrollMemory {
    struct Anchor: Equatable {
        let index: Int
        let timestamp: Int
        let role: String
        func resolve(in rows: [ChatMessage]) -> Int? {
            guard !rows.isEmpty else { return nil }
            if rows.indices.contains(index), rows[index].ts == timestamp, rows[index].role == role { return index }
            if timestamp > 0 {
                let matching = rows.indices.filter { rows[$0].ts == timestamp && rows[$0].role == role }
                if let nearest = matching.min(by: { abs($0 - index) < abs($1 - index) }) { return nearest }
            }
            return min(max(0, index), rows.count - 1)
        }
    }
    private static var anchors: [String: Anchor] = [:]
    private(set) static var generation = 0
    static func read(_ key: String) -> Anchor? { anchors[key] }
    static func set(_ anchor: Anchor, for key: String) {
        if anchors[key] == anchor { return }
        if anchors.count >= 240, anchors[key] == nil, let first = anchors.keys.first { anchors.removeValue(forKey: first) }
        anchors[key] = anchor
    }
    static func remove(_ key: String) { anchors.removeValue(forKey: key) }
    static func clear() { anchors.removeAll(); generation &+= 1 }
}

@MainActor
struct ConversationFeed: View {
    let messages: [ChatMessage]
    let pending: String
    let status: String
    let streaming: Bool
    var conversationKey: String? = nil
    var liveToolRecords: [String] = []
    var receiptModel: AppModel? = nil
    var receiptContext: NexusReceiptContext? = nil
    var bannerText: String? = nil
    var bannerRetry: (() -> Void)? = nil
    var scrollTarget: UUID? = nil
    var onEditUserMessage: ((String) -> Void)? = nil
    var onSaveReply: ((String) -> Void)? = nil
    var attachment: ((AttachmentItem) -> Void)? = nil
    @Environment(\.nexusChatGeometry) private var dotGeometry
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("nexus.reduceMotion") private var reduceAppMotion = false
    @AppStorage("nexus.displayDensity") private var densityValue = 1
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var density: NexusDisplayDensity { .resolve(densityValue, accessibility: dynamicTypeSize.isAccessibilitySize) }
    @State private var following = true
    @State private var atEnd = true
    @State private var restorationPending = true
    @State private var viewportHeight: CGFloat = 0
    @State private var previousTail = ""
    @State private var previousCount = 0
    @State private var viewportID = UUID()
    @State private var memoryGeneration = 0

    private var tailMarker: String {
        guard let tail = messages.last else { return "" }
        return String(messages.count) + ":" + String(tail.ts) + ":" + tail.role
    }
    private func visualID(_ index: Int) -> String {
        // The waiting/streaming slot and its completed assistant row use the
        // same list position and scroll identity, rather than separate tails.
        if !messages.indices.contains(index) || messages[index].role=="assistant" {
            return "reply-slot:"+String(index)
        }
        let row = messages[index]
        return "row:" + String(index) + ":" + String(row.ts) + ":" + row.role
    }
    private var latestUserIndex:Int? {messages.lastIndex(where:{$0.role=="user"})}
    private var showLive:Bool {
        guard streaming || !pending.isEmpty || !status.isEmpty else{return false}
        if let last=messages.last,last.role=="assistant",let a=last.delivery,
           let index=latestUserIndex,let u=messages[index].delivery,a.sameRequest(u.requestID){return false}
        return true
    }
    private var displayCount:Int {messages.count+(showLive ? 1:0)}
    private func confirmedReply(_ index:Int)->Bool {
        guard let evidence=messages[index].delivery else{return false}
        return messages.dropFirst(index+1).contains { row in
            row.role=="assistant" && !row.interrupted && !row.text.isEmpty &&
            row.delivery?.consumed==true && row.delivery?.sameRequest(evidence.requestID)==true
        }
    }
    private func restore(_ proxy: ScrollViewProxy) {
        guard !messages.isEmpty else { return }
        restorationPending = false
        memoryGeneration = ConversationScrollMemory.generation
        previousTail = tailMarker; previousCount = messages.count
        if let key = conversationKey, let anchor = ConversationScrollMemory.read(key), let index = anchor.resolve(in: messages) {
            following = false; atEnd = false
            proxy.scrollTo(visualID(index), anchor: .top)
        } else { following = true; proxy.scrollTo("bottom", anchor: .bottom) }
    }
    private func followLiveTail(_ proxy:ScrollViewProxy) {
        guard following, !restorationPending || messages.isEmpty else { return }
        proxy.scrollTo("bottom",anchor:.bottom)
    }

    private func record(_ geometry: FeedGeometry) {
        guard !restorationPending, viewportHeight > 0, memoryGeneration == ConversationScrollMemory.generation else { return }
        let visibleEnd = geometry.end.map { $0 >= -8 && $0 <= viewportHeight + 8 } ?? false
        atEnd = visibleEnd
        if visibleEnd {
            following = true
            if let key = conversationKey { ConversationScrollMemory.remove(key) }
            return
        }
        guard !following, let key = conversationKey,
              let top = geometry.rows.filter({ $0.maxY > 0 && $0.minY < viewportHeight }).min(by: { $0.minY < $1.minY }),
              messages.indices.contains(top.index) else { return }
        let row = messages[top.index]
        ConversationScrollMemory.set(.init(index: top.index, timestamp: row.ts, role: row.role), for: key)
    }
    private func rememberReceipt(_ evidence:NexusDeliveryEvidence) {
        guard let model=receiptModel,let context=receiptContext,model.authenticated,!model.locked,
              model.chatPrivacyPermits(context.scope,context.privacySession ?? context.session) else{return}
        if context.scope=="quick",model.quickStore.current.id.uuidString==context.privacySession {
            model.quickStore.current.rows.noteAccepted(evidence)
        } else if context.provider,context.scope.hasPrefix("provider:") {
            let provider=String(context.scope.dropFirst("provider:".count))
            guard model.providerCurrentSession[provider]==context.session else{return}
            model.providerMessages[provider,default:[]].noteAccepted(evidence)
        } else if conversationKey?.hasPrefix("dot:")==true,model.dotSessionId==context.session {
            model.dotMessages.noteAccepted(evidence)
        } else if model.currentSessionId[context.scope]==context.session {
            model.messages[context.scope,default:[]].noteAccepted(evidence)
        }
    }
    @ViewBuilder private func feedRow(_ index:Int)->some View {
        if messages.indices.contains(index) {
            let message=messages[index]
            VStack(alignment:message.role=="user" ? .trailing:.leading,spacing:4) {
                ChatMessageBubble(message:message,onAttachment:attachment,onEditUserMessage:onEditUserMessage,
                                  ratingKey:NexusLocalRatings.key(session:conversationKey,index:index,message:message),onSaveReply:onSaveReply)
                if message.role=="user" {
                    NexusDeliveryReceiptRow(evidence:message.delivery,model:receiptModel,context:receiptContext,
                                            live:index==latestUserIndex,confirmedReply:confirmedReply(index),onReceipt:rememberReceipt)
                }
            }.frame(maxWidth:.infinity,alignment:message.role=="user" ? .trailing:.leading)
        } else {
            VStack(alignment:.leading,spacing:8) {
                if streaming && !liveToolRecords.isEmpty {NexusLiveToolTrace(records:liveToolRecords,currentStatus:status)}
                NexusGrowingReply(text:pending,status:status,active:streaming)
            }
        }
    }
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: dotGeometry?.messageGap ?? density.conversationSpacing) {
                    if let bannerText,let bannerRetry {ErrorBanner(bannerText,retryLabel:"刷新会话",retry:bannerRetry)}
                    ForEach(0..<displayCount,id:\.self) { index in
                        feedRow(index)
                            .id(visualID(index))
                            .background {
                                GeometryReader { geo in
                                    let frame = geo.frame(in: .named(viewportID))
                                    Color.clear.preference(key: FeedGeometryKey.self,
                                                           value: FeedGeometry(rows: [.init(index: index, minY: frame.minY, maxY: frame.maxY)]))
                                }.allowsHitTesting(false)
                            }
                    }
                    if let model=receiptModel,let context=receiptContext,!context.provider,
                       ["hermes","dsh"].contains(context.scope),!messages.isEmpty {
                        NexusTracePanel(model:model,scope:context.scope,session:context.session,active:streaming)
                    }
                    Color.clear.frame(height: 2).id("bottom")
                        .background {
                            GeometryReader { geo in
                                Color.clear.preference(key: FeedGeometryKey.self,
                                                       value: FeedGeometry(end: geo.frame(in: .named(viewportID)).maxY))
                            }.allowsHitTesting(false)
                        }
                }
                .padding(.horizontal, dotGeometry?.contentInset ?? density.conversationInset)
                .padding(.top, dotGeometry.map{$0.headerClearance+6} ?? max(8,density.rowPadding*2))
            }
            .coordinateSpace(name: viewportID)
            .background {
                GeometryReader { geo in
                    Color.clear.onAppear { viewportHeight = geo.size.height }
                        .onChange(of: geo.size.height) { height in viewportHeight = height }
                }.allowsHitTesting(false)
            }
            .onPreferenceChange(FeedGeometryKey.self) { geometry in Task { @MainActor in record(geometry) } }
            .scrollDismissesKeyboard(.interactively)
            .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { value in
                if value.translation.height > 10 { following = false }
                else if atEnd { following = true }
            })
            .overlay {
                if messages.isEmpty && !streaming && pending.isEmpty && status.isEmpty {
                    Text("有什么可以帮忙的？").font(.title2.weight(.semibold)).padding(.bottom, 52)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                if !following && !atEnd {
                    Button {
                        following = true
                        if let key = conversationKey { ConversationScrollMemory.remove(key) }
                        withAnimation((reduceMotion || reduceAppMotion) ? nil : .easeOut(duration: 0.20)) { proxy.scrollTo("bottom", anchor: .bottom) }
                    } label: {
                        NexusControlIcon(symbol: "arrow.down", size: 17)
                            .nexusGlass(radius: 22)
                    }.buttonStyle(NexusPressStyle()).accessibilityLabel("回到最新消息").accessibilityIdentifier("chat.latest").padding(.bottom, 10)
                }
            }
            .onAppear { restore(proxy) }
            .onChange(of: conversationKey) { _ in
                restorationPending = true; following = true; previousTail = ""; previousCount = 0
                restore(proxy)
            }
            .onChange(of: tailMarker) { marker in
                if restorationPending { restore(proxy); return }
                // A server refresh that merely replaces transient UUIDs does not
                // count as a new outbound message or reset a reading position.
                if marker != previousTail && messages.count > previousCount && messages.last?.role == "user" {
                    // A local outbound request follows naturally; a history-only refresh
                    // never steals the user's reading position.
                    if messages.last?.delivery?.initiated==true && messages.last?.delivery?.accepted==false {
                        following = true
                        if let key = conversationKey { ConversationScrollMemory.remove(key) }
                    }
                }
                previousTail = marker; previousCount = messages.count
                if following {
                    withAnimation((reduceMotion || reduceAppMotion) ? nil : .easeOut(duration:0.23)) {proxy.scrollTo("bottom",anchor:.bottom)}
                }
            }
            .onChange(of: scrollTarget) { target in
                guard let target, let index = messages.firstIndex(where: { $0.id == target }) else { return }
                following = false
                withAnimation((reduceMotion || reduceAppMotion) ? nil : .easeOut(duration: 0.20)) { proxy.scrollTo(visualID(index), anchor: .center) }
            }
            // Tool/status-only SSE updates can grow the tail even while
            // pending text is unchanged. Respect the reader's saved/history
            // position and follow only when they're already following.
            .onChange(of: pending) { _ in followLiveTail(proxy) }
            .onChange(of: status) { _ in followLiveTail(proxy) }
            .onChange(of: liveToolRecords.count) { _ in followLiveTail(proxy) }
            .onChange(of: streaming) { _ in followLiveTail(proxy) }
        }
    }
}

@MainActor struct ChatInput: View {
    @Binding var text: String
    let streaming: Bool
    var hasFiles = false
    var image: (() -> Void)? = nil
    var file: (() -> Void)? = nil
    var camera: (() -> Void)? = nil
    var skills: (() -> Void)? = nil
    var connectors: (() -> Void)? = nil
    var microphone: (() -> Void)? = nil // explicit raw recording only
    var dictationScope: (() -> NexusComposerScope?)? = nil
    #if os(iOS)
    @StateObject private var inlineDictation=NexusInlineDictation()
    @State private var rawRecording=false
    @State private var rawOrigin:NexusComposerScope?
    @Environment(\.scenePhase) private var dictationScene
    #endif
    var pasteImage: (() -> Void)? = nil
    @State private var expandedEditor = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage("nexus.reduceMotion") private var reduceAppMotion = false
    @AppStorage("nexus.displayDensity") private var densityValue = 1
    @AppStorage("nexus.readingSize") private var readingSize = 0
    let submit: () -> Void
    private var density: NexusDisplayDensity { .resolve(densityValue, accessibility: dynamicTypeSize.isAccessibilitySize) }
    private var draftFont: Font { readingSize > 0 ? .title3 : readingSize < 0 && !dynamicTypeSize.isAccessibilitySize ? NexusFont.callout : NexusFont.body }
    private var lineBucket: Int {
        let sample = text.prefix(400)
        return min(7, max(sample.filter { $0 == "\n" }.count + 1, (sample.count + 35) / 36))
    }
    private var voiceInputActive:Bool {
        #if os(iOS)
        return inlineDictation.engaged
        #else
        return false
        #endif
    }
    private var composerExpanded:Bool {lineBucket>1 || dynamicTypeSize.isAccessibilitySize || voiceInputActive}
    private var showInlineMicrophone:Bool {
        #if os(iOS)
        return !inlineDictation.engaged && !streaming && dictationScope?() != nil
        #else
        return false
        #endif
    }
    private var ready: Bool {
        #if os(iOS)
        if inlineDictation.engaged {return true}
        #endif
        return streaming || hasFiles || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    #if os(iOS)
    private func openInline() {
        guard !streaming, let scope=dictationScope?() else{return}
        let binding=$text
        inlineDictation.start(scope:scope,base:binding.wrappedValue,current:{dictationScope?()},read:{binding.wrappedValue},commit:{binding.wrappedValue=$0},send:submit)
    }
    #endif
    private func sendOrFinish() {
        #if os(iOS)
        if inlineDictation.engaged {inlineDictation.finish(send:true);return}
        #endif
        submit()
    }

    var body: some View {
        NexusComposerOneGlass(expanded:composerExpanded,fallbackInset:density.composerInset) {
            VStack(spacing:3) {
                NexusComposerLayout(expanded:composerExpanded) {
                    attachmentControl.disabled(voiceInputActive)
                    messageField
                    trailingControls
                }
                #if os(iOS)
                if inlineDictation.engaged {NexusInlineDictationControls(state:inlineDictation).padding(.horizontal,8)}
                else if let notice=inlineDictation.problem {Text(notice).font(.caption).foregroundStyle(.secondary)}
                #endif
            }
        }
        .buttonStyle(NexusPressStyle())
        .animation((reduceMotion || reduceAppMotion) ? nil : .easeInOut(duration: 0.15), value: lineBucket)
        #if os(iOS)
        .onChange(of:dictationScope?()) { _ in if inlineDictation.engaged {inlineDictation.invalidate()} }
        .onChange(of:streaming) { value in if value {inlineDictation.invalidate()} }
        .onChange(of:dictationScene) { value in if value == .background {inlineDictation.invalidate()} }
        .onReceive(NexusAudioDisruption.events) { _ in inlineDictation.invalidate() }
        .onDisappear {inlineDictation.invalidate();rawOrigin=nil;rawRecording=false}
        .sheet(isPresented:$rawRecording,onDismiss:{rawOrigin=nil}) {
            let origin=rawOrigin
            NexusDictationSheet(startInRawMode:true){words in
                guard let origin,origin==rawOrigin,origin==dictationScope?() else{return}
                rawOrigin=nil;text += (text.isEmpty ? "" : "\n")+words
            }
        }
        #endif
        .sheet(isPresented: $expandedEditor) {
            NavigationStack {
                TextEditor(text: $text).font(draftFont).padding(NexusSpace.md)
                    .nexusNavigationSurface()
                    .accessibilityIdentifier("composer.expandedText")
                    .navigationTitle("编辑消息")
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { expandedEditor = false } } }
            }
        }
    }
    // A text-only provider can still expose real skills/connectors. Do not
    // require both media pickers just to make these actions reachable.
    private var hasAttachmentActions: Bool {
        camera != nil || image != nil || file != nil || skills != nil || connectors != nil || pasteImage != nil || microphone != nil || dictationScope != nil
    }

    @ViewBuilder private var attachmentControl: some View {
        if hasAttachmentActions {
            Menu {
                if let camera { Button(action: camera) { Label("相机", systemImage: "camera") } }
                if let image { Button(action: image) { Label("照片", systemImage: "photo") } }
                if let file { Button(action: file) { Label("文件", systemImage: "paperclip") } }
                if let skills { Button(action: skills) { Label("技能", systemImage: "puzzlepiece.extension") } }
                if let connectors { Button(action: connectors) { Label("连接器", systemImage: "point.3.connected.trianglepath.dotted") } }
                if let pasteImage { Button(action: pasteImage) { Label("粘贴图片", systemImage: "doc.on.clipboard") } }
                if let microphone {Button(action:microphone){Label("原始录音",systemImage:"waveform")}}
                #if os(iOS)
                if microphone == nil,dictationScope?() != nil {Button {rawOrigin=dictationScope?();rawRecording=rawOrigin != nil} label:{Label("原始录音",systemImage:"waveform")}}
                #endif
                Button { expandedEditor = true } label: { Label("展开编辑器", systemImage: "arrow.up.left.and.arrow.down.right") }
            } label: {
                NexusControlIcon(symbol: "plus", size: 22)
                    .frame(width: 48, height: 48).contentShape(Rectangle())
            }.accessibilityLabel("附件和工具").accessibilityIdentifier("composer.attach")
        } else {
            Button { expandedEditor = true } label: {
                NexusControlIcon(symbol: "arrow.up.left.and.arrow.down.right", size: 17)
                    .frame(width: 48, height: 48).contentShape(Rectangle())
            }
            .buttonStyle(NexusPressStyle()).accessibilityLabel("展开消息编辑器")
            .accessibilityIdentifier("composer.expand")
        }
    }

    private var messageField: some View {
        Group {
            #if os(iOS)
            if inlineDictation.engaged {
                NexusInlineDictationPreview(state:inlineDictation,font:draftFont)
                    .padding(.horizontal,8).padding(.vertical,10)
            } else {
                editableField
            }
            #else
            editableField
            #endif
        }.frame(minHeight:48)
    }

    private var trailingControls:some View {
        HStack(spacing:0){
            #if os(iOS)
            if showInlineMicrophone {
                Button(action:openInline){NexusControlIcon(symbol:"mic")
                    .frame(minWidth:44,minHeight:44).contentShape(Rectangle())}
                    .accessibilityLabel("开始内联听写").accessibilityIdentifier("composer.mic")
            }
            #endif
            if ready || !showInlineMicrophone {sendControl}
        }
    }

    private var editableField:some View {
        TextField("发消息", text: $text, prompt: Text("发消息").foregroundColor(Color.nexusTextSecondary), axis:.vertical)
            .textFieldStyle(.plain).font(draftFont).lineLimit(1...7)
            .padding(.horizontal,composerExpanded ? 12:2).padding(.vertical,10).accessibilityIdentifier("composer.text")
    }

    private var sendControl: some View {
        Button(action: sendOrFinish) {
            NexusGlyph(symbol: streaming ? "stop.fill" : "arrow.up", size: 20, selected: true)
                .foregroundStyle(streaming ? Color.white : (ready ? Color.nexusOnAccent:Color.nexusTextSecondary))
                .frame(width:34,height:34)
                .background(streaming ? Color.nexusDanger : (ready ? Color.nexusUserBubble:Color.clear),in:Circle())
                .frame(width:48,height:48).contentShape(Rectangle())
        }
        .disabled(!ready).accessibilityLabel(streaming ? "停止生成" : "发送")
        .accessibilityIdentifier(streaming ? "composer.stop" : "composer.send")
    }

}

private struct DotInput: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("nexus.reduceMotion") private var reduceAppMotion = false
    #if os(iOS)
    @State private var photo: PhotosPickerItem?
    @State private var showPhoto = false
    @State private var showFile = false
    @State private var showCamera = false
    @State private var showSkills = false
    @State private var showModelPanel = false
    @State private var showDictation = false
    @State private var audioAllowedSession: String?
    @State private var dictationCheck = UUID()
    @State private var rawScope: NexusComposerScope?
    @State private var dotMediaScope:NexusComposerScope?
    @State private var loading = false
    @State private var error: String?
    #endif

    private func composerScope()->NexusComposerScope? {
        guard model.authenticated,!model.locked,!model.dotStreaming,!model.dotPreparing,model.chatPrivacyPermits("hermes",model.dotSessionId) else{return nil}
        return NexusComposerScope(server:model.serverURL,login:model.cookie,session:model.dotSessionId ?? "new:dot",turn:model.dotRun.uuidString+":"+model.dotDraftEpoch.uuidString,privacyEpoch:NexusChatPrivacy.shared.policy.epoch)
    }
    private func mediaScope()->NexusComposerScope? {
        guard let scope=composerScope() else{return nil}
        return NexusComposerScope(server:scope.server,login:scope.login,session:scope.session,turn:model.dotRun.uuidString,privacyEpoch:scope.privacyEpoch)
    }
    private func submit() {
        #if os(iOS)
        rawScope=nil;dotMediaScope=nil;dictationCheck=UUID();showDictation=false;loading=false;photo=nil
        #endif
        if model.dotStreaming || model.dotPreparing { Task { await model.stopDot() }; return }
        let text = model.dotDraft
        let photos = model.dotPhotos
        let files = model.dotFiles
        let epoch=model.dotDraftEpoch,origin=composerScope()
        Task { @MainActor in
            guard let origin,origin==composerScope(),model.dotDraftEpoch==epoch else{return}
            await model.sendDot(text,photos:photos,files:files)
        }
    }
    var body: some View {
        #if os(iOS)
        VStack(alignment: .leading, spacing: 0) {
            if let error { Text(error).font(.footnote).foregroundStyle(.red).padding(.horizontal) }
            if loading { ProgressView().padding(.horizontal) }
            if !model.dotPhotos.isEmpty || !model.dotFiles.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(Array(model.dotPhotos.enumerated()), id: \.offset) { index, data in
                            if let ui = UIImage(data: data) {
                                Button { model.dotPhotos.remove(at: index) } label: {
                                    Image(uiImage: ui).resizable().scaledToFill().frame(width: 62, height: 62)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                        .overlay(alignment: .topTrailing) { Image(systemName: "xmark.circle.fill").symbolRenderingMode(.multicolor) }
                                }.accessibilityLabel("移除图片").buttonStyle(NexusPressStyle())
                                 .transition(.opacity.combined(with: .scale(scale: 0.96)))
                            }
                        }
                        ForEach(model.dotFiles) { file in
                            Button { model.dotFiles.removeAll { $0.id == file.id } } label: {
                                Label(file.name, systemImage: "xmark.circle").font(.footnote).padding(10)
                                    .background(Capsule().fill(Color.chatFill))
                            }.buttonStyle(NexusPressStyle()).transition(.opacity.combined(with: .scale(scale: 0.96)))
                        }
                    }.padding(.horizontal)
                }
                .transition(.opacity)
            }
            Button { showModelPanel = true } label: {
                HStack { Text(model.dotRoute.label).font(.subheadline.weight(.semibold)).lineLimit(1); Image(systemName:"chevron.down").font(.caption2) }
                    .padding(.horizontal,20).frame(minHeight:44).contentShape(Rectangle())
                    .nexusControlGlass(radius: 22)
            }.buttonStyle(NexusPressStyle()).disabled(model.dotStreaming || model.dotPreparing)
            .accessibilityIdentifier("dot.model")
            .sheet(isPresented:$showModelPanel) { ModelPanel(model:model,dot:true,choice:model.dotRoute) }
            ChatInput(text: $model.dotDraft, streaming: model.dotStreaming || model.dotPreparing,
                      hasFiles: !model.dotFiles.isEmpty || !model.dotPhotos.isEmpty,
                      image: { guard let scope=mediaScope() else{return};dotMediaScope=scope;error=nil;showPhoto=true }, file: {guard let scope=mediaScope() else{return};dotMediaScope=scope;error=nil;showFile=true },
                      camera: {
                          if UIImagePickerController.isSourceTypeAvailable(.camera),let scope=mediaScope() {dotMediaScope=scope; showCamera=true}
                          else { error = "相机不可用" }
                      }, skills: { showSkills = true }, microphone: openDictation, dictationScope:composerScope,
                      pasteImage: {
                          guard model.dotPhotos.count < 4 else { error = "每次最多选择四张图片。"; return }
                          if let pasted = UIPasteboard.general.image, let data = pasted.jpegData(compressionQuality: 0.75), let jpeg = Self.jpeg(data) {
                              model.dotPhotos.append(jpeg); error = nil
                          } else { error = "剪贴板中没有可读取的图片。" }
                      }, submit: submit)
                .disabled(loading && !model.dotStreaming && !model.dotPreparing)
        }
        .animation((reduceMotion || reduceAppMotion) ? nil : .easeInOut(duration: 0.16), value: model.dotPhotos.count)
        .animation((reduceMotion || reduceAppMotion) ? nil : .easeInOut(duration: 0.16), value: model.dotFiles.count)
        .onChange(of:mediaScope()) { scope in
            if dotMediaScope != scope {dotMediaScope=nil;loading=false;photo=nil;showPhoto=false;showFile=false;showCamera=false}
        }
        .sheet(isPresented: $showDictation, onDismiss: { dictationCheck = UUID(); audioAllowedSession = nil;rawScope=nil }) {
            // Raw M4A is an optional archived attachment, not model audio understanding.
            // Without a confirmed server capability the sheet still records locally,
            // previews/exports and inserts confirmed text only.
            let origin=rawScope
            NexusDictationSheet(acceptAudio: audioReceiver,startInRawMode:true) { text in
                guard let origin,origin==rawScope,origin==composerScope() else{return}
                rawScope=nil
                model.dotDraft += (model.dotDraft.isEmpty ? "" : "\n") + text
            }
        }
        .sheet(isPresented: $showCamera) { [origin=dotMediaScope] in
            NexusCameraPicker { image in
                guard let origin,origin==dotMediaScope,origin==mediaScope() else{return}
                dotMediaScope=nil
                if model.dotPhotos.count < 4, let data = image.jpegData(compressionQuality: 0.75), let jpeg = Self.jpeg(data) { model.dotPhotos.append(jpeg) }
                else { error = "图片超限或无法读取" }
            }
        }
        .sheet(isPresented: $showSkills) {
            NavigationStack {
                List {
                    ForEach(NexusSkillStore.read()) { skill in
                        Button(skill.name) { model.dotDraft += (model.dotDraft.isEmpty ? "" : "\n\n") + skill.instruction; showSkills = false }
                    }
                    if NexusSkillStore.read().isEmpty { Text("可从文件导入 SKILL.md") }
                    NavigationLink("服务器工具与技能") { ToolDirectory(model:model) }
                    NavigationLink("导入与管理") { NexusSkillsView(model:model) }
                }.navigationTitle("附加技能").toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showSkills = false } } }
            }
        }
        .photosPicker(isPresented: $showPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { item in
            guard let item,let origin=dotMediaScope,origin==composerScope() else{return}
            guard model.dotPhotos.count < 4 else { error = "每次最多选择四张图片。"; photo = nil; return }
            loading = true
            let sid = model.dotSessionId
            Task {
                defer {if dotMediaScope==origin {photo=nil;loading=false;dotMediaScope=nil}}
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let jpeg = await Task.detached(priority: .userInitiated, operation: { Self.jpeg(data) }).value else {
                    if origin==dotMediaScope,origin==mediaScope(){error = "无法读取图片，请换一张重试。"}
                    return
                }
                if origin==dotMediaScope && origin==mediaScope() && model.authenticated && model.dotSessionId == sid && model.chatPrivacyPermits("hermes", sid) { model.dotPhotos.append(jpeg) }
            }
        }
        .fileImporter(isPresented: $showFile, allowedContentTypes: [.item]) { [origin=dotMediaScope] result in
            guard let origin,origin==dotMediaScope,origin==mediaScope(),case let .success(url)=result else{return}
            dotMediaScope=nil
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size <= 10_000_000, let data = try? Data(contentsOf: url), data.count <= 10_000_000 else {
                error = "请选择可读取且不超过 10 MB 的文件。"
                return
            }
            let name = url.lastPathComponent
            model.dotFiles.append(PendingAttachment(name: name, mimeType: nexusMimeType(forFileName: name), data: data))
        }
        #else
        ChatInput(text: $model.dotDraft, streaming: model.dotStreaming || model.dotPreparing, submit: submit)
        #endif
    }
    #if os(iOS)
    // Fail closed: only advertise audio for the exact authenticated session
    // after its attachment endpoint acknowledges the extension. A missing list,
    // network error, logout, or session switch leaves text dictation available.
    private func openDictation() {
        guard let scope=composerScope() else{return}
        rawScope=scope
        audioAllowedSession = nil
        let check = UUID()
        dictationCheck = check
        showDictation = true
        guard model.authenticated, let sid = model.dotSessionId, !sid.isEmpty,
              let encoded = sid.addingPercentEncoding(withAllowedCharacters: CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#%"))) else { return }
        Task {
            guard let result = try? await model.client.decode(AttachmentListResponse.self, path: "api/agents/hermes/sessions/\(encoded)/attachments"),
                  result.allowed_extensions?.contains(where: { $0.lowercased() == ".m4a" }) == true,
                  showDictation, rawScope==scope,composerScope()==scope, model.authenticated, model.dotSessionId == sid, dictationCheck == check else { return }
            audioAllowedSession = sid
        }
    }
    private var audioReceiver: ((Data) -> Bool)? {
        guard model.authenticated, let scope=rawScope,scope==composerScope(),let sid = model.dotSessionId, audioAllowedSession == sid else { return nil }
        return { data in
            guard rawScope==scope,composerScope()==scope,model.authenticated, model.dotSessionId == sid, audioAllowedSession == sid,
                  data.count > 1000, data.count <= 10_000_000 else {
                error = "当前会话未确认音频附件支持，或录音文件超限。"; return false
            }
            let name = "语音录音-" + String(Int(Date().timeIntervalSince1970)) + ".m4a"
            model.dotFiles.append(PendingAttachment(name: name, mimeType: "audio/mp4", data: data))
            return true
        }
    }
    nonisolated private static func jpeg(_ data: Data) -> Data? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 2048]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let result = UIImage(cgImage: cg).jpegData(compressionQuality: 0.85),
              result.count <= 6 * 1024 * 1024 else { return nil }
        return result
    }
    #endif
}

