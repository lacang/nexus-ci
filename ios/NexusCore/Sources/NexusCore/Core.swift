import Foundation
import SwiftUI
import Security
#if canImport(UIKit)
import UIKit
#endif

// MARK: - JSONValue
public enum JSONValue: Codable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let d = try? c.decode(Double.self) { self = .number(d); return }
        if let s = try? c.decode(String.self) { self = .string(s); return }
        if let a = try? c.decode([JSONValue].self) { self = .array(a); return }
        if let o = try? c.decode([String: JSONValue].self) { self = .object(o); return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "不支持的 JSON 值")
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .object(let o): try c.encode(o)
        case .array(let a): try c.encode(a)
        case .null: try c.encodeNil()
        }
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    public var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .number(let n): return n == n.rounded() ? String(Int(n)) : String(format: "%.2f", n)
        case .bool(let b): return b ? "是" : "否"
        default: return nil
        }
    }
    public var doubleValue: Double? {
        switch self {
        case .number(let n): return n
        case .string(let s): return Double(s)
        default: return nil
        }
    }
    public var intValue: Int? {
        switch self {
        case .number(let n): return Int(n)
        case .string(let s): return Int(s)
        default: return nil
        }
    }
    public var boolValue: Bool? {
        switch self {
        case .bool(let b): return b
        case .number(let n): return n != 0
        case .string(let s): return s == "true" || s == "1"
        default: return nil
        }
    }
    public var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }
    public var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }
    public var displayText: String {
        switch self {
        case .null: return ""
        case .array(let a): return a.map { $0.displayText }.joined(separator: "、")
        case .object(let o): return o.map { "\($0.key): \($0.value.displayText)" }.sorted().joined(separator: "；")
        default: return stringValue ?? ""
        }
    }
}

// MARK: - API 模型
public struct Agent: Codable, Identifiable, Equatable {
    public let id: String
    public var name: String?
    public var role: String?
    public var color: String?
    public var status: String?
    public var latency_ms: Int?
    public var detail: String?
    public var version: String?
    public var current: String?
    public var session_count: Int?
    public var running_count: Int?
    public var online: Bool?
    public var can_chat: Bool?
    public var capabilities: [String]?

    public var displayName: String { name ?? id }
    public var displayRole: String { role ?? "" }
    public var isOnline: Bool { status == "online" }
    public var statusText: String {
        switch status { case "online": return "在线"; case "offline": return "离线"; default: return "未接入" }
    }
}

public struct SessionItem: Codable, Identifiable, Equatable {
    public var id: String
    public var title: String?
    public var agent: String?
    public var live: Bool?
    public var archived: Bool?
    public var created_at: Int?
    public var updated_at: Int?
    public var preview: String?
    public var message_count: Int?
    public var tool_count: Int?
    public var cwd: String?
    public var tokens: JSONValue?
}

public struct MessageRow: Codable, Equatable {
    public var id: String?
    public var role: String?
    public var text: String?
    public var ts: Int?
}

// MARK: - v0.3.1 附件 / 会话覆盖层模型
public struct AttachmentItem: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String?
    public var media_type: String?
    public var kind: String?
    public var size: Int?
    public var sha256: String?
    public var created_at: Int?
    public var agent: String?
    public var session_id: String?
    public var server_path: String?
    public var download_url: String?
    public var preview_url: String?
    public var ref: String?
}

public struct AttachmentListResponse: Codable {
    public var items: [AttachmentItem]?
    public var count: Int?
    public var total_bytes: Int?
    public var max_file_bytes: Int?
    public var allowed_extensions: [String]?
}

public struct AttachmentUploadResponse: Codable {
    public var ok: Bool?
    public var attachment: AttachmentItem?
}

public struct AttachmentPreview: Codable {
    public var ok: Bool?
    public var id: String?
    public var name: String?
    public var media_type: String?
    public var size: Int?
    public var kind: String?
    public var text: String?
    public var truncated: Bool?
    public var url: String?
    public var note: String?
    public var download_url: String?
}

public struct PendingAttachment: Identifiable, Equatable {
    public let id: UUID
    public var name: String
    public var mimeType: String
    public var data: Data
    public init(id: UUID = UUID(), name: String, mimeType: String, data: Data) {
        self.id = id; self.name = name; self.mimeType = mimeType; self.data = data
    }
}

