import SwiftUI
import Combine
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

private func copyText(_ text: String) {
    #if canImport(UIKit)
    UIPasteboard.general.string = text
    #elseif canImport(AppKit)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #endif
}

struct NexusBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Palette(scheme)
        ZStack {
            p.bg
            LinearGradient(colors: [p.bg, p.bg2], startPoint: .top, endPoint: .bottom)
        }.ignoresSafeArea()
    }
}

extension View {
    func nexusCard(_ p: Palette, radius: CGFloat = 18) -> some View {
        self.padding(14)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(p.card))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(p.border, lineWidth: 1))
    }
}

public struct RootView: View {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    public init() {}
    public var body: some View {
        ZStack {
            NexusBackground()
            Group {
                if model.booting {
                    LaunchView()
                } else if !model.authenticated {
                    LoginView(model: model)
                } else if model.locked {
                    LockView(model: model)
                } else {
                    MainTabs(model: model)
                }
            }
        }
        .task { await model.onAppear() }
        .onOpenURL { url in model.handleDeepLink(url) }
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await model.onForeground() } }
        }
    }
}

struct LaunchView: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Palette(scheme)
        VStack(spacing: 14) {
            Image(systemName: "circle.hexagongrid.fill").font(.system(size: 48)).foregroundStyle(p.accent)
            Text("天枢 Nexus").font(.title2.weight(.bold)).foregroundStyle(p.text)
            ProgressView().tint(p.accent)
            Text("正在连接控制中心…").font(.caption).foregroundStyle(p.muted)
        }
    }
}

struct LoginView: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var password = ""
    @State private var server = ""
    @State private var didLoad = false
    @FocusState private var focused: Bool

    var body: some View {
        let p = Palette(scheme)
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "circle.hexagongrid.fill").font(.system(size: 58)).foregroundStyle(p.accent)
                VStack(spacing: 4) {
                    Text("天枢 Nexus").font(.largeTitle.weight(.bold)).foregroundStyle(p.text)
                    Text("个人 AI 操作中枢 · 仅限本人").font(.footnote).foregroundStyle(p.muted)
                }
                VStack(spacing: 12) {
                    TextField("HTTPS 服务器地址", text: $server)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .onAppear { if !didLoad { server = model.serverURL; didLoad = true } }
                    SecureField("访问口令", text: $password)
                        .textFieldStyle(.roundedBorder)
                        .focused($focused)
                        .onSubmit { submit() }
                    Button {
                        submit()
                    } label: {
                        HStack {
                            if model.loginBusy { ProgressView().controlSize(.small) }
                            Text("进入控制中心").fontWeight(.semibold)
                        }.frame(maxWidth: .infinity).padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(p.accent)
                    .disabled(model.loginBusy || password.isEmpty)
                }
                if let err = model.loginError {
                    Text(err).font(.footnote).foregroundStyle(p.bad).multilineTextAlignment(.center)
                }
                Text("凭据保存在本机 Keychain，服务器密钥不进入客户端。").font(.caption2).foregroundStyle(p.muted)
            }
            .padding(24)
            .nexusCard(p, radius: 24)
            .padding(.horizontal, 20)
        }
        .onAppear { if server.isEmpty { server = model.serverURL } }
    }

    private func submit() {
        guard !model.loginBusy, !password.isEmpty else { return }
        model.serverURL = server
        let pw = password
        Task {
            await model.login(password: pw)
            password = ""
        }
    }
}

struct LockView: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var message: String?
    var body: some View {
        let p = Palette(scheme)
        VStack(spacing: 16) {
            Image(systemName: "lock.shield.fill").font(.system(size: 52)).foregroundStyle(p.accent)
            Text("天枢 Nexus 已锁定").font(.title3.weight(.bold)).foregroundStyle(p.text)
            Text("使用 Face ID / 本机密码解锁").font(.footnote).foregroundStyle(p.muted)
            Button {
                Task {
                    let ok = await model.unlockWithBiometrics()
                    if !ok { message = "验证未通过，请重试" }
                }
            } label: {
                Label("解锁", systemImage: "faceid").padding(.horizontal, 24).padding(.vertical, 10)
            }.buttonStyle(.borderedProminent).tint(p.accent)
            if let message { Text(message).font(.footnote).foregroundStyle(p.bad) }
            Button("退出登录") { Task { await model.logout() } }.font(.footnote).foregroundStyle(p.muted)
        }
        .padding(28)
        .nexusCard(p, radius: 24)
        .padding(.horizontal, 24)
    }
}

struct MainTabs: View {
    @ObservedObject var model: AppModel
    @State private var tab = 0
    @State private var showMessages = false
    @State private var showSettings = false
    var body: some View {
        TabView(selection: $tab) {
            HomeView(model: model, tab: $tab, showMessages: $showMessages, showSettings: $showSettings)
                .tabItem { Label("首页", systemImage: "house.fill") }.tag(0)
            ChatView(model: model)
                .tabItem { Label("对话", systemImage: "bubble.left.and.bubble.right.fill") }.tag(1)
            TasksView(model: model, tab: $tab)
                .tabItem { Label("任务", systemImage: "checklist") }.tag(2)
            DevicesView(model: model)
                .tabItem { Label("设备", systemImage: "desktopcomputer") }.tag(3)
            OpsView(model: model)
                .tabItem { Label("运维", systemImage: "waveform.path.ecg") }.tag(4)
        }
        .tint(Color(hex: "#5eead4"))
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("nexusOpenChat"))) { _ in tab = 1 }
        .sheet(isPresented: $showMessages) {
            MessagesView(model: model, tab: $tab, dismiss: { showMessages = false })
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(model: model, dismiss: { showSettings = false })
        }
    }
}

// MARK: - 首页
struct HomeView: View {
    @ObservedObject var model: AppModel
    @Binding var tab: Int
    @Binding var showMessages: Bool
    @Binding var showSettings: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette(scheme)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    hero(p)
                    stats(p)
                    sectionTitle("智能体", trailing: "实时状态 · 独立适配", p: p)
                    ForEach(model.agents) { a in AgentCard(model: model, agent: a, tab: $tab, p: p) }
                    sectionTitle("正在执行", trailing: "全部任务 →", p: p, action: { tab = 2 })
                    VStack(alignment: .leading, spacing: 0) {
                        let active = model.tasks.active ?? []
                        if active.isEmpty {
                            Text("当前没有运行中的任务").font(.footnote).foregroundStyle(p.muted).padding(.vertical, 8)
                        } else {
                            ForEach(active.prefix(3)) { t in
                                Button { tab = 2 } label: {
                                    HStack(spacing: 8) {
                                        Circle().fill(p.accent).frame(width: 7, height: 7)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(t.title ?? t.id).font(.footnote.weight(.medium)).foregroundStyle(p.text).lineLimit(1)
                                            Text("\(model.agentName(t.agent ?? "")) · \(t.stage ?? t.status ?? "") · \(nexusTimeAgo(t.updated_at))").font(.caption2).foregroundStyle(p.muted).lineLimit(1)
                                        }
                                        Spacer()
                                    }.padding(.vertical, 8)
                                }.buttonStyle(.plain)
                            }
                        }
                    }.nexusCard(p)
                    sectionTitle("设备", trailing: "设备中心 →", p: p, action: { tab = 3 })
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
                        ForEach(model.devices.prefix(6)) { d in
                            Button { tab = 3 } label: {
                                HStack(spacing: 8) {
                                    Circle().fill(d.online == true ? p.ok : p.muted).frame(width: 7, height: 7)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(d.displayName).font(.caption.weight(.semibold)).foregroundStyle(p.text).lineLimit(1)
                                        Text(d.statusText).font(.caption2).foregroundStyle(p.muted)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 14).fill(p.card))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(p.border, lineWidth: 1))
                            }.buttonStyle(.plain)
                        }
                    }
                    if let err = model.chatError { Text(err).font(.caption).foregroundStyle(p.bad) }
                }
                .padding(16)
            }
            .background(NexusBackground())
            .navigationTitle("天枢 Nexus")
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button { showMessages = true } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "bell")
                            if model.unread > 0 {
                                Text("\(model.unread)").font(.system(size: 9)).foregroundStyle(.white)
                                    .padding(.horizontal, 4).padding(.vertical, 1)
                                    .background(Capsule().fill(p.bad)).offset(x: 8, y: -6)
                            }
                        }
                    }
                }
                ToolbarItem(placement: .automatic) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
            }
            .refreshable { await model.refreshAll() }
        }
    }

    private func hero(_ p: Palette) -> some View {
        let h = Calendar.current.component(.hour, from: Date())
        let greet = h < 6 ? "夜深了" : h < 12 ? "上午好" : h < 14 ? "中午好" : h < 18 ? "下午好" : "晚上好"
        let online = model.agents.filter { $0.isOnline }.count
        return VStack(alignment: .leading, spacing: 6) {
            Text("TIANSHU · NEXUS").font(.caption2.weight(.semibold)).tracking(1.6).foregroundStyle(p.muted)
            Text("\(greet)，一切尽在掌控").font(.title.weight(.bold)).foregroundStyle(p.text)
            Text("\(online) 个智能体在线 · \(model.devices.filter { $0.online == true }.count)/\(max(model.devices.count, 1)) 台设备在线").font(.footnote).foregroundStyle(p.muted)
        }.padding(.top, 4)
    }

    private func stats(_ p: Palette) -> some View {
        HStack(spacing: 9) {
            statCard("\(model.tasks.active?.count ?? 0)", "正在执行", p)
            statCard("\(model.agents.filter { $0.isOnline }.count)/\(model.agents.count)", "智能体在线", p)
            statCard("\(model.unread)", "未读消息", p, warn: model.unread > 0)
        }
    }

    private func statCard(_ value: String, _ label: String, _ p: Palette, warn: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(warn ? p.warn : p.text)
            Text(label).font(.caption2).foregroundStyle(p.muted).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading).nexusCard(p, radius: 16)
    }

    private func sectionTitle(_ title: String, trailing: String, p: Palette, action: (() -> Void)? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.headline).foregroundStyle(p.text)
            Spacer()
            if let action {
                Button(trailing) { action() }.font(.caption).foregroundStyle(p.accent)
            } else {
                Text(trailing).font(.caption2).foregroundStyle(p.muted)
            }
        }.padding(.top, 6)
    }
}

