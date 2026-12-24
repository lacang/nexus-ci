import SwiftUI
#if os(iOS)
import UIKit
#endif

struct DrawerButton: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Button {
            #if os(iOS)
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            #endif
            model.drawerOpen = true
        } label: {
            Image(systemName: "line.3.horizontal").font(.title3)
                .frame(width: 44, height: 44)
        }.accessibilityLabel("打开侧栏")
    }
}

struct ChatDrawer: View {
    @ObservedObject var model: AppModel
    @State private var search = ""
    private func row(_ title: String, _ symbol: String, active: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button {
            model.drawerOpen = false
            action()
        } label: {
            HStack(spacing: 13) {
                Image(systemName: symbol).frame(width: 23)
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).frame(minHeight: 46)
            .background(RoundedRectangle(cornerRadius: 13).fill(active ? Color.chatFill : .clear))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索对话", text: $search).textFieldStyle(.plain)
                Button { model.drawerOpen = false } label: {
                    Image(systemName: "xmark").frame(width: 36, height: 40)
                }.accessibilityLabel("关闭侧栏")
            }.padding(.leading, 12).padding(.trailing, 5).background(Capsule().fill(Color.chatFill))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if search.isEmpty {
                        row("Dot", "sparkles", active: model.selectedTab == .dot) { model.selectedTab = .dot }
                        row("对话", "bubble.left", active: model.selectedTab == .chat) {
                            model.selectedTab = .chat
                            Task { await model.onChatAppear() }
                        }
                        #if os(iOS)
                        row("DSH 手机版", "iphone") { model.showMobile = true }
                        #endif
                        row("任务", "checklist", active: model.selectedTab == .tasks) { model.selectedTab = .tasks }
                        row("工程", "folder", active: model.selectedTab == .projects) { model.selectedTab = .projects }
                        row("设备", "desktopcomputer", active: model.selectedTab == .devices) { model.selectedTab = .devices }
                        Divider().padding(.vertical, 10)
                    }
                    recent
                }
            }.scrollDismissesKeyboard(.interactively)
            Divider()
            HStack {
                row("设置", "gearshape") { model.showSettings = true }
                Button {
                    model.drawerOpen = false
                    model.presentOps(.attention)
                } label: {
                    Image(systemName: model.unread > 0 ? "bell.badge" : "bell").frame(width: 44, height: 44)
                }.accessibilityLabel("运维消息")
            }
        }
        .padding(.horizontal, 14).padding(.top, 10)
        .foregroundStyle(Color.primary)
        .task {
            if model.chatSessions["hermes"] == nil { await model.loadSessions("hermes") }
        }
    }

    @ViewBuilder private var recent: some View {
        if case .provider(let id) = model.selectedEngine {
            let rows = (model.providerSessions[id] ?? []).filter {
                search.isEmpty || ($0.title ?? "").localizedCaseInsensitiveContains(search)
            }
            if !rows.isEmpty {
                Text(model.providerName(id)).font(.caption).foregroundStyle(.secondary).padding(.leading, 12)
                ForEach(rows) { session in
                    row(session.title ?? "新对话", "bubble.left") {
                        model.selectedTab = .chat
                        Task { await model.selectProviderSession(id, session.id) }
                    }.disabled(model.providerStreaming[id] == true)
                }
            }
        }
        Text("Hermes").font(.caption).foregroundStyle(.secondary).padding(.leading, 12).padding(.top, 10)
        let sessions = model.visibleSessions("hermes", search: search)
        if sessions.isEmpty {
            Text("暂无匹配的会话").foregroundStyle(.secondary).padding(12)
        }
        ForEach(sessions) { session in
            row(model.sessionTitle("hermes", session), "bubble.left") {
                model.selectedTab = .chat
                Task {
                    await model.selectEngine(.hermes)
                    await model.selectSession("hermes", session.id)
                }
            }.disabled(model.streaming["hermes"] == true)
        }
    }
}