public struct SessionOverlayItem: Codable, Equatable {
    public var agent: String?
    public var session_id: String?
    public var title: String?
    public var archived: Bool?
    public var archived_set: Bool?
    public var updated_at: Int?
    public var renamed_at: Int?
    public var archived_at: Int?
}

public struct SessionOverlayListResponse: Codable {
    public var items: [SessionOverlayItem]?
    public var count: Int?
    public var source: String?
}

public struct SessionOverlayUpdateResponse: Codable {
    public var ok: Bool?
    public var overlay: SessionOverlayItem?
}

public func nexusMimeType(forFileName name: String) -> String {
    let ext = (name as NSString).pathExtension.lowercased()
    switch ext {
    case "png": return "image/png"
    case "jpg", "jpeg": return "image/jpeg"
    case "webp": return "image/webp"
    case "gif": return "image/gif"
    case "md", "markdown": return "text/markdown"
    case "json": return "application/json"
    case "csv": return "text/csv"
    case "pdf": return "application/pdf"
    default: return "text/plain"
    }
}

public struct SessionsResponse: Codable { public var agent: String?; public var sessions: [SessionItem]? }
public struct MessagesResponse: Codable {
    public var agent: String?
    public var session_id: String?
    public var messages: [MessageRow]?
    public var activities: [JSONValue]?
    public var last_seq: Int?
}

public struct TaskItem: Codable, Identifiable, Equatable {
    public var id: String
    public var agent: String?
    public var kind: String?
    public var title: String?
    public var status: String?
    public var stage: String?
    public var detail: String?
    public var updated_at: Int?
    public var started_at: JSONValue?
    public var tool_count: Int?
    public var can_stop: Bool?
    public var enabled: Bool?
    public var schedule: String?
    public var last_status: String?
    public var last_error: String?
    public var running: Bool?
    public var tokens: JSONValue?
    public var jobs: [JSONValue]?
    public var todos: [JSONValue]?
    public var state: String?
}

public struct TaskListResponse: Codable {
    public var active: [TaskItem]?
    public var scheduled: [TaskItem]?
    public var history: [TaskItem]?
    public var errors: [String: String]?
    public var fetched_at: Int?
}

public struct TimelineItem: Codable, Equatable {
    public var seq: Int?
    public var type: String?
    public var label: String?
    public var text: String?
    public var ts: Int?
}

public struct Deliverable: Codable, Equatable {
    public var type: String?
    public var name: String?
    public var text: String?
    public var ts: Int?
}

public struct TaskProtocol: Codable, Equatable {
    public var goal: String?
    public var goal_detail: JSONValue?
    public var stage: String?
    public var current_tools: [JSONValue]?
    public var completed: [JSONValue]?
    public var blockers: [JSONValue]?
    public var subtasks: [JSONValue]?
    public var jobs: [JSONValue]?
    public var started_at: JSONValue?
    public var elapsed_sec: Int?
    public var tokens: JSONValue?
    public var cost: JSONValue?
    public var deliverables: [Deliverable]?
    public var last_output: JSONValue?
    public var timeline_count: Int?
    public var source: String?
}

public struct TaskDetail: Codable {
    public var agent: String?
    public var id: String?
    public var title: String?
    public var kind: String?
    public var session: SessionItem?
    public var timeline: [TimelineItem]?
    public var activities: [JSONValue]?
    public var jobs: [JSONValue]?
    public var todos: [JSONValue]?
    public var taskProtocol: TaskProtocol?
    public var job: JSONValue?
    public var fetched_at: Int?
    enum CodingKeys: String, CodingKey {
        case agent, id, title, kind, session, timeline, activities, jobs, todos
        case taskProtocol = "protocol"
        case job, fetched_at
    }
}

public struct DeviceItem: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String?
    public var type: String?
    public var icon: String?
    public var subtitle: String?
    public var status: String?
    public var online: Bool?
    public var summary: String?
    public var detail: JSONValue?
    public var last_seen: Int?
    public var actions: [String]?
    public var requires_unlock: Bool?
    public var source: String?
    public var displayName: String { name ?? id }
    public var statusText: String {
        switch status ?? (online == true ? "online" : "offline") {
        case "online": return "在线"; case "offline": return "离线"; case "fault": return "故障"; case "unconfigured": return "未配置"; case "unavailable": return "未接入"; default: return "离线"
        }
    }
}
public struct DevicesResponse: Codable { public var devices: [DeviceItem]?; public var fetched_at: Int? }

