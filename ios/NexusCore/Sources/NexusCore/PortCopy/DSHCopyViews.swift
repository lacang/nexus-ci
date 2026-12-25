#if os(iOS)
import SwiftUI
import Foundation
import NexusDesignTokens

// MARK: - Theme

enum DSHCopyTheme {
    static let bg = Color(red: 255/255, green: 255/255, blue: 255/255)
    static let sidebar = Color(red: 232/255, green: 233/255, blue: 234/255)
    static let text = Color(red: 15/255, green: 17/255, blue: 21/255)
    static let muted = Color(red: 97/255, green: 102/255, blue: 107/255)
    static let secondary = Color(red: 157/255, green: 159/255, blue: 160/255)
    static let border = Color(red: 232/255, green: 233/255, blue: 234/255)
    static let soft = Color(red: 245/255, green: 246/255, blue: 247/255)
    static let blue = Color(red: 65/255, green: 118/255, blue: 230/255)
    static let badgeBg = Color(red: 228/255, green: 237/255, blue: 253/255)
    static let badgeText = Color(red: 14/255, green: 48/255, blue: 116/255)
    static let green = Color(red: 36/255, green: 160/255, blue: 92/255)
}

// MARK: - Preview data hooks (populated only by simulator preview harness)

enum DSHCopyPreviewData {
    static var workspaceName: String = "Super-agent Workspace"
    static var modelName: String = "deepseek-v4-1-flash-261214"
    static var footerLeft: String = "121 轮 354 步 · 173M tok · …"
    static var footerRight: String = "27%"
    static var providers: [(name: String, sub: String, custom: Bool)] = [
        ("DeepSeek", "", false),
        ("tokenhub", "自定义", true),
        ("ark", "自定义", true)
    ]
    static var schedules: [DshScheduleItem] = []
    static var superAgentLines: [String] = [
        "已加载会话与工作区状态",
        "Super-agent 事件流由 DSH 实例提供",
        "最近同步：刚刚"
    ]
}

// MARK: - Workspace root

enum DSHCopyPage: Equatable {
    case home
    case chat
    case plugins
    case schedule
    case superagent
    case teams
    case more
}

struct DSHCopyWorkspaceView: View {
    @ObservedObject var model: AppModel
    var onClose: (() -> Void)? = nil
    var previewRoute: String? = nil
    var previewMode: Bool = false

    @State private var page: DSHCopyPage = .home
    @State private var sidebarOpen = false
    @State private var showSettings = false
    @State private var showModelMenu = false
    @State private var selectedWorkspacePath = ""
    @State private var showNewSchedule = false
    @State private var showMoreMenu = false

    var body: some View {
        ZStack(alignment: .leading) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showMoreMenu {
                Color.black.opacity(0.001).ignoresSafeArea().onTapGesture { showMoreMenu = false }
                VStack(spacing: 0) {
                    Spacer()
                    VStack(spacing: 0) {
                        Button {
                            showMoreMenu = false
                            page = .plugins
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "square.grid.2x2")
                                    .font(.system(size: 13))
                                Text("浏览更多插件")
                                    .font(.system(size: 14))
                                Spacer()
                            }
                            .foregroundStyle(DSHCopyTheme.text)
                            .padding(.horizontal, 14)
                            .frame(height: 42)
                        }
                        .buttonStyle(.plain)
                        Rectangle().fill(DSHCopyTheme.border).frame(height: 1)
                        Button {
                            showMoreMenu = false
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "plus.circle")
                                    .font(.system(size: 13))
                                Text("创建你的插件")
                                    .font(.system(size: 14))
                                Spacer()
                            }
                            .foregroundStyle(DSHCopyTheme.text)
                            .padding(.horizontal, 14)
                            .frame(height: 42)
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(width: 268)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.black.opacity(0.08), lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.12), radius: 16, y: 6)
                    .padding(.bottom, 14)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if sidebarOpen {
                Color.black.opacity(0.22)
                    .ignoresSafeArea()
                    .onTapGesture { withAnimation(.easeOut(duration: 0.18)) { sidebarOpen = false } }
                DSHCopySidebarPanel(
                    model: model,
                    selectedWorkspacePath: $selectedWorkspacePath,
                    onClose: { withAnimation(.easeOut(duration: 0.18)) { sidebarOpen = false } },
                    onNewSession: {
                        sidebarOpen = false
                        page = .home
                    },
                    onSelectPage: { selected in
                        sidebarOpen = false
                        if selected == .more {
                            page = .home
                            showMoreMenu = true
                        } else {
                            page = selected
                        }
                    },
                    onSelectSession: { sid in
                        sidebarOpen = false
                        Task {
                            await model.selectSession("dsh", sid)
                            page = .chat
                        }
                    },
                    onSettings: {
                        sidebarOpen = false
                        showSettings = true
                    }
                )
                .transition(.move(edge: .leading))
            }
        }
        .background(DSHCopyTheme.bg.ignoresSafeArea())
        .preferredColorScheme(.light)
        .overlay(alignment: .topTrailing) {
            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(DSHCopyTheme.text)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(DSHCopyTheme.soft))
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
                .padding(.trailing, 12)
            }
        }
        .onAppear {
            applyPreviewRoute()
            if !previewMode && selectedWorkspacePath.isEmpty {
                selectedWorkspacePath = model.dshWorkspaces.first?.path ?? ""
            }
        }
        .task {
            guard !previewMode else { return }
            if model.dshStatus == nil { await model.refreshDshServer() }
            if model.chatSessions["dsh"] == nil { await model.loadSessions("dsh") }
            if selectedWorkspacePath.isEmpty {
                selectedWorkspacePath = model.dshWorkspaces.first?.path ?? ""
            }
        }
        .fullScreenCover(isPresented: $showSettings) {
            DSHCopySettingsView(model: model, previewMode: previewMode)
        }
        .sheet(isPresented: $showNewSchedule) {
            DSHCopyScheduleEditor(model: model)
        }
    }

    private func applyPreviewRoute() {
        guard let route = previewRoute else { return }
        switch route {
        case "sidebar": page = .home; sidebarOpen = true
        case "plugins": page = .plugins
        case "schedule": page = .schedule
        case "chat": page = .chat
        case "settings": page = .home; showSettings = true
        case "superagent": page = .superagent
        case "teams": page = .teams
        case "models": page = .home; showSettings = true
        case "modelMenu": page = .home; showModelMenu = true
        case "more": page = .home; sidebarOpen = true; showMoreMenu = true
        default: page = .home
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .home:
            DSHCopyHomeView(
                model: model,
                selectedWorkspacePath: $selectedWorkspacePath,
                showModelMenu: $showModelMenu,
                onSidebar: { withAnimation(.easeOut(duration: 0.18)) { sidebarOpen = true } },
                onNewSchedule: { showNewSchedule = true },
                onSent: { page = .chat }
            )
        case .chat:
            DSHCopyChatView(
                model: model,
                onBack: { page = .home },
                onSidebar: { withAnimation(.easeOut(duration: 0.18)) { sidebarOpen = true } }
            )
        case .plugins:
            DSHCopyPluginsView(model: model, onBack: { page = .home }, previewBlank: previewRoute == "plugins")
        case .schedule:
            DSHCopyScheduleView(model: model, onBack: { page = .home }, onNew: { showNewSchedule = true })
        case .superagent:
            DSHCopySuperAgentView(model: model, onBack: { page = .home })
        case .teams:
            DSHCopyTeamsView(model: model, onBack: { page = .home })
        case .more:
            DSHCopyHomeView(
                model: model,
                selectedWorkspacePath: $selectedWorkspacePath,
                showModelMenu: $showModelMenu,
                onSidebar: { withAnimation(.easeOut(duration: 0.18)) { sidebarOpen = true } },
                onNewSchedule: { showNewSchedule = true },
                onSent: { page = .chat }
            )
        }
    }
}

