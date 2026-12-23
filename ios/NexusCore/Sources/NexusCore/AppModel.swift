import Foundation
import SwiftUI
import LocalAuthentication

public struct ChatMessage: Identifiable, Equatable {
    public let id: UUID
    public var role: String
    public var text: String
    public var ts: Int
    public var interrupted: Bool
    public var attachments: [AttachmentItem]
    public init(id: UUID = UUID(), role: String, text: String, ts: Int = Int(Date().timeIntervalSince1970 * 1000), interrupted: Bool = false, attachments: [AttachmentItem] = []) {
        self.id = id; self.role = role; self.text = text; self.ts = ts; self.interrupted = interrupted; self.attachments = attachments
    }
}

private struct ChatEvent: Codable {
    var type: String
    var text: String?
    var stage: String?
    var message: String?
    var name: String?
    var phase: String?
    var session_id: String?
}

private struct CreateSessionResponse: Codable {
    var agent: String?
    var session: SessionItem?
}

private struct EventHistoryResponse: Codable {
    var events: [TaskEvent]?
    var max_seq: Int?
}

@MainActor
public final class AppModel: ObservableObject {
    // 连接与认证
    @Published public var serverURL: String
    @Published public var cookie: String?
    @Published public var csrf: String?
    @Published public var authenticated = false
    @Published public var booting = true
    @Published public var loginError: String?
    @Published public var loginBusy = false

    // 数据
    @Published public var agents: [Agent] = []
    @Published public var tasks = TaskListResponse()
    @Published public var projects: [ProjectItem] = []
    @Published public var devices: [DeviceItem] = []
    @Published public var ops: OpsResponse?
    @Published public var notifications: [NotifItem] = []
    @Published public var unread = 0
    @Published public var versionInfo: VersionInfo?
    @Published public var events: [TaskEvent] = []
    @Published public var lastEventSeq: Int
    @Published public var eventConnected = false

    // 对话
    @Published public var currentAgent = "hermes"
    @Published public var chatSessions: [String: [SessionItem]] = [:]
    @Published public var currentSessionId: [String: String] = [:]
    @Published public var messages: [String: [ChatMessage]] = ["hermes": [], "dsh": []]
    @Published public var streaming: [String: Bool] = ["hermes": false, "dsh": false]
    @Published public var pendingText: [String: String] = [:]
    @Published public var pendingStatus: [String: String] = [:]
    @Published public var drafts: [String: String] = [:]
    @Published public var chatError: String?

    // v0.3.1 附件 / 会话本地覆盖层
    @Published public var attachments: [String: [AttachmentItem]] = [:]
    @Published public var sessionOverlay: [String: SessionOverlayItem] = [:]
    @Published public var showArchivedSessions = false
    @Published public var sessionSort = "updated"

    // 原生能力
    @Published public var biometricEnabled: Bool
    @Published public var locked = false
    @Published public var biometricAvailable = false
    @Published public var elevatedRemaining = 0

    public static let appVersion = "0.3.2"
    private var eventTask: Task<Void, Never>?
    private var lastEventRefresh: Date = .distantPast

    public init() {
        let saved = UserDefaults.standard.string(forKey: "nexus.serverURL")
        self.serverURL = saved ?? "https://120.53.91.20:8082/nexus"
        self.cookie = KeychainStore.load(key: "session_cookie")
        self.csrf = KeychainStore.load(key: "csrf")
        self.lastEventSeq = UserDefaults.standard.integer(forKey: "nexus.lastEventSeq")
        self.biometricEnabled = UserDefaults.standard.bool(forKey: "nexus.biometric")
        for a in ["hermes", "dsh"] {
            if let d = UserDefaults.standard.string(forKey: "nexus.draft.\(a)") { drafts[a] = d }
        }
    }

    public var client: APIClient {
        let url = URL(string: serverURL.trimmingCharacters(in: .whitespacesAndNewlines)) ?? URL(string: "https://120.53.91.20:8082/nexus")!
        return APIClient(baseURL: url, cookie: cookie, csrf: csrf)
    }

