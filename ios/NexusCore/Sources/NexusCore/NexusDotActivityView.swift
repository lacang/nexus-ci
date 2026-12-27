import SwiftUI

extension NexusActivityTarget {
    var route: NexusTarget? {
        guard isSupported else { return nil }
        return NexusTarget(type: type, id: id, agent: agent)
    }
}

@MainActor func activityPermits(_ model: AppModel, _ target: NexusActivityTarget?) -> Bool {
    guard let target else { return true }
    if target.type == "session" || target.type == "chat" {
        guard let route = target.route else { return false } // malformed chat target fails closed
        return model.chatPrivacyTargetPermits(route)
    }
    return true
}

func activitySourceName(_ source: String) -> String {
    switch source.lowercased() {
    case "hermes": return "Hermes"
    case "dsh", "dsh-server": return "DSH 服务器"
    case "dsh-mac", "dshmac": return "DSH Mac"
    case "codex": return "Codex"
    case "zero": return "天枢 ZERO"
    case "goal", "goals", "nexus.activity.local": return "我的目标"
    case "attention": return "待关注"
    default: return source.isEmpty ? "来源未获取" : source
    }
}

private func activityReadError(_ error: Error) -> String {
    if let api = error as? APIError {
        if api.statusCode == 404 { return "活动接口未接通或该活动已不存在。" }
        if api.statusCode == 401 { return "登录已失效，请重新登录。" }
        if let code = api.statusCode { return "活动暂时无法读取（HTTP \(code)）。" }
    }
    return "活动暂时无法读取，请重试。"
}

struct NexusDotActivityEntry: View {
    @ObservedObject var model: AppModel
    var body: some View {
        NavigationLink { NexusDotActivityView(model: model).nexusVisibleNavigationBar() } label: {
            HStack(spacing: NexusSpace.md) {
                NexusGlyph(symbol: "list.bullet.rectangle", size: 24)
                    .frame(width: 48, height: 48).nexusControlGlass(radius: 17, interactive: false)
                VStack(alignment: .leading, spacing: 3) {
                    Text("活动").font(NexusFont.headline).foregroundStyle(Color.nexusTextPrimary)
                    Text("处理中、需要关注、已完成")
                        .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                }
                Spacer()
            }.frame(minHeight: 52).contentShape(Rectangle())
        }.accessibilityIdentifier("dot.activity.entry")
    }
}

