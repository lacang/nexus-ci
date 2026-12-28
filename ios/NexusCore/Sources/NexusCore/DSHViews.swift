import SwiftUI
import UniformTypeIdentifiers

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
    @State private var pickerLoading=false
    @State private var pickerProgress=""
    @State private var pickerOrigin:[String]?
    @State private var draftOrigin:[String]?
    @State private var pendingByScope:[String:[PendingAttachment]]=[:]
    @State private var selectedDeliverable: SelectedDeliverable?
    @State private var sessionSearch = ""
    @State private var renameSid = ""
    @State private var renameText = ""
    @State private var showRename = false
    @State private var newTitleField = ""
    @State private var newCwdField = ""

    private let agent = "dsh"
    private var messages: [ChatMessage] { model.messages[agent] ?? [] }
    private var streaming: Bool { model.streaming[agent] == true }
    private var sid: String? { model.currentSessionId[agent] }
    private var attachmentScope:[String]? {
        guard model.authenticated,!model.locked,model.chatPrivacyPermits(agent,sid) else{return nil}
        return [model.serverURL,model.cookie ?? "",sid ?? "new:dsh"]
    }
    private var session: SessionItem? { (model.chatSessions[agent] ?? []).first { $0.id == sid } }
    private var draft: Binding<String> {
        Binding(get: { model.draft(for: agent) }, set: { model.setDraft($0, for: agent) })
    }

    var body: some View {
        VStack(spacing: 0) {
            statusStrip
            Picker("", selection: $mode) {
                Text("对话").tag(0)
                Text("文件").tag(1)
                Text("定时").tag(2)
                Text("用量").tag(3)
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
                    .toolbar { ToolbarItem(placement: .primaryAction) { Button("关闭") { showFileBrowser = false } } }
            }
        }
        .fileImporter(isPresented:$showFilePicker,allowedContentTypes:[.item],allowsMultipleSelection:true){result in handlePick(result)}
        .onAppear {draftOrigin=attachmentScope}
        .onChange(of:attachmentScope){scope in
            let sameOwner=scope.map{Array($0.prefix(2))}==draftOrigin.map{Array($0.prefix(2))}
            if let old=draftOrigin,!pickerFiles.isEmpty,sameOwner {pendingByScope[old.joined(separator:"|")]=pickerFiles}
            if !sameOwner {pendingByScope.removeAll()}
            pickerFiles=scope.flatMap{pendingByScope.removeValue(forKey:$0.joined(separator:"|"))} ?? []
            draftOrigin=scope;pickerOrigin=nil;pickerLoading=false;pickerProgress=""
        }
    }

    private var statusStrip: some View {
        VStack(spacing: NexusSpace.xs) {
            HStack(spacing: NexusSpace.sm) {
                Circle().fill(model.dshStatus?.online == true ? Color.nexusSuccess : Color.nexusTextTertiary).frame(width: 8, height: 8)
                Text("DSH Server").font(NexusFont.footnote.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
                StatusPill(model.dshStatus?.online == true ? "在线" : "离线", tone: model.dshStatus?.online == true ? .success : .neutral)
                if let v = model.dshStatus?.version, !v.isEmpty {
                    Text("v\(v)").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                }
                Spacer()
                Text("会话 \(model.dshStatus?.sessions_count ?? 0) · 工作区 \(model.dshStatus?.workspaces_count ?? 0)")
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
            HStack(spacing: NexusSpace.sm) {
                Button { showSessions = true } label: {
                    HStack(spacing: NexusSpace.xs) {
                        Image(systemName: "list.bullet")
                        Text(session.map { model.sessionTitle(agent, $0) } ?? "新会话")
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
                .accessibilityLabel("新建 DSH 会话")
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
                            EmptyStateView("还没有消息", systemImage: "server.rack", description: "选择或新建一个会话开始对话；可执行工具、工作目录与交付物见本页其他分栏。")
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
        guard let cfg else { return "模型" }
        let parts = [cfg.provider, cfg.model].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? "模型" : parts.joined(separator: " / ")
    }

    private var dshAttachmentTray:AnyView? {
        guard !pickerFiles.isEmpty else{return nil}
        return AnyView(ScrollView(.horizontal,showsIndicators:false){
            LazyHStack(spacing:8){
                ForEach(pickerFiles){f in
                    NexusDraftChip(name:f.name,icon:"doc",locked:streaming){guard !streaming else{return};pickerFiles.removeAll{$0.id==f.id}}
                }
            }.padding(.horizontal,7).padding(.top,7)
        }.frame(height:48))
    }
    private var dshComposer: some View {
        VStack(spacing:NexusSpace.xs) {
            if let err=pickerError {Text(err).font(NexusFont.caption).foregroundStyle(Color.nexusDanger).padding(.horizontal)}
            if pickerLoading {ProgressView(pickerProgress).font(.caption).padding(.horizontal)}
            ChatInput(text:draft,streaming:streaming,hasFiles:!pickerFiles.isEmpty,
                      file:{guard let scope=attachmentScope else{return};pickerOrigin=scope;showFilePicker=true},
                      promptText:"给 DSH Server 发消息",attachmentTray:dshAttachmentTray){
                if streaming {Task{await model.stop(agent)}}
                else{
                    guard !pickerLoading,let origin=attachmentScope else{return}
                    let text=model.draft(for:agent),files=pickerFiles
                    Task { @MainActor in
                        let accepted=await model.send(agent,text:text,files:files)
                        guard accepted,origin==attachmentScope else{return}
                        let sent=Set(files.map(\.id));pickerFiles.removeAll{sent.contains($0.id)}
                    }
                }
            }.disabled(pickerLoading && !streaming)
        }
    }
    private func handlePick(_ result:Result<[URL],Error>){
        guard !pickerLoading,let origin=pickerOrigin,origin==attachmentScope,case let .success(urls)=result,!urls.isEmpty else{return}
        pickerLoading=true;pickerError=nil
        Task { @MainActor in
            defer{if pickerOrigin==origin{pickerOrigin=nil;pickerLoading=false;pickerProgress=""}}
            var failures=0
            for (i,url) in urls.enumerated(){
                guard pickerOrigin==origin,origin==attachmentScope else{return}
                pickerProgress="正在添加 \(i+1)/\(urls.count) 个附件"
                guard let data=await Task.detached(priority:.utility,operation:{NexusDraftFileRead.read(url,limit:10_000_000)}).value else{failures+=1;continue}
                guard pickerOrigin==origin,origin==attachmentScope else{return}
                pickerFiles.append(PendingAttachment(name:url.lastPathComponent,mimeType:nexusMimeType(forFileName:url.lastPathComponent),data:data))
            }
            if failures>0 {pickerError="\(failures) 个附件未能读取或超过单个资源限制；已添加附件保留。"}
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
                        TextField("搜索会话", text: $sessionSearch).autocorrectionDisabled()
                    }
                }
                if list.isEmpty {
                    Section {
                        EmptyStateView("没有会话", systemImage: "server.rack", description: "新建会话时可选择工作目录。")
                    }
                } else {
                    Section("会话") {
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
                                            if archived { StatusPill("已归档", tone: .neutral) }
                                            if s.live == true { StatusPill("运行中", tone: .warning) }
                                        }
                                        Text("\(nexusTimeAgo(s.updated_at))\(s.cwd.map { " · \($0)" } ?? "")")
                                            .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                                    }
                                    Spacer()
                                    if s.id == sid { Image(systemName: "checkmark").font(.caption).foregroundStyle(Color.nexusAccent) }
                                }
                                .buttonStyle(.plain)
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
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("DSH 会话")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showSessions = false
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 400_000_000)
                            showNewSession = true
                        }
                    } label: { Label("新建", systemImage: "plus") }
                }
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { showSessions = false } }
            }
            .refreshable { await model.loadSessions(agent) }
            .alert("重命名会话", isPresented: $showRename) {
                TextField("会话标题", text: $renameText)
                Button("取消", role: .cancel) {}
                Button("保存") {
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
                Section("新会话") {
                    TextField("标题（可选）", text: $newTitleField)
                    TextField("工作目录（可选，绝对路径）", text: $newCwdField)
                        .font(NexusFont.monoSmall)
                        .autocorrectionDisabled()
                }
                if !model.dshWorkspaces.isEmpty {
                    Section("工作区") {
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
                }
                if let err = model.chatError {
                    Section { ErrorBanner(err) }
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
                        Text("创建会话").frame(maxWidth: .infinity)
                    }
                }
            }
            .navigationTitle("新建 DSH 会话")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { showNewSession = false } }
            }
        }
    }

    // MARK: 文件
    private var filesSegment: some View {
        List {
            if let err = model.dshErrors["workspaces"] {
                Section { ErrorBanner(err) { Task { await model.refreshDshServer() } } }
            }
            Section("工作区") {
                if model.dshWorkspaces.isEmpty {
                    EmptyStateView("未获取到工作区", systemImage: "folder", description: "下拉刷新或检查 DSH Server 连接。")
                } else {
                    ForEach(model.dshWorkspaces, id: \.stableId) { w in
                        HStack(spacing: NexusSpace.sm) {
                            VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                Text(w.title ?? w.path).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                                Text(w.path).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                                if let ids = w.session_ids, !ids.isEmpty {
                                    Text("关联会话 \(ids.count) 个").font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                                }
                            }
                            Spacer()
                            Button("浏览") {
                                browsePath = w.path
                                showFileBrowser = true
                            }
                            .font(NexusFont.caption)
                        }
                    }
                }
            }
            Section {
                Button {
                    browsePath = "/"
                    showFileBrowser = true
                } label: {
                    Label("浏览根目录 /", systemImage: "folder")
                }
                Text("文件访问由 DSH 路径保护与 Nexus 拒绝清单共同限制；仅文本文件 ≤ 1MB 可预览。")
                    .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.nexusBackground)
        .refreshable { await model.refreshDshServer() }
    }

    // MARK: 定时
    private var schedulesSegment: some View {
        List {
            if let err = model.dshErrors["schedules"] {
                Section { ErrorBanner(err) { Task { await model.refreshDshServer() } } }
            }
            Section("定时任务") {
                if model.dshSchedules.isEmpty {
                    EmptyStateView("没有定时任务", systemImage: "clock", description: "DSH Server 未返回定时任务，或连接不可用。")
                } else {
                    ForEach(Array(model.dshSchedules.enumerated()), id: \.offset) { _, item in
                        VStack(alignment: .leading, spacing: NexusSpace.xs) {
                            HStack(spacing: NexusSpace.xs) {
                                Text(item.title ?? item.id ?? "定时任务").font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                StatusPill(item.running == true ? "执行中" : (item.enabled == true ? "已启用" : "已暂停"),
                                           tone: item.running == true ? .accent : (item.enabled == true ? .success : .neutral))
                                Spacer()
                            }
                            KeyValueRow("调度", item.schedule)
                            KeyValueRow("下次运行", item.next_run_at.map { nexusClockValue($0) } ?? "未获取到")
                            KeyValueRow("上次运行", item.last_run_at.map { nexusClockValue($0) } ?? "未获取到")
                        }
                        .padding(.vertical, NexusSpace.xs)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.nexusBackground)
        .refreshable { await model.refreshDshServer() }
    }

    // MARK: 用量 / 交付物 / 模型目录
    private var usageSegment: some View {
        List {
            Section("当前会话") {
                KeyValueRow("会话", session.map { model.sessionTitle(agent, $0) } ?? sid)
                if let s = sid, !s.isEmpty {
                    HStack {
                        Text("用量").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                        Spacer()
                        Button("刷新") { Task { await model.refreshDshUsage(s) } }.font(NexusFont.caption)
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
                            KeyValueRow("用量", u.displayText)
                        }
                    } else if model.dshErrors["usage"] == nil {
                        Text("未获取到用量").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                    }
                } else {
                    Text("未选择会话").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                }
            }
            Section("交付物") {
                let ds = sid.map { model.deliverablesForDshSession($0) } ?? []
                if ds.isEmpty {
                    Text("未获取到交付物").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                } else {
                    ForEach(ds) { d in
                        Button {
                            selectedDeliverable = SelectedDeliverable(name: d.name ?? "交付物", text: d.text ?? "", url: d.url)
                        } label: {
                            VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                Text(d.name ?? "交付物").font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                if let t = d.text, !t.isEmpty {
                                    Text(t).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(2)
                                }
                            }
                        }
                    }
                }
            }
            Section("模型目录") {
                if let err = model.dshErrors["models"] {
                    ErrorBanner(err) { Task { await model.refreshDshServer() } }
                }
                if let m = model.dshModels {
                    KeyValueRow("默认", [m.default?.provider, m.default?.model].compactMap { $0 }.joined(separator: " / "))
                    KeyValueRow("模型数量", m.count.map { "\($0)" } ?? "未获取到")
                    ForEach(Array((m.groups ?? []).enumerated()), id: \.offset) { _, g in
                        VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                            Text(g.provider).font(NexusFont.footnote.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
                            Text((g.models ?? []).map { $0.displayName }.joined(separator: "、"))
                                .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                        }
                    }
                } else if model.dshErrors["models"] == nil {
                    LoadingRow("正在读取模型目录…")
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.nexusBackground)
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
                }
                Section("当前会话配置") {
                    if let c = current {
                        KeyValueRow("供应商", c.provider)
                        KeyValueRow("模型", c.model)
                        KeyValueRow("推理强度", c.reasoning_effort)
                    } else {
                        KeyValueRow("配置", nil)
                    }
                    Button("刷新配置") { Task { await model.loadDshSessionConfig(sid) } }
                        .font(NexusFont.caption)
                }
                if let err = model.dshErrors["models"] {
                    Section { ErrorBanner(err) { Task { await model.refreshDshServer() } } }
                }
                let groups = model.dshModels?.groups ?? []
                if groups.isEmpty {
                    Section {
                        if model.dshErrors["models"] == nil {
                            LoadingRow("正在读取模型目录…")
                        } else {
                            EmptyStateView("未获取到模型目录", systemImage: "cpu", description: "无法读取 DSH 模型目录。")
                        }
                    }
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
                                                Text("上下文 \(cw)").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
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
                    }
                }
            }
            .navigationTitle("会话模型")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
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
                Text("任务").tag(0)
                Text("文件").tag(1)
                Text("会话").tag(2)
                Text("更多").tag(3)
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
                    .toolbar { ToolbarItem(placement: .primaryAction) { Button("关闭") { showFileBrowser = false } } }
            }
        }
    }

    private var macStatusStrip: some View {
        VStack(spacing: NexusSpace.xs) {
            HStack(spacing: NexusSpace.sm) {
                Circle().fill(model.macStatus?.online == true ? Color.nexusSuccess : Color.nexusTextTertiary).frame(width: 8, height: 8)
                Text("DSH Mac").font(NexusFont.footnote.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
                StatusPill(model.macStatus?.online == true ? "在线" : "离线", tone: model.macStatus?.online == true ? .success : .neutral)
                if model.macStatus?.bridge?.ok == true { StatusPill("桥接正常", tone: .success) }
                if model.macStatus?.dsh?.running == true { StatusPill("DSH 运行", tone: .success) }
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
            }
            Section("新建任务") {
                TextField("任务内容", text: $model.macNewTaskPrompt, axis: .vertical)
                    .lineLimit(2...6)
                VStack(alignment: .leading, spacing: NexusSpace.xs) {
                    Text("工作目录（可选）").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                    TextField("例如 ~/Projects/nexus", text: $model.macNewTaskCwd)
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
                        Text("关联会话：\(sid)").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                        Spacer()
                        Button("取消关联") { model.macNewTaskSessionId = nil }.font(NexusFont.caption)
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
                        Text("创建任务")
                    }
                    .frame(maxWidth: .infinity)
                }
                .disabled(model.macCreatingTask || model.macNewTaskPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Section {
                if model.macTasks.isEmpty {
                    EmptyStateView("没有 Mac 任务", systemImage: "laptopcomputer", description: "创建一个任务后，执行过程与实时事件会出现在这里。")
                }
                ForEach(model.macTasks) { t in
                    Button {
                        selectedTask = MacTaskSelection(id: t.id)
                        Task { await model.loadMacTaskDetail(t.id) }
                    } label: {
                        VStack(alignment: .leading, spacing: NexusSpace.xs) {
                            HStack(spacing: NexusSpace.xs) {
                                Text(t.title ?? t.id).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                StatusPill(t.status ?? "未知", tone: NexusTone.status(t.status))
                                Spacer()
                            }
                            if let p = t.prompt, !p.isEmpty {
                                Text(p).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).lineLimit(2)
                            }
                            Text("\(nexusTimeAgo(t.created_at))\(t.cwd.map { " · \($0)" } ?? "")\(t.exit_code.map { " · 退出码 \($0)" } ?? "")")
                                .font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary).lineLimit(1)
                            if let e = t.error, !e.isEmpty {
                                Text(e).font(NexusFont.caption2).foregroundStyle(Color.nexusDanger).lineLimit(2)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("任务")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.nexusBackground)
        .refreshable { await model.refreshMacTasks() }
    }

    private var filesSegment: some View {
        List {
            if let err = model.macErrors["workspaces"] {
                Section { ErrorBanner(err) { Task { await model.refreshDshMac() } } }
            }
            Section("工作空间") {
                if model.macWorkspaces.isEmpty {
                    EmptyStateView("未获取到工作空间", systemImage: "folder", description: "Mac 桥未返回白名单工作空间。")
                } else {
                    ForEach(model.macWorkspaces, id: \.path) { w in
                        HStack(spacing: NexusSpace.sm) {
                            VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                Text(w.title ?? w.path).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                                Text(w.path).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                                if w.exists == false {
                                    Text("目录不存在").font(NexusFont.caption2).foregroundStyle(Color.nexusWarning)
                                }
                            }
                            Spacer()
                            Button("浏览") {
                                browsePath = w.path
                                showFileBrowser = true
                            }
                            .font(NexusFont.caption)
                            .disabled(w.exists == false)
                        }
                    }
                }
            }
            Section {
                Text(" Mac 文件操作仅限白名单根目录，拒绝隐藏文件与凭据目录；上传默认写入 ~/Downloads/nexus-inbox/。")
                    .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.nexusBackground)
        .refreshable { await model.refreshDshMac() }
    }

    private var sessionsSegment: some View {
        List {
            if let err = model.macErrors["sessions"] {
                Section { ErrorBanner(err) { Task { await model.refreshDshMac() } } }
            }
            if let note = model.macNote {
                Section { Text(note).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary) }
            }
            Section("DSH Mac 持久化会话（只读）") {
                if model.macSessions.isEmpty {
                    EmptyStateView("没有会话", systemImage: "bubble.left", description: "未读取到 Mac 上的 DSH 持久化会话。")
                } else {
                    ForEach(model.macSessions) { s in
                        VStack(alignment: .leading, spacing: NexusSpace.xs) {
                            HStack(spacing: NexusSpace.xs) {
                                Text(s.title ?? s.id).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                Spacer()
                                Button("用此会话建任务") {
                                    model.macNewTaskSessionId = s.id
                                    if let cwd = s.cwd, !cwd.isEmpty { model.macNewTaskCwd = cwd }
                                    mode = 0
                                }
                                .font(NexusFont.caption)
                            }
                            Text("\(nexusTimeAgo(s.updated_at))\(s.cwd.map { " · \($0)" } ?? "")\(s.source.map { " · \($0)" } ?? "")")
                                .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.nexusBackground)
        .refreshable { await model.refreshDshMac() }
    }

    private var moreSegment: some View {
        List {
            Section("状态") {
                KeyValueRow("主机", model.macStatus?.host)
                KeyValueRow("系统", model.macStatus?.os)
                KeyValueRow("桥接", model.macStatus?.bridge?.ok == true ? "正常\(model.macStatus?.bridge?.version.map { " · v\($0)" } ?? "")" : "异常")
                KeyValueRow("DSH", model.macStatus?.dsh?.running == true ? "运行中\(model.macStatus?.dsh?.version.map { " · \($0)" } ?? "")" : "未运行")
                KeyValueRow("Codex", model.macStatus?.codex?.version)
                KeyValueRow("工作空间", model.macStatus?.workspaces_count.map { "\($0)" } ?? "未获取到")
            }
            Section("能力") {
                let caps = model.macStatus?.capabilities ?? []
                if caps.isEmpty {
                    Text("未获取到能力清单").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                } else {
                    ForEach(caps) { cap in
                        VStack(alignment: .leading, spacing: NexusSpace.xs) {
                            HStack(spacing: NexusSpace.xs) {
                                Text(cap.name ?? "能力").font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                                StatusPill(cap.available == true ? "可用" : "不可用", tone: cap.available == true ? .success : .warning)
                            }
                            if let d = cap.detail, !d.isEmpty {
                                Text(d).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                            }
                            if cap.available != true {
                                Text("原因：\(cap.reason?.isEmpty == false ? (cap.reason ?? "") : "服务端未说明原因")")
                                    .font(NexusFont.caption2).foregroundStyle(Color.nexusWarning)
                            }
                        }
                    }
                }
            }
            Section("定时任务") {
                if let err = model.macErrors["schedules"] {
                    ErrorBanner(err)
                }
                if model.macSchedules.isEmpty {
                    Text("未获取到 Mac 定时任务").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                } else {
                    ForEach(Array(model.macSchedules.enumerated()), id: \.offset) { _, item in
                        VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                            HStack(spacing: NexusSpace.xs) {
                                Text(item.name ?? "定时任务").font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                                StatusPill(item.status ?? "未知", tone: NexusTone.status(item.status))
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
            Section("模型") {
                if let err = model.macErrors["models"] {
                    ErrorBanner(err)
                }
                KeyValueRow("默认模型", model.macModels?.`default`)
                if let note = model.macModels?.note, !note.isEmpty {
                    Text(note).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                }
                let ms = model.macModels?.models ?? []
                if ms.isEmpty {
                    Text("未获取到模型列表").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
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
            Section {
                Button {
                    Task { await model.refreshDshMac() }
                } label: {
                    HStack {
                        if model.macLoading { ProgressView().controlSize(.small) }
                        Text("刷新 Mac 数据")
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.nexusBackground)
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

    private struct Origin:Hashable {let server:String;let login:String;let task:String}
    @State private var bound:Origin?
    @State private var shown:Origin?
    @State private var receipt:MacTaskDetail?
    @State private var fetched=false
    @State private var readKey=UUID()
    @State private var reload=0
    @State private var staged:Origin?
    @State private var busy=false
    @State private var requested=false
    @State private var note:String?
    @State private var pollNote:String?
    private var origin:Origin?{
        guard model.authenticated,!model.locked,let login=model.cookie,!login.isEmpty,
              (1...64).contains(taskId.utf8.count),taskId.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0==45 || $0==95 }) else{return nil}
        return Origin(server:model.serverURL,login:login,task:taskId)
    }
    private var detail:MacTaskDetail?{
        guard let origin, bound==origin, shown==origin,receipt?.task?.id==origin.task else{return nil}
        return receipt
    }
    private var task:MacTaskItem?{detail?.task}
    private var cancellable:Bool {
        guard !busy,!requested,actionError==nil,let state=task?.status?.lowercased() else{return false}
        return ["queued","pending","running","started","in_progress"].contains(state)
    }

    var body: some View {
        NavigationStack {
            List {
                if let err=actionError,origin==bound {
                    Section { ErrorBanner(err) { reload+=1 } }
                }
                if let note,origin==bound {Section {Text(note)}}
                if let pollNote,origin==bound {Section {Text(pollNote).font(.footnote)}}
                if let t = task {
                    Section("任务") {
                        KeyValueRow("标题", t.title)
                        KeyValueRow("提示词", t.prompt)
                        HStack {
                            Text("状态").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                            Spacer()
                            StatusPill(t.status ?? "未知", tone: NexusTone.status(t.status))
                        }
                        KeyValueRow("工作目录", t.cwd)
                        KeyValueRow("创建时间", nexusClock(t.created_at))
                        KeyValueRow("开始时间", nexusClock(t.started_at))
                        KeyValueRow("结束时间", nexusClock(t.finished_at))
                        KeyValueRow("退出码", t.exit_code.map { "\($0)" } ?? "未获取到")
                        if let e = t.error, !e.isEmpty {
                            KeyValueRow("错误", e)
                        }
                        if let out = t.output_excerpt, !out.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                Text(out).font(NexusFont.monoSmall).textSelection(.enabled).padding(NexusSpace.md)
                            }
                            .background(Color.nexusCodeBackground)
                            .clipShape(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous))
                        }
                    }
                    if cancellable {
                        Section {
                            Button(role: .destructive) { staged=origin;confirmCancel=true } label: {
                                Label("取消任务", systemImage: "stop.circle")
                            }
                        }
                    }
                } else if origin==nil || (bound != nil && bound != origin) {
                    Section {Text("登录、服务器或任务来源已变，请关闭后重新打开。")}
                } else if !fetched {
                    Section { LoadingRow("正在读取任务…") }
                }
                Section("实时事件") {
                    let events = detail?.events ?? []
                    if events.isEmpty {
                        Text("未获取到事件").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                    } else {
                        ForEach(Array(events.enumerated()), id: \.offset) { _, ev in
                            VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                HStack(spacing: NexusSpace.xs) {
                                    if let seq = ev.seq {
                                        Text("#\(seq)").font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                                    }
                                    Text(ev.type ?? "事件").font(NexusFont.caption.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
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
            }
            .navigationTitle("Mac 任务")
            .toolbar { ToolbarItem(placement: .primaryAction) { Button("关闭") { dismiss() } } }
            .task(id:reload) {
                guard let expected=origin else {return}
                if bound == nil {bound=expected}
                guard bound==expected else {return}
                let key=UUID();readKey=key;pollNote=nil
                for tick in 0..<36 {
                    guard !Task.isCancelled, origin==expected,readKey==key else{return}
                    if tick>0 {
                        do {try await Task.sleep(nanoseconds:UInt64(min(15,2+tick))*1_000_000_000)} catch {return}
                    }
                    guard await read(expected,key:key) else{return}
                    guard let status=task?.status, isActive(status) else{return}
                }
                if origin==expected && readKey==key {pollNote="已暂停自动刷新，下拉可重新读取。"}
            }
            .refreshable {reload+=1}
            .onChange(of:origin){ value in
                if bound != value {readKey=UUID();receipt=nil;shown=nil;staged=nil;confirmCancel=false;actionError=nil;note=nil;pollNote=nil}
            }
            .confirmationDialog("向这个 Mac 任务发送取消请求？",isPresented:$confirmCancel,titleVisibility:.visible) {
                Button("发送取消请求",role:.destructive){let expected=staged;Task{await stop(expected)}}
                Button("返回",role:.cancel){staged=nil}
            } message:{Text("节点接单不代表任务已经停止，以之后读取的任务状态为准。")}
        }
    }
    private func read(_ expected:Origin,key:UUID) async -> Bool {
        guard origin==expected,bound==expected,readKey==key else{return false}
        do {
            let fresh:MacTaskDetail=try await model.client.decode(MacTaskDetail.self,path:"api/dsh-mac/tasks/\(expected.task)?after=0")
            guard !Task.isCancelled,origin==expected,readKey==key else{return false}
            fetched=true
            guard fresh.task?.id==expected.task else{receipt=nil;shown=nil;actionError="节点未返回所选任务。";return false}
            receipt=fresh;shown=expected;actionError=nil
            if requested,let status=fresh.task?.status,!isActive(status){note="已核对节点最终状态：\(status)"}
            return true
        } catch {
            guard !Task.isCancelled,origin==expected,readKey==key else{return false}
            fetched=true
            if let api=error as? APIError,let code=api.statusCode,[401,403,404].contains(code){receipt=nil;shown=nil;if code==401{model.handleUnauthorized()}}
            actionError=receipt==nil ? "无法读取任务，请重试。" : "刷新失败，显示的是上次读取的状态。"
            return false
        }
    }
    private func stop(_ expected:Origin?) async {
        guard let expected,origin==expected,bound==expected,shown==expected,cancellable else{return}
        staged=nil;busy=true;requested=true
        defer {if origin==expected {busy=false}}
        do {
            let reply:NexusTaskStopReply=try await model.client.decode(NexusTaskStopReply.self,path:"api/dsh-mac/tasks/\(expected.task)/cancel",method:"POST",body:Data("{}".utf8))
            guard origin==expected else{return}
            if reply.accepted(for:.macTask) {note="已收到取消请求；尚未确认停止。"}
            else {requested=false;note="节点未接受取消请求。"}
        } catch {
            guard origin==expected else{return}
            note="未确认取消回执，请先核对任务状态，不会自动重发。"
        }
        reload+=1
    }
}
