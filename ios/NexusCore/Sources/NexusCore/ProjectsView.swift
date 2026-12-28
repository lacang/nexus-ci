import SwiftUI

/// Server timestamps and archive dates are display-only and always numeric.
enum NexusProjectDisplayDate {
    static func numeric(_ raw:String?) -> String? {
        guard let raw=raw?.trimmingCharacters(in:.whitespacesAndNewlines),!raw.isEmpty else{return nil}
        if let value=Double(raw),value.isFinite{return numeric(value)}
        if raw.range(of:#"^\d{4}-\d{2}-\d{2}$"#,options:.regularExpression) != nil{return raw}
        let fractional=ISO8601DateFormatter()
        fractional.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
        let plain=ISO8601DateFormatter()
        if let parsed=fractional.date(from:raw) ?? plain.date(from:raw){return numeric(parsed)}
        if raw.range(of:#"^\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}(:\d{2})?$"#,options:.regularExpression) != nil {
            return raw.replacingOccurrences(of:"T",with:" ")
        }
        return nil
    }
    static func numeric(_ raw:Double) -> String? {
        guard raw.isFinite,raw>0 else{return nil}
        let seconds=raw>=100_000_000_000 ? raw/1000 : raw
        guard seconds>=946684800,seconds<=4102444800 else{return nil}
        return numeric(Date(timeIntervalSince1970:seconds))
    }
    static func numeric(_ value:JSONValue?) -> String? {
        if let n=value?.doubleValue{return numeric(n)}
        return numeric(value?.stringValue)
    }
    private static func numeric(_ date:Date)->String {
        let format=DateFormatter()
        format.locale=Locale(identifier:"en_US_POSIX")
        format.calendar=Calendar(identifier:.gregorian)
        format.timeZone = .current
        format.dateFormat="yyyy-MM-dd HH:mm"
        return format.string(from:date)
    }
}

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
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.nexusBackground)
            .scrollDismissesKeyboard(.interactively)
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
        if let updated = NexusProjectDisplayDate.numeric(project.updated) { Text("档案更新 \(updated)").font(NexusFont.caption).foregroundStyle(Color.nexusTextTertiary).lineLimit(1) }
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
    @State private var evidenceRefresh=UUID()
    private enum ArchiveKind:String,CaseIterable {
        case capabilities="能力",assets="资产",outcomes="成果",issues="问题"
    }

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
                if pane == 0 {
                    NexusProjectGovernanceView(model:model,projectID:projectId,filesPane:false,refreshToken:evidenceRefresh)
                    overviewHeader(p)
                }
                if pane == 4 {
                    archiveProvenance(p)
                    evidenceSection(p); secondarySection(p)
                }
                if pane == 2 {
                NexusProjectGovernanceView(model:model,projectID:projectId,filesPane:true,refreshToken:evidenceRefresh)
                archiveSection(p,.assets)
                archiveSection(p,.outcomes)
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
            } else if error == nil && !loading {
                Section {
                    EmptyStateView("工程不存在", systemImage: "questionmark.circle", description: "服务端未返回该工程。")
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Color.nexusBackground)
        .scrollDismissesKeyboard(.interactively)
        .nexusNavigationSurface()
        .navigationTitle(project?.displayName ?? "工程")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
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
            request=nil; displayed=nil; detail=nil; error=nil; selectedDeliverable=nil; taskEventsPending=false;evidenceRefresh=UUID()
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
                HStack(spacing:4) {
                    ForEach(panes.indices,id:\.self) { index in
                        Button {
                            pane=index
                        } label:{
                            Text(panes[index]).font(.subheadline.weight(pane==index ? .semibold:.regular))
                                .foregroundStyle(pane==index ? Color.nexusTextPrimary:Color.nexusTextSecondary)
                                .frame(maxWidth:.infinity,minHeight:44)
                                .background(Capsule().fill(pane==index ? Color.nexusGroupedFill.opacity(0.65):Color.clear))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityAddTraits(pane==index ? [.isSelected]:[])
                    }
                }
            }
        }
        .padding(.horizontal,NexusSpace.md).padding(.vertical,3)
        .background(Color.nexusBackground)
        .accessibilityIdentifier("project.panes")
    }

    private func identitySection(_ p:ProjectV2) -> some View {
        Section {
            HStack(spacing:NexusSpace.sm) {
                if let status=p.status,!status.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                    Label("档案 · "+status,systemImage:"circle.fill").font(.subheadline.weight(.medium))
                        .foregroundStyle(NexusTone.status(status).color)
                } else {Text("档案状态未确认").foregroundStyle(.secondary)}
                if let priority=p.priority,!priority.isEmpty {
                    Text(priority).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength:4)
                Menu {NexusProjectShelfActions(model:model,shelf:shelf,project:p.id,server:model.serverURL,login:model.cookie)}
                    label:{NexusControlIcon(symbol:"ellipsis",size:18).nexusControlGlass(radius:22)}
                    .buttonStyle(.borderless).accessibilityLabel("本机显示与归档")
                    .accessibilityIdentifier("project.shelfActions")
            }.id("project.identity")
                .listRowSeparator(.hidden)
        }
    }

    private func archiveCount(_ p:ProjectV2,_ kind:ArchiveKind)->Int? {
        switch kind {
        case .capabilities:return p.capabilities?.count
        case .assets:return p.assets?.count
        case .outcomes:return p.outcomes?.count
        case .issues:return p.issues?.count
        }
    }
    private func archiveIcon(_ kind:ArchiveKind)->String {
        switch kind {
        case .capabilities:return "sparkles"
        case .assets:return "doc.on.doc"
        case .outcomes:return "checkmark.seal"
        case .issues:return "exclamationmark.circle"
        }
    }
    @ViewBuilder private func overviewHeader(_ p:ProjectV2) -> some View {
        if let outcomes=p.outcomes,!outcomes.isEmpty {
            Section("已记录成果（档案）"){
                ForEach(Array(outcomes.prefix(3))){item in
                    archiveItem(title:item.name ?? "成果",detail:nil,evidence:item.evidence)
                }
            }
        }
        if let issues=p.issues,!issues.isEmpty {
            Section("已记录问题（档案）"){
                ForEach(Array(issues.prefix(3))){item in
                    archiveItem(title:item.title ?? "问题",detail:item.detail,evidence:item.evidence)
                }
            }
        }
        Section("工程档案") {
            ForEach(ArchiveKind.allCases,id:\.rawValue){kind in
                NavigationLink {
                    List {
                        if let current=project,current.id==p.id {archiveSection(current,kind)}
                    }
                        .listStyle(.plain).scrollContentBackground(.hidden)
                        .background(Color.nexusBackground)
                        .navigationTitle(kind.rawValue)
                } label:{
                    HStack {
                        Label(kind.rawValue,systemImage:archiveIcon(kind))
                        Spacer()
                        Text(archiveCount(p,kind).map{String($0)} ?? "未获取")
                            .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    }.frame(minHeight:44)
                }.accessibilityIdentifier("project.archive."+kind.rawValue)
            }
            if let date=NexusProjectDisplayDate.numeric(p.updated) {
                Text("档案更新 "+date+"；不代表最新构建或部署")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        if let steps=p.next_actions,!steps.isEmpty {
            Section("下一步（档案）") {
                ForEach(steps){item in
                    archiveItem(title:item.action ?? "下一步",detail:nil,evidence:item.evidence)
                }
            }
        }
        if let goal=p.goal,!goal.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            Section("工程目标"){Text(goal).font(.body).fixedSize(horizontal:false,vertical:true)}
        }
    }
    @ViewBuilder private func archiveSection(_ p:ProjectV2,_ kind:ArchiveKind) -> some View {
        Section(kind.rawValue) {
            if archiveCount(p,kind)==nil {Text("尚未获得"+kind.rawValue+"记录").font(.subheadline).foregroundStyle(.secondary)}
            else if archiveCount(p,kind)==0 {Text("此工程档案没有返回"+kind.rawValue+"记录").font(.subheadline).foregroundStyle(.secondary)}
            else {
                switch kind {
                case .capabilities:
                    ForEach(p.capabilities ?? []){item in
                        archiveItem(title:item.name ?? "能力",detail:item.detail,evidence:item.evidence)
                    }
                case .assets:
                    ForEach(p.assets ?? []){item in
                        archiveItem(title:item.name ?? "资产",detail:item.kind,evidence:item.evidence,location:item.location)
                    }
                case .outcomes:
                    ForEach(p.outcomes ?? []){item in
                        archiveItem(title:item.name ?? "成果",detail:nil,evidence:item.evidence)
                    }
                case .issues:
                    ForEach(p.issues ?? []){item in
                        archiveItem(title:item.title ?? "问题",detail:item.detail,evidence:item.evidence)
                    }
                }
            }
        }
    }
    @ViewBuilder private func archiveItem(title:String,detail:String?,evidence:String?,location:String?=nil) -> some View {
        if (detail?.isEmpty==false) || (evidence?.isEmpty==false) || (location?.isEmpty==false){
            DisclosureGroup {
                if let detail,!detail.isEmpty {Text(detail).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)}
                if let location,!location.isEmpty {evidenceLine(location)}
                if let evidence,!evidence.isEmpty {evidenceLine(evidence)}
            } label:{Text(title).font(.body).foregroundStyle(.primary).lineLimit(3)}
        } else {Text(title).font(.body)}
    }
    private func archiveProvenance(_ p:ProjectV2) -> some View {
        Section("历史档案与来源"){
            KeyValueRow("工程标识",p.id)
            if let aliases=p.aliases,!aliases.isEmpty {KeyValueRow("别名",aliases.joined(separator:"、"))}
            if let date=NexusProjectDisplayDate.numeric(p.updated){KeyValueRow("档案更新",date)}
            if let f=detail?.fetched_at,let date=NexusProjectDisplayDate.numeric(Double(f)){KeyValueRow("读取时间",date)}
            if let stage=p.stage,!stage.isEmpty {
                DisclosureGroup("原始阶段记录"){Text(stage).textSelection(.enabled)}
            }
            if let src=p.source,!src.isEmpty {DisclosureGroup("来源"){Text(src).font(.caption).textSelection(.enabled)}}
        }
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
                            if let date=NexusProjectDisplayDate.numeric(c.at){Text(date).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)}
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
                                    Text(model.agentName(target.agent ?? "")+(s.updated_at.flatMap{NexusProjectDisplayDate.numeric(Double($0))}.map{" · "+$0} ?? ""))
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
            Text("关键词匹配 · 关联尚未正式核验")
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
                                    if let updated=NexusProjectDisplayDate.numeric(parsed.updated) {Text("· 更新 "+updated)}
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
        if let d=r.detail, d.project?.id==expected.project { detail=d; displayed=expected;evidenceRefresh=UUID() }
        else { detail=nil; displayed=nil }
        if let reason=r.error {
            error=(project == nil ? "" : "显示上次读取的工程，未刷新。") + reason
        } else { error=nil }
    }
}
