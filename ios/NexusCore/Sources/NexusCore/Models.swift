import Foundation
import SwiftUI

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
        throw DecodingError.dataCorruptedError(in: c, debugDescription: CoreL10n.string("不支持的 JSON 值"))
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
        case .bool(let b): return b ? CoreL10n.string("是") : CoreL10n.string("否")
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
    public var prettyText: String {
        guard let data = try? JSONEncoder().encode(self),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let out = String(data: pretty, encoding: .utf8) else { return displayText }
        return out
    }
}

// MARK: - 导航 / 引擎

/// 旧 Hermes 原生会话 API（`/api/agents/hermes/sessions`）的编译门控。
/// 默认关闭：对话 Tab 使用 NexusHermesKitUI 的 Hermes 工作区（Gateway WS）。
public enum HermesLegacyGating {
    public static var legacyLoadingEnabled: Bool {
        #if NEXUS_HERMES_UI_LEGACY
        return true
        #else
        return false
        #endif
    }

    /// 默认非 legacy 构建拒绝旧 Hermes 会话 API 的任何调用（列表/消息/发送/停止）。
    public static func allowsLegacyRequest(path: String) -> Bool {
        if path.hasPrefix("api/agents/hermes/sessions") { return legacyLoadingEnabled }
        return true
    }
}

public enum NexusTab: Int, CaseIterable, Hashable {
    case dot, chat, tasks, dsh, resources, projects, devices
    public var title: String {
        switch self {
        case .dot: return CoreL10n.string("简报")
        case .chat: return CoreL10n.string("对话")
        case .tasks: return CoreL10n.string("任务")
        case .dsh: return CoreL10n.string("DSH")
        case .resources: return CoreL10n.string("资源")
        case .projects: return CoreL10n.string("工程")
        case .devices: return CoreL10n.string("设备")
        }
    }

    /// 实际可见的一级 Tab（与 RootView.MainTabs 保持一致；macOS 无 DSH 入口）。
    public static var primaryTabs: [NexusTab] {
        #if os(iOS)
        return [.dot, .chat, .tasks, .dsh, .resources]
        #else
        return [.dot, .chat, .tasks, .resources]
        #endif
    }
}

public enum ResourceSection: String, CaseIterable, Hashable {
    case projects, devices
    public var title: String {
        switch self {
        case .projects: return CoreL10n.string("工程")
        case .devices: return CoreL10n.string("设备")
        }
    }
}

public enum OpsCenterSection: String, Equatable {
    case attention, messages
}

/// 对话页引擎。DSH 不再作为对话引擎：DSH 统一收敛到「DSH」Tab（原生入口 + DSH 控制台）。
public enum ChatEngine: Hashable {
    case provider(String)
    case hermes
    case codex

    public var storageKey: String {
        switch self {
        case .provider(let id): return "provider:\(id)"
        case .hermes: return "hermes"
        case .codex: return "codex"
        }
    }
    public init?(storageKey: String) {
        switch storageKey {
        case "hermes": self = .hermes
        case "codex": self = .codex
        default:
            if storageKey.hasPrefix("provider:") {
                let id = String(storageKey.dropFirst("provider:".count))
                if !id.isEmpty { self = .provider(id); return }
            }
            return nil
        }
    }
    public var isProvider: Bool { if case .provider = self { return true }; return false }
    public var providerId: String? { if case .provider(let id) = self { return id }; return nil }
    public var agentId: String? {
        switch self {
        case .hermes: return "hermes"
        case .codex: return "codex"
        default: return nil
        }
    }
}

public struct NexusTarget: Codable, Equatable, Identifiable {
    public var type: String
    public var id: String
    public var agent: String?
    public init(type: String, id: String, agent: String? = nil) {
        self.type = type; self.id = id; self.agent = agent
    }
    enum CodingKeys: String, CodingKey { case type, id, agent }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = (try? c.decode(String.self, forKey: .type)) ?? "unknown"
        if let s = try? c.decode(String.self, forKey: .id) { id = s }
        else if let i = try? c.decode(Int.self, forKey: .id) { id = String(i) }
        else { id = "" }
        agent = try? c.decode(String.self, forKey: .agent)
    }
}

public struct QAPair: Identifiable, Equatable {
    public let label: String
    public let value: String
    public var id: String { label }
    public init(label: String, value: String) { self.label = label; self.value = value }
}

public struct ChatMessage: Identifiable, Equatable {
    public let id: UUID
    public var role: String
    public var text: String
    public var ts: Int
    public var interrupted: Bool
    public var attachments: [AttachmentItem]
    public var localImages: [Data]
    public var model: String?
    public init(id: UUID = UUID(), role: String, text: String, ts: Int = Int(Date().timeIntervalSince1970 * 1000), interrupted: Bool = false, attachments: [AttachmentItem] = [], localImages: [Data] = [], model: String? = nil) {
        self.id = id; self.role = role; self.text = text; self.ts = ts
        self.interrupted = interrupted; self.attachments = attachments
        self.localImages = localImages; self.model = model
    }
}

