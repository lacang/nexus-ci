import SwiftUI
#if os(iOS)
import UIKit
#endif

public struct RootView: View {
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("accentIndex") private var accentIndex = 0
    @StateObject private var model = AppModel()
    @ObservedObject private var audioReader = NexusReplyReader.shared
    @ObservedObject private var privacy = NexusChatPrivacy.shared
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
        #if os(iOS)
        .fullScreenCover(isPresented: $model.showLiveCall) {
            if let call = model.liveCall { LiveTalk(call: call) }
        }
        #endif
        .overlay {
            if scenePhase != .active && !privacy.policy.protected.isEmpty {
                Color.nexusBackground.ignoresSafeArea().overlay {
                    Image(systemName: "lock.shield").font(.largeTitle).foregroundStyle(Color.nexusTextSecondary)
                }.accessibilityHidden(true)
            }
        }
        .preferredColorScheme(appearance == 0 ? nil : (appearance == 1 ? .light : .dark))
        .tint(NexusBackdrop.tint(accentIndex))
        .alert("朗读",isPresented:Binding(get:{audioReader.voiceProblem != nil},set:{if !$0 {audioReader.voiceProblem = nil}})) { Button("知道了") {} } message: { Text(audioReader.voiceProblem ?? "") }
        .onAppear { NexusReplyReader.shared.host = model }
        .task { await model.onAppear() }
        .onOpenURL { url in model.handleDeepLink(url) }
        .onChange(of: model.authenticated) { signedIn in
            if !signedIn {
                model.relockNativeChats()
                NexusChatPrivacy.shared.clearDrafts()
                #if os(iOS)
                model.endLiveCall()
                #endif
                Task { @MainActor in ConversationScrollMemory.clear(); NexusLocalRatings.clear() }
            }
        }
        .onChange(of: scenePhase) { phase in
            #if os(iOS)
            model.handleLiveCallScene(phase)
            #endif
            if phase == .background { model.relockNativeChats() }
            if phase == .background && model.authenticated && model.biometricEnabled { model.setBiometric(true) }
            if phase == .active { Task { await model.onForeground() } }
        }
    }
}

public struct MainTabs: View {
    @ObservedObject var model: AppModel
    @State private var keyboardVisible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage("nexus.reduceMotion") private var reduceAppMotion = false
    @AppStorage("nexus.dockLabels") private var dockLabels = false
    public init(model: AppModel) { self.model = model }

