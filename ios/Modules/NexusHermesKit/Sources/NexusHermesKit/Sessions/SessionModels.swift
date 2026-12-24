import Foundation

/// 会话列表摘要（REST / WS session.list 的统一视图模型）。
public struct SessionSummary: Sendable, Equatable, Identifiable {
    public var id: String
    public var storedSessionID: String?
    public var title: String
    public var source: String?
    public var model: String?
    public var createdAt: Date?
    public var updatedAt: Date?
    public var lastActiveAt: Date?
    public var messageCount: Int?
    public var running: Bool
    public var archived: Bool
    public var pinned: Bool
    public var preview: String?
    public var cwd: String?
    public var workspace: String?

    public init(
        id: String,
        storedSessionID: String? = nil,
        title: String,
        source: String? = nil,
        model: String? = nil,
        createdAt: Date? = nil,
        updatedAt: Date? = nil,
        lastActiveAt: Date? = nil,
        messageCount: Int? = nil,
        running: Bool = false,
        archived: Bool = false,
        pinned: Bool = false,
        preview: String? = nil,
        cwd: String? = nil,
        workspace: String? = nil
    ) {
        self.id = id
        self.storedSessionID = storedSessionID
        self.title = title
        self.source = source
        self.model = model
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastActiveAt = lastActiveAt
        self.messageCount = messageCount
        self.running = running
        self.archived = archived
        self.pinned = pinned
        self.preview = preview
        self.cwd = cwd
        self.workspace = workspace
    }
}

public extension SessionSummary {
    init(row: SessionListRow) {
        let identifier = row.sessionID ?? row.id ?? ""
        self.init(
            id: identifier,
            storedSessionID: row.sessionID ?? row.id,
            title: row.title ?? "未命名会话",
            source: row.source,
            model: row.model,
            createdAt: row.startedAt.map { Date(timeIntervalSince1970: $0) },
            updatedAt: row.lastActiveAt.map { Date(timeIntervalSince1970: $0) },
            lastActiveAt: row.lastActiveAt.map { Date(timeIntervalSince1970: $0) },
            messageCount: row.messageCount,
            running: row.running ?? false,
            archived: false,
            pinned: row.pinned ?? false,
            preview: row.preview,
            cwd: row.cwd,
            workspace: row.workspace
        )
    }

    init(sessionID: String, snapshot: SessionSnapshot, fallbackTitle: String? = nil) {
        let info = snapshot.info
        let title = info?["title"]?.stringValue ?? fallbackTitle ?? "新会话"
        let stored = snapshot.storedSessionID ?? info?["stored_session_id"]?.stringValue
        self.init(
            id: sessionID,
            storedSessionID: stored,
            title: title,
            source: info?["source"]?.stringValue,
            model: info?["model"]?.stringValue,
            createdAt: nil,
            updatedAt: nil,
            lastActiveAt: nil,
            messageCount: snapshot.messageCount ?? snapshot.messages?.count,
            running: snapshot.running ?? false,
            archived: false,
            pinned: false,
            preview: nil,
            cwd: info?["cwd"]?.stringValue,
            workspace: info?["workspace"]?.stringValue
        )
    }
}

/// 单会话运行时状态；所有字段按 session 隔离，不用“当前会话”全局值代替。
public struct SessionRuntime: Sendable, Equatable {
    public var sessionID: String
    public var storedSessionID: String?
    public var title: String?
    public var running: Bool
    public var executionState: String?
    public var executionGeneration: Int?
    public var authorityEpoch: Int?
    public var revision: Int?
    public var lastSequence: Int
    public var replayEpoch: String?
    public var epoch: String?
    public var watermark: Int
    public var openRequests: [OpenRequestEntry]
    public var attached: Bool
    public var lastUpdatedAt: Date?