private struct NexusActivityOrigin:Hashable {let server:String;let login:String}
struct NexusDotActivityView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    @AppStorage("dot.face") private var face = Data()
    @State private var collection = NexusActivityCollection()
    @State private var expanded: Set<NexusActivityGroup> = [.processing, .needsAttention, .completed]
    // Layout preference only, never persist titles, progress, account cookies or search text.
    @AppStorage("nexus.activity.collapsedGroups") private var collapsedGroups = ""
    @State private var showAll: Set<NexusActivityGroup> = []
    @State private var searchText = ""
    private let previewCount = 3
    private var query: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }
    @State private var loadedServer: NexusActivityOrigin?
    @State private var browsingOrigin: NexusActivityOrigin?
    @State private var activityVisible = false
    @State private var refreshPending = false
    @State private var requestID = UUID()
    @State private var loading = false
    @State private var problem: String?
    @State private var retryAppend = false
    @State private var eventRefresh: Task<Void, Never>?
    @State private var showGoalEditor = false
    @State private var goalReceipt: String?

    private var context:NexusActivityOrigin? {
        guard model.authenticated,!model.locked,let login=model.cookie,!login.isEmpty else{return nil}
        return NexusActivityOrigin(server:model.serverURL,login:login)
    }
    private var scopedCollection: NexusActivityCollection? {
        guard let context, loadedServer == context else { return nil }
        return collection
    }

    var body: some View {
        List {
            if query.isEmpty { profile }
            activityStatus
            if query.isEmpty { newGoalEntry }
            if let data = scopedCollection {
                sourceWarnings(data)
                let visible = matchingItems(data)
                ForEach(NexusActivityGroup.allCases) { group in
                    let hits = visible.filter { $0.group == group }
                    if query.isEmpty || !hits.isEmpty { activityGroup(group, items:hits, data:data) }
                }
                if !query.isEmpty && visible.isEmpty {
                    Text("已读取且可查看的活动中没有匹配项。").foregroundStyle(Color.nexusTextSecondary)
                }
                loadMore(data)
            }
        }
        .listStyle(.inset)
        .nexusNavigationSurface()
        .navigationTitle("活动")
        .searchable(text:$searchText, prompt:"搜索已读取的活动")
        .nexusVisibleNavigationBar()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await readPage(append: false) } } label: {
                    NexusControlIcon(symbol: "arrow.clockwise")
                }
                .disabled(context == nil || loading)
                .accessibilityLabel("刷新活动")
                .accessibilityIdentifier("dot.activity.refresh")
            }
        }
        .sheet(isPresented: $showGoalEditor) { newGoalSheet }
        .onChange(of: showGoalEditor) { open in
            if open { eventRefresh?.cancel(); eventRefresh = nil }
        }
        .refreshable { await readPage(append: false) }
        .task(id: context) {
            // A return from an activity detail can restart this task. Preserve
            // the loaded page, search and expanded sections for the same login.
            if browsingOrigin != context {
                invalidate()
                browsingOrigin = context
            }
            if context != nil && scopedCollection == nil && !loading {
                await readPage(append:false)
            }
        }
        .onAppear {
            activityVisible = true
            restoreFoldPreference()
        }
        .onChange(of: model.lastEventSeq) { _ in scheduleEventRefresh() }
        .onDisappear {
            activityVisible = false
            if eventRefresh != nil || loading { refreshPending = true }
            eventRefresh?.cancel()
            eventRefresh = nil
            requestID = UUID()
            loading = false
        }
    }

    private var profile: some View {
        Section {
            NavigationLink {
                FaceStudio(model: model).nexusVisibleNavigationBar()
            } label: {
                HStack(spacing: NexusSpace.md) {
                    DotFace(active: model.dotStreaming || model.dotPreparing,
                            mood: model.currentDotMood,
                            toolPose: DotToolPose.resolve(status: model.dotPendingStatus),
                            connectionOnline: model.dotStatus?.online)
                        .frame(width: 76, height: 76).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Persona.read(face).name).font(NexusFont.title).foregroundStyle(Color.nexusTextPrimary)
                        Text("你的智能体活动").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                    }
                    Spacer()
                }.frame(minHeight: 88)
            }
            .accessibilityLabel("编辑 " + Persona.read(face).name + " 的形象")
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder private var newGoalSheet: some View {
        if let server = context, let data = scopedCollection {
            NavigationStack {
                NexusActivityGoalEditor(model: model, sourceServer: server.server, sourceLogin:server.login, existing: nil,
                                        candidates: data.linkableTasks) { _ in
                    goalReceipt = "目标已保存（服务端确认），未自动派发。"
                    requestID = UUID(); loading = false
                    Task { await readPage(append: false) }
                }
            }
        }
    }

    private var newGoalEntry: some View {
        Section {
            Button { showGoalEditor = true } label: {
                HStack(spacing: NexusSpace.sm) {
                    NexusControlIcon(symbol: "plus").nexusControlGlass(radius: 22)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("新建目标").font(NexusFont.headline)
                        Text("手动记录并关联真实任务，不自动派发")
                            .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                    }
                    Spacer()
                }.frame(minHeight: 52).contentShape(Rectangle())
            }
            .buttonStyle(NexusPressStyle())
            .disabled(context == nil || scopedCollection?.goalsAvailable != true)
            .accessibilityIdentifier("dot.activity.newGoal")
            if let goalReceipt { Text(goalReceipt).font(NexusFont.caption).foregroundStyle(Color.nexusSuccess) }
            if context != nil, scopedCollection != nil, scopedCollection?.goalsAvailable != true {
                Text("目标存储尚未确认可用。")
                    .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
            }
        }
    }

    private var activityStatus: some View {
        Section {
            if context == nil {
                Label("登录后才能读取活动", systemImage: "lock").font(NexusFont.callout)
                    .foregroundStyle(Color.nexusTextSecondary).accessibilityIdentifier("dot.activity.signin")
            } else if loading && scopedCollection == nil {
                LoadingRow("正在读取活动…")
            } else if let problem {
                ErrorBanner(problem) { Task { await readPage(append: retryAppend) } }
                if scopedCollection != nil {
                    Text("当前展示上一次成功读取的记录。")
                        .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                }
            } else if let data = scopedCollection, let page = data.page {
                HStack {
                    Text("更新于 " + nexusTimeAgo(page.fetched_at))
                        .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                    Spacer()
                    if loading { ProgressView().controlSize(.small) }
                }
                if refreshPending {
                    Button {
                        Task { await readPage(append:false) }
                    } label: {
                        Label("有新事件或未完成刷新，读取最新活动",systemImage:"arrow.clockwise.circle")
                            .font(NexusFont.caption).frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                            .contentShape(Rectangle())
                    }.disabled(loading).buttonStyle(NexusPressStyle())
                    .accessibilityIdentifier("dot.activity.pendingRefresh")
                }
            } else {
                Text("活动尚未读取。").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
            }
        }.listRowBackground(Color.clear)
    }

    @ViewBuilder private func sourceWarnings(_ data: NexusActivityCollection) -> some View {
        if let page = data.page, !page.sourcesConfirmed {
            Section {
                if page.sources.isEmpty {
                    Text("来源状态未获取，不能确认当前活动是否完整。")
                        .font(NexusFont.caption).foregroundStyle(Color.nexusWarning)
                } else {
                    ForEach(page.sources.filter { !$0.isAvailable }) { source in
                        VStack(alignment: .leading, spacing: 3) {
                            Label(activitySourceName(source.id) + " · " + source.statusLabel, systemImage: "exclamationmark.triangle")
                                .font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusWarning)
                            if !source.detail.isEmpty {
                                Text(source.detail).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                            }
                        }
                    }
                }
            } header: { Text("部分来源未确认") }
        }
    }

    private func matchingItems(_ data: NexusActivityCollection) -> [NexusActivityItem] {
        let term = query
        guard !term.isEmpty else { return data.items }
        return data.items.filter { item in
            guard activityPermits(model, item.target) else { return false }
            return item.title.localizedCaseInsensitiveContains(term)
                || item.progress.localizedCaseInsensitiveContains(term)
                || activitySourceName(item.source).localizedCaseInsensitiveContains(term)
        }
    }

    @ViewBuilder private func activityGroup(_ group: NexusActivityGroup, items: [NexusActivityItem], data: NexusActivityCollection) -> some View {
        let finding = !query.isEmpty
        let allVisible = finding || showAll.contains(group)
        Section {
            if finding {
                Text(group.title + " · " + String(items.count) + " 项匹配").font(NexusFont.headline)
            } else {
                groupHeader(group, count: items.count).listRowBackground(Color.clear)
            }
            if finding || expanded.contains(group) {
                if items.isEmpty {
                    Text(data.emptyCertain && problem == nil ? "暂无" + group.title + "的活动" : "当前已读取范围暂无此类活动")
                        .font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                } else {
                    ForEach(allVisible ? items : Array(items.prefix(previewCount))) { item in
                        activityLink(item)
                    }
                    if !finding && items.count > previewCount {
                        Button {
                            if allVisible { showAll.remove(group) } else { showAll.insert(group) }
                        } label: {
                            Text(allVisible ? "只显示前 " + String(previewCount) + " 项" : "展开其余 " + String(items.count - previewCount) + " 项")
                                .frame(maxWidth:.infinity, minHeight:44, alignment:.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("dot.activity.overflow." + group.rawValue)
                    }
                }
            }
        }
    }

    private func groupHeader(_ group: NexusActivityGroup, count: Int) -> some View {
        let open = expanded.contains(group)
        let attention = group == .needsAttention
        return Button {
            if open { expanded.remove(group) } else { expanded.insert(group) }
            collapsedGroups = NexusActivityGroup.allCases.filter { !expanded.contains($0) }.map(\.rawValue).joined(separator:",")
        } label: {
            HStack(spacing: 10) {
                Image(systemName: attention ? "exclamationmark.circle.fill" : (group == .completed ? "checkmark.circle" : "clock"))
                    .foregroundStyle(attention ? Color.nexusWarning : Color.nexusTextSecondary)
                    .accessibilityHidden(true)
                Text(group.title).font(NexusFont.headline.weight(.semibold))
                    .foregroundStyle(attention ? Color.nexusWarning : Color.nexusTextPrimary)
                Spacer()
                Text("\(count)").font(NexusFont.caption.weight(.medium)).foregroundStyle(Color.nexusTextSecondary)
                Image(systemName: open ? "chevron.up" : "chevron.down")
                    .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).accessibilityHidden(true)
            }
            .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
            .nexusControlGlass(radius: 20)
        }
        .buttonStyle(NexusPressStyle())
        .accessibilityLabel(group.title + "，已读取 \(count) 项")
        .accessibilityValue(open ? "已展开" : "已收起")
        .accessibilityIdentifier("dot.activity.group." + group.rawValue)
    }

    @ViewBuilder private func activityLink(_ item: NexusActivityItem) -> some View {
        if let origin=context,loadedServer==origin,activityPermits(model, item.target),
           NexusActivityEndpoint.detail(id:item.id) != nil {
            NavigationLink {
                NexusActivityDetailView(model: model, id: item.id, source:origin, initialTarget: item.target,
                                        candidates: scopedCollection?.linkableTasks ?? [])
                    .nexusVisibleNavigationBar()
            } label: {
                NexusActivityRow(item: item, permitted: true)
            }.accessibilityIdentifier("dot.activity.item." + item.id)
        } else {
            let visible = context != nil && loadedServer == context && activityPermits(model, item.target)
            VStack(alignment:.leading,spacing:2) {
                NexusActivityRow(item:item, permitted:visible)
                if visible {
                    Text("该记录缺少有效详情地址").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                }
            }
        }
    }

    @ViewBuilder private func loadMore(_ data: NexusActivityCollection) -> some View {
        if let page = data.page {
            Section {
                if page.next_offset != nil {
                    Button { Task { await readPage(append: true) } } label: {
                        Text(loading ? "正在读取…" : "加载更多活动").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .disabled(loading).buttonStyle(NexusPressStyle())
                    .accessibilityIdentifier("dot.activity.more")
                }
            } footer: {
                Text("已读取 \(data.items.count) 项；服务端本次返回范围共 \(page.total) 项。")
            }
        }
    }

    private func restoreFoldPreference() {
        let closed=Set(collapsedGroups.split(separator:",").map(String.init))
        expanded=Set(NexusActivityGroup.allCases.filter { !closed.contains($0.rawValue) })
    }

    private func invalidate() {
        eventRefresh?.cancel()
        eventRefresh = nil
        requestID = UUID()
        collection = NexusActivityCollection()
        loadedServer = nil
        problem = nil
        loading = false
        showGoalEditor = false
        goalReceipt = nil
        retryAppend = false
        refreshPending = false
        showAll = []; searchText = ""
        restoreFoldPreference()
    }

    private func scheduleEventRefresh() {
        // Coalesce bursts of real SSE events. Do not reset a paginated list
        // while the person is browsing older rows; pull to refresh remains.
        guard context != nil else { return }
        refreshPending = true
        guard activityVisible, query.isEmpty, problem == nil, !retryAppend,
              scopedCollection?.page?.offset == 0, eventRefresh == nil, !loading, !showGoalEditor else { return }
        eventRefresh = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            eventRefresh = nil
            if activityVisible, query.isEmpty, problem == nil, !retryAppend,
               !loading, !showGoalEditor, scopedCollection?.page?.offset == 0 {
                await readPage(append: false)
            }
        }
    }

    private func readPage(append: Bool) async {
        guard let server = context, !loading else { return }
        let offset = append ? scopedCollection?.page?.next_offset : 0
        guard let offset, let path = NexusActivityEndpoint.list(offset: offset) else { return }
        let token = UUID()
        requestID = token
        loading = true
        problem = nil
        retryAppend = false
        // Consume only events known at start of a first-page refresh. Any event
        // arriving during the request keeps the refresh affordance visible.
        if !append { refreshPending = false }
        let client = model.client
        defer { if requestID == token { loading = false } }
        do {
            let response: NexusActivityPage = try await client.decode(NexusActivityPage.self, path: path)
            guard !Task.isCancelled, requestID == token, context == server,
                  client.cookie == model.client.cookie else { return }
            var next = append ? collection : NexusActivityCollection()
            guard next.apply(response, append: append) else {
                problem = "活动分页数据不一致，请刷新。"
                return
            }
            collection = next
            loadedServer = server
        } catch {
            guard !Task.isCancelled, requestID == token, context == server,
                  client.cookie == model.client.cookie else { return }
            if let api = error as? APIError, api.statusCode == 401 { model.handleUnauthorized(); invalidate(); return }
            if let api=error as? APIError, [403,404].contains(api.statusCode ?? 0) { collection=NexusActivityCollection();loadedServer=nil;showGoalEditor=false }
            retryAppend = append && scopedCollection?.page?.next_offset == offset
            problem = activityReadError(error)
        }
    }
}

