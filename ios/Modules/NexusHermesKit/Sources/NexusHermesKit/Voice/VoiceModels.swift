import Foundation

// MARK: - Transcribe

/// `POST /api/audio/transcribe` 请求体：`{data_url, mime_type?}`。
public struct VoiceTranscriptionRequest: Codable, Sendable, Equatable {
    public var dataURL: String
    public var mimeType: String?

    public init(dataURL: String, mimeType: String? = nil) {
        self.dataURL = dataURL
        self.mimeType = mimeType
    }

    public enum CodingKeys: String, CodingKey {
        case dataURL = "data_url"
        case mimeType = "mime_type"
    }
}

/// `POST /api/audio/transcribe` 响应：`{ok, transcript, provider?}`。
public struct VoiceTranscriptionResult: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var transcript: String
    public var provider: String?

    public init(ok: Bool? = nil, transcript: String, provider: String? = nil) {
        self.ok = ok
        self.transcript = transcript
        self.provider = provider
    }
}

// MARK: - Voice config

/// `GET /api/audio/voice-config` 的 `stt`/`tts` 子配置。
/// 注意：`apiKey` 是服务端下发的供应商密钥（仅客户端内存使用，不能落盘/打日志）；
/// `description` 已脱敏。
public struct VoiceProviderConfig: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public var mode: String?
    public var reason: String?
    public var wire: String?
    public var provider: String?
    public var baseURL: String?
    public var apiKey: String?
    public var model: String?
    public var language: String?
    public var timeoutSeconds: Double?
    public var hallucinationFilter: JSONValue?
    public var label: String?
    public var voice: String?
    public var speed: Double?
    public var voiceID: String?
    public var pcmSampleRate: Int?
    public var extraBody: JSONValue?
    public var minLength: Int?
    public var available: Bool?
    public var streaming: Bool?
    public var streamingConversation: Bool?
    public var preview: Bool?
    public var previewConversation: Bool?

    public init() {}

    public enum CodingKeys: String, CodingKey {
        case mode, reason, wire, provider, model, language, label, voice, speed, available, streaming, preview
        case baseURL = "base_url"
        case apiKey = "api_key"
        case timeoutSeconds = "timeout_s"
        case hallucinationFilter = "hallucination_filter"
        case voiceID = "voice_id"
        case pcmSampleRate = "pcm_sample_rate"
        case extraBody = "extra_body"
        case minLength = "min_len"
        case streamingConversation = "streaming_conversation"
        case previewConversation = "preview_conversation"
    }

    public var description: String {
        "VoiceProviderConfig(mode: \(mode ?? "-"), provider: \(provider ?? "-"), model: \(model ?? "-"), apiKey: \(apiKey == nil ? "-" : "***"))"
    }

    public var debugDescription: String { description }
}

/// `GET /api/audio/voice-config` 响应：`{ok, stt, tts}`。
public struct VoiceConfigResult: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var stt: VoiceProviderConfig?
    public var tts: VoiceProviderConfig?

    public init(ok: Bool? = nil, stt: VoiceProviderConfig? = nil, tts: VoiceProviderConfig? = nil) {
        self.ok = ok
        self.stt = stt
        self.tts = tts
    }
}

// MARK: - Voice live

/// 单个 live voice engine 的非敏感就绪状态。
public struct VoiceLiveEngineStatus: Codable, Sendable, Equatable {
    public var available: Bool?
    public var reason: String?
    public var source: String?
    public var auth: String?
    public var credentials: JSONValue?
    public var model: String?
    public var voice: String?
    public var nousLogin: String?

    public init() {}

    public enum CodingKeys: String, CodingKey {
        case available, reason, source, auth, credentials, model, voice
        case nousLogin = "nous_login"
    }
}

/// `GET /api/audio/voice-live/status` 响应：`{ok, selected, mode, available, reason, model, voice, greeting, auto_candidates, engines}`。
public struct VoiceLiveStatusResult: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var selected: String?
    public var mode: String?
    public var available: Bool?
    public var reason: String?
    public var model: String?
    public var voice: String?
    public var greeting: Bool?
    public var autoCandidates: [String]?
    public var engines: [String: VoiceLiveEngineStatus]?

    public init() {}

    public enum CodingKeys: String, CodingKey {
        case ok, selected, mode, available, reason, model, voice, greeting, engines
        case autoCandidates = "auto_candidates"
    }
}

/// `POST /api/audio/voice-live/session` 请求体。
public struct VoiceLiveSessionRequest: Codable, Sendable, Equatable {
    public var engine: String
    public var sdp: String
    public var history: [JSONValue]?
    public var model: String?
    public var voice: String?
    public var resumeHandle: String
    public var noSearch: Bool

