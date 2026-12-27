import SwiftUI

struct OpsCenterView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var section: OpsCenterSection = .attention
    @State private var didInit = false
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

    private var openIncidents: Int { model.incidents.filter { $0.resolved != true }.count }
    private var additionalAttention: [AttentionItem] {
        let incidentIDs = Set(model.incidents.map(\.id))
        return model.attention.filter { item in
            guard item.resolved != true else { return false }
            guard ["incident","alert","task"].contains(item.kind ?? "") || item.need_user == true && ["approval","question"].contains(item.kind ?? "") else { return false }
            // Legacy servers mislabeled unread completion messages as attention.
            if item.source == "dsh" || item.source == "hermes" {
                if item.kind == "message" { return false }
            }
            return !(item.source == "taiyi" && item.kind == "incident" && incidentIDs.contains(item.target?.id ?? item.id))
        }
    }
    private var attentionTotal: Int { openIncidents + additionalAttention.count }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $section) {
                    Text("待处理\(attentionTotal > 0 ? " \(attentionTotal)" : "")").tag(OpsCenterSection.attention)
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
                            Task {
                                await model.refreshOpsCenter()
                                await model.refreshNotifications()
                            }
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
            .task {
                await model.refreshOpsCenter()
                await model.refreshNotifications()
                if !didInit {
                    didInit = true
                    if let focus = model.opsFocus {
                        section = focus
                    } else if model.attentionQuiet && openIncidents == 0 && model.unread > 0 {
                        section = .messages
                    }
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
            Section { ErrorBanner("运维状态暂时无法核实") { Task { await model.refreshOpsCenter() } } }
        }
        Section {
            HStack(spacing:12) {
                Image(systemName: didInit && model.opsError == nil && model.oppsAllQuiet ? "checkmark.shield.fill" : attentionTotal > 0 ? "exclamationmark.triangle.fill" : "questionmark.circle")
                    .font(.system(size:34)).foregroundStyle(attentionTotal > 0 ? Color.nexusWarning : model.oppsAllQuiet && didInit ? Color.nexusSuccess : Color.secondary)
                VStack(alignment:.leading,spacing:5) {
                    Text(attentionTotal>0 ? "有 \(attentionTotal) 项关注" : didInit && model.oppsAllQuiet ? "一切正常" : "状态核实中").font(.title2.bold())
                    Text("未解决异常 \(openIncidents) · 需要你处理 \(model.incidents.filter {$0.resolved != true && $0.need_user == true}.count + additionalAttention.filter {$0.need_user == true}.count)").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.vertical,8)
        }
        if !didInit && model.opsError == nil {
            Section { LoadingRow("正在核实运维状态…") }
        } else if model.opsError == nil && !model.oppsAllQuiet && model.incidents.isEmpty && model.attention.isEmpty {
            Section {
                Text("数据尚不完整，不能确认当前没有异常。")
            }
        }
        if didInit && model.opsError == nil && model.oppsAllQuiet {
            Section {
                Text("已接入来源没有需处理的异常或提醒。").font(.caption).foregroundStyle(.secondary)
            }
        }
        let incidents = model.incidents.sorted { a, b in
            let ar = a.resolved == true ? 1 : 0
            let br = b.resolved == true ? 1 : 0
            if ar != br { return ar < br }
            return (a.timestamps?.updated_at ?? 0) > (b.timestamps?.updated_at ?? 0)
        }
        if !incidents.isEmpty {
            Section(openIncidents == 0 ? "已处理的太医记录" : "太医异常") {
                ForEach(incidents.filter { $0.resolved != true }) { inc in
                    IncidentRow(model: model, incident: inc) { t in
                        handleTarget(t)
                    } onResolve: {
                        guard !resolving else { return }
                        resolveNote = ""
                        resolveIncident = inc
                    }
                }
            }
        }
        let resolved = incidents.filter { $0.resolved == true }
        if !resolved.isEmpty {
            Section { DisclosureGroup("已解决记录（\(resolved.count)）") {
                ForEach(resolved) { inc in
                    IncidentRow(model:model,incident:inc,onTarget:{ t in handleTarget(t) },onResolve:{})
                }
            } }
        }
        if !additionalAttention.isEmpty {
            Section("关注项") {
                ForEach(additionalAttention) { item in
                    AttentionRow(model: model, item: item) {
                        if let t = item.target { handleTarget(t) }
                    }
                }
            }
        }
    }

    private func handleTarget(_ t: NexusTarget) {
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

private extension AppModel {
    var oppsAllQuiet: Bool {
        let historicalOnly = !incidents.isEmpty && incidents.allSatisfy { $0.resolved == true }
        return opsError == nil && (opsQuiet || historicalOnly) && attentionQuiet && attention.isEmpty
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
                    StatusPill(sev, tone: NexusTone.severity(sev))
                }
                if incident.need_user == true { StatusPill("需用户", tone: .warning) }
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
            if incident.resolved != true {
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
                    StatusPill(sev, tone: NexusTone.severity(sev))
                }
            }
            HStack(spacing: NexusSpace.xs) {
                if let src = item.source, !src.isEmpty { StatusPill(src, tone: .neutral) }
                if let kind = item.kind, !kind.isEmpty { Text(kind).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary) }
                if item.need_user == true { StatusPill("需处理", tone: .warning) }
                Spacer()
                if let ts = item.ts { Text(nexusTimeAgo(ts)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary) }
            }
            if permitted {
                if let summary=item.what, !summary.isEmpty { Text(summary).font(.subheadline) }
                DisclosureGroup("处理详情") {
                    ForEach(nexusAttentionAnswers(item)) { pair in QARow(pair: pair) }
                }
            }
            if item.target != nil {
                Button {
                    onTarget()
                } label: {
                    Label("查看 / 处理", systemImage: "arrow.up.right.square").font(NexusFont.caption)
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