// MARK: - Home

struct DSHCopyHomeView: View {
    @ObservedObject var model: AppModel
    @Binding var selectedWorkspacePath: String
    @Binding var showModelMenu: Bool
    var onSidebar: () -> Void
    var onNewSchedule: () -> Void
    var onSent: (() -> Void)? = nil

    @AppStorage("dsh.copy.model") private var selectedModel = "deepseek-v4-1-flash-261214"
    @AppStorage("dsh.copy.agentTeams") private var agentTeams = false
    @AppStorage("dsh.copy.permission") private var permission = "完全权限"
    @FocusState private var inputFocused: Bool

    private var workspaceName: String {
        if !DSHCopyPreviewData.workspaceName.isEmpty && model.dshWorkspaces.isEmpty {
            return DSHCopyPreviewData.workspaceName
        }
        if let ws = model.dshWorkspaces.first(where: { $0.path == selectedWorkspacePath }) ?? model.dshWorkspaces.first {
            if let title = ws.title, !title.isEmpty { return title }
            return (ws.path as NSString).lastPathComponent
        }
        return "选择工作区"
    }

    private var draftBinding: Binding<String> {
        Binding(get: { model.draft(for: "dsh") }, set: { model.setDraft($0, for: "dsh") })
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
                hero
                workspaceRow
                    .padding(.top, 26)
                composerCard
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                Spacer(minLength: 0)
            }
            if showModelMenu {
                DSHCopyModelMenu(
                    model: model,
                    selectedModel: $selectedModel,
                    agentTeams: $agentTeams,
                    onClose: { showModelMenu = false }
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 110)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .background(DSHCopyTheme.bg.ignoresSafeArea())
        .onAppear {
            if selectedWorkspacePath.isEmpty { selectedWorkspacePath = model.dshWorkspaces.first?.path ?? "" }
            if !DSHCopyPreviewData.modelName.isEmpty && model.dshModels == nil {
                selectedModel = DSHCopyPreviewData.modelName
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button(action: onSidebar) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(DSHCopyTheme.muted)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            Spacer()
            Button {
                onSidebar()
            } label: {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(DSHCopyTheme.muted)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.top, 4)
    }

    private var hero: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("探索未至之境")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(DSHCopyTheme.text)
            Text("预览版")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DSHCopyTheme.badgeText)
                .padding(.horizontal, 7)
                .padding(.vertical, 1)
                .background(Capsule().fill(DSHCopyTheme.badgeBg))
                .overlay(Capsule().stroke(Color.black.opacity(0.04), lineWidth: 1))
        }
    }

    private var workspaceRow: some View {
        HStack(spacing: 0) {
            Menu {
                if model.dshWorkspaces.isEmpty {
                    Button(workspaceName) {}
                } else {
                    ForEach(model.dshWorkspaces) { ws in
                        Button(ws.title?.isEmpty == false ? ws.title! : ws.path) {
                            selectedWorkspacePath = ws.path
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(workspaceName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DSHCopyTheme.text)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(DSHCopyTheme.muted)
                }
                .padding(.horizontal, 8)
                .frame(height: 28)
            }
            .buttonStyle(.plain)
            Spacer()
            Menu {
                Button("标准模式") {}
                Button("Plan 模式") {}
            } label: {
                HStack(spacing: 4) {
                    Text("标准模式")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DSHCopyTheme.text)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(DSHCopyTheme.muted)
                }
                .padding(.horizontal, 8)
                .frame(height: 28)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
    }

    private var composerCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                if draftBinding.wrappedValue.isEmpty {
                    Text("描述你想要构建的内容, / 调用指令, @ 文件或对话")
                        .font(.system(size: 14))
                        .foregroundStyle(DSHCopyTheme.secondary)
                        .padding(.horizontal, 14)
                        .padding(.top, 10)
                        .allowsHitTesting(false)
                }
                TextField("", text: draftBinding, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .foregroundStyle(DSHCopyTheme.text)
                    .lineLimit(1...3)
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                    .focused($inputFocused)
            }
            .frame(minHeight: 54, alignment: .topLeading)
            composerToolsRow(showModelMenu: $showModelMenu, selectedModel: $selectedModel)
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
        }
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color.white)
                .shadow(color: Color.black.opacity(0.07), radius: 18, x: 0, y: 6)
        )
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.black.opacity(0.05), lineWidth: 1))
    }
}

// MARK: - Shared composer tools row

struct DSHCopyComposerTools: View {
    @ObservedObject var model: AppModel
    @Binding var showModelMenu: Bool
    @Binding var selectedModel: String
    @Binding var agentTeams: Bool
    @AppStorage("dsh.copy.permission") private var permission = "完全权限"
    var isStreaming: Bool = false
    var onSend: () -> Void
    var onStop: () -> Void

