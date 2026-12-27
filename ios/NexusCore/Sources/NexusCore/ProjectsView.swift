import SwiftUI

struct ProjectsView: View {
    @ObservedObject var model: AppModel
    @State private var query = ""
    private enum StatusFilter:Equatable {
        case all, unknown, value(String)
        var label:String {
            switch self {
            case .all:return "全部状态"
            case .unknown:return "未提供状态"
            case .value(let value):return value
            }
        }
        func matches(_ raw:String?) -> Bool {
            let value=raw?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
            switch self {
            case .all:return true
            case .unknown:return value.isEmpty
            case .value(let required):return value==required
            }
        }
    }
    @State private var statusFilter:StatusFilter = .all
    @State private var archivedShelf = false
    private struct ListOrigin:Hashable {let server:String;let login:String}
    @State private var readingOrigin:ListOrigin?
    @State private var confirmedOrigin:ListOrigin?
    @State private var request:UUID?
    private var origin:ListOrigin? {
        guard model.authenticated,!model.locked,let login=model.cookie,!login.isEmpty else {return nil}
        return ListOrigin(server:model.serverURL,login:login)
    }
    private var loading:Bool {origin != nil && readingOrigin==origin && request != nil}
    private var confirmed:Bool {origin != nil && confirmedOrigin==origin}
    private var sourceProjects:[ProjectV2] {confirmed ? model.projectsV2 : []}
    @ObservedObject private var shelf=NexusProjectShelf.shared
    private func shelfEntry(_ project:ProjectV2)->NexusProjectShelf.Entry {
        shelf.entry(shelf.key(server:model.serverURL,project:project.id))
    }