    public init(
        sessionID: String,
        storedSessionID: String? = nil,
        title: String? = nil,
        running: Bool = false,
        executionState: String? = nil,
        executionGeneration: Int? = nil,
        authorityEpoch: Int? = nil,
        revision: Int? = nil,
        lastSequence: Int = 0,
        replayEpoch: String? = nil,
        epoch: String? = nil,
        watermark: Int = 0,
        openRequests: [OpenRequestEntry] = [],
        attached: Bool = false,
        lastUpdatedAt: Date? = nil
    ) {
        self.sessionID = sessionID
        self.storedSessionID = storedSessionID
        self.title = title
        self.running = running
        self.executionState = executionState
        self.executionGeneration = executionGeneration
        self.authorityEpoch = authorityEpoch
        self.revision = revision
        self.lastSequence = lastSequence
        self.replayEpoch = replayEpoch
        self.epoch = epoch
        self.watermark = watermark
        self.openRequests = openRequests
        self.attached = attached
        self.lastUpdatedAt = lastUpdatedAt
    }
}

public struct SessionListPage: Sendable, Equatable {
    public var sessions: [SessionSummary]
    public var scope: String?
    public var nextCursor: String?

    public init(sessions: [SessionSummary], scope: String? = nil, nextCursor: String? = nil) {
        self.sessions = sessions
        self.scope = scope
        self.nextCursor = nextCursor
    }
}

public struct TranscriptPage: Sendable, Equatable {
    public var messages: [ChatMessage]
    public var nextCursor: String?
    public var hasMore: Bool
    public var raw: JSONValue

    public init(messages: [ChatMessage], nextCursor: String? = nil, hasMore: Bool = false, raw: JSONValue = .object([:])) {
        self.messages = messages
        self.nextCursor = nextCursor
        self.hasMore = hasMore
        self.raw = raw
    }
}

/// transcript 消息解析：兼容 `text` / `content`（字符串或 content parts）与常见时间字段。
enum TranscriptMessageParser {
    static func messages(from value: JSONValue, sessionID: String) -> [ChatMessage] {
        let rows = value["messages"]?.arrayValue ?? value["transcript"]?.arrayValue ?? value["data"]?.arrayValue ?? []
        return rows.compactMap { row -> ChatMessage? in
            guard let roleText = row["role"]?.stringValue else { return nil }
            let role = ChatRole(rawValue: roleText) ?? .assistant
            let text = textOf(row["content"]) ?? row["text"]?.stringValue ?? ""
            if text.isEmpty {
                // 工具行/元数据行暂不作为聊天消息，避免伪造内容。
                return nil
            }
            let identifier = row["id"]?.stringValue ?? row["message_id"]?.stringValue ?? "server-\(UUID().uuidString)"
            let ts = timestamp(row["ts"] ?? row["timestamp"] ?? row["created_at"])
            let model = row["model"]?.stringValue
            let submissionID = row["submission_id"]?.stringValue ?? row["user_submission_id"]?.stringValue
            let clientMessageID = row["client_message_id"]?.stringValue
            let turnID = row["turn_id"]?.stringValue
            return ChatMessage(
                id: identifier,
                role: role,
                text: text,
                createdAt: ts ?? Date(),
                updatedAt: ts ?? Date(),
                clientMessageID: clientMessageID,
                submissionID: submissionID,
                serverMessageID: identifier,
                turnID: turnID,
                model: model
            )
        }
    }

    private static func textOf(_ value: JSONValue?) -> String? {
        guard let value else { return nil }
        if let text = value.stringValue { return text }
        if let array = value.arrayValue {
            let parts = array.compactMap { $0["text"]?.stringValue ?? $0.stringValue }
            return parts.isEmpty ? nil : parts.joined()
        }
        if let text = value["text"]?.stringValue { return text }
        return nil
    }

    private static func timestamp(_ value: JSONValue?) -> Date? {
        guard let value else { return nil }
        let raw: Double?
        if let double = value.doubleValue {
            raw = double
        } else if let string = value.stringValue {
            raw = Double(string)
        } else {
            raw = nil
        }
        guard let raw, raw > 0 else { return nil }
        let seconds = raw > 1_000_000_000_000 ? raw / 1000 : raw
        return Date(timeIntervalSince1970: seconds)
    }
}
