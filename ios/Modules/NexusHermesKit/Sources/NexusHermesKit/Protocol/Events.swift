import Foundation

// MARK: - 事件信封

/// Gateway 事件：`{"method":"event","params":{"type":...,"session_id":...,"payload":{...},"seq":N}}`。
/// 未知事件类型以 `.unknown(type:payload:)` 保留原始 payload；`raw` 保留完整信封。
public struct GatewayEvent: Sendable, Equatable {
    public let type: String
    public let sessionID: String?
    public let seq: Int?
    public let payload: JSONValue
    public let raw: JSONValue

    public init(type: String, sessionID: String?, seq: Int?, payload: JSONValue, raw: JSONValue? = nil) {
        self.type = type
        self.sessionID = sessionID
        self.seq = seq
        self.payload = payload
        self.raw = raw ?? .object([
            "type": .string(type),
            "session_id": sessionID.map(JSONValue.string) ?? .null,
            "seq": seq.map(JSONValue.int) ?? .null,
            "payload": payload,
        ])
    }

    /// 从 `event` 通知的 params 解码。若无 `type` 则返回 nil。
    public init?(params: JSONValue) {
        guard let type = params["type"]?.stringValue else { return nil }
        self.type = type
        self.sessionID = params["session_id"]?.stringValue
        self.seq = params["seq"]?.intValue
        self.payload = params["payload"] ?? .object([:])
        self.raw = params
    }

    /// 类型化视图；不可识别/解码失败的类型以 `.unknown` 无损保留。
    public var kind: GatewayEventKind {
        GatewayEventKind(type: type, payload: payload)
    }
}

extension GatewayEvent: Codable {
    public init(from decoder: Decoder) throws {
        let raw = try JSONValue(from: decoder)
        guard let type = raw["type"]?.stringValue else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Gateway event requires type")
            )
        }
        self.init(
            type: type,
            sessionID: raw["session_id"]?.stringValue,
            seq: raw["seq"]?.intValue,
            payload: raw["payload"] ?? .object([:]),
            raw: raw
        )
    }

    public func encode(to encoder: Encoder) throws {
        try raw.encode(to: encoder)
    }
}

// MARK: - 事件 payload（全部字段可选，兼容旧/新服务端的字段增删）

public struct GatewayReadyPayload: Codable, Sendable, Equatable {
    public var skin: JSONValue?
    public var changeEvents: JSONValue?
    public var replayEpoch: JSONValue?
    public var heartbeat: JSONValue?
    public var resumedHandshake: Bool?
    public var sessionAuthority: JSONValue?
    public var replySurface: JSONValue?
    public enum CodingKeys: String, CodingKey {
        case skin, heartbeat
        case changeEvents = "change_events"
        case replayEpoch = "replay_epoch"
        case resumedHandshake = "resumed_handshake"
        case sessionAuthority = "session_authority"
        case replySurface = "reply_surface"
    }
}

public struct MessageStartPayload: Codable, Sendable, Equatable {
    public var turnID: String?
    public var displayKind: String?
    public var displayText: String?
    public var text: String?
    public var userText: String?
    public var userAttachmentRefs: [JSONValue]?
    public var userSubmissionID: String?
    public enum CodingKeys: String, CodingKey {
        case text
        case turnID = "turn_id"
        case displayKind = "display_kind"
        case displayText = "display_text"
        case userText = "user_text"
        case userAttachmentRefs = "user_attachment_refs"
        case userSubmissionID = "user_submission_id"
    }
}

public struct MessageDeltaPayload: Codable, Sendable, Equatable {
    public var text: String?
    public var rendered: String?
    public var turnID: String?
    public var segment: Int?
    public var offset: Int?
    public enum CodingKeys: String, CodingKey {
        case text, rendered, segment, offset
        case turnID = "turn_id"
    }
}

public struct MessageInterimPayload: Codable, Sendable, Equatable {
    public var text: String?
    public var alreadyStreamed: Bool?
    public enum CodingKeys: String, CodingKey {
        case text
        case alreadyStreamed = "already_streamed"
    }
}

public struct MessageCompletePayload: Codable, Sendable, Equatable {
    public var text: String?
    public var status: String?
    public var usage: JSONValue?
    public var reasoning: String?
    public var error: JSONValue?
    public var recoverable: Bool?
    public var partial: Bool?
    public var persistedTurn: JSONValue?
    public enum CodingKeys: String, CodingKey {
        case text, status, usage, reasoning, error, recoverable, partial
        case persistedTurn = "persisted_turn"
    }
}

public struct TextPayload: Codable, Sendable, Equatable {
    public var text: String?
    public init(text: String? = nil) { self.text = text }
}