    private var shelfProjects:[ProjectV2] { sourceProjects.filter { shelfEntry($0).archived==archivedShelf } }
    private var statuses: [String] {
        var values=Set(shelfProjects.compactMap { $0.status?.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty })
        if case .value(let active) = statusFilter {values.insert(active)}
        return values.sorted()
    }
    private var projects: [ProjectV2] {
        // Match the exact source status (including a literal "all") and keep
        // missing status as a selectable category, never treating it as success.
        let visible=ProjectV2Filter.filter(shelfProjects,query:query,status:nil)
            .filter { statusFilter.matches($0.status) }
        return visible.filter{shelfEntry($0).pinned}+visible.filter{!shelfEntry($0).pinned}
    }
    @MainActor private func refreshProjectList() async {
        guard let expected=origin else {return}
        if readingOrigin != expected {
            readingOrigin=expected;confirmedOrigin=nil;request=nil;query="";statusFilter = .all
        }
        guard request==nil else {return}
        let ticket=UUID();request=ticket
        defer {if request==ticket {request=nil}}
        await model.refreshProjectsV2()
        guard !Task.isCancelled,origin==expected,request==ticket else {return}
        if model.projectsV2Error==nil {confirmedOrigin=expected}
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
                if origin != nil, let err = model.projectsV2Error {
                    Section {
                        ErrorBanner(err,retrying:loading) { Task { await refreshProjectList() } }
                        if confirmed && !sourceProjects.isEmpty {
                            Text("以下为此前已读取的工程记录，尚未刷新。").font(NexusFont.caption)
                                .foregroundStyle(Color.nexusTextSecondary)
                        }
                    }
                }
                Section {
                    NexusGlassSearchField(text:$query,prompt:"搜索项目、目标、能力、问题",clearLabel:"清空工程搜索")
                    Picker("本机工程列表",selection:$archivedShelf) {
                        Text("工程").tag(false);Text("本机归档").tag(true)
                    }.pickerStyle(.segmented)
                    HStack(spacing: NexusSpace.sm) {
                        Menu {
                            Button("全部状态") { statusFilter = .all }
                            Button("未提供状态") { statusFilter = .unknown }
                            ForEach(statuses, id: \.self) { s in
                                Button(s) { statusFilter = .value(s) }
                            }
                        } label: {
                            HStack(spacing: NexusSpace.xs) {
                                Image(systemName: "line.3.horizontal.decrease.circle")
                                Text(statusFilter.label)
                                NexusGlyph(symbol: "chevron.down", size: 13)
                            }
                            .font(NexusFont.callout.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
                        }.accessibilityLabel("筛选工程状态")
                        Spacer()
                        if confirmed { Text("\(projects.count) 个工程").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary) }
                        Button { Task { await refreshProjectList() } } label: {
                            Group {
                                if loading {ProgressView().controlSize(.small)}
                                else {NexusControlIcon(symbol:"arrow.clockwise",size:17)}
                            }.frame(width:44,height:44).contentShape(Rectangle())
                        }
                        .buttonStyle(NexusPressStyle()).disabled(loading || origin==nil)
                        .accessibilityLabel(loading ? "正在刷新工程" : "刷新工程")
                    }
                }
                if !confirmed {
                    if loading || (origin != nil && model.projectsV2Error == nil) {
                        Section {LoadingRow("正在核实工程档案…")}
                    }
                } else if sourceProjects.isEmpty {
                    if model.projectsV2Error == nil {
                        Section {EmptyStateView("本次没有返回工程记录",systemImage:"square.stack.3d.up",
                            description:"下拉可重新读取；不据此判断服务器上的全部工程是否为空。")}
                    }
                } else if projects.isEmpty {
                    Section {
                        EmptyStateView("没有匹配的工程", systemImage: "magnifyingglass", description: archivedShelf ? "这里只显示你在本机归档的工程；不会删除服务器工程。" : "调整搜索词或状态筛选，也可查看本机归档。")
                        if !query.isEmpty || statusFilter != .all {
                            Button("清除搜索与状态筛选") {query="";statusFilter = .all}
                        }
                    }
                } else {
                    Section(archivedShelf ? "本机归档" : "工程 · 置顶在前") {
                        ForEach(projects) { p in
                            let entry=shelfEntry(p)
                            NavigationLink {
                                ProjectDetailV2View(model: model, projectId: p.id)
                            } label: {
                                ProjectV2Row(project:p,symbol:entry.symbol,pinned:entry.pinned)
                            }.contextMenu { NexusProjectShelfActions(model:model,shelf:shelf,project:p.id,server:model.serverURL,login:model.cookie) }
                        }
                    }
                }
            }
            .nexusGroupedList()
            .nexusNavigationSurface()
            .navigationTitle("工程")
            .nexusGlobalToolbar(model)
            .refreshable { await refreshProjectList() }
            .task(id:origin) { await refreshProjectList() }
        }
    }
}

struct ProjectV2Row: View {
    let project: ProjectV2
    var symbol:String? = nil
    var pinned=false
    @AppStorage("nexus.displayDensity") private var densityValue = 1
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var density: NexusDisplayDensity { .resolve(densityValue, accessibility: dynamicTypeSize.isAccessibilitySize) }

