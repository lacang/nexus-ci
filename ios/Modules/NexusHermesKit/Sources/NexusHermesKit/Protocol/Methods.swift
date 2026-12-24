import Foundation

// MARK: - 方法名

public enum GatewayMethod {
    public static let gatewayPing = "gateway.ping"
    public static let clientHello = "client.hello"
    public static let clientCapabilities = "client.capabilities"
    public static let runtimeDescribe = "runtime.describe"
    public static let sessionCreate = "session.create"
    public static let sessionResume = "session.resume"
    public static let sessionDetach = "session.detach"
    public static let sessionList = "session.list"
    public static let sessionTranscript = "session.transcript"
    public static let sessionEventsSince = "session.events.since"
    public static let sessionInterrupt = "session.interrupt"
    public static let sessionSteer = "session.steer"
    public static let sessionRedirect = "session.redirect"
    public static let sessionMutate = "session.mutate"
    public static let promptSubmit = "prompt.submit"
    public static let promptCancel = "prompt.cancel"
    public static let promptBackground = "prompt.background"
    public static let approvalRespond = "approval.respond"
    public static let clarifyRespond = "clarify.respond"
}

public enum ServerRequestMethod {
    public static let approval = "approval"
    public static let clarify = "clarify"
}

// MARK: - 公共结构

public struct ClientIdentity: Codable, Sendable, Equatable {
    public var name: String
    public var version: String?
    public var kind: String?

    public init(name: String, version: String? = nil, kind: String? = nil) {
        self.name = name
        self.version = version
        self.kind = kind
    }
}

public struct CanonicalAttachment: Codable, Sendable, Equatable {
    public var path: String
    public var mime: String

    public init(path: String, mime: String) {
        self.path = path
        self.mime = mime
    }
}

public struct OpenRequestEntry: Codable, Sendable, Equatable {
    public var id: String?
    public var method: String?
    public var params: JSONValue?
}

// MARK: - 连接/能力

public struct RuntimeDescribeParams: Codable, Sendable, Equatable {
    public init() {}
}

public struct RuntimeDescribeResult: Codable, Sendable, Equatable {
    public var instanceID: String?
    public var profileID: String?
    public var authorityEpoch: Int?
    public var capabilities: [String]?
    public var sessionCreate: JSONValue?
    public var skin: JSONValue?
    public enum CodingKeys: String, CodingKey {
        case capabilities, skin
        case instanceID = "instance_id"
        case profileID = "profile_id"
        case authorityEpoch = "authority_epoch"
        case sessionCreate = "session_create"
    }
}

public struct ClientHelloParams: Codable, Sendable, Equatable {
    public var capabilities: [String]?
    public var watermarks: JSONValue?
    public var sessionEpochs: JSONValue?
    public var sessionProfiles: JSONValue?

    public init(capabilities: [String]? = nil, watermarks: JSONValue? = nil, sessionEpochs: JSONValue? = nil, sessionProfiles: JSONValue? = nil) {
        self.capabilities = capabilities
        self.watermarks = watermarks
        self.sessionEpochs = sessionEpochs
        self.sessionProfiles = sessionProfiles
    }

    public enum CodingKeys: String, CodingKey {
        case capabilities, watermarks
        case sessionEpochs = "session_epochs"
        case sessionProfiles = "session_profiles"
    }
}

public struct ClientHelloResult: Codable, Sendable, Equatable {
    public var capabilities: JSONValue?
    public var perSessionReplay: [JSONValue]?
    public var openRequests: [OpenRequestEntry]?
    public var raw: JSONValue?

    public init(capabilities: JSONValue? = nil, perSessionReplay: [JSONValue]? = nil, openRequests: [OpenRequestEntry]? = nil) {
        self.capabilities = capabilities
        self.perSessionReplay = perSessionReplay
        self.openRequests = openRequests
    }

    public enum CodingKeys: String, CodingKey {
        case capabilities
        case perSessionReplay = "per_session_replay"
        case openRequests = "open_requests"
    }

}

public struct ClientCapabilitiesParams: Codable, Sendable, Equatable {
    public var serverRequests: Bool?
    public var capabilities: [String]?
    public var client: ClientIdentity?

    public init(serverRequests: Bool? = nil, capabilities: [String]? = nil, client: ClientIdentity? = nil) {
        self.serverRequests = serverRequests
        self.capabilities = capabilities
        self.client = client
    }

    public enum CodingKeys: String, CodingKey {
        case capabilities, client
        case serverRequests = "server_requests"
    }
}

// MARK: - Session

