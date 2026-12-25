import SwiftUI
import NexusDesignTokens

struct OpsCenterView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var section: OpsCenterSection = .attention
    @State private var didInit = false
    @State private var target: NexusTarget?
    @State private var resolveIncident: Incident?
    @State private var resolveNote = ""
    @State private var actionError: String?
    @State private var actionMessage: String?
    @State private var showUnlock = false
    @State private var pendingResolveAfterUnlock: (id: String, note: String)?
    @State private var expandedNotificationId: String?
    @State private var marking = false

    private var openIncidents: Int { model.incidents.filter { $0.resolved != true }.count }
    private var attentionTotal: Int { model.attention.count + model.incidents.count }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $section) {
                    Text(CoreL10n.format("待处理%@", String(describing: attentionTotal > 0 ? " \(attentionTotal)" : ""))).tag(OpsCenterSection.attention)
                    Text(CoreL10n.format("消息%@", String(describing: model.unread > 0 ? " · \(model.unread)" : ""))).tag(OpsCenterSection.messages)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, NexusSpace.md)
                .padding(.vertical, NexusSpace.sm)
                List {
                    if let actionError {
                        Section { ErrorBanner(actionError) }
                        .listRowBackground(Color.clear)
                    }
                    if let actionMessage {
                        Section {
                            Text(actionMessage).font(NexusFont.footnote).foregroundStyle(Color.nexusSuccess)
                        }
                        .listRowBackground(Color.clear)
                    }
                    if section == .attention {
                        attentionContent
                    } else {
                        messagesContent
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(NexusBackdrop())
            }
            .background(NexusBackdrop())
            .navigationTitle(CoreL10n.string("运维消息"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(CoreL10n.string("关闭")) { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    if section == .messages {
                        Button(CoreL10n.string("全部已读")) {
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
                        Task {
                            let r = await model.resolveIncident(id: pending.id, note: pending.note)
                            if r.ok { actionMessage = CoreL10n.string("异常已解决"); actionError = nil }
                            else { actionError = r.message }
                        }
                    }
                }
            }
            .alert(CoreL10n.string("确认解决异常？"), isPresented: Binding(get: { resolveIncident != nil }, set: { if !$0 { resolveIncident = nil } })) {
                TextField(CoreL10n.string("处理备注"), text: $resolveNote)
                Button(CoreL10n.string("取消"), role: .cancel) { resolveIncident = nil; resolveNote = "" }
                Button(CoreL10n.string("确认解决")) {
                    guard let inc = resolveIncident else { return }
                    let note = resolveNote
                    resolveIncident = nil
                    resolveNote = ""
                    Task {
                        let r = await model.resolveIncident(id: inc.id, note: note)
                        if r.ok {
                            actionMessage = CoreL10n.format("异常已解决：%@", String(describing: inc.title ?? inc.id))
                            actionError = nil
                        } else if r.needsUnlock {
                            pendingResolveAfterUnlock = (inc.id, note)
                            showUnlock = true
                        } else {
                            actionError = r.message
                        }
                    }
                }
            } message: {
                Text(CoreL10n.string("将通过太医真实接口解决，并写入审计。"))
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

    // MARK: 待处理
    @ViewBuilder
    private var attentionContent: some View {
        if let err = model.opsError {
            Section { ErrorBanner(err) { Task { await model.refreshOpsCenter() } } }
            .listRowBackground(Color.clear)
        }
        if model.oppsAllQuiet {
            Section {
                EmptyStateView(CoreL10n.string("当前安静"), systemImage: "checkmark.circle", description: CoreL10n.string("没有需要处理的异常或提醒。"))
            }
            .listRowBackground(Color.clear)
        }
        let incidents = model.incidents.sorted { a, b in
            let ar = a.resolved == true ? 1 : 0
            let br = b.resolved == true ? 1 : 0
            if ar != br { return ar < br }
            return (a.timestamps?.updated_at ?? 0) > (b.timestamps?.updated_at ?? 0)
        }
        if !incidents.isEmpty {
            Section(CoreL10n.string("太医异常")) {
                ForEach(incidents) { inc in
                    IncidentRow(model: model, incident: inc) { t in
                        handleTarget(t)
                    } onResolve: {
                        resolveNote = ""
                        resolveIncident = inc
                    }
                }
            }
            .listRowBackground(Color.clear)
        }
        if !model.attention.isEmpty {
            Section(CoreL10n.string("关注项")) {
                ForEach(model.attention) { item in
                    AttentionRow(model: model, item: item) {
                        if let t = item.target { handleTarget(t) }
                    }
                }
            }
            .listRowBackground(Color.clear)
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
                EmptyStateView(CoreL10n.string("暂无消息"), systemImage: "bell", description: CoreL10n.string("智能体完成、失败、离线或需要处理时会出现在这里。"))
            }
            .listRowBackground(Color.clear)
        } else {
            Section(CoreL10n.string("消息")) {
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
            .listRowBackground(Color.clear)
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
    var oppsAllQuiet: Bool { attentionQuiet && incidents.isEmpty && attention.isEmpty }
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
                StatusPill(incident.resolved == true ? CoreL10n.string("已解决") : CoreL10n.string("未解决"), tone: incident.resolved == true ? .success : .danger)
            }
            HStack(spacing: NexusSpace.xs) {
                if let sev = incident.severity, !sev.isEmpty {
                    StatusPill(sev, tone: NexusTone.severity(sev))
                }
                if incident.need_user == true { StatusPill(CoreL10n.string("需用户"), tone: .warning) }
                if let src = incident.source, !src.isEmpty { Text(src).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary) }
                Spacer()
                if let ts = incident.timestamps?.updated_at {
                    Text(nexusTimeAgo(ts)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                }
            }
            ForEach(nexusIncidentAnswers(incident)) { pair in
                QARow(pair: pair)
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
                    Label(CoreL10n.string("解决异常…"), systemImage: "checkmark.seal")
                        .font(NexusFont.caption)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.vertical, NexusSpace.xs)
    }

    private func targetLabel(_ t: NexusTarget) -> String {
        switch t.type {
        case "device": return CoreL10n.format("设备 %@", String(describing: t.id))
        case "project": return CoreL10n.format("工程 %@", String(describing: t.id))
        case "task": return CoreL10n.string("任务")
        default: return t.id
        }
    }
}

struct AttentionRow: View {
    @ObservedObject var model: AppModel
    let item: AttentionItem
    let onTarget: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: NexusSpace.sm) {
            HStack(alignment: .firstTextBaseline, spacing: NexusSpace.xs) {
                Text(nexusOrMissing(item.title)).font(NexusFont.footnote.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary).lineLimit(2)
                Spacer(minLength: 0)
                if let sev = item.severity, !sev.isEmpty {
                    StatusPill(sev, tone: NexusTone.severity(sev))
                }
            }
            HStack(spacing: NexusSpace.xs) {
                if let src = item.source, !src.isEmpty { StatusPill(src, tone: .neutral) }
                if let kind = item.kind, !kind.isEmpty { Text(kind).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary) }
                if item.need_user == true { StatusPill(CoreL10n.string("需处理"), tone: .warning) }
                Spacer()
                if let ts = item.ts { Text(nexusTimeAgo(ts)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary) }
            }
            ForEach(nexusAttentionAnswers(item)) { pair in
                QARow(pair: pair)
            }
            if item.target != nil {
                Button {
                    onTarget()
                } label: {
                    Label(CoreL10n.string("查看 / 处理"), systemImage: "arrow.up.right.square").font(NexusFont.caption)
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
    let item: NotifItem
    let expanded: Bool
    let onOpen: () -> Void
    let onMarkRead: () -> Void

    var body: some View {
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
                            Text(item.title ?? CoreL10n.string("消息")).font(NexusFont.footnote.weight(item.unread == true ? .semibold : .medium)).foregroundStyle(Color.nexusTextPrimary).lineLimit(expanded ? nil : 2)
                            if item.actionable == true { StatusPill(CoreL10n.string("可处理"), tone: .info) }
                            if item.unread != true { StatusPill(CoreL10n.string("已读"), tone: .neutral) }
                        }
                        if let d = item.detail, !d.isEmpty {
                            Text(d).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).lineLimit(expanded ? nil : 2)
                        }
                        Text("\(model.agentName(item.agent ?? "")) · \(nexusTimeAgo(item.time))\(item.kind.map { " · \($0)" } ?? "")")
                            .font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                if item.unread == true {
                    Button(CoreL10n.string("已读")) { onMarkRead() }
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
                            Label(CoreL10n.format("打开目标：%@", String(describing: targetLabel(t))), systemImage: "arrow.up.right.square").font(NexusFont.caption)
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Text(target == nil ? CoreL10n.string("无关联目标；此消息仅通知") : CoreL10n.string("当前消息本身即目标")).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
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
        case "device": return CoreL10n.format("设备 %@", String(describing: t.id))
        case "project": return CoreL10n.format("工程 %@", String(describing: t.id))
        case "task": return CoreL10n.format("任务 %@", String(describing: t.id))
        case "session", "chat": return CoreL10n.string("会话")
        case "message", "notification": return CoreL10n.string("消息")
        case "incident": return CoreL10n.string("异常")
        default: return t.id
        }
    }
}
