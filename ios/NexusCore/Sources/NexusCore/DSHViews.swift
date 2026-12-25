import SwiftUI
import UniformTypeIdentifiers
import NexusDesignTokens

// MARK: - DSH Server
struct DSHServerView: View {
    @ObservedObject var model: AppModel
    @State private var mode = 0
    @State private var showSessions = false
    @State private var showNewSession = false
    @State private var showModelPicker = false
    @State private var showFileBrowser = false
    @State private var browsePath = "/"
    @State private var selectedAttachment: SelectedAttachment?
    @State private var pickerFiles: [PendingAttachment] = []
    @State private var showFilePicker = false
    @State private var pickerError: String?
    @State private var selectedDeliverable: SelectedDeliverable?
    @State private var sessionSearch = ""
    @State private var renameSid = ""
    @State private var renameText = ""
    @State private var showRename = false
    @State private var newTitleField = ""
    @State private var newCwdField = ""
    @State private var highlightedTaskID: String?
    @State private var pendingSessionID: String?

    private let agent = "dsh"
    private var messages: [ChatMessage] { model.messages[agent] ?? [] }
    private var streaming: Bool { model.streaming[agent] == true }
    private var sid: String? { model.currentSessionId[agent] }
    private var session: SessionItem? { (model.chatSessions[agent] ?? []).first { $0.id == sid } }
    private var draft: Binding<String> {
        Binding(get: { model.draft(for: agent) }, set: { model.setDraft($0, for: agent) })
    }

