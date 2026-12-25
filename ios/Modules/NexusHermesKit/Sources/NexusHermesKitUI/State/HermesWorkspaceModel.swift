#if canImport(SwiftUI)
import Foundation
import SwiftUI
import Combine
import NexusHermesKit

#if canImport(Network)
import Network
#endif

#if canImport(Security)
import Security
#endif

/// 只由网/服/认证决定的连接横幅；生成/工具/后台状态不进入这里。
public enum HermesConnectionBannerState: Equatable {
    case none
    case networkOffline
    case authExpired
    case serverUnavailable
    case reconnecting(attempt: Int, delayMs: Int)
    case degraded

    public var messageKey: String? {
        switch self {
        case .none: return nil
        case .networkOffline: return "error.network.offline"
        case .authExpired: return "error.auth.expired"
        case .serverUnavailable: return "error.server.unreachable"
        case .reconnecting: return "status.connection.reconnecting"
        case .degraded: return "status.server.degraded"
        }
    }

    public var tone: HermesTone {
        switch self {
        case .none, .reconnecting, .degraded: return .warning
        case .networkOffline, .authExpired, .serverUnavailable: return .danger
        }
    }
}

public struct HermesTransientNotice: Identifiable, Equatable {
    public let id = UUID()
    public let message: String
    public let tone: HermesTone

    public init(message: String, tone: HermesTone = .info) {
        self.message = message
        self.tone = tone
    }
}

/// P0 工作区模型。数据来自 `HermesClient`/stores；UI 只保留草稿、滚动、展开、sheet 等展示态。
@MainActor
public final class HermesWorkspaceModel: ObservableObject {
    /// Shared across Chat/DSH tabs and sheets so drafts/sessions survive tab/engine switches.
    public static let shared = HermesWorkspaceModel()

    @Published public var status = HermesStatusSnapshot()
    @Published public var diagnostics: HermesDiagnostics?
    @Published public var sessions: [SessionSummary] = []
    @Published public var activeSessionID: String?
    @Published public var messagesBySession: [String: [ChatMessage]] = [:]
    @Published public var turnStatesBySession: [String: TurnState] = [:]
    @Published public var pendingBySession: [String: [PendingInteraction]] = [:]
    @Published public var backgroundBySession: [String: [BackgroundCompletion]] = [:]
    @Published public var draftsBySession: [String: String] = [:]
    @Published public var sendingBySession: [String: Bool] = [:]
    @Published public var isCreatingSession = false
    @Published public var loadingBySession: [String: Bool] = [:]
    @Published public var hasOlderBySession: [String: Bool] = [:]
    @Published public var cursorsBySession: [String: String] = [:]

    @Published public var isLoadingSessions = false
    @Published public var errorMessage: String?
    @Published public var transientNotice: HermesTransientNotice?
    @Published public var connectionBanner: HermesConnectionBannerState = .none
    @Published public var isConnecting = false
    @Published public var connectionError: String?
    @Published public var authExpired = false
    @Published public var defaultServerURL: String = ""
    @Published public var showConnectionSheet = false
    @Published public var showDiagnostics = false
    @Published public var showSettings = false
    @Published public var servers: [HermesServerProfile] = []
    @Published public var activeServerID: String?
    @Published public var serverSearchResults: [SessionSummary] = []
    @Published public var isSearching = false
    @Published public var currentHTTPClient: HTTPClient?
    @Published public var pendingAttachmentsBySession: [String: [HermesPendingAttachment]] = [:]
    @Published public var localAttachmentPreviews: [String: Data] = [:]
    @Published public var showNotificationCenter = false
    @Published public var pendingOpenSessionID: String?
    public let notifications = HermesNotificationCenter()

    private var client: HermesClient?
    private let serverStore = HermesServerStore()
    private var tasks: [Task<Void, Never>] = []
    private var refreshTasks: [String: Task<Void, Never>] = [:]
    private var sessionsRefreshTask: Task<Void, Never>?
    private var expiryTask: Task<Void, Never>?
    private var hasConfigured = false
    private var pathMonitor: NWPathMonitor?
    private let pathQueue = DispatchQueue(label: "com.tianshu.nexus.hermes.network")

    public var hasClient: Bool { client != nil }
    public var isConnected: Bool { status.connection == .connected }
    public var currentServerName: String {
        if let activeServerID, let match = servers.first(where: { $0.id == activeServerID }) { return match.name }
        return servers.first?.name ?? L10n.string("servers.connectionSettings")
    }
    @Published public var serverURL: String = ""

    public init() {}

    // MARK: - 生命周期 / 连接

