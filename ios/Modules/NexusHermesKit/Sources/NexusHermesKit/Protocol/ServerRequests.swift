import Foundation

/// 服务端→客户端 JSON-RPC 请求（`approval`、`clarify` 及未知扩展方法）。
/// `raw` 保留完整帧；未知方法的 params 以 JSONValue 无损传递。
public struct ServerRequest: Sendable, Equatable {
    public let id: RPCID
    public let method: String
    public let params: JSONValue
    public let raw: JSONValue

    public init(id: RPCID, method: String, params: JSONValue, raw: JSONValue? = nil) {
        self.id = id
        self.method = method
        self.params = params
        self.raw = raw ?? .object([
            "jsonrpc": .string("2.0"),
            "id": .string(id.stringValue),
            "method": .string(method),
            "params": params,
        ])
    }

    public var sessionID: String? {
        params["session_id"]?.stringValue ?? params["session_id_hint"]?.stringValue
    }

    /// 若 method == "approval"，返回类型化审批请求。
    public var approval: ApprovalRequest? {
        guard method == ServerRequestMethod.approval else { return nil }
        return try? params.decoded(ApprovalRequest.self)
    }

    /// 若 method == "clarify"，返回类型化追问请求。
    public var clarify: ClarifyRequest? {
        guard method == ServerRequestMethod.clarify else { return nil }
        return try? params.decoded(ClarifyRequest.self)
    }
}

public struct ApprovalJob: Codable, Sendable, Equatable {
    public var jobID: String?
    public var kind: String?
    public var summary: String?
    public var detail: JSONValue?
    public enum CodingKeys: String, CodingKey {
        case kind, summary, detail
        case jobID = "job_id"
    }
}

public struct ApprovalRequest: Codable, Sendable, Equatable {
    public var requestID: String?
    public var promptID: String?
    public var sessionID: String?
    public var sessionIDHint: String?
    public var executionGeneration: Int?
    public var command: String?
    public var description: String?
    public var choices: [String]?
    public var kind: String?
    public var path: String?
    public var access: String?
    public var host: String?
    public var label: String?
    public var risk: JSONValue?
    public var jobs: [ApprovalJob]?
    public var toolName: String?
    public var runsOn: String?
    public var boundary: JSONValue?
    public var why: String?
    public var timeoutS: Double?
    public var createdAt: Double?
    public var deadlineAt: Double?

    public init(requestID: String? = nil, promptID: String? = nil, sessionID: String? = nil, sessionIDHint: String? = nil, executionGeneration: Int? = nil, command: String? = nil, description: String? = nil, choices: [String]? = nil, kind: String? = nil, path: String? = nil, access: String? = nil, host: String? = nil, label: String? = nil, risk: JSONValue? = nil, jobs: [ApprovalJob]? = nil, toolName: String? = nil, runsOn: String? = nil, boundary: JSONValue? = nil, why: String? = nil, timeoutS: Double? = nil, createdAt: Double? = nil, deadlineAt: Double? = nil) {
        self.requestID = requestID
        self.promptID = promptID
        self.sessionID = sessionID
        self.sessionIDHint = sessionIDHint
        self.executionGeneration = executionGeneration
        self.command = command
        self.description = description
        self.choices = choices
        self.kind = kind
        self.path = path
        self.access = access
        self.host = host
        self.label = label
        self.risk = risk
        self.jobs = jobs
        self.toolName = toolName
        self.runsOn = runsOn
        self.boundary = boundary
        self.why = why
        self.timeoutS = timeoutS
        self.createdAt = createdAt
        self.deadlineAt = deadlineAt
    }

    public enum CodingKeys: String, CodingKey {
        case command, description, choices, kind, path, access, host, label, risk, jobs, boundary, why
        case requestID = "request_id"
        case promptID = "prompt_id"
        case sessionID = "session_id"
        case sessionIDHint = "session_id_hint"
        case executionGeneration = "execution_generation"
        case toolName = "tool_name"
        case runsOn = "runs_on"
        case timeoutS = "timeout_s"
        case createdAt = "created_at"
        case deadlineAt = "deadline_at"
    }
}

public struct ClarifyQuestion: Codable, Sendable, Equatable {
    public var qid: String?
    public var question: String?
    public var choices: [JSONValue]?
    public var multiSelect: Bool?

    public enum CodingKeys: String, CodingKey {
        case qid, question, choices
        case multiSelect = "multi_select"
    }
}

public struct ClarifyRequest: Codable, Sendable, Equatable {
    public var requestID: String?
    public var promptID: String?
    public var sessionID: String?
    public var executionGeneration: Int?
    public var questions: [ClarifyQuestion]?
    public var answers: JSONValue?
    public var kind: String?
    public var question: String?
    public var choices: [JSONValue]?
    public var multiSelect: Bool?
    public var timeoutS: Double?
    public var createdAt: Double?
    public var deadlineAt: Double?

    public enum CodingKeys: String, CodingKey {
        case questions, answers, kind, question, choices
        case requestID = "request_id"
        case promptID = "prompt_id"
        case sessionID = "session_id"
        case executionGeneration = "execution_generation"
        case multiSelect = "multi_select"
        case timeoutS = "timeout_s"
        case createdAt = "created_at"
        case deadlineAt = "deadline_at"
    }
}

/// 对服务端请求的应答。
public enum ServerRequestReply: Sendable, Equatable {
    /// 以 `result` 回复（如 `{"choice":"once"}` 或 `{"answers":{...}}`）。
    case result(JSONValue)
    /// 以 JSON-RPC error 回复（如 `-32601` 未实现）。
    case error(code: Int, message: String, data: JSONValue? = nil)
    /// 不处理；客户端会按规范回复 `-32601 method not found`。
    case unhandled
}

public typealias ServerRequestHandler = @Sendable (ServerRequest) async -> ServerRequestReply
