import SwiftUI
import NexusDesignTokens

struct DotView: View {
    @ObservedObject var model: AppModel
    @State private var memoryQuery = ""

    var body: some View {
        ScrollViewReader { proxy in
            List {
                if let err = model.dotError {
                    Section {
                        ErrorBanner(err) { Task { await model.refreshDot() } }
                    }
                    .listRowBackground(Color.clear)
                }
                // 0.6.1 DotView:13-18 — 130pt visual anchor directly over the backdrop.
                Section {
                    NexusGlassIconBadge(systemImage: "sparkles", size: 130)
                        .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)
                statusSection
                briefingSection
                memorySection
                chatSection
                Color.clear.frame(height: 1).id("dot-bottom").listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(NexusBackdrop())
            .navigationTitle("Dot")
            .nexusGlobalToolbar(model)
            .refreshable { await model.refreshDot() }
            .task { if !model.dotLoaded { await model.refreshDot() } }
            .onChange(of: model.dotMessages.count) { _ in
                withAnimation { proxy.scrollTo("dot-bottom", anchor: .bottom) }
            }
        }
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
                    StatusPill(s.online == true ? CoreL10n.string("在线") : CoreL10n.string("离线"), tone: s.online == true ? .success : .neutral)
                    Spacer()
                    if let c = counts {
                        Text(CoreL10n.format("任务 %@ · 定时 %@ · 关注 %@", String(describing: c.active_tasks ?? 0), String(describing: c.scheduled_tasks ?? 0), String(describing: c.attention ?? 0)))
                            .font(NexusFont.caption2)
                            .foregroundStyle(Color.nexusTextSecondary)
                    }
                }
                if let err = s.error, !err.isEmpty, s.online != true {
                    Text(err).font(NexusFont.caption).foregroundStyle(Color.nexusWarning)
                }
                KeyValueRow(CoreL10n.string("当前会话"), s.session_title)
                if let sid = s.session_id, !sid.isEmpty {
                    CopyablePathRow(label: CoreL10n.string("会话 ID"), path: sid)
                }
                Text(CoreL10n.string("Dot 仅显示只读简报；需要继续会话请进入 Hermes 助理。"))
                    .font(NexusFont.caption2)
                    .foregroundStyle(Color.nexusTextSecondary)
                Text(CoreL10n.string("状态来源：Nexus 服务端 Dot 快照；Hermes 在线状态以对话 Tab 的 Hermes 工作区为准。"))
                    .font(NexusFont.caption2)
                    .foregroundStyle(Color.nexusTextTertiary)
                if s.online != true {
                    Text(CoreL10n.string("Hermes 离线时状态与记忆仍可查看，对话暂不可用。"))
                        .font(NexusFont.caption2)
                        .foregroundStyle(Color.nexusTextSecondary)
                }
            } else if model.dotRefreshing || !model.dotLoaded {
                LoadingRow(CoreL10n.string("正在读取 Dot 状态…"))
            } else {
                EmptyStateView(CoreL10n.string("Dot 状态不可用"), systemImage: "sparkles", description: CoreL10n.string("服务端未返回状态，请下拉刷新重试。"))
            }
        } header: {
            Text("Hermes")
        }
        .listRowBackground(Color.clear)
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
                EmptyStateView(CoreL10n.string("当前安静"), systemImage: "checkmark.circle", description: CoreL10n.string("没有需要关注的运行任务、异常或提醒。"))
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
                Text(CoreL10n.string("需要关注"))
                Spacer()
                if let g = model.dotBriefing?.generated_at {
                    Text(nexusTimeAgo(g)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                }
            }
        }
        .listRowBackground(Color.clear)
    }

    private func briefingRow(_ item: AttentionItem) -> some View {
        VStack(alignment: .leading, spacing: NexusSpace.xs) {
            HStack(alignment: .firstTextBaseline, spacing: NexusSpace.xs) {
                Text(nexusOrMissing(item.title)).font(NexusFont.footnote.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary).lineLimit(2)
                Spacer(minLength: 0)
                StatusPill(item.need_user == true ? CoreL10n.string("需处理") : CoreL10n.string("关注"), tone: item.need_user == true ? .warning : .info)
            }
            if let what = item.what, !what.isEmpty {
                Text(what).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary).lineLimit(3)
            }
            if let how = item.how_to_handle, !how.isEmpty {
                Text(how).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary).lineLimit(2)
            }
            if item.target != nil {
                Text(CoreL10n.string("查看详情")).font(NexusFont.caption2).foregroundStyle(Color.nexusAccent)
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
                TextField(CoreL10n.string("搜索记忆内容"), text: $memoryQuery)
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
                    Text(CoreL10n.string("未获取到记忆")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                } else if memoryQuery.isEmpty {
                    Text(CoreL10n.string("未获取到记忆条目")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                } else {
                    Text(CoreL10n.string("没有匹配的记忆")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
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
                            Text(CoreL10n.string("未获取到条目")).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                        } else {
                            ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
                                Text(CoreL10n.format("fmt.bullet", String(describing: fact)))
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
            Text(CoreL10n.string("记忆（只读）"))
        } footer: {
            Text(CoreL10n.string("来自 Hermes USER.md / MEMORY.md，仅登录后在本机展示，不写入日志。"))
        }
        .listRowBackground(Color.clear)
    }

    // MARK: 对话
    private var chatSection: some View {
        Section {
            if model.dotMessages.isEmpty && !model.dotStreaming {
                if HermesLegacyGating.legacyLoadingEnabled {
                    Text(CoreL10n.string("还没有会话记录。进入 Hermes 助理开始对话。"))
                        .font(NexusFont.footnote)
                        .foregroundStyle(Color.nexusTextSecondary)
                        .padding(.vertical, NexusSpace.sm)
                } else {
                    Text(CoreL10n.string("Dot 仅显示只读简报；需要继续会话请进入 Hermes 助理。"))
                        .font(NexusFont.footnote)
                        .foregroundStyle(Color.nexusTextSecondary)
                        .padding(.vertical, NexusSpace.sm)
                }
            }
            ForEach(model.dotMessages) { msg in
                ChatMessageBubble(message: msg)
            }
            if model.dotStreaming || !model.dotPendingText.isEmpty || !model.dotPendingStatus.isEmpty {
                StreamingBubble(text: model.dotPendingText, status: model.dotPendingStatus)
            }
            Button {
                model.selectedTab = .chat
                Task { await model.selectEngine(.hermes) }
            } label: {
                Label(CoreL10n.string("进入 Hermes 对话"), systemImage: "bubble.left.and.bubble.right")
                    .font(NexusFont.footnote.weight(.semibold))
                    .foregroundStyle(Color.chatPaper)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, NexusSpace.sm)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.nexusAccent))
            }
            .buttonStyle(.plain)
        } header: {
            HStack {
                Text(CoreL10n.string("Hermes 简报（只读）"))
                Spacer()
                Text(CoreL10n.string("个人会话记录"))
                    .font(NexusFont.caption2)
                    .foregroundStyle(Color.nexusTextTertiary)
            }
        }
        .listRowBackground(Color.clear)
    }

}
