import SwiftUI
import Foundation
import NexusHermesKitUI
import NexusDesignTokens

public struct RootView: View {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("nexus.onboarding.seen.v1") private var onboardingSeen = false
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("accentIndex") private var accentIndex = 0
    @State private var showOnboarding = false
    public init() {}

    public var body: some View {
        ZStack {
            Color.nexusBackground.ignoresSafeArea()
            Group {
                if model.booting {
                    LaunchView()
                } else if model.bootstrapError != nil, model.cookie != nil {
                    ServiceErrorBootView(model: model)
                } else if model.bootstrapOffline, model.cookie != nil {
                    OfflineBootView(model: model)
                } else if !model.authenticated {
                    LoginView(model: model)
                } else if model.locked {
                    LockView(model: model)
                } else {
                    MainTabs(model: model)
                }
            }
        }
        // 0.6.1 global appearance/theme: system/light/dark + user-selected accent.
        .preferredColorScheme(appearance == 0 ? nil : (appearance == 1 ? .light : .dark))
        .tint(NexusBackdrop.tint(accentIndex))
        .task {
            #if os(iOS)
            AppCoordinator.shared.model = model
            #endif
            await model.onAppear()
        }
        .onChange(of: model.authenticated) { auth in
            if auth && !model.locked && !onboardingSeen { showOnboarding = true }
        }
        .onChange(of: model.locked) { locked in
            if !locked && model.authenticated && !onboardingSeen { showOnboarding = true }
        }
        .sheet(isPresented: $showOnboarding) {
            OnboardingView(onDone: {
                onboardingSeen = true
                showOnboarding = false
            }, onConnectHermes: {
                model.selectedTab = .chat
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    HermesWorkspaceModel.shared.showConnectionSheet = true
                }
            }, onPairDSH: {
                #if os(iOS)
                model.selectedTab = .dsh
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    DSHInstanceStore.shared.addPresented = true
                }
                #endif
            })
        }
        .onOpenURL { url in
            #if os(iOS)
            // 单点深链协调：nexus / nexus-hermes / DSH 全部走同一路线表。
            _ = AppCoordinator.shared.handle(url, model: model)
            #else
            model.handleDeepLink(url)
            #endif
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await model.onForeground() } }
        }
    }
}

public struct MainTabs: View {
    @ObservedObject var model: AppModel
    #if os(iOS)
    @StateObject private var dshStore = DSHInstanceStore.shared
    #endif
    public init(model: AppModel) { self.model = model }

    public var body: some View {
        TabView(selection: $model.selectedTab) {
            DotView(model: model)
                .tabItem { Label(CoreL10n.string("简报"), systemImage: "sparkles") }
                .tag(NexusTab.dot)
            ChatRootView(model: model)
                .tabItem { Label(CoreL10n.string("对话"), systemImage: "bubble.left.and.bubble.right") }
                .tag(NexusTab.chat)
            TasksView(model: model)
                .tabItem { Label(CoreL10n.string("任务"), systemImage: "checklist") }
                .tag(NexusTab.tasks)
            #if os(iOS)
            DSHHubView(model: model)
                .tabItem { Label(CoreL10n.string("DSH"), systemImage: "square.grid.2x2") }
                .tag(NexusTab.dsh)
            #endif
            ResourceHubView(model: model)
                .tabItem { Label(CoreL10n.string("资源"), systemImage: "square.stack.3d.up") }
                .tag(NexusTab.resources)
        }
        .sheet(isPresented: $model.showOpsCenter) {
            OpsCenterView(model: model)
        }
        .sheet(isPresented: $model.showSettings) {
            SettingsView(model: model)
        }
        .sheet(item: $model.pendingTarget) { target in
            TargetResolverView(model: model, target: target)
        }
        #if os(iOS)
        .modifier(DSHConsolePresenter(store: dshStore))
        #endif
    }
}

