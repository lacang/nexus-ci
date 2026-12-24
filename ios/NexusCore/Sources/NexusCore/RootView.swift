import SwiftUI
#if os(iOS)
import UIKit
#endif

public struct RootView: View {
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("accentIndex") private var accentIndex = 0
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    public init() {}

    public var body: some View {
        ZStack {
            Color.nexusBackground.ignoresSafeArea()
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
        .preferredColorScheme(appearance == 0 ? nil : (appearance == 1 ? .light : .dark))
        .tint(NexusBackdrop.tint(accentIndex))
        .task { await model.onAppear() }
        .onOpenURL { url in model.handleDeepLink(url) }
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await model.onForeground() } }
        }
    }
}

public struct MainTabs: View {
    @ObservedObject var model: AppModel
    @State private var keyboardVisible = false
    public init(model: AppModel) { self.model = model }

    public var body: some View {
        ZStack(alignment: .leading) {
            pages.frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom, spacing: 0) { if !keyboardVisible { dock } }
                .background(NexusBackdrop())
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(model.drawerOpen)
            if model.drawerOpen {
                Color.black.opacity(0.32).ignoresSafeArea()
                    .onTapGesture { model.drawerOpen = false }
                    .transition(.opacity)
                GeometryReader { geo in
                    ChatDrawer(model: model)
                        .frame(width: min(354, geo.size.width * 0.86))
                        .frame(maxHeight: .infinity)
                        .background(.regularMaterial)
                        .gesture(DragGesture(minimumDistance: 24).onEnded { value in
                            if value.translation.width < -60 { model.drawerOpen = false }
                        })
                }
                .transition(.move(edge: .leading))
                .zIndex(2)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.drawerOpen)
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardVisible = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardVisible = false }
        #endif
        .sheet(isPresented: $model.showEngines) {
            EnginePickerView(model: model)
                .presentationDetents([.medium, .large])
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $model.showMobile) {
            DSHMobileView(browser: model.mobileBrowser)
        }
        #endif
        .sheet(isPresented: $model.showOpsCenter) {
            OpsCenterView(model: model)
        }
        .sheet(isPresented: $model.showSettings) {
            SettingsView(model: model)
        }
        .sheet(item: $model.pendingTarget) { target in
            TargetResolverView(model: model, target: target)
        }
    }
    private var dock: some View {
        HStack(spacing: 10) {
            dockButton("首页", symbol: "house", active: !model.showFeatureHub && model.quick) {
                model.showFeatureHub = false; model.selectedTab = .dot; model.quick = true
            }
            dockButton("智能体", symbol: "person.2", active: !model.showFeatureHub && !model.quick && (model.selectedTab == .chat || model.selectedTab == .dot)) {
                model.showFeatureHub = false; model.selectedTab = .dot
            }
            dockButton("工程", symbol: "folder", active: !model.showFeatureHub && model.selectedTab == .projects) {
                model.showFeatureHub = false; model.selectedTab = .projects
            }
            dockButton("功能中心", symbol: "circle.grid.2x2.fill", active: model.showFeatureHub || [.tasks, .devices].contains(model.selectedTab)) {
                model.showFeatureHub = true
            }
        }
        .padding(5).nexusGlass(radius: 30).padding(.horizontal, 20).padding(.vertical, 4)
    }
    private func dockButton(_ title: String, symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 21, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? Color.nexusAccent : Color.secondary)
                .frame(maxWidth: .infinity).frame(height: 44)
                .background(active ? Color.nexusAccent.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 17))
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(active ? .isSelected : [])
    }
    @ViewBuilder private var pages: some View {
        if model.showFeatureHub {
            NexusFeatureHub(model: model)
        } else {
            switch model.selectedTab {
            case .dot, .chat:
                if model.quick { QuickChat(model: model) }
                else { ChatRootView(model: model) }
            case .tasks: TasksView(model: model)
            case .projects: ProjectsView(model: model)
            case .devices: DevicesView(model: model)
            }
        }
    }
}