public struct ToolStartPayload: Codable, Sendable, Equatable {
    public var toolID: String?
    public var name: String?
    public var args: JSONValue?
    public var argsText: String?
    public var preview: String?
    public var labels: JSONValue?
    public enum CodingKeys: String, CodingKey {
        case name, args, preview, labels
        case toolID = "tool_id"
        case argsText = "args_text"
    }
}

public struct ToolCompletePayload: Codable, Sendable, Equatable {
    public var toolID: String?
    public var name: String?
    public var durationS: Double?
    public var result: JSONValue?
    public var summary: String?
    public var resultText: String?
    public var inlineDiff: JSONValue?
    public var todos: JSONValue?
    public var imagePath: String?
    public enum CodingKeys: String, CodingKey {
        case name, result, summary, todos
        case toolID = "tool_id"
        case durationS = "duration_s"
        case resultText = "result_text"
        case inlineDiff = "inline_diff"
        case imagePath = "image_path"
    }
}

public struct ToolProgressPayload: Codable, Sendable, Equatable {
    public var toolID: String?
    public var name: String?
    public var progress: JSONValue?
    public var fraction: Double?
    public var message: String?
    public var text: String?
    public enum CodingKeys: String, CodingKey {
        case name, progress, fraction, message, text
        case toolID = "tool_id"
    }
}

public struct ToolGeneratingPayload: Codable, Sendable, Equatable {
    public var toolID: String?
    public var name: String?
    public var argsText: String?
    public enum CodingKeys: String, CodingKey {
        case name
        case toolID = "tool_id"
        case argsText = "args_text"
    }
}

public struct ToolOutputRiskPayload: Codable, Sendable, Equatable {
    public var toolID: String?
    public var risk: JSONValue?
    public var findings: JSONValue?
    public enum CodingKeys: String, CodingKey {
        case risk, findings
        case toolID = "tool_id"
    }
}

public struct ApprovalCancelledPayload: Codable, Sendable, Equatable {
    public var storedSessionID: String?
    public var reason: String?
    public var cancelledCount: Int?
    public var requestIDs: [JSONValue]?
    public enum CodingKeys: String, CodingKey {
        case reason
        case storedSessionID = "stored_session_id"
        case cancelledCount = "cancelled_count"
        case requestIDs = "request_ids"
    }
}

public struct RequestCancelPayload: Codable, Sendable, Equatable {
    public var id: RPCID?
    public var method: String?
    public var reason: String?
}

public struct SessionReplayGapPayload: Codable, Sendable, Equatable {
    public var replayEpoch: JSONValue?
    public var latestSeq: Int?
    public enum CodingKeys: String, CodingKey {
        case replayEpoch = "replay_epoch"
        case latestSeq = "latest_seq"
    }
}

public struct BackgroundCompletePayload: Codable, Sendable, Equatable {
    public var taskID: String?
    public var text: String?
    public var question: String?
    public enum CodingKeys: String, CodingKey {
        case text, question
        case taskID = "task_id"
    }
}

public struct GatewayErrorPayload: Codable, Sendable, Equatable {
    public var message: String?
    public var code: JSONValue?
    public var errorSurface: String?
    public enum CodingKeys: String, CodingKey {
        case message, code
        case errorSurface = "error_surface"
    }
}

public struct StatusUpdatePayload: Codable, Sendable, Equatable {
    public var kind: String?
    public var text: String?
    public var status: String?
    public var state: String?
    public var detail: String?
}

public struct SessionTitlePayload: Codable, Sendable, Equatable {
    public var title: String?
    public var sessionID: String?
    public enum CodingKeys: String, CodingKey {
        case title
        case sessionID = "session_id"
    }
}

public struct NotificationShowPayload: Codable, Sendable, Equatable {
    public var text: String?
    public var level: String?
    public var kind: String?
    public var ttlMS: Int?
    public var key: String?
    public var id: String?
    public var detail: String?
    public enum CodingKeys: String, CodingKey {
        case text, level, kind, key, id, detail
        case ttlMS = "ttl_ms"
    }
}

public struct NotificationClearPayload: Codable, Sendable, Equatable {
    public var key: String?
    public var scope: String?
}

// MARK: - 类型化事件

public enum GatewayEventKind: Sendable, Equatable {
    case gatewayReady(GatewayReadyPayload)
    case messageStart(MessageStartPayload)
    case messageDelta(MessageDeltaPayload)
    case messageInterim(MessageInterimPayload)
    case messageComplete(MessageCompletePayload)
    case reasoningDelta(TextPayload)
    case thinkingDelta(TextPayload)
    case reasoningAvailable(TextPayload)
    case toolStart(ToolStartPayload)
    case toolComplete(ToolCompletePayload)
    case toolProgress(ToolProgressPayload)
    case toolGenerating(ToolGeneratingPayload)
    case toolOutputRisk(ToolOutputRiskPayload)
    case approvalCancelled(ApprovalCancelledPayload)
    case requestCancel(RequestCancelPayload)
    case sessionReplayGap(SessionReplayGapPayload)
    case backgroundComplete(BackgroundCompletePayload)
    case btwComplete(BackgroundCompletePayload)
    case error(GatewayErrorPayload)
    case statusUpdate(StatusUpdatePayload)
    case sessionTitle(SessionTitlePayload)
    case notificationShow(NotificationShowPayload)
    case notificationClear(NotificationClearPayload)
    /// 未识别事件：类型与 payload 原样保留。
    case unknown(type: String, payload: JSONValue)