public struct SessionCreateParams: Codable, Sendable, Equatable {
    public var requestID: String?
    public var source: String
    public var cwd: String?
    public var model: String?
    public var provider: String?
    public var toolsets: [String]?
    public var reasoning: String?
    public var skills: [String]?
    public var title: String?
    public var hidden: Bool?
    public var client: ClientIdentity?
    public var profile: String?

    public init(
        requestID: String? = nil,
        source: String = "gui",
        cwd: String? = nil,
        model: String? = nil,
        provider: String? = nil,
        toolsets: [String]? = nil,
        reasoning: String? = nil,
        skills: [String]? = nil,
        title: String? = nil,
        hidden: Bool? = nil,
        client: ClientIdentity? = nil,
        profile: String? = nil
    ) {
        self.requestID = requestID
        self.source = source
        self.cwd = cwd
        self.model = model
        self.provider = provider
        self.toolsets = toolsets
        self.reasoning = reasoning
        self.skills = skills
        self.title = title
        self.hidden = hidden
        self.client = client
        self.profile = profile
    }

    public enum CodingKeys: String, CodingKey {
        case source, cwd, model, provider, toolsets, reasoning, skills, title, hidden, client, profile
        case requestID = "request_id"
    }
}

public struct SessionResumeParams: Codable, Sendable, Equatable {
    public var sessionID: String
    public var title: String?
    public var latest: String?
    public var workspace: String?
    public var source: String?
    public var deferHistory: Bool?
    public var omitMessages: Bool?
    public var cols: Int?
    public var displayProjection: Bool?
    public var profile: String?

    public init(
        sessionID: String,
        title: String? = nil,
        latest: String? = nil,
        workspace: String? = nil,
        source: String? = nil,
        deferHistory: Bool? = nil,
        omitMessages: Bool? = nil,
        cols: Int? = nil,
        displayProjection: Bool? = nil,
        profile: String? = nil
    ) {
        self.sessionID = sessionID
        self.title = title
        self.latest = latest
        self.workspace = workspace
        self.source = source
        self.deferHistory = deferHistory
        self.omitMessages = omitMessages
        self.cols = cols
        self.displayProjection = displayProjection
        self.profile = profile
    }

    public enum CodingKeys: String, CodingKey {
        case title, latest, workspace, source, cols, profile
        case sessionID = "session_id"
        case deferHistory = "defer_history"
        case omitMessages = "omit_messages"
        case displayProjection = "display_projection"
    }
}

public struct SessionDetachParams: Codable, Sendable, Equatable {
    public var sessionID: String
    public var profile: String?

    public init(sessionID: String, profile: String? = nil) {
        self.sessionID = sessionID
        self.profile = profile
    }

    public enum CodingKeys: String, CodingKey {
        case profile
        case sessionID = "session_id"
    }
}

public struct SessionListParams: Codable, Sendable, Equatable {
    public var scope: String?
    public var limit: Int?
    public var title: String?
    public var includeHidden: Bool?
    public var workspace: String?
    public var picker: Bool?
    public var query: String?
    public var cursor: String?
    public var profile: String?

    public init(
        scope: String? = nil,
        limit: Int? = nil,
        title: String? = nil,
        includeHidden: Bool? = nil,
        workspace: String? = nil,
        picker: Bool? = nil,
        query: String? = nil,
        cursor: String? = nil,
        profile: String? = nil
    ) {
        self.scope = scope
        self.limit = limit
        self.title = title
        self.includeHidden = includeHidden
        self.workspace = workspace
        self.picker = picker
        self.query = query
        self.cursor = cursor
        self.profile = profile
    }

    public enum CodingKeys: String, CodingKey {
        case scope, limit, title, workspace, picker, query, cursor, profile
        case includeHidden = "include_hidden"
    }
}

public struct SessionListRow: Codable, Sendable, Equatable {
    public var sessionID: String?
    public var id: String?
    public var title: String?
    public var source: String?
    public var startedAt: Double?
    public var messageCount: Int?
    public var running: Bool?
    public var model: String?
    public var resolvedID: String?
    public var rootTitle: String?
    public var preview: String?
    public var lastReply: String?
    public var cwd: String?
    public var gitBranch: String?
    public var workspace: String?
    public var lastActiveAt: Double?
    public var pinned: Bool?
    public enum CodingKeys: String, CodingKey {
        case id, title, source, running, model, preview, cwd, workspace, pinned
        case sessionID = "session_id"
        case startedAt = "started_at"
        case messageCount = "message_count"
        case resolvedID = "resolved_id"
        case rootTitle = "root_title"
        case lastReply = "last_reply"
        case gitBranch = "git_branch"
        case lastActiveAt = "last_active_at"
    }
}