struct AgentCard: View {
    @ObservedObject var model: AppModel
    let agent: Agent
    @Binding var tab: Int
    let p: Palette
    var body: some View {
        let c = p.agentColor(agent.id)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(String(agent.displayName.prefix(1))).font(.headline.weight(.bold)).foregroundStyle(c)
                    .frame(width: 42, height: 42).background(RoundedRectangle(cornerRadius: 13).fill(c.opacity(0.14)))
                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(c.opacity(0.35), lineWidth: 1))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(agent.displayName).font(.headline).foregroundStyle(p.text)
                        Text(agent.displayRole).font(.caption2).foregroundStyle(p.muted)
                    }
                    HStack(spacing: 4) {
                        Circle().fill(agent.isOnline ? p.ok : (agent.status == "offline" ? p.bad : p.muted)).frame(width: 6, height: 6)
                        Text("\(agent.statusText)\(agent.latency_ms.map { " · \($0) ms" } ?? "")\(agent.running_count.map { $0 > 0 ? " · 运行中 \($0)" : "" } ?? "")").font(.caption).foregroundStyle(p.muted)
                    }
                }
                Spacer()
                if let v = agent.version { Text("v\(v)").font(.caption2).foregroundStyle(p.muted) }
            }
            if let cur = agent.current, !cur.isEmpty {
                Text("当前任务：\(cur)").font(.footnote).foregroundStyle(p.text).lineLimit(2)
            } else if let d = agent.detail {
                Text(d).font(.footnote).foregroundStyle(p.muted).lineLimit(3)
            }
            if let caps = agent.capabilities, !caps.isEmpty {
                Text(caps.prefix(6).joined(separator: " · ")).font(.caption2).foregroundStyle(p.muted).lineLimit(2)
            }
            HStack(spacing: 8) {
                if agent.can_chat == true {
                    Button("进入对话") { model.setCurrentAgent(agent.id); tab = 1 }
                        .buttonStyle(.borderedProminent).tint(c).font(.footnote.weight(.semibold))
                    Button("看任务") { tab = 2 }.buttonStyle(.bordered).font(.footnote)
                } else if agent.id == "ops" {
                    Button("查看运维") { tab = 4 }.buttonStyle(.bordered).font(.footnote)
                } else {
                    Button("查看接入状态") { tab = 4 }.buttonStyle(.bordered).font(.footnote)
                }
            }
        }.nexusCard(p)
    }
}