    public func configure(defaultServerURL: String?) async {
        guard !hasConfigured else { return }
        hasConfigured = true
        let fallback = defaultServerURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.defaultServerURL = fallback

        servers = serverStore.load()
        #if canImport(Security)
        if servers.isEmpty,
           let legacy = try? await KeychainCredentialStore().loadCredentials(),
           let token = legacy.bearerToken, !token.isEmpty {
            let rawURL = legacy.serverURL.absoluteString
            let normalized = HermesServerURL.normalize(rawURL) ?? rawURL
            let profile = HermesServerProfile(
                id: "legacy",
                name: HermesServerURL.defaultName(for: normalized),
                serverURL: normalized
            )
            let accountStore = KeychainCredentialStore(
                service: HermesServerCredentialAccount.service,
                account: HermesServerCredentialAccount.account(for: profile.id)
            )
            try? await accountStore.saveCredentials(Credentials(serverURL: legacy.serverURL, sessionToken: token, issuedAt: Date()))
            servers = [profile]
            serverStore.save(servers)
            serverStore.setActiveID(profile.id)
        }
        #endif

        if let activeID = serverStore.activeID() ?? servers.first?.id,
           let profile = servers.first(where: { $0.id == activeID }) ?? servers.first {
            activeServerID = profile.id
            serverURL = profile.serverURL
            #if canImport(Security)
            if let token = await loadToken(for: profile.id), !token.isEmpty,
               let url = URL(string: profile.serverURL) {
                do {
                    try await adoptClient(serverURL: url, token: token, profileID: profile.id, save: false)
                    return
                } catch {
                    connectionError = HermesErrorPresenter.message(for: error)
                }
            }
            #endif
        } else if serverURL.isEmpty {
            serverURL = fallback
        }
    }

    public func connect(serverURL: String, token: String, name: String? = nil) async {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let normalized = HermesServerURL.normalize(serverURL) else {
            connectionError = L10n.string("servers.url.invalid")
            return
        }
        guard let url = URL(string: normalized) else {
            connectionError = L10n.string("servers.url.invalid")
            return
        }
        guard !trimmedToken.isEmpty else {
            connectionError = L10n.string("error.auth.expired")
            return
        }
        isConnecting = true
        connectionError = nil
        defer { isConnecting = false }
        var profile = servers.first(where: { HermesServerURL.normalize($0.serverURL) == normalized })
        if profile == nil {
            profile = HermesServerProfile(
                name: (name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? name! : HermesServerURL.defaultName(for: normalized)),
                serverURL: normalized
            )
        } else if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            profile?.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let profile else { return }
        do {
            try await adoptClient(serverURL: url, token: trimmedToken, profileID: profile.id, save: true)
            if let index = servers.firstIndex(where: { $0.id == profile.id }) {
                servers[index] = profile
            } else {
                servers.append(profile)
            }
            serverStore.save(servers)
            serverStore.setActiveID(profile.id)
            activeServerID = profile.id
            showConnectionSheet = false
        } catch {
            connectionError = HermesErrorPresenter.message(for: error)
            connectionBanner = .serverUnavailable
        }
    }

    public func switchServer(_ profileID: String) async -> Bool {
        guard let profile = servers.first(where: { $0.id == profileID }), let url = URL(string: profile.serverURL) else { return false }
        guard let token = await loadToken(for: profileID), !token.isEmpty else {
            activeServerID = profile.id
            serverURL = profile.serverURL
            connectionError = L10n.string("servers.tokenMissing")
            showConnectionSheet = true
            return false
        }
        isConnecting = true
        connectionError = nil
        defer { isConnecting = false }
        do {
            try await adoptClient(serverURL: url, token: token, profileID: profile.id, save: false)
            activeServerID = profile.id
            serverStore.setActiveID(profile.id)
            return true
        } catch {
            connectionError = HermesErrorPresenter.message(for: error)
            connectionBanner = .serverUnavailable
            return false
        }
    }

    public func deleteServer(_ profileID: String) async {
        if activeServerID == profileID {
            await disconnect()
            activeServerID = nil
        }
        #if canImport(Security)
        let store = KeychainCredentialStore(
            service: HermesServerCredentialAccount.service,
            account: HermesServerCredentialAccount.account(for: profileID)
        )
        try? await store.deleteCredentials()
        #endif
        servers.removeAll { $0.id == profileID }
        serverStore.save(servers)
        if let next = servers.first {
            activeServerID = next.id
            serverStore.setActiveID(next.id)
            serverURL = next.serverURL
            _ = await switchServer(next.id)
        } else {
            serverStore.setActiveID(nil)
            serverURL = defaultServerURL
        }
    }

    @discardableResult
    public func forgetActiveCredentials() async -> String? {
        var deleteError: String?
        if let activeServerID {
            #if canImport(Security)
            let store = KeychainCredentialStore(
                service: HermesServerCredentialAccount.service,
                account: HermesServerCredentialAccount.account(for: activeServerID)
            )
            do {
                try await store.deleteCredentials()
            } catch {
                deleteError = HermesErrorPresenter.message(for: error)
            }
            #endif
        }
        await disconnect()
        authExpired = false
        connectionBanner = .none
        connectionError = deleteError
        if let activeServerID, let profile = servers.first(where: { $0.id == activeServerID }) {
            serverURL = profile.serverURL
        } else {
            serverURL = defaultServerURL
        }
        return deleteError
    }

