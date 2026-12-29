import Foundation
import SwiftUI
import LocalAuthentication
import CryptoKit

public struct ActionResult {
    public var ok: Bool
    public var message: String?
    public var needsUnlock: Bool
    public static func success(_ message: String? = nil) -> ActionResult { ActionResult(ok: true, message: message, needsUnlock: false) }
    public static func failure(_ message: String, needsUnlock: Bool = false) -> ActionResult { ActionResult(ok: false, message: message, needsUnlock: needsUnlock) }
}

/// Storage includes only a digest of the authenticated origin, not credentials.
enum NexusTaskEventCursor {
    static func scope(server: String, cookie: String?) -> String? {
        guard let cookie, !cookie.isEmpty else { return nil }
        let value = SHA256.hash(data: Data((server + "\u{0}" + cookie).utf8))
        return value.map { String(format: "%02x", $0) }.joined()
    }

    private static let storageKey = "nexus.eventCursor.v1"
    static func restored(server: String, cookie: String?, defaults: UserDefaults = .standard) -> Int? {
        guard let key = scope(server: server, cookie: cookie),
              let saved = defaults.dictionary(forKey: storageKey), saved["scope"] as? String == key,
              let seq = saved["seq"] as? Int, seq >= 0 else { return nil }
        return seq
    }

    static func store(_ sequence: Int, server: String, cookie: String?, defaults: UserDefaults = .standard) {
        guard let key = scope(server: server, cookie: cookie) else { return }
        // A single record: never pair a new origin with an old sequence after interruption.
        defaults.set(["scope": key, "seq": max(0, sequence)], forKey: storageKey)
    }
    static func invalidate(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: storageKey)
    }

    static func resetSequence(_ data: Data) -> Int? {
        struct Receipt: Decodable {
            let reason: String
            let available_from: Int
            let refresh_snapshot: Bool
        }
        guard let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
              ["cursor_ahead", "retention_gap"].contains(receipt.reason), receipt.refresh_snapshot,
              receipt.available_from >= 0 else { return nil }
        return receipt.available_from > 0 ? receipt.available_from - 1 : 0
    }

    static func accept(id: String?, decodedSequence: Int, after: Int) -> Bool {
        guard let id, let sequence = Int(id), sequence > 0 else { return false }
        return sequence == decodedSequence && sequence > after
    }
}

/// Owner-specific defaults may be injected into an unsigned IPA locally before signing.
enum NexusBundledDefaults {
    static func validatedServer(_ value: String?) -> String? {
        guard let value, let parts = URLComponents(string: value),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else { return nil }
        return parts.url?.absoluteString
    }
    static var server: String {
        validatedServer(Bundle.main.object(forInfoDictionaryKey: "NexusDefaultServerURL") as? String)
        ?? "https://nexus.example.invalid/nexus"
    }
    static var bio: String {
        Bundle.main.object(forInfoDictionaryKey: "NexusDefaultProfileBio") as? String
        ?? "请用简体中文直接回答，区分事实、推测和未验证的内容。"
    }
}

@MainActor
public final class AppModel: ObservableObject {
    // MARK: 连接与认证
    @Published public var serverURL: String { didSet {
        if oldValue != serverURL { invalidateEventIdentity(); versionInfo = nil; backendReceipt = nil; NexusPersonaContract.revoke(); projectsV2=[]; projectDetails=[:]; projectsV2Error=nil }
    } }
    @Published public var cookie: String? { didSet { if oldValue != cookie { invalidateEventIdentity(); NexusPersonaContract.revoke(); projectsV2=[]; projectDetails=[:]; projectsV2Error=nil } } }
    @Published public var csrf: String?
    @Published public var authenticated = false
    @Published public var booting = true
    @Published public var loginError: String?
    @Published public var loginBusy = false

    // MARK: 导航 / 全局弹层
    var personalContext:String {
        let bio = UserDefaults.standard.string(forKey:"personal.bio") ?? NexusBundledDefaults.bio
        return bio
    }
    var quickStore = QuickStore()
    @Published var repos = [SourceRepo]()
    @Published var repoContext = ""
    @Published var quick = false
    @Published var showNativeWorkbench = false
    @Published var nativeWorkbenchInitialAgent:String?
    func openShortConversation() {
        nativeWorkbenchInitialAgent=nil
        drawerOpen = false; showFeatureHub = false; showDSHWebHub = false
        selectedTab = .dot; quick = true
    }
    func openFeatureHub() {
        nativeWorkbenchInitialAgent=nil
        drawerOpen=false;showNativeWorkbench=false;showDSHWebHub=false;showFeatureHub=true
    }
    /// Both the third dock button and the Agent sidebar row enter this one
    /// native workspace. A contextual original-site cover leaves it mounted.
    func openNativeWorkbench(agent:String?=nil) {
        drawerOpen=false;showFeatureHub=false;showDSHWebHub=false
        if showNativeWorkbench && selectedTab == .chat {
            if let agent { nativeWorkbenchInitialAgent=agent }
            return
        }
        selectedTab = .chat
        nativeWorkbenchInitialAgent=agent
        showNativeWorkbench=true
    }
    func closeNativeWorkbench() {
        guard showNativeWorkbench else{return}
        drawerOpen=false;showDSHWebHub=false;showFeatureHub=false
        nativeWorkbenchInitialAgent=nil
        selectedTab = .dot
    }
    @Published var dotRoute = RouteChoice()
    var dotJob: Task<Void,Never>?
    var providerTurns = [String: UUID]()
    @Published var showDSHWebHub = false
    #if os(iOS)
    @Published var liveCall: LiveCallController?
    @Published var showLiveCall = false

