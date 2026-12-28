import SwiftUI
#if os(iOS)
import UIKit
#endif

public struct RootView: View {
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("accentIndex") private var accentIndex = 0
    @AppStorage("nexus.customAccentHex") private var customAccent = ""
    @AppStorage("nexus.theme.followDot") private var themeFollowsDot=NexusThemePalette.initialFollowDot
    @AppStorage("dot.face") private var visualThemePersona=Data()
    @StateObject private var model = AppModel()
    @ObservedObject private var audioReader = NexusReplyReader.shared
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    @Environment(\.scenePhase) private var scenePhase
    public init() {}

    public var body: some View {
        ZStack {
            Color.chatPaper.ignoresSafeArea()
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
        // Inherit a single native keyboard policy throughout navigation and sheets.
        .scrollDismissesKeyboard(.interactively)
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
        .tint(NexusThemePalette.controlAccent(preset:accentIndex,customHex:customAccent,followDot:themeFollowsDot,persona:Persona.read(visualThemePersona)))
        .alert("朗读",isPresented:Binding(get:{audioReader.voiceProblem != nil},set:{if !$0 {audioReader.voiceProblem = nil}})) { Button("知道了") {} } message: { Text(audioReader.voiceProblem ?? "") }
        .onAppear { NexusReplyReader.shared.host = model }
        .task { await model.onAppear() }
        .onOpenURL { url in model.handleDeepLink(url) }
        .onChange(of: model.authenticated) { signedIn in
            if !signedIn {
                NexusNativeWorkbenchDraftStore.shared.clear()
                model.relockNativeChats()
                NexusChatPrivacy.shared.clearDrafts()
                #if os(iOS)
                model.endLiveCall()
                #endif
                Task { @MainActor in ConversationScrollMemory.clear(); NexusLocalRatings.clear() }
            }
        }
        .onChange(of:model.locked){locked in if locked {NexusNativeWorkbenchDraftStore.shared.clear()}}
        .onChange(of:model.serverURL){_ in NexusNativeWorkbenchDraftStore.shared.clear()}
        .onChange(of:model.cookie){_ in NexusNativeWorkbenchDraftStore.shared.clear()}
        .onChange(of:privacy.policy.epoch){_ in NexusNativeWorkbenchDraftStore.shared.clear()}
        .onChange(of: scenePhase) { phase in
            #if os(iOS)
            model.handleLiveCallScene(phase)
            #endif
            if phase == .background { model.relockNativeChats() }
            #if os(iOS)
            if phase != .active { NexusUIResponsivenessMonitor.shared.stop() }
            #endif
            if phase == .background && model.authenticated && model.biometricEnabled { model.setBiometric(true) }
            if phase == .active { Task { await model.onForeground() } }
        }
    }
}

public struct MainTabs: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var globalSearch=NexusGlobalSearchNavigation.shared
    @State private var keyboardVisible = false
    @State private var drawerMounted = false
    @State private var drawerOpeningDistance: CGFloat = 0
    @State private var drawerClosingDistance: CGFloat = 0
    @State private var drawerUnmountTask: Task<Void, Never>?
    @State private var drawerActionGate = NexusDrawerActionGate()
    @State private var nativeChatPushed = false
    @State private var nativeChatRootID = UUID()
    @GestureState private var openingGestureActive = false
    @GestureState private var closingGestureActive = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage("nexus.reduceMotion") private var reduceAppMotion = false
    @AppStorage("nexus.dockLabels") private var dockLabels = false
    @AppStorage("nexus.navigationMotion") private var navMotion = 1
    public init(model: AppModel) { self.model = model }