// MARK: - 旧版基础模型（登录 / 会话 / 附件）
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
    public var isOnline: Bool { status == "online" || online == true }
    public var statusText: String {
        switch status { case "online": return CoreL10n.string("在线"); case "offline": return CoreL10n.string("离线"); default: return online == true ? CoreL10n.string("在线") : CoreL10n.string("未接入") }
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

public struct SessionsResponse: Codable { public var agent: String?; public var sessions: [SessionItem]? }
public struct MessagesResponse: Codable {
    public var agent: String?
    public var session_id: String?
    public var messages: [MessageRow]?
    public var activities: [JSONValue]?
    public var last_seq: Int?
}

public struct AgentsResponse: Codable { public var agents: [Agent]?; public var fetched_at: Int? }

public struct CreateSessionResponse: Codable {
    public var agent: String?
    public var session: SessionItem?
}

public struct TaskEvent: Codable, Equatable {
    public var seq: Int
    public var ts: Int?
    public var type: String
    public var agent: String?
    public var task_id: String?
    public var data: JSONValue?
}

public struct EventHistoryResponse: Codable {
    public var events: [TaskEvent]?
    public var max_seq: Int?
}

// MARK: - 版本 / 登录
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

// MARK: - 通知（v0.4 增加 target / actionable）
public struct NotifItem: Codable, Identifiable, Equatable {
    public var id: String
    public var agent: String?
    public var kind: String?
    public var title: String?
    public var detail: String?
    public var time: Int?
    public var sessionId: String?
    public var unread: Bool?
    public var target: NexusTarget?
    public var actionable: Bool?
}
public struct NotifResponse: Codable {
    public var items: [NotifItem]?
    public var unread: Int?
    public var dsh_error: String?
}

// MARK: - 模型供应商与普通聊天
public struct ProviderTest: Codable, Equatable {
    public var ok: Bool?
    public var latency_ms: Int?
    public var at: Int?
    public var error: String?
    public var models: [String]?
}
public struct Provider: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var kind: String?
    public var base_url: String?
    public var configured: Bool?
    public var key_source: String?
    public var key_hint: String?
    public var models: [String]?
    public var selected_model: String?
    public var enabled: Bool?
    public var custom: Bool?
    public var test: ProviderTest?
    public var note: String?

    public var isConfigured: Bool { configured == true }
    public var isCustom: Bool { custom == true }
    public var isEnabled: Bool { enabled != false }
    public var keySourceLabel: String {
        switch key_source {
        case "env": return CoreL10n.string("环境变量")
        case "file": return CoreL10n.string("本机密钥文件")
        case "stored": return CoreL10n.string("用户填写")
        case "none": return CoreL10n.string("未配置")
        default: return key_source ?? CoreL10n.string("未配置")
        }
    }
}
public struct ProvidersResponse: Codable { public var providers: [Provider]?; public var presets: [String]? }
public struct ProviderResponse: Codable { public var provider: Provider? }
public struct ProviderTestResponse: Codable {
    public var ok: Bool?
    public var latency_ms: Int?
    public var models: [String]?
    public var error: String?
}
public struct ChatSessionInfo: Codable, Identifiable, Equatable {
    public var id: String
    public var provider: String?
    public var title: String?
    public var model: String?
    public var created_at: Int?
    public var updated_at: Int?
    public var message_count: Int?
}
public struct ChatSessionsResponse: Codable { public var sessions: [ChatSessionInfo]? }
public struct ChatSessionResponse: Codable { public var session: ChatSessionInfo? }
public struct ChatHistoryMessage: Codable, Equatable {
    public var id: String?
    public var role: String?
    public var content: String?
    public var ts: Int?
    public var model: String?
    public var usage: JSONValue?
}
public struct ChatUsage: Codable, Equatable {
    public var input: Int?
    public var output: Int?
    public var total: Int?
}
public struct ChatHistoryResponse: Codable {
    public var session: ChatSessionInfo?
    public var messages: [ChatHistoryMessage]?
    public var usage: ChatUsage?
}
public struct ChatImagePayload: Codable, Equatable {
    public var media_type: String
    public var data: String
    public init(media_type: String, data: String) { self.media_type = media_type; self.data = data }
}

// MARK: - Dot
public struct DotMemoryFile: Codable, Equatable {
    public var name: String?
    public var path: String?
    public var updated_at: Int?
    public var facts: [String]?
    public var displayName: String { name ?? path.map { ($0 as NSString).lastPathComponent } ?? CoreL10n.string("记忆文件") }
}
public struct DotMemory: Codable, Equatable {
    public var files: [DotMemoryFile]?
    public var updated_at: Int?
}
public struct DotCounts: Codable, Equatable {
    public var active_tasks: Int?
    public var scheduled_tasks: Int?
    public var attention: Int?
}
public struct DotStatus: Codable, Equatable {
    public var online: Bool?
    public var agent: String?
    public var session_id: String?
    public var session_title: String?
    public var session_created_at: JSONValue?
    public var memory: DotMemory?
    public var counts: DotCounts?
    public var fetched_at: Int?
    public var error: String?
}
public struct DotSessionInfo: Codable, Equatable {
    public var id: String?
    public var title: String?
    public var created_at: JSONValue?
}
public struct DotSessionResponse: Codable { public var session: DotSessionInfo? }
public struct DotBriefingSummary: Codable, Equatable {
    public var active_tasks: Int?
    public var scheduled_tasks: Int?
    public var attention_count: Int?
}
public struct DotBriefing: Codable, Equatable {
    public var summary: DotBriefingSummary?
    public var items: [AttentionItem]?
    public var generated_at: Int?
}

// MARK: - 运维 / 太医
public struct IncidentAction: Codable, Equatable {
    public var ts: Int?
    public var action_id: String?
    public var status: String?
    public var detail: String?
}
public struct IncidentRelated: Codable, Equatable {
    public var device: String?
    public var project: String?
    public var task: JSONValue?
}
public struct IncidentTimestamps: Codable, Equatable {
    public var first_seen: Int?
    public var last_seen: Int?
    public var updated_at: Int?
}
public struct Incident: Codable, Identifiable, Equatable {
    public var id: String
    public var title: String?
    public var severity: String?
    public var status: String?
    public var what_happened: String?
    public var impact: String?
    public var resolved: Bool?
    public var resolved_at: JSONValue?
    public var resolution: String?
    public var actions: [IncidentAction]?
    public var need_user: Bool?
    public var need_user_reason: String?
    public var how_to_handle: String?
    public var target: NexusTarget?
    public var related: IncidentRelated?
    public var timestamps: IncidentTimestamps?
    public var source: String?
}
public struct IncidentsResponse: Codable {
    public var incidents: [Incident]?
    public var workflows: [JSONValue]?
    public var quiet: Bool?
    public var source: String?
    public var fetched_at: Int?
}
public struct AttentionItem: Codable, Identifiable, Equatable {
    public var id: String
    public var source: String?
    public var kind: String?
    public var severity: String?
    public var title: String?
    public var what: String?
    public var impact: String?
    public var resolved: Bool?
    public var taiyi_actions: [String]?
    public var need_user: Bool?
    public var how_to_handle: String?
    public var target: NexusTarget?
    public var ts: Int?
}
public struct AttentionResponse: Codable {
    public var items: [AttentionItem]?
    public var count: Int?
    public var quiet: Bool?
    public var fetched_at: Int?
}

// MARK: - 任务中心 v2
public struct TaskActionV2: Codable, Equatable, Identifiable {
    public var ts: Int?
    public var name: String?
    public var detail: String?
    public var status: String?
    public var id: String { "\(ts ?? 0)-\(name ?? "")-\(detail ?? "")-\(status ?? "")" }