private struct NexusActivityRow: View {
    let item: NexusActivityItem
    let permitted: Bool
    private var attention: Bool { item.group == .needsAttention }
    private var icon: String {
        if !permitted { return "lock" }
        if item.kind == "goal" { return "scope" }
        switch item.target?.type {
        case "project": return "folder"
        case "device": return "desktopcomputer"
        case "incident": return "exclamationmark.triangle"
        case "notification", "message": return "bell"
        case "session", "chat": return "bubble.left.and.bubble.right"
        default: break
        }
        switch (item.target?.agent ?? item.source).lowercased() {
        case "hermes": return "bubble.left.and.bubble.right"
        case "dsh", "dsh-server", "dsh_server": return "server.rack"
        case "dsh-mac", "dshmac", "dsh_mac": return "laptopcomputer"
        case "codex": return "chevron.left.forwardslash.chevron.right"
        case "zero": return "gamecontroller"
        default: return item.kind == "attention" ? "exclamationmark.circle" : "list.bullet.rectangle"
        }
    }

    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        HStack(alignment: .center, spacing: NexusSpace.sm) {
            VStack(alignment: .leading, spacing: 4) {
                Text(permitted ? (item.title.isEmpty ? "标题未获取" : item.title) : "受保护会话")
                    .font(NexusFont.headline).foregroundStyle(Color.nexusTextPrimary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                if permitted {
                    // Put the latest real progress beside its state, not under another row of metadata.
                    let status = Text(item.statusLabel).foregroundColor(attention ? Color.nexusWarning : Color.nexusTextSecondary)
                    let progress = item.progress.trimmingCharacters(in: .whitespacesAndNewlines)
                    (status + Text(progress.isEmpty ? "" : " · " + progress)
                        .foregroundColor(Color.nexusTextSecondary))
                        .font(NexusFont.callout).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    Text(activitySourceName(item.source) + (item.updated_at.map { " · " + nexusTimeAgo($0) } ?? ""))
                        .font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                } else {
                    Text("解锁原会话后可查看关联内容。").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: icon)
                .font(NexusFont.headline)
                .foregroundStyle(permitted && attention ? Color.nexusWarning : Color.nexusTextSecondary)
                .frame(width: 34, height: 34).nexusControlGlass(radius: 10, interactive: false)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .padding(.vertical, 6).frame(minHeight: 60).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct NexusActivityDetailView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    let id: String
    let source:NexusActivityOrigin
    let initialTarget: NexusActivityTarget?
    let candidates: [NexusActivityItem]
    @State private var showGoalEditor = false
    @State private var receivedTarget: NexusActivityTarget?
    @State private var item: NexusActivityItem?
    @State private var loading = false
    @State private var problem: String?
    @State private var requestID = UUID()
    @State private var loadedServer: NexusActivityOrigin?

    private var context:NexusActivityOrigin? {
        guard model.authenticated,!model.locked,model.cookie == source.login,model.serverURL == source.server else{return nil}
        return source
    }
    private var permitted: Bool {
        context != nil &&
        activityPermits(model, initialTarget) &&
        activityPermits(model, receivedTarget)
    }

    var body: some View {
        List {
            if !permitted {
                Text("活动内容受保护或登录已失效。")
                    .foregroundStyle(Color.nexusTextSecondary)
            } else if let item, loadedServer == context {
                detailHeader(item)
                if item.kind == "goal" { goalEditEntry(item) }
                if !item.evidence.isEmpty {
                    Section("依据") { Text(item.evidence).font(NexusFont.callout).textSelection(.enabled) }
                }
                if let target = item.target { targetSection(target) }
                linkedSection(item)
            } else if loading {
                LoadingRow("正在读取活动详情…")
            }
            if permitted, let problem {
                ErrorBanner(problem) { Task { await load() } }
            }
        }
        .listStyle(.inset)
        .nexusNavigationSurface()
        .navigationTitle("活动详情")
        .nexusVisibleNavigationBar()
        .sheet(isPresented: $showGoalEditor) { editGoalSheet }
        .refreshable { await load() }
        .task(id: context) { await load() }
        .onChange(of: permitted) { allowed in
            if !allowed { requestID = UUID(); item = nil; loading = false; loadedServer = nil; showGoalEditor = false }
        }
        .onDisappear { requestID = UUID(); loading = false }
    }

    @ViewBuilder private var editGoalSheet: some View {
        if permitted, let item, item.goalCanEdit {
            NavigationStack {
                NexusActivityGoalEditor(model: model, sourceServer:source.server, sourceLogin:source.login, existing: item,
                                        candidates: candidates) { saved in
                    self.item = saved
                    requestID = UUID(); loading = false
                    Task { await load() }
                }
            }
        }
    }

    private func goalEditEntry(_ item: NexusActivityItem) -> some View {
        Section("目标") {
            Button { showGoalEditor = true } label: {
                Label("编辑目标与关联任务", systemImage: "square.and.pencil")
                    .frame(minHeight: 44)
            }.disabled(!item.goalCanEdit || !permitted).buttonStyle(NexusPressStyle())
                .accessibilityIdentifier("dot.activity.editGoal")
            if !item.goalCanEdit {
                Text("手动原始目标字段或版本尚未返回，避免用聚合进展覆盖原记录，暂不能编辑。")
                    .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
            }
        }
    }

    private func detailHeader(_ item: NexusActivityItem) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(item.title.isEmpty ? "标题未获取" : item.title).font(NexusFont.title)
                Text(item.statusLabel)
                    .font(NexusFont.footnote.weight(.medium))
                    .foregroundStyle(item.group == .needsAttention ? Color.nexusWarning : Color.nexusTextSecondary)
                Text(item.progress.isEmpty ? "最新进展未获取" : item.progress)
                    .font(NexusFont.body).textSelection(.enabled)
                Text(activitySourceName(item.source) + " · " + nexusTimeAgo(item.updated_at))
                    .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
            }.padding(.vertical, 6)
        }.listRowBackground(Color.clear)
    }