// MARK: - 对话
struct ChatView: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var showSessions = false
    @State private var sessionSearch = ""
    @State private var pickerImages: [Data] = []
    @State private var pickerFiles: [PendingAttachment] = []
    @State private var showPicker = false
    @State private var pickerError: String?
    @State private var selectedAttachment: SelectedAttachment?
    @State private var showRename = false
    @State private var renameSid = ""
    @State private var renameText = ""

    private var agent: String { model.currentAgent }
    private var p: Palette { Palette(scheme) }
    private var chatAgents: [String] {
        let ids = model.agents.filter { $0.can_chat == true }.map { $0.id }
        return ids.isEmpty ? ["hermes", "dsh"] : ids
    }
    private var draft: Binding<String> {
        Binding(get: { model.draft(for: agent) }, set: { model.setDraft($0, for: agent) })
    }
    private var currentSession: SessionItem? {
        (model.chatSessions[agent] ?? []).first { $0.id == model.currentSessionId[agent] }
    }
    private var importTypes: [UTType] {
        var types: [UTType] = [.image, .plainText, .json, .commaSeparatedText, .pdf]
        if let md = UTType(filenameExtension: "md") { types.append(md) }
        return types
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                agentBar
                HStack {
                    Text(currentSession.map { model.sessionTitle(agent, $0) } ?? "\(model.agentName(agent)) · 新会话").font(.caption).foregroundStyle(p.muted).lineLimit(1)
                    Spacer()
                    Button("会话") { showSessions = true }.font(.caption)
                    Button("＋") { Task { _ = await model.newSession(agent) } }.font(.footnote.weight(.semibold))
                }.padding(.horizontal, 16).padding(.bottom, 8)
                Divider().opacity(0.4)
                messagesView
                composer
            }
            .background(NexusBackground())
            .navigationTitle("对话")
            .sheet(isPresented: $showSessions) { sessionsSheet }
            .sheet(item: $selectedAttachment) { sel in
                AttachmentPreviewSheet(model: model, selection: sel)
            }
            .fileImporter(isPresented: $showPicker, allowedContentTypes: importTypes) { result in
                switch result {
                case .success(let url):
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let ext = url.pathExtension.lowercased()
                    let imageExts = ["png", "jpg", "jpeg", "webp", "gif"]
                    guard let data = try? Data(contentsOf: url) else { pickerError = "文件读取失败"; return }
                    if imageExts.contains(ext) {
                        if data.count <= 8_000_000 { pickerImages.append(data); pickerError = nil }
                        else { pickerError = "图片不能超过 8MB" }
                    } else {
                        if data.count <= 10_000_000 {
                            pickerFiles.append(PendingAttachment(name: url.lastPathComponent, mimeType: nexusMimeType(forFileName: url.lastPathComponent), data: data))
                            pickerError = nil
                        } else { pickerError = "单个附件不能超过 10MB" }
                    }
                case .failure(let err):
                    pickerError = err.localizedDescription
                }
            }
        }
    }

    private var agentBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(chatAgents, id: \.self) { id in
                    Button {
                        model.setCurrentAgent(id)
                    } label: {
                        Text(model.agentName(id)).font(.footnote.weight(.medium))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .foregroundStyle(agent == id ? p.text : p.muted)
                            .background(RoundedRectangle(cornerRadius: 11).fill(agent == id ? p.agentColor(id).opacity(0.16) : p.card))
                            .overlay(RoundedRectangle(cornerRadius: 11).stroke(agent == id ? p.agentColor(id).opacity(0.5) : p.border, lineWidth: 1))
                    }.buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 14).padding(.top, 8)
        }
    }

    private var messagesView: some View {
        let msgs = model.messages[agent] ?? []
        let streaming = model.streaming[agent] == true
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if msgs.isEmpty && !streaming {
                        VStack(spacing: 6) {
                            Image(systemName: "circle.hexagongrid").font(.system(size: 30)).foregroundStyle(p.muted)
                            Text(model.currentSessionId[agent] == nil ? "还没有对话，输入消息会自动开启新会话。" : "这段会话还没有消息，直接输入开始对话。").font(.footnote).foregroundStyle(p.muted).multilineTextAlignment(.center)
                            Text("由 \(model.agentName(agent)) 真实接入，任务在服务端持续执行。").font(.caption2).foregroundStyle(p.muted)
                        }.frame(maxWidth: .infinity).padding(.vertical, 40)
                    }
                    ForEach(msgs) { msg in
                        MessageRowView(msg: msg, agentName: model.agentName(agent), p: p, onAttachment: { item in
                            let a = item.agent ?? agent
                            let sid = item.session_id ?? model.currentSessionId[agent] ?? ""
                            selectedAttachment = SelectedAttachment(item: item, agent: a, sid: sid)
                        })
                    }
                    if streaming {
                        VStack(alignment: .leading, spacing: 6) {
                            if let text = model.pendingText[agent], !text.isEmpty {
                                MarkdownText(text: text, p: p)
                            }
                            if let status = model.pendingStatus[agent], !status.isEmpty {
                                HStack(spacing: 5) {
                                    ProgressView().controlSize(.small)
                                    Text(status).font(.caption).foregroundStyle(p.muted)
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }.padding(.horizontal, 14).padding(.vertical, 12)
            }
            .onChange(of: msgs.count) { _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
            .onChange(of: model.pendingText[agent] ?? "") { _ in proxy.scrollTo("bottom", anchor: .bottom) }
        }
    }

    private var composer: some View {
        VStack(spacing: 6) {
            if !pickerImages.isEmpty || !pickerFiles.isEmpty {
                HStack(spacing: 6) {
                    Label("已选 \(pickerImages.count) 张图片 · \(pickerFiles.count) 个文件", systemImage: "paperclip").font(.caption).foregroundStyle(p.muted)
                    Button("清除") { pickerImages = []; pickerFiles = [] }.font(.caption)
                    Spacer()
                }.padding(.horizontal, 16)
                if !pickerFiles.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(pickerFiles) { f in
                                HStack(spacing: 4) {
                                    Text(f.name).font(.caption2).lineLimit(1)
                                    Button { pickerFiles.removeAll { $0.id == f.id } } label: { Image(systemName: "xmark.circle.fill").font(.caption2) }.buttonStyle(.plain)
                                }.padding(.horizontal, 8).padding(.vertical, 4).background(RoundedRectangle(cornerRadius: 8).fill(p.card))
                            }
                        }.padding(.horizontal, 16)
                    }
                }
            }
            if let err = pickerError { Text(err).font(.caption).foregroundStyle(p.bad).padding(.horizontal, 16) }
            HStack(alignment: .bottom, spacing: 6) {
                Button { showPicker = true } label: { Image(systemName: "photo").font(.body) }
                    .buttonStyle(.plain).foregroundStyle(p.muted).padding(.bottom, 8)
                TextField("给 \(model.agentName(agent)) 发消息…", text: draft, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 16).fill(p.card))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(p.border, lineWidth: 1))
                Button {
                    if model.streaming[agent] == true {
                        Task { await model.stop(agent) }
                    } else {
                        let text = model.draft(for: agent)
                        let imgs = pickerImages
                        let files = pickerFiles
                        Task {
                            await model.send(agent, text: text, images: imgs, files: files)
                            pickerImages = []
                            pickerFiles = []
                        }
                    }
                } label: {
                    Image(systemName: model.streaming[agent] == true ? "stop.fill" : "arrow.up").font(.footnote.weight(.bold)).foregroundStyle(p.bg)
                        .frame(width: 36, height: 36).background(Circle().fill(model.streaming[agent] == true ? p.bad : p.accent))
                }.buttonStyle(.plain)
            }.padding(.horizontal, 12).padding(.vertical, 8)
        }
        .background(.ultraThinMaterial)
    }

    private var sessionsSheet: some View {
        let list = model.visibleSessions(agent, search: sessionSearch)
        return NavigationStack {
            VStack(spacing: 8) {
                TextField("搜索会话标题…", text: $sessionSearch).textFieldStyle(.roundedBorder).padding(.horizontal, 14)
                HStack(spacing: 10) {
                    Picker("排序", selection: Binding(get: { model.sessionSort }, set: { model.sessionSort = $0 })) {
                        Text("最近活动").tag("updated")
                        Text("创建时间").tag("created")
                        Text("标题").tag("title")
                    }.pickerStyle(.menu).font(.caption)
                    Spacer()
                    Toggle("显示归档", isOn: Binding(get: { model.showArchivedSessions }, set: { model.showArchivedSessions = $0 }))
                        .font(.caption).labelsHidden()
                    Text("显示归档").font(.caption).foregroundStyle(p.muted)
                }.padding(.horizontal, 14)
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(list) { s in
                            let archived = model.sessionArchived(agent, s)
                            HStack(spacing: 4) {
                                Button {
                                    Task { await model.selectSession(agent, s.id); showSessions = false }
                                } label: {
                                    HStack(spacing: 8) {
                                        Circle().fill(s.live == true ? p.warn : (archived ? p.muted.opacity(0.35) : p.muted.opacity(0.5))).frame(width: 6, height: 6)
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 4) {
                                                Text(model.sessionTitle(agent, s)).font(.footnote.weight(.medium)).foregroundStyle(p.text).lineLimit(1)
                                                if archived { Text("已归档").font(.caption2).foregroundStyle(p.muted).padding(.horizontal, 4).overlay(RoundedRectangle(cornerRadius: 4).stroke(p.border, lineWidth: 1)) }
                                            }
                                            Text("\(s.live == true ? "运行中 · " : "")\(nexusTimeAgo(s.updated_at))").font(.caption2).foregroundStyle(p.muted)
                                        }
                                        Spacer()
                                    }
                                }.buttonStyle(.plain)
                                Menu {
                                    Button("重命名") {
                                        renameSid = s.id
                                        renameText = model.sessionTitle(agent, s)
                                        showRename = true
                                    }
                                    if archived {
                                        Button("取消归档") { Task { await model.unarchiveSession(agent, s.id) } }
                                    } else {
                                        Button("归档") { Task { await model.archiveSession(agent, s.id) } }
                                    }
                                } label: {
                                    Image(systemName: "ellipsis").font(.caption).foregroundStyle(p.muted).frame(width: 30, height: 30)
                                }
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 12).fill(p.card))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(s.id == model.currentSessionId[agent] ? p.accent.opacity(0.5) : p.border, lineWidth: 1))
                            .opacity(archived ? 0.72 : 1)
                        }
                    }.padding(.horizontal, 14)
                }
            }
            .background(NexusBackground())
            .navigationTitle("会话历史")
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button("＋ 新建") { Task { _ = await model.newSession(agent); pickerImages = []; pickerFiles = []; showSessions = false } }
                }
            }
            .alert("重命名会话", isPresented: $showRename) {
                TextField("会话标题", text: $renameText)
                Button("取消", role: .cancel) {}
                Button("保存") {
                    let t = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty && t.count <= 80 {
                        let sid = renameSid
                        Task { await model.renameSession(agent, sid, title: t) }
                    }
                }
            } message: {
                Text("仅覆盖本地显示，不修改上游会话")
            }
        }
    }
}