    private enum CodingKeys: String, CodingKey { case ts, name, detail, status }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ts = c.nexusDecodeMillis(forKey: .ts)
        name = c.nexusDecodeString(forKey: .name)
        detail = c.nexusDecodeString(forKey: .detail)
        status = c.nexusDecodeString(forKey: .status)
    }
}
public struct TaskResultV2: Codable, Equatable, Identifiable {
    public var name: String?
    public var text: String?
    public var url: String?
    public var id: String { "\(name ?? "")|\(url ?? "")|\(text?.prefix(60) ?? "")" }
}
public struct TaskConsumption: Codable, Equatable {
    public var tokens: JSONValue?
    public var cost_usd: Double?
    public var source: String?
}
public struct TaskV2: Codable, Identifiable, Equatable {
    public var id: String
    public var agent: String?
    public var device: String?
    public var kind: String?
    public var title: String?
    public var goal: String?
    public var stage: String?
    public var status: String?
    public var started_at: Int?
    public var updated_at: Int?
    public var finished_at: Int?
    public var elapsed_sec: Int?
    public var actions: [TaskActionV2]?
    public var completed: [String]?
    public var results: [TaskResultV2]?
    public var blockers: [String]?
    public var consumption: TaskConsumption?
    public var next_plan: String?
    public var deliverables: [TaskResultV2]?
    public var can_stop: Bool?
    public var source: String?

    private enum CodingKeys: String, CodingKey {
        case id, agent, device, kind, title, goal, stage, status
        case started_at, updated_at, finished_at, elapsed_sec
        case actions, completed, results, blockers, consumption
        case next_plan, deliverables, can_stop, source
    }

    /// Lenient decoding: every timestamp accepts epoch ms/seconds numbers or
    /// ISO-8601 strings; invalid/missing values become nil. No single bad field
    /// may fail the whole tasks page.
    public init(from decoder: Decoder) throws {
        guard let c = try? decoder.container(keyedBy: CodingKeys.self) else {
            id = ""
            agent = nil; device = nil; kind = nil; title = nil; goal = nil; stage = nil; status = nil
            started_at = nil; updated_at = nil; finished_at = nil; elapsed_sec = nil
            actions = nil; completed = nil; results = nil; blockers = nil; consumption = nil
            next_plan = nil; deliverables = nil; can_stop = nil; source = nil
            return
        }
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        agent = c.nexusDecodeString(forKey: .agent)
        device = c.nexusDecodeString(forKey: .device)
        kind = c.nexusDecodeString(forKey: .kind)
        title = c.nexusDecodeString(forKey: .title)
        goal = c.nexusDecodeString(forKey: .goal)
        stage = c.nexusDecodeString(forKey: .stage)
        status = c.nexusDecodeString(forKey: .status)
        started_at = c.nexusDecodeMillis(forKey: .started_at)
        updated_at = c.nexusDecodeMillis(forKey: .updated_at)
        finished_at = c.nexusDecodeMillis(forKey: .finished_at)
        elapsed_sec = c.nexusDecodeInt(forKey: .elapsed_sec)
        actions = try? c.decode([TaskActionV2].self, forKey: .actions)
        completed = try? c.decode([String].self, forKey: .completed)
        results = try? c.decode([TaskResultV2].self, forKey: .results)
        blockers = try? c.decode([String].self, forKey: .blockers)
        consumption = try? c.decode(TaskConsumption.self, forKey: .consumption)
        next_plan = c.nexusDecodeString(forKey: .next_plan)
        deliverables = try? c.decode([TaskResultV2].self, forKey: .deliverables)
        can_stop = try? c.decode(Bool.self, forKey: .can_stop)
        source = c.nexusDecodeString(forKey: .source)
    }
}
public struct TasksV2Response: Codable {
    public var tasks: [TaskV2]?
    public var scheduled: [TaskV2]?
    public var history: [TaskV2]?
    public var errors: [String: String]?
    public var fetched_at: Int?

    private enum CodingKeys: String, CodingKey { case tasks, scheduled, history, errors, fetched_at }

    public init(from decoder: Decoder) throws {
        guard let c = try? decoder.container(keyedBy: CodingKeys.self) else {
            tasks = nil; scheduled = nil; history = nil; errors = nil; fetched_at = nil
            return
        }
        // Non-object entries decode as placeholder TaskV2 with empty id; drop them.
        tasks = (try? c.decode([TaskV2].self, forKey: .tasks))?.filter { !$0.id.isEmpty }
        scheduled = (try? c.decode([TaskV2].self, forKey: .scheduled))?.filter { !$0.id.isEmpty }
        history = (try? c.decode([TaskV2].self, forKey: .history))?.filter { !$0.id.isEmpty }
        errors = try? c.decode([String: String].self, forKey: .errors)
        fetched_at = c.nexusDecodeMillis(forKey: .fetched_at)
    }
}
public struct TaskV2Event: Codable, Equatable {
    public var seq: Int?
    public var ts: Int?
    public var type: String?
    public var data: JSONValue?

    private enum CodingKeys: String, CodingKey { case seq, ts, type, data }

    public init(from decoder: Decoder) throws {
        guard let c = try? decoder.container(keyedBy: CodingKeys.self) else {
            seq = nil; ts = nil; type = nil; data = nil
            return
        }
        seq = c.nexusDecodeInt(forKey: .seq)
        ts = c.nexusDecodeMillis(forKey: .ts)
        type = c.nexusDecodeString(forKey: .type)
        data = try? c.decode(JSONValue.self, forKey: .data)
    }
}
public struct TimelineItem: Codable, Equatable {
    public var seq: Int?
    public var type: String?
    public var label: String?
    public var text: String?
    public var ts: Int?

    private enum CodingKeys: String, CodingKey { case seq, type, label, text, ts }

    public init(from decoder: Decoder) throws {
        guard let c = try? decoder.container(keyedBy: CodingKeys.self) else {
            seq = nil; type = nil; label = nil; text = nil; ts = nil
            return
        }
        seq = c.nexusDecodeInt(forKey: .seq)
        type = c.nexusDecodeString(forKey: .type)
        label = c.nexusDecodeString(forKey: .label)
        text = c.nexusDecodeString(forKey: .text)
        ts = c.nexusDecodeMillis(forKey: .ts)
    }
}
public struct TaskV2Detail: Codable {
    public var task: TaskV2?
    public var events: [TaskV2Event]?
    public var timeline: [TimelineItem]?

    private enum CodingKeys: String, CodingKey { case task, events, timeline }

    public init(from decoder: Decoder) throws {
        guard let c = try? decoder.container(keyedBy: CodingKeys.self) else {
            task = nil; events = nil; timeline = nil
            return
        }
        task = try? c.decode(TaskV2.self, forKey: .task)
        events = try? c.decode([TaskV2Event].self, forKey: .events)
        timeline = try? c.decode([TimelineItem].self, forKey: .timeline)
    }
}