    public func agent(_ id: String) -> Agent? { agents.first { $0.id == id } }
    public func agentName(_ id: String) -> String { agent(id)?.displayName ?? (id == "ops" ? "运维" : id.uppercased()) }

    // MARK: 启动与认证
    public func onAppear() async {
        if booting { await bootstrap() }
    }

    public func bootstrap() async {
        defer { booting = false }
        guard cookie != nil else { return }
        do {
            let me: MeResponse = try await client.decode(MeResponse.self, path: "api/me")
            if me.authenticated == true {
                csrf = me.csrf
                if let csrf { KeychainStore.save(csrf, key: "csrf") }
                authenticated = true
                if biometricEnabled {
                    biometricAvailable = checkBiometric()
                    locked = true
                }
                startEventStream()
                await refreshAll()
            } else {
                clearCredentials()
            }
        } catch {
            // 网络异常时保留 Keychain 凭据，回到登录页可重试；不静默清除
            authenticated = false
        }
    }

    public func login(password: String) async {
        loginBusy = true; loginError = nil
        defer { loginBusy = false }
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "https" else {
            loginError = "必须使用 HTTPS 入口（例如 https://120.53.91.20:8082/nexus）"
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
        } catch {
            loginError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func logout() async {
        eventTask?.cancel(); eventTask = nil
        await client.logout()
        clearCredentials()
    }

    private func clearCredentials() {
        cookie = nil; csrf = nil; authenticated = false; locked = false
        KeychainStore.delete(key: "session_cookie")
        KeychainStore.delete(key: "csrf")
        agents = []; tasks = TaskListResponse(); projects = []; devices = []; ops = nil; notifications = []; unread = 0
        chatSessions = [:]; currentSessionId = [:]; messages = ["hermes": [], "dsh": []]; streaming = ["hermes": false, "dsh": false]
    }

    private func handleUnauthorized() {
        if authenticated {
            eventTask?.cancel(); eventTask = nil
            clearCredentials()
            loginError = "登录已失效，请重新登录"
        }
    }

    // MARK: 数据刷新
    public func refreshAll() async {
        async let a: [Agent] = fetchAgents()
        async let t: TaskListResponse = fetchTasks()
        async let p: [ProjectItem] = fetchProjects()
        async let d: [DeviceItem] = fetchDevices()
        async let o: OpsResponse? = fetchOps()
        async let n: NotifResponse? = fetchNotifications()
        async let v: VersionInfo? = fetchVersion()
        let (aa, tt, pp, dd, oo, nn, vv) = await (a, t, p, d, o, n, v)
        agents = aa; tasks = tt; projects = pp; devices = dd
        if let oo { ops = oo }
        if let nn { notifications = nn.items ?? []; unread = nn.unread ?? 0 }
        if let vv { versionInfo = vv }
    }

    private func fetchAgents() async -> [Agent] {
        do { let r: AgentsResponse = try await client.decode(AgentsResponse.self, path: "api/agents"); return r.agents ?? [] }
        catch let e as APIError { if e.statusCode == 401 { handleUnauthorized() }; return agents }
        catch { return agents }
    }
    private func fetchTasks() async -> TaskListResponse {
        do { return try await client.decode(TaskListResponse.self, path: "api/tasks") }
        catch let e as APIError { if e.statusCode == 401 { handleUnauthorized() }; return tasks }
        catch { return tasks }
    }
    private func fetchProjects() async -> [ProjectItem] {
        do { let r: ProjectsResponse = try await client.decode(ProjectsResponse.self, path: "api/projects"); return r.projects ?? [] }
        catch { return projects }
    }
    private func fetchDevices() async -> [DeviceItem] {
        do { let r: DevicesResponse = try await client.decode(DevicesResponse.self, path: "api/devices"); return r.devices ?? [] }
        catch { return devices }
    }
    private func fetchOps() async -> OpsResponse? {
        do { return try await client.decode(OpsResponse.self, path: "api/ops") } catch { return ops }
    }
    private func fetchNotifications() async -> NotifResponse? {
        do { return try await client.decode(NotifResponse.self, path: "api/notifications") } catch { return nil }
    }
    private func fetchVersion() async -> VersionInfo? {
        do { return try await client.decode(VersionInfo.self, path: "api/version") } catch { return nil }
    }

    public func refreshTasks() async { tasks = await fetchTasks() }
    public func refreshDevices() async { devices = await fetchDevices() }
    public func refreshOps() async { if let o = await fetchOps() { ops = o } }
    public func refreshNotifications() async {
        if let n = await fetchNotifications() { notifications = n.items ?? []; unread = n.unread ?? 0 }
    }
    public func refreshProjects() async { projects = await fetchProjects() }

    public func markRead(_ id: String) async {
        let body = try? JSONSerialization.data(withJSONObject: ["ids": [id]])
        _ = try? await client.raw("api/notifications/read", method: "POST", body: body)
        await refreshNotifications()
    }
    public func markAllRead() async {
        let body = try? JSONSerialization.data(withJSONObject: ["all": true])
        _ = try? await client.raw("api/notifications/read", method: "POST", body: body)
        await refreshNotifications()
    }

    public func taskDetail(agent: String, id: String, kind: String = "session") async throws -> TaskDetail {
        try await client.decode(TaskDetail.self, path: "api/tasks/\(agent)/\(id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id)?kind=\(kind)")
    }
    public func projectDetail(_ id: String) async throws -> ProjectDetail {
        try await client.decode(ProjectDetail.self, path: "api/projects/\(id)")
    }
    public func stopTask(agent: String, id: String) async -> String? {
        do {
            _ = try await client.raw("api/agents/\(agent)/sessions/\(id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id)/stop", method: "POST", body: Data("{}".utf8))
            await refreshTasks()
            return nil
        } catch { return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }

    // MARK: 实时任务事件（SSE，断线续接 + 去重）
    public func startEventStream() {
        eventTask?.cancel()
        eventTask = Task { [weak self] in
            await self?.eventLoop()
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
                    if http.statusCode >= 400 { throw APIError.http(http.statusCode, "事件流失败") }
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
                            if ev.seq <= lastEventSeq && ev.seq != 0 { /* still allow on first */ }
                            events.append(ev)
                            if events.count > 200 { events.removeFirst(events.count - 200) }
                            if ev.type.hasPrefix("task.") {
                                let now = Date()
                                if now.timeIntervalSince(lastEventRefresh) > 1.0 {
                                    lastEventRefresh = now
                                    Task { [weak self] in await self?.refreshTasks() }
                                }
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
        await refreshAll()
        await loadSessions(currentAgent)
    }

    // MARK: 对话
    public func setCurrentAgent(_ agent: String) {
        currentAgent = agent
        Task { await loadSessions(agent) }
    }

    public func loadSessions(_ agent: String) async {
        guard agent == "hermes" || agent == "dsh" else { return }
        do {
            let r: SessionsResponse = try await client.decode(SessionsResponse.self, path: "api/agents/\(agent)/sessions")
            let list = r.sessions ?? []
            await loadOverlay(agent)
            chatSessions[agent] = list
            if currentSessionId[agent] == nil || !list.contains(where: { $0.id == currentSessionId[agent] }) {
                let pick = list.first(where: { !sessionArchived(agent, $0) }) ?? list.first
                currentSessionId[agent] = pick?.id
            }
            if let sid = currentSessionId[agent] {
                await loadMessages(agent, sid: sid)
            } else {
                messages[agent] = []
            }
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
        } catch {}
    }

    public func loadMessages(_ agent: String, sid: String) async {
        do {
            let r: MessagesResponse = try await client.decode(MessagesResponse.self, path: "api/agents/\(agent)/sessions/\(sid.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sid)/messages")
            messages[agent] = (r.messages ?? []).compactMap { row in
                guard let role = row.role, let text = row.text, !text.isEmpty else { return nil }
                return ChatMessage(role: role, text: text, ts: row.ts ?? 0)
            }
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
        } catch {}
    }

    // MARK: v0.3.1 会话本地覆盖层（重命名 / 归档 / 取消归档）
    public func loadOverlay(_ agent: String) async {
        guard let r: SessionOverlayListResponse = try? await client.decode(SessionOverlayListResponse.self, path: "api/sessions/overlay?agent=\(agent)") else { return }
        for item in (r.items ?? []) {
            if let sid = item.session_id {
                sessionOverlay["\(agent):\(sid)"] = item
            }
        }
    }

    public func sessionTitle(_ agent: String, _ s: SessionItem) -> String {
        if let o = sessionOverlay["\(agent):\(s.id)"], let t = o.title, !t.isEmpty { return t }
        return s.title ?? "未命名会话"
    }

    public func sessionArchived(_ agent: String, _ s: SessionItem) -> Bool {
        if let o = sessionOverlay["\(agent):\(s.id)"], o.archived_set == true { return o.archived == true }
        return s.archived == true
    }

    public func visibleSessions(_ agent: String, search: String = "") -> [SessionItem] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = (chatSessions[agent] ?? []).filter { s in
            if !showArchivedSessions && sessionArchived(agent, s) { return false }
            if q.isEmpty { return true }
            return sessionTitle(agent, s).lowercased().contains(q) || (s.preview ?? "").lowercased().contains(q)
        }
        return filtered.sorted { a, b in
            if sessionSort == "title" { return sessionTitle(agent, a).localizedCaseInsensitiveCompare(sessionTitle(agent, b)) == .orderedAscending }
            if sessionSort == "created" { return (a.created_at ?? 0) > (b.created_at ?? 0) }
            return (a.updated_at ?? 0) > (b.updated_at ?? 0)
        }
    }

    @discardableResult
    public func renameSession(_ agent: String, _ sid: String, title: String) async -> String? {
        await updateOverlay(agent, sid, title: title, archived: nil)
    }

    @discardableResult
    public func archiveSession(_ agent: String, _ sid: String) async -> String? {
        await updateOverlay(agent, sid, title: nil, archived: true)
    }

    @discardableResult
    public func unarchiveSession(_ agent: String, _ sid: String) async -> String? {
        await updateOverlay(agent, sid, title: nil, archived: false)
    }

    private func updateOverlay(_ agent: String, _ sid: String, title: String?, archived: Bool?) async -> String? {
        var payload: [String: Any] = [:]
        if let title { payload["title"] = title }
        if let archived { payload["archived"] = archived }
        guard !payload.isEmpty else { return nil }
        do {
            let body = try JSONSerialization.data(withJSONObject: payload)
            let enc = sid.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sid
            let r: SessionOverlayUpdateResponse = try await client.decode(SessionOverlayUpdateResponse.self, path: "api/agents/\(agent)/sessions/\(enc)/overlay", method: "PATCH", body: body)
            if let o = r.overlay, let oid = o.session_id {
                sessionOverlay["\(agent):\(oid)"] = o
            }
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: v0.3.1 附件
    public func attachmentsKey(_ agent: String, _ sid: String) -> String { "\(agent):\(sid)" }

    public func loadAttachments(_ agent: String, _ sid: String) async {
        do {
            let enc = sid.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sid
            let r: AttachmentListResponse = try await client.decode(AttachmentListResponse.self, path: "api/agents/\(agent)/sessions/\(enc)/attachments")
            attachments[attachmentsKey(agent, sid)] = r.items ?? []
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
        } catch {}
    }

    public func attachmentPreview(agent: String, sid: String, id: String) async throws -> AttachmentPreview {
        let enc = sid.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sid
        return try await client.decode(AttachmentPreview.self, path: "api/agents/\(agent)/sessions/\(enc)/attachments/\(id)/preview")
    }

    public func attachmentData(agent: String, sid: String, id: String, inline: Bool = false) async throws -> Data {
        let enc = sid.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sid
        let suffix = inline ? "?inline=1" : ""
        let (data, _) = try await client.raw("api/agents/\(agent)/sessions/\(enc)/attachments/\(id)/download\(suffix)")
        return data
    }

    public func deleteAttachment(agent: String, sid: String, id: String) async -> String? {
        do {
            let enc = sid.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sid
            _ = try await client.raw("api/agents/\(agent)/sessions/\(enc)/attachments/\(id)", method: "DELETE")
            await loadAttachments(agent, sid)
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    public func selectSession(_ agent: String, _ sid: String) async {
        currentSessionId[agent] = sid
        await loadMessages(agent, sid: sid)
    }

    public func newSession(_ agent: String) async -> String? {
        do {
            let body = try JSONSerialization.data(withJSONObject: ["title": "新会话"])
            let r: CreateSessionResponse = try await client.decode(CreateSessionResponse.self, path: "api/agents/\(agent)/sessions", method: "POST", body: body)
            if let s = r.session {
                var list = chatSessions[agent] ?? []
                list.insert(s, at: 0)
                chatSessions[agent] = list
                currentSessionId[agent] = s.id
                messages[agent] = []
                return s.id
            }
            return nil
        } catch {
            chatError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    public func draft(for agent: String) -> String { drafts[agent] ?? "" }
    public func setDraft(_ text: String, for agent: String) {
        drafts[agent] = text
        UserDefaults.standard.set(text, forKey: "nexus.draft.\(agent)")
    }

    public func send(_ agent: String, text: String, images: [Data] = [], files: [PendingAttachment] = []) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !images.isEmpty || !files.isEmpty else { return }
        guard streaming[agent] != true else { return }
        if currentSessionId[agent] == nil || currentSessionId[agent]?.isEmpty == true {
            _ = await newSession(agent)
        }
        guard let sid = currentSessionId[agent], !sid.isEmpty else { return }
        // 先上传到 Nexus 附件托管；任一失败则不发送
        var uploaded: [AttachmentItem] = []
        for f in files {
            do {
                let item = try await client.uploadAttachment(agent: agent, sid: sid, name: f.name, mimeType: f.mimeType, data: f.data)
                uploaded.append(item)
            } catch {
                chatError = "附件上传失败：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
                return
            }
        }
        let refs = uploaded.compactMap { $0.ref }.joined(separator: "\n")
        var sendText = trimmed
        if !refs.isEmpty { sendText = trimmed.isEmpty ? refs : trimmed + "\n\n" + refs }
        let localText = trimmed.isEmpty ? (files.isEmpty ? "［图片］" : "［附件］") : trimmed
        messages[agent, default: []].append(ChatMessage(role: "user", text: localText, attachments: uploaded))
        setDraft("", for: agent)
        streaming[agent] = true
        pendingText[agent] = ""
        pendingStatus[agent] = "正在连接…"
        chatError = nil
        Haptics.impact()
        var payload: [String: Any] = ["text": sendText]
        if !images.isEmpty {
            payload["images"] = images.enumerated().map { idx, data in
                ["data": data.base64EncodedString(), "mediaType": "image/jpeg", "name": "image-\(idx + 1).jpg"]
            }
        }
        let body = try? JSONSerialization.data(withJSONObject: payload)
        var finished = false
        do {
            let req = client.makeRequest("api/agents/\(agent)/sessions/\(sid.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sid)/message", method: "POST", body: body, timeout: 3600)
            let (bytes, resp) = try await APIClient.streamSession.bytes(for: req)
            if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
                let data = try await bytes.reduce(into: Data()) { $0.append($1) }
                throw APIError.http(http.statusCode, APIClient.errorMessage(data, status: http.statusCode))
            }
            var parser = SSEParser()
            for try await line in bytes.lines {
                if let frame = parser.feed(line: line) {
                    guard let data = frame.data.data(using: .utf8), let ev = try? JSONDecoder().decode(ChatEvent.self, from: data) else { continue }
                    switch ev.type {
                    case "delta": pendingText[agent, default: ""] += ev.text ?? ""
                    case "status": pendingStatus[agent] = ev.stage ?? ""
                    case "tool":
                        let label = ev.phase == "started" ? "正在调用 \(ev.name ?? "工具")" : "工具完成 · \(ev.name ?? "")"
                        pendingStatus[agent] = label
                    case "done":
                        finished = true
                        var final = pendingText[agent] ?? ""
                        if final.isEmpty { final = ev.text ?? "" }
                        if final.isEmpty { final = "（已停止或本轮未产生文本）" }
                        messages[agent, default: []].append(ChatMessage(role: "assistant", text: final))
                        pendingText[agent] = ""; pendingStatus[agent] = ""; streaming[agent] = false
                    case "error":
                        pendingStatus[agent] = "⚠️ \(ev.message ?? "运行失败")"
                    default: break
                    }
                }
            }
            if !finished && streaming[agent] == true {
                let partial = pendingText[agent] ?? ""
                if !partial.isEmpty {
                    messages[agent, default: []].append(ChatMessage(role: "assistant", text: partial, interrupted: true))
                } else if let st = pendingStatus[agent], !st.isEmpty {
                    messages[agent, default: []].append(ChatMessage(role: "assistant", text: "⚠️ \(st)"))
                } else {
                    messages[agent, default: []].append(ChatMessage(role: "assistant", text: "（连接已结束，未收到回复）"))
                }
            }
        } catch {
            if streaming[agent] == true {
                let partial = pendingText[agent] ?? ""
                if !partial.isEmpty { messages[agent, default: []].append(ChatMessage(role: "assistant", text: partial, interrupted: true)) }
                messages[agent, default: []].append(ChatMessage(role: "assistant", text: "⚠️ \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"))
            }
        }
        pendingText[agent] = ""; pendingStatus[agent] = ""; streaming[agent] = false
        Haptics.success()
        await loadSessions(agent)
    }

    public func stop(_ agent: String) async {
        guard let sid = currentSessionId[agent], streaming[agent] == true else { return }
        pendingStatus[agent] = "正在请求停止…"
        _ = try? await client.raw("api/agents/\(agent)/sessions/\(sid.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sid)/stop", method: "POST", body: Data("{}".utf8))
    }

    // MARK: URL 深链（快捷指令可用 nexus://chat?agent=hermes）
    public func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "nexus" else { return }
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if let agent = comps?.queryItems?.first(where: { $0.name == "agent" })?.value,
           ["hermes", "dsh"].contains(agent) {
            currentAgent = agent
            Task { await loadSessions(agent) }
        }
        NotificationCenter.default.post(name: Notification.Name("nexusOpenChat"), object: nil)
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
            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解锁天枢 Nexus") { success, _ in cont.resume(returning: success) }
        }
        if ok { locked = false }
        return ok
    }

    private struct UnlockResponse: Codable { var ok: Bool?; var elevated_remaining: Int?; var detail: String?; var error: String? }

    public func unlockSensitive(password: String) async -> String? {
        do {
            let body = try JSONSerialization.data(withJSONObject: ["password": password])
            let r: UnlockResponse = try await client.decode(UnlockResponse.self, path: "api/security/unlock", method: "POST", body: body)
            elevatedRemaining = r.elevated_remaining ?? 600
            return nil
        } catch { return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
    }

    public func deviceAction(device: String, action: String) async -> String? {
        do {
            let body = try JSONSerialization.data(withJSONObject: ["action": action])
            _ = try await client.raw("api/devices/\(device)/action", method: "POST", body: body)
            await refreshDevices()
            return nil
        } catch {
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            if let e = error as? APIError, e.statusCode == 403 { elevatedRemaining = 0 }
            return msg
        }
    }

    public var updateAvailable: Bool {
        guard let v = versionInfo, v.available == true, let latest = v.latest else { return false }
        return latest != AppModel.appVersion
    }
}

public struct AgentsResponse: Codable { public var agents: [Agent]?; public var fetched_at: Int? }
