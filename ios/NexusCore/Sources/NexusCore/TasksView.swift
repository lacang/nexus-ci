import SwiftUI

struct TasksView: View {
    @ObservedObject var model: AppModel
    @State private var query = ""
    @State private var agentFilter = "all"
    @State private var readingTasks = false

    private var agents:[String] {
        let rows=((model.tasksV2?.tasks ?? []) + (model.tasksV2?.history ?? [])).filter { $0.schedule_scope == "engineering" || $0.schedule_scope == nil && !["cron","scheduled","job"].contains($0.kind ?? "") }
        return Set(rows.compactMap(\.agent).filter{!$0.isEmpty}).union(agentFilter=="all" ? [] : [agentFilter]).sorted()
    }
    private struct RowKey:Hashable { let source:String; let task:String }
    private struct IndexedTask:Identifiable {let id:RowKey;let task:TaskV2}
    private func indexed(_ rows:[TaskV2])->[IndexedTask] {
        var seen=Set<RowKey>()
        return rows.compactMap {t in
            let key=RowKey(source:t.agent ?? "",task:t.id)
            guard seen.insert(key).inserted else {return nil}
            return IndexedTask(id:key,task:t)
        }
    }
    private var filter: TaskV2Filter { TaskV2Filter(query: query, agent: agentFilter) }
    private var running: [TaskV2] { filter.apply((model.tasksV2?.tasks ?? []).filter { $0.schedule_scope == "engineering" || $0.schedule_scope == nil && !["cron","scheduled","job"].contains($0.kind ?? "") }) }
    private var scheduled: [TaskV2] { filter.apply((model.tasksV2?.scheduled ?? []).filter { $0.schedule_scope == "engineering" }) }
    private var history: [TaskV2] { filter.apply((model.tasksV2?.history ?? []).filter { $0.schedule_scope == "engineering" || $0.schedule_scope == nil && !["cron","scheduled","job"].contains($0.kind ?? "") }) }

    var body: some View {
        NavigationStack {
            List {
                if let err = model.tasksV2Error {
                    Section { ErrorBanner(err,retrying:readingTasks) { Task { await refreshTasks() } } }
                }
                if let errs = model.tasksV2?.errors, !errs.isEmpty {
                    Section {
                        ForEach(Array(errs.keys.sorted()), id: \.self) { key in
                            if let msg = errs[key], !msg.isEmpty {
                                Text("\(key)：\(msg)").font(NexusFont.caption).foregroundStyle(Color.nexusWarning)
                            }
                        }
                    } header: {
                        Text("部分来源不可达")
                    }
                }
                Section {
                    NexusGlassSearchField(text:$query,prompt:"搜索任务或阶段",clearLabel:"清除任务搜索")
                    HStack(spacing: NexusSpace.sm) {
                        Menu {
                            Button("全部智能体") { agentFilter = "all" }
                            ForEach(agents, id: \.self) { a in
                                Button(model.agentName(a)) { agentFilter = a }
                            }
                        } label: {
                            HStack(spacing: NexusSpace.xs) {
                                Image(systemName: "line.3.horizontal.decrease.circle")
                                Text(agentFilter == "all" ? "全部智能体" : model.agentName(agentFilter))
                                Image(systemName: "chevron.down").font(.caption2)
                            }
                            .font(NexusFont.caption)
                        }
                        Spacer()
                        if let fetched = model.tasksV2?.fetched_at {
                            Text("更新于 \(nexusTimeAgo(fetched))").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                        }
                        Button { Task { await refreshTasks() } } label: {
                            Group {
                                if readingTasks { ProgressView().controlSize(.small) }
                                else { Image(systemName:"arrow.clockwise") }
                            }.frame(width:44,height:44).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless).disabled(readingTasks)
                        .accessibilityLabel(readingTasks ? "正在刷新任务" : "刷新任务")
                    }
                }
                taskGroups
            }
            .listStyle(.plain)
            .nexusNavigationSurface()
            .navigationTitle("任务")
            .nexusGlobalToolbar(model)
            .refreshable { await refreshTasks() }
            .task { await refreshTasks() }
        }
    }

    @MainActor private func refreshTasks() async {
        guard !readingTasks else { return }
        readingTasks = true
        defer { readingTasks = false }
        await model.refreshTasksV2()
    }