    private var draft: String { model.draft(for: "dsh") }
    private var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(spacing: 6) {
            Button {} label: {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DSHCopyTheme.text)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(DSHCopyTheme.soft))
            }
            .buttonStyle(.plain)
            Button {
                permission = permission == "完全权限" ? "标准权限" : (permission == "标准权限" ? "只读" : "完全权限")
            } label: {
                HStack(spacing: 2) {
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 12, weight: .medium))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                }
                .foregroundStyle(DSHCopyTheme.muted)
                .frame(height: 28)
                .padding(.horizontal, 6)
            }
            .buttonStyle(.plain)
            HStack(spacing: 4) {
                Text("提问引导")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DSHCopyTheme.text)
                Text("模糊时")
                    .font(.system(size: 11))
                    .foregroundStyle(DSHCopyTheme.secondary)
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(Capsule().fill(DSHCopyTheme.soft))
            Spacer(minLength: 0)
            Button {
                agentTeams.toggle()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "person.2")
                        .font(.system(size: 10, weight: .semibold))
                    Text("AgentTeams")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(agentTeams ? DSHCopyTheme.blue : DSHCopyTheme.muted)
                .padding(.horizontal, 7)
                .frame(height: 26)
                .background(Capsule().fill(agentTeams ? DSHCopyTheme.badgeBg : DSHCopyTheme.soft))
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            Button {
                showModelMenu.toggle()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "cpu")
                        .font(.system(size: 10, weight: .semibold))
                    Text(selectedModel)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                }
                .foregroundStyle(DSHCopyTheme.text)
                .frame(maxWidth: 98, alignment: .trailing)
                .frame(height: 28)
            }
            .buttonStyle(.plain)
            Button {} label: {
                Image(systemName: "mic")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DSHCopyTheme.muted)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            Button {
                if isStreaming { onStop() } else { onSend() }
            } label: {
                Image(systemName: isStreaming ? "stop.fill" : "arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(canSend || isStreaming ? DSHCopyTheme.blue : DSHCopyTheme.blue.opacity(0.45)))
            }
            .buttonStyle(.plain)
            .disabled(!canSend && !isStreaming)
        }
    }
}

extension DSHCopyHomeView {
    func composerToolsRow(showModelMenu: Binding<Bool>, selectedModel: Binding<String>) -> some View {
        DSHCopyComposerTools(
            model: model,
            showModelMenu: showModelMenu,
            selectedModel: selectedModel,
            agentTeams: $agentTeams,
            isStreaming: model.streaming["dsh"] == true,
            onSend: { sendFromHome() },
            onStop: { Task { await model.stop("dsh") } }
        )
    }

    func sendFromHome() {
        let text = model.draft(for: "dsh").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Task {
            if (model.currentSessionId["dsh"] ?? "").isEmpty {
                let cwd = selectedWorkspacePath.isEmpty ? nil : selectedWorkspacePath
                _ = await model.newDshSession(title: String(text.prefix(30)), cwd: cwd)
            }
            _ = await model.send("dsh", text: text)
            onSent?()
        }
    }
}

// MARK: - Model menu (overlay inside composer)

struct DSHCopyModelMenu: View {
    @ObservedObject var model: AppModel
    @Binding var selectedModel: String
    @Binding var agentTeams: Bool
    var onClose: () -> Void

    private var models: [String] {
        if let groups = model.dshModels?.groups, !groups.isEmpty {
            let ids = groups.flatMap { ($0.models ?? []).map { $0.id } }
            if !ids.isEmpty { return ids }
        }
        if !DSHCopyPreviewData.modelName.isEmpty { return [DSHCopyPreviewData.modelName] }
        return ["deepseek-v4-1-flash-261214"]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("模型")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DSHCopyTheme.text)
                Spacer()
                Text(selectedModel)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DSHCopyTheme.text)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DSHCopyTheme.muted)
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            Rectangle().fill(DSHCopyTheme.border).frame(height: 1)
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12))
                    .foregroundStyle(DSHCopyTheme.muted)
                Text("启用智能体团队协作")
                    .font(.system(size: 13))
                    .foregroundStyle(DSHCopyTheme.text)
                Spacer()
                Toggle("", isOn: $agentTeams)
                    .labelsHidden()
                    .tint(DSHCopyTheme.blue)
                    .scaleEffect(0.8)
            }
            .padding(.horizontal, 16)
            .frame(height: 40)
            ForEach(models, id: \.self) { item in
                Button {
                    selectedModel = item
                    if let sid = model.currentSessionId["dsh"], !sid.isEmpty {
                        Task { _ = await model.setDshSessionConfig(sid: sid, provider: "", model: item) }
                    }
                    onClose()
                } label: {
                    HStack {
                        Text(item)
                            .font(.system(size: 13, weight: selectedModel == item ? .semibold : .regular))
                            .foregroundStyle(DSHCopyTheme.text)
                        Spacer()
                        if selectedModel == item {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(DSHCopyTheme.blue)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                }
                .buttonStyle(.plain)
            }
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.black.opacity(0.08), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.12), radius: 20, y: 8)
    }
}

// MARK: - Sidebar

struct DSHCopySidebarPanel: View {
    @ObservedObject var model: AppModel
    @Binding var selectedWorkspacePath: String
    var onClose: () -> Void
    var onNewSession: () -> Void
    var onSelectPage: (DSHCopyPage) -> Void
    var onSelectSession: (String) -> Void
    var onSettings: () -> Void

    private var sessions: [SessionItem] {
        (model.chatSessions["dsh"] ?? []).filter { !($0.archived ?? false) }
    }

    private var workspaces: [WorkspaceItem] {
        if model.dshWorkspaces.isEmpty && !DSHCopyPreviewData.workspaceName.isEmpty {
            return [WorkspaceItem(id: "preview-ws", path: "/workspace/super-agent", title: "Super-agent Workspace", session_ids: nil)]
        }
        return model.dshWorkspaces
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(DSHCopyTheme.text)
                Text("deepseek")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(DSHCopyTheme.text)
                Text("HARNESS")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(DSHCopyTheme.text)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(DSHCopyTheme.muted)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 14)

