import SwiftUI

struct ProjectsView: View {
    @ObservedObject var model: AppModel
    @State private var query = ""
    @State private var statusFilter = "all"
    @State private var archivedShelf = false
    @ObservedObject private var shelf=NexusProjectShelf.shared
    private func shelfEntry(_ project:ProjectV2)->NexusProjectShelf.Entry {
        shelf.entry(shelf.key(server:model.serverURL,project:project.id))
    }

    private var statuses: [String] {
        Array(Set(model.projectsV2.compactMap { $0.status }.filter { !$0.isEmpty })).sorted()
    }
    private var projects: [ProjectV2] {
        // Preserve the server ordering within each group, not random dictionary order.
        let visible=ProjectV2Filter.filter(model.projectsV2,query:query,status:statusFilter=="all" ? nil:statusFilter)
            .filter {shelfEntry($0).archived==archivedShelf}
        return visible.filter{shelfEntry($0).pinned}+visible.filter{!shelfEntry($0).pinned}
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { RepositoryHub(model: model) } label: {
                        HStack(spacing: NexusSpace.md) {
                            Image(systemName: "arrow.triangle.branch").font(.system(size: 23, weight: .medium))
                                .foregroundStyle(Color.nexusAccent).frame(width: 44, height: 44)
                                .background(Color.nexusAccent.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            VStack(alignment: .leading, spacing: NexusSpace.xs) {
                                Text("GitHub 工程").font(NexusFont.headline)
                                Text("跨设备会话、任务、提交与文档").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                            }
                        }.padding(.vertical, NexusSpace.xs)
                    }.accessibilityIdentifier("projects.github")
                }
                if let err = model.projectsV2Error {
                    Section { ErrorBanner(err) { Task { await model.refreshProjectsV2() } } }
                }
                Section {
                    HStack(spacing: NexusSpace.sm) {
                        NexusGlyph(symbol: "magnifyingglass", size: 18).foregroundStyle(Color.nexusTextSecondary)
                        TextField("搜索项目、目标、能力、问题", text: $query).autocorrectionDisabled()
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                NexusControlIcon(symbol: "xmark.circle.fill", size: 17).foregroundStyle(Color.nexusTextSecondary)
                            }
                            .buttonStyle(NexusPressStyle()).accessibilityLabel("清空工程搜索")
                        }
                    }.padding(.horizontal, NexusSpace.sm).frame(minHeight: 44).nexusGlass(radius: 18)
                    Picker("本机工程列表",selection:$archivedShelf) {
                        Text("工程").tag(false);Text("本机归档").tag(true)
                    }.pickerStyle(.segmented)
                    HStack(spacing: NexusSpace.sm) {
                        Menu {
                            Button("全部状态") { statusFilter = "all" }
                            ForEach(statuses, id: \.self) { s in
                                Button(s) { statusFilter = s }
                            }
                        } label: {
                            HStack(spacing: NexusSpace.xs) {
                                Image(systemName: "line.3.horizontal.decrease.circle")
                                Text(statusFilter == "all" ? "全部状态" : statusFilter)
                                NexusGlyph(symbol: "chevron.down", size: 13)
                            }
                            .font(NexusFont.callout.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
                        }.accessibilityLabel("筛选工程状态")
                        Spacer()
                        Text("\(projects.count) 个工程").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                        Button { Task { await model.refreshProjectsV2() } } label: {
                            NexusControlIcon(symbol: "arrow.clockwise", size: 17)
                        }
                        .buttonStyle(NexusPressStyle()).accessibilityLabel("刷新工程")
                    }
                }
                if model.projectsV2.isEmpty && model.projectsV2Error == nil {
                    Section {
                        if model.projectsV2Error == nil && model.booting {
                            LoadingRow("正在读取工程档案…")
                        } else {
                            EmptyStateView("没有工程档案", systemImage: "square.stack.3d.up", description: "服务端未返回工程列表，下拉刷新重试。")
                        }
                    }
                } else if projects.isEmpty {
                    Section {
                        EmptyStateView("没有匹配的工程", systemImage: "magnifyingglass", description: archivedShelf ? "这里只显示你在本机归档的工程；不会删除服务器工程。" : "调整搜索词或状态筛选，也可查看本机归档。")
                    }
                } else {
                    Section(archivedShelf ? "本机归档" : "工程 · 置顶在前") {
                        ForEach(projects) { p in
                            let entry=shelfEntry(p)
                            NavigationLink {
                                ProjectDetailV2View(model: model, projectId: p.id)
                            } label: {
                                ProjectV2Row(project:p,symbol:entry.symbol ?? "folder",pinned:entry.pinned)
                            }.contextMenu { NexusProjectShelfActions(model:model,shelf:shelf,project:p.id,server:model.serverURL,login:model.cookie) }
                        }
                    }
                }
            }
            .nexusGroupedList()
            .nexusNavigationSurface()
            .navigationTitle("工程")
            .nexusGlobalToolbar(model)
            .refreshable { await model.refreshProjectsV2() }
            .task { await model.refreshProjectsV2() }
        }
    }
}