    public init(type: String, payload: JSONValue) {
        switch type {
        case "gateway.ready":
            if let value = try? payload.decoded(GatewayReadyPayload.self) { self = .gatewayReady(value) } else { self = .unknown(type: type, payload: payload) }
        case "message.start":
            if let value = try? payload.decoded(MessageStartPayload.self) { self = .messageStart(value) } else { self = .unknown(type: type, payload: payload) }
        case "message.delta":
            if let value = try? payload.decoded(MessageDeltaPayload.self) { self = .messageDelta(value) } else { self = .unknown(type: type, payload: payload) }
        case "message.interim":
            if let value = try? payload.decoded(MessageInterimPayload.self) { self = .messageInterim(value) } else { self = .unknown(type: type, payload: payload) }
        case "message.complete":
            if let value = try? payload.decoded(MessageCompletePayload.self) { self = .messageComplete(value) } else { self = .unknown(type: type, payload: payload) }
        case "reasoning.delta":
            if let value = try? payload.decoded(TextPayload.self) { self = .reasoningDelta(value) } else { self = .unknown(type: type, payload: payload) }
        case "thinking.delta":
            if let value = try? payload.decoded(TextPayload.self) { self = .thinkingDelta(value) } else { self = .unknown(type: type, payload: payload) }
        case "reasoning.available":
            if let value = try? payload.decoded(TextPayload.self) { self = .reasoningAvailable(value) } else { self = .unknown(type: type, payload: payload) }
        case "tool.start":
            if let value = try? payload.decoded(ToolStartPayload.self) { self = .toolStart(value) } else { self = .unknown(type: type, payload: payload) }
        case "tool.complete":
            if let value = try? payload.decoded(ToolCompletePayload.self) { self = .toolComplete(value) } else { self = .unknown(type: type, payload: payload) }
        case "tool.progress":
            if let value = try? payload.decoded(ToolProgressPayload.self) { self = .toolProgress(value) } else { self = .unknown(type: type, payload: payload) }
        case "tool.generating":
            if let value = try? payload.decoded(ToolGeneratingPayload.self) { self = .toolGenerating(value) } else { self = .unknown(type: type, payload: payload) }
        case "tool.output_risk":
            if let value = try? payload.decoded(ToolOutputRiskPayload.self) { self = .toolOutputRisk(value) } else { self = .unknown(type: type, payload: payload) }
        case "approval.cancelled":
            if let value = try? payload.decoded(ApprovalCancelledPayload.self) { self = .approvalCancelled(value) } else { self = .unknown(type: type, payload: payload) }
        case "request.cancel":
            if let value = try? payload.decoded(RequestCancelPayload.self) { self = .requestCancel(value) } else { self = .unknown(type: type, payload: payload) }
        case "session.replay_gap":
            if let value = try? payload.decoded(SessionReplayGapPayload.self) { self = .sessionReplayGap(value) } else { self = .unknown(type: type, payload: payload) }
        case "background.complete":
            if let value = try? payload.decoded(BackgroundCompletePayload.self) { self = .backgroundComplete(value) } else { self = .unknown(type: type, payload: payload) }
        case "btw.complete":
            if let value = try? payload.decoded(BackgroundCompletePayload.self) { self = .btwComplete(value) } else { self = .unknown(type: type, payload: payload) }
        case "error":
            if let value = try? payload.decoded(GatewayErrorPayload.self) { self = .error(value) } else { self = .unknown(type: type, payload: payload) }
        case "status.update":
            if let value = try? payload.decoded(StatusUpdatePayload.self) { self = .statusUpdate(value) } else { self = .unknown(type: type, payload: payload) }
        case "session.title":
            if let value = try? payload.decoded(SessionTitlePayload.self) { self = .sessionTitle(value) } else { self = .unknown(type: type, payload: payload) }
        case "notification.show":
            if let value = try? payload.decoded(NotificationShowPayload.self) { self = .notificationShow(value) } else { self = .unknown(type: type, payload: payload) }
        case "notification.clear":
            if let value = try? payload.decoded(NotificationClearPayload.self) { self = .notificationClear(value) } else { self = .unknown(type: type, payload: payload) }
        default:
            self = .unknown(type: type, payload: payload)
        }
    }
}