            Button(action: onNewSession) {
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 14))
                    Text("新会话")
                        .font(.system(size: 14, weight: .medium))
                    Spacer()
                }
                .foregroundStyle(DSHCopyTheme.text)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.55)))
                .padding(.horizontal, 12)
            }
            .buttonStyle(.plain)

            VStack(spacing: 0) {
                panelRow("插件", icon: "puzzlepiece.extension", page: .plugins)
                panelRow("自动化任务", icon: "clock", page: .schedule, pinned: true)
                panelRow("Super-agent", icon: "sparkles", page: .superagent, pinned: true)
                panelRow("团队", icon: "person.3", page: .teams, pinned: true)
                panelRow("更多", icon: "ellipsis", page: .more)
            }
            .padding(.top, 10)

            HStack(spacing: 6) {
                Text("工作区")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DSHCopyTheme.muted)
                Spacer()
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(DSHCopyTheme.muted)
            }
            .padding(.horizontal, 16)
            .frame(height: 34)
            .padding(.top, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(workspaces) { ws in
                        let title = ws.title?.isEmpty == false ? ws.title! : ((ws.path as NSString).lastPathComponent.isEmpty ? ws.path : (ws.path as NSString).lastPathComponent)
                        Button {
                            selectedWorkspacePath = ws.path
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "folder")
                                    .font(.system(size: 13))
                                    .foregroundStyle(DSHCopyTheme.muted)
                                Text(title)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(DSHCopyTheme.text)
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 11))
                                    .foregroundStyle(DSHCopyTheme.secondary)
                            }
                            .padding(.horizontal, 14)
                            .frame(height: 32)
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(sessions) { session in
                        Button {
                            onSelectSession(session.id)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "bubble.left")
                                    .font(.system(size: 12))
                                    .foregroundStyle(DSHCopyTheme.secondary)
                                Text(session.title?.isEmpty == false ? session.title! : "新会话")
                                    .font(.system(size: 13))
                                    .foregroundStyle(DSHCopyTheme.text)
                                    .lineLimit(1)
                                Spacer()
                                if let ts = session.updated_at {
                                    Text(DSHCopyTime.relative(ts))
                                        .font(.system(size: 11))
                                        .foregroundStyle(DSHCopyTheme.secondary)
                                }
                            }
                            .padding(.leading, 34)
                            .padding(.trailing, 14)
                            .frame(height: 32)
                        }
                        .buttonStyle(.plain)
                    }
                    if workspaces.isEmpty && sessions.isEmpty {
                        Text("暂无会话")
                            .font(.system(size: 12))
                            .foregroundStyle(DSHCopyTheme.secondary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                    }
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
            Button {
                onSettings()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 14))
                    Text("更多")
                        .font(.system(size: 13))
                    Spacer()
                }
                .foregroundStyle(DSHCopyTheme.muted)
                .padding(.horizontal, 16)
                .frame(height: 32)
            }
            .buttonStyle(.plain)
            .padding(.bottom, 10)
        }
        .frame(width: 280)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(DSHCopyTheme.sidebar.ignoresSafeArea())
        .overlay(alignment: .trailing) {
            Rectangle().fill(Color.black.opacity(0.08)).frame(width: 1)
        }
    }

    private func panelRow(_ title: String, icon: String, page: DSHCopyPage, pinned: Bool = false) -> some View {
        Button {
            onSelectPage(page)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(DSHCopyTheme.muted)
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 14))
                    .foregroundStyle(DSHCopyTheme.text)
                Spacer()
                if page == .schedule && !model.dshSchedules.isEmpty {
                    Text("\(model.dshSchedules.count)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DSHCopyTheme.muted)
                }
                if pinned {
                    Image(systemName: "pin")
                        .font(.system(size: 10))
                        .foregroundStyle(DSHCopyTheme.secondary)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 32)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Chat

struct DSHCopyChatView: View {
    @ObservedObject var model: AppModel
    var onBack: () -> Void
    var onSidebar: () -> Void

    @AppStorage("dsh.copy.model") private var selectedModel = "deepseek-v4-1-flash-261214"
    @AppStorage("dsh.copy.agentTeams") private var agentTeams = false
    @State private var showModelMenu = false
    @State private var tick = 0
    @State private var selectedTab = 0

    private let agent = "dsh"
    private var sid: String? { model.currentSessionId[agent] }
    private var messages: [ChatMessage] { model.messages[agent] ?? [] }
    private var streaming: Bool { model.streaming[agent] == true }
    private var session: SessionItem? { (model.chatSessions[agent] ?? []).first { $0.id == sid } }
    private var title: String {
        if let t = session?.title, !t.isEmpty { return t }
        if !DSHCopyPreviewData.workspaceName.isEmpty { return DSHCopyPreviewData.workspaceName }
        return "新会话"
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            tabBar
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if messages.isEmpty && !streaming {
                            VStack(spacing: 8) {
                                Image(systemName: "bubble.left.and.text.bubble.right")
                                    .font(.system(size: 28))
                                    .foregroundStyle(DSHCopyTheme.secondary)
                                Text("有什么可以帮你？")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(DSHCopyTheme.text)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 90)
                        }
                        ForEach(messages) { msg in
                            messageRow(msg)
                                .id(msg.id.uuidString)
                        }
                        if streaming {
                            if let status = model.pendingStatus[agent], !status.isEmpty {
                                toolCard(status)
                            }
                            if let pending = model.pendingText[agent], !pending.isEmpty {
                                assistantText(pending)
                            } else {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text("生成中…")
                                        .font(.system(size: 14))
                                        .foregroundStyle(DSHCopyTheme.secondary)
                                }
                                .padding(.leading, 14)
                            }
                        }
                        Color.clear.frame(height: 1).id("dsh-copy-bottom")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 14)
                }
                .onChange(of: messages.count) { _ in
                    withAnimation { proxy.scrollTo("dsh-copy-bottom", anchor: .bottom) }
                }
                .onChange(of: model.pendingText[agent] ?? "") { _ in
                    proxy.scrollTo("dsh-copy-bottom", anchor: .bottom)
                }
            }
            composerArea
        }
        .background(DSHCopyTheme.bg.ignoresSafeArea())
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button(action: onSidebar) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(DSHCopyTheme.text)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DSHCopyTheme.text)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button {
                showModelMenu.toggle()
            } label: {
                Image(systemName: "cpu")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(DSHCopyTheme.muted)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            Button {} label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DSHCopyTheme.muted)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            Button {} label: {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(DSHCopyTheme.muted)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.top, 4)
    }

    private var tabBar: some View {
        HStack(spacing: 20) {
            Button { selectedTab = 0 } label: {
                Text("对话")
                    .font(.system(size: 13, weight: selectedTab == 0 ? .semibold : .regular))
                    .foregroundStyle(selectedTab == 0 ? DSHCopyTheme.text : DSHCopyTheme.muted)
            }
            .buttonStyle(.plain)
            Button { selectedTab = 1 } label: {
                Text("轨迹")
                    .font(.system(size: 13, weight: selectedTab == 1 ? .semibold : .regular))
                    .foregroundStyle(selectedTab == 1 ? DSHCopyTheme.text : DSHCopyTheme.muted)
            }
            .buttonStyle(.plain)
            Button {} label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12))
                    .foregroundStyle(DSHCopyTheme.muted)
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .padding(.horizontal, 18)
        .frame(height: 34)
    }

    @ViewBuilder private func messageRow(_ msg: ChatMessage) -> some View {
        if msg.role == "user" {
            HStack {
                Spacer(minLength: 40)
                Text(msg.text)
                    .font(.system(size: 15))
                    .foregroundStyle(DSHCopyTheme.text)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(DSHCopyTheme.soft))
            }
        } else {
            assistantText(msg.text)
        }
    }

    private func assistantText(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(DSHCopyMarkdown.blocks(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .bullet(let value):
                    HStack(alignment: .top, spacing: 8) {
                        Text("•")
                            .font(.system(size: 15))
                            .foregroundStyle(DSHCopyTheme.text)
                        Text(value)
                            .font(.system(size: 15))
                            .foregroundStyle(DSHCopyTheme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                case .paragraph(let value):
                    Text(value)
                        .font(.system(size: 15))
                        .foregroundStyle(DSHCopyTheme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 2)
                }
            }
        }
    }

    private func toolCard(_ status: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: status.contains("完成") ? "checkmark.circle.fill" : "wrench.and.screwdriver.fill")
                .font(.system(size: 13))
                .foregroundStyle(status.contains("完成") ? DSHCopyTheme.green : DSHCopyTheme.blue)
            Text(status)
                .font(.system(size: 13))
                .foregroundStyle(DSHCopyTheme.text)
                .lineLimit(1)
            Spacer(minLength: 0)
            if !status.contains("完成") {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DSHCopyTheme.soft))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(DSHCopyTheme.border, lineWidth: 1))
    }

    private var composerArea: some View {
        ZStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    if model.draft(for: agent).isEmpty {
                        Text("发消息或创建任务，/ 调用指令，@ 文件或对话")
                            .font(.system(size: 14))
                            .foregroundStyle(DSHCopyTheme.secondary)
                            .padding(.horizontal, 14)
                            .padding(.top, 10)
                            .allowsHitTesting(false)
                    }
                    TextField("", text: Binding(get: { model.draft(for: agent) }, set: { model.setDraft($0, for: agent) }), axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .foregroundStyle(DSHCopyTheme.text)
                        .lineLimit(1...3)
                        .padding(.horizontal, 14)
                        .padding(.top, 8)
                }
                .frame(minHeight: 54, alignment: .topLeading)
                DSHCopyComposerTools(
                    model: model,
                    showModelMenu: $showModelMenu,
                    selectedModel: $selectedModel,
                    agentTeams: $agentTeams,
                    isStreaming: streaming,
                    onSend: { send() },
                    onStop: { Task { await model.stop(agent) } }
                )
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Color.white)
                    .shadow(color: Color.black.opacity(0.08), radius: 18, x: 0, y: 4)
            )
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.black.opacity(0.05), lineWidth: 1))
            .padding(.horizontal, 12)
            if showModelMenu {
                DSHCopyModelMenu(model: model, selectedModel: $selectedModel, agentTeams: $agentTeams, onClose: { showModelMenu = false })
                    .padding(.horizontal, 18)
                    .offset(y: -112)
            }
        }
        .padding(.top, 6)
        .background(DSHCopyTheme.bg.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .bottom) {
            HStack {
                Text(DSHCopyPreviewData.footerLeft)
                    .font(.system(size: 11))
                    .foregroundStyle(DSHCopyTheme.secondary)
                    .lineLimit(1)
                Spacer()
                Text(DSHCopyPreviewData.footerRight)
                    .font(.system(size: 11))
                    .foregroundStyle(DSHCopyTheme.secondary)
            }
            .padding(.horizontal, 18)
            .offset(y: 12)
            .allowsHitTesting(false)
        }
    }

    private func send() {
        let text = model.draft(for: agent).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Task {
            if (model.currentSessionId[agent] ?? "").isEmpty {
                _ = await model.newDshSession(title: String(text.prefix(30)), cwd: nil)
            }
            _ = await model.send(agent, text: text)
        }
    }
}