struct ChatRootView: View {
    @ObservedObject var model: AppModel
    @State private var creating = false
    private var dot: Bool { model.selectedTab == .dot }
    private var title: String {
        if dot { return "Dot" }
        switch model.selectedEngine {
        case .provider(let id): return model.providerCurrentSessionInfo(id)?.model ?? model.provider(id)?.selected_model ?? model.providerName(id)
        case .hermes: return "Hermes"
        case .dsh: return "DSH Server"
        case .dshmac: return "DSH Mac"
        case .codex: return "Codex"
        }
    }
    private var busy: Bool {
        if dot { return model.dotStreaming || !model.dotLoaded }
        if let id = model.selectedEngine.providerId { return model.providerStreaming[id] == true }
        return model.streaming["hermes"] == true
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    DrawerButton(model: model)
                    Button { model.showEngines = true } label: {
                        HStack(spacing: 5) {
                            Text(title).font(.headline).lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                        }.frame(minHeight: 44)
                    }.accessibilityLabel("切换模型或智能体，当前为 " + title)
                    Spacer(minLength: 0)
                    #if os(iOS)
                    Button { model.showMobile = true } label: {
                        Text("DSH").font(.subheadline.weight(.semibold)).padding(.horizontal, 11)
                            .frame(height: 32).background(Capsule().fill(Color.chatFill))
                            .frame(height: 44)
                    }.accessibilityLabel("打开 DSH 手机版")
                    #endif
                    if dot || model.selectedEngine.isProvider || model.selectedEngine == .hermes {
                        Button { create() } label: {
                            Image(systemName: "square.and.pencil").font(.title3).frame(width: 44, height: 44)
                        }.disabled(creating || busy).accessibilityLabel("新对话")
                        options
                    }
                }
                .buttonStyle(.plain).padding(.horizontal, 8).frame(minHeight: 50)
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color.chatPaper.ignoresSafeArea())
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
            .simultaneousGesture(DragGesture(minimumDistance: 26).onEnded { g in
                if g.startLocation.x < 24 && g.translation.width > 70 && abs(g.translation.height) < 45 {
                    model.drawerOpen = true
                }
            })
        }
    }

    @ViewBuilder private var content: some View {
        if dot {
            DotChat(model: model)
        } else {
            switch model.selectedEngine {
            case .provider(let id): ModelChatView(model: model, providerId: id).id(id)
            case .hermes: HermesChatView(model: model)
            case .dsh: DSHServerView(model: model)
            case .dshmac: DSHMacView(model: model)
            case .codex: CodexView(model: model)
            }
        }
    }

    private var options: some View {
        Menu {
            if dot {
                NavigationLink { DotView(model: model) } label: { Label("简报与记忆", systemImage: "book") }
            } else {
                Button { model.showChatHistory = true } label: {
                    Label("管理会话", systemImage: "clock")
                }.disabled(busy)
                if let id = model.selectedEngine.providerId {
                    if let u = model.providerUsage[id] {
                        Text("用量 · 输入 \(u.input ?? 0) · 输出 \(u.output ?? 0)")
                    }
                    NavigationLink { ProvidersView(model: model) } label: { Label("供应商设置", systemImage: "slider.horizontal.3") }
                }
            }
            Button { model.showSettings = true } label: { Label("设置", systemImage: "gearshape") }
        } label: {
            Image(systemName: "ellipsis").frame(width: 44, height: 44)
        }.accessibilityLabel("更多")
    }

    private func create() {
        guard !creating, !busy else { return }
        creating = true
        let isDot = dot
        let engine = model.selectedEngine
        Task {
            defer { creating = false }
            if isDot { _ = await model.newDotSession() }
            else if let id = engine.providerId { _ = await model.newProviderSession(id) }
            else if engine == .hermes { _ = await model.newSession("hermes") }
        }
    }
}

struct DotChat: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            if let err = model.dotError { ErrorBanner(err) { Task { await model.refreshDot() } } }
            ConversationFeed(messages: model.dotMessages, pending: model.dotPendingText,
                             status: model.dotPendingStatus, streaming: model.dotStreaming)
                .id(model.dotSessionId)
            ChatInput(text: $model.dotDraft, streaming: model.dotStreaming) {
                let text = model.dotDraft
                Task {
                    if model.dotStreaming { await model.stopDot() }
                    else { await model.sendDot(text) }
                }
            }.disabled(!model.dotLoaded)
        }
        .task { if !model.dotLoaded && !model.dotRefreshing { await model.refreshDot() } }
    }
}

struct ConversationFeed: View {
    let messages: [ChatMessage]
    let pending: String
    let status: String
    let streaming: Bool
    var attachment: ((AttachmentItem) -> Void)? = nil
    @State private var following = true
    @State private var atEnd = true

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(messages) { message in
                        ChatMessageBubble(message: message, onAttachment: attachment)
                    }
                    if streaming || !pending.isEmpty || !status.isEmpty {
                        StreamingBubble(text: pending, status: status)
                    }
                    Color.clear.frame(height: 2).id("bottom")
                        .onAppear { atEnd = true; following = true }
                        .onDisappear { atEnd = false }
                }
                .padding(.horizontal, 20).padding(.top, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { value in
                if value.translation.height > 10 { following = false }
                else if atEnd { following = true }
            })
            .overlay {
                if messages.isEmpty && !streaming && pending.isEmpty && status.isEmpty {
                    Text("有什么可以帮忙的？").font(.title2.weight(.semibold)).padding(.bottom, 52)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                if !following && !atEnd {
                    Button {
                        following = true
                        withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                    } label: {
                        Image(systemName: "arrow.down").frame(width: 40, height: 40)
                            .background(Circle().fill(Color.chatPaper).shadow(color: .black.opacity(0.15), radius: 4))
                    }.buttonStyle(.plain).accessibilityLabel("回到最新消息").padding(.bottom, 10)
                }
            }
            .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: messages.last?.id) { _ in
                if messages.last?.role == "user" { following = true }
                if following { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: pending) { _ in
                if following { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }
}

struct ChatInput: View {
    @Binding var text: String
    let streaming: Bool
    var hasFiles = false
    var image: (() -> Void)? = nil
    var file: (() -> Void)? = nil
    let submit: () -> Void
    private var ready: Bool {
        streaming || hasFiles || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 9) {
            if let image, let file {
                Menu {
                    Button(action: image) { Label("添加图片", systemImage: "photo") }
                    Button(action: file) { Label("添加文件", systemImage: "paperclip") }
                } label: {
                    Image(systemName: "plus").font(.title3.weight(.medium))
                        .frame(width: 46, height: 46).background(Circle().fill(Color.chatFill))
                }.accessibilityLabel("附件")
            }
            HStack(alignment: .bottom, spacing: 6) {
                TextField("发消息", text: $text, axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...7).padding(.leading, 16).padding(.vertical, 13)
                Button(action: submit) {
                    Image(systemName: streaming ? "stop.fill" : "arrow.up")
                        .font(.body.weight(.bold)).foregroundStyle(Color.chatPaper)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.primary.opacity(ready ? 1 : 0.24)))
                        .frame(width: 46, height: 46)
                }.disabled(!ready).accessibilityLabel(streaming ? "停止生成" : "发送")
            }
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.chatFill))
        }
        .buttonStyle(.plain).padding(.horizontal, 14).padding(.vertical, 8)
    }
}
