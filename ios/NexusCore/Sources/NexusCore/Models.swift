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
        case .number(let n):
            guard n.isFinite else {return nil}
            if n == n.rounded(),let i=Int(exactly:n){return String(i)}
            return String(format:"%.2f",n)
        case .bool(let b): return b ? "是" : "否"
        default: return nil
        }
    }
    public var doubleValue: Double? {
        switch self {
        case .number(let n): return n.isFinite ? n:nil
        case .string(let s): guard let n=Double(s),n.isFinite else{return nil};return n
        default: return nil
        }
    }
    public var intValue: Int? {
        switch self {
        case .number(let n): return Int(exactly:n.rounded(.towardZero))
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
public enum NexusTab: Int, CaseIterable, Hashable {
    case dot, chat, tasks, projects, devices
    public var title: String {
        switch self {
        case .dot: return "Dot"
        case .chat: return "对话"
        case .tasks: return "任务"
        case .projects: return "工程"
        case .devices: return "设备"
        }
    }
}

public enum OpsCenterSection: String, Equatable {
    case attention, messages
}

public enum ChatEngine: Hashable {
    case provider(String)
    case hermes
    case dsh
    case dshmac
    case codex

    public var storageKey: String {
        switch self {
        case .provider(let id): return "provider:\(id)"
        case .hermes: return "hermes"
        case .dsh: return "dsh"
        case .dshmac: return "dshmac"
        case .codex: return "codex"
        }
    }
    public init?(storageKey: String) {
        switch storageKey {
        case "hermes": self = .hermes
        case "dsh": self = .dsh
        case "dshmac": self = .dshmac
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
        case .dsh: return "dsh"
        case .dshmac: return "dsh-mac"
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

public struct ProviderPublicReceipt: Codable, Equatable {
    public var elapsed_ms:Int?
    public var first_text_ms:Int?
    public var reasoning_request:String?
    public var returned_model_matches_request:Bool?
    public var upstream_reasoning_tokens:Int?
    public var upstream_reasoning_ms:Int?
    public var summary:String?
    public var summary_truncated:Bool?
    public struct ToolEvent:Codable,Equatable {public var name:String;public var phase:String}
    public var server_skill_texts:Int?
    public var client_skill_selections:Int?
    public var tool_events:[ToolEvent]?
    public struct HistoryCompaction:Codable,Equatable {
        public var candidate_messages:Int
        public var full_messages:Int
        public var excerpt_messages:Int
        public var omitted_messages:Int
        public var estimated_candidate_tokens:Int
        public var estimated_forwarded_tokens:Int
    }
    public var history_compaction:HistoryCompaction?
    public struct ContextPolicy:Codable,Equatable {
        public var source:String?
        public var input_budget:Int?
        public var history_rows:Int?
        public var declared_context:Int?
        public var output_reserve:Int?
        public var tool_reserve:Int?
    }
    public var context_policy:ContextPolicy?
    public struct SourceScan:Codable,Equatable {public var source_messages:Int;public var local_candidates:Int;public var local_omitted_messages:Int}
    public var history_source_scan:SourceScan?
    public struct CurrentSource:Codable,Equatable {
        public var source_message_id:String;public var source_chars:Int;public var forwarded_ranges:[[Int]];public var forwarded_chars:Int
        public var sequential_cursor:Int;public var next_offset:Int;public var terminal_response:Bool;public var source_retained:Bool;public var full_source_forwarded:Bool
        public var note:String?
        public var source_sha256:String?
        public var tail_start:Int?
        public var source_provider:String?
        public var source_model:String?
        public var source_endpoint_sha256:String?
        public var persistent_session:Bool?
        public var prior_cursor_client_attested:Bool?
        public var local_endpoint_fingerprint:String?
        public var local_thread_id:String?
    }
    public var current_source:CurrentSource?
    public struct HTTPRound:Codable,Equatable { public var status:Int; public var stage:String; public var elapsed_ms:Int }
    public var upstream_http_rounds:[HTTPRound]?
}
public struct ChatMessage: Identifiable, Equatable {
    public let id: UUID
    public var role: String
    public var text: String
    public var ts: Int
    public var interrupted: Bool
    public var attachments: [AttachmentItem]
    public var localImages: [Data]
    public var unavailableImage = false
    public var model: String?
    public var delivery: NexusDeliveryEvidence? = nil
    public var publicReceipt:ProviderPublicReceipt? = nil
    public init(id: UUID = UUID(), role: String, text: String, ts: Int = Int(Date().timeIntervalSince1970 * 1000), interrupted: Bool = false, attachments: [AttachmentItem] = [], localImages: [Data] = [], model: String? = nil, publicReceipt:ProviderPublicReceipt? = nil, delivery:NexusDeliveryEvidence? = nil) {
        self.id = id; self.role = role; self.text = text; self.ts = ts
        self.interrupted = interrupted; self.attachments = attachments
        self.localImages = localImages; self.model = model; self.publicReceipt=publicReceipt; self.delivery=delivery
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
        switch status { case "online": return "在线"; case "offline": return "离线"; default: return online == true ? "在线" : "未接入" }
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
    public var scoped_id: String?
    public var request_id: String?
    public var attachments: [AttachmentItem]?
    public var unavailable_image: Bool?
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
    public var build: String?
    public var available: Bool?
    public var min_ios: String?
    public var notes: [String]?
    public var ipa_url: String?
    public var sha256: String?
    public var published_at: String?
    public var source: String?
    public var checked_at: Int?

    private enum CodingKeys: String, CodingKey {
        case latest,current,build,available,min_ios,notes,ipa_url,sha256,published_at,source,checked_at
    }

    public init(latest: String? = nil, current: String? = nil, build: String? = nil, available: Bool? = nil,
                min_ios: String? = nil, notes: [String]? = nil, ipa_url: String? = nil, sha256: String? = nil,
                published_at: String? = nil, source: String? = nil, checked_at: Int? = nil) {
        self.latest = latest; self.current = current; self.build = build; self.available = available
        self.min_ios = min_ios; self.notes = notes; self.ipa_url = ipa_url; self.sha256 = sha256
        self.published_at = published_at; self.source = source; self.checked_at = checked_at
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        latest = try c.decodeIfPresent(String.self, forKey: .latest)
        current = try c.decodeIfPresent(String.self, forKey: .current)
        if let value = try? c.decode(String.self, forKey: .build) { build = value }
        else if let value = try? c.decode(Int.self, forKey: .build) { build = String(value) }
        else { build = nil }
        available = try c.decodeIfPresent(Bool.self, forKey: .available)
        min_ios = try c.decodeIfPresent(String.self, forKey: .min_ios)
        notes = try c.decodeIfPresent([String].self, forKey: .notes)
        ipa_url = try c.decodeIfPresent(String.self, forKey: .ipa_url)
        sha256 = try c.decodeIfPresent(String.self, forKey: .sha256)
        published_at = try c.decodeIfPresent(String.self, forKey: .published_at)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        checked_at = try c.decodeIfPresent(Int.self, forKey: .checked_at)
    }
}

public struct BackendReceipt: Codable {
    public var protocolName: String?
    public var loaded_sha256: [String:String]?
    public var runtime_loader: Bool?
    private enum CodingKeys: String, CodingKey {
        case protocolName = "protocol"
        case loaded_sha256,runtime_loader
    }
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
    public var attention_allowed: Bool? = nil
    public var quiet_hours: Bool? = nil
    public var priority: String? = nil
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
        case "env": return "环境变量"
        case "file": return "本机密钥文件"
        case "stored": return "用户填写"
        case "none": return "未配置"
        default: return key_source ?? "未配置"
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
    public var request_id: String?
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
    public var displayName: String { name ?? path.map { ($0 as NSString).lastPathComponent } ?? "记忆文件" }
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
    /// Only populated when the bridge verified a real backing conversation.
    public var session_id: String?
    public var session_agent: String?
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
    public var schedule_scope: String?
    public var schedule_scope_source: String?
    public var schedule: String?
    public var next_run_at: Int?
    public var last_run_at: Int?
    public var enabled: Bool?
    public var timestamp_warnings: [String]?
}
public struct TasksV2Response: Codable {
    public var tasks: [TaskV2]?
    public var scheduled: [TaskV2]?
    public var history: [TaskV2]?
    public var errors: [String: String]?
    public var fetched_at: Int?
}
// Decode old server string dates and new normalized millisecond epochs without hiding rows.
private extension KeyedDecodingContainer {
    func taskTimestamp(_ key: Key, warnings: inout [String]) -> Int? {
        guard contains(key), (try? decodeNil(forKey: key)) != true else { return nil }
        let value = (try? decode(JSONValue.self, forKey: key))
        if let result = value.flatMap(nexusTaskEpochMilliseconds) { return result }
        warnings.append(key.stringValue)
        return nil
    }
}
private func nexusTaskEpochMilliseconds(_ value: JSONValue) -> Int? {
    let n: Double?
    if case .string(let text) = value {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let x = Double(s) { n = x }
        else {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var date = f.date(from: s)
            if date == nil {
                f.formatOptions = [.withInternetDateTime]
                date = f.date(from: s)
            }
            n = date?.timeIntervalSince1970
        }
    } else {
        n = value.doubleValue
    }
    guard let n, n.isFinite, n > 0 else { return nil }
    let ms = n > 100_000_000_000 ? n : n * 1000
    guard ms < 253_402_300_799_000 else { return nil }
    return Int(ms.rounded())
}
extension TaskV2 {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var warnings = (try? c.decode([String].self, forKey: .timestamp_warnings)) ?? []
        id = try c.decode(String.self, forKey: .id)
        session_id = try c.decodeIfPresent(String.self, forKey: .session_id)
        session_agent = try c.decodeIfPresent(String.self, forKey: .session_agent)
        agent = try c.decodeIfPresent(String.self, forKey: .agent)
        device = try c.decodeIfPresent(String.self, forKey: .device)
        kind = try c.decodeIfPresent(String.self, forKey: .kind)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        goal = try c.decodeIfPresent(String.self, forKey: .goal)
        stage = try c.decodeIfPresent(String.self, forKey: .stage)
        status = try c.decodeIfPresent(String.self, forKey: .status)
        started_at = c.taskTimestamp( .started_at, warnings: &warnings)
        updated_at = c.taskTimestamp( .updated_at, warnings: &warnings)
        finished_at = c.taskTimestamp( .finished_at, warnings: &warnings)
        elapsed_sec = try c.decodeIfPresent(Int.self, forKey: .elapsed_sec)
        actions = try c.decodeIfPresent([TaskActionV2].self, forKey: .actions)
        completed = try c.decodeIfPresent([String].self, forKey: .completed)
        results = try c.decodeIfPresent([TaskResultV2].self, forKey: .results)
        blockers = try c.decodeIfPresent([String].self, forKey: .blockers)
        consumption = try c.decodeIfPresent(TaskConsumption.self, forKey: .consumption)
        next_plan = try c.decodeIfPresent(String.self, forKey: .next_plan)
        deliverables = try c.decodeIfPresent([TaskResultV2].self, forKey: .deliverables)
        can_stop = try c.decodeIfPresent(Bool.self, forKey: .can_stop)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        schedule_scope = try c.decodeIfPresent(String.self, forKey: .schedule_scope)
        schedule_scope_source = try c.decodeIfPresent(String.self, forKey: .schedule_scope_source)
        schedule = try c.decodeIfPresent(String.self, forKey: .schedule)
        next_run_at = c.taskTimestamp( .next_run_at, warnings: &warnings)
        last_run_at = c.taskTimestamp( .last_run_at, warnings: &warnings)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled)
        timestamp_warnings = warnings.isEmpty ? nil : Array(Set(warnings)).sorted()
    }
}
extension TasksV2Response {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var warnings = (try? c.decode([String: String].self, forKey: .errors)) ?? [:]
        func rows(_ key: CodingKeys) throws -> [TaskV2]? {
            guard c.contains(key), (try? c.decodeNil(forKey: key)) != true else { return nil }
            guard var a = try? c.nestedUnkeyedContainer(forKey: key) else {
                warnings[key.stringValue] = "列表格式异常"
                return nil
            }
            var result: [TaskV2] = []
            var invalid = 0
            while !a.isAtEnd {
                let item = try a.superDecoder()
                if let task = try? TaskV2(from: item) { result.append(task) } else { invalid += 1 }
            }
            if invalid > 0 {
                warnings["decode_" + key.stringValue] = "\(invalid) 项任务格式异常，其他任务仍可查看"
            }
            return result
        }
        tasks = try rows(.tasks)
        scheduled = try rows(.scheduled)
        history = try rows(.history)
        var timestampWarnings: [String] = []
        fetched_at = c.taskTimestamp(.fetched_at, warnings: &timestampWarnings)
        if !timestampWarnings.isEmpty { warnings["decode_time"] = "更新时间格式异常" }
        errors = warnings.isEmpty ? nil : warnings
    }
}
extension TaskActionV2 {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var warnings: [String] = []
        ts = c.taskTimestamp(.ts, warnings: &warnings)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        detail = try c.decodeIfPresent(String.self, forKey: .detail)
        status = try c.decodeIfPresent(String.self, forKey: .status)
    }
}

public struct TaskV2Event: Codable, Equatable {
    public var seq: Int?
    public var ts: Int?
    public var type: String?
    public var data: JSONValue?
}
public struct TimelineItem: Codable, Equatable {
    public var seq: Int?
    public var type: String?
    public var label: String?
    public var text: String?
    public var ts: Int?
}
public struct TaskV2Detail: Codable {
    public var task: TaskV2?
    public var events: [TaskV2Event]?
    public var timeline: [TimelineItem]?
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
    /// Server-side local evidence-path checks; nil means no receipt.
    public var missing_evidence: [String]?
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
// Device panels may contain heterogeneous data from native tools and older bridges.
/// Device API schema compatibility is conservative: unknown does not become false/zero.
public func nexusDeviceWarningLabel(_ path:String)->String {
    let root=path.split(whereSeparator:{$0=="." || $0=="["}).first.map(String.init) ?? path
    let names=["online":"在线状态","hostname":"主机名","os":"操作系统","kernel":"内核","uptime_sec":"运行时长","metrics":"指标","containers":"容器","images":"镜像","services":"服务","cron":"定时任务","agents":"智能体","api_health":"接口状态","storage":"存储","backups":"备份","actions_allowed":"可执行操作","fetched_at":"采集时间","source":"来源","error":"错误信息","dsh":"DSH","codex":"Codex","processes":"进程","files_roots":"文件范围","capabilities":"设备能力","model":"设备型号","projects":"工程"]
    let base=names[root] ?? "部分字段"
    if path.hasSuffix(".size"){return base+"体积"}
    if path.hasPrefix("metrics.") {
        let child=["cpu":"CPU","memory":"内存","disk":"磁盘","network":"网络"][String(path.dropFirst("metrics.".count))]
        return child ?? base
    }
    return base
}
private func devicePlainText(_ raw: String, limit: Int) -> String? {
    guard raw.count <= limit,
          !raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
    let text=raw.trimmingCharacters(in:.whitespacesAndNewlines)
    return text.isEmpty ? nil:text
}
private func deviceSize(_ raw: JSONValue?) -> (Double?, String?) {
    switch raw {
    case .number(let n): return (n.isFinite && n >= 0 ? n : nil, nil)
    case .string(let s):
        guard let text=devicePlainText(s,limit:80) else{return (nil,nil)}
        if let n = Double(text) {return n.isFinite && n >= 0 ? (n,text):(nil,nil)}
        // Docker provides a human-readable number + unit. Never convert ambiguous decimal units to bytes.
        guard text.range(of:#"^\d+(?:\.\d+)?\s*(?:B|kB|KB|MB|GB|TB|PB|EB|KiB|MiB|GiB|TiB|PiB|EiB)$"#,options:[.regularExpression,.caseInsensitive]) != nil else {return (nil,nil)}
        return (nil,text)
    default: return (nil,nil)
    }
}
private func deviceAuth(_ raw: JSONValue?) -> Bool? {
    switch raw {
    case .bool(let b): return b
    case .string(let s):
        guard let value=devicePlainText(s,limit:120)?.lowercased() else{return nil}
        // Mac adapter emits logged_in:<CLI method>. Codex's native adapter uses chatgpt/api_key.
        if ["true","logged_in","chatgpt","api_key"].contains(value) { return true }
        if value.hasPrefix("logged_in:"),
           String(value.dropFirst("logged_in:".count)).range(of:#"^\s*(chatgpt|chatgpt account|api key|api_key)\s*$"#,options:.regularExpression) != nil {return true}
        if ["false","not_logged_in"].contains(value) {return false}
        return nil
    default: return nil
    }
}
private func deviceAuthText(_ raw: JSONValue?) -> String? {
    guard case .string(let s)? = raw,let t=devicePlainText(s,limit:120) else{return nil}
    // Only retain normalized status vocabulary; arbitrary CLI error text may include account/token material.
    let value=t.lowercased()
    if ["true","false","logged_in","not_logged_in","chatgpt","api_key","unknown","unavailable"].contains(value) {return t}
    if value.hasPrefix("logged_in:"),value.dropFirst("logged_in:".count).range(of:#"^\s*(chatgpt|chatgpt account|api key|api_key)\s*$"#,options:.regularExpression) != nil {return t}
    return nil
}
private extension KeyedDecodingContainer {
    func deviceField<T: Decodable>(_ type: T.Type, _ key: Key, warnings: inout [String]) -> T? {
        do { return try decodeIfPresent(type, forKey: key) }
        catch { warnings.append(key.stringValue); return nil }
    }
    func deviceRows<T:Decodable>(_ type:T.Type,_ key:Key,warnings:inout [String])->[T]? {
        guard contains(key) else{return nil}
        do {
            if try decodeNil(forKey:key) {return nil}
            var rows=try nestedUnkeyedContainer(forKey:key)
            var result=[T]()
            while !rows.isAtEnd {
                let index=rows.currentIndex
                let row=try rows.superDecoder()
                do {result.append(try T(from:row))}
                catch {warnings.append("\(key.stringValue)[\(index)]")}
            }
            return result
        }catch{warnings.append(key.stringValue);return nil}
    }
}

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
    public var decodeWarnings:[String]=[]
    private enum CodingKeys:String,CodingKey{case cpu,memory,disk,network}
}
extension ServerMetrics {
    public init(from decoder:Decoder)throws{
        let c=try decoder.container(keyedBy:CodingKeys.self);var w=[String]()
        cpu=c.deviceField(CpuMetrics.self,.cpu,warnings:&w)
        memory=c.deviceField(MemMetrics.self,.memory,warnings:&w)
        disk=c.deviceField(DiskMetrics.self,.disk,warnings:&w)
        network=c.deviceField(NetMetrics.self,.network,warnings:&w)
        decodeWarnings=w
    }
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
    public var id: String?
    public var size: Double?
    public var sizeText: String? = nil
    public var sizeUnavailable:Bool=false
    private enum CodingKeys: String, CodingKey { case repo, tag, id, size }
}
extension ServerImage {
    public init(repo: String? = nil, tag: String? = nil, size: Double? = nil, id: String? = nil) {
        self.repo = repo; self.tag = tag; self.size = size; self.id = id
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        repo = try? c.decodeIfPresent(String.self, forKey: .repo)
        tag = try? c.decodeIfPresent(String.self, forKey: .tag)
        id = try? c.decodeIfPresent(String.self, forKey: .id)
        let raw = try? c.decodeIfPresent(JSONValue.self, forKey: .size)
        (size, sizeText) = deviceSize(raw)
        if let raw,raw != .null,size == nil && sizeText == nil{sizeUnavailable=true}
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(repo, forKey: .repo)
        try c.encodeIfPresent(tag, forKey: .tag)
        try c.encodeIfPresent(id, forKey: .id)
        if let text = sizeText { try c.encode(text, forKey: .size) }
        else { try c.encodeIfPresent(size, forKey: .size) }
    }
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
    public var mtime: JSONValue?
    public var size: Double?
    public var sizeText: String? = nil
    public var sizeUnavailable:Bool=false
    private enum CodingKeys: String, CodingKey { case path, mtime, size }
}
extension ServerBackup {
    public init(path: String? = nil, size: Double? = nil, mtime: JSONValue? = nil) {
        self.path = path; self.size = size; self.mtime = mtime
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = try? c.decodeIfPresent(String.self, forKey: .path)
        mtime = try? c.decodeIfPresent(JSONValue.self, forKey: .mtime)
        let raw = try? c.decodeIfPresent(JSONValue.self, forKey: .size)
        (size, sizeText) = deviceSize(raw)
        if let raw,raw != .null,size == nil && sizeText == nil{sizeUnavailable=true}
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(path, forKey: .path)
        try c.encodeIfPresent(mtime, forKey: .mtime)
        if let text = sizeText { try c.encode(text, forKey: .size) }
        else { try c.encodeIfPresent(size, forKey: .size) }
    }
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
    public var decodeWarnings: [String] = []
    private enum CodingKeys: String, CodingKey { case online, hostname, os, kernel, uptime_sec, metrics, containers, images, services, cron, agents, api_health, storage, backups, actions_allowed, fetched_at, source, error }
}
extension ServerPanel {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var warnings: [String] = []
        online = c.deviceField(Bool.self, .online, warnings: &warnings)
        hostname = c.deviceField(String.self, .hostname, warnings: &warnings)
        os = c.deviceField(String.self, .os, warnings: &warnings)
        kernel = c.deviceField(String.self, .kernel, warnings: &warnings)
        uptime_sec = c.deviceField(Double.self, .uptime_sec, warnings: &warnings)
        metrics = c.deviceField(ServerMetrics.self, .metrics, warnings: &warnings)
        warnings += (metrics?.decodeWarnings ?? []).map{"metrics."+$0}
        containers = c.deviceRows(ServerContainer.self, .containers, warnings: &warnings)
        images = c.deviceRows(ServerImage.self, .images, warnings: &warnings)
        if images?.contains(where:\.sizeUnavailable)==true {warnings.append("images.size")}
        services = c.deviceRows(ServerService.self, .services, warnings: &warnings)
        cron = c.deviceRows(ServerCron.self, .cron, warnings: &warnings)
        agents = c.deviceRows(ServerAgent.self, .agents, warnings: &warnings)
        api_health = c.deviceRows(ServerApiHealth.self, .api_health, warnings: &warnings)
        storage = c.deviceRows(ServerStorage.self, .storage, warnings: &warnings)
        backups = c.deviceRows(ServerBackup.self, .backups, warnings: &warnings)
        if backups?.contains(where:\.sizeUnavailable)==true {warnings.append("backups.size")}
        actions_allowed = c.deviceField([String].self, .actions_allowed, warnings: &warnings)
        fetched_at = c.deviceField(Int.self, .fetched_at, warnings: &warnings)
        source = c.deviceField(String.self, .source, warnings: &warnings)
        error = c.deviceField(String.self, .error, warnings: &warnings)
        decodeWarnings = warnings
    }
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
    public var authText: String? = nil
    public var authDisplay: String {
        if auth == true { return "已认证" }
        if auth == false { return "未认证" }
        return "认证状态未知"
    }
    private enum CodingKeys: String, CodingKey { case version, auth }
}
extension MacCodexInfo {
    public init(version: String? = nil, auth: Bool? = nil) {
        self.version = version; self.auth = auth
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try? c.decodeIfPresent(String.self, forKey: .version)
        let raw = try? c.decodeIfPresent(JSONValue.self, forKey: .auth)
        auth = deviceAuth(raw)
        authText = deviceAuthText(raw)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(version, forKey: .version)
        if let text = authText { try c.encode(text, forKey: .auth) }
        else { try c.encodeIfPresent(auth, forKey: .auth) }
    }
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
    public var decodeWarnings: [String] = []
    private enum CodingKeys: String, CodingKey { case online, hostname, os, model, uptime_sec, metrics, projects, dsh, codex, processes, services, files_roots, capabilities, actions_allowed, fetched_at, source, error }
}
extension MacPanel {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var warnings: [String] = []
        online = c.deviceField(Bool.self, .online, warnings: &warnings)
        hostname = c.deviceField(String.self, .hostname, warnings: &warnings)
        os = c.deviceField(String.self, .os, warnings: &warnings)
        model = c.deviceField(String.self, .model, warnings: &warnings)
        uptime_sec = c.deviceField(Double.self, .uptime_sec, warnings: &warnings)
        metrics = c.deviceField(JSONValue.self, .metrics, warnings: &warnings)
        projects = c.deviceField([JSONValue].self, .projects, warnings: &warnings)
        dsh = c.deviceField(MacDshInfo.self, .dsh, warnings: &warnings)
        codex = c.deviceField(MacCodexInfo.self, .codex, warnings: &warnings)
        processes = c.deviceRows(MacProcess.self, .processes, warnings: &warnings)
        services = c.deviceRows(MacService.self, .services, warnings: &warnings)
        files_roots = c.deviceField([String].self, .files_roots, warnings: &warnings)
        capabilities = c.deviceRows(DeviceCapability.self, .capabilities, warnings: &warnings)
        actions_allowed = c.deviceField([String].self, .actions_allowed, warnings: &warnings)
        fetched_at = c.deviceField(Int.self, .fetched_at, warnings: &warnings)
        source = c.deviceField(String.self, .source, warnings: &warnings)
        error = c.deviceField(String.self, .error, warnings: &warnings)
        decodeWarnings = warnings
    }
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
        switch status ?? (online == true ? "online" : "unknown") {
        case "online": return "在线"; case "offline": return "离线"; case "fault": return "故障"; case "unconfigured": return "未配置"; case "unavailable": return "未接入"; default: return "状态未知"
        }
    }
}
public struct DevicesResponse: Codable { public var devices: [DeviceItem]?; public var fetched_at: Int? }

// MARK: - Codex
public struct CodexStatus: Codable {
    public var online: Bool?
    public var version: String?
    public var detail: String?
    public var latency_ms: Int?
    public var source: String?
    public var error: String?
    public var auth: Bool?
    public var authText: String? = nil
    public var authDisplay: String {
        if auth == true { return "已认证" }
        if auth == false { return "未认证" }
        return "认证状态未知"
    }
    private enum CodingKeys: String, CodingKey { case online, version, detail, latency_ms, source, error, auth }
}
extension CodexStatus {
    public init(online: Bool? = nil, version: String? = nil, auth: Bool? = nil, detail: String? = nil, latency_ms: Int? = nil, source: String? = nil, error: String? = nil) {
        self.online = online; self.version = version; self.auth = auth; self.detail = detail
        self.latency_ms = latency_ms; self.source = source; self.error = error
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        online = try? c.decodeIfPresent(Bool.self, forKey: .online)
        version = try? c.decodeIfPresent(String.self, forKey: .version)
        detail = try? c.decodeIfPresent(String.self, forKey: .detail)
        latency_ms = try? c.decodeIfPresent(Int.self, forKey: .latency_ms)
        source = try? c.decodeIfPresent(String.self, forKey: .source)
        error = try? c.decodeIfPresent(String.self, forKey: .error)
        let raw = try? c.decodeIfPresent(JSONValue.self, forKey: .auth)
        auth = deviceAuth(raw)
        authText = deviceAuthText(raw)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(online, forKey: .online)
        try c.encodeIfPresent(version, forKey: .version)
        try c.encodeIfPresent(detail, forKey: .detail)
        try c.encodeIfPresent(latency_ms, forKey: .latency_ms)
        try c.encodeIfPresent(source, forKey: .source)
        try c.encodeIfPresent(error, forKey: .error)
        if let text = authText { try c.encode(text, forKey: .auth) }
        else { try c.encodeIfPresent(auth, forKey: .auth) }
    }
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
    public var public_receipt: ProviderPublicReceipt?
    public var reasoning: Bool?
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
    return t.isEmpty ? "未获取到" : t
}

public func nexusTimeAgo(_ ms: Int?) -> String {
    guard let ms, ms > 0 else { return "未获取到" }
    let date = Date(timeIntervalSince1970: Double(ms) / (ms > 10_000_000_000 ? 1000.0 : 1.0))
    let diff = Date().timeIntervalSince(date)
    if diff < 0 { return "刚刚" }
    if diff < 60 { return "刚刚" }
    if diff < 3600 { return "\(Int(diff / 60)) 分钟前" }
    if diff < 86400 { return "\(Int(diff / 3600)) 小时前" }
    if diff < 172800 { return "昨天" }
    let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "MM-dd HH:mm"
    return f.string(from: date)
}

public func nexusTimeAgoValue(_ v: JSONValue?) -> String {
    if let i = v?.intValue { return nexusTimeAgo(i > 10_000_000_000 ? i : i * 1000) }
    if let s = v?.stringValue {
        if let i = Int(s) { return nexusTimeAgo(i > 10_000_000_000 ? i : i * 1000) }
        return s
    }
    return "未获取到"
}

public func nexusClock(_ ts: Int?) -> String {
    guard let ts, ts > 0 else { return "未获取到" }
    let date = Date(timeIntervalSince1970: Double(ts) / (ts > 10_000_000_000 ? 1000.0 : 1.0))
    let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "MM-dd HH:mm:ss"
    return f.string(from: date)
}

public func nexusClockValue(_ v: JSONValue?) -> String {
    if let i = v?.intValue { return nexusClock(i > 10_000_000_000 ? i : i * 1000) }
    if let s = v?.stringValue {
        if let i = Int(s) { return nexusClock(i > 10_000_000_000 ? i : i * 1000) }
        return s.isEmpty ? "未获取到" : s
    }
    return "未获取到"
}

public func nexusTokens(_ value: Double?) -> String {
    guard let v = value, v.isFinite else { return "未获取到" }
    if v >= 100_000_000 { return String(format: "%.2f 亿", v / 100_000_000) }
    if v >= 10_000 { return String(format: "%.1f 万", v / 10_000) }
    return String(Int(v))
}

public func nexusDuration(_ seconds: Int?) -> String {
    guard let s = seconds, s >= 0 else { return "未获取到" }
    if s < 60 { return "\(s) 秒" }
    if s < 3600 { return "\(s / 60) 分 \(s % 60) 秒" }
    if s < 86400 { return "\(s / 3600) 小时 \(s % 3600 / 60) 分" }
    return "\(s / 86400) 天 \(s % 86400 / 3600) 小时"
}

public func nexusBytes(_ bytes: Double?) -> String {
    guard let b = bytes, b.isFinite, b >= 0 else { return "未获取到" }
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
        return "【附件：\(name)】（\(mimeType)，\(data.count) 字节；未内联文本，仅供参考）"
    }
    let truncated = text.count > maxCharacters
    let snippet = String(text.prefix(maxCharacters))
    let suffix = truncated ? "\n…（已截断，原文件共 \(text.count) 字符）" : ""
    return "【附件：\(name)】\n```\(ext)\n\(snippet)\n```\(suffix)"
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
        resolvedText = res.isEmpty ? "已解决" + (atText == "未获取到" ? "" : "（\(atText)）") : "已解决：\(res)"
    } else {
        resolvedText = "未解决"
    }
    let actionText: String
    if let actions = incident.actions, !actions.isEmpty {
        actionText = actions.map { a in
            let parts = [a.action_id, a.status, a.detail].compactMap { $0 }.filter { !$0.isEmpty }
            return parts.isEmpty ? "操作记录" : parts.joined(separator: " · ")
        }.joined(separator: "\n")
    } else {
        actionText = "暂无操作记录"
    }
    let needText: String
    if incident.need_user == true {
        let reason = incident.need_user_reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        needText = reason.isEmpty ? "是" : "是：\(reason)"
    } else {
        needText = "否"
    }
    return [
        QAPair(label: "发生了什么", value: nexusOrMissing(incident.what_happened)),
        QAPair(label: "影响", value: nexusOrMissing(incident.impact)),
        QAPair(label: "是否解决", value: resolvedText),
        QAPair(label: "太医操作", value: actionText),
        QAPair(label: "是否需用户", value: needText),
        QAPair(label: "如何处理", value: nexusOrMissing(incident.how_to_handle)),
    ]
}

