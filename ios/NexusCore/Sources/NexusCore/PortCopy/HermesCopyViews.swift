import SwiftUI
import Foundation
import NexusHermesKit
import NexusHermesKitUI

// MARK: - Workspace root (embedded in ChatRootView NavigationStack)

struct HermesCopyWorkspaceView: View {
    @ObservedObject var model: HermesWorkspaceModel
    @ObservedObject private var deepLinkRouter = HermesDeepLinkRouter.shared
    private let defaultServerURL: String?

    init(defaultServerURL: String? = nil) {
        self.model = .shared
        self.defaultServerURL = defaultServerURL
    }

    var body: some View {
        HermesCopySessionsView(model: model)
            .task {
                await model.configure(defaultServerURL: defaultServerURL)
                await model.consumePendingDeepLink(from: deepLinkRouter)
            }
            .sheet(isPresented: $model.showConnectionSheet) {
                HermesConnectionSheet(model: model)
            }
            .sheet(isPresented: $model.showDiagnostics) {
                HermesDiagnosticsView(model: model)
            }
            .sheet(isPresented: $model.showSettings) {
                HermesSettingsView(workspace: model)
            }
    }
}

// MARK: - Sessions list

struct HermesCopySessionsView: View {
    @ObservedObject var model: HermesWorkspaceModel
    @State private var searchText = ""
    @State private var showSettings = false
    @State private var newSessionID: String?

    private var filtered: [SessionSummary] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.sessions.filter { s in
            guard !s.archived else { return false }
            guard !q.isEmpty else { return true }
            return s.title.localizedCaseInsensitiveContains(q)
                || (s.preview ?? "").localizedCaseInsensitiveContains(q)
                || (s.model ?? "").localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                header
                searchField
                if model.connectionBanner != .none {
                    HermesConnectionBanner(
                        state: model.connectionBanner,
                        onRetry: { Task { await model.retryConnection() } },
                        onSignIn: { model.showConnectionSheet = true },
                        onDiagnostics: { model.showDiagnostics = true }
                    )
                }
                if let error = model.errorMessage {
                    HermesErrorBanner(error) {
                        Task { await model.refreshSessions() }
                    }
                }
                if filtered.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: 34, weight: .medium))
                            .foregroundStyle(HermesCopyTheme.textSecondary)
                        Text("No sessions yet")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(HermesCopyTheme.textPrimary)
                        Text("Tap + to start a conversation with Hermes.")
                            .font(.system(size: 14))
                            .foregroundStyle(HermesCopyTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
                } else {
                    ForEach(filtered) { session in
                        NavigationLink {
                            HermesCopyConversationView(model: model, sessionID: session.id)
                        } label: {
                            sessionRow(session)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(HermesCopyTheme.navy.ignoresSafeArea())
        .portCopyNav(title: "", hide: true)
        .preferredColorScheme(.dark)
        .task {
            if model.hasClient { await model.refreshSessions() }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                HermesCopySettingsView(workspace: model)
            }
        }
        .navigationDestination(isPresented: Binding(get: { newSessionID != nil }, set: { if !$0 { newSessionID = nil } })) {
            if let id = newSessionID {
                HermesCopyConversationView(model: model, sessionID: id)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button {
                showSettings = true
            } label: {
                avatar
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 1) {
                Text("Hermes")
                    .font(.system(size: 13))
                    .foregroundStyle(HermesCopyTheme.textSecondary)
                Text("Sessions")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
            }
            Spacer(minLength: 0)
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 19, weight: .regular))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
                    .frame(width: 38, height: 38)
            }
            .buttonStyle(.plain)
            Button {
                Task {
                    if let created = await model.createSession() {
                        newSessionID = created.id
                    }
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(HermesCopyTheme.fieldFill))
            }
            .buttonStyle(.plain)
        }
    }

    private var avatar: some View {
        ZStack(alignment: .bottomTrailing) {
            Circle()
                .fill(HermesCopyTheme.avatarGradient)
                .frame(width: 36, height: 36)
                .overlay(
                    Image(systemName: "sparkles")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                )
            Circle()
                .fill(HermesCopyTheme.greenBright)
                .frame(width: 10, height: 10)
                .overlay(Circle().stroke(HermesCopyTheme.navy, lineWidth: 2))
                .offset(x: 1, y: 1)
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(HermesCopyTheme.textSecondary)
            TextField("", text: $searchText, prompt: Text("Search sessions").foregroundStyle(HermesCopyTheme.textSecondary))
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .foregroundStyle(HermesCopyTheme.textPrimary)
                .tint(.white)
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(HermesCopyTheme.fieldFill))
    }

    private func sessionRow(_ session: SessionSummary) -> some View {
        let running = model.turnStatesBySession[session.id]?.isRunning ?? session.running
        let pending = (model.pendingBySession[session.id] ?? []).count
        return HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(running ? HermesCopyTheme.greenBright : HermesCopyTheme.chipSelected)
                .frame(width: 34, height: 34)
                .overlay(
                    Text(String(session.title.prefix(1)).uppercased())
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(HermesCopyTheme.textPrimary)
                )
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(session.title.isEmpty ? "Untitled" : session.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(HermesCopyTheme.textPrimary)
                        .lineLimit(1)
                    if pending > 0 {
                        Text("needs you")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(HermesCopyTheme.greenBright)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(HermesCopyTheme.green.opacity(0.25)))
                    }
                }
                if let preview = session.preview, !preview.isEmpty {
                    Text(preview)
                        .font(.system(size: 13))
                        .foregroundStyle(HermesCopyTheme.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let date = session.updatedAt ?? session.lastActiveAt {
                Text(HermesCopyDate.short(date))
                    .font(.system(size: 12))
                    .foregroundStyle(HermesCopyTheme.textTertiary)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(HermesCopyTheme.bubble.opacity(0.75)))
    }
}