// MARK: - 工程中心 v2
public struct ProjectCapabilityV2: Codable, Equatable, Identifiable {
    public var name: String?
    public var detail: String?
    public var evidence: String?
    public var id: String { "\(name ?? "")-\(evidence ?? "")" }
}
public struct ProjectAssetV2: Codable, Equatable, Identifiable {
    public var name: String?
    public var kind: String?
    public var location: String?
    public var evidence: String?
    public var id: String { "\(name ?? "")-\(location ?? "")" }
}
public struct ProjectOutcomeV2: Codable, Equatable, Identifiable {
    public var name: String?
    public var evidence: String?
    public var id: String { "\(name ?? "")-\(evidence ?? "")" }
}
public struct ProjectIssueV2: Codable, Equatable, Identifiable {
    public var title: String?
    public var detail: String?
    public var evidence: String?
    public var id: String { "\(title ?? "")-\(evidence ?? "")" }
}
public struct ProjectNextActionV2: Codable, Equatable, Identifiable {
    public var action: String?
    public var evidence: String?
    public var id: String { "\(action ?? "")-\(evidence ?? "")" }
}
public struct ProjectEvidence: Codable, Equatable, Identifiable {
    public var label: String?
    public var path: String?
    public var url: String?
    public var id: String { "\(label ?? "")-\(path ?? "")-\(url ?? "")" }
}
public struct ProjectDocItem: Codable, Equatable, Identifiable {
    public var title: String?
    public var path: String?
    public var id: String { "\(title ?? "")-\(path ?? "")" }
}
public struct ProjectGitCommit: Codable, Equatable, Identifiable {
    public var hash: String?
    public var at: JSONValue?
    public var subject: String?
    public var id: String { "\(hash ?? "")-\(subject ?? "")" }
}
public struct ProjectSecondary: Codable, Equatable {
    public var docs: [ProjectDocItem]?
    public var sessions: [SessionItem]?
    public var git: [ProjectGitCommit]?
    public var updated_at: JSONValue?
}
public struct ProjectV2: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String?
    public var aliases: [String]?
    public var status: String?
    public var stage: String?
    public var priority: String?
    public var updated: String?
    public var goal: String?
    public var capabilities: [ProjectCapabilityV2]?
    public var assets: [ProjectAssetV2]?
    public var outcomes: [ProjectOutcomeV2]?
    public var issues: [ProjectIssueV2]?
    public var next_actions: [ProjectNextActionV2]?
    public var evidence: [ProjectEvidence]?
    public var secondary: ProjectSecondary?
    public var source: String?
    public var displayName: String { name ?? id }
}
public struct ProjectV2Response: Codable {
    public var projects: [ProjectV2]?
    public var fetched_at: Int?
}
public struct ProjectV2Detail: Codable {
    public var project: ProjectV2?
    public var project_md: String?
    public var related_sessions: [SessionItem]?
    public var related_tasks: [JSONValue]?
    public var fetched_at: Int?
}

// MARK: - DSH Server
public struct DshStatus: Codable, Equatable {
    public var online: Bool?
    public var version: String?
    public var plugin_version: String?
    public var workspaces_count: Int?
    public var sessions_count: Int?
    public var capabilities: [String]?
    public var fetched_at: Int?
    public var error: String?
}
public struct WorkspaceItem: Codable, Equatable, Identifiable {
    public var id: String?
    public var path: String
    public var title: String?
    public var session_ids: [String]?
    public var stableId: String { id ?? path }
}
public struct WorkspacesResponse: Codable { public var workspaces: [WorkspaceItem]? }
public struct DirEntry: Codable, Equatable, Identifiable {
    public var name: String?
    public var path: String?
    public var size: Int?
    public var mtime_ms: Int?
    public var mime: String?
    public var id: String { path ?? name ?? UUID().uuidString }
}
public struct DirectoryListing: Codable {
    public var path: String?
    public var parent: String?
    public var dirs: [DirEntry]?
    public var files: [DirEntry]?
}
public struct FileContent: Codable {
    public var path: String?
    public var name: String?
    public var size: Int?
    public var mime: String?
    public var content: String?
    public var encoding: String?
    public var truncated: Bool?
}
public struct DshModelItem: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String?
    public var context_window: Int?
    public var reasoning: JSONValue?
    public var displayName: String { name ?? id }
}
public struct DshModelGroup: Codable, Equatable {
    public var provider: String
    public var models: [DshModelItem]?
}
public struct DshModelDefault: Codable, Equatable {
    public var provider: String?
    public var model: String?
    public var reasoning_effort: String?
}
public struct DshModelsResponse: Codable {
    public var `default`: DshModelDefault?
    public var groups: [DshModelGroup]?
    public var reasoning_efforts: JSONValue?
    public var count: Int?
}
public struct DshSessionConfig: Codable, Equatable {
    public var provider: String?
    public var model: String?
    public var reasoning_effort: String?
}
public struct DshScheduleItem: Codable, Equatable, Identifiable {
    public var id: String?
    public var title: String?
    public var status: String?
    public var enabled: Bool?
    public var running: Bool?
    public var schedule: String?
    public var next_run_at: JSONValue?
    public var last_run_at: JSONValue?
    public var stableId: String { id ?? title ?? "schedule" }
}
public struct DshSchedulesResponse: Codable { public var items: [DshScheduleItem]? }
public struct DshUsageResponse: Codable { public var usage: JSONValue? }