enum DSHCopyMarkdown {
    enum Block { case paragraph(String); case bullet(String) }
    static func blocks(_ text: String) -> [Block] {
        var out: [Block] = []
        var paragraph: [String] = []
        func flush() {
            if !paragraph.isEmpty {
                out.append(.paragraph(paragraph.joined(separator: " ")))
                paragraph.removeAll()
            }
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flush()
                continue
            }
            if line.hasPrefix("• ") || line.hasPrefix("- ") || line.hasPrefix("* ") {
                flush()
                out.append(.bullet(String(line.dropFirst(2))))
            } else {
                paragraph.append(line)
            }
        }
        flush()
        return out
    }
}

enum DSHCopyTime {
    static func relative(_ millis: Int) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(millis) / 1000)
        let delta = max(0, Date().timeIntervalSince(date))
        if delta < 60 { return "刚刚" }
        if delta < 3600 { return "\(Int(delta / 60))分钟" }
        if delta < 86400 { return "\(Int(delta / 3600))小时" }
        return "\(Int(delta / 86400))天"
    }
}

// MARK: - Plugins

struct DSHCopyPluginsView: View {
    @ObservedObject var model: AppModel
    var onBack: () -> Void
    var previewBlank: Bool = false
    @State private var tab = 0
    @AppStorage("dsh.copy.pluginsInstalled") private var installedRaw = "提问引导,Super-agent,AgentTeams,dsh-thinking-levels,dsh-im"