enum HermesCopyDate {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d. MMM 'at' HH:mm"
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()
    static func short(_ date: Date) -> String {
        formatter.string(from: date)
    }
}

// MARK: - Conversation

struct HermesCopyConversationView: View {
    @ObservedObject var model: HermesWorkspaceModel
    let sessionID: String
    @State private var isNearBottom = true
    @State private var showModelPicker = false
    @FocusState private var inputFocused: Bool

    private var messages: [ChatMessage] { model.messages(for: sessionID) }
    private var pending: [PendingInteraction] { model.pending(for: sessionID) }
    private var title: String { model.title(for: sessionID) }
    private var turnState: TurnState { model.turnState(for: sessionID) }
    private var isLoading: Bool { model.loadingBySession[sessionID] ?? false }

    var body: some View {
        VStack(spacing: 0) {
            header
            if model.connectionBanner != .none {
                HermesConnectionBanner(
                    state: model.connectionBanner,
                    onRetry: { Task { await model.retryConnection() } },
                    onSignIn: { model.showConnectionSheet = true },
                    onDiagnostics: { model.showDiagnostics = true }
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 4)
            }
            if let error = model.errorMessage {
                HermesErrorBanner(error, retry: {
                    Task { await model.openSession(sessionID) }
                })
                .padding(.horizontal, 16)
                .padding(.bottom, 4)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if model.hasOlderBySession[sessionID] == true {
                            HStack {
                                Spacer()
                                if isLoading {
                                    ProgressView().tint(.white)
                                } else {
                                    Button("Load earlier") {
                                        Task { await model.loadOlder(sessionID: sessionID) }
                                    }
                                    .font(.system(size: 13))
                                    .foregroundStyle(HermesCopyTheme.accentBlue)
                                }
                                Spacer()
                            }
                        }
                        if isLoading && messages.isEmpty {
                            HStack { Spacer(); ProgressView().tint(.white); Spacer() }
                                .padding(.top, 60)
                        } else if messages.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 30))
                                    .foregroundStyle(HermesCopyTheme.textSecondary)
                                Text("Ask Hermes anything")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(HermesCopyTheme.textPrimary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 80)
                        } else {
                            ForEach(messages) { message in
                                messageView(message)
                                    .id(message.id)
                            }
                        }
                        if turnState.isRunning && messages.last?.role != .assistant {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small).tint(HermesCopyTheme.textSecondary)
                                Text("Working…")
                                    .font(.system(size: 13))
                                    .foregroundStyle(HermesCopyTheme.textSecondary)
                            }
                            .padding(.leading, 24)
                        }
                        ForEach(model.backgroundCompletions(for: sessionID)) { completion in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Background task")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(HermesCopyTheme.textSecondary)
                                Text(completion.text)
                                    .font(.system(size: 15))
                                    .foregroundStyle(HermesCopyTheme.textPrimary)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 14).fill(HermesCopyTheme.bubble.opacity(0.7)))
                            .padding(.horizontal, 10)
                        }
                        ForEach(pending, id: \.id) { item in
                            if item.kind == .approval {
                                HermesApprovalCard(model: model, item: item)
                            } else {
                                HermesClarifyCard(model: model, item: item)
                            }
                        }
                        Color.clear.frame(height: 1).id("hermes-copy-bottom")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                }
                .coordinateSpace(name: "hermesCopyScroll")
                                .onChange(of: messages.count) { _ in
                    if isNearBottom { withAnimation { proxy.scrollTo("hermes-copy-bottom", anchor: .bottom) } }
                }
                .onChange(of: messages.last?.text ?? "") { _ in
                    if isNearBottom { proxy.scrollTo("hermes-copy-bottom", anchor: .bottom) }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    HermesCopyComposerView(model: model, sessionID: sessionID, isFocused: $inputFocused)
                }
            }
        }
        .background(HermesCopyTheme.navy.ignoresSafeArea())
        .portCopyNav(title: "", hide: true)
        .preferredColorScheme(.dark)
        .task {
            if model.hasClient { await model.openSession(sessionID) }
        }
        .sheet(isPresented: $showModelPicker) {
            NavigationStack {
                HermesCopyModelsView(workspace: model, sessionID: sessionID)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                Circle()
                    .fill(HermesCopyTheme.avatarGradient)
                    .frame(width: 36, height: 36)
                    .overlay(
                        Image(systemName: "sparkles")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                    )
                Circle()
                    .fill(HermesCopyTheme.greenBright)
                    .frame(width: 10, height: 10)
                    .overlay(Circle().stroke(HermesCopyTheme.navy, lineWidth: 2))
                    .offset(x: 1, y: 1)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("Hermes")
                    .font(.system(size: 13))
                    .foregroundStyle(HermesCopyTheme.textSecondary)
                Text(title.isEmpty ? "New chat" : title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                showModelPicker = true
            } label: {
                Image(systemName: "cpu")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
                    .frame(width: 38, height: 38)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private func messageView(_ message: ChatMessage) -> some View {
        switch message.role {
        case .user:
            VStack(alignment: .trailing, spacing: 6) {
                HStack {
                    Spacer(minLength: 0)
                    Text(message.text)
                        .font(.system(size: 16))
                        .foregroundStyle(HermesCopyTheme.textPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 14)
                        .frame(maxWidth: 300, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(HermesCopyTheme.bubble))
                }
                Text(HermesCopyDate.short(message.createdAt))
                    .font(.system(size: 12))
                    .foregroundStyle(HermesCopyTheme.textSecondary)
                    .padding(.trailing, 22)
            }
        case .assistant:
            VStack(alignment: .leading, spacing: 12) {
                if message.status == .streaming && message.text.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(HermesCopyTheme.textSecondary)
                        Text("Thinking…")
                            .font(.system(size: 15))
                            .foregroundStyle(HermesCopyTheme.textSecondary)
                    }
                }
                if !message.toolCalls.isEmpty {
                    toolActivity(message)
                }
                if !message.text.isEmpty {
                    HermesCopyMarkdownView(text: message.text)
                        .foregroundStyle(HermesCopyTheme.textPrimary)
                }
                if message.interrupted {
                    Text("Interrupted")
                        .font(.system(size: 12))
                        .foregroundStyle(HermesCopyTheme.textSecondary)
                }
                if let err = message.error, !err.isEmpty {
                    Text(err)
                        .font(.system(size: 13))
                        .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.45))
                }
                if message.status == .failed {
                    Button("Retry") {
                        if let cid = message.clientMessageID {
                            Task { await model.retrySend(sessionID: sessionID, clientMessageID: cid) }
                        }
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(HermesCopyTheme.accentBlue)
                }
            }
            .padding(.leading, 9)
            .padding(.trailing, 10)
        default:
            Text(message.text)
                .font(.system(size: 13))
                .foregroundStyle(HermesCopyTheme.textSecondary)
        }
    }

    private func toolActivity(_ message: ChatMessage) -> some View {
        let tools = message.toolCalls
        let seconds = Int(tools.compactMap { $0.durationS }.reduce(0, +).rounded())
        let summary = seconds > 0 ? "Worked for \(seconds) sec • \(tools.count) tools ⌄" : "Worked • \(tools.count) tools ⌄"
        let header = tools.first?.summary ?? defaultToolSummary(tools)
        return VStack(alignment: .leading, spacing: 8) {
            Text(summary)
                .font(.system(size: 12))
                .foregroundStyle(HermesCopyTheme.textSecondary)
                .padding(.leading, 9)
            VStack(alignment: .leading, spacing: 0) {
                Text(header)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 6)
                ForEach(Array(tools.enumerated()), id: \.offset) { index, tool in
                    HStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(HermesCopyTheme.navy.opacity(0.55))
                                .frame(width: 24, height: 24)
                            Image(systemName: toolIcon(tool.name))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(toolIconColor(tool.name))
                        }
                        Text(toolLabel(tool))
                            .font(.system(size: 15))
                            .foregroundStyle(HermesCopyTheme.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    if index < tools.count - 1 {
                        Rectangle()
                            .fill(Color.black.opacity(0.12))
                            .frame(height: 1)
                            .padding(.leading, 48)
                    }
                }
                if tools.last?.phase == .running {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(HermesCopyTheme.textSecondary)
                        Text("Running…")
                            .font(.system(size: 12))
                            .foregroundStyle(HermesCopyTheme.textSecondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }
            }
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(HermesCopyTheme.toolCard))
        }
        .padding(.horizontal, 10)
    }

    private func defaultToolSummary(_ tools: [ToolCallState]) -> String {
        let names = tools.map { $0.name.lowercased() }
        let count = tools.count
        if names.contains(where: { $0.contains("web") || $0.contains("search") }) {
            return "Searched the web and made \(count) tool calls"
        }
        if names.contains(where: { $0.contains("read") || $0.contains("file") }) {
            return "Read a file and made \(count) tool calls"
        }
        return "Made \(count) tool calls"
    }

    private func toolLabel(_ tool: ToolCallState) -> String {
        if let preview = tool.preview, !preview.isEmpty { return "\(tool.name) \(preview)" }
        if let argsText = tool.argsText, !argsText.isEmpty { return "\(tool.name) \(argsText.prefix(80))" }
        return tool.name
    }

    private func toolIcon(_ name: String) -> String {
        let n = name.lowercased()
        if n.contains("calendar") { return "calendar" }
        if n.contains("read") || n.contains("file") { return "doc.text" }
        if n.contains("mail") || n.contains("gmail") { return "envelope" }
        if n.contains("search") || n.contains("web") { return "globe" }
        if n.contains("schedule") || n.contains("cron") { return "star" }
        return "wrench.and.screwdriver"
    }

    private func toolIconColor(_ name: String) -> Color {
        let n = name.lowercased()
        if n.contains("read") || n.contains("file") { return HermesCopyTheme.greenBright }
        if n.contains("calendar") { return HermesCopyTheme.iconBlue }
        if n.contains("search") || n.contains("web") { return HermesCopyTheme.greenBright }
        if n.contains("schedule") || n.contains("cron") { return HermesCopyTheme.iconBlue }
        return HermesCopyTheme.textSecondary
    }
}