    /// One explicitly started call per authenticated model, independent of
    /// which native page is currently visible. Starting from another entry
    /// resumes the existing call, never opens a second microphone.
    func beginLiveCall(mode: String = "dot", provider: String = "") {
        guard authenticated, !locked, ["dot", "quick", "provider"].contains(mode) else { return }
        if let existing = liveCall, existing.active {
            if existing.mode != mode || existing.provider != provider {
                existing.notice = "已有进行中的通话。请先挂断，才能开始另一路。"
            }
            resumeLiveCall()
            return
        }
        guard liveCallPrivacyPermits(mode: mode, provider: provider) else { return }
        guard mode != "quick" || !quickStore.model.isEmpty,
              mode != "provider" || !provider.isEmpty else { return }
        let call = LiveCallController(model: self, mode: mode, provider: provider)
        call.onEnded = { [weak self] id in
            guard let self, self.liveCall?.id == id else { return }
            self.showLiveCall = false
            self.liveCall = nil
        }
        liveCall = call
        call.start()
        if call.active { showLiveCall = true }
        else { liveCall = nil; showLiveCall = false }
    }

    private func liveCallPrivacyPermits(mode: String, provider: String) -> Bool {
        switch mode {
        case "dot": return chatPrivacyPermits("hermes", dotSessionId)
        case "quick": return chatPrivacyPermits("quick", quickStore.current.id.uuidString)
        case "provider": return chatPrivacyPermits("provider:" + provider, providerCurrentSession[provider])
        default: return false
        }
    }

    func minimizeLiveCall() {
        liveCall?.minimize()
        showLiveCall = false
    }

    func resumeLiveCall() {
        guard authenticated, !locked, let call = liveCall, call.active, !call.inBackground else { return }
        guard liveCallPrivacyPermits(mode: call.mode, provider: call.provider) else { endLiveCall(); return }
        call.resume()
        showLiveCall = true
    }

    func endLiveCall() {
        liveCall?.end()
        showLiveCall = false
        liveCall = nil
    }

    func handleLiveCallScene(_ phase: ScenePhase) {
        if phase == .background {
            // The full-screen sheet must never cover Face ID when returning.
            // An explicitly permitted background call itself may persist.
            showLiveCall = false
        }
        liveCall?.sceneChanged(phase)
    }

    let mobile = MobileLibrary()
    var pendingMobile:MobileSite?
    @Published var webSite:MobileSite?
    func openWeb(_ site:MobileSite) {
        drawerOpen = false
        Haptics.tick()
        webSite = site
    }
    #endif
    @Published var dotRun = UUID()
    @Published var dotCompletionStamp: Date?
    private var deferredLaunchLink: NexusDeferredLaunchLink?
    @Published var dotSteps = [String]()
    @Published var dotStepTextOffsets = [Int]()
    @Published var dotLiveToolEvents:[ProviderPublicReceipt.ToolEvent]=[]
    @Published public var selectedTab: NexusTab = .dot { didSet { quick = false; showNativeWorkbench = false } }
    public func openDSHWebHub() {
        openDSHWebHub(agent:nil)
    }
    func openDSHWebHub(agent:String?) {
        guard authenticated,!locked else{return}
        drawerOpen=false;showDSHWebHub=false
        #if os(iOS)
        guard webSite==nil else{return}
        // Keep the underlying Dot/short/feature route intact while the existing
        // three-site browser is presented. Its close button returns to that route.
        openWeb(MobileSite.workbenchSite(agent:agent) ?? MobileWorkspaceLastSite.last)
        #else
        // The retained iOS browser has no desktop counterpart.
        openNativeWorkbench(agent:agent)
        #endif
    }
    /// Explicit DSH startup preference, once the authenticated root is mounted.
    /// Any deferred deep link takes precedence over this optional preference.
    func openPendingStartupWebIfReady() {
        guard showDSHWebHub,authenticated,!locked,!booting,deferredLaunchLink==nil else{return}
        openDSHWebHub()
    }
    func openNode(_ node: ChatEngine) {
        showDSHWebHub = false
        drawerOpen = false
        showFeatureHub = false
        selectedTab = .chat
        selectedEngine = node
        Task { await onChatAppear() }
    }
    @Published var drawerOpen = false
    @Published var showFeatureHub = false
    @Published var showEngines = false
    @Published var showChatHistory = false
    #if os(iOS)
    #endif

    @Published public var showOpsCenter = false
    @Published public var showSettings = false
    @Published public var pendingTarget: NexusTarget?
    @Published public var opsFocus: OpsCenterSection?
    @Published public var highlightedNotificationId: String?

    // MARK: 全局数据
    @Published public var agents: [Agent] = []
    @Published public var devices: [DeviceItem] = []
    @Published public var notifications: [NotifItem] = []
    @Published public var unread = 0
    @Published public var attention: [AttentionItem] = []
    @Published public var attentionQuiet = false
    @Published public var incidents: [Incident] = []
    @Published public var opsQuiet = false
    @Published public var opsError: String?
    @Published public var versionInfo: VersionInfo?
    @Published public var backendReceipt: BackendReceipt?
    @Published public var events: [TaskEvent] = []
    @Published public var lastEventSeq: Int
    @Published public var eventConnected = false
    /// Replays after a cursor gap and a different authenticated origin cannot
    /// deliver terminal notifications against a previous observation epoch.
    @Published public private(set) var eventHistoryGeneration = UUID()

    // MARK: 任务 v2 / 工程 v2
    @Published public var tasksV2: TasksV2Response?
    @Published public var tasksV2Error: String?
    @Published public var projectsV2: [ProjectV2] = []
    @Published public var projectsV2Error: String?
    @Published public var projectDetails: [String: ProjectV2Detail] = [:]