struct MessageRowView: View {
    let msg: ChatMessage
    let agentName: String
    let p: Palette
    var onAttachment: ((AttachmentItem) -> Void)?
    var body: some View {
        if msg.role == "user" {
            HStack {
                Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(msg.text).font(.body).foregroundStyle(p.text)
                        .padding(.horizontal, 13).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 17).fill(p.accent.opacity(0.16)))
                        .overlay(RoundedRectangle(cornerRadius: 17).stroke(p.accent.opacity(0.28), lineWidth: 1))
                    if !msg.attachments.isEmpty {
                        ForEach(msg.attachments) { a in
                            Button { onAttachment?(a) } label: {
                                Label(a.name ?? "附件", systemImage: "paperclip")
                                    .font(.caption2).foregroundStyle(p.accent).lineLimit(1)
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(p.card))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 5) {
                MarkdownText(text: msg.text, p: p)
                HStack(spacing: 10) {
                    Text(nexusClock(msg.ts)).font(.caption2).foregroundStyle(p.muted)
                    if msg.interrupted { Text("已中断").font(.caption2).foregroundStyle(p.warn) }
                    Button("复制") { copyText(msg.text) }.font(.caption2).foregroundStyle(p.muted).buttonStyle(.plain)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 2)
        }
    }
}

// MARK: - v0.3.1 附件 / 交付物预览
struct SelectedAttachment: Identifiable {
    let item: AttachmentItem
    let agent: String
    let sid: String
    var id: String { "\(agent):\(sid):\(item.id)" }
}

private func nexusImageFromData(_ data: Data) -> Image? {
    #if canImport(UIKit)
    if let ui = UIImage(data: data) { return Image(uiImage: ui) }
    #elseif canImport(AppKit)
    if let ns = NSImage(data: data) { return Image(nsImage: ns) }
    #endif
    return nil
}

struct AttachmentPreviewSheet: View {
    @ObservedObject var model: AppModel
    let selection: SelectedAttachment
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var preview: AttachmentPreview?
    @State private var imageData: Data?
    @State private var error: String?
    @State private var loading = true
    @State private var deleting = false
    private var p: Palette { Palette(scheme) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if loading {
                        HStack(spacing: 8) { ProgressView(); Text("正在加载附件…").font(.footnote).foregroundStyle(p.muted) }.padding(.top, 24)
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(p.bad) }
                    if let pv = preview {
                        Text("\(pv.media_type ?? "") · \(fmtSize(pv.size))").font(.caption2).foregroundStyle(p.muted)
                        previewBody(pv)
                        if pv.truncated == true { Text("内容较大，仅预览前 256KB").font(.caption2).foregroundStyle(p.muted) }
                        HStack(spacing: 10) {
                            Button("复制文本") { copyText(pv.text ?? "") }.font(.caption)
                            Button("删除附件") { deleting = true }.font(.caption).foregroundStyle(p.bad)
                            Spacer()
                        }.padding(.top, 6)
                    }
                }.padding(16)
            }
            .background(NexusBackground())
            .navigationTitle(preview?.name ?? selection.item.name ?? "附件预览")
            .toolbar { ToolbarItem(placement: .automatic) { Button("关闭") { dismiss() } } }
            .task { await load() }
            .alert("删除这个附件？", isPresented: $deleting) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    Task {
                        let err = await model.deleteAttachment(agent: selection.agent, sid: selection.sid, id: selection.item.id)
                        if let err { self.error = err } else { dismiss() }
                    }
                }
            } message: { Text("删除后不可恢复") }
        }
    }

    @ViewBuilder
    private func previewBody(_ pv: AttachmentPreview) -> some View {
        switch pv.kind {
        case "image":
            if let data = imageData, let img = nexusImageFromData(data) {
                img.resizable().scaledToFit().frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                Text("图片预览加载失败").font(.footnote).foregroundStyle(p.muted)
            }
        case "markdown":
            MarkdownText(text: pv.text ?? "", p: p)
        case "json":
            let pretty = prettyJSON(pv.text ?? "")
            ScrollView(.horizontal, showsIndicators: false) {
                Text(pretty).font(.system(.caption, design: .monospaced)).foregroundStyle(p.text).textSelection(.enabled).padding(10)
            }.background(Color.black.opacity(0.2)).clipShape(RoundedRectangle(cornerRadius: 12))
        case "text":
            ScrollView(.horizontal, showsIndicators: false) {
                Text(pv.text ?? "").font(.system(.caption, design: .monospaced)).foregroundStyle(p.text).textSelection(.enabled).padding(10)
            }.background(Color.black.opacity(0.2)).clipShape(RoundedRectangle(cornerRadius: 12))
        default:
            Text(pv.note ?? "此类型不支持在线预览，请下载查看").font(.footnote).foregroundStyle(p.muted)
        }
    }

    private func load() async {
        defer { loading = false }
        do {
            let pv = try await model.attachmentPreview(agent: selection.agent, sid: selection.sid, id: selection.item.id)
            preview = pv
            if pv.kind == "image" {
                imageData = try? await model.attachmentData(agent: selection.agent, sid: selection.sid, id: selection.item.id, inline: true)
            }
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

struct SelectedDeliverable: Identifiable {
    let id = UUID()
    let name: String
    let type: String
    let text: String
}

struct DeliverablePreviewSheet: View {
    let selection: SelectedDeliverable
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    private var p: Palette { Palette(scheme) }
    private var lowerName: String { selection.name.lowercased() }
    private var lowerType: String { selection.type.lowercased() }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("类型：\(selection.type.isEmpty ? "markdown" : selection.type) · 安全渲染（HTML 已转义）").font(.caption2).foregroundStyle(p.muted)
                    if lowerType == "json" || lowerName.hasSuffix(".json") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(prettyJSON(selection.text)).font(.system(.caption, design: .monospaced)).foregroundStyle(p.text).textSelection(.enabled).padding(10)
                        }.background(Color.black.opacity(0.2)).clipShape(RoundedRectangle(cornerRadius: 12))
                    } else if lowerType == "text" || lowerName.hasSuffix(".txt") || lowerName.hasSuffix(".log") || lowerName.hasSuffix(".csv") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(selection.text).font(.system(.caption, design: .monospaced)).foregroundStyle(p.text).textSelection(.enabled).padding(10)
                        }.background(Color.black.opacity(0.2)).clipShape(RoundedRectangle(cornerRadius: 12))
                    } else if lowerType == "image" || lowerName.hasSuffix(".png") || lowerName.hasSuffix(".jpg") || lowerName.hasSuffix(".jpeg") || lowerName.hasSuffix(".webp") || lowerName.hasSuffix(".gif") {
                        if let url = URL(string: selection.text.trimmingCharacters(in: .whitespacesAndNewlines)), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                            AsyncImage(url: url) { phase in
                                switch phase {
                                case .success(let image): image.resizable().scaledToFit().frame(maxWidth: .infinity)
                                default: Text("图片加载中或不可用").font(.footnote).foregroundStyle(p.muted)
                                }
                            }
                        } else {
                            Text("该图片交付物暂无可用 URL，请在附件中查看").font(.footnote).foregroundStyle(p.muted)
                        }
                    } else {
                        MarkdownText(text: selection.text, p: p)
                    }
                    Button("复制文本") { copyText(selection.text) }.font(.caption)
                }.padding(16)
            }
            .background(NexusBackground())
            .navigationTitle(selection.name.isEmpty ? "交付物预览" : selection.name)
            .toolbar { ToolbarItem(placement: .automatic) { Button("关闭") { dismiss() } } }
        }
    }
}

private func prettyJSON(_ text: String) -> String {
    guard let data = text.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data),
          let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
          let out = String(data: pretty, encoding: .utf8) else { return text }
    return out
}

private func fmtSize(_ n: Int?) -> String {
    guard let n else { return "—" }
    if n < 1024 { return "\(n) B" }
    if n < 1024 * 1024 { return String(format: "%.1f KB", Double(n) / 1024.0) }
    return String(format: "%.1f MB", Double(n) / 1024.0 / 1024.0)
}

struct MarkdownText: View {
    let text: String
    let p: Palette
    var body: some View {
        let blocks = parseMarkdownBlocks(text)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .prose(let s):
                    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        let attr = (try? AttributedString(markdown: trimmed)) ?? AttributedString(trimmed)
                        Text(attr).font(.body).foregroundStyle(p.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                case .code(let lang, let code):
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(lang.isEmpty ? "代码" : lang).font(.caption2).foregroundStyle(.secondary)
                            Spacer()
                            Button("复制") { copyText(code) }.font(.caption2).foregroundStyle(.secondary).buttonStyle(.plain)
                        }.padding(.horizontal, 10).padding(.vertical, 5).background(Color.white.opacity(0.05))
                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(code).font(.system(.caption, design: .monospaced)).foregroundStyle(Color(hex: "#dbe4ff"))
                                .textSelection(.enabled).padding(10)
                        }
                    }
                    .background(Color(hex: "#080c17"))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(p.border, lineWidth: 1))
                }
            }
        }
    }
}

// MARK: - 任务 / 工程
struct SelectedTask: Identifiable {
    let id = UUID()
    let agent: String
    let taskId: String
    let kind: String
}
struct SelectedProject: Identifiable { let id: String }

struct TasksView: View {
    @ObservedObject var model: AppModel
    @Binding var tab: Int
    @Environment(\.colorScheme) private var scheme
    @State private var mode = 0
    @State private var filter = "all"
    @State private var selectedTask: SelectedTask?
    @State private var selectedProject: SelectedProject?
    @State private var stopTarget: TaskItem?
    @State private var taskMessage: String?