public struct CommitInfo: Codable, Equatable { public var hash: String?; public var at: String?; public var subject: String? }
public struct ProjectItem: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String?
    public var title: String?
    public var status: String?
    public var priority: String?
    public var dir: String?
    public var updated: String?
    public var exists: Bool?
    public var has_project_md: Bool?
    public var repo: String?
    public var indexed_status: String?
    public var last_commit: CommitInfo?
    public var displayTitle: String { title ?? name ?? id }
}
public struct ProjectsResponse: Codable { public var projects: [ProjectItem]?; public var source: String?; public var fetched_at: Int? }
public struct ProjectDetail: Codable {
    public var project: ProjectItem?
    public var project_md: String?
    public var related_sessions: [SessionItem]?
    public var related_tasks: [TaskItem]?
    public var source: String?
    public var fetched_at: Int?
}

public struct NotifItem: Codable, Identifiable, Equatable {
    public var id: String
    public var agent: String?
    public var kind: String?
    public var title: String?
    public var detail: String?
    public var time: Int?
    public var sessionId: String?
    public var unread: Bool?
}
public struct NotifResponse: Codable { public var items: [NotifItem]?; public var unread: Int?; public var dsh_error: String? }

public struct HostInfo: Codable {
    public var online: Bool?
    public var ncpu: Int?
    public var load: [Double]?
    public var mem_total: Double?
    public var mem_used: Double?
    public var mem_avail: Double?
    public var disk_total: Double?
    public var disk_used: Double?
    public var disk_avail: Double?
    public var disk_pct: String?
    public var boot: String?
    public var kernel: String?
    public var error: String?
}
public struct UsageInfo: Codable {
    public var hermes: JSONValue?
    public var dsh: JSONValue?
    public var errors: [String: String]?
}
public struct JobsInfo: Codable {
    public var hermes: [TaskItem]?
    public var dsh: [TaskItem]?
    public var errors: [String: String]?
}
public struct CertItem: Codable, Identifiable, Equatable {
    public var host: String?
    public var path: String?
    public var not_after: String?
    public var days_left: Double?
    public var error: String?
    public var id: String { host ?? path ?? UUID().uuidString }
}
public struct CertInfo: Codable {
    public var ok: Bool?
    public var error: String?
    public var certs: [CertItem]?
    public var timer: String?
    public var checked_at: String?
    public var errors: String?
    public var source: String?
    public var fetched_at: Int?
}
public struct AiopsInfo: Codable {
    public var ok: Bool?
    public var error: String?
    public var heartbeat: JSONValue?
    public var open_incidents: [JSONValue]?
    public var recent_incidents: [JSONValue]?
    public var repairs: [JSONValue]?
    public var workflows: [JSONValue]?
    public var pending_approvals: [JSONValue]?
    public var token_daily: [JSONValue]?
    public var source: String?
    public var version: String?
    public var fetched_at: Int?
}
public struct VoiceService: Codable, Identifiable, Equatable {
    public var name: String?
    public var status: String?
    public var detail: String?
    public var id: String { name ?? UUID().uuidString }
}
public struct RealtimeInfo: Codable { public var enabled: Bool?; public var note: String?; public var protocol_reserved: Bool? }
public struct VoiceInfo: Codable {
    public var ok: Bool?
    public var services: [VoiceService]?
    public var realtime: RealtimeInfo?
    public var source: String?
    public var fetched_at: Int?
}
public struct AuditItem: Codable, Identifiable, Equatable {
    public var ts: Int?
    public var event: String?
    public var detail: String?
    public var ip: String?
    public var id: String { "\(ts ?? 0)-\(event ?? "")-\(detail ?? "")" }
}
public struct OpsResponse: Codable {
    public var host: HostInfo?
    public var agents: [Agent]?
    public var usage: UsageInfo?
    public var jobs: JobsInfo?
    public var guardInfo: JSONValue?
    public var certificates: CertInfo?
    public var aiops: AiopsInfo?
    public var voice: VoiceInfo?
    public var audit: [AuditItem]?
    public var notification_unread: Int?
    public var fetched_at: Int?
    enum CodingKeys: String, CodingKey {
        case host, agents, usage, jobs
        case guardInfo = "guard"
        case certificates, aiops, voice, audit, notification_unread, fetched_at
    }
}

