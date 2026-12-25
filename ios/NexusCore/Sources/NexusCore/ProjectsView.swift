import SwiftUI
import NexusDesignTokens

struct ProjectsView: View {
    @ObservedObject var model: AppModel
    @State private var query = ""
    @State private var statusFilter = "all"

    private var statuses: [String] {
        Array(Set(model.projectsV2.compactMap { $0.status }.filter { !$0.isEmpty })).sorted()
    }
    private var projects: [ProjectV2] {
        ProjectV2Filter.filter(model.projectsV2, query: query, status: statusFilter == "all" ? nil : statusFilter)
    }

    var body: some View {
        List {
                if let err = model.projectsV2Error {
                    Section { ErrorBanner(err) { Task { await model.refreshProjectsV2() } } }
                    .listRowBackground(Color.clear)
                }
                Section {
                    HStack(spacing: NexusSpace.sm) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Color.nexusTextTertiary)
                        TextField(CoreL10n.string("搜索项目、目标、能力、问题"), text: $query).autocorrectionDisabled()
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(Color.nexusTextTertiary)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    HStack(spacing: NexusSpace.sm) {
                        Menu {
                            Button(CoreL10n.string("全部状态")) { statusFilter = "all" }
                            ForEach(statuses, id: \.self) { s in
                                Button(s) { statusFilter = s }
                            }
                        } label: {
                            HStack(spacing: NexusSpace.xs) {
                                Image(systemName: "line.3.horizontal.decrease.circle")
                                Text(statusFilter == "all" ? CoreL10n.string("全部状态") : statusFilter)
                                Image(systemName: "chevron.down").font(.caption2)
                            }
                            .font(NexusFont.caption)
                        }
                        Spacer()
                        Button { Task { await model.refreshProjectsV2() } } label: {
                            Image(systemName: "arrow.clockwise").font(.caption)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .listRowBackground(Color.clear)
                if model.projectsV2.isEmpty && model.projectsV2Error == nil {
                    Section {
                        if model.projectsV2Error == nil && model.booting {
                            LoadingRow(CoreL10n.string("正在读取工程档案…"))
                        } else {
                            EmptyStateView(CoreL10n.string("没有工程档案"), systemImage: "square.stack.3d.up", description: CoreL10n.string("服务端未返回工程列表，下拉刷新重试。"))
                        }
                    }
                    .listRowBackground(Color.clear)
                } else if projects.isEmpty {
                    Section {
                        EmptyStateView(CoreL10n.string("没有匹配的工程"), systemImage: "magnifyingglass", description: CoreL10n.string("调整搜索词或状态筛选。"))
                    }
                    .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(projects) { p in
                            NavigationLink {
                                ProjectDetailV2View(model: model, projectId: p.id)
                            } label: {
                                ProjectV2Row(project: p)
                            }
                        }
                    } header: {
                        NexusGlassSectionHeader(CoreL10n.string("工程"), style: .compact)
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(NexusBackdrop())
            .navigationTitle(CoreL10n.string("工程"))
            .nexusGlobalToolbar(model)
            .refreshable { await model.refreshProjectsV2() }
            .task { await model.refreshProjectsV2() }
    }
}

struct ProjectV2Row: View {
    let project: ProjectV2

    var body: some View {
        VStack(alignment: .leading, spacing: NexusSpace.xs) {
            HStack(alignment: .firstTextBaseline, spacing: NexusSpace.xs) {
                Text(project.displayName).font(NexusFont.headline).foregroundStyle(Color.nexusTextPrimary)
                Spacer(minLength: 0)
                if let s = project.status, !s.isEmpty { StatusPill(s, tone: NexusTone.status(s)) }
            }
            Text(project.goal?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? (project.goal ?? "") : CoreL10n.string("目标：未获取到"))
                .font(NexusFont.footnote)
                .foregroundStyle(Color.nexusTextSecondary)
                .lineLimit(2)
            dimension(CoreL10n.string("能力"), names(project.capabilities?.map { $0.name }))
            dimension(CoreL10n.string("资产"), names(project.assets?.map { $0.name }))
            dimension(CoreL10n.string("阶段"), project.stage ?? project.status)
            dimension(CoreL10n.string("成果"), names(project.outcomes?.map { $0.name }))
            dimension(CoreL10n.string("问题"), names(project.issues?.map { $0.title }))
            dimension(CoreL10n.string("下一步"), names(project.next_actions?.map { $0.action }))
            HStack(spacing: NexusSpace.xs) {
                if let p = project.priority, !p.isEmpty { Text(CoreL10n.format("优先级 %@", String(describing: p))).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary) }
                Spacer()
                if let u = project.updated, !u.isEmpty { Text(CoreL10n.format("更新 %@", String(describing: u))).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary) }
            }
        }
        .padding(.vertical, NexusSpace.xs)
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
    let projectId: String
    @State private var detail: ProjectV2Detail?
    @State private var error: String?
    @State private var loading = true
    @State private var selectedDeliverable: SelectedDeliverable?

    private var project: ProjectV2? {
        detail?.project ?? model.projectsV2.first { $0.id == projectId }
    }

    var body: some View {
        List {
            if let err = error {
                Section { ErrorBanner(err) { Task { await load(force: true) } } }
                .listRowBackground(Color.clear)
            }
            if project == nil && loading {
                Section { LoadingRow(CoreL10n.string("正在读取工程详情…")) }
                .listRowBackground(Color.clear)
            }
            if let p = project {
                headerSection(p)
                sevenSections(p)
                evidenceSection(p)
                secondarySection(p)
                if let md = detail?.project_md, !md.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section(CoreL10n.string("工程文档（PROJECT.md）")) {
                        MarkdownText(md)
                    }
                    .listRowBackground(Color.clear)
                }
                relatedSessionsSection
                relatedTasksSection
                if let src = p.source, !src.isEmpty {
                    Section {
                        KeyValueRow(CoreL10n.string("来源"), src)
                        if let f = detail?.fetched_at { KeyValueRow(CoreL10n.string("读取时间"), nexusClock(f)) }
                    }
                    .listRowBackground(Color.clear)
                }
            } else if error == nil && !loading {
                Section {
                    EmptyStateView(CoreL10n.string("工程不存在"), systemImage: "questionmark.circle", description: CoreL10n.string("服务端未返回该工程。"))
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NexusBackdrop())
        .navigationTitle(project?.displayName ?? projectId)
        .refreshable { await load(force: true) }
        .task { await load(force: false) }
        .sheet(item: $selectedDeliverable) { sel in
            DeliverablePreviewSheet(selection: sel)
        }
    }

    private func headerSection(_ p: ProjectV2) -> some View {
        Section {
            HStack(spacing: NexusSpace.xs) {
                StatusPill(p.status ?? CoreL10n.string("未获取到"), tone: NexusTone.status(p.status))
                if let stage = p.stage, !stage.isEmpty { StatusPill(stage, tone: .accent) }
                if let priority = p.priority, !priority.isEmpty { Text(CoreL10n.format("优先级 %@", String(describing: priority))).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary) }
            }
            KeyValueRow(CoreL10n.string("编号"), p.id)
            KeyValueRow(CoreL10n.string("别名"), (p.aliases ?? []).joined(separator: "、"))
            KeyValueRow(CoreL10n.string("目标"), p.goal)
            KeyValueRow(CoreL10n.string("阶段"), p.stage ?? p.status)
            KeyValueRow(CoreL10n.string("更新"), p.updated)
        }
        .listRowBackground(Color.clear)
    }

    @ViewBuilder
    private func sevenSections(_ p: ProjectV2) -> some View {
        Section(CoreL10n.string("能力")) {
            let items = p.capabilities ?? []
            if items.isEmpty {
                Text(CoreL10n.string("未获取到")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(items) { item in
                    capabilityRow(name: item.name, detail: item.detail, evidence: item.evidence)
                }
            }
        }
        .listRowBackground(Color.clear)
        Section(CoreL10n.string("资产")) {
            let items = p.assets ?? []
            if items.isEmpty {
                Text(CoreL10n.string("未获取到")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        HStack(spacing: NexusSpace.xs) {
                            Text(item.name ?? CoreL10n.string("资产")).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                            if let kind = item.kind, !kind.isEmpty { StatusPill(kind, tone: .neutral) }
                        }
                        if let loc = item.location, !loc.isEmpty { evidenceLine(loc) }
                        if let ev = item.evidence, !ev.isEmpty { evidenceLine(ev) }
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
        }
        .listRowBackground(Color.clear)
        Section(CoreL10n.string("成果")) {
            let items = p.outcomes ?? []
            if items.isEmpty {
                Text(CoreL10n.string("未获取到")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        Text(item.name ?? CoreL10n.string("成果")).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                        if let ev = item.evidence, !ev.isEmpty { evidenceLine(ev) }
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
        }
        .listRowBackground(Color.clear)
        Section(CoreL10n.string("问题")) {
            let items = p.issues ?? []
            if items.isEmpty {
                Text(CoreL10n.string("未获取到")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        Text(item.title ?? CoreL10n.string("问题")).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                        if let d = item.detail, !d.isEmpty {
                            Text(d).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                        }
                        if let ev = item.evidence, !ev.isEmpty { evidenceLine(ev) }
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
        }
        .listRowBackground(Color.clear)
        Section(CoreL10n.string("下一步")) {
            let items = p.next_actions ?? []
            if items.isEmpty {
                Text(CoreL10n.string("未获取到")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        Text(item.action ?? CoreL10n.string("下一步")).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                        if let ev = item.evidence, !ev.isEmpty { evidenceLine(ev) }
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
        }
        .listRowBackground(Color.clear)
    }

    private func capabilityRow(name: String?, detail: String?, evidence: String?) -> some View {
        VStack(alignment: .leading, spacing: NexusSpace.xxs) {
            Text(name ?? CoreL10n.string("能力")).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
            if let d = detail, !d.isEmpty {
                Text(d).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).lineLimit(4)
            }
            if let ev = evidence, !ev.isEmpty { evidenceLine(ev) }
        }
        .padding(.vertical, NexusSpace.xxs)
    }

    private func evidenceLine(_ text: String) -> some View {
        HStack(alignment: .top, spacing: NexusSpace.xs) {
            Text(text).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextTertiary).lineLimit(3)
            Spacer(minLength: 0)
            CopyButton(text, label: CoreL10n.string("复制"))
        }
    }

    private func evidenceSection(_ p: ProjectV2) -> some View {
        Section(CoreL10n.string("证据路径")) {
            let items = p.evidence ?? []
            if items.isEmpty {
                Text(CoreL10n.string("未获取到")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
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
                                Button {
                                    if let u = URL(string: url) { NexusPlatform.openExternal(u) }
                                } label: {
                                    Label(CoreL10n.string("打开"), systemImage: "arrow.up.right.square").font(NexusFont.caption)
                                }
                                CopyButton(url, label: CoreL10n.string("复制链接"))
                            }
                        }
                    }
                }
            }
        }
        .listRowBackground(Color.clear)
    }

    private func secondarySection(_ p: ProjectV2) -> some View {
        Section(CoreL10n.string("二级追溯")) {
            let git = p.secondary?.git ?? []
            if !git.isEmpty {
                Text(CoreL10n.string("Git 提交")).font(NexusFont.caption.weight(.semibold)).foregroundStyle(Color.nexusTextSecondary)
                ForEach(git) { c in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        Text(c.subject ?? CoreL10n.string("提交")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary).lineLimit(2)
                        HStack(spacing: NexusSpace.xs) {
                            Text(c.hash ?? CoreL10n.string("未获取到")).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextSecondary)
                            Text(CoreL10n.format("fmt.middleDot", String(describing: nexusTimeAgoValue(c.at)))).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                        }
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
            let docs = p.secondary?.docs ?? []
            if !docs.isEmpty {
                Text(CoreL10n.string("文档")).font(NexusFont.caption.weight(.semibold)).foregroundStyle(Color.nexusTextSecondary).padding(.top, NexusSpace.xs)
                ForEach(docs) { d in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        Text(d.title ?? CoreL10n.string("文档")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary)
                        if let path = d.path, !path.isEmpty { evidenceLine(path) }
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
            if git.isEmpty && docs.isEmpty {
                Text(CoreL10n.string("未获取到")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            }
        }
        .listRowBackground(Color.clear)
    }

    private var relatedSessionsSection: some View {
        Section(CoreL10n.string("相关会话")) {
            let sessions = detail?.related_sessions ?? []
            if sessions.isEmpty {
                Text(CoreL10n.string("未获取到")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(sessions) { s in
                    Button {
                        Task {
                            await model.openSessionTarget(NexusTarget(type: "session", id: s.id, agent: s.agent ?? "hermes"))
                        }
                    } label: {
                        HStack(spacing: NexusSpace.sm) {
                            VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                Text(s.title ?? CoreL10n.string("未命名会话")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                Text("\(model.agentName(s.agent ?? "hermes")) · \(nexusTimeAgo(s.updated_at))")
                                    .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                            }
                            Spacer()
                            Text(CoreL10n.string("打开")).font(NexusFont.caption).foregroundStyle(Color.nexusAccent)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .listRowBackground(Color.clear)
    }

    private var relatedTasksSection: some View {
        Section(CoreL10n.string("相关任务")) {
            let tasks = detail?.related_tasks ?? []
            if tasks.isEmpty {
                Text(CoreL10n.string("未获取到")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(Array(tasks.enumerated()), id: \.offset) { _, t in
                    if let parsed = parseRelatedTask(t) {
                        Button {
                            model.pendingTarget = parsed.target
                        } label: {
                            HStack(spacing: NexusSpace.sm) {
                                VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                    Text(parsed.title).font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                    Text("\(parsed.target.agent ?? "") · \(parsed.target.id)")
                                        .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                                }
                                Spacer()
                                Text(CoreL10n.string("查看")).font(NexusFont.caption).foregroundStyle(Color.nexusAccent)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .listRowBackground(Color.clear)
    }

    private func parseRelatedTask(_ v: JSONValue) -> (title: String, target: NexusTarget)? {
        guard let obj = v.objectValue else { return nil }
        let id = obj["id"]?.stringValue ?? ""
        if id.isEmpty { return nil }
        let agent = obj["agent"]?.stringValue
        let title = obj["title"]?.stringValue ?? obj["goal"]?.stringValue ?? id
        return (title, NexusTarget(type: "task", id: id, agent: agent))
    }

    private func load(force: Bool) async {
        loading = true
        defer { loading = false }
        let r = await model.projectDetailV2(projectId, force: force)
        if let d = r.detail { detail = d; error = nil }
        else if let e = r.error { error = e }
    }
}