    private var p: Palette { Palette(scheme) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("", selection: $mode) {
                        Text("任务").tag(0); Text("工程").tag(1)
                    }.pickerStyle(.segmented)
                    if mode == 0 { taskContent } else { projectContent }
                    if let m = taskMessage { Text(m).font(.caption).foregroundStyle(p.bad) }
                }.padding(16)
            }
            .background(NexusBackground())
            .navigationTitle(mode == 0 ? "全局任务" : "工程中心")
            .refreshable { await model.refreshTasks(); await model.refreshProjects() }
            .sheet(item: $selectedTask) { sel in
                TaskDetailSheet(model: model, selection: sel, p: p) { agent, sid in
                    tab = 1
                    Task { model.setCurrentAgent(agent); await model.selectSession(agent, sid) }
                    selectedTask = nil
                }
            }
            .sheet(item: $selectedProject) { sel in
                ProjectDetailSheet(model: model, projectId: sel.id, p: p) { agent, sid in
                    tab = 1
                    Task { model.setCurrentAgent(agent); await model.selectSession(agent, sid) }
                    selectedProject = nil
                }
            }
            .alert("确认停止任务？", isPresented: Binding(get: { stopTarget != nil }, set: { if !$0 { stopTarget = nil } })) {
                Button("取消", role: .cancel) { stopTarget = nil }
                Button("停止", role: .destructive) {
                    if let t = stopTarget, let a = t.agent {
                        Task {
                            let err = await model.stopTask(agent: a, id: t.id)
                            taskMessage = err
                            stopTarget = nil
                        }
                    }
                }
            } message: { Text(stopTarget?.title ?? "") }
        }
    }

    private var taskContent: some View {
        let active = (model.tasks.active ?? []).filter { filter == "all" || $0.agent == filter }
        let scheduled = (model.tasks.scheduled ?? []).filter { filter == "all" || $0.agent == filter }
        let history = (model.tasks.history ?? []).filter { filter == "all" || $0.agent == filter }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                ForEach(["all", "hermes", "dsh"], id: \.self) { k in
                    Button(k == "all" ? "全部" : model.agentName(k)) { filter = k }
                        .font(.caption.weight(.medium)).padding(.horizontal, 10).padding(.vertical, 6)
                        .foregroundStyle(filter == k ? p.text : p.muted)
                        .background(RoundedRectangle(cornerRadius: 9).fill(filter == k ? p.accent.opacity(0.16) : p.card))
                        .buttonStyle(.plain)
                }
                Spacer()
                Button("刷新") { Task { await model.refreshTasks() } }.font(.caption).foregroundStyle(p.accent)
            }
            let errs = (model.tasks.errors ?? [:]).filter { !$0.value.isEmpty }
            if !errs.isEmpty {
                Text("部分上游不可达：" + errs.map { "\($0.key): \($0.value)" }.joined(separator: "；")).font(.caption).foregroundStyle(p.bad)
            }
            sectionHeader("正在执行", count: active.count)
            if active.isEmpty {
                Text("当前没有运行中的任务。任务在服务器端独立继续，客户端退出不受影响。").font(.footnote).foregroundStyle(p.muted).nexusCard(p)
            } else {
                ForEach(active) { t in activeCard(t) }
            }
            sectionHeader("定时任务", count: scheduled.count)
            VStack(alignment: .leading, spacing: 0) {
                if scheduled.isEmpty { Text("没有可展示的定时任务").font(.footnote).foregroundStyle(p.muted) }
                ForEach(scheduled.prefix(20)) { j in
                    HStack(spacing: 8) {
                        Text(model.agentName(j.agent ?? "")).font(.caption2.weight(.bold)).foregroundStyle(p.agentColor(j.agent ?? ""))
                            .padding(.horizontal, 5).padding(.vertical, 2).background(p.agentColor(j.agent ?? "").opacity(0.12)).clipShape(RoundedRectangle(cornerRadius: 5))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(j.title ?? j.id).font(.footnote).foregroundStyle(p.text).lineLimit(1)
                            Text(j.schedule ?? "—").font(.caption2).foregroundStyle(p.muted).lineLimit(1)
                        }
                        Spacer()
                        Text(j.running == true ? "执行中" : (j.last_status ?? (j.enabled == true ? "已启用" : "已暂停"))).font(.caption2).foregroundStyle(p.muted)
                    }.padding(.vertical, 7)
                }
            }.nexusCard(p)
            sectionHeader("最近任务", count: history.count)
            VStack(alignment: .leading, spacing: 0) {
                if history.isEmpty { Text("暂无历史任务").font(.footnote).foregroundStyle(p.muted) }
                ForEach(history.prefix(12)) { h in
                    HStack(spacing: 8) {
                        Text(model.agentName(h.agent ?? "")).font(.caption2.weight(.bold)).foregroundStyle(p.agentColor(h.agent ?? ""))
                        Text(h.title ?? h.id).font(.footnote).foregroundStyle(p.text).lineLimit(1)
                        Spacer()
                        Button("打开") { selectedTask = SelectedTask(agent: h.agent ?? "", taskId: h.id, kind: "session") }.font(.caption).foregroundStyle(p.accent).buttonStyle(.plain)
                    }.padding(.vertical, 7)
                }
            }.nexusCard(p)
        }
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.headline).foregroundStyle(p.text)
            Text("\(count)").font(.caption).foregroundStyle(p.muted)
            Spacer()
        }.padding(.top, 4)
    }

    private func activeCard(_ t: TaskItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(model.agentName(t.agent ?? "")).font(.caption2.weight(.bold)).foregroundStyle(p.agentColor(t.agent ?? ""))
                    .padding(.horizontal, 6).padding(.vertical, 2).background(p.agentColor(t.agent ?? "").opacity(0.13)).clipShape(RoundedRectangle(cornerRadius: 5))
                Text(t.stage ?? "执行中").font(.caption2).foregroundStyle(p.accent)
                Spacer()
                Text(t.kind == "job" ? "定时任务" : "会话").font(.caption2).foregroundStyle(p.muted)
            }
            Text(t.title ?? t.id).font(.subheadline.weight(.semibold)).foregroundStyle(p.text)
            if let d = t.detail { Text(d).font(.caption).foregroundStyle(p.muted).lineLimit(2) }
            HStack {
                Text("更新于 \(nexusTimeAgo(t.updated_at))").font(.caption2).foregroundStyle(p.muted)
                Spacer()
                Button("详情") { selectedTask = SelectedTask(agent: t.agent ?? "", taskId: t.id, kind: t.kind == "job" ? "job" : "session") }
                    .buttonStyle(.bordered).font(.caption)
                if t.can_stop == true {
                    Button("停止") { stopTarget = t }.buttonStyle(.bordered).font(.caption).tint(p.bad)
                }
            }
        }.nexusCard(p)
    }

    private var projectContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("只读接入现有项目索引、PROJECT.md 与 Git 提交").font(.caption).foregroundStyle(p.muted)
                Spacer()
                Button("刷新") { Task { await model.refreshProjects() } }.font(.caption).foregroundStyle(p.accent)
            }
            if model.projects.isEmpty {
                Text("暂无工程档案").font(.footnote).foregroundStyle(p.muted).nexusCard(p)
            }
            ForEach(model.projects) { proj in
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Text(proj.id).font(.caption2.weight(.bold)).foregroundStyle(p.accent2).padding(.horizontal, 6).padding(.vertical, 2).background(p.accent2.opacity(0.13)).clipShape(RoundedRectangle(cornerRadius: 5))
                        Text(proj.status ?? "").font(.caption2).foregroundStyle(p.muted).lineLimit(1)
                        Spacer()
                        Text(proj.priority ?? "").font(.caption2).foregroundStyle(p.muted)
                    }
                    Text(proj.displayTitle).font(.subheadline.weight(.semibold)).foregroundStyle(p.text)
                    if let lc = proj.last_commit {
                        Text("最后提交 \(lc.hash ?? "") · \(nexusTimeAgo(Int((lc.at ?? "").prefix(0)) ?? 0)) \(lc.subject ?? "")").font(.caption).foregroundStyle(p.muted).lineLimit(1)
                    } else {
                        Text("暂无 Git 提交记录").font(.caption).foregroundStyle(p.muted)
                    }
                    HStack {
                        Text("更新 \(proj.updated ?? "—")").font(.caption2).foregroundStyle(p.muted)
                        Spacer()
                        Button("项目详情") { selectedProject = SelectedProject(id: proj.id) }.buttonStyle(.bordered).font(.caption)
                    }
                }.nexusCard(p)
            }
        }
    }
}