    private var installed: [String] {
        installedRaw.split(separator: ",").map(String.init)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(DSHCopyTheme.text)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .padding(.leading, 6)
            .padding(.top, 2)
            Text("插件")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(DSHCopyTheme.text)
                .padding(.horizontal, 20)
                .padding(.top, 6)
            HStack(spacing: 4) {
                Text("安装、启用和配置插件")
                    .font(.system(size: 14))
                    .foregroundStyle(DSHCopyTheme.muted)
                Image(systemName: "info.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(DSHCopyTheme.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            HStack(spacing: 24) {
                Button { tab = 0 } label: {
                    Text("已安装")
                        .font(.system(size: 15, weight: tab == 0 ? .semibold : .regular))
                        .foregroundStyle(tab == 0 ? DSHCopyTheme.text : DSHCopyTheme.muted)
                }
                .buttonStyle(.plain)
                Button { tab = 1 } label: {
                    Text("发现")
                        .font(.system(size: 15, weight: tab == 1 ? .semibold : .regular))
                        .foregroundStyle(tab == 1 ? DSHCopyTheme.text : DSHCopyTheme.muted)
                }
                .buttonStyle(.plain)
                Spacer()
                Button {} label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DSHCopyTheme.muted)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 28)
            .padding(.top, 22)
            if !previewBlank {
                if tab == 0 {
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(installed, id: \.self) { name in
                                HStack(spacing: 10) {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(DSHCopyTheme.soft)
                                        .frame(width: 34, height: 34)
                                        .overlay(Image(systemName: "puzzlepiece.extension").font(.system(size: 14)).foregroundStyle(DSHCopyTheme.muted))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(name)
                                            .font(.system(size: 14, weight: .medium))
                                            .foregroundStyle(DSHCopyTheme.text)
                                        Text("已启用")
                                            .font(.system(size: 11))
                                            .foregroundStyle(DSHCopyTheme.secondary)
                                    }
                                    Spacer()
                                    Button {
                                        installedRaw = installed.filter { $0 != name }.joined(separator: ",")
                                    } label: {
                                        Text("停用")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(DSHCopyTheme.muted)
                                            .padding(.horizontal, 10)
                                            .frame(height: 26)
                                            .background(Capsule().fill(DSHCopyTheme.soft))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 12)
                                .frame(height: 54)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(DSHCopyTheme.border, lineWidth: 1))
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 16)
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            discoverRow("Super-agent", "多智能体协作与任务分发")
                            discoverRow("AgentTeams", "团队控制台与成员编排")
                            discoverRow("dsh-thinking-levels", "思考强度切换")
                            discoverRow("IM 机器人", "企业微信等 IM 渠道接入")
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 16)
                    }
                }
            } else {
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DSHCopyTheme.bg.ignoresSafeArea())
    }

    private func discoverRow(_ title: String, _ sub: String) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(DSHCopyTheme.soft)
                .frame(width: 34, height: 34)
                .overlay(Image(systemName: "puzzlepiece.extension").font(.system(size: 14)).foregroundStyle(DSHCopyTheme.muted))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(DSHCopyTheme.text)
                Text(sub)
                    .font(.system(size: 11))
                    .foregroundStyle(DSHCopyTheme.secondary)
            }
            Spacer()
            Button {} label: {
                Text("安装")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DSHCopyTheme.blue)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Capsule().fill(DSHCopyTheme.badgeBg))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .frame(height: 54)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(DSHCopyTheme.border, lineWidth: 1))
    }
}

// MARK: - Schedule

struct DSHCopyScheduleView: View {
    @ObservedObject var model: AppModel
    var onBack: () -> Void
    var onNew: () -> Void
    @State private var filter = "全部"
    @State private var query = ""
    @State private var previewSchedules: [DshScheduleItem] = []

    private var schedules: [DshScheduleItem] {
        let base = model.dshSchedules.isEmpty ? previewSchedules : model.dshSchedules
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return base.filter { item in
            let matchFilter: Bool
            switch filter {
            case "已开启": matchFilter = (item.enabled ?? true) && !(item.status == "paused")
            case "已暂停": matchFilter = item.status == "paused" || (item.enabled ?? true) == false
            case "已结束": matchFilter = item.status == "finished" || item.status == "done"
            default: matchFilter = true
            }
            let text = "\(item.title ?? "") \(item.schedule ?? "")"
            return matchFilter && (q.isEmpty || text.localizedCaseInsensitiveContains(q))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(DSHCopyTheme.text)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .padding(.leading, 6)
            .padding(.top, 2)
            HStack {
                Text("自动化任务")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(DSHCopyTheme.text)
                Spacer()
                Button(action: onNew) {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .semibold))
                        Text("新建")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .foregroundStyle(DSHCopyTheme.text)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DSHCopyTheme.soft))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            HStack(spacing: 18) {
                ForEach(["已开启", "已暂停", "已结束", "全部"], id: \.self) { item in
                    Button { filter = item } label: {
                        Text(item)
                            .font(.system(size: 14, weight: filter == item ? .semibold : .regular))
                            .foregroundStyle(filter == item ? DSHCopyTheme.text : DSHCopyTheme.muted)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 28)
            .padding(.top, 22)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DSHCopyTheme.muted)
                TextField("", text: $query, prompt: Text("搜索自动化任务").foregroundStyle(DSHCopyTheme.secondary))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(DSHCopyTheme.text)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DSHCopyTheme.soft))
            .padding(.horizontal, 28)
            .padding(.top, 18)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(schedules) { item in
                        scheduleRow(item)
                    }
                    if schedules.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "clock")
                                .font(.system(size: 26))
                                .foregroundStyle(DSHCopyTheme.secondary)
                            Text("还没有自动化任务")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(DSHCopyTheme.text)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DSHCopyTheme.bg.ignoresSafeArea())
        .task {
            if !model.dshSchedules.isEmpty { return }
            if model.dshStatus == nil && !model.authenticated { return }
            if model.authenticated && model.cookie != nil {
                await model.refreshDshServer()
            }
        }
        .onAppear {
            if model.dshSchedules.isEmpty && previewSchedules.isEmpty {
                previewSchedules = DSHCopyPreviewData.schedules
            }
        }
    }

    private func scheduleRow(_ item: DshScheduleItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "clock")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(DSHCopyTheme.muted)
                .frame(width: 20, height: 22)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title?.isEmpty == false ? item.title! : "自动化任务")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DSHCopyTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(scheduleSubtitle(item))
                    .font(.system(size: 13))
                    .foregroundStyle(DSHCopyTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) {
            Rectangle().fill(DSHCopyTheme.border).frame(height: 1)
        }
    }

    private func scheduleSubtitle(_ item: DshScheduleItem) -> String {
        let schedule = item.schedule?.isEmpty == false ? item.schedule! : ""
        var parts: [String] = []
        if !schedule.isEmpty { parts.append(schedule) }
        if let next = item.next_run_at?.stringValue, !next.isEmpty {
            parts.append("下次计划时间：" + next)
        } else {
            parts.append(item.status == "paused" ? "已暂停" : "已开启")
        }
        return parts.joined(separator: " • ")
    }
}

