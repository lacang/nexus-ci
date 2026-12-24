import Foundation
import NexusHermesKit

public enum HermesAttachmentKind: String, Sendable, Equatable {
    case image
    case media
    case file
}

public enum HermesAttachmentState: String, Sendable, Equatable {
    case pending
    case uploading
    case uploaded
    case failed
}

public struct HermesPendingAttachment: Identifiable, Equatable, Sendable {
    public let id: String
    public var filename: String
    public var mimeType: String
    public let kind: HermesAttachmentKind
    public let data: Data
    public var state: HermesAttachmentState
    public var remotePath: String?
    public var error: String?

    public init(
        id: String = UUID().uuidString,
        filename: String,
        mimeType: String,
        kind: HermesAttachmentKind,
        data: Data,
        state: HermesAttachmentState = .pending,
        remotePath: String? = nil,
        error: String? = nil
    ) {
        self.id = id
        self.filename = filename
        self.mimeType = mimeType
        self.kind = kind
        self.data = data
        self.state = state
        self.remotePath = remotePath
        self.error = error
    }
}

public enum HermesAttachmentPolicy {
    private static let imageExtensions: Set<String> = [".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".heic", ".avif"]

    public static func kind(filename: String, mimeType: String) -> HermesAttachmentKind {
        let ext = AttachmentLimits.fileExtension(of: filename)
        let mime = mimeType.lowercased()
        if mime.hasPrefix("image/") || imageExtensions.contains(ext) { return .image }
        if mime.hasPrefix("audio/") || mime.hasPrefix("video/") || AttachmentLimits.mediaExtensions.contains(ext) {
            return .media
        }
        return .file
    }

    public static func maxBytes(for kind: HermesAttachmentKind) -> Int {
        switch kind {
        case .image: return AttachmentLimits.chatImageMaxBytes
        case .media: return AttachmentLimits.chatMediaMaxBytes
        case .file: return AttachmentLimits.chatFileMaxBytes
        }
    }

    /// 返回本地化错误 key（由调用方用 maxBytes 格式化）；nil 表示通过。
    public static func validationErrorKey(filename: String, mimeType: String, byteCount: Int) -> String? {
        guard byteCount > 0 else { return "attachments.emptyFile" }
        let kind = kind(filename: filename, mimeType: mimeType)
        guard byteCount > maxBytes(for: kind) else { return nil }
        switch kind {
        case .image: return "attachments.imageLimit"
        case .media, .file: return "attachments.limit"
        }
    }
}

public enum HermesVoicePhase: Equatable, Sendable {
    case idle
    case recording
    case transcribing
    case speaking
    case failed(String)

    public var isRecording: Bool { self == .recording }
    public var isTranscribing: Bool { self == .transcribing }
    public var isSpeaking: Bool { self == .speaking }
}

public enum HermesVoiceStateMachine {
    public static func canStartRecording(_ phase: HermesVoicePhase) -> Bool {
        if case .failed = phase { return true }
        return phase == .idle
    }

    public static func afterStartRecording(_ phase: HermesVoicePhase) -> HermesVoicePhase {
        canStartRecording(phase) ? .recording : phase
    }

    public static func afterStopRecording(_ phase: HermesVoicePhase) -> HermesVoicePhase {
        phase == .recording ? .transcribing : phase
    }

    public static func afterTranscription(_ phase: HermesVoicePhase, success: Bool, error: String? = nil) -> HermesVoicePhase {
        guard phase == .transcribing || phase == .recording else { return phase }
        if success { return .idle }
        return .failed(error ?? "")
    }

    public static func afterSpeak(_ phase: HermesVoicePhase, started: Bool, error: String? = nil) -> HermesVoicePhase {
        if started { return .speaking }
        return .failed(error ?? "")
    }

    public static func afterStopSpeaking(_ phase: HermesVoicePhase) -> HermesVoicePhase {
        phase == .speaking ? .idle : phase
    }
}