struct TaskDetailSheet: View {
    @ObservedObject var model: AppModel
    let selection: SelectedTask
    let p: Palette
    let onOpenSession: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var detail: TaskDetail?
    @State private var error: String?
    @State private var selectedDeliverable: SelectedDeliverable?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let error { Text(error).font(.footnote).foregroundStyle(p.bad) }
                    if let d = detail {
                        if d.kind == "job", let job = d.job {
                            kv("调度", job["schedule"]?.displayText ?? "—")
                            kv("状态", job["enabled"]?.boolValue == true ? "已启用" : "已暂停")
                            kv("上次状态", job["last_status"]?.displayText ?? "无记录")
                            kv("上次错误", job["last_error"]?.displayText ?? "无")
                        }
                        if let pr = d.taskProtocol {
                            protocolView(pr)
                        }
                        if let d = d.session {
                            Button("在对话中打开") { onOpenSession(selection.agent, d.id); dismiss() }
                                .buttonStyle(.borderedProminent).tint(p.accent)
                        }
                        if let tl = d.timeline, !tl.isEmpty {
                            Text("事件时间线（\(tl.count) 条）").font(.headline).foregroundStyle(p.text)
                            ForEach(Array(tl.enumerated()), id: \.offset) { _, item in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.label ?? item.type ?? "").font(.caption.weight(.semibold)).foregroundStyle(p.text)
                                    if let txt = item.text, !txt.isEmpty { Text(txt).font(.caption).foregroundStyle(p.muted).lineLimit(5) }
                                    Text("\(nexusClock(item.ts))\(item.seq.map { " · #\($0)" } ?? "")").font(.caption2).foregroundStyle(p.muted)
                                }.padding(.vertical, 5)
                            }.nexusCard(p)
                        }
                    } else if error == nil {
                        ProgressView().padding(.top, 30)
                    }
                }.padding(16)
            }
            .background(NexusBackground())
            .navigationTitle(detail?.title ?? "任务详情")
            .toolbar { ToolbarItem(placement: .automatic) { Button("关闭") { dismiss() } } }
            .task {
                do { detail = try await model.taskDetail(agent: selection.agent, id: selection.taskId, kind: selection.kind) }
                catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
            }
            .sheet(item: $selectedDeliverable) { sel in
                DeliverablePreviewSheet(selection: sel)
            }
        }
    }

    private func kv(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(k).font(.caption).foregroundStyle(p.muted)
            Spacer()
            Text(v).font(.caption).foregroundStyle(p.text).multilineTextAlignment(.trailing)
        }
    }

    @ViewBuilder
    private func protocolView(_ pr: TaskProtocol) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            kv("任务目标", pr.goal ?? "—")
            kv("当前阶段", pr.stage ?? "—")
            kv("已运行时间", pr.elapsed_sec.map { "\($0 / 60) 分 \($0 % 60) 秒" } ?? "—")
            if let tok = pr.tokens {
                let input = tok["inputTokens"]?.doubleValue ?? tok["input"]?.doubleValue
                let output = tok["outputTokens"]?.doubleValue ?? tok["output"]?.doubleValue
                let total = tok["total"]?.doubleValue
                let text: String = (input != nil || output != nil) ? "输入 \(nexusTokens(input)) · 输出 \(nexusTokens(output)) · 缓存读 \(nexusTokens(tok["cacheReadTokens"]?.doubleValue))" : (total.map { "合计约 \(nexusTokens($0)) tokens · \(tok["messages"]?.displayText ?? "—") 条消息" } ?? "暂无统计")
                kv("Token 统计", text)
            }
            kv("费用", pr.cost?.stringValue ?? "未获取（不估算）")
            let tools = (pr.current_tools ?? []).map { $0["name"]?.stringValue ?? $0.displayText }.filter { !$0.isEmpty }
            kv("当前工具", tools.isEmpty ? "无" : tools.joined(separator: "、"))
            let blockers = (pr.blockers ?? []).map { $0["label"]?.stringValue ?? $0.displayText }.filter { !$0.isEmpty }
            kv("当前阻塞", blockers.isEmpty ? "无" : blockers.joined(separator: "；"))
            if let done = pr.completed, !done.isEmpty {
                Text("已完成事项（\(done.count)）").font(.subheadline.weight(.semibold)).foregroundStyle(p.text).padding(.top, 4)
                ForEach(Array(done.prefix(12).enumerated()), id: \.offset) { _, item in
                    Text("✓ \(item["label"]?.stringValue ?? item.displayText)").font(.caption).foregroundStyle(p.muted)
                }
            }
            if let subs = pr.subtasks, !subs.isEmpty {
                Text("子任务 / 并行成员（\(subs.count)）").font(.subheadline.weight(.semibold)).foregroundStyle(p.text).padding(.top, 4)
                ForEach(Array(subs.prefix(8).enumerated()), id: \.offset) { _, item in
                    Text("· \(item["title"]?.stringValue ?? item["name"]?.stringValue ?? item["id"]?.stringValue ?? "子任务")  \(item["status"]?.stringValue ?? "")").font(.caption).foregroundStyle(p.muted)
                }
            }
            if let ds = pr.deliverables, !ds.isEmpty {
                Text("最终交付物（\(ds.count) 项 · 点击预览）").font(.subheadline.weight(.semibold)).foregroundStyle(p.text).padding(.top, 4)
                ForEach(Array(ds.enumerated()), id: \.offset) { idx, item in
                    HStack(spacing: 8) {
                        Text(item.name ?? "交付物 \(idx + 1)").font(.caption).foregroundStyle(p.text).lineLimit(1)
                        if let ty = item.type, !ty.isEmpty { Text(ty).font(.caption2).foregroundStyle(p.muted) }
                        Spacer()
                        Button("预览") {
                            selectedDeliverable = SelectedDeliverable(name: item.name ?? "交付物 \(idx + 1)", type: item.type ?? "", text: item.text ?? "")
                        }.font(.caption)
                        Button("复制") { copyText(item.text ?? "") }.font(.caption).foregroundStyle(p.muted)
                    }.padding(.vertical, 3)
                }
            }
            if let src = pr.source { Text("来源：\(src)").font(.caption2).foregroundStyle(p.muted) }
        }.nexusCard(p)
    }
}

struct ProjectDetailSheet: View {
    @ObservedObject var model: AppModel
    let projectId: String
    let p: Palette
    let onOpenSession: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var detail: ProjectDetail?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let error { Text(error).font(.footnote).foregroundStyle(p.bad) }
                    if let d = detail {
                        let pr = d.project
                        VStack(alignment: .leading, spacing: 6) {
                            kv("状态", pr?.status ?? "—")
                            kv("优先级", pr?.priority ?? "—")
                            kv("最近更新", pr?.updated ?? "—")
                            if let lc = pr?.last_commit { kv("最后提交", "\(lc.hash ?? "") · \(lc.at ?? "")") ; kv("提交说明", lc.subject ?? "—") }
                            kv("工程进度", (pr?.status ?? "—") + "（不计算虚构百分比）")
                        }.nexusCard(p)
                        if let rs = d.related_sessions, !rs.isEmpty {
                            Text("相关会话").font(.headline).foregroundStyle(p.text)
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(rs) { s in
                                    HStack {
                                        Text(s.title ?? "未命名会话").font(.footnote).foregroundStyle(p.text).lineLimit(1)
                                        Spacer()
                                        Button("打开") { onOpenSession(s.agent ?? "hermes", s.id); dismiss() }.font(.caption).foregroundStyle(p.accent)
                                    }.padding(.vertical, 6)
                                }
                            }.nexusCard(p)
                        }
                        if let md = d.project_md, !md.isEmpty {
                            Text("工程文档（PROJECT.md）").font(.headline).foregroundStyle(p.text)
                            ScrollView { MarkdownText(text: md, p: p) }.frame(maxHeight: 360).nexusCard(p)
                        }
                    } else if error == nil {
                        ProgressView().padding(.top, 30)
                    }
                }.padding(16)
            }
            .background(NexusBackground())
            .navigationTitle(detail?.project?.displayTitle ?? projectId)
            .toolbar { ToolbarItem(placement: .automatic) { Button("关闭") { dismiss() } } }
            .task {
                do { detail = try await model.projectDetail(projectId) }
                catch { self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
            }
        }
    }

    private func kv(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(k).font(.caption).foregroundStyle(p.muted); Spacer()
            Text(v).font(.caption).foregroundStyle(p.text).multilineTextAlignment(.trailing)
        }
    }
}

// MARK: - 设备
struct DevicesView: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var unlockPassword = ""
    @State private var message: String?
    private var p: Palette { Palette(scheme) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("统一注册与心跳：严格区分在线 / 离线 / 故障 / 未配置 / 未接入；控制操作需服务端解锁与审计。").font(.caption).foregroundStyle(p.muted)
                    if let message { Text(message).font(.caption).foregroundStyle(p.bad) }
                    ForEach(model.devices) { d in deviceCard(d) }
                    Text("探测缓存 40 秒，后台每 45 秒预热").font(.caption2).foregroundStyle(p.muted).frame(maxWidth: .infinity, alignment: .center)
                }.padding(16)
            }
            .background(NexusBackground())
            .navigationTitle("设备中心")
            .refreshable { await model.refreshDevices() }
        }
    }

    private func deviceCard(_ d: DeviceItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Image(systemName: iconName(d.id)).font(.title3).foregroundStyle(p.muted).frame(width: 36, height: 36).background(RoundedRectangle(cornerRadius: 11).fill(p.card))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Circle().fill(d.online == true ? p.ok : (d.status == "fault" ? p.warn : p.muted)).frame(width: 7, height: 7)
                        Text(d.displayName).font(.subheadline.weight(.semibold)).foregroundStyle(p.text)
                    }
                    Text("\(d.type ?? "") · \(d.statusText)\(d.source.map { " · \($0)" } ?? "")").font(.caption2).foregroundStyle(p.muted).lineLimit(2)
                }
                Spacer()
            }
            if let s = d.summary { Text(s).font(.caption).foregroundStyle(p.muted) }
            if d.id == "zero", let det = d.detail {
                Text("天枢 \(det["version"]?.stringValue ?? "0.4.x") · 心跳 \(det["heartbeat_age_sec"]?.stringValue ?? "—") 秒前").font(.caption2).foregroundStyle(p.muted)
            }
            if d.id == "mitv", let err = d.detail?["error"]?.stringValue {
                Text("云桥：\(err)").font(.caption2).foregroundStyle(p.muted)
            }
            if let actions = d.actions, !actions.isEmpty {
                if model.elevatedRemaining > 0 {
                    HStack(spacing: 6) {
                        ForEach(actions, id: \.self) { a in
                            Button(actionLabel(a)) {
                                Task {
                                    message = await model.deviceAction(device: d.id, action: a)
                                    if message == nil { message = nil }
                                }
                            }.buttonStyle(.bordered).font(.caption)
                        }
                    }
                } else {
                    HStack(spacing: 6) {
                        SecureField("输入口令解锁设备控制", text: $unlockPassword).textFieldStyle(.roundedBorder)
                        Button("解锁") {
                            Task {
                                message = await model.unlockSensitive(password: unlockPassword)
                                if message == nil { unlockPassword = "" }
                            }
                        }.buttonStyle(.borderedProminent).tint(p.accent).font(.caption)
                    }
                    Text("高风险设备操作需口令二次授权（10 分钟有效），每次动作写入审计。").font(.caption2).foregroundStyle(p.muted)
                }
            }
        }.nexusCard(p)
    }

    private func iconName(_ id: String) -> String {
        switch id { case "server": return "server.rack"; case "mac": return "laptopcomputer"; case "mitv": return "tv"; case "zero": return "ipad.and.iphone"; case "c152": return "talk"; default: return "cpu" }
    }
    private func actionLabel(_ a: String) -> String {
        switch a { case "status": return "查询状态"; case "volume_up": return "音量 +"; case "volume_down": return "音量 −"; case "open_mitvhub": return "打开 MiTV Hub"; default: return a }
    }
}

