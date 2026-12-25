import SwiftUI
import NexusDesignTokens

struct CodexView: View {
    @ObservedObject var model: AppModel
    @State private var showSessions = false
    @State private var creating = false
    @State private var showLegend = false

    private var session: CodexSessionItem? {
        model.codexSessions.first { $0.id == model.codexCurrentSessionId }
    }
    private var draft: Binding<String> {
        Binding(get: { model.codexDraft }, set: { model.codexDraft = $0 })
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let err = model.codexError {
                ErrorBanner(err) { Task { await model.refreshCodex() } }
                    .padding(.horizontal, NexusSpace.md)
                    .padding(.bottom, NexusSpace.xs)
            }
            legend
            content
            composer
        }
        .task {
            if model.codexStatus == nil { await model.refreshCodex() }
        }
        .sheet(isPresented: $showSessions) {
            CodexSessionsView(model: model)
        }
    }

    private var header: some View {
        VStack(spacing: NexusSpace.xs) {
            HStack(spacing: NexusSpace.sm) {
                Circle().fill(model.codexStatus?.online == true ? Color.nexusSuccess : Color.nexusTextTertiary).frame(width: 8, height: 8)
                Text("Codex").font(NexusFont.footnote.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
                StatusPill(model.codexStatus?.online == true ? CoreL10n.string("在线") : CoreL10n.string("离线"), tone: model.codexStatus?.online == true ? .success : .neutral)
                if let v = model.codexStatus?.version, !v.isEmpty {
                    Text(CoreL10n.format("v%@", String(describing: v))).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                }
                if model.codexStatus?.auth == true { StatusPill(CoreL10n.string("已认证"), tone: .success) }
                Spacer()
                Button { Task { await model.refreshCodex() } } label: {
                    Image(systemName: "arrow.clockwise").font(.caption)
                }
                .buttonStyle(.borderless)
            }
            if let detail = model.codexStatus?.detail, !detail.isEmpty {
                Text(detail).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: NexusSpace.sm) {
                Button { showSessions = true } label: {
                    HStack(spacing: NexusSpace.xs) {
                        Image(systemName: "list.bullet")
                        Text(session?.title ?? CoreL10n.string("选择会话")).font(NexusFont.footnote.weight(.medium)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                    .foregroundStyle(Color.nexusTextPrimary)
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    openChatGPT()
                } label: {
                    Label(CoreL10n.string("在 ChatGPT 打开"), systemImage: "arrow.up.right.square")
                        .font(NexusFont.caption)
                }
                .buttonStyle(.bordered)
                Button {
                    guard !creating else { return }
                    creating = true
                    Task {
                        _ = await model.newCodexSession()
                        creating = false
                    }
                } label: {
                    Image(systemName: "plus").font(.footnote.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(CoreL10n.string("新建 Codex 会话"))
            }
        }
        .padding(.horizontal, NexusSpace.md)
        .padding(.bottom, NexusSpace.xs)
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: NexusSpace.xxs) {
            Button {
                withAnimation { showLegend.toggle() }
            } label: {
                HStack(spacing: NexusSpace.xs) {
                    Image(systemName: "info.circle").font(.caption)
                    Text(CoreL10n.string("模型 API · Agent · 官方应用 三种形态"))
                        .font(NexusFont.caption2.weight(.medium))
                    Spacer()
                    Image(systemName: showLegend ? "chevron.up" : "chevron.down").font(.caption2)
                }
                .foregroundStyle(Color.nexusTextSecondary)
            }
            .buttonStyle(.plain)
            if showLegend {
                VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                    Text(CoreL10n.string("模型 API：对话页「模型」分组（OpenAI 等），只对话与图片理解，不执行工具。"))
                    Text(CoreL10n.string("Agent：本页 Codex（SSH Codex app-server），可执行工具，有会话与记录。"))
                    Text(CoreL10n.string("官方应用：通过「在 ChatGPT 打开」，已安装 ChatGPT 则打开 App，否则打开 chatgpt.com/codex。"))
                }
                .font(NexusFont.caption2)
                .foregroundStyle(Color.nexusTextTertiary)
                .padding(.top, NexusSpace.xxs)
            }
        }
        .padding(.horizontal, NexusSpace.md)
        .padding(.vertical, NexusSpace.xs)
        .background(Color.nexusSurface)
    }

    private var content: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: NexusSpace.md) {
                    if model.codexCurrentSessionId == nil && !model.codexStreaming {
                        EmptyStateView(CoreL10n.string("还没有 Codex 会话"), systemImage: "terminal", description: CoreL10n.string("点右上角 + 新建会话；会话记录由服务端本地持久化。"))
                            .padding(.top, 40)
                        Button {
                            Task { _ = await model.newCodexSession() }
                        } label: {
                            Label(CoreL10n.string("新建 Codex 会话"), systemImage: "plus.bubble")
                        }
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth: .infinity)
                    } else if model.codexMessages.isEmpty && !model.codexStreaming {
                        EmptyStateView(CoreL10n.string("开始对话"), systemImage: "terminal", description: CoreL10n.string("输入消息交给 Codex Agent；同一时刻只允许一个活动轮次。"))
                            .padding(.top, 30)
                    }
                    ForEach(model.codexMessages) { msg in
                        ChatMessageBubble(message: msg)
                    }
                    if model.codexStreaming || !model.codexPendingText.isEmpty || !model.codexPendingStatus.isEmpty {
                        StreamingBubble(text: model.codexPendingText, status: model.codexPendingStatus)
                    }
                    if !model.codexActivities.isEmpty {
                        VStack(alignment: .leading, spacing: NexusSpace.xs) {
                            Text(CoreL10n.string("记录 / 活动")).font(NexusFont.caption.weight(.semibold)).foregroundStyle(Color.nexusTextSecondary)
                            ForEach(Array(model.codexActivities.enumerated()), id: \.offset) { _, act in
                                HStack(alignment: .top, spacing: NexusSpace.xs) {
                                    Image(systemName: "wrench.and.screwdriver").font(.caption2).foregroundStyle(Color.nexusTextTertiary)
                                    Text(activityText(act)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                                }
                            }
                        }
                        .padding(NexusSpace.sm)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous).fill(Color.nexusSurface))
                    }
                    Color.clear.frame(height: 1).id("codex-bottom")
                }
                .padding(.horizontal, NexusSpace.md)
                .padding(.vertical, NexusSpace.md)
            }
            .onChange(of: model.codexMessages.count) { _ in withAnimation { proxy.scrollTo("codex-bottom", anchor: .bottom) } }
            .onChange(of: model.codexPendingText) { _ in proxy.scrollTo("codex-bottom", anchor: .bottom) }
        }
    }

    private func activityText(_ value: JSONValue) -> String {
        guard let obj = value.objectValue else { return value.displayText }
        let name = obj["name"]?.stringValue ?? obj["type"]?.stringValue ?? CoreL10n.string("活动")
        let phase = obj["phase"]?.stringValue ?? ""
        let detail = obj["detail"]?.stringValue ?? obj["text"]?.stringValue ?? ""
        let parts = [name, phase, detail].filter { !$0.isEmpty }
        return parts.joined(separator: " · ")
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: NexusSpace.sm) {
            TextField(CoreL10n.string("给 Codex 发消息…"), text: draft, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.plain)
                .padding(.horizontal, NexusSpace.md)
                .padding(.vertical, NexusSpace.sm)
                .background(RoundedRectangle(cornerRadius: NexusRadius.lg, style: .continuous).fill(Color.nexusSurface))
                .overlay(RoundedRectangle(cornerRadius: NexusRadius.lg, style: .continuous).stroke(Color.nexusSeparator.opacity(0.6), lineWidth: 1))
            Button {
                if model.codexStreaming {
                    Task { await model.stopCodex() }
                } else {
                    let text = model.codexDraft
                    Task { await model.sendCodex(text) }
                }
            } label: {
                Image(systemName: model.codexStreaming ? "stop.fill" : "arrow.up")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(model.codexStreaming ? Color.nexusDanger : Color.nexusAccent))
            }
            .buttonStyle(.plain)
            .disabled(!model.codexStreaming && model.codexDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, NexusSpace.md)
        .padding(.vertical, NexusSpace.sm)
        .background(.ultraThinMaterial)
    }

    private func openChatGPT() {
        let installed = NexusPlatform.canOpenExternal(CodexOpenTarget.appURL)
        let url = CodexOpenTarget.url(chatGPTInstalled: installed)
        NexusPlatform.openExternal(url)
    }
}