    public init(
        engine: String = "gpt-live",
        sdp: String = "",
        history: [JSONValue]? = nil,
        model: String? = nil,
        voice: String? = nil,
        resumeHandle: String = "",
        noSearch: Bool = false
    ) {
        self.engine = engine
        self.sdp = sdp
        self.history = history
        self.model = model
        self.voice = voice
        self.resumeHandle = resumeHandle
        self.noSearch = noSearch
    }

    public enum CodingKeys: String, CodingKey {
        case engine, sdp, history, model, voice
        case resumeHandle = "resume_handle"
        case noSearch = "no_search"
    }
}

/// GPT-Live 的 WebRTC 传输应答。
public struct VoiceLiveTransport: Codable, Sendable, Equatable {
    public var type: String?
    public var sdp: String?

    public init(type: String? = nil, sdp: String? = nil) {
        self.type = type
        self.sdp = sdp
    }
}

/// `POST /api/audio/voice-live/session` 响应（各引擎字段并集，未知字段忽略）。
/// `token` 可能是短期供应商凭据，`description` 已脱敏。
public struct VoiceLiveSessionResult: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public var ok: Bool?
    public var engine: String?
    public var greeting: String?
    public var token: String?
    public var wsURL: String?
    public var url: String?
    public var model: String?
    public var voice: String?
    public var expiresAt: JSONValue?
    public var resumed: Bool?
    public var releaseID: String?
    public var authFallback: JSONValue?
    public var session: JSONValue?
    public var transport: VoiceLiveTransport?
    public var wireProtocol: String?
    public var sessionUpdate: JSONValue?

    public init() {}

    public enum CodingKeys: String, CodingKey {
        case ok, engine, greeting, token, url, model, voice, resumed, session, transport
        case wsURL = "ws_url"
        case expiresAt = "expires_at"
        case releaseID = "release_id"
        case authFallback = "auth_fallback"
        case wireProtocol = "protocol"
        case sessionUpdate = "session_update"
    }

    public var description: String {
        "VoiceLiveSessionResult(engine: \(engine ?? "-"), model: \(model ?? "-"), voice: \(voice ?? "-"), token: \(token == nil ? "-" : "***"), releaseID: \(releaseID ?? "-"))"
    }

    public var debugDescription: String { description }
}

/// `POST /api/audio/voice-live/release` 请求体。
public struct VoiceLiveReleaseRequest: Codable, Sendable, Equatable {
    public var engine: String
    public var releaseID: String

    public init(engine: String = "gpt-live", releaseID: String = "") {
        self.engine = engine
        self.releaseID = releaseID
    }

    public enum CodingKeys: String, CodingKey {
        case engine
        case releaseID = "release_id"
    }
}

/// `POST /api/audio/voice-live/release` 响应：`{ok, outcome, usage?}`。
public struct VoiceLiveReleaseResult: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var outcome: String?
    public var usage: JSONValue?

    public init(ok: Bool? = nil, outcome: String? = nil, usage: JSONValue? = nil) {
        self.ok = ok
        self.outcome = outcome
        self.usage = usage
    }
}

/// `GET /api/audio/voice-live/gemini/models` 的模型行。
public struct GeminiLiveModel: Codable, Sendable, Equatable {
    public var id: String
    public var label: String?
    public var description: String?
    public var conversational: Bool?

    public init(id: String, label: String? = nil, description: String? = nil, conversational: Bool? = nil) {
        self.id = id
        self.label = label
        self.description = description
        self.conversational = conversational
    }
}

/// `GET /api/audio/voice-live/gemini/models` 响应：`{ok, available, models, default}`。
public struct GeminiLiveModelsResult: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var available: Bool?
    public var models: [GeminiLiveModel]?
    public var defaultModel: String?

    public init(ok: Bool? = nil, available: Bool? = nil, models: [GeminiLiveModel]? = nil, defaultModel: String? = nil) {
        self.ok = ok
        self.available = available
        self.models = models
        self.defaultModel = defaultModel
    }

    public enum CodingKeys: String, CodingKey {
        case ok, available, models
        case defaultModel = "default"
    }
}

// MARK: - ElevenLabs voices

public struct ElevenLabsVoice: Codable, Sendable, Equatable {
    public var voiceID: String
    public var name: String?
    public var label: String?

    public init(voiceID: String, name: String? = nil, label: String? = nil) {
        self.voiceID = voiceID
        self.name = name
        self.label = label
    }

    public enum CodingKeys: String, CodingKey {
        case name, label
        case voiceID = "voice_id"
    }
}

/// `GET /api/audio/elevenlabs/voices` 响应：`{available, voices, error?}`（无 ok 字段）。
public struct ElevenLabsVoicesResult: Codable, Sendable, Equatable {
    public var available: Bool?
    public var voices: [ElevenLabsVoice]?
    public var error: String?

    public init(available: Bool? = nil, voices: [ElevenLabsVoice]? = nil, error: String? = nil) {
        self.available = available
        self.voices = voices
        self.error = error
    }
}