    public var body: some View {
        ZStack(alignment: .leading) {
            VStack(spacing:0) {
                pages.frame(maxWidth: .infinity,maxHeight:.infinity)
                #if os(iOS)
                if model.authenticated && !model.locked && !model.showLiveCall, let call = model.liveCall {
                    LiveCallPill(model: model, call: call)
                        .padding(.horizontal, NexusSpace.md).padding(.vertical, NexusSpace.xs)
                }
                #endif
                if !keyboardVisible { dock }
            }.background(NexusBackdrop())
            .animation((reduceMotion || reduceAppMotion) ? nil : .easeOut(duration: 0.18), value: keyboardVisible)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(model.drawerOpen)
            .allowsHitTesting(!model.drawerOpen)
            if model.drawerOpen {
                Color.black.opacity(0.32).ignoresSafeArea()
                    .onTapGesture { model.drawerOpen = false }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                GeometryReader { geo in
                    ChatDrawer(model: model)
                        .frame(width: min(dynamicTypeSize.isAccessibilitySize ? 420 : 354, geo.size.width * (dynamicTypeSize.isAccessibilitySize ? 0.92 : 0.86)))
                        .frame(maxHeight: .infinity)
                        .nexusGlass(radius: 0)
                        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
                            if value.translation.width < -60 { model.drawerOpen = false }
                        })
                }
                .transition(.move(edge: .leading))
                .zIndex(2)
            }
        }
        .animation((reduceMotion || reduceAppMotion) ? nil : .easeOut(duration: 0.2), value: model.drawerOpen)
        #if os(iOS)
        .fullScreenCover(item:$model.webSite) { site in
            if let page = model.mobile.pages[site] { MobileWebScreen(model:model,browser:page) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardVisible = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardVisible = false }
        #endif
        .sheet(isPresented: $model.showEngines, onDismiss: {
            #if os(iOS)
            if let site = model.pendingMobile { model.pendingMobile = nil; model.openWeb(site) }
            #endif
        }) {
            EnginePickerView(model: model)
                .presentationDetents([.medium, .large])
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
    }
    private var dock: some View {
        HStack(spacing: 5) {
            dockButton("首页", symbol: "house", active: !model.showFeatureHub && model.quick) {
                model.showFeatureHub = false; model.selectedTab = .dot; model.quick = true
            }
            dockButton("智能体", symbol: "person.2", active: !model.showFeatureHub && !model.quick && ((model.selectedTab == .chat && ![.dsh,.dshmac].contains(model.selectedEngine)) || model.selectedTab == .dot)) {
                model.showFeatureHub = false; model.selectedTab = .dot
            }
            dockButton("DSH", symbol: "terminal", active: !model.showFeatureHub && model.selectedTab == .chat && [.dsh,.dshmac].contains(model.selectedEngine)) {
                model.openDSHWebHub()
            }
            dockButton("功能中心", symbol: "circle.grid.2x2.fill", active: model.showFeatureHub || [.tasks, .devices, .projects].contains(model.selectedTab)) {
                model.showFeatureHub = true
            }
        }
        .padding(5).nexusGlass(radius: 30).padding(.horizontal, 20).padding(.vertical, 4)
    }
    private func dockButton(_ title: String, symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                NexusGlyph(symbol: symbol, size: 20, selected: active)
                if dockLabels || dynamicTypeSize.isAccessibilitySize {
                    Text(title).font(NexusFont.caption2.weight(active ? .semibold : .medium))
                        .lineLimit(1).minimumScaleFactor(0.80)
                }
            }
            .foregroundStyle(active ? Color.nexusTextPrimary : Color.nexusTextSecondary)
            .frame(maxWidth: .infinity, minHeight: (dockLabels || dynamicTypeSize.isAccessibilitySize) ? 50 : 44)
            .padding(.vertical, 1)
            .background(active ? Color.primary.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(NexusPressStyle())
        .accessibilityLabel(title)
        .accessibilityIdentifier("dock." + symbol)
        .accessibilityAddTraits(active ? .isSelected : [])
        .animation((reduceMotion || reduceAppMotion) ? nil : .easeInOut(duration: 0.18), value: active)
    }
    @ViewBuilder private var pages: some View {
        if model.showFeatureHub {
            NexusFeatureHub(model: model)
        } else {
            switch model.selectedTab {
            case .dot, .chat:
                if model.selectedTab == .chat && model.showDSHWebHub && model.selectedEngine == .dsh {
                    #if os(iOS)
                    MobileWorkspace(model:model)
                    #else
                    ChatRootView(model:model)
                    #endif
                } else if model.quick { QuickChat(model: model) }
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
    @Environment(\.scenePhase) private var phase
    @State private var verifying = false
    @State private var attempted = false
    @State private var logout = false
    private func verify() {
        guard !verifying, phase == .active, model.authenticated, model.locked else { return }
        attempted = true; verifying = true
        Task {
            let ok = await model.unlockWithBiometrics()
            verifying = false
            if !ok { Haptics.warning() }
        }
    }
    var body: some View {
        ZStack {
            NexusBackdrop().ignoresSafeArea()
            VStack(spacing: NexusSpace.xl) {
                Spacer(minLength: NexusSpace.xl)
                VStack(spacing: NexusSpace.md) {
                    Image(systemName: "faceid").font(.system(size: 66, weight: .regular))
                        .foregroundStyle(Color.nexusTextPrimary)
                        .frame(width: 108, height: 108).nexusGlass(radius: 32)
                        .accessibilityHidden(true)
                    Text("天枢已锁定").font(NexusFont.largeTitle)
                    Text(verifying ? "等待系统验证…" : "使用 Face ID 或设备密码解锁天枢")
                        .font(NexusFont.callout).foregroundStyle(Color.nexusTextSecondary)
                        .multilineTextAlignment(.center)
                }
                Spacer(minLength: NexusSpace.xl)
                VStack(spacing: NexusSpace.sm) {
                    Button(action: verify) {
                        HStack(spacing: NexusSpace.sm) {
                            if verifying { ProgressView().controlSize(.small).tint(Color.chatPaper) }
                            else { Image(systemName: "faceid").accessibilityHidden(true) }
                            Text(verifying ? "验证中…" : "使用 Face ID 解锁").font(NexusFont.headline)
                        }
                        .frame(maxWidth: 340, minHeight: 56)
                        .background(Color.nexusTextPrimary, in: Capsule()).foregroundStyle(Color.chatPaper)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NexusPressStyle()).disabled(verifying)
                    .accessibilityIdentifier("unlock.faceid")
                    Button("退出登录") { logout = true }
                        .font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextSecondary)
                        .frame(minHeight: NexusRadius.control).contentShape(Rectangle())
                        .buttonStyle(NexusPressStyle())
                        .confirmationDialog("退出天枢？", isPresented: $logout) {
                            Button("退出登录", role: .destructive) { Task { await model.logout() } }
                        }
                }
                .padding(.bottom, NexusSpace.lg)
            }.padding(.horizontal, NexusSpace.xl).padding(.vertical, NexusSpace.lg)
        }
        .onAppear { verify() }
        .onChange(of:phase) { state in
            if state == .background { attempted = false }
            if state == .active && !attempted { verify() }
        }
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
                    NexusControlIcon(symbol: "bell")
                        .overlay(alignment: .topTrailing) {
                            if model.unread > 0 {
                                Text(model.unread > 99 ? "99+" : "\(model.unread)")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.nexusDanger))
                                    .offset(x: 4, y: -2)
                                    .allowsHitTesting(false)
                            }
                        }
                }
                .buttonStyle(NexusPressStyle())
                .accessibilityLabel("运维消息")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { model.showSettings = true } label: {
                    NexusControlIcon(symbol: "gearshape")
                }
                .buttonStyle(NexusPressStyle())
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

public struct LockPreview:View { public init() {}
 public var body:some View { LockView(model:AppModel()) } }