struct DSHCopyScheduleEditor: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var schedule = "0 7 * * 1-5"
    @State private var prompt = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("名称", text: $title)
                    TextField("调度（cron 或自然语言）", text: $schedule)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("提示词", text: $prompt, axis: .vertical)
                        .lineLimit(3...8)
                } footer: {
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(.red)
                    } else {
                        Text("当前 DSH 移动桥只提供定时任务列表读取；创建/编辑需要在 DSH 实例端开启对应插件权限。")
                    }
                }
            }
            .navigationTitle("新建自动化任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        let s = schedule.trimmingCharacters(in: .whitespacesAndNewlines)
                        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !t.isEmpty, !s.isEmpty, !p.isEmpty else {
                            errorMessage = "请填写名称、调度和提示词。"
                            return
                        }
                        errorMessage = "DSH 当前通道未暴露创建接口，未提交到服务端。"
                    }
                }
            }
        }
    }
}

// MARK: - Settings

struct DSHCopySettingsView: View {
    @ObservedObject var model: AppModel
    var previewMode: Bool = false
    @Environment(\.dismiss) private var dismiss

    @AppStorage("dsh.copy.settingsTab") private var tab = 0
    @AppStorage("dsh.copy.permission") private var permission = "完全权限"
    @AppStorage("dsh.copy.language") private var language = "中文"
    @AppStorage("dsh.copy.appearance") private var appearance = "浅色"
    @AppStorage("dsh.copy.fontSize") private var fontSize = 14
    @AppStorage("dsh.copy.stepDetail") private var stepDetail = "详细"
    @AppStorage("dsh.copy.stepCollapse") private var stepCollapse = "回答结束后"
    @AppStorage("dsh.copy.collapsedReply") private var collapsedReply = "全部回复"
    @AppStorage("dsh.copy.showCodeWork") private var showCodeWork = false
    @AppStorage("dsh.copy.busySend") private var busySend = "排队发送"
    @AppStorage("dsh.copy.uploadLog") private var uploadLog = true

    private let tabs: [(String, String)] = [
        ("通用设置", "gearshape"),
        ("模型", "cpu"),
        ("内置插件", "puzzlepiece.extension"),
        ("Agent 预设", "person.crop.circle"),
        ("IM机器人", "message"),
        ("起子插件设置", "wrench.and.screwdriver"),
        ("提问引导", "questionmark.circle"),
        ("连接移动端设备", "iphone")
    ]

    private var previewProviders: [(name: String, sub: String, custom: Bool)] {
        if let groups = model.dshModels?.groups, !groups.isEmpty {
            return groups.map { group in
                let title = group.provider.lowercased().contains("deepseek") ? "DeepSeek" : group.provider
                return (name: title, sub: group.provider, custom: group.provider.lowercased().contains("deepseek"))
            }
        }
        return DSHCopyPreviewData.providers
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("设置")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(DSHCopyTheme.text)
                Spacer()
                Button {} label: {
                    Text("打开配置文件")
                        .font(.system(size: 14))
                        .foregroundStyle(DSHCopyTheme.text)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 8).fill(DSHCopyTheme.soft))
                }
                .buttonStyle(.plain)
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(DSHCopyTheme.text)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 15)
            .padding(.top, 12)
            .padding(.bottom, 12)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(tabs.enumerated()), id: \.offset) { index, item in
                        Button {
                            tab = index
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: item.1)
                                    .font(.system(size: 12, weight: .medium))
                                Text(item.0)
                                    .font(.system(size: 14, weight: tab == index ? .semibold : .regular))
                            }
                            .foregroundStyle(tab == index ? DSHCopyTheme.blue : DSHCopyTheme.text)
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tab == index ? DSHCopyTheme.badgeBg : Color.clear))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
            }
            .padding(.bottom, 8)

            Rectangle().fill(DSHCopyTheme.border).frame(height: 1)

            ScrollView {
                if tab == 0 {
                    generalContent
                } else if tab == 1 {
                    modelsContent
                } else {
                    otherContent
                }
            }
        }
        .background(DSHCopyTheme.bg.ignoresSafeArea())
        .preferredColorScheme(.light)
    }

    private var generalContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            settingRow(title: "权限", desc: "选择新会话的默认权限模式", value: permission) {
                permission = cycle(permission, ["完全权限", "标准权限", "只读"])
            }
            settingRow(title: "语言", desc: nil, value: language) {
                language = cycle(language, ["中文", "English"])
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("外观")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DSHCopyTheme.text)
                HStack(spacing: 8) {
                    ForEach(["浅色", "深色", "跟随系统"], id: \.self) { option in
                        Button {
                            appearance = option
                        } label: {
                            Text(option)
                                .font(.system(size: 13, weight: appearance == option ? .semibold : .regular))
                                .foregroundStyle(appearance == option ? DSHCopyTheme.blue : DSHCopyTheme.text)
                                .frame(maxWidth: .infinity)
                                .frame(height: 34)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(appearance == option ? DSHCopyTheme.badgeBg : DSHCopyTheme.soft))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 16)
            settingRow(title: "字号大小", desc: "仅影响会话内容的字号", value: "\(fontSize) px") {
                fontSize = fontSize >= 20 ? 12 : fontSize + 1
            }
            settingRow(title: "工作步骤展示", desc: "选择希望看到多少工具调用细节", value: stepDetail) {
                stepDetail = cycle(stepDetail, ["详细", "精简", "隐藏"])
            }
            settingRow(title: "工作步骤收起时机", desc: "选择何时自动收起工作步骤", value: stepCollapse) {
                stepCollapse = cycle(stepCollapse, ["回答结束后", "从不", "开始时"])
            }
            settingRow(title: "收起后显示的回复", desc: "工作步骤收起后，保留哪些助手回复", value: collapsedReply) {
                collapsedReply = cycle(collapsedReply, ["全部回复", "最终回复", "仅状态"])
            }
            toggleRow(title: "显示代码工作视图", desc: "开启后，显示轨迹、本轮代码差异，可选择完整的 Agent 预设切换", isOn: $showCodeWork)
            settingRow(title: "快捷键", desc: "查看和编辑当前可用的快捷键和输入操作", value: "编辑快捷键") {}
            settingRow(title: "繁忙时的发送行为", desc: "智能体运行时 Enter 键和发送按钮的行为；Cmd/Ctrl+Enter 使用另一行为", value: busySend) {
                busySend = cycle(busySend, ["排队发送", "打断发送", "追加引导"])
            }
            settingRow(title: "性能与用量", desc: "选择性能与用量信息展示的详细程度", value: "详细") {}
            toggleRow(title: "在使用官方模型 API 时上传 Session Log", desc: "帮助改进 DeepSeek 模型与产品", isOn: $uploadLog)
            Text("当前版本：0.2.2-rc.5")
                .font(.system(size: 12))
                .foregroundStyle(DSHCopyTheme.secondary)
                .padding(.horizontal, 15)
                .padding(.vertical, 18)
        }
        .padding(.top, 6)
    }

    private var modelsContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("模型")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(DSHCopyTheme.text)
                .padding(.horizontal, 15)
                .padding(.top, 16)
            Text("填入各提供商的 API 密钥即可使用其模型。")
                .font(.system(size: 13))
                .foregroundStyle(DSHCopyTheme.muted)
                .padding(.horizontal, 15)
                .padding(.top, 8)
            VStack(spacing: 0) {
                ForEach(Array(previewProviders.enumerated()), id: \.offset) { _, provider in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(provider.name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(DSHCopyTheme.text)
                            if !provider.custom {
                                Circle()
                                    .fill(DSHCopyTheme.blue)
                                    .frame(width: 5, height: 5)
                            }
                            Spacer()
                            Button {} label: {
                                Text("编辑").font(.system(size: 13)).foregroundStyle(DSHCopyTheme.muted)
                            }
                            .buttonStyle(.plain)
                        }
                        HStack(spacing: 6) {
                            Text(provider.sub.isEmpty ? provider.name.lowercased() : provider.sub)
                                .font(.system(size: 13))
                                .foregroundStyle(DSHCopyTheme.muted)
                            if provider.custom {
                                Text("自定义")
                                    .font(.system(size: 11))
                                    .foregroundStyle(DSHCopyTheme.muted)
                                    .padding(.horizontal, 5)
                                    .frame(height: 20)
                                    .background(RoundedRectangle(cornerRadius: 5).fill(DSHCopyTheme.soft))
                            }
                            Spacer()
                            Button {} label: {
                                Text("删除").font(.system(size: 13)).foregroundStyle(DSHCopyTheme.muted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 14)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(DSHCopyTheme.border).frame(height: 1)
                    }
                }
            }
            .padding(.top, 18)
            Button {} label: {
                Text("+ 添加模型提供商")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(DSHCopyTheme.blue)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(RoundedRectangle(cornerRadius: 8).fill(DSHCopyTheme.badgeBg))
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
        }
    }

    private var otherContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(tabs.enumerated()), id: \.offset) { index, item in
                if index == tab {
                    Text(item.0)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(DSHCopyTheme.text)
                    Text("该项由 DSH 实例插件提供；当前移动端已接通的设置项见「通用设置」和「模型」。")
                        .font(.system(size: 13))
                        .foregroundStyle(DSHCopyTheme.muted)
                }
            }
        }
        .padding(15)
    }

    private func settingRow(title: String, desc: String?, value: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DSHCopyTheme.text)
                if let desc {
                    Text(desc)
                        .font(.system(size: 12))
                        .foregroundStyle(DSHCopyTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Button(action: action) {
                HStack(spacing: 3) {
                    Text(value)
                        .font(.system(size: 13))
                        .foregroundStyle(DSHCopyTheme.text)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(DSHCopyTheme.muted)
                }
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(DSHCopyTheme.soft))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 14)
    }

    private func toggleRow(title: String, desc: String?, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DSHCopyTheme.text)
                if let desc {
                    Text(desc)
                        .font(.system(size: 12))
                        .foregroundStyle(DSHCopyTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(DSHCopyTheme.blue)
                .scaleEffect(0.85)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 14)
    }

    private func cycle(_ current: String, _ values: [String]) -> String {
        guard let idx = values.firstIndex(of: current) else { return values.first ?? current }
        return values[(idx + 1) % values.count]
    }
}

