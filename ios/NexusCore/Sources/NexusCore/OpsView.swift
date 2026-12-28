import SwiftUI

struct OpsCenterView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var section: OpsCenterSection = .attention
    @State private var didInit = false
    @State private var refreshing = false
    @State private var lastChecked:Date?
    @State private var target: NexusTarget?
    @State private var resolveIncident: Incident?
    @State private var resolveNote = ""
    @State private var resolving = false
    @State private var actionError: String?
    @State private var actionMessage: String?
    @State private var showUnlock = false
    @State private var pendingResolveAfterUnlock: (id: String, note: String)?
    @State private var expandedNotificationId: String?
    @State private var marking = false

    private var incidentsOpen:[Incident] { model.incidents.filter { $0.resolved != true } }
    private var openIncidents: Int { incidentsOpen.count }
    private var ownerIncidents:[Incident] { incidentsOpen.filter { $0.need_user == true } }
    private var automaticIncidents:[Incident] { incidentsOpen.filter { $0.need_user != true } }
    private var additionalAttention: [AttentionItem] {
        let incidentIDs = Set(model.incidents.map(\.id))
        return model.attention.filter { item in
            !(item.source == "taiyi" && item.kind == "incident" && incidentIDs.contains(item.target?.id ?? item.id))
        }
    }
    private var needsDecision:[AttentionItem] { additionalAttention.filter(NexusOperationsPresentation.actionable) }
    private var historicalAttention:[AttentionItem] { additionalAttention.filter { NexusOperationsPresentation.historical($0) } }
    private var observations:[AttentionItem] {
        additionalAttention.filter { !NexusOperationsPresentation.actionable($0) && !NexusOperationsPresentation.historical($0) && $0.resolved != true }
    }
    private var attentionTotal: Int { ownerIncidents.count + needsDecision.count }
    private var quiet:Bool {
        didInit && model.authenticated && !model.locked && (lastChecked.map { Date().timeIntervalSince($0) <= 90 } ?? false) && model.opsError == nil && model.opsQuiet && model.attentionQuiet && openIncidents == 0 && attentionTotal == 0 && observations.isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $section) {
                    Text("需你决定\(didInit && attentionTotal > 0 ? " \(attentionTotal)" : "")").tag(OpsCenterSection.attention)
                    Text("消息\(model.unread > 0 ? " · \(model.unread)" : "")").tag(OpsCenterSection.messages)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, NexusSpace.md)
                .padding(.vertical, NexusSpace.sm)
                List {
                    if let actionError {
                        Section { ErrorBanner(actionError) }
                    }
                    if let actionMessage {
                        Section {
                            Text(actionMessage).font(NexusFont.footnote).foregroundStyle(Color.nexusSuccess)
                        }
                    }
                    if section == .attention {
                        attentionContent
                        Section("高级") {
                            NavigationLink { NexusTechnicalSchedulesView(model:model) } label: { Label("运维及待确认计划",systemImage:"calendar.badge.clock") }
                            NavigationLink { NexusDiagnosticsView(model:model) } label: { Label("远程诊断",systemImage:"waveform.path.ecg") }
                            NavigationLink {
                                DeviceOperationReceiptsView(model: model, scope: "ops")
                            } label: {
                                Label("事件结案回执", systemImage: "list.bullet.rectangle")
                            }
                        }
                    } else {
                        messagesContent
                    }
                }
                .listStyle(.plain)
                .refreshable { await refreshVisible() }
                .scrollDismissesKeyboard(.interactively)
                .scrollContentBackground(.hidden)
            }
            .background(NexusSharedBackdrop())
            .navigationTitle("运维消息")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    if section == .messages {
                        Button("全部已读") {
                            guard !marking else { return }
                            marking = true
                            Task {
                                await model.markAllRead()
                                marking = false
                            }
                        }
                        .disabled(model.notifications.isEmpty || model.unread == 0)
                    } else {
                        Button {
                            Task { await refreshVisible() }
                        } label: { Image(systemName: "arrow.clockwise") }
                    }
                }
            }
            .sheet(item: $target) { t in
                TargetResolverView(model: model, target: t)
            }
            .sheet(isPresented: $showUnlock) {
                UnlockSheet(model: model) {
                    if let pending = pendingResolveAfterUnlock {
                        pendingResolveAfterUnlock = nil
                        Task { await submitResolution(id: pending.id, note: pending.note, mayUnlock: false) }
                    }
                }
            }
            .alert("确认解决异常？", isPresented: Binding(get: { resolveIncident != nil }, set: { if !$0 { resolveIncident = nil } })) {
                TextField("处理备注", text: $resolveNote)
                Button("取消", role: .cancel) { resolveIncident = nil; resolveNote = "" }
                Button("确认解决") {
                    guard let inc = resolveIncident else { return }
                    let note = resolveNote
                    resolveIncident = nil
                    resolveNote = ""
                    Task { await submitResolution(id: inc.id, note: note, mayUnlock: true) }
                }
                .disabled(resolving || resolveNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } message: {
                Text("将通过太医真实接口解决，并写入审计。")
            }
            .task(id:scenePhase) {
                guard scenePhase == .active else{return}
                await refreshVisible()
                // Only refresh this visible foreground page. No background job.
                while !Task.isCancelled {
                    do {try await Task.sleep(nanoseconds:30_000_000_000)} catch {return}
                    guard !Task.isCancelled else{return}
                    await refreshVisible()
                }
            }
            .onChange(of: model.opsFocus) { focus in
                if let focus {
                    section = focus
                    model.opsFocus = nil
                }
            }
            .onChange(of: model.highlightedNotificationId) { id in
                if let id {
                    section = .messages
                    expandedNotificationId = id
                    model.highlightedNotificationId = nil
                }
            }
        }
    }

    @MainActor private func refreshVisible() async {
        guard !refreshing,model.authenticated,!model.locked else{return}
        refreshing=true
        defer{refreshing=false}
        let result=await model.refreshOpsCenter()
        guard !Task.isCancelled,model.authenticated,!model.locked else{return}
        await model.refreshNotifications()
        guard !Task.isCancelled,model.authenticated,!model.locked else{return}
        if result==nil {lastChecked=Date()}
        if !didInit {
            didInit=true
            if let focus=model.opsFocus {section=focus}
        }
    }

    @MainActor private func submitResolution(id: String, note: String, mayUnlock: Bool) async {
        guard !resolving else { return }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { actionError = "请填写处理备注"; return }
        var segment = CharacterSet.alphanumerics
        segment.insert(charactersIn: "._-")
        guard let safeID = id.addingPercentEncoding(withAllowedCharacters: segment), !safeID.isEmpty else {
            actionError = "无效的事件编号"; return
        }
        resolving = true
        actionError = nil
        actionMessage = nil
        defer { resolving = false }
        let r = await model.submitObservedDeviceAction(path: "api/ops/incidents/\(safeID)/resolve", payload: ["note": trimmed, "confirm": true])
        if r.ok {
            actionMessage = "结案命令已收到回执。" + (r.message ?? "")
            await model.refreshOpsCenter()
        } else if r.needsUnlock && mayUnlock {
            pendingResolveAfterUnlock = (id, trimmed)
            showUnlock = true
        } else { actionError = r.message }
    }

    // MARK: 待处理
    @ViewBuilder
    private var attentionContent: some View {
        if model.opsError != nil {
            Section { ErrorBanner("运维状态暂时无法核实") { Task { await refreshVisible() } } }
        }
        Section {
            HStack(alignment:.top,spacing:10) {
                Image(systemName: attentionTotal > 0 ? "exclamationmark.circle.fill" : quiet ? "checkmark.shield.fill" : "clock")
                    .font(.title2).foregroundStyle(attentionTotal > 0 ? Color.nexusWarning : quiet ? Color.nexusSuccess : Color.secondary)
                VStack(alignment:.leading,spacing:5) {
                    Text(!didInit ? "正在核实运维状态" : attentionTotal > 0 ? "\(attentionTotal) 项需要你决定" : quiet ? "已接入来源当前无需你处理" : "暂无待你决定 · 状态待核实").font(.headline)
                    if !didInit { Text("正在读取太医与通知来源。").font(.caption).foregroundStyle(.secondary) }
                    else if let lastChecked {
                        Text("最近核实 "+lastChecked.formatted(.dateTime.hour().minute())).font(.caption2).foregroundStyle(.secondary)
                    }
                    if !automaticIncidents.isEmpty {
                        Text("\(automaticIncidents.count) 项太医记录未结案，暂无需你决定的证据。").font(.caption).foregroundStyle(.secondary)
                    } else if !observations.isEmpty {
                        Text("另有 \(observations.count) 条当前观测，尚无明确人工操作要求。").font(.caption).foregroundStyle(.secondary)
                    } else if !quiet && attentionTotal == 0 {
                        Text("来源未确认安静或尚未取得完整状态，不等于所有服务正常。").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.padding(.vertical,5)
        }
        if !didInit && model.opsError == nil {
            Section { LoadingRow("正在核实运维状态…") }
        }
        if didInit && (!ownerIncidents.isEmpty || !needsDecision.isEmpty) {
            Section("需要你决定") {
                ForEach(ownerIncidents) { inc in
                    IncidentRow(model:model,incident:inc,onTarget:handleTarget,onResolve:{
                        guard !resolving else { return }
                        resolveNote = ""; resolveIncident = inc
                    })
                }
                ForEach(needsDecision) { item in
                    AttentionRow(model:model,item:item) { if let t=item.target { handleTarget(t) } }
                }
            }
        }
        if !automaticIncidents.isEmpty || !observations.isEmpty {
            Section {
                DisclosureGroup("监测与处理中（\(automaticIncidents.count + observations.count)）") {
                    ForEach(automaticIncidents) { inc in
                        IncidentRow(model:model,incident:inc,onTarget:handleTarget,onResolve:{})
                    }
                    ForEach(observations) { item in
                        AttentionRow(model:model,item:item) { if let t=item.target { handleTarget(t) } }
                    }
                }
            }
        }
        let resolved = model.incidents.filter { $0.resolved == true }
        if !resolved.isEmpty || !historicalAttention.isEmpty {
            Section {
                DisclosureGroup("历史记录（\(resolved.count + historicalAttention.count)）") {
                    ForEach(resolved) { inc in
                        IncidentRow(model:model,incident:inc,onTarget:handleTarget,onResolve:{})
                    }
                    ForEach(historicalAttention) { item in
                        AttentionRow(model:model,item:item) { if let t=item.target { handleTarget(t) } }
                    }
                    if !historicalAttention.isEmpty {
                        Text("旧观测并不证明故障已恢复；请以当前来源或真实结案回执为准。").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func handleTarget(_ original: NexusTarget) {
        guard let t=NexusOperationsPresentation.serviceTarget(original) else {
            actionError="没有已验证的设备或服务入口，未发起探测。";return
        }
        switch t.type {
        case "message", "notification":
            section = .messages
            expandedNotificationId = t.id
            if let n = model.notifications.first(where: { $0.id == t.id }), n.unread == true {
                Task { await model.markRead(t.id) }
            }
        case "incident":
            section = .attention
        case "session", "chat":
            dismiss()
            Task { await model.openSessionTarget(t) }
        default:
            target = t
        }
    }

    // MARK: 消息
    @ViewBuilder
    private var messagesContent: some View {
        let list = model.notifications.sorted { a, b in
            let au = a.unread == true ? 0 : 1
            let bu = b.unread == true ? 0 : 1
            if au != bu { return au < bu }
            return (a.time ?? 0) > (b.time ?? 0)
        }
        if list.isEmpty {
            Section {
                EmptyStateView("暂无消息", systemImage: "bell", description: "智能体完成、失败、离线或需要处理时会出现在这里。")
            }
        } else {
            Section("消息") {
                ForEach(list) { n in
                    NotificationRow(
                        model: model,
                        item: n,
                        expanded: expandedNotificationId == n.id,
                        onOpen: { handleNotification(n) },
                        onMarkRead: { Task { await model.markRead(n.id) } }
                    )
                }
            }
        }
    }

    private func handleNotification(_ n: NotifItem) {
        if n.unread == true { Task { await model.markRead(n.id) } }
        if let t = nexusTargetForNotification(n) {
            if t.type == "message" || t.type == "notification" {
                expandedNotificationId = expandedNotificationId == n.id ? nil : n.id
            } else {
                handleTarget(t)
            }
        } else {
            expandedNotificationId = expandedNotificationId == n.id ? nil : n.id
        }
    }
}

// MARK: - 六问卡片组件
struct QARow: View {
    let pair: QAPair
    var body: some View {
        HStack(alignment: .top, spacing: NexusSpace.sm) {
            Text(pair.label).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary).frame(width: 72, alignment: .leading)
            Text(pair.value).font(NexusFont.caption).foregroundStyle(Color.nexusTextPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
    }
}

struct IncidentRow: View {
    @ObservedObject var model: AppModel
    let incident: Incident
    let onTarget: (NexusTarget) -> Void
    let onResolve: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: NexusSpace.sm) {
            HStack(alignment: .firstTextBaseline, spacing: NexusSpace.xs) {
                Text(nexusOrMissing(incident.title)).font(NexusFont.footnote.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary).lineLimit(2)
                Spacer(minLength: 0)
                StatusPill(incident.resolved == true ? "已解决" : "未解决", tone: incident.resolved == true ? .success : .danger)
            }
            HStack(spacing: NexusSpace.xs) {
                if let sev = incident.severity, !sev.isEmpty {
                    StatusPill(nexusOpsSeverity(sev), tone: NexusTone.severity(sev))
                }
                if incident.need_user == true && incident.resolved != true { StatusPill("需决定", tone: .warning) }
                if let src = incident.source, !src.isEmpty { Text(src).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary) }
                Spacer()
                if let ts = incident.timestamps?.updated_at {
                    Text(nexusTimeAgo(ts)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                }
            }
            if let summary = incident.what_happened, !summary.isEmpty { Text(summary).font(.subheadline) }
            DisclosureGroup("诊断详情") {
                ForEach(nexusIncidentAnswers(incident)) { pair in QARow(pair: pair) }
            }
            let related = nexusIncidentRelatedTargets(incident)
            if !related.isEmpty {
                HStack(spacing: NexusSpace.sm) {
                    ForEach(Array(related.enumerated()), id: \.offset) { _, t in
                        Button(targetLabel(t)) { onTarget(t) }
                            .font(NexusFont.caption)
                            .buttonStyle(.bordered)
                    }
                    Spacer()
                }
            }
            if incident.resolved != true && incident.need_user == true {
                Button {
                    onResolve()
                } label: {
                    Label("解决异常…", systemImage: "checkmark.seal")
                        .font(NexusFont.caption)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.vertical, NexusSpace.xs)
    }

    private func targetLabel(_ t: NexusTarget) -> String {
        switch t.type {
        case "device": return "设备 \(t.id)"
        case "project": return "工程 \(t.id)"
        case "task": return "任务"
        default: return t.id
        }
    }
}

struct AttentionRow: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    let item: AttentionItem
    let onTarget: () -> Void

    var body: some View {
        let permitted = model.chatPrivacyTargetPermits(item.target)
        VStack(alignment: .leading, spacing: NexusSpace.sm) {
            HStack(alignment: .firstTextBaseline, spacing: NexusSpace.xs) {
                Text(permitted ? nexusOrMissing(item.title) : "受保护会话").font(NexusFont.footnote.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary).lineLimit(2)
                Spacer(minLength: 0)
                if let sev = item.severity, !sev.isEmpty {
                    StatusPill(nexusOpsSeverity(sev), tone: NexusTone.severity(sev))
                }
            }
            HStack(spacing: NexusSpace.xs) {
                if let src = item.source, !src.isEmpty { Text(src == "taiyi" ? "太医" : model.agentName(src)).font(.caption2).foregroundStyle(.secondary) }
                if NexusOperationsPresentation.actionable(item) { StatusPill("需决定", tone: .warning) }
                else if item.resolved == true {StatusPill("已结案",tone:.success)}
                else if NexusOperationsPresentation.historical(item) { StatusPill("旧记录 · 未复核",tone:.neutral) }
                else { StatusPill("观测记录",tone:.neutral) }
                Spacer()
                if let ts = item.ts { Text(nexusTimeAgo(ts)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary) }
            }
            if permitted {
                if let summary=item.what, !summary.isEmpty { Text(summary).font(.subheadline) }
                DisclosureGroup("处理详情") {
                    ForEach(nexusAttentionAnswers(item).filter { NexusOperationsPresentation.actionable(item) || !["是否需用户","如何处理","是否解决"].contains($0.label) }) { pair in QARow(pair: pair) }
                }
            }
            if let t=item.target,NexusOperationsPresentation.serviceTarget(t) != nil {
                Button {
                    onTarget()
                } label: {
                    Label(NexusOperationsPresentation.actionable(item) ? "查看 / 处理" : "查看来源", systemImage: "arrow.up.right.square").font(NexusFont.caption)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.vertical, NexusSpace.xs)
    }
}

// MARK: - 通知行
struct NotificationRow: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    let item: NotifItem
    let expanded: Bool
    let onOpen: () -> Void
    let onMarkRead: () -> Void

    var body: some View {
        let permitted = model.chatPrivacyTargetPermits(nexusTargetForNotification(item))
        VStack(alignment: .leading, spacing: NexusSpace.xs) {
            HStack(alignment: .top, spacing: NexusSpace.sm) {
                Circle()
                    .fill(item.unread == true ? Color.nexusAccent : Color.clear)
                    .frame(width: 7, height: 7)
                    .padding(.top, 5)
                Button {
                    onOpen()
                } label: {
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        HStack(spacing: NexusSpace.xs) {
                            Text(permitted ? (item.title ?? "消息") : "受保护会话").font(NexusFont.footnote.weight(item.unread == true ? .semibold : .medium)).foregroundStyle(Color.nexusTextPrimary).lineLimit(expanded ? nil : 2)
                            if item.actionable == true { StatusPill("可处理", tone: .info) }
                            if item.attention_allowed == false { StatusPill("免打扰", tone: .neutral) }
                            if item.unread != true { StatusPill("已读", tone: .neutral) }
                        }
                        if let priority = item.priority {
                            Text("优先级 " + (["low":"低", "normal":"普通", "high":"高", "critical":"紧急"][priority] ?? priority))
                                .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                        }
                        if permitted, let d = item.detail, !d.isEmpty {
                            Text(d).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).lineLimit(expanded ? nil : 2)
                        }
                        Text("\(model.agentName(item.agent ?? "")) · \(nexusTimeAgo(item.time))\(item.kind.map { " · \($0)" } ?? "")")
                            .font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                if item.unread == true {
                    Button("已读") { onMarkRead() }
                        .font(NexusFont.caption)
                        .buttonStyle(.borderless)
                }
            }
            if expanded {
                let target = nexusTargetForNotification(item)
                HStack(spacing: NexusSpace.sm) {
                    if let t = target, t.type != "message", t.type != "notification" {
                        Button {
                            onOpen()
                        } label: {
                            Label("打开目标：\(targetLabel(t))", systemImage: "arrow.up.right.square").font(NexusFont.caption)
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Text(target == nil ? "无关联目标；此消息仅通知" : "当前消息本身即目标").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                    }
                    Spacer()
                }
                .padding(.leading, 15)
            }
        }
        .padding(.vertical, NexusSpace.xxs)
    }

    private func targetLabel(_ t: NexusTarget) -> String {
        switch t.type {
        case "device": return "设备 \(t.id)"
        case "project": return "工程 \(t.id)"
        case "task": return "任务 \(t.id)"
        case "session", "chat": return "会话"
        case "message", "notification": return "消息"
        case "incident": return "异常"
        default: return t.id
        }
    }
}

private func nexusOpsSeverity(_ value:String)->String {
    switch value.lowercased() {
    case "critical":return "紧急"
    case "high","error":return "较高"
    case "medium","warn","warning":return "中等"
    case "low":return "较低"
    default:return "提示"
    }
}
