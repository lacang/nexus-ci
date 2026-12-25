import SwiftUI
import NexusDesignTokens

struct TasksView: View {
    @ObservedObject var model: AppModel
    @State private var query = ""
    @State private var agentFilter = "all"

    private var filter: TaskV2Filter { TaskV2Filter(query: query, agent: agentFilter) }
    private var running: [TaskV2] { filter.apply(model.tasksV2?.tasks ?? []) }
    private var scheduled: [TaskV2] { filter.apply(model.tasksV2?.scheduled ?? []) }
    private var history: [TaskV2] { filter.apply(model.tasksV2?.history ?? []) }

    var body: some View {
        NavigationStack {
            List {
                if let err = model.tasksV2Error {
                    Section { ErrorBanner(err) { Task { await model.refreshTasksV2() } } }
                    .listRowBackground(Color.clear)
                }
                if let errs = model.tasksV2?.errors, !errs.isEmpty {
                    Section {
                        ForEach(Array(errs.keys.sorted()), id: \.self) { key in
                            if let msg = errs[key], !msg.isEmpty {
                                Text(CoreL10n.format("fmt.fullwidthColonPair", String(describing: key), String(describing: msg))).font(NexusFont.caption).foregroundStyle(Color.nexusWarning)
                            }
                        }
                    } header: {
                        Text(CoreL10n.string("部分来源不可达"))
                    }
                    .listRowBackground(Color.clear)
                }
                Section {
                    HStack(spacing: NexusSpace.sm) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Color.nexusTextTertiary)
                        TextField(CoreL10n.string("搜索标题、目标、智能体、阶段"), text: $query).autocorrectionDisabled()
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(Color.nexusTextTertiary)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    HStack(spacing: NexusSpace.sm) {
                        Menu {
                            Button(CoreL10n.string("全部智能体")) { agentFilter = "all" }
                            ForEach(["hermes", "dsh", "dsh-mac", "codex", "zero"], id: \.self) { a in
                                Button(model.agentName(a)) { agentFilter = a }
                            }
                        } label: {
                            HStack(spacing: NexusSpace.xs) {
                                Image(systemName: "line.3.horizontal.decrease.circle")
                                Text(agentFilter == "all" ? CoreL10n.string("全部智能体") : model.agentName(agentFilter))
                                Image(systemName: "chevron.down").font(.caption2)
                            }
                            .font(NexusFont.caption)
                        }
                        Spacer()
                        if let fetched = model.tasksV2?.fetched_at {
                            Text(CoreL10n.format("更新于 %@", String(describing: nexusTimeAgo(fetched)))).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                        }
                        Button { Task { await model.refreshTasksV2() } } label: {
                            Image(systemName: "arrow.clockwise").font(.caption)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .listRowBackground(Color.clear)
                taskSection(CoreL10n.string("运行中"), tasks: running, emptyText: CoreL10n.string("当前没有运行中的任务"))
                taskSection(CoreL10n.string("定时"), tasks: scheduled, emptyText: CoreL10n.string("没有可展示的定时任务"))
                taskSection(CoreL10n.string("历史"), tasks: history, emptyText: CoreL10n.string("暂无历史任务"))
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(NexusBackdrop())
            .navigationTitle(CoreL10n.string("任务"))
            .nexusGlobalToolbar(model)
            .refreshable { await model.refreshTasksV2() }
            .task { await model.refreshTasksV2() }
        }
    }

    @ViewBuilder
    private func taskSection(_ title: String, tasks: [TaskV2], emptyText: String) -> some View {
        Section {
            if tasks.isEmpty {
                Text(emptyText).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                    .padding(.vertical, NexusSpace.xs)
            } else {
                ForEach(tasks) { t in
                    NavigationLink {
                        TaskDetailV2View(model: model, agent: t.agent ?? "hermes", taskId: t.id)
                    } label: {
                        TaskV2Row(model: model, task: t)
                    }
                }
            }
        } header: {
            HStack(spacing: NexusSpace.sm) {
                NexusGlassSectionHeader(title, style: .compact)
                Spacer(minLength: 0)
                Text("\(tasks.count)").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
            }
        }
        .listRowBackground(Color.clear)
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
                if let stage = task.stage, !stage.isEmpty {
                    Text(CoreL10n.format("fmt.middleDot", String(describing: stage))).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                }
                Spacer()
                Text(nexusTimeAgo(task.updated_at ?? task.started_at)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
            }
            if let goal = task.goal, !goal.isEmpty {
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
    @State private var confirmStop = false
    @State private var actionError: String?

    private var cachedTask: TaskV2? {
        let all = (model.tasksV2?.tasks ?? []) + (model.tasksV2?.scheduled ?? []) + (model.tasksV2?.history ?? [])
        return all.first { ($0.agent ?? "") == agent && $0.id == taskId }
    }
    private var task: TaskV2? { detail?.task ?? cachedTask }

    var body: some View {
        List {
            if let err = error ?? actionError {
                Section { ErrorBanner(err) { Task { await load() } } }
                .listRowBackground(Color.clear)
            }
            if loading && detail == nil && cachedTask == nil {
                Section { LoadingRow(CoreL10n.string("正在读取任务详情…")) }
                .listRowBackground(Color.clear)
            }
            if let t = task {
                overviewSection(t)
                blockersSection(t)
                completedSection(t)
                actionsSection(t)
                resultsSection(t)
                deliverablesSection(t)
                eventsSection
                if t.can_stop == true && isTaskActive(t.status) {
                    Section {
                        Button(role: .destructive) { confirmStop = true } label: {
                            Label(CoreL10n.string("停止任务"), systemImage: "stop.circle")
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            } else if error == nil && !loading {
                Section {
                    EmptyStateView(CoreL10n.string("任务不存在"), systemImage: "questionmark.circle", description: CoreL10n.string("服务端未返回该任务。"))
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NexusBackdrop())
        .navigationTitle(task?.title ?? CoreL10n.string("任务详情"))
        .refreshable { await load() }
        .task { await load() }
        .onChange(of: model.lastEventSeq) { _ in
            if task == nil || isTaskActive(task?.status) {
                Task { await load(silent: true) }
            }
        }
        .sheet(item: $selectedDeliverable) { sel in
            DeliverablePreviewSheet(selection: sel)
        }
        .confirmationDialog(CoreL10n.string("停止这个任务？"), isPresented: $confirmStop, titleVisibility: .visible) {
            Button(CoreL10n.string("停止"), role: .destructive) {
                if let t = task {
                    Task {
                        let r = await model.stopV2Task(t)
                        if let msg = r.message { actionError = r.ok ? nil : msg }
                        await load()
                        if r.ok { await model.refreshTasksV2() }
                    }
                }
            }
            Button(CoreL10n.string("取消"), role: .cancel) {}
        } message: {
            Text(task?.title ?? "")
        }
    }

    private func overviewSection(_ t: TaskV2) -> some View {
        Section(CoreL10n.string("概况")) {
            KeyValueRow(CoreL10n.string("目标"), t.goal)
            HStack(alignment: .top, spacing: NexusSpace.md) {
                Text(CoreL10n.string("负责智能体")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary).frame(width: 76, alignment: .leading)
                Text(CoreL10n.format("fmt.parenPair", String(describing: model.agentName(t.agent ?? agent)), String(describing: t.agent ?? agent))).font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary)
                Spacer()
            }
            KeyValueRow(CoreL10n.string("执行设备"), t.device)
            KeyValueRow(CoreL10n.string("类型"), t.kind)
            HStack {
                Text(CoreL10n.string("状态")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary).frame(width: 76, alignment: .leading)
                StatusPill(t.status ?? CoreL10n.string("未获取到"), tone: NexusTone.status(t.status))
                Spacer()
            }
            KeyValueRow(CoreL10n.string("阶段"), t.stage)
            KeyValueRow(CoreL10n.string("开始时间"), nexusClock(t.started_at))
            KeyValueRow(CoreL10n.string("更新时间"), nexusClock(t.updated_at))
            KeyValueRow(CoreL10n.string("结束时间"), nexusClock(t.finished_at))
            KeyValueRow(CoreL10n.string("耗时"), nexusDuration(t.elapsed_sec))
            KeyValueRow(CoreL10n.string("消耗"), consumptionText(t.consumption))
            KeyValueRow(CoreL10n.string("后续计划"), t.next_plan)
            KeyValueRow(CoreL10n.string("来源"), t.source)
        }
        .listRowBackground(Color.clear)
    }

    private func consumptionText(_ c: TaskConsumption?) -> String {
        guard let c else { return CoreL10n.string("未获取到") }
        var parts: [String] = []
        if let tokens = c.tokens {
            if let d = tokens.doubleValue {
                parts.append("tokens \(nexusTokens(d))")
            } else {
                let s = tokens.displayText
                if !s.isEmpty { parts.append("tokens \(s)") }
            }
        }
        if let cost = c.cost_usd { parts.append(String(format: CoreL10n.string("费用 $%.4f"), cost)) }
        if let src = c.source, !src.isEmpty { parts.append(CoreL10n.format("来源 %@", String(describing: src))) }
        return parts.isEmpty ? CoreL10n.string("未获取到") : parts.joined(separator: " · ")
    }

    private func blockersSection(_ t: TaskV2) -> some View {
        Section(CoreL10n.string("阻塞")) {
            let blockers = (t.blockers ?? []).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if blockers.isEmpty {
                Text(CoreL10n.string("未获取到")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(Array(blockers.enumerated()), id: \.offset) { _, b in
                    Label(b, systemImage: "exclamationmark.triangle")
                        .font(NexusFont.footnote)
                        .foregroundStyle(Color.nexusWarning)
                }
            }
        }
        .listRowBackground(Color.clear)
    }

    private func completedSection(_ t: TaskV2) -> some View {
        Section(CoreL10n.string("已完成")) {
            let done = (t.completed ?? []).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if done.isEmpty {
                Text(CoreL10n.string("未获取到")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(Array(done.enumerated()), id: \.offset) { _, item in
                    Label(item, systemImage: "checkmark.circle")
                        .font(NexusFont.footnote)
                        .foregroundStyle(Color.nexusTextPrimary)
                }
            }
        }
        .listRowBackground(Color.clear)
    }

    private func actionsSection(_ t: TaskV2) -> some View {
        Section(CoreL10n.string("动作")) {
            let actions = t.actions ?? []
            if actions.isEmpty {
                Text(CoreL10n.string("未获取到")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(actions) { a in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        HStack(spacing: NexusSpace.xs) {
                            Text(a.name ?? CoreL10n.string("动作")).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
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
        .listRowBackground(Color.clear)
    }

    private func resultsSection(_ t: TaskV2) -> some View {
        Section(CoreL10n.string("成果")) {
            let results = t.results ?? []
            if results.isEmpty {
                Text(CoreL10n.string("未获取到")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(results) { r in
                    deliverableRow(r)
                }
            }
        }
        .listRowBackground(Color.clear)
    }

    private func deliverablesSection(_ t: TaskV2) -> some View {
        Section(CoreL10n.string("交付物")) {
            let ds = t.deliverables ?? []
            if ds.isEmpty {
                Text(CoreL10n.string("未获取到")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(ds) { d in
                    deliverableRow(d)
                }
            }
        }
        .listRowBackground(Color.clear)
    }

    private func deliverableRow(_ r: TaskResultV2) -> some View {
        VStack(alignment: .leading, spacing: NexusSpace.xs) {
            HStack(spacing: NexusSpace.xs) {
                Text(r.name ?? CoreL10n.string("未命名")).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                Spacer()
                Button(CoreL10n.string("预览")) {
                    selectedDeliverable = SelectedDeliverable(name: r.name ?? CoreL10n.string("交付物"), text: r.text ?? "", url: r.url)
                }
                .font(NexusFont.caption)
                if let text = r.text, !text.isEmpty {
                    Button(CoreL10n.string("复制")) { NexusPlatform.copy(text) }.font(NexusFont.caption)
                }
            }
            if let url = r.url, !url.isEmpty {
                Text(url).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextSecondary).lineLimit(2).textSelection(.enabled)
            }
            if let text = r.text, !text.isEmpty {
                Text(text).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).lineLimit(3)
            }
        }
        .padding(.vertical, NexusSpace.xxs)
    }

    private var eventsSection: some View {
        Section(CoreL10n.string("实时事件")) {
            let events = detail?.events ?? []
            if events.isEmpty {
                Text(CoreL10n.string("未获取到")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(Array(events.enumerated()), id: \.offset) { _, ev in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        HStack(spacing: NexusSpace.xs) {
                            if let seq = ev.seq { Text(CoreL10n.format("fmt.hashNumber", String(describing: seq))).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary) }
                            Text(ev.type ?? CoreL10n.string("事件")).font(NexusFont.caption.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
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
                Divider()
                Text(CoreL10n.string("时间线")).font(NexusFont.caption.weight(.semibold)).foregroundStyle(Color.nexusTextSecondary)
                ForEach(Array(timeline.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        Text(item.label ?? item.type ?? CoreL10n.string("事件")).font(NexusFont.caption.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                        if let t = item.text, !t.isEmpty {
                            Text(t).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(4)
                        }
                        Text(nexusClock(item.ts)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                    }
                }
            }
        }
        .listRowBackground(Color.clear)
    }

    private func isTaskActive(_ status: String?) -> Bool {
        let s = (status ?? "").lowercased()
        return !["completed", "done", "success", "failed", "error", "cancelled", "canceled", "stopped", "finished"].contains(s)
    }

    private func load(silent: Bool = false) async {
        if !silent { loading = true }
        defer { loading = false }
        let r = await model.taskDetailV2(agent: agent, id: taskId)
        if let d = r.detail { detail = d; error = nil } else if !silent { error = r.error }
    }
}