public func nexusAttentionAnswers(_ item: AttentionItem) -> [QAPair] {
    let resolvedText = item.resolved == true ? "已解决" : "未解决"
    let actionText: String
    if let actions = item.taiyi_actions, !actions.isEmpty { actionText = actions.joined(separator: "\n") }
    else { actionText = "暂无操作记录" }
    return [
        QAPair(label: "发生了什么", value: nexusOrMissing(item.what)),
        QAPair(label: "影响", value: nexusOrMissing(item.impact)),
        QAPair(label: "是否解决", value: resolvedText),
        QAPair(label: "太医操作", value: actionText),
        QAPair(label: "是否需用户", value: item.need_user == true ? "是" : "否"),
        QAPair(label: "如何处理", value: nexusOrMissing(item.how_to_handle)),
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
    public init(tab: NexusTab? = nil, engine: ChatEngine? = nil, target: NexusTarget? = nil, openOps: Bool = false, opsSection: OpsCenterSection? = nil) {
        self.tab = tab; self.engine = engine; self.target = target
        self.openOps = openOps; self.opsSection = opsSection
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
            case "dsh": out.engine = .dsh
            case "dshmac", "dsh-mac": out.engine = .dshmac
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
            out.target = NexusTarget(type: type, id: id, agent: q("agent"))
            switch type {
            case "device": out.tab = .devices
            case "project": out.tab = .projects
            case "task": out.tab = .tasks
            default: break
            }
        }
    default:
        return nil
    }
    return out
}