// MARK: - 设备 / 文件
public struct CpuMetrics: Codable, Equatable {
    public var cores: Int?
    public var usage_pct: Double?
    public var load: [Double]?
}
public struct MemMetrics: Codable, Equatable {
    public var total: Double?
    public var used: Double?
    public var available: Double?
}
public struct DiskMetrics: Codable, Equatable {
    public var total: Double?
    public var used: Double?
    public var available: Double?
    public var pct: Double?
}
public struct NetMetrics: Codable, Equatable {
    public var rx_bytes: Double?
    public var tx_bytes: Double?
    public var rx_rate: Double?
    public var tx_rate: Double?
    public var interfaces: [JSONValue]?
}
public struct ServerMetrics: Codable, Equatable {
    public var cpu: CpuMetrics?
    public var memory: MemMetrics?
    public var disk: DiskMetrics?
    public var network: NetMetrics?
}
public struct ServerContainer: Codable, Equatable {
    public var name: String?
    public var image: String?
    public var status: String?
    public var state: String?
    public var ports: JSONValue?
}
public struct ServerImage: Codable, Equatable {
    public var repo: String?
    public var tag: String?
    public var size: Double?
    public var id: String?
}
public struct ServerService: Codable, Equatable {
    public var name: String?
    public var state: String?
    public var sub: String?
}
public struct ServerCron: Codable, Equatable {
    public var user: String?
    public var schedule: String?
    public var command: String?
}
public struct ServerAgent: Codable, Equatable {
    public var name: String?
    public var status: String?
    public var pid: Int?
}
public struct ServerApiHealth: Codable, Equatable {
    public var name: String?
    public var url: String?
    public var ok: Bool?
    public var status: JSONValue?
    public var latency_ms: Double?
}
public struct ServerStorage: Codable, Equatable {
    public var mount: String?
    public var total: Double?
    public var used: Double?
    public var available: Double?
    public var pct: Double?
}
public struct ServerBackup: Codable, Equatable {
    public var path: String?
    public var size: Double?
    public var mtime: JSONValue?
}
public struct ServerPanel: Codable {
    public var online: Bool?
    public var hostname: String?
    public var os: String?
    public var kernel: String?
    public var uptime_sec: Double?
    public var metrics: ServerMetrics?
    public var containers: [ServerContainer]?
    public var images: [ServerImage]?
    public var services: [ServerService]?
    public var cron: [ServerCron]?
    public var agents: [ServerAgent]?
    public var api_health: [ServerApiHealth]?
    public var storage: [ServerStorage]?
    public var backups: [ServerBackup]?
    public var actions_allowed: [String]?
    public var fetched_at: Int?
    public var source: String?
    public var error: String?
}
public struct ContainerLogsResponse: Codable {
    public var name: String?
    public var logs: String?
}
public struct MacBridgeInfo: Codable, Equatable {
    public var ok: Bool?
    public var version: String?
}
public struct MacDshInfo: Codable, Equatable {
    public var running: Bool?
    public var version: String?
    public var cli_path: String?
    public var profile: String?
}
public struct MacCodexInfo: Codable, Equatable {
    public var version: String?
    public var auth: Bool?
}
public struct DeviceCapability: Codable, Equatable, Identifiable {
    public var name: String?
    public var available: Bool?
    public var detail: String?
    public var reason: String?
    public var id: String { "\(name ?? "")-\(detail ?? "")-\(reason ?? "")" }
}
public struct MacStatus: Codable {
    public var online: Bool?
    public var host: String?
    public var os: String?
    public var bridge: MacBridgeInfo?
    public var dsh: MacDshInfo?
    public var codex: MacCodexInfo?
    public var workspaces_count: Int?
    public var capabilities: [DeviceCapability]?
    public var fetched_at: Int?
    public var error: String?
}
public struct MacWorkspace: Codable, Equatable {
    public var path: String
    public var title: String?
    public var exists: Bool?
}
public struct MacWorkspacesResponse: Codable { public var workspaces: [MacWorkspace]? }
public struct MacSessionItem: Codable, Identifiable, Equatable {
    public var id: String
    public var title: String?
    public var updated_at: Int?
    public var created_at: Int?
    public var cwd: String?
    public var source: String?
}
public struct MacSessionsResponse: Codable {
    public var sessions: [MacSessionItem]?
    public var note: String?
}
public struct MacTaskItem: Codable, Identifiable, Equatable {
    public var id: String
    public var title: String?
    public var prompt: String?
    public var status: String?
    public var created_at: Int?
    public var started_at: Int?
    public var finished_at: Int?
    public var cwd: String?
    public var exit_code: Int?
    public var output_excerpt: String?
    public var error: String?
}
public struct MacTasksResponse: Codable {
    public var tasks: [MacTaskItem]?
    public var note: String?
}
public struct MacTaskEvent: Codable, Equatable {
    public var seq: Int?
    public var ts: Int?
    public var type: String?
    public var text: String?
}
public struct MacTaskDetail: Codable {
    public var task: MacTaskItem?
    public var events: [MacTaskEvent]?
}
public struct MacScheduleItem: Codable, Equatable {
    public var name: String?
    public var source: String?
    public var schedule: String?
    public var status: String?
    public var last_exit: Int?
    public var path: String?
}
public struct MacSchedulesResponse: Codable { public var items: [MacScheduleItem]? }
public struct MacModelItem: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String?
    public var provider: String?
    public var displayName: String { name ?? id }
}
public struct MacModelsResponse: Codable {
    public var models: [MacModelItem]?
    public var `default`: String?
    public var note: String?
}
public struct MacPanel: Codable {
    public var online: Bool?
    public var hostname: String?
    public var os: String?
    public var model: String?
    public var uptime_sec: Double?
    public var metrics: JSONValue?
    public var projects: [JSONValue]?
    public var dsh: MacDshInfo?
    public var codex: MacCodexInfo?
    public var processes: [MacProcess]?
    public var services: [MacService]?
    public var files_roots: [String]?
    public var capabilities: [DeviceCapability]?
    public var actions_allowed: [String]?
    public var fetched_at: Int?
    public var source: String?
    public var error: String?
}
public struct MacProcess: Codable, Equatable {
    public var name: String?
    public var pid: Int?
    public var cpu: JSONValue?
    public var mem: JSONValue?
}
public struct MacService: Codable, Equatable {
    public var label: String?
    public var status: String?
}
public struct GenericDeviceInfo: Codable, Identifiable {
    public var id: String
    public var name: String?
    public var online: Bool?
    public var status: String?
    public var summary: String?
    public var detail: JSONValue?
    public var capabilities: [DeviceCapability]?
    public var source: String?
    public var fetched_at: Int?
}
public struct GenericDevicePanelResponse: Codable { public var device: GenericDeviceInfo? }
public struct UploadResponse: Codable {
    public var ok: Bool?
    public var path: String?
    public var size: Int?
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
        case "online": return CoreL10n.string("在线"); case "offline": return CoreL10n.string("离线"); case "fault": return CoreL10n.string("故障"); case "unconfigured": return CoreL10n.string("未配置"); case "unavailable": return CoreL10n.string("未接入"); default: return CoreL10n.string("离线")
        }
    }
}
public struct DevicesResponse: Codable { public var devices: [DeviceItem]?; public var fetched_at: Int? }