    // MARK: Dot
    @Published public var dotStatus: DotStatus?
    @Published public var dotBriefing: DotBriefing?
    @Published public var dotMemory: DotMemory?
    var dotPhotoSlotIDs:[UUID]=[]
    @Published var dotPhotos: [Data] = [] {didSet {dotPhotoSlotIDs=NexusDraftImageSlot.keys(old:oldValue,oldKeys:dotPhotoSlotIDs,new:dotPhotos)}}
    @Published var dotFiles: [PendingAttachment] = []
    @Published var dotPreparing = false
    @Published public var dotLoaded = false
    @Published public var dotError: String?
    @Published public var dotSessionId: String?
    @Published public var dotMessages: [ChatMessage] = []
    @Published public var dotStreaming = false
    @Published public var dotPendingText = ""
    @Published public var dotPendingStatus = ""
    var dotDraftEpoch=UUID()
    @Published public var dotDraft = "" {didSet {if oldValue != dotDraft {dotDraftEpoch=UUID()}}}
    var dotDraftScope:String?
    var legacyDraftScopes:[String:String]=[:]
    @Published var legacyUnconfirmedDrafts:[String:String]=[:]
    var legacyDraftEpochs:[String:UUID]=[:]
    var legacySendTurns:[String:UUID]=[:]
    @Published var legacyPreparing:Set<String> = []
    @Published public var dotRefreshing = false

    // MARK: 供应商 / 模型对话
    @Published public var providers: [Provider] = []
    @Published public var providerPresets: [String] = []
    @Published public var providersError: String?
    @Published public var providerSessions: [String: [ChatSessionInfo]] = [:]
    @Published public var providerCurrentSession: [String: String] = [:]
    @Published public var providerMessages: [String: [ChatMessage]] = [:]
    @Published public var providerStreaming: [String: Bool] = [:]
    @Published public var providerPendingText: [String: String] = [:]
    @Published public var providerPendingStatus: [String: String] = [:]
    @Published var providerLiveTools:[String:NexusLiveToolLog]=[:]
    @Published public var providerDrafts: [String: String] = [:]
    @Published public var providerError: String?
    @Published public var providerUsage: [String: ChatUsage] = [:]

    // MARK: 旧版智能体会话（Hermes / DSH）
    @Published public var chatSessions: [String: [SessionItem]] = [:]
    @Published public var currentSessionId: [String: String] = [:]
    @Published public var messages: [String: [ChatMessage]] = ["hermes": [], "dsh": []]
    @Published public var streaming: [String: Bool] = ["hermes": false, "dsh": false]
    @Published public var pendingText: [String: String] = [:]
    @Published public var pendingStatus: [String: String] = [:]
    @Published var legacyLiveTools:[String:NexusLiveToolLog]=[:]
    @Published public var drafts: [String: String] = [:] {didSet {
        for key in Set(oldValue.keys).union(drafts.keys) where oldValue[key] != drafts[key] {legacyDraftEpochs[key]=UUID()}
    }}
    @Published public var chatError: String?
    @Published public var attachments: [String: [AttachmentItem]] = [:]
    @Published public var sessionOverlay: [String: SessionOverlayItem] = [:]
    @Published public var showArchivedSessions = false
    @Published public var sessionSort = "updated"

    // MARK: 引擎
    @Published public var selectedEngine: ChatEngine
    @Published public var chatLoadedEngines: Set<ChatEngine> = []

    // MARK: DSH Server
    @Published public var dshStatus: DshStatus?
    @Published public var dshWorkspaces: [WorkspaceItem] = []
    @Published public var dshModels: DshModelsResponse?
    @Published public var dshSessionConfigs: [String: DshSessionConfig] = [:]
    @Published public var dshSchedules: [DshScheduleItem] = []
    @Published public var dshUsage: [String: JSONValue] = [:]
    @Published public var dshDeliverables: [String: [TaskResultV2]] = [:]
    @Published public var dshErrors: [String: String] = [:]
    @Published public var dshLoading = false

    // MARK: DSH Mac
    @Published public var macStatus: MacStatus?
    @Published public var macWorkspaces: [MacWorkspace] = []
    @Published public var macSessions: [MacSessionItem] = []
    @Published public var macTasks: [MacTaskItem] = []
    @Published public var macTaskDetails: [String: MacTaskDetail] = [:]
    @Published public var macSchedules: [MacScheduleItem] = []
    @Published public var macModels: MacModelsResponse?
    @Published public var macError: String?
    @Published public var macErrors: [String: String] = [:]
    @Published public var macNote: String?
    @Published public var macNewTaskPrompt = ""
    @Published public var macNewTaskCwd = ""
    @Published public var macNewTaskSessionId: String?
    @Published public var macCreatingTask = false
    @Published public var macLoading = false

    // MARK: Codex
    @Published public var codexStatus: CodexStatus?
    @Published public var codexSessions: [CodexSessionItem] = []
    @Published public var codexCurrentSessionId: String?
    @Published public var codexMessages: [ChatMessage] = []
    @Published public var codexActivities: [JSONValue] = []
    @Published public var codexStreaming = false
    @Published public var codexPendingText = ""
    @Published public var codexPendingStatus = ""
    @Published public var codexDraft = ""
    @Published public var codexError: String?
    @Published public var codexBusy = false

    // MARK: 原生能力
    @Published public var biometricEnabled: Bool
    @Published public var locked = false
    @Published public var biometricAvailable = false
    @Published public var elevatedRemaining = 0

    public nonisolated static let observedAppVersion = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String
    public nonisolated static let appVersion = observedAppVersion ?? "0.9.0"
    public nonisolated static let appBuild = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String
    private var eventTask: Task<Void, Never>?
    private var eventStreamGeneration = UUID()
    private var eventAuthorizedServer: String?
    private var eventAuthorizedCookie: String?
    private var eventCursorKnown: Bool
    private var lastEventRefresh: Date = .distantPast
    private var eventRefreshScheduled = false

