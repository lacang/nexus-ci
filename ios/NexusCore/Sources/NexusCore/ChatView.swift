import SwiftUI
import UniformTypeIdentifiers
import NexusHermesKitUI
import NexusDesignTokens

struct PendingImage: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let mime: String
    let data: Data
}

// MARK: - 对话首页（引擎切换）
struct ChatRootView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var hermes = HermesWorkspaceModel.shared
    @State private var showEnginePicker = false
    @State private var showHermesWebShell = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                engineBar
                Group {
                    switch model.selectedEngine {
                    case .provider(let id):
                        ModelChatView(model: model, providerId: id)
                    case .hermes:
                        // 回滚开关：在 Xcode 构建设置里加入 SWIFT_ACTIVE_COMPILATION_CONDITIONS=NEXUS_HERMES_UI_LEGACY
                        // 即可恢复旧 HermesChatView；默认走 NexusHermesKitUI 的 P0 工作区。
                        #if NEXUS_HERMES_UI_LEGACY
                        HermesChatView(model: model)
                        #else
                        if hermes.hasClient {
                            HermesWorkspaceView(defaultServerURL: HermesGatewayURL.derive(fromNexus: model.serverURL))
                        } else {
                            // 0.6.1: one main action + one sentence over the light-spot backdrop.
                            NexusGlassEmptyState(
                                systemImage: "bubble.left.and.bubble.right",
                                title: CoreL10n.string("未连接 Hermes 服务器"),
                                message: CoreL10n.string("连接 Hermes 后即可开始对话，语音与文字消息都会进入当前会话。"),
                                actionTitle: CoreL10n.string("连接 Hermes"),
                                action: { hermes.showConnectionSheet = true }
                            )
                            .padding(.horizontal, NexusSpace.xl)
                        }
                        #endif
                    case .codex:
                        CodexView(model: model)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(NexusBackdrop())
            .navigationTitle(CoreL10n.string("对话"))
            .nexusGlobalToolbar(model, showsNotifications: model.selectedEngine != .hermes)
            .sheet(isPresented: $showEnginePicker) {
                EnginePickerView(model: model)
            }
            .sheet(isPresented: $hermes.showConnectionSheet) {
                HermesConnectionSheet(model: hermes)
            }
            #if os(iOS)
            .fullScreenCover(isPresented: $showHermesWebShell) {
                HermesWebShellView(
                    initialSessionID: hermes.activeSessionID,
                    nexusServerURL: model.serverURL,
                    onOpenNative: { sessionID in
                        guard let sessionID, !sessionID.isEmpty else { return }
                        hermes.pendingOpenSessionID = sessionID
                    }
                )
            }
            #endif
            .task { await model.onChatAppear() }
        }
    }

    /// 0.6.1 ChatShell:208-209 — one glass capsule bar (radius 29, minHeight 54)
    /// carrying the short title, one subdued subtitle and a real status pill.
    private var engineBar: some View {
        HStack(spacing: NexusSpace.sm) {
            Button {
                showEnginePicker = true
            } label: {
                HStack(spacing: NexusSpace.sm) {
                    Image(systemName: engineIcon)
                        .foregroundStyle(Color.nexusAccent)
                    Text(CoreL10n.string("对话"))
                        .font(NexusFont.body.weight(.semibold))
                        .foregroundStyle(Color.nexusTextPrimary)
                    Image(systemName: "chevron.down").font(.caption2).foregroundStyle(Color.nexusTextTertiary)
                }
            }
            .buttonStyle(.plain)
            Text(engineSubtitle)
                .font(NexusFont.footnote)
                .foregroundStyle(Color.nexusTextSecondary)
                .lineLimit(1)
            Spacer(minLength: NexusSpace.xs)
            if model.selectedEngine == .hermes {
                #if os(iOS)
                Button {
                    showHermesWebShell = true
                } label: {
                    HStack(spacing: NexusSpace.xxs) {
                        Image(systemName: "globe")
                        Text(CoreL10n.string("完整功能"))
                            .font(NexusFont.caption.weight(.semibold))
                    }
                    .foregroundStyle(Color.nexusAccent)
                    .padding(.horizontal, NexusSpace.sm)
                    .padding(.vertical, NexusSpace.xs)
                    .background(Capsule().fill(Color.nexusAccent.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(CoreL10n.string("打开 Hermes 完整网页版"))
                #endif
                NexusStatusPill(hermesStatusTitle, tone: hermesStatusTone)
            }
        }
        .padding(.horizontal, NexusSpace.md)
        .padding(.vertical, NexusSpace.sm)
        .frame(minHeight: 54)
        .nexusGlass(radius: 29)
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
    }

    private var engineSubtitle: String {
        switch model.selectedEngine {
        case .provider: return CoreL10n.string("模型 API")
        case .hermes: return CoreL10n.string("Hermes 助理")
        case .codex: return "Codex"
        }
    }

    private var hermesStatusTitle: String {
        ConnectionStatus.from(hermes.nexusConnectionSignal).label
    }

    private var hermesStatusTone: NexusStatusTone {
        switch hermes.nexusConnectionSignal {
        case .online: return .online
        case .unconfigured: return .unconfigured
        case .degraded, .reconnecting: return .warning
        case .offline, .unauthorized: return .danger
        }
    }

    private var engineIcon: String {
        switch model.selectedEngine {
        case .provider: return "cpu"
        case .hermes: return "sparkles"
        case .codex: return "terminal"
        }
    }
}

// MARK: - 引擎选择
struct EnginePickerView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private let agents: [(ChatEngine, String, String, String)] = [
        (.hermes, CoreL10n.string("Hermes 助理"), "sparkles", CoreL10n.string("个人总管：任务、审批、附件、语音与通知")),
        (.codex, "Codex", "terminal", CoreL10n.string("SSH Codex Agent，独立入口与记录")),
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let err = model.providersError {
                        ErrorBanner(err) { Task { await model.refreshProviders() } }
                    }
                    if model.providers.isEmpty {
                        if model.providersError == nil {
                            LoadingRow(CoreL10n.string("正在读取供应商…"))
                        }
                    } else {
                        ForEach(model.providers) { p in
                            Button {
                                select(.provider(p.id))
                            } label: {
                                HStack(spacing: NexusSpace.sm) {
                                    Image(systemName: "cpu").foregroundStyle(Color.nexusAccent)
                                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                        HStack(spacing: NexusSpace.xs) {
                                            Text(p.name).font(NexusFont.body.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                                            if p.isCustom { StatusPill(CoreL10n.string("自定义"), tone: .info) }
                                            if p.isConfigured { StatusPill(CoreL10n.string("已配置"), tone: .success) } else { StatusPill(CoreL10n.string("未配置 Key"), tone: .warning) }
                                        }
                                        Text(p.configured == true ? (p.selected_model ?? p.models?.first ?? p.base_url ?? "") : (p.base_url ?? CoreL10n.string("模型 API")))
                                            .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                                    }
                                    Spacer()
                                    if model.selectedEngine == .provider(p.id) {
                                        Image(systemName: "checkmark").foregroundStyle(Color.nexusAccent)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    NavigationLink {
                        ProvidersView(model: model)
                    } label: {
                        Label(CoreL10n.string("管理供应商"), systemImage: "slider.horizontal.3")
                    }
                } header: {
                    Text(CoreL10n.string("模型 API"))
                } footer: {
                    Text(CoreL10n.string("模型只负责对话与图片理解，不执行本机工具；API Key 只保存在服务端。"))
                }
                .listRowBackground(Color.clear)

                Section {
                    ForEach(Array(agents.enumerated()), id: \.offset) { _, item in
                        Button {
                            select(item.0)
                        } label: {
                            HStack(spacing: NexusSpace.sm) {
                                Image(systemName: item.2).foregroundStyle(Color.nexusAgent(item.0.agentId ?? "hermes"))
                                VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                    Text(item.1).font(NexusFont.body.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                                    Text(item.3).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                                }
                                Spacer()
                                if model.selectedEngine == item.0 {
                                    Image(systemName: "checkmark").foregroundStyle(Color.nexusAccent)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text(CoreL10n.string("智能体"))
                } footer: {
                    Text(CoreL10n.string("智能体具备工具执行能力；Codex 官方应用跳转见 Codex 页面。"))
                }
                .listRowBackground(Color.clear)
            }
            .navigationTitle(CoreL10n.string("选择引擎"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(CoreL10n.string("关闭")) { dismiss() } }
            }
        }
    }

    private func select(_ engine: ChatEngine) {
        dismiss()
        Task { await model.selectEngine(engine) }
    }
}

// MARK: - 模型对话
struct ModelChatView: View {
    @ObservedObject var model: AppModel
    let providerId: String
    @State private var showSessions = false
    @State private var showImagePicker = false
    @State private var showFilePicker = false
    @State private var pendingImages: [PendingImage] = []
    @State private var pendingFiles: [PendingAttachment] = []
    @State private var pickerError: String?

    private var provider: Provider? { model.provider(providerId) }
    private var session: ChatSessionInfo? { model.providerCurrentSessionInfo(providerId) }
    private var messages: [ChatMessage] { model.providerMessages[providerId] ?? [] }
    private var streaming: Bool { model.providerStreaming[providerId] == true }
    private var draft: Binding<String> {
        Binding(get: { model.providerDraft(for: providerId) }, set: { model.setProviderDraft($0, for: providerId) })
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let err = model.providerError {
                ErrorBanner(err) { Task { await model.loadProviderSessions(providerId) } }
                    .padding(.horizontal, NexusSpace.md)
                    .padding(.bottom, NexusSpace.sm)
            }
            if let p = provider, p.isConfigured == false {
                HStack(spacing: NexusSpace.sm) {
                    Image(systemName: "key").foregroundStyle(Color.nexusWarning)
                    Text(CoreL10n.string("未配置 API Key，请先在供应商设置中填写。"))
                        .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                    Spacer()
                    NavigationLink(CoreL10n.string("去配置")) { ProvidersView(model: model) }
                        .font(NexusFont.caption.weight(.medium))
                }
                .padding(.horizontal, NexusSpace.lg)
                .padding(.vertical, NexusSpace.sm)
                .background(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous).fill(Color.nexusWarning.opacity(0.10)))
            }
            messagesView
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .task(id: providerId) {
            if model.providers.isEmpty { await model.refreshProviders() }
            if model.providerSessions[providerId] == nil { await model.loadProviderSessions(providerId) }
        }
        .sheet(isPresented: $showSessions) {
            ProviderSessionsView(model: model, providerId: providerId)
        }
        .fileImporter(isPresented: $showImagePicker, allowedContentTypes: [.image]) { result in
            Task { await handleImagePick(result) }
        }
        .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.item]) { result in
            Task { await handleFilePick(result) }
        }
    }

    private var header: some View {
        VStack(spacing: NexusSpace.xs) {
            HStack(spacing: NexusSpace.sm) {
                Button {
                    showSessions = true
                } label: {
                    HStack(spacing: NexusSpace.xs) {
                        Image(systemName: "list.bullet")
                        Text(session?.title ?? CoreL10n.string("新对话"))
                            .font(NexusFont.footnote.weight(.medium))
                            .lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                    .foregroundStyle(Color.nexusTextPrimary)
                }
                .buttonStyle(.plain)

                Spacer(minLength: NexusSpace.xs)

                modelMenu

                Button {
                    Task { _ = await model.newProviderSession(providerId) }
                } label: {
                    Image(systemName: "plus").font(.footnote.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(CoreL10n.string("新建对话"))

                NavigationLink {
                    ProvidersView(model: model)
                } label: {
                    Image(systemName: "slider.horizontal.3").font(.footnote)
                }
                .accessibilityLabel(CoreL10n.string("供应商设置"))
            }
            HStack(spacing: NexusSpace.sm) {
                if let u = model.providerUsage[providerId] {
                    Text(CoreL10n.format("输入 %@ · 输出 %@ · 合计 %@", String(describing: nexusTokens(u.input.map { Double($0) })), String(describing: nexusTokens(u.output.map { Double($0) })), String(describing: nexusTokens(u.total.map { Double($0) }))))
                        .font(NexusFont.caption2)
                        .foregroundStyle(Color.nexusTextSecondary)
                } else if let p = provider {
                    Text(CoreL10n.format("%@ · %@ · Key：%@%@", String(describing: p.name), String(describing: p.base_url ?? CoreL10n.string("未获取到 Base URL")), String(describing: p.keySourceLabel), String(describing: p.key_hint.map { " \($0)" } ?? "")))
                        .font(NexusFont.caption2)
                        .foregroundStyle(Color.nexusTextSecondary)
                        .lineLimit(1)
                }
                Spacer()
            }
        }
        .padding(.horizontal, NexusSpace.md)
        .padding(.bottom, NexusSpace.sm)
    }

    private var modelMenu: some View {
        let models = provider?.models ?? []
        let current = session?.model ?? provider?.selected_model ?? models.first
        return Menu {
            if models.isEmpty {
                Text(CoreL10n.string("未获取到模型列表"))
            } else {
                ForEach(models, id: \.self) { m in
                    Button {
                        guard let sid = model.providerCurrentSession[providerId] else { return }
                        Task {
                            let err = await model.setProviderSessionModel(providerId, sid: sid, model: m)
                            if let err { model.providerError = err }
                        }
                    } label: {
                        if m == current { Label(m, systemImage: "checkmark") } else { Text(m) }
                    }
                }
            }
        } label: {
            HStack(spacing: NexusSpace.xs) {
                Image(systemName: "cpu").font(.caption)
                Text(current ?? CoreL10n.string("选择模型")).font(NexusFont.caption).lineLimit(1)
            }
            .foregroundStyle(Color.nexusTextPrimary)
            .padding(.horizontal, NexusSpace.sm)
            .padding(.vertical, NexusSpace.xs)
            .background(RoundedRectangle(cornerRadius: NexusRadius.sm, style: .continuous).fill(Color.nexusSurface))
        }
    }

    private var messagesView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: NexusSpace.md) {
                    if messages.isEmpty && !streaming {
                        EmptyStateView(CoreL10n.string("开始对话"), systemImage: "bubble.left.and.bubble.right", description: CoreL10n.format("由 %@ 提供模型回复；支持切换模型、图片与文本文件。", String(describing: provider?.name ?? providerId)))
                            .padding(.top, 60)
                    }
                    ForEach(messages) { msg in
                        ChatMessageBubble(message: msg)
                    }
                    if streaming || !(model.providerPendingText[providerId] ?? "").isEmpty || !(model.providerPendingStatus[providerId] ?? "").isEmpty {
                        StreamingBubble(text: model.providerPendingText[providerId] ?? "", status: model.providerPendingStatus[providerId] ?? "")
                    }
                    Color.clear.frame(height: 1).id("provider-bottom")
                }
                .padding(.horizontal, NexusSpace.md)
                .padding(.vertical, NexusSpace.md)
            }
            .onChange(of: messages.count) { _ in withAnimation { proxy.scrollTo("provider-bottom", anchor: .bottom) } }
            .onChange(of: model.providerPendingText[providerId] ?? "") { _ in proxy.scrollTo("provider-bottom", anchor: .bottom) }
        }
    }

    private var composer: some View {
        VStack(spacing: NexusSpace.xs) {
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
            HStack(alignment: .bottom, spacing: NexusSpace.xs) {
                Button { showImagePicker = true } label: {
                    Image(systemName: "photo").font(NexusFont.body)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Color.nexusTextSecondary)
                .accessibilityLabel(CoreL10n.string("添加图片"))
                Button { showFilePicker = true } label: {
                    Image(systemName: "paperclip").font(NexusFont.body)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Color.nexusTextSecondary)
                .accessibilityLabel(CoreL10n.string("添加文件"))
                TextField(CoreL10n.format("给 %@ 发消息…", String(describing: provider?.name ?? providerId)), text: draft, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, NexusSpace.md)
                    .padding(.vertical, NexusSpace.sm)
                Button {
                    if streaming {
                        Task { await model.stopProvider(providerId) }
                    } else {
                        let text = model.providerDraft(for: providerId)
                        let imgs = pendingImages.map { ChatImagePayload(media_type: $0.mime, data: $0.data.base64EncodedString()) }
                        let files = pendingFiles
                        Task {
                            let ok = await model.sendProvider(providerId, text: text, images: imgs, files: files)
                            if ok { pendingImages = []; pendingFiles = [] }
                        }
                    }
                } label: {
                    Image(systemName: streaming ? "stop.fill" : "arrow.up")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(streaming ? Color.nexusDanger : Color.nexusAccent))
                }
                .buttonStyle(.plain)
                .disabled(!streaming && draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pendingImages.isEmpty && pendingFiles.isEmpty)
            }
            .padding(.horizontal, NexusSpace.md)
            .padding(.vertical, NexusSpace.sm)
            .nexusGlass(radius: 22)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    private func handleImagePick(_ result: Result<URL, Error>) async {
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value else { pickerError = CoreL10n.string("图片读取失败"); return }
            guard data.count <= 8_000_000 else { pickerError = CoreL10n.string("单张图片不能超过 8MB"); return }
            pendingImages.append(PendingImage(name: url.lastPathComponent, mime: nexusImageMimeType(forFileName: url.lastPathComponent), data: data))
            pickerError = nil
        case .failure(let err):
            pickerError = err.localizedDescription
        }
    }

    private func handleFilePick(_ result: Result<URL, Error>) async {
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value else { pickerError = CoreL10n.string("文件读取失败"); return }
            guard data.count <= 10_000_000 else { pickerError = CoreL10n.string("单个文件不能超过 10MB"); return }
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
    let providerId: String
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var showRename = false
    @State private var renameSid = ""
    @State private var renameText = ""
    @State private var deleteTarget: ChatSessionInfo?
    @State private var sheetError: String?

    private var sessions: [ChatSessionInfo] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let list = model.providerSessions[providerId] ?? []
        let filtered = q.isEmpty ? list : list.filter { ($0.title ?? "").lowercased().contains(q) || ($0.model ?? "").lowercased().contains(q) }
        return filtered.sorted { ($0.updated_at ?? 0) > ($1.updated_at ?? 0) }
    }

    var body: some View {
        NavigationStack {
            List {
                if let sheetError { ErrorBanner(sheetError) }
                Section {
                    HStack(spacing: NexusSpace.sm) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Color.nexusTextTertiary)
                        TextField(CoreL10n.string("搜索会话标题或模型"), text: $search).autocorrectionDisabled()
                    }
                }
                .listRowBackground(Color.clear)
                if sessions.isEmpty {
                    Section {
                        EmptyStateView(CoreL10n.string("没有会话"), systemImage: "bubble.left", description: CoreL10n.string("点右上角新建一个模型对话。"))
                    }
                    .listRowBackground(Color.clear)
                } else {
                    Section(CoreL10n.string("会话")) {
                        ForEach(sessions) { s in
                            HStack(spacing: NexusSpace.sm) {
                                Button {
                                    Task { await model.selectProviderSession(providerId, s.id) }
                                    dismiss()
                                } label: {
                                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                        Text(s.title ?? CoreL10n.string("新对话")).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                        Text(CoreL10n.format("fmt.middleDotConcat3", String(describing: s.model ?? CoreL10n.string("未获取到模型")), String(describing: nexusTimeAgo(s.updated_at)), String(describing: s.message_count.map { CoreL10n.format(" · %@ 条", String(describing: $0)) } ?? "")))
                                            .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                                    }
                                    Spacer()
                                    if model.providerCurrentSession[providerId] == s.id {
                                        Image(systemName: "checkmark").font(.caption).foregroundStyle(Color.nexusAccent)
                                    }
                                }
                                .buttonStyle(.plain)
                                Menu {
                                    Button(CoreL10n.string("重命名")) {
                                        renameSid = s.id
                                        renameText = s.title ?? ""
                                        showRename = true
                                    }
                                    Button(CoreL10n.string("删除"), role: .destructive) { deleteTarget = s }
                                } label: {
                                    Image(systemName: "ellipsis").font(.caption).foregroundStyle(Color.nexusTextSecondary)
                                        .frame(width: 30, height: 30)
                                }
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .navigationTitle(CoreL10n.string("模型会话"))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task {
                            let sid = await model.newProviderSession(providerId)
                            if sid != nil { dismiss() } else if let err = model.providerError { sheetError = err }
                        }
                    } label: { Label(CoreL10n.string("新建"), systemImage: "plus") }
                }
                ToolbarItem(placement: .cancellationAction) { Button(CoreL10n.string("关闭")) { dismiss() } }
            }
            .refreshable { await model.loadProviderSessions(providerId) }
            .alert(CoreL10n.string("重命名会话"), isPresented: $showRename) {
                TextField(CoreL10n.string("会话标题"), text: $renameText)
                Button(CoreL10n.string("取消"), role: .cancel) {}
                Button(CoreL10n.string("保存")) {
                    let t = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let sid = renameSid
                    Task {
                        if let err = await model.renameProviderSession(providerId, sid: sid, title: t) { sheetError = err }
                    }
                }
            }
            .confirmationDialog(CoreL10n.string("删除这个会话？"), isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), titleVisibility: .visible) {
                Button(CoreL10n.string("删除"), role: .destructive) {
                    if let s = deleteTarget {
                        Task {
                            if let err = await model.deleteProviderSession(providerId, sid: s.id) { sheetError = err }
                            deleteTarget = nil
                        }
                    }
                }
                Button(CoreL10n.string("取消"), role: .cancel) { deleteTarget = nil }
            } message: {
                Text(deleteTarget?.title ?? CoreL10n.string("删除后不可恢复"))
            }
        }
    }
}

#if NEXUS_HERMES_UI_LEGACY
// MARK: - Hermes 对话（保留附件/覆盖层/搜索/排序）
struct HermesChatView: View {
    @ObservedObject var model: AppModel
    @State private var showSessions = false
    @State private var sessionSearch = ""
    @State private var pickerImages: [Data] = []
    @State private var pickerFiles: [PendingAttachment] = []
    @State private var showImagePicker = false
    @State private var showFilePicker = false
    @State private var pickerError: String?
    @State private var selectedAttachment: SelectedAttachment?
    @State private var showRename = false
    @State private var renameSid = ""
    @State private var renameText = ""

    private let agent = "hermes"
    private var messages: [ChatMessage] { model.messages[agent] ?? [] }
    private var streaming: Bool { model.streaming[agent] == true }
    private var session: SessionItem? {
        (model.chatSessions[agent] ?? []).first { $0.id == model.currentSessionId[agent] }
    }
    private var draft: Binding<String> {
        Binding(get: { model.draft(for: agent) }, set: { model.setDraft($0, for: agent) })
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let err = model.chatError {
                ErrorBanner(err) { Task { await model.loadSessions(agent) } }
                    .padding(.horizontal, NexusSpace.md)
                    .padding(.bottom, NexusSpace.sm)
            }
            messagesView
            composer
        }
        .sheet(isPresented: $showSessions) { sessionsSheet }
        .sheet(item: $selectedAttachment) { sel in
            AttachmentPreviewSheet(model: model, selection: sel)
        }
        .fileImporter(isPresented: $showImagePicker, allowedContentTypes: [.image]) { result in
            Task { await handlePick(result, imageOnly: true) }
        }
        .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.item]) { result in
            Task { await handlePick(result, imageOnly: false) }
        }
    }

    private var header: some View {
        HStack(spacing: NexusSpace.sm) {
            Button { showSessions = true } label: {
                HStack(spacing: NexusSpace.xs) {
                    Image(systemName: "list.bullet")
                    Text(session.map { model.sessionTitle(agent, $0) } ?? CoreL10n.string("新会话"))
                        .font(NexusFont.footnote.weight(.medium)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2)
                }
                .foregroundStyle(Color.nexusTextPrimary)
            }
            .buttonStyle(.plain)
            Spacer()
            if let a = model.agent("hermes") {
                StatusPill(a.isOnline ? CoreL10n.string("在线") : CoreL10n.string("离线"), tone: a.isOnline ? .success : .neutral)
            }
            Button {
                Task { _ = await model.newSession(agent) }
            } label: {
                Image(systemName: "plus").font(.footnote.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(CoreL10n.string("新建会话"))
        }
        .padding(.horizontal, NexusSpace.md)
        .padding(.bottom, NexusSpace.sm)
    }

    private var messagesView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: NexusSpace.md) {
                    if messages.isEmpty && !streaming {
                        EmptyStateView(CoreL10n.string("还没有消息"), systemImage: "sparkles", description: CoreL10n.string("输入消息开始与 Hermes 对话；任务在服务端持续执行。"))
                            .padding(.top, 50)
                    }
                    ForEach(messages) { msg in
                        ChatMessageBubble(message: msg) { item in
                            let a = item.agent ?? agent
                            let sid = item.session_id ?? model.currentSessionId[agent] ?? ""
                            selectedAttachment = SelectedAttachment(item: item, agent: a, sid: sid)
                        }
                    }
                    if streaming || !(model.pendingText[agent] ?? "").isEmpty || !(model.pendingStatus[agent] ?? "").isEmpty {
                        StreamingBubble(text: model.pendingText[agent] ?? "", status: model.pendingStatus[agent] ?? "")
                    }
                    Color.clear.frame(height: 1).id("hermes-bottom")
                }
                .padding(.horizontal, NexusSpace.md)
                .padding(.vertical, NexusSpace.md)
            }
            .onChange(of: messages.count) { _ in withAnimation { proxy.scrollTo("hermes-bottom", anchor: .bottom) } }
            .onChange(of: model.pendingText[agent] ?? "") { _ in proxy.scrollTo("hermes-bottom", anchor: .bottom) }
        }
    }

    private var composer: some View {
        VStack(spacing: NexusSpace.xs) {
            if !pickerImages.isEmpty || !pickerFiles.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: NexusSpace.xs) {
                        if !pickerImages.isEmpty {
                            HStack(spacing: NexusSpace.xxs) {
                                Label(CoreL10n.format("已选 %@ 张图片", String(describing: pickerImages.count)), systemImage: "photo").font(NexusFont.caption2)
                                Button(CoreL10n.string("清除")) { pickerImages = [] }.font(NexusFont.caption2)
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
            HStack(alignment: .bottom, spacing: NexusSpace.xs) {
                Button { showImagePicker = true } label: { Image(systemName: "photo").font(NexusFont.body) }
                    .buttonStyle(.borderless).foregroundStyle(Color.nexusTextSecondary)
                    .accessibilityLabel(CoreL10n.string("添加图片"))
                Button { showFilePicker = true } label: { Image(systemName: "paperclip").font(NexusFont.body) }
                    .buttonStyle(.borderless).foregroundStyle(Color.nexusTextSecondary)
                    .accessibilityLabel(CoreL10n.string("添加文件"))
                TextField(CoreL10n.string("给 Hermes 发消息…"), text: draft, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, NexusSpace.md)
                    .padding(.vertical, NexusSpace.sm)
                    .background(RoundedRectangle(cornerRadius: NexusRadius.lg, style: .continuous).fill(Color.nexusSurface))
                    .overlay(RoundedRectangle(cornerRadius: NexusRadius.lg, style: .continuous).stroke(Color.nexusSeparator.opacity(0.6), lineWidth: 1))
                Button {
                    if streaming {
                        Task { await model.stop(agent) }
                    } else {
                        let text = model.draft(for: agent)
                        let imgs = pickerImages
                        let files = pickerFiles
                        Task {
                            let ok = await model.send(agent, text: text, images: imgs, files: files)
                            if ok { pickerImages = []; pickerFiles = [] }
                        }
                    }
                } label: {
                    Image(systemName: streaming ? "stop.fill" : "arrow.up")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(streaming ? Color.nexusDanger : Color.nexusAccent))
                }
                .buttonStyle(.plain)
                .disabled(!streaming && draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pickerImages.isEmpty && pickerFiles.isEmpty)
            }
            .padding(.horizontal, NexusSpace.md)
            .padding(.vertical, NexusSpace.sm)
        }
        .background(.ultraThinMaterial)
    }

    private var sessionsSheet: some View {
        let list = model.visibleSessions(agent, search: sessionSearch)
        return NavigationStack {
            List {
                if let err = model.chatError { ErrorBanner(err) }
                Section {
                    HStack(spacing: NexusSpace.sm) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Color.nexusTextTertiary)
                        TextField(CoreL10n.string("搜索会话"), text: $sessionSearch).autocorrectionDisabled()
                    }
                    HStack(spacing: NexusSpace.md) {
                        Picker(CoreL10n.string("排序"), selection: Binding(get: { model.sessionSort }, set: { model.sessionSort = $0 })) {
                            Text(CoreL10n.string("最近活动")).tag("updated")
                            Text(CoreL10n.string("创建时间")).tag("created")
                            Text(CoreL10n.string("标题")).tag("title")
                        }
                        .pickerStyle(.menu)
                        .font(NexusFont.caption)
                        Spacer()
                        Toggle(CoreL10n.string("显示归档"), isOn: Binding(get: { model.showArchivedSessions }, set: { model.showArchivedSessions = $0 }))
                            .labelsHidden()
                        Text(CoreL10n.string("显示归档")).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                    }
                }
                .listRowBackground(Color.clear)
                if list.isEmpty {
                    Section {
                        EmptyStateView(CoreL10n.string("没有会话"), systemImage: "bubble.left", description: CoreL10n.string("可以新建会话，或开启“显示归档”。"))
                    }
                    .listRowBackground(Color.clear)
                } else {
                    Section(CoreL10n.string("会话")) {
                        ForEach(list) { s in
                            let archived = model.sessionArchived(agent, s)
                            HStack(spacing: NexusSpace.sm) {
                                Button {
                                    Task { await model.selectSession(agent, s.id) }
                                    showSessions = false
                                } label: {
                                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                        HStack(spacing: NexusSpace.xs) {
                                            Text(model.sessionTitle(agent, s)).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                            if archived { StatusPill(CoreL10n.string("已归档"), tone: .neutral) }
                                            if s.live == true { StatusPill(CoreL10n.string("运行中"), tone: .warning) }
                                        }
                                        Text(CoreL10n.format("fmt.concat2", String(describing: nexusTimeAgo(s.updated_at)), String(describing: s.message_count.map { CoreL10n.format(" · %@ 条消息", String(describing: $0)) } ?? "")))
                                            .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                                    }
                                    Spacer()
                                    if s.id == model.currentSessionId[agent] {
                                        Image(systemName: "checkmark").font(.caption).foregroundStyle(Color.nexusAccent)
                                    }
                                }
                                .buttonStyle(.plain)
                                .opacity(archived ? 0.65 : 1)
                                Menu {
                                    Button(CoreL10n.string("重命名")) {
                                        renameSid = s.id
                                        renameText = model.sessionTitle(agent, s)
                                        showRename = true
                                    }
                                    if archived {
                                        Button(CoreL10n.string("取消归档")) { Task { _ = await model.unarchiveSession(agent, s.id) } }
                                    } else {
                                        Button(CoreL10n.string("归档")) { Task { _ = await model.archiveSession(agent, s.id) } }
                                    }
                                } label: {
                                    Image(systemName: "ellipsis").font(.caption).foregroundStyle(Color.nexusTextSecondary)
                                        .frame(width: 30, height: 30)
                                }
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .navigationTitle(CoreL10n.string("会话历史"))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task {
                            let sid = await model.newSession(agent)
                            if sid != nil {
                                pickerImages = []
                                pickerFiles = []
                                showSessions = false
                            }
                        }
                    } label: { Label(CoreL10n.string("新建"), systemImage: "plus") }
                }
                ToolbarItem(placement: .cancellationAction) { Button(CoreL10n.string("关闭")) { showSessions = false } }
            }
            .refreshable { await model.loadSessions(agent) }
            .alert(CoreL10n.string("重命名会话"), isPresented: $showRename) {
                TextField(CoreL10n.string("会话标题"), text: $renameText)
                Button(CoreL10n.string("取消"), role: .cancel) {}
                Button(CoreL10n.string("保存")) {
                    let t = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty && t.count <= 80 {
                        let sid = renameSid
                        Task { _ = await model.renameSession(agent, sid, title: t) }
                    }
                }
            } message: {
                Text(CoreL10n.string("仅覆盖本地显示，不修改上游会话"))
            }
        }
    }

    private func handlePick(_ result: Result<URL, Error>, imageOnly: Bool) async {
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value else { pickerError = CoreL10n.string("文件读取失败"); return }
            if imageOnly {
                guard data.count <= 8_000_000 else { pickerError = CoreL10n.string("图片不能超过 8MB"); return }
                pickerImages.append(data)
            } else {
                guard data.count <= 10_000_000 else { pickerError = CoreL10n.string("单个附件不能超过 10MB"); return }
                pickerFiles.append(PendingAttachment(name: url.lastPathComponent, mimeType: nexusMimeType(forFileName: url.lastPathComponent), data: data))
            }
            pickerError = nil
        case .failure(let err):
            pickerError = err.localizedDescription
        }
    }
}
#endif