    var body: some View {
        HStack(alignment: .top, spacing: NexusSpace.md) {
            NexusGlyph(symbol:NexusProjectShelf.resolvedSymbol(project:project.id,customSymbol:symbol),size:20)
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
                    if let status = project.status,!status.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                        StatusPill(status,tone:NexusTone.status(status))
                    } else { StatusPill("状态未核实",tone:.neutral) }
                }
                if let goal = project.goal, !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(goal).font(NexusFont.callout).foregroundStyle(Color.nexusTextSecondary).lineLimit(2)
                }
                if let stage = project.stage, !stage.isEmpty {
                    Label(stage, systemImage: "flag").font(NexusFont.caption.weight(.medium)).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                }
                if let missing=project.missing_evidence,!missing.isEmpty {
                    Label("本地证据路径缺失 · \(missing.count)",systemImage:"exclamationmark.triangle")
                        .font(NexusFont.caption).foregroundStyle(Color.nexusWarning)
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
    @Environment(\.dynamicTypeSize) private var typeSize
    private let panes = ["概览","任务","文件","对话","记录"]
    private var paneTitle:String {panes.indices.contains(pane) ? panes[pane] : panes[0]}
    @State private var taskEventsPending = false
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
        ScrollViewReader { proxy in
        List {
            if let err = error {
                Section { ErrorBanner(err) { Task { await load(force: true) } } }
            }
            if project == nil && loading {
                Section { LoadingRow("正在读取工程详情…") }
            }
            if let p = project {
                identitySection(p)
                if pane == 0 { overviewHeader(p); NexusProjectGovernanceView(model:model,projectID:projectId,filesPane:false); sevenSections(p) }
                if pane == 4 { evidenceSection(p); secondarySection(p) }
                if pane == 2 {
                NexusProjectGovernanceView(model:model,projectID:projectId,filesPane:true)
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
        // This is a real native safe-area inset, not an overlay covering rows.
        // All five project panes remain available while browsing long records.
        .safeAreaInset(edge:.top,spacing:0) {
            if project != nil { paneSelector }
        }
        .onChange(of:pane) { _ in
            proxy.scrollTo("project.identity",anchor:.top)
        }
        .refreshable { await load(force: true) }
        .task(id:scope) {
            request=nil; displayed=nil; detail=nil; error=nil; selectedDeliverable=nil; taskEventsPending=false
            await load(force:true)
        }
        .onChange(of:model.lastEventSeq) { _ in
            // Global SSE can indicate changed task state, but does not itself
            // prove that a particular project-related task has changed.
            if let scope,displayed==scope {taskEventsPending=true}
        }
        .sheet(item: $selectedDeliverable) { sel in
            DeliverablePreviewSheet(selection: sel)
        }
        }
    }

    private var paneSelector: some View {
        Group {
            if typeSize.isAccessibilitySize {
                Menu {
                    ForEach(panes.indices,id:\.self) { index in
                        Button {pane=index} label:{
                            Label(panes[index],systemImage:pane==index ? "checkmark.circle.fill" : "circle")
                        }
                    }
                } label: {
                    HStack {
                        Text(paneTitle).font(NexusFont.headline)
                        Spacer(minLength:0)
                        NexusGlyph(symbol:"chevron.down",size:16)
                    }.padding(.horizontal,10).frame(minHeight:44).contentShape(Rectangle())
                }
                .accessibilityLabel("工程内容").accessibilityValue(paneTitle)
            } else {
                Picker("工程内容",selection:$pane) {
                    ForEach(panes.indices,id:\.self) {index in Text(panes[index]).tag(index)}
                }.pickerStyle(.segmented)
            }
        }
        .padding(6)
        .nexusControlGlass(radius:22,interactive:false)
        .padding(.horizontal,NexusSpace.md).padding(.vertical,4)
        .accessibilityIdentifier("project.panes")
    }

    private func identitySection(_ p:ProjectV2) -> some View {
        Section {
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment:.leading,spacing:NexusSpace.xs) {
                        identityTitle(p)
                        identityActions(p)
                    }
                } else {
                    ViewThatFits(in:.horizontal) {
                        HStack(spacing:NexusSpace.sm) {
                            identityTitle(p)
                            Spacer(minLength:0)
                            identityActions(p)
                        }
                        VStack(alignment:.leading,spacing:NexusSpace.xs) {
                            identityTitle(p)
                            identityActions(p)
                        }
                    }
                }
            }
            .frame(maxWidth:.infinity,alignment:.leading)
            .id("project.identity")
        }
    }

    private func identityTitle(_ p:ProjectV2) -> some View {
        HStack(spacing:NexusSpace.sm) {
            NexusGlyph(symbol:NexusProjectShelf.resolvedSymbol(project:p.id,
                customSymbol:shelf.entry(shelf.key(server:model.serverURL,project:p.id)).symbol),size:24)
                .foregroundStyle(Color.nexusAccent).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:3) {
                Text(p.displayName).font(NexusFont.headline).foregroundStyle(Color.nexusTextPrimary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                Text(p.id).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextSecondary)
                    .textSelection(.enabled)
            }
        }
    }

    private func identityActions(_ p:ProjectV2) -> some View {
        HStack(spacing:NexusSpace.xs) {
            if let status=p.status,!status.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                StatusPill(status,tone:NexusTone.status(status))
            } else {StatusPill("状态未核实",tone:.neutral)}
            Menu {NexusProjectShelfActions(model:model,shelf:shelf,project:p.id,server:model.serverURL,login:model.cookie)}
                label:{
                    NexusControlIcon(symbol:"slider.horizontal.3",size:17)
                        .nexusControlGlass(radius:22)
                }
                .buttonStyle(.borderless).accessibilityLabel("本机显示与归档")
                .accessibilityIdentifier("project.shelfActions")
        }
    }

    private func overviewHeader(_ p: ProjectV2) -> some View {
        Section {
            VStack(alignment: .leading, spacing: NexusSpace.md) {
                if let goal = p.goal, !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(goal).font(NexusFont.body).foregroundStyle(Color.nexusTextPrimary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("尚未获取工程目标").font(NexusFont.callout).foregroundStyle(Color.nexusTextSecondary)
                }
                if let stage = p.stage, !stage.isEmpty { Label(stage, systemImage: "flag").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary) }
                if let priority = p.priority, !priority.isEmpty { Label("优先级 \(priority)", systemImage: "exclamationmark.circle").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary) }
                if let updated = p.updated, !updated.isEmpty { Text("更新 \(updated)").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary) }
                if let missing=p.missing_evidence {
                    Label(missing.isEmpty ? "未报告本地证据路径缺失" : "服务端报告 \(missing.count) 条本地证据路径缺失，见记录",
                        systemImage:missing.isEmpty ? "info.circle" : "exclamationmark.triangle")
                        .font(NexusFont.caption).foregroundStyle(missing.isEmpty ? Color.nexusTextSecondary : Color.nexusWarning)
                } else {
                    Text("未返回本地证据路径核对结果。").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                }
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
                Text(p.capabilities == nil ? "未获取到能力记录" : "档案返回空能力列表")
                    .font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(items) { item in
                    capabilityRow(name: item.name, detail: item.detail, evidence: item.evidence)
                }
            }
        }
        Section("资产") {
            let items = p.assets ?? []
            if items.isEmpty {
                Text(p.assets == nil ? "未获取到资产记录" : "档案返回空资产列表")
                    .font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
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
                Text(p.outcomes == nil ? "未获取到成果记录" : "档案返回空成果列表")
                    .font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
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
                Text(p.issues == nil ? "未获取到问题记录" : "档案返回空问题列表")
                    .font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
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
                Text(p.next_actions == nil ? "未获取到下一步记录" : "档案返回空下一步列表")
                    .font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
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
            if project?.missing_evidence?.contains(text)==true {
                Label("服务端报告此证据路径缺失",systemImage:"exclamationmark.triangle")
                    .font(NexusFont.caption).foregroundStyle(Color.nexusWarning)
            }
            if NexusEvidenceLink.webURL(text) != nil { NexusEvidenceLink(raw:text) }
            HStack(alignment: .top, spacing: NexusSpace.xs) {
            Text(text).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextTertiary).lineLimit(3)
            Spacer(minLength: 0)
                CopyButton(text, label: "复制")
            }
        }
    }

    @ViewBuilder private func evidenceSection(_ p: ProjectV2) -> some View {
        Section("本地证据核对") {
            if let missing=p.missing_evidence {
                if missing.isEmpty {
                    Text("服务端未报告本地证据路径缺失。此结果不代表已经核验文件内容或网页。")
                        .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                } else {
                    Label("服务端报告 \(missing.count) 条本地路径缺失",systemImage:"exclamationmark.triangle")
                        .font(NexusFont.callout.weight(.medium)).foregroundStyle(Color.nexusWarning)
                    ForEach(Array(missing.enumerated()),id:\.offset) { _,path in
                        CopyablePathRow(label:"缺失路径",path:path)
                    }
                }
            } else {
                Text("档案未提供本地证据路径核对回执。").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
            }
        }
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
                            if p.missing_evidence?.contains(path)==true {
                                Label("服务端报告路径缺失",systemImage:"exclamationmark.triangle")
                                    .font(NexusFont.caption).foregroundStyle(Color.nexusWarning)
                            }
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
                Text(detail?.related_sessions == nil ? "未返回会话关联记录" : "本次档案没有返回会话关联项")
                    .font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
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
        Section("匹配到的任务") {
            Text("由服务端按工程关键词匹配，包含返回的活动及定时任务；不是人工确认的完整关联清单。")
                .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
            Button {
                Task { await load(force:true) }
            } label: {
                if loading {LoadingRow("正在读取匹配任务…")}
                else {Label(taskEventsPending ? "有新事件，刷新匹配任务" : "刷新匹配任务",systemImage:"arrow.clockwise")}
            }
            .disabled(loading || scope==nil).buttonStyle(NexusPressStyle())
            .accessibilityIdentifier("project.relatedTasks.refresh")
            let tasks = detail?.related_tasks ?? []
            if tasks.isEmpty {
                Text(detail?.related_tasks == nil ? "未返回任务匹配结果" : "本次没有返回匹配任务；不代表此工程没有任务")
                    .font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(Array(tasks.enumerated()), id: \.offset) { _, t in
                    if let parsed=parseRelatedTask(t), let agent=parsed.target.agent {
                        NavigationLink {
                            TaskDetailV2View(model:model,agent:agent,taskId:parsed.target.id)
                        } label: {
                            VStack(alignment:.leading,spacing:4) {
                                HStack(alignment:.firstTextBaseline,spacing:NexusSpace.xs) {
                                    Text(parsed.title).font(NexusFont.headline).foregroundStyle(Color.nexusTextPrimary)
                                        .lineLimit(2)
                                    Spacer(minLength:0)
                                    StatusPill(parsed.status ?? "状态未核实",tone:NexusTone.status(parsed.status))
                                }
                                if let stage=parsed.stage,stage != parsed.status {
                                    Label(stage,systemImage:"flag").font(NexusFont.callout)
                                        .foregroundStyle(Color.nexusTextSecondary).lineLimit(2)
                                }
                                if let plan=parsed.nextPlan,plan != parsed.stage {
                                    Text("下一步："+plan).font(NexusFont.caption)
                                        .foregroundStyle(Color.nexusTextSecondary).lineLimit(2)
                                }
                                HStack(spacing:NexusSpace.xs) {
                                    Text(model.agentName(agent))
                                    if let updated=parsed.updated {Text("· 更新 "+nexusTimeAgoValue(updated))}
                                }.font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                            }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                                .contentShape(Rectangle())
                        }
                    } else {
                        Label("任务来源或标识未确认，不能打开",systemImage:"link.badge.plus").font(NexusFont.caption)
                    }
                }
            }
        }
    }

    private struct RelatedTask {
        let title:String
        let target:NexusTarget
        let status:String?
        let stage:String?
        let nextPlan:String?
        let updated:JSONValue?
    }

    private func parseRelatedTask(_ v:JSONValue) -> RelatedTask? {
        guard let obj=v.objectValue else {return nil}
        func provided(_ key:String)->String? {
            guard let value=obj[key]?.stringValue, !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return nil}
            return value
        }
        guard let id=provided("id"), let agent=provided("agent") else {return nil}
        return RelatedTask(title:provided("title") ?? provided("goal") ?? id,
                           target:NexusTarget(type:"task",id:id,agent:agent),
                           status:provided("status"),stage:provided("stage"),
                           nextPlan:provided("next_plan"),updated:obj["updated_at"])
    }

    private func load(force:Bool) async {
        guard let expected=scope else { loading=false; return }
        guard request==nil else {return}
        let id=UUID(); request=id; loading=true;taskEventsPending=false
        defer {if request==id {loading=false;request=nil}}
        let r=await model.projectDetailV2(projectId, force:force)
        guard !Task.isCancelled, scope==expected, request==id else { return }
        if let d=r.detail, d.project?.id==expected.project { detail=d; displayed=expected }
        else { detail=nil; displayed=nil }
        if let reason=r.error {
            error=(project == nil ? "" : "显示上次读取的工程，未刷新。") + reason
        } else { error=nil }
    }
}