// MARK: - Codex
public struct CodexStatus: Codable {
    public var online: Bool?
    public var version: String?
    public var auth: Bool?
    public var detail: String?
    public var latency_ms: Int?
    public var source: String?
    public var error: String?
}
public struct CodexSessionItem: Codable, Identifiable, Equatable {
    public var id: String
    public var title: String?
    public var live: Bool?
    public var created_at: Int?
    public var updated_at: Int?
}
public struct CodexSessionsResponse: Codable { public var sessions: [CodexSessionItem]? }
public struct CodexSessionResponse: Codable { public var session: CodexSessionItem? }
public struct CodexMessagesResponse: Codable {
    public var session: CodexSessionItem?
    public var messages: [ChatHistoryMessage]?
    public var activities: [JSONValue]?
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

public struct StreamEvent: Codable, Equatable {
    public var type: String
    public var text: String?
    public var stage: String?
    public var message: JSONValue?
    public var name: String?
    public var phase: String?
    public var session_id: String?
    public var usage: ChatUsage?
    public var deliverable: JSONValue?
    public var data: JSONValue?

    public var messageText: String? {
        guard let m = message else { return nil }
        if let s = m.stringValue { return s }
        if let s = m["content"]?.stringValue { return s }
        if let s = m["text"]?.stringValue { return s }
        return nil
    }
    public var messageModel: String? {
        message?["model"]?.stringValue
    }
}

// MARK: - 纯逻辑辅助（自测覆盖）
public func nexusOrMissing(_ value: String?) -> String {
    let t = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? CoreL10n.string("未获取到") : t
}

public func nexusTimeAgo(_ ms: Int?) -> String {
    guard let ms, ms > 0 else { return CoreL10n.string("未获取到") }
    let date = Date(timeIntervalSince1970: Double(ms) / (ms > 10_000_000_000 ? 1000.0 : 1.0))
    let diff = Date().timeIntervalSince(date)
    if diff < 0 { return CoreL10n.string("刚刚") }
    if diff < 60 { return CoreL10n.string("刚刚") }
    if diff < 3600 { return CoreL10n.format("%@ 分钟前", String(describing: Int(diff / 60))) }
    if diff < 86400 { return CoreL10n.format("%@ 小时前", String(describing: Int(diff / 3600))) }
    if diff < 172800 { return CoreL10n.string("昨天") }
    let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "MM-dd HH:mm"
    return f.string(from: date)
}

public func nexusTimeAgoValue(_ v: JSONValue?) -> String {
    if let i = v?.intValue { return nexusTimeAgo(i > 10_000_000_000 ? i : i * 1000) }
    if let s = v?.stringValue {
        if let i = Int(s) { return nexusTimeAgo(i > 10_000_000_000 ? i : i * 1000) }
        return s
    }
    return CoreL10n.string("未获取到")
}

public func nexusClock(_ ts: Int?) -> String {
    guard let ts, ts > 0 else { return CoreL10n.string("未获取到") }
    let date = Date(timeIntervalSince1970: Double(ts) / (ts > 10_000_000_000 ? 1000.0 : 1.0))
    let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "MM-dd HH:mm:ss"
    return f.string(from: date)
}

public func nexusClockValue(_ v: JSONValue?) -> String {
    if let i = v?.intValue { return nexusClock(i > 10_000_000_000 ? i : i * 1000) }
    if let s = v?.stringValue {
        if let i = Int(s) { return nexusClock(i > 10_000_000_000 ? i : i * 1000) }
        return s.isEmpty ? CoreL10n.string("未获取到") : s
    }
    return CoreL10n.string("未获取到")
}

public func nexusTokens(_ value: Double?) -> String {
    guard let v = value, v.isFinite else { return CoreL10n.string("未获取到") }
    if v >= 100_000_000 { return String(format: CoreL10n.string("%.2f 亿"), v / 100_000_000) }
    if v >= 10_000 { return String(format: CoreL10n.string("%.1f 万"), v / 10_000) }
    return String(Int(v))
}

public func nexusDuration(_ seconds: Int?) -> String {
    guard let s = seconds, s >= 0 else { return CoreL10n.string("未获取到") }
    if s < 60 { return CoreL10n.format("%@ 秒", String(describing: s)) }
    if s < 3600 { return CoreL10n.format("%@ 分 %@ 秒", String(describing: s / 60), String(describing: s % 60)) }
    if s < 86400 { return CoreL10n.format("%@ 小时 %@ 分", String(describing: s / 3600), String(describing: s % 3600 / 60)) }
    return CoreL10n.format("%@ 天 %@ 小时", String(describing: s / 86400), String(describing: s % 86400 / 3600))
}

public func nexusBytes(_ bytes: Double?) -> String {
    guard let b = bytes, b.isFinite, b >= 0 else { return CoreL10n.string("未获取到") }
    if b < 1024 { return "\(Int(b)) B" }
    if b < 1024 * 1024 { return String(format: "%.1f KB", b / 1024) }
    if b < 1024 * 1024 * 1024 { return String(format: "%.1f MB", b / 1024 / 1024) }
    return String(format: "%.2f GB", b / 1024 / 1024 / 1024)
}

public func nexusQueryEncode(_ value: String) -> String {
    var allowed = CharacterSet.urlQueryAllowed
    allowed.remove(charactersIn: "&+=?#")
    return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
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

public func nexusImageMimeType(forFileName name: String) -> String {
    let ext = (name as NSString).pathExtension.lowercased()
    switch ext {
    case "png": return "image/png"
    case "webp": return "image/webp"
    case "gif": return "image/gif"
    default: return "image/jpeg"
    }
}

/// 普通聊天（模型 API）没有附件托管接口：文本类文件转成文本引用，二进制文件仅引用文件名与大小。
public func nexusFilePromptPayload(name: String, mimeType: String, data: Data, maxCharacters: Int = 8000) -> String {
    let ext = (name as NSString).pathExtension.lowercased()
    let textExts: Set<String> = ["txt", "md", "markdown", "json", "csv", "yml", "yaml", "xml", "html", "htm", "log", "swift", "py", "js", "ts", "tsx", "jsx", "sh", "sql", "toml", "ini", "conf", "css"]
    let isText = textExts.contains(ext) || mimeType.hasPrefix("text/") || mimeType == "application/json"
    guard isText, let text = String(data: data, encoding: .utf8) else {
        return CoreL10n.format("【附件：%@】（%@，%@ 字节；未内联文本，仅供参考）", String(describing: name), String(describing: mimeType), String(describing: data.count))
    }
    let truncated = text.count > maxCharacters
    let snippet = String(text.prefix(maxCharacters))
    let suffix = truncated ? CoreL10n.format("\n…（已截断，原文件共 %@ 字符）", String(describing: text.count)) : ""
    return CoreL10n.format("【附件：%@】\n```%@\n%@\n```%@", String(describing: name), String(describing: ext), String(describing: snippet), String(describing: suffix))
}

// MARK: - Markdown 分块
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

// MARK: - 目标 / 通知 / 深链解析
public func nexusResolveTaskTarget(_ target: NexusTarget) -> (agent: String, id: String) {
    let parts = target.id.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
    let agents: Set<String> = ["hermes", "dsh", "dsh-mac", "codex", "zero"]
    if parts.count >= 3, parts[0] == "task" { return (parts[1], parts.dropFirst(2).joined(separator: ":")) }
    if parts.count >= 2, agents.contains(parts[0]) { return (parts[0], parts.dropFirst().joined(separator: ":")) }
    if let a = target.agent, !a.isEmpty { return (a, target.id) }
    return ("hermes", target.id)
}

public func nexusTargetForNotification(_ n: NotifItem) -> NexusTarget? {
    if let t = n.target, !t.id.isEmpty { return t }
    if let sid = n.sessionId, !sid.isEmpty, let agent = n.agent, !agent.isEmpty {
        return NexusTarget(type: "session", id: sid, agent: agent)
    }
    return nil
}

public func nexusIncidentRelatedTargets(_ incident: Incident) -> [NexusTarget] {
    var out: [NexusTarget] = []
    if let d = incident.related?.device, !d.isEmpty {
        out.append(NexusTarget(type: "device", id: d))
    }
    if let p = incident.related?.project, !p.isEmpty {
        out.append(NexusTarget(type: "project", id: p))
    }
    if let t = incident.related?.task {
        if let s = t.stringValue, !s.isEmpty {
            let target = NexusTarget(type: "task", id: s)
            let resolved = nexusResolveTaskTarget(target)
            out.append(NexusTarget(type: "task", id: resolved.id, agent: resolved.agent))
        } else if let obj = t.objectValue {
            let id = obj["id"]?.stringValue ?? ""
            let agent = obj["agent"]?.stringValue
            if !id.isEmpty { out.append(NexusTarget(type: "task", id: id, agent: agent)) }
        }
    }
    return out
}

public func nexusIncidentAnswers(_ incident: Incident) -> [QAPair] {
    let resolvedText: String
    if incident.resolved == true {
        let atText = nexusClockValue(incident.resolved_at)
        let res = incident.resolution?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        resolvedText = res.isEmpty ? CoreL10n.string("已解决") + (atText == CoreL10n.string("未获取到") ? "" : "（\(atText)）") : CoreL10n.format("已解决：%@", String(describing: res))
    } else {
        resolvedText = CoreL10n.string("未解决")
    }
    let actionText: String
    if let actions = incident.actions, !actions.isEmpty {
        actionText = actions.map { a in
            let parts = [a.action_id, a.status, a.detail].compactMap { $0 }.filter { !$0.isEmpty }
            return parts.isEmpty ? CoreL10n.string("操作记录") : parts.joined(separator: " · ")
        }.joined(separator: "\n")
    } else {
        actionText = CoreL10n.string("暂无操作记录")
    }
    let needText: String
    if incident.need_user == true {
        let reason = incident.need_user_reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        needText = reason.isEmpty ? CoreL10n.string("是") : CoreL10n.format("是：%@", String(describing: reason))
    } else {
        needText = CoreL10n.string("否")
    }
    return [
        QAPair(label: CoreL10n.string("发生了什么"), value: nexusOrMissing(incident.what_happened)),
        QAPair(label: CoreL10n.string("影响"), value: nexusOrMissing(incident.impact)),
        QAPair(label: CoreL10n.string("是否解决"), value: resolvedText),
        QAPair(label: CoreL10n.string("太医操作"), value: actionText),
        QAPair(label: CoreL10n.string("是否需用户"), value: needText),
        QAPair(label: CoreL10n.string("如何处理"), value: nexusOrMissing(incident.how_to_handle)),
    ]
}

public func nexusAttentionAnswers(_ item: AttentionItem) -> [QAPair] {
    let resolvedText = item.resolved == true ? CoreL10n.string("已解决") : CoreL10n.string("未解决")
    let actionText: String
    if let actions = item.taiyi_actions, !actions.isEmpty { actionText = actions.joined(separator: "\n") }
    else { actionText = CoreL10n.string("暂无操作记录") }
    return [
        QAPair(label: CoreL10n.string("发生了什么"), value: nexusOrMissing(item.what)),
        QAPair(label: CoreL10n.string("影响"), value: nexusOrMissing(item.impact)),
        QAPair(label: CoreL10n.string("是否解决"), value: resolvedText),
        QAPair(label: CoreL10n.string("太医操作"), value: actionText),
        QAPair(label: CoreL10n.string("是否需用户"), value: item.need_user == true ? CoreL10n.string("是") : CoreL10n.string("否")),
        QAPair(label: CoreL10n.string("如何处理"), value: nexusOrMissing(item.how_to_handle)),
    ]
}

// MARK: - 筛选 / 搜索
public struct TaskV2Filter: Equatable {
    public var query: String
    public var agent: String?
    public init(query: String = "", agent: String? = nil) {
        self.query = query
        self.agent = (agent == "all" ? nil : agent)
    }
    private func matches(_ t: TaskV2) -> Bool {
        if let agent, !agent.isEmpty, (t.agent ?? "") != agent { return false }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return true }
        let hay = [t.title, t.goal, t.stage, t.status, t.agent, t.device, t.source, t.id].compactMap { $0 }.joined(separator: " ").lowercased()
        return hay.contains(q)
    }
    public func apply(_ tasks: [TaskV2]) -> [TaskV2] { tasks.filter(matches) }
}

public enum ProjectV2Filter {
    public static func filter(_ projects: [ProjectV2], query: String, status: String?) -> [ProjectV2] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return projects.filter { p in
            if let status, !status.isEmpty, status != "all", status != "全部", (p.status ?? "") != status { return false }
            if q.isEmpty { return true }
            var parts: [String] = [p.id, p.name ?? "", p.goal ?? "", p.stage ?? "", p.status ?? ""]
            parts += p.aliases ?? []
            parts += (p.capabilities ?? []).flatMap { [$0.name ?? "", $0.detail ?? "", $0.evidence ?? ""] }
            parts += (p.assets ?? []).flatMap { [$0.name ?? "", $0.kind ?? "", $0.location ?? ""] }
            parts += (p.outcomes ?? []).flatMap { [$0.name ?? "", $0.evidence ?? ""] }
            parts += (p.issues ?? []).flatMap { [$0.title ?? "", $0.detail ?? ""] }
            parts += (p.next_actions ?? []).flatMap { [$0.action ?? "", $0.evidence ?? ""] }
            parts += (p.evidence ?? []).map { $0.label ?? "" }
            parts += (p.secondary?.docs ?? []).map { $0.title ?? "" }
            return parts.joined(separator: " ").lowercased().contains(q)
        }
    }
}