public struct SessionListResult: Codable, Sendable, Equatable {
    public var sessions: [SessionListRow]?
    public var scope: String?
    public var nextCursor: String?
    public enum CodingKeys: String, CodingKey {
        case sessions, scope
        case nextCursor = "next_cursor"
    }
}

public struct SessionTranscriptParams: Codable, Sendable, Equatable {
    public var sessionID: String
    public var subagentID: String?
    public var cursor: String?
    public var limit: Int?
    public var order: String?
    public var profile: String?

    public init(sessionID: String, subagentID: String? = nil, cursor: String? = nil, limit: Int? = nil, order: String? = nil, profile: String? = nil) {
        self.sessionID = sessionID
        self.subagentID = subagentID
        self.cursor = cursor
        self.limit = limit
        self.order = order
        self.profile = profile
    }

    public enum CodingKeys: String, CodingKey {
        case cursor, limit, order, profile
        case sessionID = "session_id"
        case subagentID = "subagent_id"
    }
}

public struct SessionEventsSinceParams: Codable, Sendable, Equatable {
    public var sessionID: String
    public var lastSeen: Int?
    public var lastSequence: Int?
    public var replayEpoch: String?
    public var profile: String?

    public init(sessionID: String, lastSeen: Int? = nil, lastSequence: Int? = nil, replayEpoch: String? = nil, profile: String? = nil) {
        self.sessionID = sessionID
        self.lastSeen = lastSeen
        self.lastSequence = lastSequence
        self.replayEpoch = replayEpoch
        self.profile = profile
    }

    public enum CodingKeys: String, CodingKey {
        case profile
        case sessionID = "session_id"
        case lastSeen = "last_seen"
        case lastSequence = "last_sequence"
        case replayEpoch = "replay_epoch"
    }
}

public struct SessionEventsResult: Codable, Sendable, Equatable {
    public var events: [GatewayEvent]?
    public var latestSeq: Int?
    public var lastSequence: Int?
    public var epoch: String?
    public var replayEpoch: String?
    public var truncated: Bool?
    public var snapshotRequired: Bool?
    public var count: Int?
    public var openRequests: [OpenRequestEntry]?

    public init(events: [GatewayEvent]? = nil, latestSeq: Int? = nil, lastSequence: Int? = nil, epoch: String? = nil, replayEpoch: String? = nil, truncated: Bool? = nil, snapshotRequired: Bool? = nil, count: Int? = nil, openRequests: [OpenRequestEntry]? = nil) {
        self.events = events
        self.latestSeq = latestSeq
        self.lastSequence = lastSequence
        self.epoch = epoch
        self.replayEpoch = replayEpoch
        self.truncated = truncated
        self.snapshotRequired = snapshotRequired
        self.count = count
        self.openRequests = openRequests
    }

    public enum CodingKeys: String, CodingKey {
        case events, epoch, truncated, count
        case latestSeq = "latest_seq"
        case lastSequence = "last_sequence"
        case replayEpoch = "replay_epoch"
        case snapshotRequired = "snapshot_required"
        case openRequests = "open_requests"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.events = try container.decodeIfPresent([GatewayEvent].self, forKey: .events)
        self.latestSeq = try container.decodeIfPresent(Int.self, forKey: .latestSeq)
        self.lastSequence = try container.decodeIfPresent(Int.self, forKey: .lastSequence)
        self.epoch = try container.decodeIfPresent(String.self, forKey: .epoch)
        self.replayEpoch = try container.decodeIfPresent(String.self, forKey: .replayEpoch)
        self.truncated = try container.decodeIfPresent(Bool.self, forKey: .truncated)
        self.snapshotRequired = try container.decodeIfPresent(Bool.self, forKey: .snapshotRequired)
        self.count = try container.decodeIfPresent(Int.self, forKey: .count)
        self.openRequests = try container.decodeIfPresent([OpenRequestEntry].self, forKey: .openRequests)
    }
}

public struct SessionSteerParams: Codable, Sendable, Equatable {
    public var sessionID: String
    public var executionGeneration: Int?
    public var text: String
    public var attachments: [CanonicalAttachment]?
    public var profile: String?

    public init(sessionID: String, executionGeneration: Int? = nil, text: String, attachments: [CanonicalAttachment]? = nil, profile: String? = nil) {
        self.sessionID = sessionID
        self.executionGeneration = executionGeneration
        self.text = text
        self.attachments = attachments
        self.profile = profile
    }