    /// Logout-all: remove every saved Hermes profile + Keychain credential (not only the active one).
    public static func clearAllStoredCredentials() async {
        let store = HermesServerStore()
        let profiles = store.load()
        #if canImport(Security)
        for profile in profiles {
            let keychain = KeychainCredentialStore(
                service: HermesServerCredentialAccount.service,
                account: HermesServerCredentialAccount.account(for: profile.id)
            )
            try? await keychain.deleteCredentials()
        }
        let legacy = KeychainCredentialStore()
        try? await legacy.deleteCredentials()
        #endif
        store.save([])
        store.setActiveID(nil)
        UserDefaults.standard.removeObject(forKey: "nexus.hermes.servers.v1")
    }

    /// Reset the shared in-memory workspace after logout-all; Keychain/UserDefaults are cleared separately.
    public func resetLocalStateAfterCredentialClear() async {
        await disconnect()
        servers = []
        activeServerID = nil
        serverURL = ""
        defaultServerURL = ""
        errorMessage = nil
        connectionError = nil
        connectionBanner = .none
        authExpired = false
        hasConfigured = false
        draftsBySession = [:]
        isCreatingSession = false
        pendingAttachmentsBySession = [:]
        localAttachmentPreviews = [:]
        sessions = []
        serverSearchResults = []
        notifications.clearAll()
    }

    private func loadToken(for profileID: String) async -> String? {
        #if canImport(Security)
        let store = KeychainCredentialStore(
            service: HermesServerCredentialAccount.service,
            account: HermesServerCredentialAccount.account(for: profileID)
        )
        if let saved = try? await store.loadCredentials(), let token = saved.bearerToken, !token.isEmpty {
            return token
        }
        #endif
        return nil
    }

    public func retryConnection() async {
        guard let client else {
            if let activeServerID { _ = await switchServer(activeServerID) }
            return
        }
        isConnecting = true
        connectionError = nil
        defer { isConnecting = false }
        do {
            try await client.connect()
            await refreshSessions()
        } catch {
            connectionError = HermesErrorPresenter.message(for: error)
        }
    }

    public func reconnect() async {
        guard let client else { return }
        await client.reconnectNow()
    }

    public func disconnect() async {
        sessionsRefreshTask?.cancel()
        sessionsRefreshTask = nil
        expiryTask?.cancel()
        expiryTask = nil
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        refreshTasks.values.forEach { $0.cancel() }
        refreshTasks.removeAll()
        await client?.disconnect()
        client = nil
        currentHTTPClient = nil
        status = HermesStatusSnapshot()
        connectionBanner = .none
        sessions = []
        messagesBySession = [:]
        turnStatesBySession = [:]
        pendingBySession = [:]
        backgroundBySession = [:]
    }

    public func forgetConnection() async {
        await forgetActiveCredentials()
    }

    private func adoptClient(serverURL: URL, token: String, profileID: String, save: Bool) async throws {
        let store = KeychainCredentialStore(
            service: HermesServerCredentialAccount.service,
            account: HermesServerCredentialAccount.account(for: profileID)
        )
        let authHTTP = HTTPClient(baseURL: serverURL)
        let authClient = HermesAuthClient(http: authHTTP)
        let authSession = AuthSession(serverURL: serverURL, client: authClient, store: store)
        if save {
            try await authSession.save(Credentials(serverURL: serverURL, sessionToken: token))
        }
        let http = HTTPClient(baseURL: serverURL, authProvider: {
            .bearer(try await authSession.bearerToken())
        })
        self.currentHTTPClient = http
        let configuration = HermesClientConfiguration(
            serverURL: serverURL,
            clientIdentity: ClientIdentity(name: "nexus-ios", version: "0.7.0", kind: "mobile")
        )
        let newClient = HermesClient(
            configuration: configuration,
            httpClient: http,
            authSession: authSession,
            webSocketEngine: URLSessionWebSocketEngine()
        )
        await client?.disconnect()
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
        refreshTasks.values.forEach { $0.cancel() }
        refreshTasks.removeAll()
        client = newClient
        self.serverURL = serverURL.absoluteString
        self.activeServerID = profileID
        authExpired = false
        connectionError = nil
        connectionBanner = .none
        startTasks(for: newClient)
        do {
            try await newClient.connect()
            await refreshSessions()
        } catch {
            connectionError = HermesErrorPresenter.message(for: error)
            if let hermesError = error as? NexusHermesError, case .unauthorized = hermesError { authExpired = true }
            updateBanner()
            throw error
        }
    }

    private func startTasks(for client: HermesClient) {
        let statusTask = Task { @MainActor [weak self] in
            for await snapshot in await client.statusStream() {
                guard !Task.isCancelled else { break }
                self?.status = snapshot
                self?.updateBanner()
            }
        }
        let eventTask = Task { @MainActor [weak self] in
            for await event in await client.events() {
                guard !Task.isCancelled else { break }
                self?.handle(event)
            }
        }
        tasks = [statusTask, eventTask]
        startNetworkMonitor(for: client)
    }