    @ViewBuilder private func targetSection(_ target: NexusActivityTarget) -> some View {
        Section("关联来源") {
            if let route = target.route, model.chatPrivacyTargetPermits(route) {
                if route.type == "task", let agent = route.agent, !agent.isEmpty {
                    NavigationLink {
                        TaskDetailV2View(model: model, agent: agent, taskId: route.id)
                            .nexusVisibleNavigationBar()
                    } label: { Label("查看任务完整详情", systemImage: "checklist") }
                    .accessibilityIdentifier("dot.activity.taskDetail")
                } else if route.type != "task" {
                    Button {
                        guard permitted, model.chatPrivacyTargetPermits(route) else { return }
                        model.openTarget(route)
                    } label: { Label("前往关联来源", systemImage: "arrow.up.right.square") }
                } else {
                    Text("任务来源身份未确认。").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                }
            } else {
                Text("该关联入口尚不可用。").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
            }
        }
    }

    @ViewBuilder private func linkedSection(_ item: NexusActivityItem) -> some View {
        if let tasks = item.linked_tasks, !tasks.isEmpty {
            Section("关联任务") {
                ForEach(tasks) { task in linkedRow(task) }
            }
        }
    }

    @ViewBuilder private func linkedRow(_ task: NexusActivityItem) -> some View {
        if activityPermits(model, task.target) {
            if let target = task.target?.route, target.type == "task", let agent = target.agent, !agent.isEmpty {
                NavigationLink {
                    TaskDetailV2View(model: model, agent: agent, taskId: target.id).nexusVisibleNavigationBar()
                } label: { NexusActivityRow(item: task, permitted: true) }
            } else {
                NexusActivityRow(item: task, permitted: true)
            }
        } else {
            NexusActivityRow(item: task, permitted: false)
        }
    }

