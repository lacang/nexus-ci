import Foundation
import SwiftUI
import LocalAuthentication
import NexusHermesKitUI

public struct ActionResult {
    public var ok: Bool
    public var message: String?
    public var needsUnlock: Bool
    public static func success(_ message: String? = nil) -> ActionResult { ActionResult(ok: true, message: message, needsUnlock: false) }
    public static func failure(_ message: String, needsUnlock: Bool = false) -> ActionResult { ActionResult(ok: false, message: message, needsUnlock: needsUnlock) }
}

@MainActor
public final class AppModel: ObservableObject {
    // MARK: 连接与认证
    @Published public var serverURL: String
    @Published public var cookie: String?
    @Published public var csrf: String?
    @Published public var authenticated = false
    @Published public var booting = true
    @Published public var loginError: String?
    @Published public var loginBusy = false
    @Published public var bootstrapOffline = false
    /// 5xx / service failure during bootstrap (distinct from offline); shown with retry.
    @Published public var bootstrapError: String?
    /// Native DSH session/task deep-link target consumed by the DSH server view.
    @Published public var pendingNativeSessionID: String?
    @Published public var pendingNativeTaskID: String?
    /// One-shot notice shown on the DSH hub when a deep link switches tabs.
    @Published public var dshDeepLinkNotice: String?

    // MARK: 导航 / 全局弹层
    @Published public var selectedTab: NexusTab = .dot {
        didSet { UserDefaults.standard.set(selectedTab.rawValue, forKey: "nexus.selectedTab") }
    }
    @Published public var resourceSection: ResourceSection = .projects {
        didSet { UserDefaults.standard.set(resourceSection.rawValue, forKey: "nexus.resourceSection") }
    }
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
    @Published public var attentionQuiet = true
    @Published public var incidents: [Incident] = []
    @Published public var opsQuiet = true
    @Published public var opsError: String?
    @Published public var devicesError: String?
    @Published public var versionInfo: VersionInfo?
    @Published public var events: [TaskEvent] = []
    @Published public var lastEventSeq: Int
    @Published public var eventConnected = false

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
    @Published public var dotLoaded = false
    @Published public var dotError: String?
    @Published public var dotSessionId: String?
    @Published public var dotMessages: [ChatMessage] = []
    @Published public var dotStreaming = false
    @Published public var dotPendingText = ""
    @Published public var dotPendingStatus = ""
    @Published public var dotDraft = ""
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
    @Published public var drafts: [String: String] = [:]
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

    public static let appVersion = "0.8.3"
    public static let appBuild = "17"
    private var eventTask: Task<Void, Never>?
    private var lastEventRefresh: Date = .distantPast
    private var eventRefreshScheduled = false
    /// Session list memory cache (TTL + stale-while-revalidate) to avoid repeating startup GETs.
    var sessionCache = TimedCache<[SessionItem]>(ttl: 45)
    /// Throttles the full foreground refresh burst (30s); foreground then only refreshes deltas.
    private var lastFullRefreshAt: Date?
    static let foregroundRefreshInterval: TimeInterval = 30

    public init() {
        let saved = UserDefaults.standard.string(forKey: "nexus.serverURL")
        self.serverURL = saved ?? "https://120.53.91.20:8082/nexus"
        self.cookie = KeychainStore.load(key: "session_cookie")
        self.csrf = KeychainStore.load(key: "csrf")
        self.lastEventSeq = UserDefaults.standard.integer(forKey: "nexus.lastEventSeq")
        self.biometricEnabled = UserDefaults.standard.bool(forKey: "nexus.biometric")
        if let key = UserDefaults.standard.string(forKey: "nexus.selectedEngine"), let engine = ChatEngine(storageKey: key) {
            self.selectedEngine = engine
        } else {
            self.selectedEngine = .hermes
        }
        if let raw = UserDefaults.standard.object(forKey: "nexus.selectedTab") as? Int, let tab = NexusTab(rawValue: raw) {
            switch tab {
            case .projects: selectedTab = .resources; resourceSection = .projects
            case .devices: selectedTab = .resources; resourceSection = .devices
            default: selectedTab = tab
            }
        }
        if let raw = UserDefaults.standard.string(forKey: "nexus.resourceSection"), let section = ResourceSection(rawValue: raw) {
            resourceSection = section
        }
        for a in ["hermes", "dsh"] {
            if let d = UserDefaults.standard.string(forKey: "nexus.draft.\(a)") { drafts[a] = d }
        }
    }