    public enum CodingKeys: String, CodingKey {
        case text, attachments, profile
        case sessionID = "session_id"
        case executionGeneration = "execution_generation"
    }
}

public typealias SessionRedirectParams = SessionSteerParams

public struct SessionInterruptParams: Codable, Sendable, Equatable {
    public var sessionID: String
    public var executionGeneration: Int?
    public var holdQueue: Bool?
    public var resume: Bool?
    public var profile: String?

    public init(sessionID: String, executionGeneration: Int? = nil, holdQueue: Bool? = nil, resume: Bool? = nil, profile: String? = nil) {
        self.sessionID = sessionID
        self.executionGeneration = executionGeneration
        self.holdQueue = holdQueue
        self.resume = resume
        self.profile = profile
    }

    public enum CodingKeys: String, CodingKey {
        case resume, profile
        case sessionID = "session_id"
        case executionGeneration = "execution_generation"
        case holdQueue = "hold_queue"
    }
}

public struct SessionMutateParams: Codable, Sendable, Equatable {
    public var sessionID: String
    public var requestID: String
    public var expectedRevision: Int
    public var expectedGeneration: Int?
    public var operation: String
    public var payload: JSONValue
    public var profile: String?

    public init(sessionID: String, requestID: String, expectedRevision: Int, expectedGeneration: Int? = nil, operation: String, payload: JSONValue = .object([:]), profile: String? = nil) {
        self.sessionID = sessionID
        self.requestID = requestID
        self.expectedRevision = expectedRevision
        self.expectedGeneration = expectedGeneration
        self.operation = operation
        self.payload = payload
        self.profile = profile
    }

    public enum CodingKeys: String, CodingKey {
        case operation, payload, profile
        case sessionID = "session_id"
        case requestID = "request_id"
        case expectedRevision = "expected_revision"
        case expectedGeneration = "expected_generation"
    }
}

public struct PromptSubmitParams: Codable, Sendable, Equatable {
    public var sessionID: String
    public var text: String
    public var submissionID: String?
    public var inputID: String?
    public var queued: Bool?
    public var interruptAdmissionID: String?
    public var attachments: [CanonicalAttachment]?
    public var profile: String?

    public init(sessionID: String, text: String, submissionID: String? = nil, inputID: String? = nil, queued: Bool? = nil, interruptAdmissionID: String? = nil, attachments: [CanonicalAttachment]? = nil, profile: String? = nil) {
        self.sessionID = sessionID
        self.text = text
        self.submissionID = submissionID
        self.inputID = inputID
        self.queued = queued
        self.interruptAdmissionID = interruptAdmissionID
        self.attachments = attachments
        self.profile = profile
    }

    public enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case text
        case submissionID = "submission_id"
        case inputID = "input_id"
        case queued
        case interruptAdmissionID = "interrupt_admission_id"
        case attachments
        case profile
    }
}

public struct PromptCancelParams: Codable, Sendable, Equatable {
    public var sessionID: String
    public var admissionID: String?
    public var inputID: String?
    public var admissionIDs: [String]?
    public var inputIDs: [String]?
    public var profile: String?

    public init(sessionID: String, admissionID: String? = nil, inputID: String? = nil, admissionIDs: [String]? = nil, inputIDs: [String]? = nil, profile: String? = nil) {
        self.sessionID = sessionID
        self.admissionID = admissionID
        self.inputID = inputID
        self.admissionIDs = admissionIDs
        self.inputIDs = inputIDs
        self.profile = profile
    }

    public enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case admissionID = "admission_id"
        case inputID = "input_id"
        case admissionIDs = "admission_ids"
        case inputIDs = "input_ids"
        case profile
    }
}

public struct PromptBackgroundParams: Codable, Sendable, Equatable {
    public var sessionID: String
    public var text: String?
    public var question: String?
    public var submissionID: String?
    public var profile: String?

    public init(sessionID: String, text: String? = nil, question: String? = nil, submissionID: String? = nil, profile: String? = nil) {
        self.sessionID = sessionID
        self.text = text
        self.question = question
        self.submissionID = submissionID
        self.profile = profile
    }

    public enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case text, question, profile
        case submissionID = "submission_id"
    }
}

public struct ApprovalRespondParams: Codable, Sendable, Equatable {
    public var sessionID: String?
    public var executionGeneration: Int?
    public var promptID: String?
    public var requestID: String?
    public var choice: String
    public var all: Bool?
    public var reason: String?
    public var include: [Int]?