struct ProjectV2Row: View {
    let project: ProjectV2
    var symbol:String = "folder"
    var pinned=false
    @AppStorage("nexus.displayDensity") private var densityValue = 1
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var density: NexusDisplayDensity { .resolve(densityValue, accessibility: dynamicTypeSize.isAccessibilitySize) }

    var body: some View {
        HStack(alignment: .top, spacing: NexusSpace.md) {
            NexusGlyph(symbol:symbol,size:20)
                .foregroundStyle(Color.nexusAccent)
                .frame(width: 42, height: 42)
                .background(Color.nexusAccent.opacity(0.09), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: NexusSpace.sm) {
                HStack(alignment: .firstTextBaseline, spacing: NexusSpace.xs) {
                    Text(project.displayName).font(NexusFont.headline).foregroundStyle(Color.nexusTextPrimary)
                        .lineLimit(2).layoutPriority(1)
                    Spacer(minLength: 0)
                    if pinned {Image(systemName:"pin.fill").font(.caption).foregroundStyle(Color.nexusAccent).accessibilityLabel("本机置顶")}
                    if let status = project.status, !status.isEmpty { StatusPill(status, tone: NexusTone.status(status)) }
                }
                if let goal = project.goal, !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(goal).font(NexusFont.callout).foregroundStyle(Color.nexusTextSecondary).lineLimit(2)
                }
                if let stage = project.stage, !stage.isEmpty {
                    Label(stage, systemImage: "flag").font(NexusFont.caption.weight(.medium)).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: NexusSpace.sm) { metadata }
                    VStack(alignment: .leading, spacing: NexusSpace.xs) { metadata }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, density.rowPadding)
        .frame(minHeight: NexusRadius.control, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var metadata: some View {
        if let priority = project.priority, !priority.isEmpty { Text("优先级 \(priority)").font(NexusFont.caption).foregroundStyle(Color.nexusTextTertiary) }
        if let updated = project.updated, !updated.isEmpty { Text("更新 \(updated)").font(NexusFont.caption).foregroundStyle(Color.nexusTextTertiary).lineLimit(1) }
    }

    private func names(_ list: [String?]?) -> String? {
        let items = (list ?? []).compactMap { $0 }.filter { !$0.isEmpty }
        return items.isEmpty ? nil : items.joined(separator: "、")
    }

    private func dimension(_ label: String, _ value: String?) -> some View {
        HStack(alignment: .top, spacing: NexusSpace.sm) {
            Text(label).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary).frame(width: 40, alignment: .leading)
            Text(nexusOrMissing(value)).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ProjectDetailV2View: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    @ObservedObject private var shelf=NexusProjectShelf.shared
    let projectId: String
    @State private var detail: ProjectV2Detail?
    @State private var error: String?
    @State private var loading = true
    @State private var pane = 0
    @State private var selectedDeliverable: SelectedDeliverable?

    private struct Scope:Hashable { let server:String; let login:String; let project:String }
    private var scope:Scope? {
        guard model.authenticated, !model.locked, let login=model.cookie, !login.isEmpty else { return nil }
        return Scope(server:model.serverURL,login:login,project:projectId)
    }
    @State private var displayed:Scope?
    @State private var request:UUID?
    private var project:ProjectV2? {
        guard let scope, displayed == scope, detail?.project?.id == scope.project else { return nil }
        return detail?.project
    }

    var body: some View {
        List {
            if let err = error {
                Section { ErrorBanner(err) { Task { await load(force: true) } } }
            }
            if project == nil && loading {
                Section { LoadingRow("正在读取工程详情…") }
            }
            if let p = project {
                headerSection(p)
                Picker("工程内容",selection:$pane) {
                    Text("概览").tag(0); Text("任务").tag(1); Text("文件").tag(2); Text("对话").tag(3); Text("记录").tag(4)
                }.pickerStyle(.segmented)
                if pane == 0 { sevenSections(p) }
                if pane == 4 { evidenceSection(p); secondarySection(p) }
                if pane == 2 {
                Section("文字资料") {
                    NavigationLink { NexusDocumentsView(model:model,projectScope:projectId) } label: {
                        Label("本机文字资料",systemImage:"doc.text")
                    }.accessibilityIdentifier("project.localTextAssets")
                }
                Section("图片资料") {
                    NavigationLink { NexusProjectImagesView(model: model, projectID: projectId) } label: {
                        Label("工程图片资产", systemImage: "photo.on.rectangle.angled")
                    }.accessibilityIdentifier("project.imageAssets")
                }
                if let md = detail?.project_md, !md.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section("工程文档（PROJECT.md）") {
                        MarkdownText(md)
                    }
                }
                }
                if pane == 3 { relatedSessionsSection }
                if pane == 1 {
                    if let origin=displayed, origin==scope {
                        Section("工程操作"){
                            NavigationLink {
                                NexusProjectDispatchView(model:model,project:p,server:origin.server,login:origin.login)
                            } label: { Label("从工程派发到 DSH Mac",systemImage:"paperplane") }
                            .accessibilityIdentifier("project.dispatch")
                        }
                    }
                    relatedTasksSection
                }
                if let src = p.source, !src.isEmpty {
                    Section {
                        KeyValueRow("来源", src)
                        if let f = detail?.fetched_at { KeyValueRow("读取时间", nexusClock(f)) }
                    }
                }
            } else if error == nil && !loading {
                Section {
                    EmptyStateView("工程不存在", systemImage: "questionmark.circle", description: "服务端未返回该工程。")
                }
            }
        }
        .nexusGroupedList()
        .nexusNavigationSurface()
        .navigationTitle("工程详情")
        .refreshable { await load(force: true) }
        .task(id:scope) {
            request=nil; displayed=nil; detail=nil; error=nil; selectedDeliverable=nil
            await load(force:true)
        }
        .sheet(item: $selectedDeliverable) { sel in
            DeliverablePreviewSheet(selection: sel)
        }
    }

    private func headerSection(_ p: ProjectV2) -> some View {
        Section {
            VStack(alignment: .leading, spacing: NexusSpace.md) {
                HStack(spacing: NexusSpace.sm) {
                    NexusGlyph(symbol:shelf.entry(shelf.key(server:model.serverURL,project:p.id)).symbol ?? "folder",size:24).foregroundStyle(Color.nexusAccent)
                    Text(p.id).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextSecondary).textSelection(.enabled)
                    Spacer(minLength: 0)
                    StatusPill(p.status ?? "未获取到", tone: NexusTone.status(p.status))
                }
                Menu {NexusProjectShelfActions(model:model,shelf:shelf,project:p.id,server:model.serverURL,login:model.cookie)}
                    label:{Label("本机显示与归档",systemImage:"slider.horizontal.3")}
                Text(p.displayName).font(NexusFont.title).foregroundStyle(Color.nexusTextPrimary)
                if let goal = p.goal, !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(goal).font(NexusFont.body).foregroundStyle(Color.nexusTextPrimary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("尚未获取工程目标").font(NexusFont.callout).foregroundStyle(Color.nexusTextSecondary)
                }
                if let stage = p.stage, !stage.isEmpty { Label(stage, systemImage: "flag").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary) }
                if let priority = p.priority, !priority.isEmpty { Label("优先级 \(priority)", systemImage: "exclamationmark.circle").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary) }
                if let updated = p.updated, !updated.isEmpty { Text("更新 \(updated)").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary) }
                if let aliases = p.aliases, !aliases.isEmpty { KeyValueRow("别名", aliases.joined(separator: "、")) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: NexusSpace.sm)], spacing: NexusSpace.sm) {
                    NexusMetricTile(label: "能力", value: p.capabilities?.count, symbol: "sparkles", tone: .info)
                    NexusMetricTile(label: "资产", value: p.assets?.count, symbol: "shippingbox", tone: .neutral)
                    NexusMetricTile(label: "成果", value: p.outcomes?.count, symbol: "checkmark.seal", tone: .success)
                    NexusMetricTile(label: "问题", value: p.issues?.count, symbol: "exclamationmark.circle", tone: .warning)
                }
            }.padding(.vertical, NexusSpace.sm)
        }
    }

    @ViewBuilder
    private func sevenSections(_ p: ProjectV2) -> some View {
        Section("能力") {
            let items = p.capabilities ?? []
            if items.isEmpty {
                Text("未获取到").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(items) { item in
                    capabilityRow(name: item.name, detail: item.detail, evidence: item.evidence)
                }
            }
        }
        Section("资产") {
            let items = p.assets ?? []
            if items.isEmpty {
                Text("未获取到").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        HStack(spacing: NexusSpace.xs) {
                            Text(item.name ?? "资产").font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                            if let kind = item.kind, !kind.isEmpty { StatusPill(kind, tone: .neutral) }
                        }
                        if let loc = item.location, !loc.isEmpty { evidenceLine(loc) }
                        if let ev = item.evidence, !ev.isEmpty { evidenceLine(ev) }
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
        }
        Section("成果") {
            let items = p.outcomes ?? []
            if items.isEmpty {
                Text("未获取到").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        Text(item.name ?? "成果").font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                        if let ev = item.evidence, !ev.isEmpty { evidenceLine(ev) }
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
        }
        Section("问题") {
            let items = p.issues ?? []
            if items.isEmpty {
                Text("未获取到").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        Text(item.title ?? "问题").font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                        if let d = item.detail, !d.isEmpty {
                            Text(d).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                        }
                        if let ev = item.evidence, !ev.isEmpty { evidenceLine(ev) }
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
        }
        Section("下一步") {
            let items = p.next_actions ?? []
            if items.isEmpty {
                Text("未获取到").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        Text(item.action ?? "下一步").font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                        if let ev = item.evidence, !ev.isEmpty { evidenceLine(ev) }
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
        }
    }

    private func capabilityRow(name: String?, detail: String?, evidence: String?) -> some View {
        VStack(alignment: .leading, spacing: NexusSpace.xxs) {
            Text(name ?? "能力").font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
            if let d = detail, !d.isEmpty {
                Text(d).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).lineLimit(4)
            }
            if let ev = evidence, !ev.isEmpty { evidenceLine(ev) }
        }
        .padding(.vertical, NexusSpace.xxs)
    }

    private func evidenceLine(_ text: String) -> some View {
        VStack(alignment:.leading,spacing:NexusSpace.xxs) {
            if NexusEvidenceLink.webURL(text) != nil { NexusEvidenceLink(raw:text) }
            HStack(alignment: .top, spacing: NexusSpace.xs) {
            Text(text).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextTertiary).lineLimit(3)
            Spacer(minLength: 0)
                CopyButton(text, label: "复制")
            }
        }
    }

    private func evidenceSection(_ p: ProjectV2) -> some View {
        Section("证据路径") {
            let items = p.evidence ?? []
            if items.isEmpty {
                Text("未获取到").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(items) { ev in
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        if let label = ev.label, !label.isEmpty {
                            Text(label).font(NexusFont.caption.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
                        }
                        if let path = ev.path, !path.isEmpty {
                            CopyablePathRow(path: path)
                        }
                        if let url = ev.url, !url.isEmpty {
                            HStack(spacing: NexusSpace.sm) {
                                NexusEvidenceLink(raw:url)
                                CopyButton(url, label: "复制链接")
                            }
                        }
                    }
                }
            }
        }
    }

    private func secondarySection(_ p: ProjectV2) -> some View {
        Section("二级追溯") {
            let git = p.secondary?.git ?? []
            if !git.isEmpty {
                Text("Git 提交").font(NexusFont.caption.weight(.semibold)).foregroundStyle(Color.nexusTextSecondary)
                ForEach(git) { c in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        Text(c.subject ?? "提交").font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary).lineLimit(2)
                        HStack(spacing: NexusSpace.xs) {
                            Text(c.hash ?? "未获取到").font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextSecondary)
                            Text("· \(nexusTimeAgoValue(c.at))").font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                        }
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
            let docs = p.secondary?.docs ?? []
            if !docs.isEmpty {
                Text("文档").font(NexusFont.caption.weight(.semibold)).foregroundStyle(Color.nexusTextSecondary).padding(.top, NexusSpace.xs)
                ForEach(docs) { d in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        Text(d.title ?? "文档").font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary)
                        if let path = d.path, !path.isEmpty { evidenceLine(path) }
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
            if git.isEmpty && docs.isEmpty {
                Text("未获取到").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            }
        }
    }

    private var relatedSessionsSection: some View {
        Section("相关会话") {
            let sessions = detail?.related_sessions ?? []
            if sessions.isEmpty {
                Text("未获取到").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(Array(sessions.enumerated()),id: \.offset) { _, s in
                    if let target=relatedSessionTarget(s) {
                    let permitted = model.chatPrivacyTargetPermits(target)
                    Button {
                        Task {
                            guard scope != nil, displayed == scope, model.chatPrivacyTargetPermits(target) else { return }
                            model.pendingTarget=nil; model.showOpsCenter=false; model.showFeatureHub=false; model.quick=false
                            await model.openSessionTarget(target)
                        }
                    } label: {
                        HStack(spacing: NexusSpace.sm) {
                            VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                Text(permitted ? (s.title ?? "未命名会话") : "受保护会话").font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                if permitted {
                                    Text("\(model.agentName(target.agent ?? "")) · \(nexusTimeAgo(s.updated_at))")
                                        .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                                } else { Label("解锁后查看", systemImage: "lock").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary) }
                            }
                            Spacer()
                            if permitted { Text("打开").font(NexusFont.caption).foregroundStyle(Color.nexusAccent) }
                        }
                    }
                    .buttonStyle(.plain).disabled(!permitted)
                    } else { Label("会话来源或标识未确认，不能打开",systemImage:"link.badge.plus").font(NexusFont.caption) }
                }
            }
        }
    }

    private func relatedSessionTarget(_ s:SessionItem) -> NexusTarget? {
        guard let agent=s.agent, !s.id.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
        let providerID=agent.hasPrefix("provider:") ? String(agent.dropFirst(9)) : agent
        guard ["hermes","dot","dsh","codex"].contains(agent) || model.providers.contains(where:{$0.id==providerID && !providerID.isEmpty}) else { return nil }
        return NexusTarget(type:"session",id:s.id,agent:agent)
    }

    private var relatedTasksSection: some View {
        Section("相关任务") {
            let tasks = detail?.related_tasks ?? []
            if tasks.isEmpty {
                Text("未获取到").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(Array(tasks.enumerated()), id: \.offset) { _, t in
                    if let parsed = parseRelatedTask(t), let agent=parsed.target.agent {
                        NavigationLink {
                            TaskDetailV2View(model:model,agent:agent,taskId:parsed.target.id)
                        } label: {
                            HStack(spacing: NexusSpace.sm) {
                                VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                    Text(parsed.title).font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                    Text("\(parsed.target.agent ?? "") · \(parsed.target.id)")
                                        .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                                }
                                Spacer()
                                Text("查看").font(NexusFont.caption).foregroundStyle(Color.nexusAccent)
                            }
                        }
                        .buttonStyle(.plain)
                    } else { Label("任务来源或标识未确认，不能打开",systemImage:"link.badge.plus").font(NexusFont.caption) }
                }
            }
        }
    }

    private func parseRelatedTask(_ v: JSONValue) -> (title: String, target: NexusTarget)? {
        guard let obj = v.objectValue else { return nil }
        let id = obj["id"]?.stringValue ?? ""
        guard !id.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, let agent=obj["agent"]?.stringValue, !agent.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
        let title = obj["title"]?.stringValue ?? obj["goal"]?.stringValue ?? id
        return (title, NexusTarget(type: "task", id: id, agent: agent))
    }

    private func load(force:Bool) async {
        guard let expected=scope else { loading=false; return }
        let id=UUID(); request=id; loading=true
        let r=await model.projectDetailV2(projectId, force:force)
        guard !Task.isCancelled, scope==expected, request==id else { return }
        loading=false; request=nil
        if let d=r.detail, d.project?.id==expected.project { detail=d; displayed=expected }
        else { detail=nil; displayed=nil }
        if let reason=r.error {
            error=(project == nil ? "" : "显示上次读取的工程，未刷新。") + reason
        } else { error=nil }
    }
}