    public init() {
        let saved = UserDefaults.standard.string(forKey: "nexus.serverURL")
        let initialServer = saved ?? NexusBundledDefaults.server
        let initialCookie = KeychainStore.load(key: "session_cookie")
        self.serverURL = initialServer
        self.cookie = initialCookie
        self.csrf = KeychainStore.load(key: "csrf")
        let restoredCursor = NexusTaskEventCursor.restored(server: initialServer, cookie: initialCookie)
        self.lastEventSeq = restoredCursor ?? 0
        self.eventCursorKnown = restoredCursor != nil
        self.biometricEnabled = UserDefaults.standard.bool(forKey: "nexus.biometric")
        if let key = UserDefaults.standard.string(forKey: "nexus.selectedEngine"), let engine = ChatEngine(storageKey: key) {
            self.selectedEngine = engine
        } else {
            self.selectedEngine = .provider("deepseek")
        }
        for a in ["hermes", "dsh"] {
            if let d=UserDefaults.standard.string(forKey:"nexus.draft.\(a)"),!d.isEmpty {legacyUnconfirmedDrafts[a]=d}
        }
        applyStartupDestination()
    }

    public var client: APIClient {
        let url = URL(string: serverURL.trimmingCharacters(in: .whitespacesAndNewlines)) ?? URL(string: NexusBundledDefaults.server)!
        return APIClient(baseURL: url, cookie: cookie, csrf: csrf)
    }

    public func agent(_ id: String) -> Agent? { agents.first { $0.id == id } }
    public func agentName(_ id: String) -> String {
        let known: [String: String] = ["hermes": "Hermes", "dsh": "DSH Server", "dsh-mac": "DSH Mac", "codex": "Codex", "zero": "Zero", "ops": "运维"]
        if let n = agent(id)?.displayName, !n.isEmpty { return n }
        return known[id] ?? (id.isEmpty ? "未获取到" : id)
    }

    public func provider(_ id: String) -> Provider? { providers.first { $0.id == id } }
    public func providerName(_ id: String) -> String { provider(id)?.name ?? id }

    public var selectedProviderId: String? {
        if case .provider(let id) = selectedEngine { return id }
        return nil
    }

    // MARK: 本机启动导航（不发送消息，不请求额外权限）
    private func applyStartupDestination() {
        let defaults = UserDefaults.standard
        let destination = NexusStartupDestination.resolve(defaults.string(forKey: NexusStartupDestination.key),
                                                          legacyDot: defaults.bool(forKey: "startDot"))
        showFeatureHub = false; showDSHWebHub = false
        selectedTab = .dot; quick = false
        switch destination {
        case .home: quick = true
        case .dot: break
        case .hermes: selectedTab = .chat; selectedEngine = .hermes
        case .dsh: selectedEngine = .dsh;openNativeWorkbench(agent:"dsh")
        case .dshMac: selectedEngine = .dshmac;openNativeWorkbench(agent:"dsh-mac")
        case .codex: selectedEngine = .codex;openNativeWorkbench(agent:"codex")
        case .provider(let id): selectedTab = .chat; selectedEngine = .provider(id)
        case .lastEngine:
            if let saved = defaults.string(forKey: "nexus.selectedEngine"), let value = ChatEngine(storageKey: saved) {
                selectedTab = .chat; selectedEngine = value
                switch value {
                case .dsh: openNativeWorkbench(agent:"dsh")
                case .dshmac: openNativeWorkbench(agent:"dsh-mac")
                case .codex: openNativeWorkbench(agent:"codex")
                case .hermes: openNativeWorkbench(agent:"hermes")
                default: break
                }
            }
        case .tasks: selectedTab = .tasks
        case .projects: selectedTab = .projects
        case .devices: selectedTab = .devices
        case .features: showFeatureHub = true
        }
    }

    /// A valid explicit deep link always takes precedence over the startup
    /// preference; wait for existing auth and global lock before routing.
    @discardableResult private func consumeDeferredLaunchLink() -> Bool {
        guard authenticated, !locked, !booting, let saved = deferredLaunchLink else { return false }
        deferredLaunchLink = nil
        guard saved.ready(authenticated: authenticated, locked: locked, booting: booting, currentServer: serverURL) else { return false }
        showDSHWebHub=false // a valid explicit launch route wins over startup web preference
        handleDeepLink(saved.url)
        return true
    }

    // MARK: 启动与认证
    public func onAppear() async {
        if booting { await bootstrap() }
    }

    public func bootstrap() async {
        defer { booting = false }
        guard let bootstrapCookie = cookie else { return }
        let origin = serverURL
        do {
            let me: MeResponse = try await client.decode(MeResponse.self, path: "api/me")
            guard serverURL == origin, cookie == bootstrapCookie else { return }
            if me.authenticated == true {
                eventAuthorizedServer = origin; eventAuthorizedCookie = bootstrapCookie
                csrf = me.csrf
                if let csrf { KeychainStore.save(csrf, key: "csrf") }
                elevatedRemaining = me.elevated_remaining ?? 0
                authenticated = true
                if biometricEnabled {
                    biometricAvailable = checkBiometric()
                    locked = true
                }
                booting = false
                startEventStream()
                await refreshAll()
                if !consumeDeferredLaunchLink(), selectedTab == .chat && !locked { await onChatAppear() }
            } else {
                clearCredentials()
            }
        } catch {
            // 网络异常时保留 Keychain 凭据；过期的请求也不能关闭新登录。
            if serverURL == origin, cookie == bootstrapCookie { authenticated = false }
        }
    }