struct CodexSessionsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var newTitle = ""
    @State private var showNew = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let err = error ?? model.codexError {
                    Section { ErrorBanner(err) }
                    .listRowBackground(Color.clear)
                }
                Section {
                    if model.codexSessions.isEmpty {
                        EmptyStateView(CoreL10n.string("没有会话"), systemImage: "terminal", description: CoreL10n.string("新建一个 Codex 会话开始。"))
                    } else {
                        ForEach(model.codexSessions) { s in
                            Button {
                                Task { await model.selectCodexSession(s.id) }
                                dismiss()
                            } label: {
                                HStack(spacing: NexusSpace.sm) {
                                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                        HStack(spacing: NexusSpace.xs) {
                                            Text(s.title ?? s.id).font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                            if s.live == true { StatusPill(CoreL10n.string("活跃"), tone: .accent) }
                                        }
                                        Text(CoreL10n.format("fmt.middleDotPair", String(describing: nexusTimeAgo(s.updated_at)), String(describing: s.id))).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                                    }
                                    Spacer()
                                    if s.id == model.codexCurrentSessionId {
                                        Image(systemName: "checkmark").font(.caption).foregroundStyle(Color.nexusAccent)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text(CoreL10n.string("Codex 会话"))
                }
                .listRowBackground(Color.clear)
            }
            .navigationTitle(CoreL10n.string("Codex 会话"))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        newTitle = ""
                        showNew = true
                    } label: { Label(CoreL10n.string("新建"), systemImage: "plus") }
                }
                ToolbarItem(placement: .cancellationAction) { Button(CoreL10n.string("关闭")) { dismiss() } }
            }
            .refreshable { await model.refreshCodex() }
            .alert(CoreL10n.string("新建 Codex 会话"), isPresented: $showNew) {
                TextField(CoreL10n.string("标题（可选）"), text: $newTitle)
                Button(CoreL10n.string("取消"), role: .cancel) {}
                Button(CoreL10n.string("创建")) {
                    let t = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task {
                        let sid = await model.newCodexSession(title: t.isEmpty ? nil : t)
                        if sid != nil { dismiss() } else if let err = model.codexError { error = err }
                    }
                }
            }
        }
    }
}