    public var body: some View {
        ZStack(alignment: .leading) {
            VStack(spacing:0) {
                pages.frame(maxWidth: .infinity,maxHeight:.infinity)
                    .scrollDismissesKeyboard(.interactively)
                    .onPreferenceChange(NexusNativeChatDepthKey.self) { nativeChatPushed = $0 }
                    .simultaneousGesture(drawerOpenGesture)
                #if os(iOS)
                if model.authenticated && !model.locked && !model.showLiveCall, let call = model.liveCall {
                    LiveCallPill(model: model, call: call)
                        .padding(.horizontal, NexusSpace.md).padding(.vertical, NexusSpace.xs)
                }
                #endif
                // The keyboard's safe-area transition owns the movement. Do not
                // start a second dock animation during an interactive drag.
                if !keyboardVisible { dock.transition(.identity) }
            }.background(NexusSharedBackdrop())
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(model.drawerOpen)
            .allowsHitTesting(!model.drawerOpen)
            if model.drawerOpen || drawerMounted {
                drawerLayer
                    .transition(.move(edge: .leading))
                    .zIndex(2)
                    // A partial edge preview/closing animation must not
                    // intercept touches or accessibility behind it.
                    .allowsHitTesting(model.drawerOpen)
                    .accessibilityHidden(!model.drawerOpen)
            }
        }
        .animation(drawerAnimation, value: model.drawerOpen)
        .onChange(of: model.drawerOpen) { open in
            drawerUnmountTask?.cancel()
            // The logical drawer can close via a row, Escape, outside tap
            // or swipe. Every path settles the same geometry and focus state.
            drawerOpeningDistance = 0
            drawerClosingDistance = 0
            if open {
                #if os(iOS)
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to:nil, from:nil, for:nil)
                #endif
                drawerActionGate.reset()
                drawerMounted = true
            } else {
                scheduleDrawerUnmount()
            }
        }
        .onChange(of: openingGestureActive) { active in
            if !active && drawerMounted && !model.drawerOpen { finishDrawerOpening(commit: false) }
        }
        .onChange(of: closingGestureActive) { active in
            if !active {
                drawerActionGate.end()
                if drawerClosingDistance != 0 { finishDrawerClosing(commit: false) }
            }
        }
        .task(id:model.showDSHWebHub) { model.openPendingStartupWebIfReady() }
        .onAppear {
            drawerMounted = model.drawerOpen
            drawerOpeningDistance = 0; drawerClosingDistance = 0
        }
        .onDisappear {
            drawerUnmountTask?.cancel()
            drawerActionGate.reset()
            drawerOpeningDistance = 0; drawerClosingDistance = 0
        }
        #if os(iOS)
        .fullScreenCover(item:$model.webSite) { site in
            if let page = model.mobile.pages[site] { MobileWebScreen(model:model,browser:page) }
        }
        .onReceive(NotificationCenter.default.publisher(for:UIResponder.keyboardWillChangeFrameNotification)) { updateKeyboardFrame($0, settled:false) }
        .onReceive(NotificationCenter.default.publisher(for:UIResponder.keyboardDidChangeFrameNotification)) { updateKeyboardFrame($0, settled:true) }
        // During drag dismissal a prospective hidden end frame is not yet a
        // committed dismissal; the user may cancel and pull the keyboard back.
        .onReceive(NotificationCenter.default.publisher(for:UIResponder.keyboardDidHideNotification)) { note in
            if isLocalKeyboard(note) { keyboardVisible = false }
        }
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
        .sheet(isPresented:$globalSearch.presented){NexusGlobalSearchView(model:model)}
        .onChange(of:model.cookie){_ in globalSearch.target=nil;globalSearch.presented=false}
        .onChange(of:model.serverURL){_ in globalSearch.target=nil;globalSearch.presented=false}
        .sheet(isPresented: $model.showSettings) {
            SettingsView(model: model)
        }
        .sheet(item: $model.pendingTarget) { target in
            TargetResolverView(model: model, target: target)
        }
    }
    #if os(iOS)
    private func isLocalKeyboard(_ notification:Notification)->Bool {
        (notification.userInfo?[UIResponder.keyboardIsLocalUserInfoKey] as? NSNumber)?.boolValue != false
    }
    private func updateKeyboardFrame(_ notification: Notification, settled:Bool) {
        guard isLocalKeyboard(notification),
              let value=notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue,
              let window=UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                  .filter({ $0.activationState == .foregroundActive })
                  .flatMap({ $0.windows }).first(where:{ $0.isKeyWindow }) else { return }
        let frame=window.convert(value.cgRectValue,from:window.screen.coordinateSpace)
        let occludes=NexusDockKeyboardPolicy.occludesBottom(keyboard:frame,bounds:window.bounds,bottomInset:window.safeAreaInsets.bottom)
        let visible=NexusDockKeyboardPolicy.visibility(previous:keyboardVisible,occludesBottom:occludes,settled:settled)
        if keyboardVisible != visible { keyboardVisible=visible }
    }
    #endif
    private var drawerMotionEnabled: Bool { !reduceMotion && !reduceAppMotion }
    private var drawerAnimation: Animation? { drawerMotionEnabled ? .easeOut(duration:NexusAppearanceValues.drawerSeconds(navMotion)) : nil }

    // Match the original ChatRootView edge gesture: only native agent/chat
    // pages, not QuickChat, feature hub, or the independent DSH web workspace.
    private var permitsEdgeOpen: Bool {
        // A pushed native screen owns its interactive back-swipe. The page-level
        // drawer must not steal that same left-edge gesture from NavigationStack.
        guard !nativeChatPushed, !model.drawerOpen, !model.showFeatureHub,
              model.selectedTab == .dot || model.selectedTab == .chat else { return false }
        #if os(iOS)
        if model.selectedTab == .chat && model.showDSHWebHub && model.selectedEngine == .dsh { return false }
        #endif
        return true
    }

    private var drawerOpenGesture: some Gesture {
        DragGesture(minimumDistance: 26, coordinateSpace: .global)
            .updating($openingGestureActive) { value, active, _ in
                active = permitsEdgeOpen && value.startLocation.x < 24
            }
            .onChanged { value in
                guard drawerMotionEnabled, permitsEdgeOpen else { return }
                let distance = NexusDrawerMotion.openingDistance(startX: Double(value.startLocation.x),
                    dx: Double(value.translation.width), dy: Double(value.translation.height))
                if distance > 0 || drawerOpeningDistance != 0 {
                    drawerUnmountTask?.cancel()
                    var transaction = Transaction(animation: nil)
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        drawerMounted = true
                        drawerOpeningDistance = CGFloat(distance)
                    }
                }
            }
            .onEnded { value in
                let commit = permitsEdgeOpen && NexusDrawerMotion.commitsOpening(startX: Double(value.startLocation.x),
                    dx: Double(value.translation.width), dy: Double(value.translation.height))
                finishDrawerOpening(commit: commit)
            }
    }

    private var drawerCloseGesture: some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .global)
            .updating($closingGestureActive) { _, active, _ in active = model.drawerOpen }
            .onChanged { value in
                guard model.drawerOpen else { return }
                // A simultaneous recognizer preserves vertical ScrollView
                // gestures but must never activate a menu under a horizontal drag.
                drawerActionGate.observe(dx: Double(value.translation.width), dy: Double(value.translation.height))
                guard drawerMotionEnabled else { return }
                let distance = NexusDrawerMotion.closingDistance(dx: Double(value.translation.width), dy: Double(value.translation.height))
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) { drawerClosingDistance = CGFloat(distance) }
            }
            .onEnded { value in
                drawerActionGate.observe(dx: Double(value.translation.width), dy: Double(value.translation.height))
                drawerActionGate.end()
                finishDrawerClosing(commit: model.drawerOpen && NexusDrawerMotion.commitsClosing(dx: Double(value.translation.width),
                    dy: Double(value.translation.height)))
            }
    }

    private func finishDrawerOpening(commit: Bool) {
        guard commit || drawerOpeningDistance != 0 || drawerMounted && !model.drawerOpen else { return }
        withAnimation(drawerAnimation) {
            if commit { model.drawerOpen = true }
            drawerOpeningDistance = 0
        }
        if !model.drawerOpen { scheduleDrawerUnmount() }
    }

    private func finishDrawerClosing(commit: Bool) {
        withAnimation(drawerAnimation) {
            if commit { model.drawerOpen = false }
            drawerClosingDistance = 0
        }
    }

    private func scheduleDrawerUnmount() {
        drawerUnmountTask?.cancel()
        guard !model.drawerOpen else { return }
        if !drawerMotionEnabled { drawerMounted = false; return }
        // Keep only the moving glass mounted while settling. The layer is
        // noninteractive as soon as the logical drawer state closes.
        let delay = UInt64((NexusAppearanceValues.drawerSeconds(navMotion) + 0.06) * 1_000_000_000)
        drawerUnmountTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled, !model.drawerOpen, drawerOpeningDistance == 0 else { return }
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) { drawerMounted = false }
        }
    }

    private var drawerLayer: some View {
        GeometryReader { geo in
            let width = min(dynamicTypeSize.isAccessibilitySize ? 420 : 354,
                            geo.size.width * (dynamicTypeSize.isAccessibilitySize ? 0.92 : 0.86))
            let progress = CGFloat(NexusDrawerMotion.progress(open: model.drawerOpen, width: Double(width),
                opening: Double(drawerOpeningDistance), closing: Double(drawerClosingDistance)))
            let exposedWidth = progress * width
            ZStack(alignment: .leading) {
                // Shade only the area OUTSIDE the drawer. The native glass
                // samples the undimmed live page beneath the moving panel.
                Color.black.opacity(0.32 * Double(progress))
                    .frame(width: max(0, geo.size.width - exposedWidth))
                    .ignoresSafeArea(edges: .vertical)
                    .onTapGesture {
                        if drawerActionGate.permits(drawerOpen:model.drawerOpen) { model.drawerOpen = false }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityHidden(true)
                ChatDrawer(model: model, allowAction: {
                    drawerActionGate.permits(drawerOpen: model.drawerOpen)
                })
                    .frame(width: width).frame(maxHeight: .infinity)
                    .background(Color.chatPaper)
                    .offset(x: exposedWidth - width)
                    .simultaneousGesture(drawerCloseGesture)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private var dockSelection: NexusDockDestination {
        #if os(iOS)
        if model.webSite != nil {return .dsh}
        #endif
        return NexusDockDestination.resolve(
            featureHub: model.showFeatureHub,
            auxiliaryTab: [.tasks, .devices, .projects].contains(model.selectedTab),
            quick: model.quick,
            dshChat: model.selectedTab == .chat && !model.quick,
            workbench: model.showNativeWorkbench
        )
    }
    private var dock: some View {
        NexusGlassDock(selection: dockSelection, showsLabels: dockLabels || dynamicTypeSize.isAccessibilitySize) { item in
            switch item {
            case .home:
                model.openShortConversation()
            case .agent:
                // The highlighted agent tab is also a route back to its real root.
                // A retained NavigationStack must not keep showing an old detail.
                if nativeChatPushed {
                    nativeChatRootID = UUID()
                    nativeChatPushed = false
                }
                model.showFeatureHub = false; model.showDSHWebHub = false; model.selectedTab = .dot
            case .dsh:
                model.openNativeWorkbench()
            case .features:
                model.openFeatureHub()
            }
        }
    }
    @ViewBuilder private var pages: some View {
        if model.showFeatureHub {
            NexusFeatureHub(model: model)
        } else {
            switch model.selectedTab {
            case .dot, .chat:
                if model.showNativeWorkbench { NexusWorkbenchView(model:model) }
                else if model.quick { QuickChat(model: model) }
                else { ChatRootView(model: model).id(nativeChatRootID) }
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
                            .accessibilityIdentifier("login.server")
                            .autocorrectionDisabled()
                            .onAppear { if !didLoad { server = model.serverURL; didLoad = true } }
                    }
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        Text("访问口令").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                        SecureField("口令", text: $password)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("login.password")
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
                    .accessibilityIdentifier("login.submit")
                    if let err = model.loginError {
                        Text(err).font(NexusFont.footnote).foregroundStyle(Color.nexusDanger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(NexusSpace.lg)
                // A plain login form on the same page paper, not another card.

                Text("口令与凭据只保存在本机 Keychain；服务端密钥不会返回客户端。")
                    .font(NexusFont.caption2)
                    .foregroundStyle(Color.nexusTextTertiary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, NexusSpace.xl)
        }
        .scrollDismissesKeyboard(.interactively)
        #if os(iOS)
        .scrollBounceBehavior(.always, axes:.vertical)
        #endif
        .background(NexusSharedBackdrop())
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
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 26) {
                    // One quiet hero; no personalized avatar, private content,
                    // oversized icon card, or duplicate lock control.
                    VStack(spacing: 16) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 29, weight: .medium))
                            .foregroundStyle(Color.nexusTextPrimary)
                            .frame(width: 76, height: 76)
                            .nexusControlGlass(radius: 38, interactive: false)
                            .accessibilityHidden(true)
                        VStack(spacing: 9) {
                            Text("天枢已锁定")
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(Color.nexusTextPrimary)
                                .accessibilityAddTraits(.isHeader)
                            Text(verifying ? "请在系统窗口完成验证。" : "使用 Face ID 或设备密码，继续你的工作。")
                                .font(NexusFont.callout)
                                .foregroundStyle(Color.nexusTextSecondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    VStack(spacing: 9) {
                        Button(action: verify) {
                            HStack(spacing: 10) {
                                if verifying {
                                    ProgressView().controlSize(.small)
                                        .tint(Color.nexusTextPrimary).accessibilityHidden(true)
                                } else {
                                    Image(systemName: "faceid")
                                        .font(.system(size: 21, weight: .medium))
                                        .accessibilityHidden(true)
                                }
                                Text(verifying ? "验证中…" : "解锁天枢")
                                    .font(NexusFont.headline)
                                    .multilineTextAlignment(.center)
                            }
                            .foregroundStyle(Color.nexusTextPrimary)
                            .padding(.horizontal, 22).padding(.vertical, 15)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .nexusControlGlass(radius: 28, tint: Color.nexusAccent.opacity(0.16))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(NexusPressStyle())
                        .disabled(verifying)
                        .accessibilityIdentifier("unlock.faceid")
                        .accessibilityHint("使用 Face ID 或设备密码")
                        Button("退出登录") { logout = true }
                            .font(NexusFont.footnote.weight(.medium))
                            .foregroundStyle(Color.nexusTextSecondary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                            .buttonStyle(NexusPressStyle())
                            .confirmationDialog("退出天枢？", isPresented: $logout) {
                                Button("退出登录", role: .destructive) { Task { await model.logout() } }
                            }
                    }.frame(maxWidth: 300)
                }
                .frame(maxWidth: 360)
                .padding(.horizontal, NexusSpace.xl)
                .frame(maxWidth: .infinity,
                       minHeight: max(0, geometry.size.height - 48),
                       alignment: .center)
                .padding(.vertical, 24)
            }
            .modifier(NexusUnlockScrollBounce())
        }
        .background { NexusSharedBackdrop() }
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
            ToolbarItemGroup(placement: .primaryAction) {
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

// Preserve native bounce tuning where the SDK supports it. Older macOS hosts
// keep their standard ScrollView behavior and all unlock controls.
private struct NexusUnlockScrollBounce: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 16.4, macOS 13.3, *) {
            content.scrollBounceBehavior(.basedOnSize)
        } else {
            content
        }
    }
}