// MARK: - 运维
struct OpsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var scheme
    private var p: Palette { Palette(scheme) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let ops = model.ops {
                        hostSection(ops)
                        agentsSection(ops)
                        certSection(ops)
                        aiopsSection(ops)
                        voiceSection(ops)
                        auditSection(ops)
                        if let u = ops.usage {
                            Text("Token 消耗").font(.headline).foregroundStyle(p.text).padding(.top, 4)
                            VStack(alignment: .leading, spacing: 6) {
                                if let h = u.hermes {
                                    Text("Hermes：输入 \(nexusTokens(h["input"]?.doubleValue)) · 输出 \(nexusTokens(h["output"]?.doubleValue)) · 缓存读 \(nexusTokens(h["cache_read"]?.doubleValue)) · 费用 $\(String(format: "%.4f", h["cost_usd"]?.doubleValue ?? 0))").font(.caption).foregroundStyle(p.muted)
                                    if let scope = h["scope"]?.stringValue { Text(scope).font(.caption2).foregroundStyle(p.muted) }
                                }
                                if let d = u.dsh {
                                    Text("DSH：输入 \(nexusTokens(d["input"]?.doubleValue)) · 输出 \(nexusTokens(d["output"]?.doubleValue)) · 缓存读 \(nexusTokens(d["cache_read"]?.doubleValue))").font(.caption).foregroundStyle(p.muted)
                                    if let scope = d["scope"]?.stringValue { Text(scope).font(.caption2).foregroundStyle(p.muted) }
                                }
                            }.nexusCard(p)
                        }
                        Text("采样于 \(nexusClock(ops.fetched_at)) · 主机指标缓存 15 秒").font(.caption2).foregroundStyle(p.muted).frame(maxWidth: .infinity, alignment: .center)
                    } else {
                        ProgressView("正在读取运维数据…").padding(.top, 40)
                    }
                }.padding(16)
            }
            .background(NexusBackground())
            .navigationTitle("运维中心")
            .refreshable { await model.refreshOps() }
        }
    }

    @ViewBuilder private func hostSection(_ ops: OpsResponse) -> some View {
        if let h = ops.host, h.online == true {
            let load1 = h.load?.first ?? 0
            let cores = Double(max(h.ncpu ?? 1, 1))
            let cpuPct = min(100, load1 / cores * 100)
            let memPct = (h.mem_total ?? 0) > 0 ? (h.mem_used ?? 0) / (h.mem_total ?? 1) * 100 : 0
            let diskPct = Double(h.disk_pct ?? "") ?? 0
            Text("主机资源").font(.headline).foregroundStyle(p.text).padding(.top, 4)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
                metricCard("CPU 负载", String(format: "%.2f", load1), "/ \(h.ncpu ?? 0) 核", cpuPct)
                metricCard("内存", String(format: "%.0f%%", memPct), "\(nexusTokens(h.mem_used)) / \(nexusTokens(h.mem_total))", memPct)
                metricCard("磁盘", String(format: "%.0f%%", diskPct), "可用 \(nexusTokens(h.disk_avail))", diskPct)
                metricCard("内核", h.kernel ?? "Linux", "启动于 \(h.boot ?? "—")", nil)
            }
        } else {
            Text("主机指标不可达：\(ops.host?.error ?? "未知错误")").font(.caption).foregroundStyle(p.bad)
        }
    }

    private func metricCard(_ label: String, _ value: String, _ sub: String, _ pct: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption2).foregroundStyle(p.muted)
            Text(value).font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(p.text).lineLimit(1)
            if let pct { ProgressView(value: min(max(pct / 100, 0), 1)).tint(pct > 90 ? p.bad : (pct > 75 ? p.warn : p.accent)) }
            Text(sub).font(.caption2).foregroundStyle(p.muted).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading).nexusCard(p, radius: 15)
    }

    @ViewBuilder private func agentsSection(_ ops: OpsResponse) -> some View {
        if let agents = ops.agents, !agents.isEmpty {
            Text("智能体健康").font(.headline).foregroundStyle(p.text).padding(.top, 4)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(agents) { a in
                    HStack {
                        Circle().fill(a.isOnline ? p.ok : p.bad).frame(width: 6, height: 6)
                        Text(a.displayName).font(.caption).foregroundStyle(p.text)
                        Text(a.displayRole).font(.caption2).foregroundStyle(p.muted)
                        Spacer()
                        Text("\(a.statusText)\(a.latency_ms.map { " · \($0) ms" } ?? "")").font(.caption).foregroundStyle(a.isOnline ? p.ok : p.bad)
                    }.padding(.vertical, 6)
                }
            }.nexusCard(p)
        }
    }

    @ViewBuilder private func certSection(_ ops: OpsResponse) -> some View {
        if let certs = ops.certificates {
            Text("证书状态").font(.headline).foregroundStyle(p.text).padding(.top, 4)
            VStack(alignment: .leading, spacing: 6) {
                if let list = certs.certs {
                    ForEach(list) { c in
                        HStack {
                            Text(c.host ?? c.path ?? "证书").font(.caption).foregroundStyle(p.text)
                            Spacer()
                            Text(c.days_left.map { String(format: "%.1f 天后到期", $0) } ?? (c.error ?? "未知")).font(.caption).foregroundStyle((c.days_left ?? 99) < 2 ? p.bad : p.ok)
                        }
                    }
                }
                if let timer = certs.timer { Text("自动续期定时器：\(timer)").font(.caption2).foregroundStyle(timer == "active" ? p.ok : p.bad) }
                if let err = certs.error { Text(err).font(.caption2).foregroundStyle(p.bad) }
                if let src = certs.source { Text("来源：\(src)").font(.caption2).foregroundStyle(p.muted) }
            }.nexusCard(p)
        }
    }

    @ViewBuilder private func aiopsSection(_ ops: OpsResponse) -> some View {
        if let ai = ops.aiops {
            Text("太医 AIOps").font(.headline).foregroundStyle(p.text).padding(.top, 4)
            VStack(alignment: .leading, spacing: 6) {
                if ai.ok == true {
                    if let hb = ai.heartbeat {
                        HStack { Text("太医心跳").font(.caption).foregroundStyle(p.muted); Spacer(); Text("\(hb["status"]?.stringValue ?? "未知") · \(hb["local"]?.stringValue ?? "—")").font(.caption).foregroundStyle(p.text) }
                    }
                    if let list = ai.open_incidents, !list.isEmpty {
                        Text("未解决事故（\(list.count)）").font(.caption.weight(.semibold)).foregroundStyle(p.text).padding(.top, 4)
                        ForEach(Array(list.prefix(5).enumerated()), id: \.offset) { _, x in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(x["title"]?.stringValue ?? x["id"]?.stringValue ?? "事故").font(.caption).foregroundStyle(p.text).lineLimit(1)
                                Text((x["root_cause"]?.stringValue ?? "").prefix(80)).font(.caption2).foregroundStyle(p.muted).lineLimit(2)
                            }.padding(.vertical, 3)
                        }
                    } else {
                        Text("当前无未解决事故").font(.caption).foregroundStyle(p.muted)
                    }
                    if let repairs = ai.repairs, !repairs.isEmpty {
                        Text("自动修复记录").font(.caption.weight(.semibold)).foregroundStyle(p.text).padding(.top, 4)
                        ForEach(Array(repairs.prefix(4).enumerated()), id: \.offset) { _, x in
                            HStack { Text(x["action_id"]?.stringValue ?? "动作").font(.caption).foregroundStyle(p.muted); Spacer(); Text("\(x["status"]?.stringValue ?? "") · \(nexusTimeAgo((x["ts"]?.doubleValue).map { Int($0 * 1000) }))").font(.caption2).foregroundStyle(p.text) }
                        }
                    }
                    if let pending = ai.pending_approvals, !pending.isEmpty {
                        Text("待审批 / 阻塞工作流（\(pending.count)）").font(.caption.weight(.semibold)).foregroundStyle(p.text).padding(.top, 4)
                        ForEach(Array(pending.prefix(4).enumerated()), id: \.offset) { _, w in
                            Text("· \(w["name"]?.stringValue ?? "工作流")：\(w["blocked_reason"]?.stringValue ?? "")").font(.caption2).foregroundStyle(p.muted).lineLimit(2)
                        }
                    }
                    if let src = ai.source { Text("来源：\(src)").font(.caption2).foregroundStyle(p.muted) }
                } else {
                    Text("太医数据不可读：\(ai.error ?? "未知")").font(.caption).foregroundStyle(p.bad)
                }
            }.nexusCard(p)
        }
    }

    @ViewBuilder private func voiceSection(_ ops: OpsResponse) -> some View {
        if let v = ops.voice {
            Text("语音基础设施").font(.headline).foregroundStyle(p.text).padding(.top, 4)
            VStack(alignment: .leading, spacing: 5) {
                if let services = v.services {
                    ForEach(services) { s in
                        HStack {
                            Text(s.name ?? "服务").font(.caption).foregroundStyle(p.text)
                            Spacer()
                            Text(s.status == "online" ? "在线" : "离线").font(.caption).foregroundStyle(s.status == "online" ? p.ok : p.bad)
                        }
                        if let d = s.detail { Text(d).font(.caption2).foregroundStyle(p.muted) }
                    }
                }
                HStack { Text("实时语音会话").font(.caption).foregroundStyle(p.muted); Spacer(); Text(v.realtime?.enabled == true ? "已启用" : "未启用（协议预留）").font(.caption).foregroundStyle(v.realtime?.enabled == true ? p.ok : p.warn) }
                if let note = v.realtime?.note { Text(note).font(.caption2).foregroundStyle(p.muted) }
                if let src = v.source { Text("来源：\(src)").font(.caption2).foregroundStyle(p.muted) }
            }.nexusCard(p)
        }
    }

    @ViewBuilder private func auditSection(_ ops: OpsResponse) -> some View {
        if let audit = ops.audit, !audit.isEmpty {
            Text("操作审计").font(.headline).foregroundStyle(p.text).padding(.top, 4)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(audit.prefix(8)) { x in
                    HStack {
                        Text(x.event ?? "").font(.caption).foregroundStyle(p.text)
                        Text((x.detail ?? "").prefix(40)).font(.caption2).foregroundStyle(p.muted).lineLimit(1)
                        Spacer()
                        Text(nexusTimeAgo(x.ts)).font(.caption2).foregroundStyle(p.muted)
                    }
                }
            }.nexusCard(p)
        }
    }
}