struct LaunchView: View {
    var body: some View {
        VStack(spacing: NexusSpace.lg) {
            Image(systemName: "sparkles")
                .font(.system(size: 44))
                .foregroundStyle(Color.nexusAccent)
            Text("天枢 Nexus").font(NexusFont.title).foregroundStyle(Color.nexusTextPrimary)
            ProgressView()
            Text("正在连接…").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
        }
    }
}

struct LoginView: View {
    @ObservedObject var model: AppModel
    @State private var password = ""
    @State private var server = ""
    @State private var didLoad = false
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: NexusSpace.xl) {
                VStack(spacing: NexusSpace.sm) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 48))
                        .foregroundStyle(Color.nexusAccent)
                    Text("天枢 Nexus").font(NexusFont.largeTitle).foregroundStyle(Color.nexusTextPrimary)
                    Text("个人 AI 操作中枢").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                }
                .padding(.top, 48)

                VStack(spacing: NexusSpace.md) {
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        Text("服务器地址").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                        TextField("https://…", text: $server)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            .onAppear { if !didLoad { server = model.serverURL; didLoad = true } }
                    }
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        Text("访问口令").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                        SecureField("口令", text: $password)
                            .textFieldStyle(.roundedBorder)
                            .focused($focused)
                            .onSubmit { submit() }
                    }
                    Button {
                        submit()
                    } label: {
                        HStack(spacing: NexusSpace.sm) {
                            if model.loginBusy { ProgressView().controlSize(.small) }
                            Text("登录").fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, NexusSpace.sm)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.loginBusy || password.isEmpty)
                    if let err = model.loginError {
                        Text(err).font(NexusFont.footnote).foregroundStyle(Color.nexusDanger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(NexusSpace.lg)
                .background(RoundedRectangle(cornerRadius: NexusRadius.lg, style: .continuous).fill(Color.nexusSurface))

                Text("口令与凭据只保存在本机 Keychain；服务端密钥不会返回客户端。")
                    .font(NexusFont.caption2)
                    .foregroundStyle(Color.nexusTextTertiary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, NexusSpace.xl)
        }
        .background(NexusBackdrop())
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
    @State private var message: String?

    var body: some View {
        VStack(spacing: NexusSpace.lg) {
            Image(systemName: "lock.shield").font(.system(size: 44)).foregroundStyle(Color.nexusAccent)
            Text("已锁定").font(NexusFont.title).foregroundStyle(Color.nexusTextPrimary)
            Text("使用 Face ID 或本机密码解锁").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            Button {
                Task {
                    let ok = await model.unlockWithBiometrics()
                    if !ok { message = "验证未通过，请重试" }
                }
            } label: {
                Label("解锁", systemImage: "faceid").padding(.horizontal, NexusSpace.xl).padding(.vertical, NexusSpace.sm)
            }
            .buttonStyle(.borderedProminent)
            if let message {
                Text(message).font(NexusFont.footnote).foregroundStyle(Color.nexusDanger)
            }
            Button("退出登录") { Task { await model.logout() } }
                .font(NexusFont.footnote)
                .foregroundStyle(Color.nexusTextSecondary)
        }
        .padding(NexusSpace.xl)
    }
}

// MARK: - 全局右上角工具栏
struct GlobalToolbarModifier: ViewModifier {
    @ObservedObject var model: AppModel
    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarItem(placement: .cancellationAction) {
                DrawerButton(model: model)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.presentOps(.attention)
                } label: {
                    Image(systemName: "bell")
                        .overlay(alignment: .topTrailing) {
                            if model.unread > 0 {
                                Text(model.unread > 99 ? "99+" : "\(model.unread)")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.nexusDanger))
                                    .offset(x: 10, y: -8)
                            }
                        }
                }
                .accessibilityLabel("运维消息")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { model.showSettings = true } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("设置")
            }
        }
    }
}

extension View {
    public func nexusGlobalToolbar(_ model: AppModel) -> some View {
        modifier(GlobalToolbarModifier(model: model))
    }
}