// MARK: - Speak

public struct VoiceSpeakRequest: Codable, Sendable, Equatable {
    public var text: String

    public init(text: String) {
        self.text = text
    }
}

/// `POST /api/audio/speak` 响应：`{ok, data_url, mime_type, provider?}`。
public struct VoiceSpeakResult: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public var ok: Bool?
    public var dataURL: String
    public var mimeType: String?
    public var provider: String?

    public init(ok: Bool? = nil, dataURL: String, mimeType: String? = nil, provider: String? = nil) {
        self.ok = ok
        self.dataURL = dataURL
        self.mimeType = mimeType
        self.provider = provider
    }

    public enum CodingKeys: String, CodingKey {
        case ok, provider
        case dataURL = "data_url"
        case mimeType = "mime_type"
    }

    public var description: String {
        "VoiceSpeakResult(ok: \(ok.map(String.init) ?? "-"), mimeType: \(mimeType ?? "-"), provider: \(provider ?? "-"), dataURLBytes: \(dataURL.utf8.count))"
    }

    public var debugDescription: String { description }
}

// MARK: - TTS/STT lease

/// `POST /api/audio/tts-lease` 与 `/api/audio/stt-lease` 的请求体。
public struct VoiceLeaseRequest: Codable, Sendable, Equatable {
    public var lease: String
    public var active: Bool

    public init(lease: String, active: Bool = true) {
        self.lease = lease
        self.active = active
    }
}

/// lease 响应：`{ok, lease, active, leases?, released?, action?, warmed?, provider?, elapsed_ms?, error?}`。
public struct VoiceLeaseResult: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var lease: String?
    public var active: Bool?
    public var leases: [String]?
    public var released: JSONValue?
    public var action: String?
    public var warmed: Bool?
    public var provider: String?
    public var elapsedMS: Int?
    public var error: String?

    public init() {}

    public enum CodingKeys: String, CodingKey {
        case ok, lease, active, leases, released, action, warmed, provider, error
        case elapsedMS = "elapsed_ms"
    }
}

// MARK: - Audio WebSocket paths / 纯消息模型（实际连接 TODO）

/// 音频实时 WebSocket 路径（需要音频 WS ticket，当前 GatewayClient 仅处理 JSON-RPC，见 SERVICES-B.md）。
public enum VoiceWebSocketPath {
    public static let transcribeStream = "/api/audio/transcribe-stream"
    public static let speakStream = "/api/audio/speak-stream"
}

/// `/api/audio/transcribe-stream` 首帧：`{"sample_rate": 8000...48000}`；随后二进制 s16le PCM；结束发 `{"eos": true}`。
public struct TranscribeStreamStartFrame: Codable, Sendable, Equatable {
    public var sampleRate: Int

    public init(sampleRate: Int) {
        self.sampleRate = sampleRate
    }

    public enum CodingKeys: String, CodingKey {
        case sampleRate = "sample_rate"
    }
}

public struct TranscribeStreamEndFrame: Codable, Sendable, Equatable {
    public var eos: Bool

    public init(eos: Bool = true) {
        self.eos = eos
    }
}

/// `/api/audio/transcribe-stream` 服务端文本消息：`{type: partial|final|error, ...}`。
public struct TranscribeStreamServerEvent: Codable, Sendable, Equatable {
    public var type: String
    public var text: String?
    public var transcript: String?
    public var provider: String?
    public var message: String?

    public init(type: String, text: String? = nil, transcript: String? = nil, provider: String? = nil, message: String? = nil) {
        self.type = type
        self.text = text
        self.transcript = transcript
        self.provider = provider
        self.message = message
    }
}

/// `/api/audio/speak-stream` 客户端文本帧：`{text?, done?, stop?}`；服务端返回 JSON 控制帧 + 二进制 PCM。
public struct SpeakStreamClientFrame: Codable, Sendable, Equatable {
    public var text: String?
    public var done: Bool?
    public var stop: Bool?

    public init(text: String? = nil, done: Bool? = nil, stop: Bool? = nil) {
        self.text = text
        self.done = done
        self.stop = stop
    }
}

/// `/api/audio/speak-stream` 服务端 JSON 控制帧：`{type: start|end|fallback, sample_rate?, channels?, error?}`。
public struct SpeakStreamServerEvent: Codable, Sendable, Equatable {
    public var type: String
    public var sampleRate: Int?
    public var channels: Int?
    public var error: String?

    public init(type: String, sampleRate: Int? = nil, channels: Int? = nil, error: String? = nil) {
        self.type = type
        self.sampleRate = sampleRate
        self.channels = channels
        self.error = error
    }

    public enum CodingKeys: String, CodingKey {
        case type, channels, error
        case sampleRate = "sample_rate"
    }
}