// MARK: - Super-agent / Teams

struct DSHCopySuperAgentView: View {
    @ObservedObject var model: AppModel
    var onBack: () -> Void
    @State private var tab = "对话分身"

    private let tabs = ["对话分身", "总览", "Worker 模型", "规则", "计划", "分身协作", "活动", "更多"]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(DSHCopyTheme.text)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .padding(.leading, 6)
            .padding(.top, 2)
            Text("Super-agent Workspace")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(DSHCopyTheme.text)
                .padding(.horizontal, 18)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(tabs, id: \.self) { item in
                        Button { tab = item } label: {
                            Text(item)
                                .font(.system(size: 13, weight: tab == item ? .semibold : .regular))
                                .foregroundStyle(tab == item ? DSHCopyTheme.text : DSHCopyTheme.muted)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 18)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(DSHCopyPreviewData.superAgentLines.enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .top, spacing: 8) {
                            Text("•")
                                .font(.system(size: 15))
                                .foregroundStyle(DSHCopyTheme.text)
                            Text(line)
                                .font(.system(size: 15))
                                .foregroundStyle(DSHCopyTheme.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if let status = model.dshStatus {
                        Text("DSH v\(status.version ?? "—") · 在线 \(status.online == true ? "是" : "否") · 工作区 \(status.workspaces_count ?? 0) · 会话 \(status.sessions_count ?? 0)")
                            .font(.system(size: 12))
                            .foregroundStyle(DSHCopyTheme.secondary)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DSHCopyTheme.bg.ignoresSafeArea())
    }
}

struct DSHCopyTeamsView: View {
    @ObservedObject var model: AppModel
    var onBack: () -> Void
    @AppStorage("dsh.copy.autoRefresh") private var autoRefresh = false
    @State private var teams: [String] = []

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(DSHCopyTheme.text)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .padding(.leading, 6)
            .padding(.top, 2)
            Text("AGENT TEAMS")
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.4)
                .foregroundStyle(DSHCopyTheme.muted)
                .padding(.top, 8)
            Text("团队控制台")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(DSHCopyTheme.text)
                .padding(.top, 4)
            Text("跨工作区查看成员、任务依赖与执行进度")
                .font(.system(size: 13))
                .foregroundStyle(DSHCopyTheme.muted)
                .padding(.top, 8)
            HStack {
                Text("自动刷新")
                    .font(.system(size: 13))
                    .foregroundStyle(DSHCopyTheme.muted)
                Spacer()
                Toggle("", isOn: $autoRefresh)
                    .labelsHidden()
                    .tint(DSHCopyTheme.blue)
                    .scaleEffect(0.8)
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)
            if teams.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.system(size: 18))
                        .foregroundStyle(DSHCopyTheme.secondary)
                    Text("还没有团队")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(DSHCopyTheme.text)
                    Text("在任意会话中创建团队后，会在这里汇总显示；无需先打开该会话。")
                        .font(.system(size: 13))
                        .foregroundStyle(DSHCopyTheme.muted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 40)
                }
                .padding(.top, 80)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(DSHCopyTheme.bg.ignoresSafeArea())
    }
}

#endif
