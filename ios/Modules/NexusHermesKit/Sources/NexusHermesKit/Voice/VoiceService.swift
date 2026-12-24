import Foundation

/// Hermes 语音 REST 服务（M3 服务线 B）。
///
/// 支持：`/api/audio/transcribe`、`/api/audio/voice-config`、`/api/audio/voice-live/*`、
/// `/api/audio/elevenlabs/voices`、`/api/audio/speak`、`/api/audio/tts-lease`、`/api/audio/stt-lease`。
/// 不包含录音/播放（由 App/UI 层用 AVFoundation 实现）；音频流式 WS 仅提供路径/消息模型，
/// 实际 socket 连接待后续接入（见 `docs/hermes-integration/SERVICES-B.md`）。
public struct HermesVoiceService: Sendable {
    public let http: HTTPClient

    public init(http: HTTPClient) {
        self.http = http
    }

    // MARK: - Transcribe

    public func transcribe(
        dataURL: String,
        mimeType: String? = nil,
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> VoiceTranscriptionResult {
        _ = try VoiceLimits.validateTranscription(dataURL: dataURL, declaredMIMEType: mimeType)
        let request = VoiceTranscriptionRequest(
            dataURL: dataURL.trimmingCharacters(in: .whitespacesAndNewlines),
            mimeType: mimeType
        )
        return try await http.json(
            VoiceTranscriptionResult.self,
            path: "api/audio/transcribe",
            method: "POST",
            query: Self.profileQuery(profile),
            body: try http.encodeJSON(request),
            auth: auth,
            timeout: timeout
        )
    }

    /// 便捷入口：从原始音频字节构造 data URL 并转写。
    public func transcribe(
        audio: Data,
        mimeType: String = "audio/webm",
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> VoiceTranscriptionResult {
        let dataURL = try VoiceLimits.makeDataURL(audio: audio, mimeType: mimeType)
        return try await transcribe(
            dataURL: dataURL,
            mimeType: mimeType,
            profile: profile,
            auth: auth,
            timeout: timeout
        )
    }

    // MARK: - Voice config / live status

    public func voiceConfig(profile: String? = nil, auth: HTTPAuth? = nil, timeout: TimeInterval? = nil) async throws -> VoiceConfigResult {
        try await http.json(
            VoiceConfigResult.self,
            path: "api/audio/voice-config",
            query: Self.profileQuery(profile),
            auth: auth,
            timeout: timeout
        )
    }

    public func voiceLiveStatus(profile: String? = nil, auth: HTTPAuth? = nil, timeout: TimeInterval? = nil) async throws -> VoiceLiveStatusResult {
        try await http.json(
            VoiceLiveStatusResult.self,
            path: "api/audio/voice-live/status",
            query: Self.profileQuery(profile),
            auth: auth,
            timeout: timeout
        )
    }

    // MARK: - Voice live session / release / models

    public func createVoiceLiveSession(
        _ request: VoiceLiveSessionRequest = VoiceLiveSessionRequest(),
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> VoiceLiveSessionResult {
        try await http.json(
            VoiceLiveSessionResult.self,
            path: "api/audio/voice-live/session",
            method: "POST",
            query: Self.profileQuery(profile),
            body: try http.encodeJSON(request),
            auth: auth,
            timeout: timeout
        )
    }

    public func releaseVoiceLiveSession(
        _ request: VoiceLiveReleaseRequest = VoiceLiveReleaseRequest(),
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> VoiceLiveReleaseResult {
        try await http.json(
            VoiceLiveReleaseResult.self,
            path: "api/audio/voice-live/release",
            method: "POST",
            query: Self.profileQuery(profile),
            body: try http.encodeJSON(request),
            auth: auth,
            timeout: timeout
        )
    }

    public func geminiLiveModels(
        includeAll: Bool = false,
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> GeminiLiveModelsResult {
        var query = Self.profileQuery(profile)
        if includeAll { query["include_all"] = "true" }
        return try await http.json(
            GeminiLiveModelsResult.self,
            path: "api/audio/voice-live/gemini/models",
            query: query,
            auth: auth,
            timeout: timeout
        )
    }

    public func elevenLabsVoices(profile: String? = nil, auth: HTTPAuth? = nil, timeout: TimeInterval? = nil) async throws -> ElevenLabsVoicesResult {
        try await http.json(
            ElevenLabsVoicesResult.self,
            path: "api/audio/elevenlabs/voices",
            query: Self.profileQuery(profile),
            auth: auth,
            timeout: timeout
        )
    }

    // MARK: - Speak / leases

    public func speak(
        text: String,
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> VoiceSpeakResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NexusHermesError.server(status: 400, message: "Text is required")
        }
        return try await http.json(
            VoiceSpeakResult.self,
            path: "api/audio/speak",
            method: "POST",
            query: Self.profileQuery(profile),
            body: try http.encodeJSON(VoiceSpeakRequest(text: trimmed)),
            auth: auth,
            timeout: timeout
        )
    }

    /// `POST /api/audio/tts-lease`：`active: true` 注册租约并预热 TTS；`false` 释放。
    public func ttsLease(
        lease: String,
        active: Bool = true,
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> VoiceLeaseResult {
        try await sendLease(
            path: "api/audio/tts-lease",
            lease: lease,
            active: active,
            profile: profile,
            auth: auth,
            timeout: timeout
        )
    }

    /// `POST /api/audio/stt-lease`：`active: true` 预热本地 STT；`false` 为 no-op。
    public func sttLease(
        lease: String,
        active: Bool = true,
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> VoiceLeaseResult {
        try await sendLease(
            path: "api/audio/stt-lease",
            lease: lease,
            active: active,
            profile: profile,
            auth: auth,
            timeout: timeout
        )
    }

    // MARK: - Helpers

    private func sendLease(
        path: String,
        lease: String,
        active: Bool,
        profile: String?,
        auth: HTTPAuth?,
        timeout: TimeInterval?
    ) async throws -> VoiceLeaseResult {
        let trimmed = lease.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NexusHermesError.server(status: 400, message: "lease is required")
        }
        let request = VoiceLeaseRequest(lease: trimmed, active: active)
        return try await http.json(
            VoiceLeaseResult.self,
            path: path,
            method: "POST",
            query: Self.profileQuery(profile),
            body: try http.encodeJSON(request),
            auth: auth,
            timeout: timeout
        )
    }

    static func profileQuery(_ profile: String?) -> [String: String] {
        guard let profile, !profile.isEmpty else { return [:] }
        return ["profile": profile]
    }
}