struct LaunchView: View {
    var body: some View {
        VStack(spacing: NexusSpace.lg) {
            Image(systemName: "circle.hexagongrid.fill")
                .font(.system(size: 44))
                .foregroundStyle(Color.nexusAccent)
            Text(CoreL10n.string("天枢 Nexus")).font(NexusFont.title).foregroundStyle(Color.nexusTextPrimary)
            ProgressView()
            Text(CoreL10n.string("正在连接…")).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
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
                    Image(systemName: "circle.hexagongrid.fill")
                        .font(.system(size: 48))
                        .foregroundStyle(Color.nexusAccent)
                    Text(CoreL10n.string("天枢 Nexus")).font(NexusFont.largeTitle).foregroundStyle(Color.nexusTextPrimary)
                    Text(CoreL10n.string("个人 AI 操作中枢")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                }
                .padding(.top, 48)

                VStack(spacing: NexusSpace.md) {
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        Text(CoreL10n.string("服务器地址")).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                        TextField("https://…", text: $server)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            .onAppear { if !didLoad { server = model.serverURL; didLoad = true } }
                    }
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        Text(CoreL10n.string("访问口令")).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                        SecureField(CoreL10n.string("口令"), text: $password)
                            .textFieldStyle(.roundedBorder)
                            .focused($focused)
                            .onSubmit { submit() }
                    }
                    Button {
                        submit()
                    } label: {
                        HStack(spacing: NexusSpace.sm) {
                            if model.loginBusy { ProgressView().controlSize(.small) }
                            Text(CoreL10n.string("登录")).fontWeight(.semibold)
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

                Text(CoreL10n.string("口令与凭据只保存在本机 Keychain；服务端密钥不会返回客户端。"))
                    .font(NexusFont.caption2)
                    .foregroundStyle(Color.nexusTextTertiary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, NexusSpace.xl)
        }
        .background(Color.nexusBackground)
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
    @State private var showLogoutConfirm = false
    @State private var loggingOut = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: NexusSpace.lg) {
            Image(systemName: "lock.shield").font(.system(size: 44)).foregroundStyle(Color.nexusAccent)
            Text(CoreL10n.string("已锁定")).font(NexusFont.title).foregroundStyle(Color.nexusTextPrimary)
            Text(CoreL10n.string("使用 Face ID 或本机密码解锁")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            Button {
                Task {
                    let ok = await model.unlockWithBiometrics()
                    if !ok { message = CoreL10n.string("验证未通过，请重试") }
                }
            } label: {
                Label(CoreL10n.string("解锁"), systemImage: "faceid").padding(.horizontal, NexusSpace.xl).padding(.vertical, NexusSpace.sm)
            }
            .buttonStyle(.borderedProminent)
            if let message {
                Text(message).font(NexusFont.footnote).foregroundStyle(Color.nexusDanger)
            }
            Button(CoreL10n.string("清除本机连接并退出")) { showLogoutConfirm = true }
                .font(NexusFont.footnote)
                .foregroundStyle(Color.nexusTextSecondary)
        }
        .padding(NexusSpace.xl)
        .alert(CoreL10n.string("清除本机连接并退出？"), isPresented: $showLogoutConfirm) {
            Button(CoreL10n.string("清除并退出"), role: .destructive) {
                loggingOut = true
                Task {
                    await model.logoutAllLocal()
                    loggingOut = false
                }
            }
            Button(CoreL10n.string("取消"), role: .cancel) {}
        } message: {
            Text(CoreL10n.string("将清除 Nexus 登录、Hermes 凭据与 DSH 配对/网站数据；不会撤销电脑端 DSH 设备配对。"))
        }
    }
}

// MARK: - 全局右上角工具栏
struct GlobalToolbarModifier: ViewModifier {
    @ObservedObject var model: AppModel
    /// Hermes 工作区自带铃铛/通知中心；该页隐藏全局铃铛，避免双铃铛。
    var showsNotifications: Bool = true

    func body(content: Content) -> some View {
        content.toolbar {
            if showsNotifications {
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
                    .accessibilityLabel(CoreL10n.string("运维消息"))
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button { model.showSettings = true } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel(CoreL10n.string("设置"))
            }
        }
    }
}

extension View {
    public func nexusGlobalToolbar(_ model: AppModel, showsNotifications: Bool = true) -> some View {
        modifier(GlobalToolbarModifier(model: model, showsNotifications: showsNotifications))
    }
}