public enum DotMemorySearch {
    /// 只在内存中筛选，不写日志、不落盘；记忆内容仅登录后展示。
    public static func filter(_ memory: DotMemory?, query: String) -> [DotMemoryFile] {
        let files = memory?.files ?? []
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return files }
        var out: [DotMemoryFile] = []
        for f in files {
            let matched = (f.facts ?? []).filter { $0.lowercased().contains(q) }
            if matched.isEmpty { continue }
            var copy = f
            copy.facts = matched
            out.append(copy)
        }
        return out
    }
}

public enum CodexOpenTarget {
    public static let appURL = URL(string: "chatgpt://")!
    public static let webURL = URL(string: "https://chatgpt.com/codex")!
    public static func url(chatGPTInstalled: Bool) -> URL {
        chatGPTInstalled ? appURL : webURL
    }
}

// MARK: - 任务停止路由
public enum TaskStopEndpoint {
    public static func path(agent: String, id: String) -> String {
        let enc = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        switch agent {
        case "dsh-mac": return "api/dsh-mac/tasks/\(enc)/cancel"
        case "codex": return "api/codex/sessions/\(enc)/stop"
        default: return "api/agents/\(agent)/sessions/\(enc)/stop"
        }
    }
}

// MARK: - 深链
public struct NexusDeepLink: Equatable {
    public var tab: NexusTab?
    public var engine: ChatEngine?
    public var target: NexusTarget?
    public var openOps: Bool = false
    public var opsSection: OpsCenterSection?
    /// `agent=dsh` + session id: open the native DSH session (or matching remote instance).
    public var dshSessionID: String?
    /// `agent=dsh` + task id: locate the task inside the DSH tab.
    public var dshTaskID: String?
    /// `agent=dsh` without an id (or `nexus://dsh`): land on the DSH hub.
    public var openDSHHub: Bool = false
    public init(tab: NexusTab? = nil, engine: ChatEngine? = nil, target: NexusTarget? = nil, openOps: Bool = false,
                opsSection: OpsCenterSection? = nil, dshSessionID: String? = nil, dshTaskID: String? = nil,
                openDSHHub: Bool = false) {
        self.tab = tab; self.engine = engine; self.target = target
        self.openOps = openOps; self.opsSection = opsSection
        self.dshSessionID = dshSessionID; self.dshTaskID = dshTaskID; self.openDSHHub = openDSHHub
    }
}