    var body: some View {
        VStack(spacing: 0) {
            statusStrip
            Picker("", selection: $mode) {
                Text(CoreL10n.string("对话")).tag(0)
                Text(CoreL10n.string("文件")).tag(1)
                Text(CoreL10n.string("定时")).tag(2)
                Text(CoreL10n.string("用量")).tag(3)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, NexusSpace.md)
            .padding(.bottom, NexusSpace.sm)
            switch mode {
            case 0: chatSegment
            case 1: filesSegment
            case 2: schedulesSegment
            default: usageSegment
            }
        }
        .task {
            await consumePendingNativeRoute()
            if model.dshStatus == nil { await model.refreshDshServer() }
            if model.chatSessions[agent] == nil { await model.loadSessions(agent) }
            if let s = model.currentSessionId[agent] { await model.refreshDshSessionExtras(s) }
        }
        .onChange(of: model.currentSessionId[agent]) { newValue in
            if let s = newValue, !s.isEmpty { Task { await model.refreshDshSessionExtras(s) } }
        }
        .sheet(isPresented: $showSessions) { sessionsSheet }
        .sheet(isPresented: $showNewSession) { newSessionSheet }
        .sheet(isPresented: $showModelPicker) { DshModelPickerView(model: model, sid: sid ?? "") }
        .sheet(item: $selectedAttachment) { sel in
            AttachmentPreviewSheet(model: model, selection: sel)
        }
        .sheet(item: $selectedDeliverable) { sel in
            DeliverablePreviewSheet(selection: sel)
        }
        .sheet(isPresented: $showFileBrowser) {
            NavigationStack {
                FileBrowserView(model: model, mode: .dshServer, initialPath: browsePath)
                    .toolbar { ToolbarItem(placement: .primaryAction) { Button(CoreL10n.string("关闭")) { showFileBrowser = false } } }
            }
        }
        .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.item]) { result in
            Task { await handlePick(result) }
        }
    }

    /// Applies a native session/task deep link delivered by DSHCoordinator.
    private func consumePendingNativeRoute() async {
        if let tid = model.pendingNativeTaskID {
            model.pendingNativeTaskID = nil
            highlightedTaskID = tid
        }
        if let sid = model.pendingNativeSessionID {
            model.pendingNativeSessionID = nil
            pendingSessionID = sid
            if model.chatSessions[agent]?.contains(where: { $0.id == sid }) != true {
                await model.loadSessions(agent)
            }
            if model.chatSessions[agent]?.contains(where: { $0.id == sid }) == true {
                await model.selectSession(agent, sid)
                model.chatError = nil
            } else {
                model.chatError = CoreL10n.format("未找到 DSH 会话 %@，已显示会话列表。", sid)
            }
        }
    }

    private var statusStrip: some View {
        VStack(spacing: NexusSpace.xs) {
            HStack(spacing: NexusSpace.sm) {
                Circle().fill(model.dshStatus?.online == true ? Color.nexusSuccess : Color.nexusTextTertiary).frame(width: 8, height: 8)
                Text(CoreL10n.string("本机 DSH")).font(NexusFont.footnote.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
                StatusPill(CoreL10n.string("旧版通道"), tone: .neutral)
                StatusPill(model.dshStatus?.online == true ? CoreL10n.string("在线") : CoreL10n.string("离线"), tone: model.dshStatus?.online == true ? .success : .neutral)
                if let v = model.dshStatus?.version, !v.isEmpty {
                    Text(CoreL10n.format("v%@", String(describing: v))).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                }
                Spacer()
                Text(CoreL10n.format("会话 %@ · 工作区 %@", String(describing: model.dshStatus?.sessions_count ?? 0), String(describing: model.dshStatus?.workspaces_count ?? 0)))
                    .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                Button { Task { await model.refreshDshServer(); await model.loadSessions(agent) } } label: {
                    Image(systemName: "arrow.clockwise").font(.caption)
                }
                .buttonStyle(.borderless)
            }
            if let err = model.dshErrors["status"] {
                ErrorBanner(err) { Task { await model.refreshDshServer() } }
            }
        }
        .padding(.horizontal, NexusSpace.md)
        .padding(.bottom, NexusSpace.sm)
    }

    // MARK: 对话
    private var chatSegment: some View {
        VStack(spacing: 0) {
            if let taskID = highlightedTaskID {
                HStack(spacing: NexusSpace.sm) {
                    Image(systemName: "target").foregroundStyle(Color.nexusAccent)
                    Text(CoreL10n.format("已定位任务 %@", taskID))
                        .font(NexusFont.caption).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                    Spacer(minLength: 0)
                    Button(CoreL10n.string("清除")) { highlightedTaskID = nil }
                        .font(NexusFont.caption)
                }
                .padding(.horizontal, NexusSpace.md)
                .padding(.vertical, NexusSpace.xs)
            }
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
                let cfg = sid.flatMap { model.dshSessionConfigs[$0] }
                Button { showModelPicker = true } label: {
                    HStack(spacing: NexusSpace.xs) {
                        Image(systemName: "cpu").font(.caption)
                        Text(configLabel(cfg)).font(NexusFont.caption).lineLimit(1)
                    }
                    .foregroundStyle(Color.nexusTextPrimary)
                    .padding(.horizontal, NexusSpace.sm).padding(.vertical, NexusSpace.xs)
                    .background(RoundedRectangle(cornerRadius: NexusRadius.sm, style: .continuous).fill(Color.nexusSurface))
                }
                .buttonStyle(.plain)
                .disabled((sid ?? "").isEmpty)
                Button { showNewSession = true } label: {
                    Image(systemName: "plus").font(.footnote.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(CoreL10n.string("新建 DSH 会话"))
                #if os(iOS)
                Button {
                    DSHCoordinator.shared.openWeb(sessionID: sid)
                } label: {
                    Image(systemName: "globe").font(.footnote)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(CoreL10n.string("在网页版打开当前会话"))
                #endif
            }
            .padding(.horizontal, NexusSpace.md)
            .padding(.bottom, NexusSpace.xs)
            if let err = model.chatError {
                ErrorBanner(err) { Task { await model.loadSessions(agent) } }
                    .padding(.horizontal, NexusSpace.md).padding(.bottom, NexusSpace.xs)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: NexusSpace.md) {
                        if messages.isEmpty && !streaming {
                            EmptyStateView(CoreL10n.string("还没有消息"), systemImage: "server.rack", description: CoreL10n.string("选择或新建一个会话开始对话；可执行工具、工作目录与交付物见本页其他分栏。"))
                                .padding(.top, 40)
                        }
                        ForEach(messages) { msg in
                            ChatMessageBubble(message: msg) { item in
                                let a = item.agent ?? agent
                                let s = item.session_id ?? sid ?? ""
                                selectedAttachment = SelectedAttachment(item: item, agent: a, sid: s)
                            }
                        }
                        if streaming || !(model.pendingText[agent] ?? "").isEmpty || !(model.pendingStatus[agent] ?? "").isEmpty {
                            StreamingBubble(text: model.pendingText[agent] ?? "", status: model.pendingStatus[agent] ?? "")
                        }
                        Color.clear.frame(height: 1).id("dsh-bottom")
                    }
                    .padding(.horizontal, NexusSpace.md)
                    .padding(.vertical, NexusSpace.md)
                }
                .onChange(of: messages.count) { _ in withAnimation { proxy.scrollTo("dsh-bottom", anchor: .bottom) } }
                .onChange(of: model.pendingText[agent] ?? "") { _ in proxy.scrollTo("dsh-bottom", anchor: .bottom) }
            }
            dshComposer
        }
    }

    private func configLabel(_ cfg: DshSessionConfig?) -> String {
        guard let cfg else { return CoreL10n.string("模型") }
        let parts = [cfg.provider, cfg.model].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? CoreL10n.string("模型") : parts.joined(separator: " / ")
    }

    private var dshComposer: some View {
        VStack(spacing: NexusSpace.xs) {
            if !pickerFiles.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: NexusSpace.xs) {
                        ForEach(pickerFiles) { f in
                            HStack(spacing: NexusSpace.xxs) {
                                Text(f.name).font(NexusFont.caption2).lineLimit(1)
                                Button { pickerFiles.removeAll { $0.id == f.id } } label: {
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
                Button { showFilePicker = true } label: { Image(systemName: "paperclip").font(NexusFont.body) }
                    .buttonStyle(.borderless).foregroundStyle(Color.nexusTextSecondary)
                    .accessibilityLabel(CoreL10n.string("添加附件"))
                TextField(CoreL10n.string("给本机 DSH 发消息…"), text: draft, axis: .vertical)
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
                        let files = pickerFiles
                        Task {
                            let ok = await model.send(agent, text: text, files: files)
                            if ok { pickerFiles = [] }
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
                .disabled(!streaming && draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pickerFiles.isEmpty)
            }
            .padding(.horizontal, NexusSpace.md)
            .padding(.vertical, NexusSpace.sm)
        }
        .background(.ultraThinMaterial)
    }

    private func handlePick(_ result: Result<URL, Error>) async {
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value else { pickerError = CoreL10n.string("文件读取失败"); return }
            guard data.count <= 10_000_000 else { pickerError = CoreL10n.string("单个附件不能超过 10MB"); return }
            pickerFiles.append(PendingAttachment(name: url.lastPathComponent, mimeType: nexusMimeType(forFileName: url.lastPathComponent), data: data))
            pickerError = nil
        case .failure(let err):
            pickerError = err.localizedDescription
        }
    }

    private var sessionsSheet: some View {
        let q = sessionSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = model.chatSessions[agent] ?? []
        let list = (q.isEmpty ? all : all.filter { model.sessionTitle(agent, $0).lowercased().contains(q) })
            .sorted { ($0.updated_at ?? 0) > ($1.updated_at ?? 0) }
        return NavigationStack {
            List {
                Section {
                    HStack(spacing: NexusSpace.sm) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Color.nexusTextTertiary)
                        TextField(CoreL10n.string("搜索会话"), text: $sessionSearch).autocorrectionDisabled()
                    }
                }
                .listRowBackground(Color.clear)
                if list.isEmpty {
                    Section {
                        EmptyStateView(CoreL10n.string("没有会话"), systemImage: "server.rack", description: CoreL10n.string("新建会话时可选择工作目录。"))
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
                                        Text(CoreL10n.format("fmt.concat2", String(describing: nexusTimeAgo(s.updated_at)), String(describing: s.cwd.map { " · \($0)" } ?? "")))
                                            .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                                    }
                                    Spacer()
                                    if s.id == sid { Image(systemName: "checkmark").font(.caption).foregroundStyle(Color.nexusAccent) }
                                }
                                .buttonStyle(.plain)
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
            .navigationTitle(CoreL10n.string("DSH 会话"))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showSessions = false
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 400_000_000)
                            showNewSession = true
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
                    let target = renameSid
                    if !t.isEmpty && t.count <= 80 { Task { _ = await model.renameSession(agent, target, title: t) } }
                }
            }
        }
    }

    private var newSessionSheet: some View {
        NavigationStack {
            Form {
                Section(CoreL10n.string("新会话")) {
                    TextField(CoreL10n.string("标题（可选）"), text: $newTitleField)
                    TextField(CoreL10n.string("工作目录（可选，绝对路径）"), text: $newCwdField)
                        .font(NexusFont.monoSmall)
                        .autocorrectionDisabled()
                }
                .listRowBackground(Color.clear)
                if !model.dshWorkspaces.isEmpty {
                    Section(CoreL10n.string("工作区")) {
                        ForEach(model.dshWorkspaces, id: \.stableId) { w in
                            Button {
                                newCwdField = w.path
                            } label: {
                                VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                    Text(w.title ?? w.path).font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary)
                                    Text(w.path).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                                }
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }
                if let err = model.chatError {
                    Section { ErrorBanner(err) }
                    .listRowBackground(Color.clear)
                }
                Section {
                    Button {
                        let title = newTitleField
                        let cwd = newCwdField.trimmingCharacters(in: .whitespacesAndNewlines)
                        Task {
                            let created = await model.newDshSession(title: title, cwd: cwd.isEmpty ? nil : cwd)
                            if created != nil {
                                newTitleField = ""
                                newCwdField = ""
                                showNewSession = false
                            }
                        }
                    } label: {
                        Text(CoreL10n.string("创建会话")).frame(maxWidth: .infinity)
                    }
                }
                .listRowBackground(Color.clear)
            }
            .navigationTitle(CoreL10n.string("新建 DSH 会话"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(CoreL10n.string("取消")) { showNewSession = false } }
            }
        }
    }

    // MARK: 文件
    private var filesSegment: some View {
        List {
            if let err = model.dshErrors["workspaces"] {
                Section { ErrorBanner(err) { Task { await model.refreshDshServer() } } }
                .listRowBackground(Color.clear)
            }
            Section(CoreL10n.string("工作区")) {
                if model.dshWorkspaces.isEmpty {
                    EmptyStateView(CoreL10n.string("未获取到工作区"), systemImage: "folder", description: CoreL10n.string("下拉刷新或检查本机 DSH 连接。"))
                } else {
                    ForEach(model.dshWorkspaces, id: \.stableId) { w in
                        HStack(spacing: NexusSpace.sm) {
                            VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                Text(w.title ?? w.path).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                                Text(w.path).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                                if let ids = w.session_ids, !ids.isEmpty {
                                    Text(CoreL10n.format("关联会话 %@ 个", String(describing: ids.count))).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                                }
                            }
                            Spacer()
                            Button(CoreL10n.string("浏览")) {
                                browsePath = w.path
                                showFileBrowser = true
                            }
                            .font(NexusFont.caption)
                        }
                    }
                }
            }
            .listRowBackground(Color.clear)
            Section {
                Button {
                    browsePath = "/"
                    showFileBrowser = true
                } label: {
                    Label(CoreL10n.string("浏览根目录 /"), systemImage: "folder")
                }
                Text(CoreL10n.string("文件访问由 DSH 路径保护与 Nexus 拒绝清单共同限制；仅文本文件 ≤ 1MB 可预览。"))
                    .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NexusBackdrop())
        .refreshable { await model.refreshDshServer() }
    }

    // MARK: 定时
    private var schedulesSegment: some View {
        List {
            if let err = model.dshErrors["schedules"] {
                Section { ErrorBanner(err) { Task { await model.refreshDshServer() } } }
                .listRowBackground(Color.clear)
            }
            Section(CoreL10n.string("定时任务")) {
                if model.dshSchedules.isEmpty {
                    EmptyStateView(CoreL10n.string("没有定时任务"), systemImage: "clock", description: CoreL10n.string("本机 DSH 未返回定时任务，或连接不可用。"))
                } else {
                    ForEach(Array(model.dshSchedules.enumerated()), id: \.offset) { _, item in
                        VStack(alignment: .leading, spacing: NexusSpace.xs) {
                            HStack(spacing: NexusSpace.xs) {
                                Text(item.title ?? item.id ?? CoreL10n.string("定时任务")).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                StatusPill(item.running == true ? CoreL10n.string("执行中") : (item.enabled == true ? CoreL10n.string("已启用") : CoreL10n.string("已暂停")),
                                           tone: item.running == true ? .accent : (item.enabled == true ? .success : .neutral))
                                Spacer()
                            }
                            KeyValueRow(CoreL10n.string("调度"), item.schedule)
                            KeyValueRow(CoreL10n.string("下次运行"), item.next_run_at.map { nexusClockValue($0) } ?? CoreL10n.string("未获取到"))
                            KeyValueRow(CoreL10n.string("上次运行"), item.last_run_at.map { nexusClockValue($0) } ?? CoreL10n.string("未获取到"))
                        }
                        .padding(.vertical, NexusSpace.xs)
                    }
                }
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NexusBackdrop())
        .refreshable { await model.refreshDshServer() }
    }

    // MARK: 用量 / 交付物 / 模型目录
    private var usageSegment: some View {
        List {
            Section(CoreL10n.string("当前会话")) {
                KeyValueRow(CoreL10n.string("会话"), session.map { model.sessionTitle(agent, $0) } ?? sid)
                if let s = sid, !s.isEmpty {
                    HStack {
                        Text(CoreL10n.string("用量")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                        Spacer()
                        Button(CoreL10n.string("刷新")) { Task { await model.refreshDshUsage(s) } }.font(NexusFont.caption)
                    }
                    if let err = model.dshErrors["usage"] {
                        ErrorBanner(err) { Task { await model.refreshDshUsage(s) } }
                    }
                    if let u = model.dshUsage[s] {
                        if let obj = u.objectValue, !obj.isEmpty {
                            ForEach(obj.keys.sorted(), id: \.self) { key in
                                KeyValueRow(key, obj[key]?.displayText)
                            }
                        } else {
                            KeyValueRow(CoreL10n.string("用量"), u.displayText)
                        }
                    } else if model.dshErrors["usage"] == nil {
                        Text(CoreL10n.string("未获取到用量")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                    }
                } else {
                    Text(CoreL10n.string("未选择会话")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                }
            }
            .listRowBackground(Color.clear)
            Section(CoreL10n.string("交付物")) {
                let ds = sid.map { model.deliverablesForDshSession($0) } ?? []
                if ds.isEmpty {
                    Text(CoreL10n.string("未获取到交付物")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                } else {
                    ForEach(ds) { d in
                        Button {
                            selectedDeliverable = SelectedDeliverable(name: d.name ?? CoreL10n.string("交付物"), text: d.text ?? "", url: d.url)
                        } label: {
                            VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                Text(d.name ?? CoreL10n.string("交付物")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                if let t = d.text, !t.isEmpty {
                                    Text(t).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(2)
                                }
                            }
                        }
                    }
                }
            }
            .listRowBackground(Color.clear)
            Section(CoreL10n.string("模型目录")) {
                if let err = model.dshErrors["models"] {
                    ErrorBanner(err) { Task { await model.refreshDshServer() } }
                }
                if let m = model.dshModels {
                    KeyValueRow(CoreL10n.string("默认"), [m.default?.provider, m.default?.model].compactMap { $0 }.joined(separator: " / "))
                    KeyValueRow(CoreL10n.string("模型数量"), m.count.map { "\($0)" } ?? CoreL10n.string("未获取到"))
                    ForEach(Array((m.groups ?? []).enumerated()), id: \.offset) { _, g in
                        VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                            Text(g.provider).font(NexusFont.footnote.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
                            Text((g.models ?? []).map { $0.displayName }.joined(separator: "、"))
                                .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                        }
                    }
                } else if model.dshErrors["models"] == nil {
                    LoadingRow(CoreL10n.string("正在读取模型目录…"))
                }
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NexusBackdrop())
        .refreshable {
            await model.refreshDshServer()
            if let s = sid {
                await model.refreshDshUsage(s)
                await model.loadDshSessionConfig(s)
            }
        }
    }
}

// MARK: - DSH 模型选择
struct DshModelPickerView: View {
    @ObservedObject var model: AppModel
    let sid: String
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @State private var saving = false

    private var current: DshSessionConfig? { model.dshSessionConfigs[sid] }

    var body: some View {
        NavigationStack {
            List {
                if let e = error ?? model.dshErrors["config"] {
                    Section { ErrorBanner(e) }
                    .listRowBackground(Color.clear)
                }
                Section(CoreL10n.string("当前会话配置")) {
                    if let c = current {
                        KeyValueRow(CoreL10n.string("供应商"), c.provider)
                        KeyValueRow(CoreL10n.string("模型"), c.model)
                        KeyValueRow(CoreL10n.string("推理强度"), c.reasoning_effort)
                    } else {
                        KeyValueRow(CoreL10n.string("配置"), nil)
                    }
                    Button(CoreL10n.string("刷新配置")) { Task { await model.loadDshSessionConfig(sid) } }
                        .font(NexusFont.caption)
                }
                .listRowBackground(Color.clear)
                if let err = model.dshErrors["models"] {
                    Section { ErrorBanner(err) { Task { await model.refreshDshServer() } } }
                    .listRowBackground(Color.clear)
                }
                let groups = model.dshModels?.groups ?? []
                if groups.isEmpty {
                    Section {
                        if model.dshErrors["models"] == nil {
                            LoadingRow(CoreL10n.string("正在读取模型目录…"))
                        } else {
                            EmptyStateView(CoreL10n.string("未获取到模型目录"), systemImage: "cpu", description: CoreL10n.string("无法读取 DSH 模型目录。"))
                        }
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                        Section(group.provider) {
                            ForEach(group.models ?? []) { m in
                                Button {
                                    guard !saving, !sid.isEmpty else { return }
                                    saving = true
                                    Task {
                                        let err = await model.setDshSessionConfig(sid: sid, provider: group.provider, model: m.id)
                                        saving = false
                                        if let err { self.error = err } else { dismiss() }
                                    }
                                } label: {
                                    HStack(spacing: NexusSpace.sm) {
                                        VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                            Text(m.displayName).font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary)
                                            if let cw = m.context_window {
                                                Text(CoreL10n.format("上下文 %@", String(describing: cw))).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                                            }
                                        }
                                        Spacer()
                                        if current?.model == m.id && current?.provider == group.provider {
                                            Image(systemName: "checkmark").foregroundStyle(Color.nexusAccent)
                                        }
                                    }
                                }
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                }
            }
            .navigationTitle(CoreL10n.string("会话模型"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(CoreL10n.string("关闭")) { dismiss() } }
            }
            .task {
                if model.dshModels == nil { await model.refreshDshServer() }
                if !sid.isEmpty { await model.loadDshSessionConfig(sid) }
            }
        }
    }
}

private func isActive(_ status: String?) -> Bool {
    let s = (status ?? "").lowercased()
    return !["completed", "failed", "cancelled", "canceled", "done", "success", "error", "exited", "finished"].contains(s)
}

// MARK: - DSH Mac
private struct MacTaskSelection: Identifiable {
    let id: String
}

struct DSHMacView: View {
    @ObservedObject var model: AppModel
    @State private var mode = 0
    @State private var showFileBrowser = false
    @State private var browsePath = ""
    @State private var selectedTask: MacTaskSelection?
    @State private var createError: String?

    var body: some View {
        VStack(spacing: 0) {
            macStatusStrip
            Picker("", selection: $mode) {
                Text(CoreL10n.string("任务")).tag(0)
                Text(CoreL10n.string("文件")).tag(1)
                Text(CoreL10n.string("会话")).tag(2)
                Text(CoreL10n.string("更多")).tag(3)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, NexusSpace.md)
            .padding(.bottom, NexusSpace.sm)
            switch mode {
            case 0: tasksSegment
            case 1: filesSegment
            case 2: sessionsSegment
            default: moreSegment
            }
        }
        .task { await model.refreshDshMac() }
        .sheet(item: $selectedTask) { sel in
            MacTaskDetailSheet(model: model, taskId: sel.id)
        }
        .sheet(isPresented: $showFileBrowser) {
            NavigationStack {
                FileBrowserView(model: model, mode: .macAgent, initialPath: browsePath)
                    .toolbar { ToolbarItem(placement: .primaryAction) { Button(CoreL10n.string("关闭")) { showFileBrowser = false } } }
            }
        }
    }

    private var macStatusStrip: some View {
        VStack(spacing: NexusSpace.xs) {
            HStack(spacing: NexusSpace.sm) {
                Circle().fill(model.macStatus?.online == true ? Color.nexusSuccess : Color.nexusTextTertiary).frame(width: 8, height: 8)
                Text(CoreL10n.string("Mac 工作台")).font(NexusFont.footnote.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
                StatusPill(model.macStatus?.online == true ? CoreL10n.string("在线") : CoreL10n.string("离线"), tone: model.macStatus?.online == true ? .success : .neutral)
                if model.macStatus?.bridge?.ok == true { StatusPill(CoreL10n.string("桥接正常"), tone: .success) }
                if model.macStatus?.dsh?.running == true { StatusPill(CoreL10n.string("DSH 运行"), tone: .success) }
                Spacer()
                Button { Task { await model.refreshDshMac() } } label: {
                    Image(systemName: "arrow.clockwise").font(.caption)
                }
                .buttonStyle(.borderless)
            }
            if let err = model.macError {
                ErrorBanner(err) { Task { await model.refreshDshMac() } }
            }
        }
        .padding(.horizontal, NexusSpace.md)
        .padding(.bottom, NexusSpace.sm)
    }

    private var tasksSegment: some View {
        List {
            if let err = model.macErrors["tasks"] {
                Section { ErrorBanner(err) { Task { await model.refreshMacTasks() } } }
                .listRowBackground(Color.clear)
            }
            Section(CoreL10n.string("新建任务")) {
                TextField(CoreL10n.string("任务内容"), text: $model.macNewTaskPrompt, axis: .vertical)
                    .lineLimit(2...6)
                VStack(alignment: .leading, spacing: NexusSpace.xs) {
                    Text(CoreL10n.string("工作目录（可选）")).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                    TextField(CoreL10n.string("例如 ~/Projects/nexus"), text: $model.macNewTaskCwd)
                        .font(NexusFont.monoSmall)
                        .autocorrectionDisabled()
                    if !model.macWorkspaces.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: NexusSpace.xs) {
                                ForEach(model.macWorkspaces, id: \.path) { w in
                                    Button(w.title ?? w.path) {
                                        model.macNewTaskCwd = w.path
                                    }
                                    .font(NexusFont.caption2)
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                }
                if let sid = model.macNewTaskSessionId {
                    HStack {
                        Text(CoreL10n.format("关联会话：%@", String(describing: sid))).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                        Spacer()
                        Button(CoreL10n.string("取消关联")) { model.macNewTaskSessionId = nil }.font(NexusFont.caption)
                    }
                }
                if let err = createError ?? model.macErrors["create"] {
                    ErrorBanner(err)
                }
                Button {
                    guard !model.macCreatingTask else { return }
                    createError = nil
                    let prompt = model.macNewTaskPrompt
                    let cwd = model.macNewTaskCwd
                    let sid = model.macNewTaskSessionId
                    Task {
                        let err = await model.createMacTask(prompt: prompt, cwd: cwd.isEmpty ? nil : cwd, sessionId: sid, timeout: nil)
                        if let err { createError = err } else { await model.refreshMacTasks() }
                    }
                } label: {
                    HStack {
                        if model.macCreatingTask { ProgressView().controlSize(.small) }
                        Text(CoreL10n.string("创建任务"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(model.macCreatingTask || model.macNewTaskPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .listRowBackground(Color.clear)
            Section {
                if model.macTasks.isEmpty {
                    EmptyStateView(CoreL10n.string("没有 Mac 任务"), systemImage: "laptopcomputer", description: CoreL10n.string("创建一个任务后，执行过程与实时事件会出现在这里。"))
                }
                ForEach(model.macTasks) { t in
                    Button {
                        selectedTask = MacTaskSelection(id: t.id)
                        Task { await model.loadMacTaskDetail(t.id) }
                    } label: {
                        VStack(alignment: .leading, spacing: NexusSpace.xs) {
                            HStack(spacing: NexusSpace.xs) {
                                Text(t.title ?? t.id).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                StatusPill(t.status ?? CoreL10n.string("未知"), tone: NexusTone.status(t.status))
                                Spacer()
                            }
                            if let p = t.prompt, !p.isEmpty {
                                Text(p).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).lineLimit(2)
                            }
                            Text(CoreL10n.format("fmt.concat3", String(describing: nexusTimeAgo(t.created_at)), String(describing: t.cwd.map { " · \($0)" } ?? ""), String(describing: t.exit_code.map { CoreL10n.format(" · 退出码 %@", String(describing: $0)) } ?? "")))
                                .font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary).lineLimit(1)
                            if let e = t.error, !e.isEmpty {
                                Text(e).font(NexusFont.caption2).foregroundStyle(Color.nexusDanger).lineLimit(2)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text(CoreL10n.string("任务"))
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NexusBackdrop())
        .refreshable { await model.refreshMacTasks() }
    }

    private var filesSegment: some View {
        List {
            if let err = model.macErrors["workspaces"] {
                Section { ErrorBanner(err) { Task { await model.refreshDshMac() } } }
                .listRowBackground(Color.clear)
            }
            Section(CoreL10n.string("工作空间")) {
                if model.macWorkspaces.isEmpty {
                    EmptyStateView(CoreL10n.string("未获取到工作空间"), systemImage: "folder", description: CoreL10n.string("Mac 桥未返回白名单工作空间。"))
                } else {
                    ForEach(model.macWorkspaces, id: \.path) { w in
                        HStack(spacing: NexusSpace.sm) {
                            VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                Text(w.title ?? w.path).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                                Text(w.path).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                                if w.exists == false {
                                    Text(CoreL10n.string("目录不存在")).font(NexusFont.caption2).foregroundStyle(Color.nexusWarning)
                                }
                            }
                            Spacer()
                            Button(CoreL10n.string("浏览")) {
                                browsePath = w.path
                                showFileBrowser = true
                            }
                            .font(NexusFont.caption)
                            .disabled(w.exists == false)
                        }
                    }
                }
            }
            .listRowBackground(Color.clear)
            Section {
                Text(CoreL10n.string(" Mac 文件操作仅限白名单根目录，拒绝隐藏文件与凭据目录；上传默认写入 ~/Downloads/nexus-inbox/。"))
                    .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NexusBackdrop())
        .refreshable { await model.refreshDshMac() }
    }

    private var sessionsSegment: some View {
        List {
            if let err = model.macErrors["sessions"] {
                Section { ErrorBanner(err) { Task { await model.refreshDshMac() } } }
                .listRowBackground(Color.clear)
            }
            if let note = model.macNote {
                Section { Text(note).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary) }
                .listRowBackground(Color.clear)
            }
            Section(CoreL10n.string("Mac 工作台持久化会话（只读）")) {
                if model.macSessions.isEmpty {
                    EmptyStateView(CoreL10n.string("没有会话"), systemImage: "bubble.left", description: CoreL10n.string("未读取到 Mac 上的 DSH 持久化会话。"))
                } else {
                    ForEach(model.macSessions) { s in
                        VStack(alignment: .leading, spacing: NexusSpace.xs) {
                            HStack(spacing: NexusSpace.xs) {
                                Text(s.title ?? s.id).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                Spacer()
                                Button(CoreL10n.string("用此会话建任务")) {
                                    model.macNewTaskSessionId = s.id
                                    if let cwd = s.cwd, !cwd.isEmpty { model.macNewTaskCwd = cwd }
                                    mode = 0
                                }
                                .font(NexusFont.caption)
                            }
                            Text(CoreL10n.format("fmt.concat3", String(describing: nexusTimeAgo(s.updated_at)), String(describing: s.cwd.map { " · \($0)" } ?? ""), String(describing: s.source.map { " · \($0)" } ?? "")))
                                .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                        }
                    }
                }
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NexusBackdrop())
        .refreshable { await model.refreshDshMac() }
    }

    private var moreSegment: some View {
        List {
            Section(CoreL10n.string("状态")) {
                KeyValueRow(CoreL10n.string("主机"), model.macStatus?.host)
                KeyValueRow(CoreL10n.string("系统"), model.macStatus?.os)
                KeyValueRow(CoreL10n.string("桥接"), model.macStatus?.bridge?.ok == true ? CoreL10n.format("正常%@", String(describing: model.macStatus?.bridge?.version.map { " · v\($0)" } ?? "")) : CoreL10n.string("异常"))
                KeyValueRow("DSH", model.macStatus?.dsh?.running == true ? CoreL10n.format("运行中%@", String(describing: model.macStatus?.dsh?.version.map { " · \($0)" } ?? "")) : CoreL10n.string("未运行"))
                KeyValueRow("Codex", model.macStatus?.codex?.version)
                KeyValueRow(CoreL10n.string("工作空间"), model.macStatus?.workspaces_count.map { "\($0)" } ?? CoreL10n.string("未获取到"))
            }
            .listRowBackground(Color.clear)
            Section(CoreL10n.string("能力")) {
                let caps = model.macStatus?.capabilities ?? []
                if caps.isEmpty {
                    Text(CoreL10n.string("未获取到能力清单")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                } else {
                    ForEach(caps) { cap in
                        VStack(alignment: .leading, spacing: NexusSpace.xs) {
                            HStack(spacing: NexusSpace.xs) {
                                Text(cap.name ?? CoreL10n.string("能力")).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                                StatusPill(cap.available == true ? CoreL10n.string("可用") : CoreL10n.string("不可用"), tone: cap.available == true ? .success : .warning)
                            }
                            if let d = cap.detail, !d.isEmpty {
                                Text(d).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                            }
                            if cap.available != true {
                                Text(CoreL10n.format("原因：%@", String(describing: cap.reason?.isEmpty == false ? (cap.reason ?? "") : CoreL10n.string("服务端未说明原因"))))
                                    .font(NexusFont.caption2).foregroundStyle(Color.nexusWarning)
                            }
                        }
                    }
                }
            }
            .listRowBackground(Color.clear)
            Section(CoreL10n.string("定时任务")) {
                if let err = model.macErrors["schedules"] {
                    ErrorBanner(err)
                }
                if model.macSchedules.isEmpty {
                    Text(CoreL10n.string("未获取到 Mac 定时任务")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                } else {
                    ForEach(Array(model.macSchedules.enumerated()), id: \.offset) { _, item in
                        VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                            HStack(spacing: NexusSpace.xs) {
                                Text(item.name ?? CoreL10n.string("定时任务")).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                                StatusPill(item.status ?? CoreL10n.string("未知"), tone: NexusTone.status(item.status))
                                Spacer()
                                Text(item.source ?? "").font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                            }
                            if let s = item.schedule, !s.isEmpty {
                                Text(s).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                            }
                            if let p = item.path, !p.isEmpty {
                                Text(p).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextTertiary).lineLimit(1)
                            }
                        }
                    }
                }
            }
            .listRowBackground(Color.clear)
            Section(CoreL10n.string("模型")) {
                if let err = model.macErrors["models"] {
                    ErrorBanner(err)
                }
                KeyValueRow(CoreL10n.string("默认模型"), model.macModels?.`default`)
                if let note = model.macModels?.note, !note.isEmpty {
                    Text(note).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                }
                let ms = model.macModels?.models ?? []
                if ms.isEmpty {
                    Text(CoreL10n.string("未获取到模型列表")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                } else {
                    ForEach(ms) { m in
                        HStack {
                            Text(m.displayName).font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary)
                            Spacer()
                            Text(m.provider ?? "").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                        }
                    }
                }
            }
            .listRowBackground(Color.clear)
            Section {
                Button {
                    Task { await model.refreshDshMac() }
                } label: {
                    HStack {
                        if model.macLoading { ProgressView().controlSize(.small) }
                        Text(CoreL10n.string("刷新 Mac 数据"))
                    }
                }
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NexusBackdrop())
        .refreshable { await model.refreshDshMac() }
    }
}

// MARK: - Mac 任务详情（实时事件轮询）
struct MacTaskDetailSheet: View {
    @ObservedObject var model: AppModel
    let taskId: String
    @Environment(\.dismiss) private var dismiss
    @State private var confirmCancel = false
    @State private var actionError: String?

    private var detail: MacTaskDetail? { model.macTaskDetails[taskId] }
    private var task: MacTaskItem? { detail?.task ?? model.macTasks.first { $0.id == taskId } }

    var body: some View {
        NavigationStack {
            List {
                if let err = actionError ?? model.macErrors["task"] {
                    Section { ErrorBanner(err) }
                    .listRowBackground(Color.clear)
                }
                if let t = task {
                    Section(CoreL10n.string("任务")) {
                        KeyValueRow(CoreL10n.string("标题"), t.title)
                        KeyValueRow(CoreL10n.string("提示词"), t.prompt)
                        HStack {
                            Text(CoreL10n.string("状态")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                            Spacer()
                            StatusPill(t.status ?? CoreL10n.string("未知"), tone: NexusTone.status(t.status))
                        }
                        KeyValueRow(CoreL10n.string("工作目录"), t.cwd)
                        KeyValueRow(CoreL10n.string("创建时间"), nexusClock(t.created_at))
                        KeyValueRow(CoreL10n.string("开始时间"), nexusClock(t.started_at))
                        KeyValueRow(CoreL10n.string("结束时间"), nexusClock(t.finished_at))
                        KeyValueRow(CoreL10n.string("退出码"), t.exit_code.map { "\($0)" } ?? CoreL10n.string("未获取到"))
                        if let e = t.error, !e.isEmpty {
                            KeyValueRow(CoreL10n.string("错误"), e)
                        }
                        if let out = t.output_excerpt, !out.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                Text(out).font(NexusFont.monoSmall).textSelection(.enabled).padding(NexusSpace.md)
                            }
                            .background(Color.nexusCodeBackground)
                            .clipShape(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous))
                        }
                    }
                    .listRowBackground(Color.clear)
                    if isActive(t.status) {
                        Section {
                            Button(role: .destructive) { confirmCancel = true } label: {
                                Label(CoreL10n.string("取消任务"), systemImage: "stop.circle")
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                } else {
                    Section { LoadingRow(CoreL10n.string("正在读取任务…")) }
                    .listRowBackground(Color.clear)
                }
                Section(CoreL10n.string("实时事件")) {
                    let events = detail?.events ?? []
                    if events.isEmpty {
                        Text(CoreL10n.string("未获取到事件")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                    } else {
                        ForEach(Array(events.enumerated()), id: \.offset) { _, ev in
                            VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                HStack(spacing: NexusSpace.xs) {
                                    if let seq = ev.seq {
                                        Text(CoreL10n.format("fmt.hashNumber", String(describing: seq))).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                                    }
                                    Text(ev.type ?? CoreL10n.string("事件")).font(NexusFont.caption.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
                                    Spacer()
                                    Text(nexusClock(ev.ts)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                                }
                                if let t = ev.text, !t.isEmpty {
                                    Text(t).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).textSelection(.enabled)
                                }
                            }
                            .padding(.vertical, NexusSpace.xxs)
                        }
                    }
                }
                .listRowBackground(Color.clear)
            }
            .navigationTitle(CoreL10n.string("Mac 任务"))
            .toolbar { ToolbarItem(placement: .primaryAction) { Button(CoreL10n.string("关闭")) { dismiss() } } }
            .task {
                await model.loadMacTaskDetail(taskId)
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    if Task.isCancelled { break }
                    if let s = task?.status, !isActive(s) { break }
                    await model.loadMacTaskDetail(taskId)
                }
            }
            .confirmationDialog(CoreL10n.string("取消这个 Mac 任务？"), isPresented: $confirmCancel, titleVisibility: .visible) {
                Button(CoreL10n.string("取消任务"), role: .destructive) {
                    Task {
                        if let err = await model.cancelMacTask(taskId) { actionError = err } else {
                            await model.loadMacTaskDetail(taskId)
                        }
                    }
                }
                Button(CoreL10n.string("返回"), role: .cancel) {}
            } message: {
                Text(CoreL10n.string("会终止 Mac 上的任务进程组。"))
            }
        }
    }
}