    public var client: APIClient {
        let url = URL(string: serverURL.trimmingCharacters(in: .whitespacesAndNewlines)) ?? URL(string: "https://120.53.91.20:8082/nexus")!
        return APIClient(baseURL: url, cookie: cookie, csrf: csrf)
    }

    public func agent(_ id: String) -> Agent? { agents.first { $0.id == id } }
    public func agentName(_ id: String) -> String {
        let known: [String: String] = ["hermes": "Hermes", "dsh": CoreL10n.string("本机 DSH"), "dsh-mac": CoreL10n.string("Mac 工作台"), "codex": "Codex", "zero": "Zero", "ops": CoreL10n.string("运维")]
        if let n = agent(id)?.displayName, !n.isEmpty { return n }
        return known[id] ?? (id.isEmpty ? CoreL10n.string("未获取到") : id)
    }

    public func provider(_ id: String) -> Provider? { providers.first { $0.id == id } }
    public func providerName(_ id: String) -> String { provider(id)?.name ?? id }

    public var selectedProviderId: String? {
        if case .provider(let id) = selectedEngine { return id }
        return nil
    }

    // MARK: 启动与认证
    public func onAppear() async {
        if booting { await bootstrap() }
    }

    public func bootstrap() async {
        defer { booting = false }
        bootstrapOffline = false
        bootstrapError = nil
        guard cookie != nil else { return }
        do {
            let me: MeResponse = try await client.decode(MeResponse.self, path: "api/me")
            if me.authenticated == true {
                csrf = me.csrf
                if let csrf { KeychainStore.save(csrf, key: "csrf") }
                elevatedRemaining = me.elevated_remaining ?? 0
                authenticated = true
                if biometricEnabled {
                    biometricAvailable = checkBiometric()
                    locked = true
                }
                startEventStream()
                await refreshAll()
                // Ops center is non-critical: load after the critical path paints.
                Task { [weak self] in await self?.refreshOpsCenter() }
                await onChatAppear()
            } else {
                clearCredentials()
            }
        } catch let e as APIError {
            if e.statusCode == 401 {
                clearCredentials()
            } else if let code = e.statusCode, (500...599).contains(code) {
                // Service 5xx is not "offline": keep credentials, show a retryable human error.
                let p = ErrorPresenter.present(apiError: e)
                bootstrapError = p.title + "：" + p.message
                bootstrapOffline = false
                authenticated = false
            } else {
                bootstrapOffline = true
                authenticated = false
            }
        } catch {
            // 有保存凭据但网络不可达：不要伪装成未登录；保留 cookie，交给离线启动页重试。
            bootstrapOffline = true
            authenticated = false
        }
    }

    public func retryBootstrap() async {
        booting = true
        await bootstrap()
    }

    /// Logout-all: clear Nexus login, Hermes profiles/Keychain, and DSH pairing/website data.
    public func logoutAllLocal() async {
        eventTask?.cancel(); eventTask = nil
        await client.logout()
        await HermesWorkspaceModel.clearAllStoredCredentials()
        await HermesWorkspaceModel.shared.resetLocalStateAfterCredentialClear()
        #if os(iOS)
        DSHInstanceStore.shared.clearAll()
        #endif
        clearCredentials()
        selectedTab = .dot
        resourceSection = .projects
        selectedEngine = .hermes
        UserDefaults.standard.removeObject(forKey: "nexus.selectedEngine")
        bootstrapOffline = false
        loginError = nil
    }