    public func login(password: String) async {
        loginBusy = true; loginError = nil
        defer { loginBusy = false }
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "https" else {
            loginError = "必须使用 HTTPS 服务器入口"
            return
        }
        do {
            let r = try await APIClient.login(baseURL: url, password: password)
            guard serverURL.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else { return }
            cookie = r.cookie; csrf = r.csrf
            eventAuthorizedServer = serverURL; eventAuthorizedCookie = r.cookie
            KeychainStore.save(r.cookie, key: "session_cookie")
            KeychainStore.save(r.csrf, key: "csrf")
            UserDefaults.standard.set(trimmed, forKey: "nexus.serverURL")
            if let pending = deferredLaunchLink, !pending.matches(trimmed) { deferredLaunchLink = nil }
            if deferredLaunchLink == nil { applyStartupDestination() }
            authenticated = true
            biometricAvailable = checkBiometric()
            if biometricEnabled { locked = true }
            startEventStream()
            await refreshAll()
            if !consumeDeferredLaunchLink(), selectedTab == .chat && !locked { await onChatAppear() }
        } catch {
            loginError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func logout() async {
        deferredLaunchLink = nil
        #if os(iOS)
        endLiveCall()
        #endif
        invalidateEventIdentity()
        await client.logout()
        #if os(iOS)
        #endif
        clearCredentials()
    }

    public func clearCredentials() {
        NexusRemoteConfigStore.shared.reset()
        relockNativeChats()
        NexusChatPrivacy.shared.clearDrafts()
        #if os(iOS)
        liveCall?.end(reason: "认证失效", stopRemote: false)
        liveCall = nil; showLiveCall = false
        #endif
        NexusReplyReader.shared.stop()
        drawerOpen = false
        showFeatureHub = false
        showEngines = false
        showChatHistory = false
        selectedTab = .dot
        nativeWorkbenchInitialAgent=nil
        #if os(iOS)
        #endif
        #if os(iOS)
        webSite = nil; pendingMobile = nil; mobile.clear()
        #endif
        cookie = nil; csrf = nil; authenticated = false; locked = false
        KeychainStore.delete(key: "session_cookie")
        KeychainStore.delete(key: "csrf")
        agents = []; devices = []; notifications = []; unread = 0; versionInfo = nil; backendReceipt = nil
        attention = []; attentionQuiet = false; incidents = []; opsQuiet = false; opsError = nil
        tasksV2 = nil; tasksV2Error = nil; projectsV2 = []; projectsV2Error = nil; projectDetails = [:]
        dotPhotos = []; dotFiles = []; dotPreparing = false
        dotStatus = nil; dotBriefing = nil; dotMemory = nil; dotLoaded = false; dotError = nil
        dotJob?.cancel(); dotJob = nil; dotRun = UUID(); dotCompletionStamp = nil; providerTurns.removeAll(); showDSHWebHub = false
        dotSessionId = nil; dotMessages = []; dotSteps=[]; dotStepTextOffsets=[]; dotLiveToolEvents=[]; dotStreaming = false; dotPendingText = ""; dotPendingStatus = ""; dotDraft = ""
        dotDraftEpoch=UUID();dotDraftScope=nil;drafts=[:];legacyDraftScopes=[:];legacyDraftEpochs=[:];legacySendTurns=[:];legacyPreparing=[];legacyUnconfirmedDrafts=[:]
        providers = []; providerPresets = []; providersError = nil
        quickStore.run = UUID(); quickStore = QuickStore(); quick = !UserDefaults.standard.bool(forKey:"startDot")
        repos = []; repoContext = ""; dotRoute = RouteChoice()
        providerSessions = [:]; providerCurrentSession = [:]; providerMessages = [:]; providerStreaming = [:]
        providerPendingText = [:]; providerPendingStatus = [:]; providerLiveTools=[:]; providerDrafts = [:]; providerError = nil; providerUsage = [:]
        chatSessions = [:]; currentSessionId = [:]; messages = ["hermes": [], "dsh": []]
        streaming = ["hermes": false, "dsh": false]; pendingText = [:]; pendingStatus = [:]; legacyLiveTools=[:]
        attachments = [:]; sessionOverlay = [:]; chatError = nil; chatLoadedEngines = []
        dshStatus = nil; dshWorkspaces = []; dshModels = nil; dshSessionConfigs = [:]; dshSchedules = []
        dshUsage = [:]; dshDeliverables = [:]; dshErrors = [:]; dshLoading = false
        macStatus = nil; macWorkspaces = []; macSessions = []; macTasks = []; macTaskDetails = [:]
        macSchedules = []; macModels = nil; macError = nil; macErrors = [:]; macNote = nil; macLoading = false
        codexStatus = nil; codexSessions = []; codexCurrentSessionId = nil; codexMessages = []; codexActivities = []
        codexStreaming = false; codexPendingText = ""; codexPendingStatus = ""; codexDraft = ""; codexError = nil
        pendingTarget = nil; showOpsCenter = false; showSettings = false
    }

    public func handleUnauthorized() {
        if authenticated {
            eventTask?.cancel(); eventTask = nil
            clearCredentials()
            loginError = "登录已失效，请重新登录"
        }
    }

    // MARK: 统一请求辅助
    public func jsonBody(_ payload: [String: Any]) -> Data? {
        try? JSONSerialization.data(withJSONObject: payload)
    }

    public func decode<T: Decodable>(_ type: T.Type, path: String, method: String = "GET", payload: [String: Any]? = nil) async throws -> T {
        let body = payload.flatMap { jsonBody($0) }
        do {
            return try await client.decode(type, path: path, method: method, body: body)
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            throw e
        }
    }

    public func performAction(path: String, payload: [String: Any]) async -> ActionResult {
        do {
            let (data, _) = try await client.raw(path, method: "POST", body: jsonBody(payload))
            var msg: String?
            if let v = try? JSONDecoder().decode(JSONValue.self, from: data) {
                let keys = ["output", "result", "detail", "message"]
                for k in keys {
                    if let s = v[k]?.stringValue, !s.isEmpty { msg = s; break }
                }
                if msg == nil, let objs = v["result"]?.objectValue {
                    msg = objs.map { "\($0.key): \($0.value.displayText)" }.sorted().joined(separator: "；")
                }
            }
            await refreshNotifications()
            await refreshOpsCenter()
            return .success(msg)
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            return .failure(e.errorDescription ?? "操作失败", needsUnlock: e.isElevationRequired)
        } catch {
            return .failure((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    // MARK: 全局刷新
    public func refreshAll() async {
        if authenticated && cookie != nil { NexusRemoteConfigStore.shared.start(client: client) }
        #if os(iOS)
        if authenticated && !locked {
            NexusUIResponsivenessMonitor.shared.start { [weak self] in
                guard let self, self.authenticated, !self.locked else { return nil }
                return self.client
            }
        }
        #endif
        let versionServer = serverURL, versionCookie = cookie
        async let a = fetchAgents()
        async let d = fetchDevicesLegacy()
        async let n = fetchNotifications()
        async let v = fetchVersion()
        async let t = fetchTasksV2()
        async let p = fetchProjectsV2()
        async let pr = fetchProviders()
        async let dot: Void = fetchDot()
        let (aa, dd, nn) = await (a, d, n)
        let (vv, tt, pp, ppr, _) = await (v, t, p, pr, dot)
        agents = aa
        devices = dd
        if let nn {
            let items = nn.items ?? []
            notifications = items
            if let u = nn.unread {
                unread = u
            } else {
                unread = items.filter { $0.unread == true }.count
            }
        }
        if serverURL == versionServer && cookie == versionCookie { versionInfo = vv }
        tasksV2 = tt.value
        tasksV2Error = tt.error
        if authenticated && !locked && serverURL == versionServer && cookie == versionCookie {
            projectsV2 = pp.value
            projectsV2Error = pp.error
        }
        providers = ppr.value
        if let err = ppr.error { providersError = err } else { providersError = nil }
        _ = await refreshOpsCenter()
    }

    private func fetchAgents() async -> [Agent] {
        do {
            let r: AgentsResponse = try await client.decode(AgentsResponse.self, path: "api/agents")
            return r.agents ?? []
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            return agents
        } catch { return agents }
    }

    private func fetchDevicesLegacy() async -> [DeviceItem] {
        do {
            let r: DevicesResponse = try await client.decode(DevicesResponse.self, path: "api/devices")
            return r.devices ?? []
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            return devices
        } catch { return devices }
    }

    private func fetchNotifications() async -> NotifResponse? {
        do { return try await client.decode(NotifResponse.self, path: "api/notifications") }
        catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            return nil
        } catch { return nil }
    }

    private func fetchVersion() async -> VersionInfo? {
        do { return try await client.decode(VersionInfo.self, path: "api/version") } catch { return nil }
    }

    public func refreshAgents() async { agents = await fetchAgents() }
    public func refreshDevicesLegacy() async { devices = await fetchDevicesLegacy() }
    private func fetchBackendReceipt() async -> BackendReceipt? {
        do { return try await client.decode(BackendReceipt.self, path: "api/nexus/backend-receipt") } catch { return nil }
    }
    public func refreshVersion() async {
        let versionServer = serverURL, versionCookie = cookie
        async let info = fetchVersion()
        async let receipt = fetchBackendReceipt()
        let (observed, running) = await (info, receipt)
        guard serverURL == versionServer && cookie == versionCookie else { return }
        versionInfo = observed
        backendReceipt = running
    }

    public func refreshNotifications() async {
        if let n = await fetchNotifications() {
            notifications = n.items ?? []
            unread = n.unread ?? notifications.filter { $0.unread == true }.count
        }
    }
    public func refreshAllNotifications() async { await refreshNotifications() }

    public func markRead(_ id: String) async {
        guard !id.isEmpty else { return }
        _ = try? await client.raw("api/notifications/read", method: "POST", body: jsonBody(["ids": [id]]))
        await refreshNotifications()
    }
    public func markAllRead() async {
        _ = try? await client.raw("api/notifications/read", method: "POST", body: jsonBody(["all": true]))
        await refreshNotifications()
    }

    // MARK: 运维 / 消息中心
    @discardableResult
    public func refreshOpsCenter() async -> String? {
        var errs: [String] = []
        do {
            let r: IncidentsResponse = try await client.decode(IncidentsResponse.self, path: "api/ops/incidents")
            incidents = r.incidents ?? []
            opsQuiet = r.quiet == true
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            else { errs.append("太医事件：\(e.errorDescription ?? "读取失败")") }
        } catch { errs.append("太医事件：读取失败") }
        do {
            let r: AttentionResponse = try await client.decode(AttentionResponse.self, path: "api/attention")
            attention = r.items ?? []
            attentionQuiet = r.quiet == true
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            else { errs.append("关注项：\(e.errorDescription ?? "读取失败")") }
        } catch { errs.append("关注项：读取失败") }
        opsError = errs.isEmpty ? nil : errs.joined(separator: "；")
        return opsError
    }

    public func resolveIncident(id: String, note: String) async -> ActionResult {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure("请填写处理备注") }
        let enc = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let r = await performAction(path: "api/ops/incidents/\(enc)/resolve", payload: ["note": trimmed, "confirm": true])
        if r.ok { await refreshOpsCenter() }
        return r
    }

    // MARK: 目标跳转 / 通知
    public func presentOps(_ section: OpsCenterSection = .attention) {
        opsFocus = section
        showOpsCenter = true
    }

    public func openTarget(_ target: NexusTarget) {
        showFeatureHub = false
        switch target.type {
        case "message", "notification":
            highlightedNotificationId = target.id
            opsFocus = .messages
            showOpsCenter = true
        case "incident":
            opsFocus = .attention
            showOpsCenter = true
        case "session", "chat":
            Task { await openSessionTarget(target) }
        default:
            if target.type == "device" { selectedTab = .devices }
            if target.type == "project" { selectedTab = .projects }
            if target.type == "task" { selectedTab = .tasks }
            pendingTarget = target
        }
    }

    public func openSessionTarget(_ target: NexusTarget) async {
        let agent = target.agent ?? "hermes"
        selectedTab = .chat
        switch agent {
        case "hermes", "dot":
            await selectEngine(.hermes)
            await selectSession("hermes", target.id)
        case "dsh":
            await selectEngine(.dsh)
            await selectSession("dsh", target.id)
        case "codex":
            await selectEngine(.codex)
            await selectCodexSession(target.id)
        case "dsh-mac":
            await selectEngine(.dshmac)
        default:
            if agent.hasPrefix("provider:") {
                let pid = String(agent.dropFirst("provider:".count))
                await selectEngine(.provider(pid))
                await selectProviderSession(pid, target.id)
            } else if providers.contains(where: { $0.id == agent }) {
                await selectEngine(.provider(agent))
                await selectProviderSession(agent, target.id)
            }
        }
    }

    public func openNotification(_ n: NotifItem) async {
        await markRead(n.id)
        if let target = nexusTargetForNotification(n) {
            if target.type == "message" {
                highlightedNotificationId = n.id
                opsFocus = .messages
            } else {
                openTarget(target)
            }
        }
    }

    // MARK: 实时任务事件（SSE，断线续接 + 去重）
    private func invalidateEventIdentity() {
        NexusRemoteConfigStore.shared.reset()
        #if os(iOS)
        NexusUIResponsivenessMonitor.shared.stop()
        #endif
        Task { await NexusRemoteDiagnostics.shared.clearSession() }
        eventTask?.cancel(); eventTask = nil
        eventStreamGeneration = UUID()
        eventAuthorizedServer = nil; eventAuthorizedCookie = nil
        eventConnected = false
        eventHistoryGeneration = UUID()
        eventRefreshScheduled = false
        lastEventSeq = 0
        eventCursorKnown = false
        events.removeAll()
        NexusTaskEventCursor.invalidate()
    }

    public func startEventStream() {
        guard authenticated, let login = cookie, serverURL == eventAuthorizedServer,
              login == eventAuthorizedCookie else { return }
        eventTask?.cancel()
        let stream = UUID(), server = serverURL
        eventStreamGeneration = stream
        eventTask = Task { [weak self] in
            await self?.eventLoop(stream: stream, server: server, login: login)
        }
    }

    private func ownsEventStream(_ stream: UUID, server: String, login: String) -> Bool {
        authenticated && eventStreamGeneration == stream && serverURL == server && cookie == login &&
            eventAuthorizedServer == server && eventAuthorizedCookie == login
    }

    private func scheduleTaskRefresh() {
        guard !eventRefreshScheduled else { return }
        eventRefreshScheduled = true
        let generation = eventHistoryGeneration, server = serverURL, login = cookie
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self, self.authenticated, self.eventHistoryGeneration == generation,
                  self.serverURL == server, self.cookie == login else { return }
            self.eventRefreshScheduled = false
            await self.refreshTasksV2()
            guard self.authenticated, self.eventHistoryGeneration == generation,
                  self.serverURL == server, self.cookie == login else { return }
            await self.refreshDotBriefingOnly()
            guard self.authenticated, self.eventHistoryGeneration == generation,
                  self.serverURL == server, self.cookie == login else { return }
            if self.selectedTab == .chat && self.selectedEngine == .dshmac { await self.refreshMacTasks() }
            if self.selectedTab == .projects && self.eventHistoryGeneration == generation &&
                self.serverURL == server && self.cookie == login { await self.refreshProjectsV2() }
        }
    }

    private func eventLoop(stream: UUID, server: String, login: String) async {
        var backoff: UInt64 = 1_000_000_000
        defer { if ownsEventStream(stream, server: server, login: login) { eventConnected = false } }
        while !Task.isCancelled && ownsEventStream(stream, server: server, login: login) {
            do {
                if !eventCursorKnown {
                    // First connection to this origin: get an authoritative
                    // high-watermark without displaying an old history row.
                    // A subsequent disconnect must not silently skip between
                    // this inventory snapshot and the first arriving SSE.
                    let history = try await client.decode(EventHistoryResponse.self, path: "api/events/history?after=0&limit=1")
                    guard !Task.isCancelled, ownsEventStream(stream, server: server, login: login) else { return }
                    guard let sequence = history.max_seq, sequence >= 0 else {
                        throw APIError.decoding("无法核实任务事件游标")
                    }
                    lastEventSeq = sequence; eventCursorKnown = true
                    NexusTaskEventCursor.store(sequence, server: server, cookie: login)
                }
                let after = String(lastEventSeq) // including a known zero after reset
                let req = client.makeRequest("api/events/stream", method: "GET", lastEventID: after, timeout: 3600)
                let (bytes, resp) = try await APIClient.streamSession.bytes(for: req)
                guard !Task.isCancelled, ownsEventStream(stream, server: server, login: login) else { return }
                if let http = resp as? HTTPURLResponse {
                    if http.statusCode == 401 { handleUnauthorized(); return }
                    if http.statusCode >= 400 { throw APIError.http(http.statusCode, "事件流失败") }
                }
                eventConnected = true
                backoff = 1_000_000_000
                var parser = EventBytes()
                for try await byte in bytes {
                    guard !Task.isCancelled, ownsEventStream(stream, server: server, login: login) else { return }
                    if let frame = try parser.feed(byte) {
                        if frame.event == "auth.expired" { handleUnauthorized(); return }
                        if frame.event == "stream.unavailable" { throw APIError.http(503, "事件流暂不可用") }
                        if frame.event == "cursor.reset" {
                            guard let data = frame.data.data(using: .utf8),
                                  let sequence = NexusTaskEventCursor.resetSequence(data) else {
                                throw APIError.decoding("无效任务事件游标重置回执")
                            }
                            eventHistoryGeneration = UUID() // close old voice observations first
                            eventRefreshScheduled = false
                            events.removeAll()
                            lastEventSeq = sequence; eventCursorKnown = true
                            NexusTaskEventCursor.store(sequence, server: server, cookie: login)
                            scheduleTaskRefresh()
                            continue
                        }
                        guard let data = frame.data.data(using: .utf8),
                              let ev = try? JSONDecoder().decode(TaskEvent.self, from: data),
                              NexusTaskEventCursor.accept(id: frame.id, decodedSequence: ev.seq, after: lastEventSeq) else { continue }
                        lastEventSeq = ev.seq; eventCursorKnown = true
                        NexusTaskEventCursor.store(ev.seq, server: server, cookie: login)
                        events.append(ev)
                        if events.count > 200 { events.removeFirst(events.count - 200) }
                        if ev.type.hasPrefix("task.") || ev.type.hasPrefix("device.") { scheduleTaskRefresh() }
                        if ev.type == "task.completed" || ev.type == "task.failed" || ev.type == "task.cancelled" {
                            let generation = eventHistoryGeneration
                            Task { [weak self] in
                                guard let self, self.ownsEventStream(stream, server: server, login: login),
                                      self.eventHistoryGeneration == generation else { return }
                                if ev.agent == "hermes", let sid = self.dotSessionId, ev.task_id == sid, !self.dotStreaming { await self.loadDotMessages(sid) }
                                guard self.ownsEventStream(stream, server: server, login: login),
                                      self.eventHistoryGeneration == generation else { return }
                                await self.refreshNotifications()
                            }
                        }
                    }
                }
                guard ownsEventStream(stream, server: server, login: login) else { return }
                eventConnected = false
            } catch let e as APIError {
                guard !Task.isCancelled, ownsEventStream(stream, server: server, login: login) else { return }
                eventConnected = false
                if e.statusCode == 401 { handleUnauthorized(); return }
            } catch {
                guard !Task.isCancelled, ownsEventStream(stream, server: server, login: login) else { return }
                eventConnected = false
            }
            if Task.isCancelled { break }
            try? await Task.sleep(nanoseconds: backoff)
            backoff = min(backoff * 2, 15_000_000_000)
        }
    }

    public func onForeground() async {
        guard authenticated, !locked else { return }
        if !eventConnected { startEventStream() }
        await refreshAll()
        if !consumeDeferredLaunchLink(), selectedTab == .chat && !locked { await onChatAppear() }
    }

    // MARK: 深链
    public func handleDeepLink(_ url: URL) {
        #if os(iOS)
        if url.scheme?.lowercased() == "nexus", url.host?.lowercased() == "call" {
            resumeLiveCall() // checks authentication, app lock, and session privacy
            return
        }
        #endif
        guard let link = parseNexusDeepLink(url) else { return }
        if booting || !authenticated || locked {
            deferredLaunchLink = NexusDeferredLaunchLink(url: url, server: serverURL)
            return
        }
        deferredLaunchLink = nil
        showFeatureHub = false; drawerOpen = false
        if let tab = link.tab { selectedTab = tab }
        if let engine = link.engine { showDSHWebHub = false; Task { await selectEngine(engine) } }
        if let target = link.target { openTarget(target) }
        if link.openOps { presentOps(link.opsSection ?? .attention) }
    }

    // MARK: 原生能力
    public func checkBiometric() -> Bool {
        let ctx = LAContext()
        var err: NSError?
        return ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) || ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err)
    }

    public func setBiometric(_ on: Bool) {
        biometricEnabled = on
        UserDefaults.standard.set(on, forKey: "nexus.biometric")
        if on {
            relockNativeChats()
            #if os(iOS)
            // Explicit foreground application locking terminates the call.
            // The existing auto-lock on background follows sceneChanged and
            // preserves only this call's explicit background permission.
            if liveCall?.inBackground != true { endLiveCall() }
            #endif
            NexusReplyReader.shared.stop()
            locked = true
        }
    }

    public func unlockWithBiometrics() async -> Bool {
        let ctx = LAContext()
        let ok = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解锁天枢 Nexus") { success, _ in cont.resume(returning: success) }
        }
        if ok && authenticated && !Task.isCancelled {
            locked = false; Haptics.success()
            _ = consumeDeferredLaunchLink()
            return true
        }
        return false
    }

    private struct UnlockResponse: Codable {
        var ok: Bool?
        var elevated_remaining: Int?
        var detail: String?
        var error: String?
    }

    public func unlockSensitive(password: String) async -> String? {
        do {
            let body = try JSONSerialization.data(withJSONObject: ["password": password])
            let r: UnlockResponse = try await client.decode(UnlockResponse.self, path: "api/security/unlock", method: "POST", body: body)
            elevatedRemaining = r.elevated_remaining ?? 600
            return nil
        } catch { return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }

    public var releaseComparison: NexusReleaseComparison {
        guard let v = versionInfo, v.available == true else { return .unknown }
        return NexusReleaseComparison.compare(installedVersion: AppModel.observedAppVersion, installedBuild: AppModel.appBuild,
                                               offeredVersion: v.latest, offeredBuild: v.build)
    }

    public var updateAvailable: Bool { releaseComparison == .newer }
}