public func nexusExtractDshConfig(_ raw: JSONValue) -> DshSessionConfig {
    let obj = raw.objectValue ?? [:]
    let inner = obj["config"]?.objectValue ?? obj["session"]?.objectValue ?? obj["value"]?.objectValue ?? obj
    let provider = inner["provider"]?.stringValue ?? inner["providerId"]?.stringValue ?? inner["provider_id"]?.stringValue
    let model = inner["model"]?.stringValue ?? inner["modelId"]?.stringValue ?? inner["model_id"]?.stringValue
    let effort = inner["reasoning_effort"]?.stringValue ?? inner["reasoningEffort"]?.stringValue
    return DshSessionConfig(provider: provider, model: model, reasoning_effort: effort)
}

public func nexusDeliverableFrom(_ value: JSONValue?) -> TaskResultV2? {
    guard let value else { return nil }
    if let s = value.stringValue, !s.isEmpty { return TaskResultV2(name: nil, text: s, url: nil) }
    guard let obj = value.objectValue else { return nil }
    let name = obj["name"]?.stringValue ?? obj["title"]?.stringValue
    let text = obj["text"]?.stringValue ?? obj["content"]?.stringValue
    let url = obj["url"]?.stringValue
    if name == nil && text == nil && url == nil { return nil }
    return TaskResultV2(name: name, text: text, url: url)
}

public func parseNexusDeepLink(_ url: URL) -> NexusDeepLink? {
    guard url.scheme?.lowercased() == "nexus" else { return nil }
    let host = (url.host ?? "").lowercased()
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    func q(_ name: String) -> String? {
        let v = items.first { $0.name == name }?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (v?.isEmpty ?? true) ? nil : v
    }
    var out = NexusDeepLink()
    switch host {
    case "dot": out.tab = .dot
    case "tasks": out.tab = .tasks
    case "projects", "project":
        if host == "project", let id = q("id") {
            out.tab = .projects
            out.target = NexusTarget(type: "project", id: id)
        } else { out.tab = .projects }
    case "devices", "device":
        out.tab = .devices
        if host == "device", let id = q("id") { out.target = NexusTarget(type: "device", id: id) }
    case "devices-panel":
        out.tab = .devices
    case "task":
        out.tab = .tasks
        if let id = q("id") {
            out.target = NexusTarget(type: "task", id: id, agent: q("agent"))
        }
    case "chat":
        out.tab = .chat
        if let agent = q("agent")?.lowercased() {
            switch agent {
            case "hermes": out.engine = .hermes
            case "dsh", "dshmac", "dsh-mac":
                // DSH 不是对话引擎：显式切到 DSH Tab，并按 id 定位会话/任务；无 id 落 DSH Hub。
                out.tab = .dsh
                if let sid = q("session") ?? q("session_id") {
                    out.dshSessionID = sid
                } else if let tid = q("task") ?? q("task_id") {
                    out.dshTaskID = tid
                } else if let id = q("id") {
                    out.dshSessionID = id
                } else {
                    out.openDSHHub = true
                }
            case "codex": out.engine = .codex
            default:
                if agent.hasPrefix("provider:") { out.engine = .provider(String(agent.dropFirst("provider:".count))) }
                else { out.engine = .provider(agent) }
            }
        }
    case "codex":
        out.tab = .chat; out.engine = .codex
    case "provider":
        out.tab = .chat
        if let id = q("id") { out.engine = .provider(id) }
    case "ops", "messages", "incidents":
        out.openOps = true
        out.opsSection = host == "messages" ? .messages : .attention
    case "target":
        if let type = q("type"), let id = q("id") {
            let agent = q("agent")?.lowercased()
            if agent == "dsh" || agent == "dshmac" || agent == "dsh-mac" {
                out.tab = .dsh
                if type == "task" { out.dshTaskID = id } else { out.dshSessionID = id }
            } else {
                out.target = NexusTarget(type: type, id: id, agent: q("agent"))
                switch type {
                case "device": out.tab = .devices
                case "project": out.tab = .projects
                case "task": out.tab = .tasks
                default: break
                }
            }
        }
    default:
        return nil
    }
    return out
}