    private func load() async {
        guard permitted, let server = context, let path = NexusActivityEndpoint.detail(id: id) else { return }
        let token = UUID(); requestID = token
        loading = true; problem = nil
        if loadedServer != server { item = nil }
        let client = model.client
        defer { if requestID == token { loading = false } }
        do {
            let payload: NexusActivityDetail = try await client.decode(NexusActivityDetail.self, path: path)
            guard !Task.isCancelled, requestID == token, context == server,
                  client.cookie == model.client.cookie else { return }
            guard payload.item.id == id else { item=nil;loadedServer=nil;receivedTarget=nil;problem = "活动身份不匹配，未打开详情。"; return }
            receivedTarget = payload.item.target
            guard activityPermits(model, receivedTarget) else {
                item = nil; loadedServer = nil
                return
            }
            item = payload.item
            loadedServer = server
        } catch {
            guard !Task.isCancelled, requestID == token, context == server,
                  client.cookie == model.client.cookie else { return }
            if let api = error as? APIError, api.statusCode == 401 {
                model.handleUnauthorized(); item = nil; loadedServer = nil; return
            }
            if let api=error as? APIError, [403,404].contains(api.statusCode ?? 0) {item=nil;loadedServer=nil;receivedTarget=nil;showGoalEditor=false}
            problem = activityReadError(error)
        }
    }
}