public struct VersionInfo: Codable {
    public var latest: String?
    public var current: String?
    public var available: Bool?
    public var min_ios: String?
    public var notes: [String]?
    public var ipa_url: String?
    public var sha256: String?
    public var published_at: String?
    public var source: String?
    public var checked_at: Int?
}
public struct LoginResponse: Codable {
    public var ok: Bool?
    public var csrf: String?
    public var secure: Bool?
    public var error: String?
    public var detail: String?
}
public struct MeResponse: Codable {
    public var authenticated: Bool?
    public var csrf: String?
    public var elevated_remaining: Int?
}
public struct TaskEvent: Codable, Equatable {
    public var seq: Int
    public var ts: Int?
    public var type: String
    public var agent: String?
    public var task_id: String?
    public var data: JSONValue?
}

// MARK: - SSE
public struct SSEFrame: Equatable {
    public var id: String?
    public var event: String?
    public var data: String
    public init(id: String? = nil, event: String? = nil, data: String) { self.id = id; self.event = event; self.data = data }
}

public struct SSEParser {
    private var id: String?
    private var event: String?
    private var dataLines: [String] = []
    public init() {}
    public mutating func feed(line: String) -> SSEFrame? {
        let raw = line.hasSuffix("\r") ? String(line.dropLast()) : line
        if raw.isEmpty {
            guard !dataLines.isEmpty else { id = nil; event = nil; return nil }
            let frame = SSEFrame(id: id, event: event, data: dataLines.joined(separator: "\n"))
            id = nil; event = nil; dataLines = []
            return frame
        }
        if raw.hasPrefix(":") { return nil }
        let parts = raw.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let field = String(parts[0])
        var value = parts.count > 1 ? String(parts[1]) : ""
        if value.hasPrefix(" ") { value.removeFirst() }
        switch field {
        case "id": id = value
        case "event": event = value
        case "data": dataLines.append(value)
        default: break
        }
        return nil
    }
}

// MARK: - API 客户端
public enum APIError: LocalizedError {
    case http(Int, String)
    case invalidResponse
    case decoding(String)
    case noCredential

    public var errorDescription: String? {
        switch self {
        case .http(let code, let msg): return msg.isEmpty ? "请求失败（\(code)）" : msg
        case .invalidResponse: return "服务端响应无效"
        case .decoding(let m): return "数据解析失败：\(m)"
        case .noCredential: return "尚未登录"
        }
    }
    public var statusCode: Int? { if case .http(let c, _) = self { return c }; return nil }
}

public struct APIClient {
    public var baseURL: URL
    public var cookie: String?
    public var csrf: String?

    public init(baseURL: URL, cookie: String? = nil, csrf: String? = nil) {
        self.baseURL = baseURL; self.cookie = cookie; self.csrf = csrf
    }

    public func url(_ path: String) -> URL {
        let base = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let p = path.hasPrefix("/") ? String(path.dropFirst()) : path
        return URL(string: base + "/" + p) ?? baseURL
    }

    public func makeRequest(_ path: String, method: String = "GET", body: Data? = nil, lastEventID: String? = nil, timeout: TimeInterval = 30) -> URLRequest {
        var req = URLRequest(url: url(path))
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let cookie { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
        if method != "GET", let csrf { req.setValue(csrf, forHTTPHeaderField: "X-Nexus-CSRF") }
        if let lastEventID { req.setValue(lastEventID, forHTTPHeaderField: "Last-Event-ID") }
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    public static let streamSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 3600
        cfg.timeoutIntervalForResource = 0
        cfg.httpShouldSetCookies = false
        cfg.httpCookieStorage = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg)
    }()