    public func login(password: String) async {
        loginBusy = true; loginError = nil; bootstrapError = nil
        defer { loginBusy = false }
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "https" else {
            loginError = CoreL10n.string("必须使用 HTTPS 入口（例如 https://120.53.91.20:8082/nexus）")
            return
        }
        do {
            let r = try await APIClient.login(baseURL: url, password: password)
            cookie = r.cookie; csrf = r.csrf
            KeychainStore.save(r.cookie, key: "session_cookie")
            KeychainStore.save(r.csrf, key: "csrf")
            UserDefaults.standard.set(trimmed, forKey: "nexus.serverURL")
            authenticated = true
            biometricAvailable = checkBiometric()
            if biometricEnabled { locked = true }
            startEventStream()
            await refreshAll()
            await onChatAppear()
        } catch {
            let p = ErrorPresenter.present(error, context: .login)
            loginError = p.title + "：" + p.message
        }
    }

    public func logout() async {
        eventTask?.cancel(); eventTask = nil
        await client.logout()
        clearCredentials()
    }

    public func clearCredentials() {
        cookie = nil; csrf = nil; authenticated = false; locked = false; bootstrapOffline = false
        bootstrapError = nil; sessionCache.removeAll()
        KeychainStore.delete(key: "session_cookie")
        KeychainStore.delete(key: "csrf")
        agents = []; devices = []; devicesError = nil; notifications = []; unread = 0
        attention = []; attentionQuiet = true; incidents = []; opsQuiet = true; opsError = nil
        tasksV2 = nil; tasksV2Error = nil; projectsV2 = []; projectsV2Error = nil; projectDetails = [:]
        dotStatus = nil; dotBriefing = nil; dotMemory = nil; dotLoaded = false; dotError = nil
        dotSessionId = nil; dotMessages = []; dotStreaming = false; dotPendingText = ""; dotPendingStatus = ""; dotDraft = ""
        providers = []; providerPresets = []; providersError = nil
        providerSessions = [:]; providerCurrentSession = [:]; providerMessages = [:]; providerStreaming = [:]
        providerPendingText = [:]; providerPendingStatus = [:]; providerDrafts = [:]; providerError = nil; providerUsage = [:]
        chatSessions = [:]; currentSessionId = [:]; messages = ["hermes": [], "dsh": []]
        streaming = ["hermes": false, "dsh": false]; pendingText = [:]; pendingStatus = [:]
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
            loginError = CoreL10n.string("登录已失效，请重新登录")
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
            return .failure(e.errorDescription ?? CoreL10n.string("操作失败"), needsUnlock: e.isElevationRequired)
        } catch {
            return .failure((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    // MARK: 全局刷新
    public func refreshAll() async {
        lastFullRefreshAt = Date()
        async let a = fetchAgents()
        async let d = fetchDevicesLegacy()
        async let n = fetchNotifications()
        async let v = fetchVersion()
        async let t = fetchTasksV2()
        async let p = fetchProjectsV2()
        async let pr = fetchProviders()
        async let dot = fetchDot()
        let (aa, dd, nn) = await (a, d, n)
        let (vv, tt, pp, ppr, _) = await (v, t, p, pr, dot)
        agents = aa
        devices = dd
        if let nn {
            let items = nn.items ?? []
            notifications = items
            unread = Self.unreadCount(items: items, serverUnread: nn.unread)
        }
        if let vv { versionInfo = vv }
        tasksV2 = tt.value
        tasksV2Error = tt.error
        projectsV2 = pp.value
        projectsV2Error = pp.error
        providers = ppr.value
        if let err = ppr.error { providersError = err } else { providersError = nil }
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
    public func refreshDevicesLegacy() async {
        do {
            let r: DevicesResponse = try await client.decode(DevicesResponse.self, path: "api/devices")
            devices = r.devices ?? []
            devicesError = nil
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            devicesError = CoreL10n.format("设备读取失败：%@", e.errorDescription ?? CoreL10n.string("网络错误"))
        } catch {
            devicesError = CoreL10n.format("设备读取失败：%@", (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }
    public func refreshVersion() async { if let v = await fetchVersion() { versionInfo = v } }

    public func refreshNotifications() async {
        if let n = await fetchNotifications() {
            notifications = n.items ?? []
            unread = Self.unreadCount(items: notifications, serverUnread: n.unread)
        }
    }

    /// Deduplicated unread count (falls back to unique unread notification ids).
    public static func unreadCount(items: [NotifItem], serverUnread: Int?) -> Int {
        if let serverUnread { return max(0, serverUnread) }
        let aggregator = NotificationBadgeAggregator(items: items.map {
            BadgeNotification(id: $0.id, key: $0.id, source: "nexus", isRead: $0.unread != true)
        })
        return aggregator.unreadCount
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
            opsQuiet = r.quiet ?? ((r.incidents ?? []).isEmpty)
            if let list = r.incidents, !list.isEmpty { opsQuiet = false }
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            else { errs.append(CoreL10n.format("太医事件：%@", ErrorPresenter.humanMessage(e))) }
        } catch { errs.append(CoreL10n.string("太医事件：读取失败")) }
        do {
            let r: AttentionResponse = try await client.decode(AttentionResponse.self, path: "api/attention")
            attention = r.items ?? []
            attentionQuiet = r.quiet ?? attention.isEmpty
            if !attention.isEmpty { attentionQuiet = false }
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            else { errs.append(CoreL10n.format("关注项：%@", ErrorPresenter.humanMessage(e))) }
        } catch { errs.append(CoreL10n.string("关注项：读取失败")) }
        opsError = errs.isEmpty ? nil : errs.joined(separator: "；")
        return opsError
    }

    public func resolveIncident(id: String, note: String) async -> ActionResult {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(CoreL10n.string("请填写处理备注")) }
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
        #if os(iOS)
        if target.agent == "dsh" || target.agent == "dsh-mac" {
            DSHCoordinator.shared.openTarget(
                sessionID: target.type == "task" ? nil : target.id,
                taskID: target.type == "task" ? target.id : nil,
                model: self
            )
            return
        }
        #endif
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
            if target.type == "device" { selectTab(.devices) }
            if target.type == "project" { selectTab(.projects) }
            if target.type == "task" { selectedTab = .tasks }
            pendingTarget = target
        }
    }

    public func selectTab(_ tab: NexusTab) {
        switch tab {
        case .projects:
            resourceSection = .projects
            selectedTab = .resources
        case .devices:
            resourceSection = .devices
            selectedTab = .resources
        default:
            selectedTab = tab
        }
    }

    public func openSessionTarget(_ target: NexusTarget) async {
        let agent = target.agent ?? "hermes"
        #if os(iOS)
        if agent == "dsh" || agent == "dsh-mac" {
            DSHCoordinator.shared.openTarget(
                sessionID: target.type == "task" ? nil : target.id,
                taskID: target.type == "task" ? target.id : nil,
                model: self
            )
            return
        }
        #endif
        selectedTab = .chat
        switch agent {
        case "hermes":
            await selectEngine(.hermes)
            await selectSession("hermes", target.id)
        case "codex":
            await selectEngine(.codex)
            await selectCodexSession(target.id)
        default:
            if agent.hasPrefix("provider:") {
                let pid = String(agent.dropFirst("provider:".count))
                await selectEngine(.provider(pid))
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
    public func startEventStream() {
        eventTask?.cancel()
        eventTask = Task { [weak self] in
            await self?.eventLoop()
        }
    }

    private func scheduleTaskRefresh() {
        guard !eventRefreshScheduled else { return }
        eventRefreshScheduled = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self else { return }
            self.eventRefreshScheduled = false
            await self.refreshTasksV2()
            await self.refreshDotBriefingOnly()
            if self.selectedTab == .projects { await self.refreshProjectsV2() }
        }
    }

    private func eventLoop() async {
        var backoff: UInt64 = 1_000_000_000
        while !Task.isCancelled && authenticated {
            do {
                let after = lastEventSeq > 0 ? String(lastEventSeq) : nil
                let req = client.makeRequest("api/events/stream", method: "GET", lastEventID: after, timeout: 3600)
                let (bytes, resp) = try await APIClient.streamSession.bytes(for: req)
                if let http = resp as? HTTPURLResponse {
                    if http.statusCode == 401 { handleUnauthorized(); return }
                    if http.statusCode >= 400 { throw APIError.http(http.statusCode, CoreL10n.string("事件流失败")) }
                }
                eventConnected = true
                backoff = 1_000_000_000
                var parser = SSEParser()
                for try await line in bytes.lines {
                    if Task.isCancelled { break }
                    if let frame = parser.feed(line: line) {
                        if let id = frame.id, let seq = Int(id) {
                            if seq <= lastEventSeq { continue }
                            lastEventSeq = seq
                            UserDefaults.standard.set(seq, forKey: "nexus.lastEventSeq")
                        }
                        if let data = frame.data.data(using: .utf8), let ev = try? JSONDecoder().decode(TaskEvent.self, from: data) {
                            events.append(ev)
                            if events.count > 200 { events.removeFirst(events.count - 200) }
                            if ev.type.hasPrefix("task.") || ev.type.hasPrefix("device.") {
                                scheduleTaskRefresh()
                            }
                            if ev.type == "task.completed" || ev.type == "task.failed" || ev.type == "task.cancelled" {
                                Task { [weak self] in await self?.refreshNotifications() }
                            }
                        }
                    }
                }
                eventConnected = false
            } catch let e as APIError {
                eventConnected = false
                if e.statusCode == 401 { handleUnauthorized(); return }
            } catch {
                eventConnected = false
            }
            if Task.isCancelled { break }
            try? await Task.sleep(nanoseconds: backoff)
            backoff = min(backoff * 2, 15_000_000_000)
        }
        eventConnected = false
    }

    public func onForeground() async {
        guard authenticated, !locked else { return }
        if !eventConnected { startEventStream() }
        if let last = lastFullRefreshAt, Date().timeIntervalSince(last) < Self.foregroundRefreshInterval {
            // Within the throttle window: only incremental deltas, not the full 8-request burst.
            Task { [weak self] in
                await self?.refreshNotifications()
                await self?.refreshOpsCenter()
            }
        } else {
            await refreshAll()
            Task { [weak self] in await self?.refreshOpsCenter() }
        }
        await onChatAppear()
    }

    // MARK: 深链

    public func handleDeepLink(_ url: URL) {
        guard let link = parseNexusDeepLink(url) else { return }
        applyDeepLink(link)
    }

    /// Applies an already-parsed `nexus://` link (shared by AppCoordinator and direct callers).
    public func applyDeepLink(_ link: NexusDeepLink) {
        if let tab = link.tab { selectTab(tab) }
        if let engine = link.engine { Task { await selectEngine(engine) } }
        if let target = link.target { openTarget(target) }
        if link.openDSHHub { selectedTab = .dsh }
        #if os(iOS)
        if link.dshSessionID != nil || link.dshTaskID != nil {
            DSHCoordinator.shared.openTarget(sessionID: link.dshSessionID, taskID: link.dshTaskID, model: self)
        }
        #endif
        if link.openDSHHub || link.dshSessionID != nil || link.dshTaskID != nil {
            showDSHDeepLinkNotice()
        }
        if link.openOps { presentOps(link.opsSection ?? .attention) }
    }

    /// Explicit feedback when a deep link routes into the DSH tab.
    public func showDSHDeepLinkNotice() {
        dshDeepLinkNotice = CoreL10n.string("已通过深链切换到 DSH")
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if self?.dshDeepLinkNotice != nil { self?.dshDeepLinkNotice = nil }
        }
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
        if on { locked = true }
    }

    public func unlockWithBiometrics() async -> Bool {
        let ctx = LAContext()
        let ok = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: CoreL10n.string("解锁天枢 Nexus")) { success, _ in cont.resume(returning: success) }
        }
        if ok { locked = false }
        return ok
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

    public var updateAvailable: Bool {
        guard let v = versionInfo, v.available == true, let latest = v.latest else { return false }
        return latest != AppModel.appVersion
    }
}