// MARK: - 消息
struct MessagesView: View {
    @ObservedObject var model: AppModel
    @Binding var tab: Int
    let dismiss: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var envDismiss
    var body: some View {
        let p = Palette(scheme)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.notifications) { n in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .top, spacing: 8) {
                                Circle().fill(n.unread == true ? p.accent : Color.clear).frame(width: 7, height: 7).padding(.top, 5)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(n.title ?? "通知").font(.footnote.weight(.semibold)).foregroundStyle(p.text)
                                    if let d = n.detail, !d.isEmpty { Text(d).font(.caption).foregroundStyle(p.muted) }
                                    Text("\(model.agentName(n.agent ?? "")) · \(nexusTimeAgo(n.time)) · \(n.kind ?? "")").font(.caption2).foregroundStyle(p.muted)
                                }
                                Spacer()
                                if n.sessionId != nil, let agent = n.agent {
                                    Button("打开") {
                                        if let sid = n.sessionId {
                                            Task {
                                                model.setCurrentAgent(agent)
                                                await model.selectSession(agent, sid)
                                                envDismiss()
                                                dismiss()
                                                tab = 1
                                            }
                                        }
                                    }.font(.caption).foregroundStyle(p.accent)
                                }
                            }
                        }.nexusCard(p, radius: 14)
                            .onTapGesture { Task { await model.markRead(n.id) } }
                    }
                    if model.notifications.isEmpty { Text("暂无消息。智能体完成、失败或离线时会出现在这里。").font(.footnote).foregroundStyle(p.muted).padding(.top, 20) }
                }.padding(16)
            }
            .background(NexusBackground())
            .navigationTitle("消息中心")
            .toolbar {
                ToolbarItem(placement: .automatic) { Button("全部已读") { Task { await model.markAllRead() } } }
                ToolbarItem(placement: .automatic) { Button("关闭") { dismiss() } }
            }
            .refreshable { await model.refreshNotifications() }
        }
    }
}

// MARK: - 设置
struct SettingsView: View {
    @ObservedObject var model: AppModel
    let dismiss: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var envDismiss
    @State private var daysSinceInstall = 0
    private var p: Palette { Palette(scheme) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("连接").font(.headline).foregroundStyle(p.text)
                        Text(model.serverURL).font(.caption).foregroundStyle(p.muted)
                        if let v = model.versionInfo {
                            HStack { Text("当前版本").font(.caption).foregroundStyle(p.muted); Spacer(); Text(AppModel.appVersion).font(.caption).foregroundStyle(p.text) }
                            HStack { Text("最新版本").font(.caption).foregroundStyle(p.muted); Spacer(); Text(v.latest ?? "—").font(.caption).foregroundStyle(p.text) }
                            if model.updateAvailable {
                                Text("有新版本可用").font(.caption).foregroundStyle(p.warn)
                                ForEach(v.notes ?? [], id: \.self) { n in Text("· \(n)").font(.caption2).foregroundStyle(p.muted) }
                            } else if v.available != true {
                                Text("IPA 尚未发布：等待 Mac Xcode 或 GitHub Actions 构建").font(.caption2).foregroundStyle(p.muted)
                            }
                        }
                        Button("检查更新") { Task { await model.refreshAll() } }.font(.caption)
                    }.nexusCard(p)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("本机安全").font(.headline).foregroundStyle(p.text)
                        Toggle("启动时使用 Face ID / 本机密码锁定", isOn: Binding(get: { model.biometricEnabled }, set: { model.setBiometric($0) }))
                            .font(.caption).disabled(!model.biometricAvailable && !model.biometricEnabled)
                        if !model.biometricAvailable { Text("此设备/环境未检测到可用生物识别；可在真机开启。").font(.caption2).foregroundStyle(p.muted) }
                        Text("会话 Cookie 与 CSRF 仅保存在本机 Keychain；退出登录即撤销本机会话。").font(.caption2).foregroundStyle(p.muted)
                    }.nexusCard(p)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("SideStore 免费签名").font(.headline).foregroundStyle(p.text)
                        Text("免费 Apple 账号签名 7 天到期：请每 5–6 天打开 SideStore 刷新应用。").font(.caption).foregroundStyle(p.muted)
                        if daysSinceInstall >= 5 {
                            Text("距首次安装记录已 \(daysSinceInstall) 天，请尽快在 SideStore 续签。").font(.caption).foregroundStyle(p.warn)
                        }
                        Text("推送、App Groups、Associated Domains 等能力需付费开发者账号；免费签名下使用应用内 SSE/轮询降级。").font(.caption2).foregroundStyle(p.muted)
                    }.nexusCard(p)

                    Button("退出登录") {
                        Task { await model.logout(); envDismiss(); dismiss() }
                    }.buttonStyle(.borderedProminent).tint(p.bad).frame(maxWidth: .infinity)
                }.padding(16)
            }
            .background(NexusBackground())
            .navigationTitle("设置")
            .toolbar { ToolbarItem(placement: .automatic) { Button("关闭") { dismiss() } } }
            .onAppear {
                if let d = UserDefaults.standard.object(forKey: "nexus.installDate") as? Date {
                    daysSinceInstall = Calendar.current.dateComponents([.day], from: d, to: Date()).day ?? 0
                } else {
                    UserDefaults.standard.set(Date(), forKey: "nexus.installDate")
                    daysSinceInstall = 0
                }
            }
        }
    }
}