    public static let plainSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.httpShouldSetCookies = false
        cfg.httpCookieStorage = nil
        cfg.timeoutIntervalForRequest = 20
        return URLSession(configuration: cfg)
    }()

    public func raw(_ path: String, method: String = "GET", body: Data? = nil) async throws -> (Data, HTTPURLResponse) {
        let req = makeRequest(path, method: method, body: body)
        do {
            let (data, resp) = try await APIClient.plainSession.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw APIError.invalidResponse }
            if http.statusCode >= 400 {
                let msg = APIClient.errorMessage(data, status: http.statusCode)
                throw APIError.http(http.statusCode, msg)
            }
            return (data, http)
        } catch let e as APIError { throw e }
    }

    public func decode<T: Decodable>(_ type: T.Type, path: String, method: String = "GET", body: Data? = nil) async throws -> T {
        let (data, _) = try await raw(path, method: method, body: body)
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw APIError.decoding(String(describing: error)) }
    }

    public static func errorMessage(_ data: Data, status: Int) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let d = obj["detail"] as? String, !d.isEmpty { return d }
            if let e = obj["error"] as? String, !e.isEmpty { return e }
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        return text.isEmpty ? "请求失败（\(status)）" : String(text.prefix(160))
    }

    public static func extractSessionCookie(_ response: HTTPURLResponse) -> String? {
        let candidates: [String] = [response.value(forHTTPHeaderField: "Set-Cookie") ?? ""] + response.allHeaderFields.compactMap { k, v in
            String(describing: k).lowercased() == "set-cookie" ? (v as? String) : nil
        }
        for sc in candidates {
            if let r = sc.range(of: "nexus_session=") {
                let rest = sc[r.lowerBound...]
                let end = rest.firstIndex(of: ";") ?? rest.endIndex
                return String(rest[..<end])
            }
        }
        return nil
    }

    /// 登录：返回 (cookie=nexus_session=...，csrf)。不自动保存，由 AppModel 写入 Keychain。
    public static func login(baseURL: URL, password: String) async throws -> (cookie: String, csrf: String, secure: Bool) {
        let client = APIClient(baseURL: baseURL)
        let body = try JSONSerialization.data(withJSONObject: ["password": password])
        let req = client.makeRequest("api/login", method: "POST", body: body)
        let (data, resp) = try await APIClient.plainSession.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw APIError.invalidResponse }
        if http.statusCode >= 400 { throw APIError.http(http.statusCode, APIClient.errorMessage(data, status: http.statusCode)) }
        let login = try JSONDecoder().decode(LoginResponse.self, from: data)
        guard let cookie = APIClient.extractSessionCookie(http), let csrf = login.csrf, !csrf.isEmpty else {
            throw APIError.invalidResponse
        }
        return (cookie, csrf, login.secure ?? false)
    }

    // MARK: v0.3.1 附件上传（multipart/form-data，复用 Cookie + CSRF）
    public func uploadAttachment(agent: String, sid: String, name: String, mimeType: String, data: Data) async throws -> AttachmentItem {
        let enc = { (v: String) -> String in v.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? v }
        let boundary = "----NexusBoundary\(UUID().uuidString)"
        let safeName = name.replacingOccurrences(of: "\"", with: "_")
            .replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let path = "api/agents/\(enc(agent))/sessions/\(enc(sid))/attachments"
        var req = URLRequest(url: url(path))
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if let cookie { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
        if let csrf { req.setValue(csrf, forHTTPHeaderField: "X-Nexus-CSRF") }
        req.httpBody = body
        let (respData, resp) = try await APIClient.plainSession.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw APIError.invalidResponse }
        if http.statusCode >= 400 {
            throw APIError.http(http.statusCode, APIClient.errorMessage(respData, status: http.statusCode))
        }
        do {
            let decoded = try JSONDecoder().decode(AttachmentUploadResponse.self, from: respData)
            guard let item = decoded.attachment else { throw APIError.invalidResponse }
            return item
        } catch let e as APIError { throw e } catch { throw APIError.decoding(String(describing: error)) }
    }

    public func attachmentURL(agent: String, sid: String, attachmentId: String, inline: Bool = false) -> URL {
        let enc = { (v: String) -> String in v.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? v }
        let suffix = inline ? "?inline=1" : ""
        return url("api/agents/\(enc(agent))/sessions/\(enc(sid))/attachments/\(enc(attachmentId))/download\(suffix)")
    }

    public func logout(passwordless: Bool = true) async {
        let req = makeRequest("api/logout", method: "POST", body: Data("{}".utf8))
        _ = try? await APIClient.plainSession.data(for: req)
    }
}

// MARK: - Keychain（凭据只存本机 Keychain，不存明文文件）
public enum KeychainStore {
    static let service = "com.tianshu.nexus"

