import Foundation

public enum ChatRole: String, Codable, Sendable, Equatable {
    case user
    case assistant
    case system
    case tool
}

public enum MessageLifecycle: String, Codable, Sendable, Equatable {
    case pending
    case sent
    case streaming
    case completed
    case failed
    case interrupted
}

public enum ToolPhase: String, Codable, Sendable, Equatable {
    case generating
    case running
    case completed
    case failed
}

public struct ToolCallState: Sendable, Equatable, Identifiable {
    public var id: String
    public var toolID: String
    public var name: String
    public var phase: ToolPhase
    public var args: JSONValue?
    public var argsText: String?
    public var preview: String?
    public var result: JSONValue?
    public var summary: String?
    public var resultText: String?
    public var progress: JSONValue?
    public var fraction: Double?
    public var progressMessage: String?
    public var durationS: Double?
    public var error: String?
    public var startedAt: Date?
    public var completedAt: Date?

    public init(
        toolID: String,
        name: String,
        phase: ToolPhase = .running,
        args: JSONValue? = nil,
        argsText: String? = nil,
        preview: String? = nil,
        result: JSONValue? = nil,
        summary: String? = nil,
        resultText: String? = nil,
        progress: JSONValue? = nil,
        fraction: Double? = nil,
        progressMessage: String? = nil,
        durationS: Double? = nil,
        error: String? = nil,
        startedAt: Date? = nil,
        completedAt: Date? = nil
    ) {
        self.id = toolID
        self.toolID = toolID
        self.name = name
        self.phase = phase
        self.args = args
        self.argsText = argsText
        self.preview = preview
        self.result = result
        self.summary = summary
        self.resultText = resultText
        self.progress = progress
        self.fraction = fraction
        self.progressMessage = progressMessage
        self.durationS = durationS
        self.error = error
        self.startedAt = startedAt
        self.completedAt = completedAt
    }
}

public struct ChatMessage: Sendable, Equatable, Identifiable {
    public var id: String
    public var role: ChatRole
    public var text: String
    public var createdAt: Date
    public var updatedAt: Date
    public var clientMessageID: String?
    public var submissionID: String?
    public var serverMessageID: String?
    public var admissionID: String?
    public var turnID: String?
    public var status: MessageLifecycle
    public var interrupted: Bool
    public var error: String?
    public var reasoning: String
    public var thinking: String
    public var isInterim: Bool
    public var isBackground: Bool
    public var toolCalls: [ToolCallState]
    public var attachments: [JSONValue]
    public var model: String?
    public var usage: JSONValue?

    public init(
        id: String = UUID().uuidString,
        role: ChatRole,
        text: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        clientMessageID: String? = nil,
        submissionID: String? = nil,
        serverMessageID: String? = nil,
        admissionID: String? = nil,
        turnID: String? = nil,
        status: MessageLifecycle = .completed,
        interrupted: Bool = false,
        error: String? = nil,
        reasoning: String = "",
        thinking: String = "",
        isInterim: Bool = false,
        isBackground: Bool = false,
        toolCalls: [ToolCallState] = [],
        attachments: [JSONValue] = [],
        model: String? = nil,
        usage: JSONValue? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.clientMessageID = clientMessageID
        self.submissionID = submissionID
        self.serverMessageID = serverMessageID
        self.admissionID = admissionID
        self.turnID = turnID
        self.status = status
        self.interrupted = interrupted
        self.error = error
        self.reasoning = reasoning
        self.thinking = thinking
        self.isInterim = isInterim
        self.isBackground = isBackground
        self.toolCalls = toolCalls
        self.attachments = attachments
        self.model = model
        self.usage = usage
    }
}

public struct BackgroundCompletion: Sendable, Equatable, Identifiable {
    public let id: String
    public let taskID: String
    public let sessionID: String?
    public let text: String
    public let question: String?
    public let receivedAt: Date

    public init(taskID: String, sessionID: String?, text: String, question: String? = nil, receivedAt: Date = Date()) {
        self.id = "bg:\(taskID)"
        self.taskID = taskID
        self.sessionID = sessionID
        self.text = text
        self.question = question
        self.receivedAt = receivedAt
    }
}

/// 单会话 turn 状态机；与连接/网络/后台状态相互独立。
public enum TurnState: Sendable, Equatable {
    case idle
    case submitting
    case admitted
    case queued
    case streaming
    case toolRunning
    case waitingInput
    case steerQueued
    case stopping
    case stopped
    case completed
    case interrupted
    case failed(String)

    public var isRunning: Bool {
        switch self {
        case .submitting, .admitted, .queued, .streaming, .toolRunning, .waitingInput, .steerQueued, .stopping:
            return true
        case .idle, .stopped, .completed, .interrupted, .failed:
            return false
        }
    }

    public var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }

    public var failureMessage: String? {
        if case .failed(let message) = self { return message }
        return nil
    }
}