    private func startNetworkMonitor(for client: HermesClient) {
        #if canImport(Network)
        pathMonitor?.cancel()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in
            let network: NetworkStatus
            switch path.status {
            case .satisfied: network = .online
            case .unsatisfied: network = .offline
            default: network = .unknown
            }
            Task { await client.setNetworkStatus(network) }
        }
        monitor.start(queue: pathQueue)
        pathMonitor = monitor
        #endif
    }

    private func updateBanner() {
        if status.network == .offline {
            connectionBanner = .networkOffline
        } else if authExpired {
            connectionBanner = .authExpired
        } else if case .reconnecting(let attempt, let delayMs) = status.connection {
            connectionBanner = .reconnecting(attempt: attempt, delayMs: delayMs)
        } else if status.connection == .disconnected {
            connectionBanner = client == nil ? .none : .serverUnavailable
        } else if case .failed = status.connection {
            connectionBanner = .serverUnavailable
        } else if status.server == .degraded {
            connectionBanner = .degraded
        } else if status.connection == .connected {
            connectionBanner = .none
        } else {
            connectionBanner = .none
        }
    }

    private func handle(_ event: GatewayEvent) {
        notifications.handle(event: event)
        if event.type.hasPrefix("message.delta") || event.type == "message.delta" {
            #if canImport(os) && (os(iOS) || os(macOS))
            HermesSignposts.emit("hermes.first_delta")
            #endif
        }
        if event.type.hasPrefix("session.") || event.type == "gateway.ready" || event.type == "error" {
            scheduleSessionsRefresh()
            if let sid = event.sessionID, event.type != "gateway.ready" {
                scheduleRefresh(sessionID: sid)
            }
        } else if let sid = event.sessionID {
            scheduleRefresh(sessionID: sid)
        }
        if event.type == "message.complete" || event.type == "error" {
            if let sid = event.sessionID {
                Task { @MainActor [weak self] in await self?.refreshSession(sid) }
            }
        }
    }

    private func scheduleSessionsRefresh() {
        sessionsRefreshTask?.cancel()
        sessionsRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            await self?.refreshSessions()
        }
    }

    private func scheduleRefresh(sessionID: String) {
        refreshTasks[sessionID]?.cancel()
        refreshTasks[sessionID] = Task { @MainActor [weak self] in
            // Coalesce rapid token deltas; message.complete/error still performs an
            // authoritative refresh below.
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard !Task.isCancelled else { return }
            await self?.refreshSession(sessionID)
        }
    }

    // MARK: - 读取

    public func messages(for sessionID: String) -> [ChatMessage] {
        messagesBySession[sessionID] ?? []
    }

    public func pending(for sessionID: String) -> [PendingInteraction] {
        pendingBySession[sessionID] ?? []
    }

    public func turnState(for sessionID: String) -> TurnState {
        turnStatesBySession[sessionID] ?? .idle
    }

    public func backgroundCompletions(for sessionID: String) -> [BackgroundCompletion] {
        backgroundBySession[sessionID] ?? []
    }

    public func title(for sessionID: String) -> String {
        if let match = sessions.first(where: { $0.id == sessionID }), !match.title.isEmpty {
            return match.title
        }
        return L10n.string("sessions.untitled")
    }

    public func draft(for sessionID: String) -> String {
        draftsBySession[sessionID] ?? ""
    }

    public func setDraft(_ text: String, for sessionID: String) {
        draftsBySession[sessionID] = text
    }

    // MARK: - 刷新

    public func refreshSessions() async {
        guard let client else {
            sessions = []
            return
        }
        if !isLoadingSessions { isLoadingSessions = true }
        defer { isLoadingSessions = false }
        do {
            _ = try await client.refreshSessions()
            let loaded = await client.catalog.sessions
            sessions = loaded
            if let active = await client.sessionStore.activeSessionID {
                activeSessionID = active
            }
            var turns: [String: TurnState] = [:]
            var pending: [String: [PendingInteraction]] = [:]
            var backgrounds: [String: [BackgroundCompletion]] = [:]
            for session in loaded {
                turns[session.id] = await client.messageStore.turnState(for: session.id)
                pending[session.id] = await client.interactionStore.pending(sessionID: session.id)
                backgrounds[session.id] = await client.messageStore.backgroundCompletions(for: session.id)
            }
            turnStatesBySession = turns
            pendingBySession = pending
            backgroundBySession = backgrounds
            errorMessage = nil
            scheduleExpiryCheck()
        } catch {
            errorMessage = HermesErrorPresenter.message(for: error)
            if let hermesError = error as? NexusHermesError, case .unauthorized = hermesError { authExpired = true }
        }
    }

    public func refreshSession(_ sessionID: String) async {
        guard let client else { return }
        loadingBySession[sessionID] = true
        defer { loadingBySession[sessionID] = nil }
        let messages = await client.messageStore.messages(for: sessionID)
        let turn = await client.messageStore.turnState(for: sessionID)
        let pending = await client.interactionStore.pending(sessionID: sessionID)
        let background = await client.messageStore.backgroundCompletions(for: sessionID)
        messagesBySession[sessionID] = messages
        turnStatesBySession[sessionID] = turn
        pendingBySession[sessionID] = pending
        backgroundBySession[sessionID] = background
        scheduleExpiryCheck()
        await syncLiveActivity(sessionID: sessionID)
    }

    /// Event-driven expiry: sleep until the earliest pending interaction expiry
    /// instead of waking every second when there is no approval/clarify pending.
    private func scheduleExpiryCheck() {
        expiryTask?.cancel()
        expiryTask = nil
        let dates = pendingBySession.values.flatMap { $0 }.compactMap { $0.expiresAt }
        guard let next = dates.min() else { return }
        expiryTask = Task { @MainActor [weak self] in
            let delay = max(0.2, next.timeIntervalSinceNow + 0.2)
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self, let client = self.client else { return }
            let expired = await client.expireInteractions()
            if !expired.isEmpty {
                await self.refreshSessions()
                if let active = self.activeSessionID {
                    await self.refreshSession(active)
                }
                self.transientNotice = HermesTransientNotice(
                    message: L10n.string("approval.timeout.description"),
                    tone: .warning
                )
            }
            self.scheduleExpiryCheck()
        }
    }

    private func syncLiveActivity(sessionID: String) async {
        #if os(iOS) && canImport(ActivityKit)
        guard sessionID == activeSessionID else { return }
        if #available(iOS 16.2, *) {
            let turn = turnStatesBySession[sessionID] ?? .idle
            guard turn.isRunning else {
                await HermesLiveActivityManager.shared.endIfSession(sessionID)
                return
            }
            let phase: String
            switch turn {
            case .submitting, .admitted, .streaming, .queued, .steerQueued:
                phase = L10n.string("status.generation.generating")
            case .toolRunning:
                phase = L10n.string("status.tools.running")
            case .waitingInput:
                phase = L10n.string("status.generation.waitingForInput")
            case .stopping:
                phase = L10n.string("chat.stop.stopping")
            case .failed:
                phase = L10n.string("status.generation.failed")
            case .idle, .stopped, .completed, .interrupted:
                phase = L10n.string("status.generation.idle")
            }
            let toolName = messagesBySession[sessionID]?.last?.toolCalls.last(where: { $0.phase == .running })?.name
            await HermesLiveActivityManager.shared.sync(
                sessionID: sessionID,
                title: title(for: sessionID),
                phase: phase,
                toolName: toolName
            )
        }
        #endif
    }

    public func openSession(_ sessionID: String) async {
        guard let client else { return }
        activeSessionID = sessionID
        loadingBySession[sessionID] = true
        errorMessage = nil
        do {
            _ = try await client.switchSession(sessionID)
            let existing = await client.messageStore.messages(for: sessionID)
            if existing.isEmpty {
                let page = try await client.loadTranscript(sessionID: sessionID)
                hasOlderBySession[sessionID] = page.hasMore
                cursorsBySession[sessionID] = page.nextCursor ?? ""
            }
            await refreshSession(sessionID)
            await refreshSessions()
        } catch {
            errorMessage = HermesErrorPresenter.message(for: error)
        }
        loadingBySession[sessionID] = nil
    }

    public func loadOlder(sessionID: String) async {
        guard let client, hasOlderBySession[sessionID] == true else { return }
        loadingBySession[sessionID] = true
        defer { loadingBySession[sessionID] = nil }
        do {
            let page = try await client.loadTranscript(
                sessionID: sessionID,
                cursor: cursorsBySession[sessionID],
                order: "asc",
                replace: false
            )
            hasOlderBySession[sessionID] = page.hasMore
            cursorsBySession[sessionID] = page.nextCursor ?? ""
            await refreshSession(sessionID)
        } catch {
            errorMessage = HermesErrorPresenter.message(for: error)
        }
    }

    // MARK: - 深链 / App Intents

    public func apply(deepLink: HermesDeepLink) async {
        switch deepLink {
        case .conversation(let sessionID):
            if let sessionID, !sessionID.isEmpty {
                pendingOpenSessionID = sessionID
            }
        case .newConversation(let prompt):
            if let summary = await createSession() {
                if let prompt, !prompt.isEmpty {
                    appendDraft(prompt, for: summary.id)
                }
                pendingOpenSessionID = summary.id
            } else {
                showConnectionSheet = true
            }
        case .notifications:
            showNotificationCenter = true
        case .settings:
            showSettings = true
        }
    }

    public func consumePendingDeepLink(from router: HermesDeepLinkRouter) async {
        guard let link = router.consume() else { return }
        await apply(deepLink: link)
    }

    // MARK: - 会话操作

    @discardableResult
    public func createSession() async -> SessionSummary? {
        guard let client, !isCreatingSession else { return nil }
        isCreatingSession = true
        defer { isCreatingSession = false }
        errorMessage = nil
        do {
            // 不传固定/重复 title：实测 Hermes 1.1.0 相同 title 的 session.create 会复用旧会话并返回历史；
            // 新建会话的 title 始终为 nil（见 HermesSessionCreationPolicy / NewSessionPolicyTests）。
            let summary = try await client.createSession(title: HermesSessionCreationPolicy.newSessionTitle)
            activeSessionID = summary.id
            await refreshSessions()
            await refreshSession(summary.id)
            return summary
        } catch {
            errorMessage = L10n.format("sessions.new.failed", HermesErrorPresenter.message(for: error))
            return nil
        }
    }

    public func renameSession(_ sessionID: String, title: String) async -> Bool {
        guard let client else { return false }
        do {
            _ = try await client.renameSession(sessionID: sessionID, title: title)
            await refreshSessions()
            return true
        } catch {
            errorMessage = L10n.format("sessions.rename.failed", HermesErrorPresenter.message(for: error))
            return false
        }
    }

    public func archiveSession(_ sessionID: String, archived: Bool) async {
        guard let client else { return }
        do {
            _ = try await client.archiveSession(sessionID: sessionID, archived: archived)
            await refreshSessions()
        } catch {
            errorMessage = L10n.format("sessions.archive.failed", HermesErrorPresenter.message(for: error))
        }
    }

    public func deleteSession(_ sessionID: String) async {
        guard let client else { return }
        do {
            try await client.deleteSession(sessionID: sessionID)
            if activeSessionID == sessionID { activeSessionID = nil }
            await refreshSessions()
        } catch {
            errorMessage = L10n.format("sessions.delete.failed", HermesErrorPresenter.message(for: error))
        }
    }

    // MARK: - P1 会话管理

    public func searchSessions(query: String) async {
        guard let client else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { serverSearchResults = []; return }
        isSearching = true
        defer { isSearching = false }
        errorMessage = nil
        do {
            serverSearchResults = try await client.searchSessions(query: trimmed)
        } catch {
            serverSearchResults = []
            errorMessage = HermesErrorPresenter.message(for: error)
        }
    }

    public func clearServerSearch() {
        serverSearchResults = []
    }

    public func setSessionPinned(_ sessionID: String, pinned: Bool) async -> String? {
        guard let client else { return L10n.string("error.notConnected") }
        do {
            _ = try await client.mutateSession(
                sessionID: sessionID,
                operation: "sidebar",
                payload: .object(["pinned": .bool(pinned)])
            )
            await refreshSessions()
            return nil
        } catch {
            let message = HermesErrorPresenter.message(for: error)
            errorMessage = message
            return message
        }
    }

    public func setSessionModel(sessionID: String, model: String, provider: String?, reasoning: String?) async -> String? {
        guard let client else { return L10n.string("error.notConnected") }
        do {
            _ = try await client.setSessionModel(sessionID: sessionID, model: model, provider: provider, reasoning: reasoning)
            await refreshSession(sessionID)
            await refreshSessions()
            return nil
        } catch {
            let message = HermesErrorPresenter.message(for: error)
            errorMessage = message
            return message
        }
    }

    public func setSessionReasoning(sessionID: String, effort: String) async -> String? {
        guard let client else { return L10n.string("error.notConnected") }
        do {
            _ = try await client.setSessionReasoning(sessionID: sessionID, effort: effort)
            await refreshSession(sessionID)
            await refreshSessions()
            return nil
        } catch {
            let message = HermesErrorPresenter.message(for: error)
            errorMessage = message
            return message
        }
    }

    // MARK: - 附件

    public func pendingAttachments(for sessionID: String) -> [HermesPendingAttachment] {
        pendingAttachmentsBySession[sessionID] ?? []
    }

    public func addAttachment(sessionID: String, data: Data, filename: String, mimeType: String) {
        let name = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeName = name.isEmpty ? L10n.string("attachments.title") : name
        let safeMime = mimeType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "application/octet-stream" : mimeType
        let kind = HermesAttachmentPolicy.kind(filename: safeName, mimeType: safeMime)
        if let key = HermesAttachmentPolicy.validationErrorKey(filename: safeName, mimeType: safeMime, byteCount: data.count) {
            let maxText = ByteCountFormatter.string(fromByteCount: Int64(HermesAttachmentPolicy.maxBytes(for: kind)), countStyle: .file)
            errorMessage = L10n.format(key, maxText)
            return
        }
        var list = pendingAttachmentsBySession[sessionID] ?? []
        list.append(HermesPendingAttachment(filename: safeName, mimeType: safeMime, kind: kind, data: data))
        pendingAttachmentsBySession[sessionID] = list
        errorMessage = nil
    }

    public func removeAttachment(sessionID: String, id: String) {
        var list = pendingAttachmentsBySession[sessionID] ?? []
        list.removeAll { $0.id == id }
        pendingAttachmentsBySession[sessionID] = list
    }

    public func retryAttachment(sessionID: String, id: String) async {
        guard let attachment = (pendingAttachmentsBySession[sessionID] ?? []).first(where: { $0.id == id }) else { return }
        errorMessage = nil
        do {
            _ = try await uploadAttachment(attachment, sessionID: sessionID)
        } catch {
            errorMessage = L10n.format("attachments.uploadFailed", HermesErrorPresenter.message(for: error))
        }
    }

    public func appendDraft(_ text: String, for sessionID: String) {
        guard !text.isEmpty else { return }
        draftsBySession[sessionID] = (draftsBySession[sessionID] ?? "") + text
    }

    private func updateAttachment(_ attachment: HermesPendingAttachment, sessionID: String) {
        var list = pendingAttachmentsBySession[sessionID] ?? []
        guard let index = list.firstIndex(where: { $0.id == attachment.id }) else { return }
        list[index] = attachment
        pendingAttachmentsBySession[sessionID] = list
    }

    private func uploadAttachment(_ attachment: HermesPendingAttachment, sessionID: String) async throws -> HermesPendingAttachment {
        guard let http = currentHTTPClient else { throw NexusHermesError.notConnected }
        var working = attachment
        working.state = .uploading
        working.error = nil
        updateAttachment(working, sessionID: sessionID)
        let service = HermesAttachmentService(http: http)
        do {
            let path: String
            var mime = attachment.mimeType
            switch attachment.kind {
            case .image:
                let response = try await service.uploadChatImage(data: attachment.data, filename: attachment.filename)
                path = response.path
                if let returned = response.mimeType, !returned.isEmpty { mime = returned }
            case .media:
                let response = try await service.uploadChatMedia(data: attachment.data, filename: attachment.filename)
                path = response.path
                if let returned = response.mimeType, !returned.isEmpty { mime = returned }
            case .file:
                let response = try await service.uploadChatFile(data: attachment.data, fileName: attachment.filename, mimeType: attachment.mimeType)
                path = response.path
            }
            guard !path.isEmpty else { throw NexusHermesError.protocolViolation("附件上传未返回路径") }
            working.state = .uploaded
            working.remotePath = path
            working.mimeType = mime
            updateAttachment(working, sessionID: sessionID)
            localAttachmentPreviews[path] = attachment.data
            return working
        } catch {
            working.state = .failed
            working.error = HermesErrorPresenter.message(for: error)
            updateAttachment(working, sessionID: sessionID)
            throw error
        }
    }

    private func uploadPendingAttachments(sessionID: String) async throws -> [JSONValue] {
        var list = pendingAttachmentsBySession[sessionID] ?? []
        var result: [JSONValue] = []
        for index in list.indices {
            var attachment = list[index]
            if attachment.state != .uploaded || attachment.remotePath == nil {
                attachment = try await uploadAttachment(attachment, sessionID: sessionID)
                list[index] = attachment
            }
            guard let path = attachment.remotePath else {
                throw NexusHermesError.protocolViolation("附件路径缺失")
            }
            result.append(.object([
                "path": .string(path),
                "mime": .string(attachment.mimeType),
                "name": .string(attachment.filename),
            ]))
        }
        return result
    }

    // MARK: - 发送 / 控制

    public func send(sessionID: String, text: String, queued: Bool? = nil) async {
        guard let client else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pending = pendingAttachmentsBySession[sessionID] ?? []
        guard !trimmed.isEmpty || !pending.isEmpty else { return }
        sendingBySession[sessionID] = true
        errorMessage = nil
        defer { sendingBySession[sessionID] = nil }
        do {
            let attachments = pending.isEmpty ? [] : try await uploadPendingAttachments(sessionID: sessionID)
            #if canImport(os) && (os(iOS) || os(macOS))
            HermesSignposts.emit("hermes.send")
            #endif
            _ = try await client.send(sessionID: sessionID, text: trimmed, attachments: attachments, queued: queued)
            draftsBySession[sessionID] = ""
            pendingAttachmentsBySession[sessionID] = []
            await refreshSession(sessionID)
        } catch {
            errorMessage = L10n.format("chat.sendFailed", HermesErrorPresenter.message(for: error))
            await refreshSession(sessionID)
        }
    }

    public func retrySend(sessionID: String, clientMessageID: String) async {
        guard let client else { return }
        sendingBySession[sessionID] = true
        errorMessage = nil
        defer { sendingBySession[sessionID] = nil }
        do {
            _ = try await client.retrySubmit(sessionID: sessionID, clientMessageID: clientMessageID)
            await refreshSession(sessionID)
        } catch {
            errorMessage = L10n.format("chat.sendFailed", HermesErrorPresenter.message(for: error))
        }
    }

    public func stop(sessionID: String) async {
        guard let client else { return }
        errorMessage = nil
        do {
            try await client.stop(sessionID: sessionID, holdQueue: true)
            await refreshSession(sessionID)
        } catch {
            errorMessage = L10n.format("chat.stop.failed", HermesErrorPresenter.message(for: error))
        }
    }

    public func steer(sessionID: String, text: String) async {
        guard let client else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        errorMessage = nil
        do {
            _ = try await client.steer(sessionID: sessionID, text: trimmed)
            draftsBySession[sessionID] = ""
            await refreshSession(sessionID)
        } catch {
            errorMessage = L10n.format("chat.steer.failed", HermesErrorPresenter.message(for: error))
        }
    }

    public func redirect(sessionID: String, text: String) async {
        guard let client else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        errorMessage = nil
        do {
            _ = try await client.redirect(sessionID: sessionID, text: trimmed)
            draftsBySession[sessionID] = ""
            await refreshSession(sessionID)
        } catch {
            errorMessage = L10n.format("chat.steer.failed", HermesErrorPresenter.message(for: error))
        }
    }

    public func cancelQueued(sessionID: String, admissionID: String) async {
        guard let client else { return }
        do {
            _ = try await client.cancelQueued(sessionID: sessionID, admissionID: admissionID)
            await refreshSession(sessionID)
        } catch {
            errorMessage = L10n.format("chat.queue.failed", HermesErrorPresenter.message(for: error))
        }
    }

    public func editResend(sessionID: String, messageID: String, text: String) async -> Bool {
        guard let client else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let original = messagesBySession[sessionID]?.first(where: { $0.id == messageID || $0.serverMessageID == messageID })
        errorMessage = nil
        do {
            _ = try await client.mutateSession(
                sessionID: sessionID,
                operation: "rewind",
                payload: .object(["target_message_id": .string(messageID)])
            )
            _ = try await client.send(sessionID: sessionID, text: trimmed)
            let page = try await client.loadTranscript(sessionID: sessionID)
            hasOlderBySession[sessionID] = page.hasMore
            cursorsBySession[sessionID] = page.nextCursor ?? ""
            await refreshSession(sessionID)
            return true
        } catch {
            // rewind 已改变服务端分支；尽量重新发送原消息，避免用户内容丢失，同时保留明确错误。
            var restored = false
            if let original, !original.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if (try? await client.send(sessionID: sessionID, text: original.text)) != nil {
                    restored = true
                }
            }
            let base = L10n.format("chat.editResend.failed", HermesErrorPresenter.message(for: error))
            errorMessage = restored ? base + L10n.string("chat.editResend.restoredOriginal") : base + L10n.string("chat.editResend.originalLost")
            let page = try? await client.loadTranscript(sessionID: sessionID)
            if let page {
                hasOlderBySession[sessionID] = page.hasMore
                cursorsBySession[sessionID] = page.nextCursor ?? ""
            }
            await refreshSession(sessionID)
            return false
        }
    }

    // MARK: - 审批 / 追问

    public func answerApproval(id: String, choice: String, reason: String?) async -> String? {
        guard let client else { return L10n.string("error.notConnected") }
        do {
            try await client.answerApproval(id: id, choice: choice, reason: reason)
            if let sid = activeSessionID { await refreshSession(sid) }
            return nil
        } catch {
            let message = HermesErrorPresenter.message(for: error)
            if let sid = activeSessionID { await refreshSession(sid) }
            return message
        }
    }

    public func answerClarify(id: String, answers: [String: JSONValue]?, outcome: String?) async -> String? {
        guard let client else { return L10n.string("error.notConnected") }
        do {
            try await client.answerClarify(id: id, answers: answers, outcome: outcome)
            if let sid = activeSessionID { await refreshSession(sid) }
            return nil
        } catch {
            let message = HermesErrorPresenter.message(for: error)
            if let sid = activeSessionID { await refreshSession(sid) }
            return message
        }
    }

    @discardableResult
    public func cancelInteraction(id: String) async -> String? {
        guard let client else { return L10n.string("error.notConnected") }
        do {
            // 必须通知服务端取消当前追问，而不是只移除本地卡片。
            try await client.answerClarify(id: id, answers: nil, outcome: "cancelled")
            if let sid = activeSessionID { await refreshSession(sid) }
            return nil
        } catch {
            let message = HermesErrorPresenter.message(for: error)
            if let sid = activeSessionID { await refreshSession(sid) }
            return message
        }
    }

    // MARK: - 诊断

    public func refreshDiagnostics() async {
        guard let client else { return }
        diagnostics = await client.diagnostics()
    }

    public func clearError() {
        errorMessage = nil
    }

    public func showNotice(_ message: String, tone: HermesTone = .info) {
        transientNotice = HermesTransientNotice(message: message, tone: tone)
    }
}
#endif