    public init(sessionID: String? = nil, executionGeneration: Int? = nil, promptID: String? = nil, requestID: String? = nil, choice: String, all: Bool? = nil, reason: String? = nil, include: [Int]? = nil) {
        self.sessionID = sessionID
        self.executionGeneration = executionGeneration
        self.promptID = promptID
        self.requestID = requestID
        self.choice = choice
        self.all = all
        self.reason = reason
        self.include = include
    }

    public enum CodingKeys: String, CodingKey {
        case choice, all, reason, include
        case sessionID = "session_id"
        case executionGeneration = "execution_generation"
        case promptID = "prompt_id"
        case requestID = "request_id"
    }
}

public struct ClarifyRespondParams: Codable, Sendable, Equatable {
    public var sessionID: String?
    public var executionGeneration: Int?
    public var promptID: String?
    public var answer: String?
    public var answers: [String: JSONValue]?
    public var outcome: String?

    public init(sessionID: String? = nil, executionGeneration: Int? = nil, promptID: String? = nil, answer: String? = nil, answers: [String: JSONValue]? = nil, outcome: String? = nil) {
        self.sessionID = sessionID
        self.executionGeneration = executionGeneration
        self.promptID = promptID
        self.answer = answer
        self.answers = answers
        self.outcome = outcome
    }

    public enum CodingKeys: String, CodingKey {
        case answer, answers, outcome
        case sessionID = "session_id"
        case executionGeneration = "execution_generation"
        case promptID = "prompt_id"
    }
}

// MARK: - 结果

public struct SessionSnapshot: Codable, Sendable, Equatable {
    public var sessionID: String?
    public var storedSessionID: String?
    public var messages: [JSONValue]?
    public var messageCount: Int?
    public var running: Bool?
    public var authorityEpoch: Int?
    public var replayEpoch: String?
    public var lastSequence: Int?
    public var subscriptionID: String?
    public var revision: Int?
    public var executionGeneration: Int?
    public var pending: [JSONValue]?
    public var prompts: [JSONValue]?
    public var info: JSONValue?
    public var todoState: JSONValue?
    public var openRequests: [OpenRequestEntry]?

    public enum CodingKeys: String, CodingKey {
        case messages, running, pending, prompts, info, revision
        case sessionID = "session_id"
        case storedSessionID = "stored_session_id"
        case messageCount = "message_count"
        case authorityEpoch = "authority_epoch"
        case replayEpoch = "replay_epoch"
        case lastSequence = "last_sequence"
        case subscriptionID = "subscription_id"
        case executionGeneration = "execution_generation"
        case todoState = "todo_state"
        case openRequests = "open_requests"
    }
}

public struct PromptResponseResult: Codable, Sendable, Equatable {
    public var status: String?
    public var promptID: String?
    public enum CodingKeys: String, CodingKey {
        case status
        case promptID = "prompt_id"
    }
}

public struct AdmissionStatus: Codable, Sendable, Equatable {
    public var admissionID: String?
    public var ref: JSONValue?
    public var sequence: Int?
    public var status: String?
    public var outcome: String?
    public var authorityEpoch: Int?
    public var executionGeneration: Int?

    public enum CodingKeys: String, CodingKey {
        case ref, sequence, status, outcome
        case admissionID = "admission_id"
        case authorityEpoch = "authority_epoch"
        case executionGeneration = "execution_generation"
    }
}

public struct CorrectionAck: Codable, Sendable, Equatable {
    public var status: String?
    public var text: String?
    public var executionGeneration: Int?
    public var authorityEpoch: Int?
    public var submissionID: String?
    public var delivered: Bool?
    public var voiceStopped: Bool?

    public enum CodingKeys: String, CodingKey {
        case status, text, delivered
        case executionGeneration = "execution_generation"
        case authorityEpoch = "authority_epoch"
        case submissionID = "submission_id"
        case voiceStopped = "voice_stopped"
    }
}

public struct SessionHandleResult: Codable, Sendable, Equatable {
    public var ref: JSONValue?
    public var instanceID: String?
    public var authorityEpoch: Int?
    public var revision: Int?
    public var executionGeneration: Int?
    public var executionState: String?
    public var holdStored: Bool?

    public enum CodingKeys: String, CodingKey {
        case ref, revision
        case instanceID = "instance_id"
        case authorityEpoch = "authority_epoch"
        case executionGeneration = "execution_generation"
        case executionState = "execution_state"
        case holdStored = "hold_stored"
    }
}

public struct SessionMutateResult: Codable, Sendable, Equatable {
    public var sessionID: String?
    public var operation: String?
    public var revision: Int?
    public var title: String?
    public var archived: Bool?

    public enum CodingKeys: String, CodingKey {
        case operation, revision, title, archived
        case sessionID = "session_id"
    }
}