// MARK: - Composer

struct HermesCopyComposerView: View {
    @ObservedObject var model: HermesWorkspaceModel
    let sessionID: String
    var isFocused: FocusState<Bool>.Binding

    private var draftBinding: Binding<String> {
        Binding(get: { model.draft(for: sessionID) }, set: { model.setDraft($0, for: sessionID) })
    }

    private var isRunning: Bool {
        model.turnState(for: sessionID).isRunning || (model.sendingBySession[sessionID] ?? false)
    }

    var body: some View {
        let draft = draftBinding.wrappedValue
        HStack(spacing: 10) {
            Button {
                // 附件入口：沿用 Hermes 工作区的附件能力（由会话工具栏/扩展补齐）。
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
                    .frame(width: 30, height: 34)
            }
            .buttonStyle(.plain)
            ZStack(alignment: .leading) {
                if draft.isEmpty {
                    Text("Ask Hermes anything")
                        .font(.system(size: 16))
                        .foregroundStyle(HermesCopyTheme.textSecondary)
                }
                TextField("", text: draftBinding, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16))
                    .foregroundStyle(HermesCopyTheme.textPrimary)
                    .tint(HermesCopyTheme.textPrimary)
                    .lineLimit(1...4)
                    .focused(isFocused)
                    .submitLabel(.send)
                    .onSubmit { send() }
            }
            if isRunning {
                Button {
                    Task { await model.stop(sessionID: sessionID) }
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.white.opacity(0.16)))
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    send()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.white.opacity(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.12 : 0.22)))
                }
                .buttonStyle(.plain)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
        .background(Capsule().fill(HermesCopyTheme.composerGradient))
        .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 1))
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .background(HermesCopyTheme.navy.ignoresSafeArea(edges: .bottom))
    }

    private func send() {
        let text = model.draft(for: sessionID).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Task { await model.send(sessionID: sessionID, text: text) }
    }
}