    @discardableResult
    public static func save(_ value: String, key: String) -> Bool {
        delete(key: key)
        guard let data = value.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    public static func load(key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func delete(key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - 触觉 / 颜色 / 格式化
public enum Haptics {
    @MainActor
    public static func impact() {
        #if canImport(UIKit) && os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }
    @MainActor
    public static func success() {
        #if canImport(UIKit) && os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }
}

public extension Color {
    init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: h).scanHexInt64(&int)
        let r, g, b: UInt64
        switch h.count {
        case 3: (r, g, b) = ((int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: (r, g, b) = (int >> 16, int >> 8 & 0xFF, int & 0xFF)
        default: (r, g, b) = (0, 0, 0)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: 1)
    }
}

public struct Palette {
    public let scheme: ColorScheme
    public init(_ scheme: ColorScheme) { self.scheme = scheme }
    public var bg: Color { scheme == .dark ? Color(hex: "#070a13") : Color(hex: "#f2f5fb") }
    public var bg2: Color { scheme == .dark ? Color(hex: "#0b1022") : Color(hex: "#e8eef9") }
    public var card: Color { scheme == .dark ? Color.white.opacity(0.05) : Color.white.opacity(0.85) }
    public var border: Color { scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08) }
    public var text: Color { scheme == .dark ? Color(hex: "#eef2ff") : Color(hex: "#0e1628") }
    public var muted: Color { scheme == .dark ? Color(hex: "#8b95b2") : Color(hex: "#64708c") }
    public var accent: Color { scheme == .dark ? Color(hex: "#5eead4") : Color(hex: "#0f9f8a") }
    public var accent2: Color { scheme == .dark ? Color(hex: "#7c9cff") : Color(hex: "#4f6bf0") }
    public var hermes: Color { scheme == .dark ? Color(hex: "#ffb454") : Color(hex: "#d97706") }
    public var dsh: Color { scheme == .dark ? Color(hex: "#5eead4") : Color(hex: "#0d9488") }
    public var bad: Color { Color(hex: "#fb7185") }
    public var warn: Color { Color(hex: "#fbbf24") }
    public var ok: Color { Color(hex: "#34d399") }
    public func agentColor(_ id: String) -> Color {
        switch id { case "hermes": return hermes; case "dsh": return dsh; case "codex": return Color(hex: "#a78bfa"); case "ops": return Color(hex: "#7dd3fc"); default: return accent }
    }
}

public func nexusTimeAgo(_ ms: Int?) -> String {
    guard let ms, ms > 0 else { return "—" }
    let date = Date(timeIntervalSince1970: Double(ms) / (ms > 10_000_000_000 ? 1000.0 : 1.0))
    let diff = Date().timeIntervalSince(date)
    if diff < 60 { return "刚刚" }
    if diff < 3600 { return "\(Int(diff / 60)) 分钟前" }
    if diff < 86400 { return "\(Int(diff / 3600)) 小时前" }
    if diff < 172800 { return "昨天" }
    let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "MM-dd HH:mm"
    return f.string(from: date)
}

public func nexusClock(_ ts: Int?) -> String {
    guard let ts, ts > 0 else { return "—" }
    let date = Date(timeIntervalSince1970: Double(ts) / (ts > 10_000_000_000 ? 1000.0 : 1.0))
    let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "MM-dd HH:mm:ss"
    return f.string(from: date)
}

public func nexusTokens(_ value: Double?) -> String {
    guard let v = value, v.isFinite else { return "—" }
    if v >= 100_000_000 { return String(format: "%.2f 亿", v / 100_000_000) }
    if v >= 10_000 { return String(format: "%.1f 万", v / 10_000) }
    return String(Int(v))
}

// MARK: - Markdown 分块（UI 与自测共用）
public enum MarkdownBlock {
    case prose(String)
    case code(String, String)
}

public func parseMarkdownBlocks(_ text: String) -> [MarkdownBlock] {
    var blocks: [MarkdownBlock] = []
    var prose: [String] = []
    var code: [String] = []
    var inCode = false
    var lang = ""
    for line in text.components(separatedBy: "\n") {
        if line.hasPrefix("```") {
            if inCode {
                blocks.append(.code(lang, code.joined(separator: "\n")))
                code = []; inCode = false; lang = ""
            } else {
                if !prose.isEmpty { blocks.append(.prose(prose.joined(separator: "\n"))); prose = [] }
                inCode = true; lang = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            }
        } else if inCode {
            code.append(line)
        } else {
            prose.append(line)
        }
    }
    if inCode { blocks.append(.code(lang, code.joined(separator: "\n"))) }
    if !prose.isEmpty { blocks.append(.prose(prose.joined(separator: "\n"))) }
    return blocks
}