    @ViewBuilder private var taskGroups: some View {
        let live = running, plans = scheduled, past = history
        if !live.isEmpty { taskSection("运行中", tasks: live) }
        if !plans.isEmpty { taskSection("定时", tasks: plans) }
        if !past.isEmpty { taskSection("历史", tasks: past) }
        if live.isEmpty && plans.isEmpty && past.isEmpty && model.tasksV2Error == nil {
            if model.tasksV2 == nil {
                LoadingRow("正在读取任务…")
            } else {
                let filtered = !query.isEmpty || agentFilter != "all"
                EmptyStateView(filtered ? "没有匹配的任务" : "暂无可显示的任务",
                    systemImage: filtered ? "magnifyingglass" : "checklist",
                    description: filtered ? "试试其他关键词或智能体。" : "下拉刷新已接入的来源。")
            }
        }
    }

    private func taskSection(_ title: String, tasks: [TaskV2]) -> some View {
        let rows = indexed(tasks)
        return Section {
                ForEach(rows) { item in
                    let t=item.task
                    if let node=t.agent,!node.isEmpty {
                        NavigationLink { TaskDetailV2View(model:model,agent:node,taskId:t.id) } label: { TaskV2Row(model:model,task:t) }
                    } else {
                        VStack(alignment:.leading) {
                            TaskV2Row(model:model,task:t)
                            Text("来源未确认，暂不能打开详情。").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
        } header: {
            HStack {
                Text(title)
                Spacer()
                Text("\(rows.count)").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
            }
        }
    }
}

struct TaskV2Row: View {
    @ObservedObject var model: AppModel
    let task: TaskV2

    var body: some View {
        VStack(alignment: .leading, spacing: NexusSpace.xs) {
            HStack(spacing: NexusSpace.xs) {
                Text(nexusOrMissing(task.title ?? task.goal ?? task.id))
                    .font(NexusFont.footnote.weight(.medium))
                    .foregroundStyle(Color.nexusTextPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let status = task.status, !status.isEmpty {
                    StatusPill(status, tone: NexusTone.status(status))
                } else if let stage = task.stage, !stage.isEmpty {
                    StatusPill(stage, tone: .accent)
                }
            }
            HStack(spacing: NexusSpace.xs) {
                StatusPill(model.agentName(task.agent ?? ""), tone: .neutral)
                if let d = task.device, !d.isEmpty { Text(d).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary) }
                if let stage = task.stage, !stage.isEmpty, let state = task.status, !state.isEmpty, stage != state {
                    Text("· \(stage)").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                }
                Spacer()
                Text(nexusTimeAgo(task.updated_at ?? task.started_at)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                if !(task.timestamp_warnings ?? []).isEmpty { Image(systemName:"clock.badge.exclamationmark").accessibilityLabel("部分时间不可读取").foregroundStyle(Color.nexusWarning) }
            }
            if let goal = task.goal, !goal.isEmpty, let title = task.title, !title.isEmpty, goal != title {
                Text(goal).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).lineLimit(2)
            }
        }
        .padding(.vertical, NexusSpace.xxs)
    }
}

struct TaskDetailV2View: View {
    @ObservedObject var model: AppModel
    let agent: String
    let taskId: String
    @State private var detail: TaskV2Detail?
    @State private var error: String?
    @State private var loading = true
    @State private var selectedDeliverable: SelectedDeliverable?
    private struct Scope:Hashable { let server:String; let login:String; let agent:String; let task:String }
    @State private var loadedScope:Scope?
    // Pin both the task and its actual stop resource when the dialog opens.
    // A task can be reassigned to another session while an SSE refresh is in flight.
    private struct StopReview { let scope:Scope; let path:String }
    @State private var stopReview:StopReview?
    @State private var writing:UUID?
    @State private var reading:UUID?
    @State private var reread=false
    @State private var stopRequested=false
    @State private var confirmStop=false
    @State private var actionError:String?
    @State private var actionNote:String?
    @State private var showUnlock=false
    @State private var canUnlock=false
    private var scope:Scope? {
        guard model.authenticated, !model.locked, let login=model.cookie, !login.isEmpty, !agent.isEmpty, !taskId.isEmpty else {return nil}
        return Scope(server:model.serverURL,login:login,agent:agent,task:taskId)
    }
    private var matchingEvent:Int? {
        model.events.last(where:{ $0.agent==agent && $0.task_id==taskId })?.seq
    }
    /// A cached or changed row can be displayed, but cannot authorize a destructive request.
    private var verifiedTask:TaskV2? {
        guard let scope, loadedScope==scope, let t=detail?.task, t.id==taskId, t.agent==agent else {return nil}
        return t
    }

    private var task: TaskV2? { verifiedTask }

    var body: some View {
        List {
            if let err=error { Section { ErrorBanner(err,retrying:loading || reading != nil) { Task { await load() } } } }
            if let actionError {
                Section {
                    Label(actionError,systemImage:"exclamationmark.triangle").foregroundStyle(Color.nexusWarning)
                    if canUnlock { Button("口令解锁（解锁后仍需重新确认停止）") {showUnlock=true} }
                }
            }
            if let actionNote { Section { Label(actionNote,systemImage:"info.circle").foregroundStyle(.secondary) } }
            if loading && verifiedTask == nil {
                Section { LoadingRow("正在读取任务详情…") }
            }
            if let t = task {
                overviewSection(t)
                activitySections(t)
                sourceSessionSection(t)
                if let target=verifiedTask, target.can_stop == true && isTaskActive(target.status) {
                    let supported=NexusTaskStopIntent.target(target) != nil
                    Section {
                        Button(role:.destructive) {
                            guard let scope, let intent=NexusTaskStopIntent.target(target), writing==nil, !stopRequested else {return}
                            stopReview=StopReview(scope:scope,path:intent.path); confirmStop=true
                        } label: {
                            Label(writing != nil ? "正在请求停止…" : stopRequested ? "已提交停止请求" : "停止任务",systemImage:"stop.circle")
                        }.disabled(!supported || writing != nil || stopRequested)
                        if !supported {Text("来源未提供可核实的停止目标，不能向其他会话发送停止请求。").font(.caption).foregroundStyle(.secondary)}
                    }
                }
            } else if error == nil && !loading {
                Section {
                    EmptyStateView("任务不存在", systemImage: "questionmark.circle", description: "服务端未返回该任务。")
                }
            }
        }
        .listStyle(.plain)
        .nexusNavigationSurface()
        .navigationTitle(task?.title ?? "任务详情")
        .refreshable { await load() }
        .task(id:scope) {
            reading=nil; reread=false; writing=nil; stopReview=nil; stopRequested=false; confirmStop=false
            selectedDeliverable=nil
            detail=nil; loadedScope=nil; error=nil; actionError=nil; actionNote=nil; canUnlock=false; showUnlock=false
            await load()
        }
        .onChange(of:matchingEvent) { newValue in
            guard newValue != nil else {return}
            Task { await load(silent:true) }
        }
        .sheet(isPresented:$showUnlock) { UnlockSheet(model:model) { canUnlock=false } }
        .sheet(item: $selectedDeliverable) { sel in
            DeliverablePreviewSheet(selection: sel)
        }
        .confirmationDialog("停止这个任务？", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("停止", role: .destructive) {
                guard let review=stopReview,review.scope==scope,writing==nil,!stopRequested else {return}
                stopReview=nil
                guard let t=verifiedTask,t.can_stop==true,isTaskActive(t.status),
                      NexusTaskStopIntent.target(t)?.path==review.path else {
                    actionError="任务状态或来源会话已变更，未发送停止请求。请查看最新详情后重新确认。"
                    canUnlock=false
                    return
                }
                let target=review.scope, request=UUID(); writing=request; actionError=nil; actionNote=nil; canUnlock=false
                Task { @MainActor in
                    guard scope==target,writing==request else {return}
                    guard let latest=verifiedTask, isTaskActive(latest.status),
                          NexusTaskStopIntent.target(latest)?.path == review.path else {
                        writing=nil
                        actionError="来源会话已变更，未发送停止请求。请重新确认。"
                        return
                    }
                    let r=await model.stopV2Task(latest)
                    guard scope==target,writing==request else {return}
                    writing=nil
                    if r.ok { stopRequested=true; actionNote="已提交停止请求；最终状态以服务端任务详情为准。" }
                    else { actionError=r.message ?? "服务端未确认停止。"; canUnlock=r.needsUnlock }
                    await load()
                }
            }
            Button("取消", role: .cancel) { stopReview=nil }
        } message: {
            Text(agent=="dsh-mac" ? "向这条 Mac 任务提交取消请求；不会取消其他任务。" : "向该任务已核实的来源会话提交中断当前回复的请求。不会取消其他会话或定时计划。")
        }
    }

    @ViewBuilder private func sourceSessionSection(_ t:TaskV2) -> some View {
        if let node=t.session_agent, ["hermes","dsh"].contains(node), let sid=t.session_id,
           !sid.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            Section("来源会话") {
                Button {
                    guard let origin=scope, let current=verifiedTask,current.session_agent==node,current.session_id==sid,
                          model.streaming[node] != true else {return}
                    model.showFeatureHub=false;model.showOpsCenter=false;model.pendingTarget=nil
                    model.selectedTab = .chat; model.showDSHWebHub=false
                    let engine:ChatEngine = node=="hermes" ? .hermes : .dsh
                    model.selectedEngine=engine; UserDefaults.standard.set(engine.storageKey,forKey:"nexus.selectedEngine")
                    model.chatError=nil
                    Task { @MainActor in
                        guard model.authenticated,!model.locked,model.cookie==origin.login,model.serverURL==origin.server,
                              model.selectedEngine==engine,model.selectedTab == .chat else {return}
                        await model.selectSession(node,sid)
                    }
                } label: { Label("返回原始"+(node=="hermes" ? " Hermes " : " DSH ")+"会话",systemImage:"arrowshape.turn.up.left") }
                    .disabled(verifiedTask==nil || model.streaming[node]==true)
                if model.streaming[node]==true { Text("该节点正在回复，结束后可打开原始会话。").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    private func hasText(_ value: String?) -> Bool {
        value?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty == false
    }

    @ViewBuilder private func activitySections(_ t: TaskV2) -> some View {
        if t.blockers?.contains(where: { hasText($0) }) == true { blockersSection(t) }
        if t.completed?.contains(where: { hasText($0) }) == true { completedSection(t) }
        if t.results?.isEmpty == false { resultsSection(t) }
        if t.deliverables?.isEmpty == false { deliverablesSection(t) }
        if t.actions?.isEmpty == false { actionsSection(t) }
        if detail?.events?.isEmpty == false || detail?.timeline?.isEmpty == false { eventsSection }
    }

    private func overviewSection(_ t: TaskV2) -> some View {
        Section {
            VStack(alignment:.leading,spacing:10) {
                HStack {
                    Text(model.agentName(t.agent ?? agent)).font(.headline)
                    Spacer()
                    StatusPill(t.status ?? "状态未知",tone:NexusTone.status(t.status))
                }
                if let goal=t.goal, hasText(goal) { Text(goal).font(.body).textSelection(.enabled) }
                if let stage=t.stage, hasText(stage), stage != t.status {
                    Label(stage,systemImage:"arrow.triangle.branch").font(.subheadline).foregroundStyle(.secondary)
                }
                if let next=t.next_plan, hasText(next) {
                    Label(next,systemImage:"arrow.right.circle").font(.subheadline)
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(16).nexusGlass(radius:22)
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
            DisclosureGroup("执行详情") {
                KeyValueRow("智能体标识", t.agent ?? agent)
                KeyValueRow("执行设备", t.device)
                KeyValueRow("类型", t.kind)
                KeyValueRow("开始时间", nexusClock(t.started_at))
                KeyValueRow("更新时间", nexusClock(t.updated_at))
                KeyValueRow("结束时间", nexusClock(t.finished_at))
                KeyValueRow("耗时", nexusDuration(t.elapsed_sec))
                KeyValueRow("消耗", consumptionText(t.consumption))
                KeyValueRow("来源", t.source)
                Text("仅显示来源已返回的进展和交付物，缺少回执时无法判断是否完成。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func consumptionText(_ c: TaskConsumption?) -> String {
        guard let c else { return "未获取到" }
        var parts: [String] = []
        if let tokens = c.tokens {
            if let d = tokens.doubleValue {
                parts.append("tokens \(nexusTokens(d))")
            } else {
                let s = tokens.displayText
                if !s.isEmpty { parts.append("tokens \(s)") }
            }
        }
        if let cost = c.cost_usd { parts.append(String(format: "费用 $%.4f", cost)) }
        if let src = c.source, !src.isEmpty { parts.append("来源 \(src)") }
        return parts.isEmpty ? "未获取到" : parts.joined(separator: " · ")
    }

    private func blockersSection(_ t: TaskV2) -> some View {
        Section("阻塞") {
            let blockers = (t.blockers ?? []).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if blockers.isEmpty {
                Text("未获取到").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(Array(blockers.enumerated()), id: \.offset) { _, b in
                    Label(b, systemImage: "exclamationmark.triangle")
                        .font(NexusFont.footnote)
                        .foregroundStyle(Color.nexusWarning)
                }
            }
        }
    }

    private func completedSection(_ t: TaskV2) -> some View {
        Section("已完成") {
            let done = (t.completed ?? []).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if done.isEmpty {
                Text("未获取到").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(Array(done.enumerated()), id: \.offset) { _, item in
                    Label(item, systemImage: "checkmark.circle")
                        .font(NexusFont.footnote)
                        .foregroundStyle(Color.nexusTextPrimary)
                }
            }
        }
    }

    private func actionsSection(_ t: TaskV2) -> some View {
        Section("动作") {
            let actions = t.actions ?? []
            if actions.isEmpty {
                Text("未获取到").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(actions) { a in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        HStack(spacing: NexusSpace.xs) {
                            Text(a.name ?? "动作").font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                            if let s = a.status, !s.isEmpty { StatusPill(s, tone: NexusTone.status(s)) }
                            Spacer()
                            Text(nexusTimeAgo(a.ts)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                        }
                        if let d = a.detail, !d.isEmpty {
                            Text(d).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).lineLimit(4)
                        }
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
        }
    }

    private func resultsSection(_ t: TaskV2) -> some View {
        Section("成果") {
            let results = t.results ?? []
            if results.isEmpty {
                Text("未获取到").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(results) { r in
                    deliverableRow(r)
                }
            }
        }
    }

    private func deliverablesSection(_ t: TaskV2) -> some View {
        Section("交付物") {
            let ds = t.deliverables ?? []
            if ds.isEmpty {
                Text("未获取到").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(ds) { d in
                    deliverableRow(d)
                }
            }
        }
    }

    private func deliverableRow(_ r: TaskResultV2) -> some View {
        VStack(alignment: .leading, spacing: NexusSpace.xs) {
            HStack(spacing: NexusSpace.xs) {
                Text(r.name ?? "未命名").font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                Spacer()
                if r.text?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty == false || r.url?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty == false {
                    Button("预览") {
                        guard verifiedTask != nil else {return}
                        selectedDeliverable = SelectedDeliverable(name:r.name ?? "交付物",text:r.text ?? "",url:r.url)
                    }.buttonStyle(.borderless).font(NexusFont.caption)
                } else {
                    Text("只有名称，暂无可预览内容").font(NexusFont.caption).foregroundStyle(.secondary)
                }
                if let text = r.text,!text.isEmpty { CopyButton(text,label:"复制内容") }
            }
            if let url = r.url, !url.isEmpty {
                NexusEvidenceLink(raw:url)
                Text(url).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextSecondary).lineLimit(2).textSelection(.enabled)
            }
            if let text = r.text, !text.isEmpty {
                Text(text).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).lineLimit(3)
            }
        }
        .padding(.vertical, NexusSpace.xxs)
    }

    private var eventsSection: some View {
        Section("实时事件") {
            let events = detail?.events ?? []
            if !events.isEmpty {
                ForEach(Array(events.enumerated()), id: \.offset) { _, ev in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        HStack(spacing: NexusSpace.xs) {
                            if let seq = ev.seq { Text("#\(seq)").font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary) }
                            Text(ev.type ?? "事件").font(NexusFont.caption.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
                            Spacer()
                            Text(nexusTimeAgo(ev.ts)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                        }
                        if let data = ev.data, !data.displayText.isEmpty {
                            Text(data.displayText).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).lineLimit(5).textSelection(.enabled)
                        }
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
            if let timeline = detail?.timeline, !timeline.isEmpty {
                if !events.isEmpty { Divider() }
                Text("时间线").font(NexusFont.caption.weight(.semibold)).foregroundStyle(Color.nexusTextSecondary)
                ForEach(Array(timeline.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        Text(item.label ?? item.type ?? "事件").font(NexusFont.caption.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                        if let t = item.text, !t.isEmpty {
                            Text(t).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(4)
                        }
                        Text(nexusClock(item.ts)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                    }
                }
            }
        }
    }

    private func isTaskActive(_ status: String?) -> Bool {
        let s = (status ?? "").lowercased()
        return !["completed", "done", "success", "failed", "error", "cancelled", "canceled", "stopped", "finished"].contains(s)
    }

    @MainActor private func load(silent:Bool=false) async {
        guard let target=scope else {loading=false;return}
        if reading != nil {reread=true;return}
        let request=UUID();reading=request
        if !silent {loading=true}
        defer {if reading==request {reading=nil;loading=false}}
        repeat {
            reread=false
            let r=await model.taskDetailV2(agent:target.agent,id:target.task)
            guard !Task.isCancelled,scope==target,reading==request else {return}
            if let d=r.detail,let task=d.task,task.id==target.task,task.agent==target.agent {
                detail=d;loadedScope=target;error=nil
            } else {
                loadedScope=nil
                selectedDeliverable=nil
                error=r.error ?? "服务器没有返回该任务的详情。"
            }
        } while reread
    }
}