// MARK: - Markdown renderer (tables / bullets / paragraphs)

struct HermesCopyMarkdownView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let value):
                    Text(value)
                        .font(.system(size: 16))
                        .foregroundStyle(HermesCopyTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                case .bullet(let value):
                    HStack(alignment: .top, spacing: 8) {
                        Text("•")
                            .font(.system(size: 16))
                            .foregroundStyle(HermesCopyTheme.textPrimary)
                        Text(value)
                            .font(.system(size: 16))
                            .foregroundStyle(HermesCopyTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                case .status(let value):
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(HermesCopyTheme.greenBright)
                            .frame(width: 7, height: 7)
                            .padding(.top, 7)
                        Text(value)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(HermesCopyTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                case .indented(let value):
                    Text(value)
                        .font(.system(size: 16))
                        .foregroundStyle(HermesCopyTheme.textPrimary)
                        .padding(.leading, 15)
                case .table(let rows):
                    HermesCopyTableView(rows: rows)
                }
            }
        }
    }

    private enum Block {
        case paragraph(String)
        case bullet(String)
        case status(String)
        case indented(String)
        case table([[String]])
    }

    private var blocks: [Block] {
        let lines = text.components(separatedBy: .newlines)
        var out: [Block] = []
        var paragraph: [String] = []
        var i = 0
        func flushParagraph() {
            if !paragraph.isEmpty {
                out.append(.paragraph(paragraph.joined(separator: " ")))
                paragraph.removeAll()
            }
        }
        while i < lines.count {
            let raw = lines[i]
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flushParagraph()
                i += 1
                continue
            }
            if line.hasPrefix("|") {
                flushParagraph()
                var rows: [[String]] = []
                var j = i
                while j < lines.count {
                    let t = lines[j].trimmingCharacters(in: .whitespaces)
                    if !t.hasPrefix("|") { break }
                    let cells = t.split(separator: "|", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespaces) }
                    if !cells.allSatisfy({ Set($0.replacingOccurrences(of: " ", with: "")).isSubset(of: Set("-:")) }) {
                        rows.append(cells)
                    }
                    j += 1
                }
                if rows.count >= 2 { out.append(.table(rows)) }
                i = j
                continue
            }
            if line.hasPrefix("• ") {
                flushParagraph()
                out.append(.bullet(String(line.dropFirst(2))))
                i += 1
                continue
            }
            if line.contains("• Active") {
                flushParagraph()
                out.append(.status(line))
                i += 1
                continue
            }
            if raw.hasPrefix("  ") {
                flushParagraph()
                out.append(.indented(line))
                i += 1
                continue
            }
            paragraph.append(line)
            i += 1
        }
        flushParagraph()
        return out
    }
}

struct HermesCopyTableView: View {
    let rows: [[String]]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, cells in
                HStack(alignment: .top, spacing: 0) {
                    Text(cell(cells, 0))
                        .frame(width: 54, alignment: .leading)
                    Text(cell(cells, 1))
                        .frame(width: 96, alignment: .leading)
                    Text(cell(cells, 2))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.system(size: 15, weight: index == 0 ? .semibold : .regular))
                .foregroundStyle(HermesCopyTheme.textPrimary)
                .padding(.horizontal, 14)
                .frame(height: 42)
                .background(index == 0 ? HermesCopyTheme.tableHeader : HermesCopyTheme.tableCard)
                .overlay(alignment: .bottom) {
                    if index > 0 && index < rows.count - 1 {
                        Rectangle().fill(Color.white.opacity(0.04)).frame(height: 1)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(HermesCopyTheme.tableCard))
        .padding(.horizontal, -4)
    }

    private func cell(_ cells: [String], _ index: Int) -> String {
        index < cells.count ? cells[index] : ""
    }
}
