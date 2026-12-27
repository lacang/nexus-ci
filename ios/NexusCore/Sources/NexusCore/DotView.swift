import SwiftUI

struct DotView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    @AppStorage("dot.face") private var face = Data()
    @State private var memoryQuery = ""
    @State private var creating = false

    var body: some View {
        List {
            if let err = model.dotError {
                ErrorBanner(err,retryLabel:"刷新会话") { Task { await model.refreshVisibleDotHistory() } }
            }
            NavigationLink { FaceStudio(model: model) } label: {
                VStack {
                    DotFace(active:model.dotStreaming || model.dotPreparing, mood: model.currentDotMood,
                            toolPose: DotToolPose.resolve(status: model.dotPendingStatus), connectionOnline: model.dotStatus?.online).frame(height:130)
                    Text(Persona.read(face).name).font(NexusFont.headline)
                    Label("编辑形象",systemImage:"pencil")
                }.frame(maxWidth:.infinity)
            }.listRowBackground(Color.clear)
            Section { NexusDotActivityEntry(model: model) }
            statusSection
            briefingSection
            memorySection
        }
        .nexusNavigationSurface().navigationTitle("Dot 简报与记忆")
        .refreshable { await model.refreshDot() }
        .task { if !model.dotLoaded { await model.refreshDot() } }
    }

    // MARK: 状态
    private var statusSection: some View {
        Section {
            if let s = model.dotStatus {
                HStack(spacing: NexusSpace.sm) {
                    Circle()
                        .fill(s.online == true ? Color.nexusSuccess : Color.nexusTextTertiary)
                        .frame(width: 8, height: 8)
                    Text("Hermes").font(NexusFont.headline).foregroundStyle(Color.nexusTextPrimary)
                    StatusPill(s.online == true ? "在线" : "离线", tone: s.online == true ? .success : .neutral)
                    Spacer()
                    if let c = counts {
                        Text("任务 \(c.active_tasks ?? 0) · 定时 \(c.scheduled_tasks ?? 0) · 关注 \(c.attention ?? 0)")
                            .font(NexusFont.caption2)
                            .foregroundStyle(Color.nexusTextSecondary)
                    }
                }
                if let err = s.error, !err.isEmpty, s.online != true {
                    Text(err).font(NexusFont.caption).foregroundStyle(Color.nexusWarning)
                }
                KeyValueRow("当前会话", model.chatPrivacyPermits("hermes", s.session_id) ? s.session_title : "受保护会话")
                if let sid = s.session_id, !sid.isEmpty, model.chatPrivacyPermits("hermes", sid) {
                    CopyablePathRow(label: "会话 ID", path: sid)
                }
                HStack {
                    Text("新建会话").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                    Spacer()
                    Button("新建 Dot 会话") {
                        guard !creating else { return }
                        creating = true
                        Task {
                            await model.newDotSession()
                            creating = false
                        }
                    }
                    .font(NexusFont.caption.weight(.medium))
                    .disabled(creating || model.dotStreaming || model.dotPreparing)
                }
                if s.online != true {
                    Text("Hermes 离线时状态与记忆仍可查看，对话暂不可用。")
                        .font(NexusFont.caption2)
                        .foregroundStyle(Color.nexusTextSecondary)
                }
            } else if model.dotRefreshing || !model.dotLoaded {
                LoadingRow("正在读取 Dot 状态…")
            } else {
                EmptyStateView("Dot 状态不可用", systemImage: "sparkles", description: "服务端未返回状态，请下拉刷新重试。")
            }
        } header: {
            Text("Hermes")
        }
    }

    private var counts: DotCounts? {
        if let c = model.dotStatus?.counts { return c }
        if let s = model.dotBriefing?.summary {
            return DotCounts(active_tasks: s.active_tasks, scheduled_tasks: s.scheduled_tasks, attention: s.attention_count)
        }
        return nil
    }

    // MARK: 简报
    private var briefingSection: some View {
        let items = model.dotBriefing?.items ?? []
        return Section {
            if items.isEmpty {
                EmptyStateView("当前安静", systemImage: "checkmark.circle", description: "没有需要关注的运行任务、异常或提醒。")
            } else {
                ForEach(items) { item in
                    if let target = item.target {
                        Button {
                            model.openTarget(target)
                        } label: {
                            briefingRow(item)
                        }
                        .buttonStyle(.plain)
                    } else {
                        briefingRow(item)
                    }
                }
            }
        } header: {
            HStack {
                Text("需要关注")
                Spacer()
                if let g = model.dotBriefing?.generated_at {
                    Text(nexusTimeAgo(g)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                }
            }
        }
    }

    private func briefingRow(_ item: AttentionItem) -> some View {
        let permitted = model.chatPrivacyTargetPermits(item.target)
        return VStack(alignment: .leading, spacing: NexusSpace.xs) {
            HStack(alignment: .firstTextBaseline, spacing: NexusSpace.xs) {
                Text(permitted ? nexusOrMissing(item.title) : "受保护会话").font(NexusFont.footnote.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary).lineLimit(2)
                Spacer(minLength: 0)
                StatusPill(item.need_user == true ? "需处理" : "关注", tone: item.need_user == true ? .warning : .info)
            }
            if permitted, let what = item.what, !what.isEmpty {
                Text(what).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).lineLimit(3)
            }
            if permitted, let how = item.how_to_handle, !how.isEmpty {
                Text(how).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary).lineLimit(2)
            }
            if item.target != nil {
                Text("查看详情").font(NexusFont.caption2).foregroundStyle(Color.nexusAccent)
            }
        }
        .padding(.vertical, NexusSpace.xxs)
        .contentShape(Rectangle())
    }

    // MARK: 记忆（只读，仅登录后展示）
    private var memorySection: some View {
        let memory = model.dotMemory ?? model.dotStatus?.memory
        let files = DotMemorySearch.filter(memory, query: memoryQuery)
        return Section {
            HStack(spacing: NexusSpace.sm) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.nexusTextTertiary)
                TextField("搜索记忆内容", text: $memoryQuery)
                    .autocorrectionDisabled()
                if !memoryQuery.isEmpty {
                    Button {
                        memoryQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Color.nexusTextTertiary)
                    }
                    .buttonStyle(.borderless)
                }
            }
            if files.isEmpty {
                if memory == nil {
                    Text("未获取到记忆").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                } else if memoryQuery.isEmpty {
                    Text("未获取到记忆条目").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                } else {
                    Text("没有匹配的记忆").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                }
            } else {
                ForEach(Array(files.enumerated()), id: \.offset) { _, file in
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        HStack {
                            Text(file.displayName).font(NexusFont.footnote.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
                            Spacer()
                            Text(nexusTimeAgo(file.updated_at)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                        }
                        let facts = file.facts ?? []
                        if facts.isEmpty {
                            Text("未获取到条目").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                        } else {
                            ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
                                Text("• \(fact)")
                                    .font(NexusFont.caption)
                                    .foregroundStyle(Color.nexusTextSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(.vertical, NexusSpace.xs)
                }
            }
        } header: {
            Text("记忆（只读）")
        } footer: {
            Text("来自 Hermes USER.md / MEMORY.md，仅登录后在本机展示，不写入日志。")
        }
    }
}
