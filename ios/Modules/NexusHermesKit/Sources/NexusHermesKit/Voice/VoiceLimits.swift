import Foundation

/// 语音 REST 的本地校验与上限（M1 审计 §3.12 / 上游 `audio.py`）。
public enum VoiceLimits {
    /// `POST /api/audio/transcribe` 解码后上限：25 MiB（`_MAX_TRANSCRIPTION_UPLOAD_BYTES`）。
    public static let transcriptionMaxBytes = 25 * 1024 * 1024

    public struct AudioPayload: Sendable, Equatable {
        public let data: Data
        public let mimeType: String
    }

    /// 校验 `/api/audio/transcribe` 的 data URL：
    /// - 必须以 `data:` 开头且包含 `,`；
    /// - 必须带 `;base64`；
    /// - MIME 必须是 `audio/*` 或 `video/webm`；
    /// - base64 严格解码、非空、≤25 MiB。
    ///
    /// 对应上游 `audio.py::transcribe_audio_upload`。
    public static func validateTranscription(
        dataURL: String,
        declaredMIMEType: String? = nil
    ) throws -> AudioPayload {
        let text = dataURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("data:"), let comma = text.firstIndex(of: ",") else {
            throw NexusHermesError.server(status: 400, message: "Invalid audio payload")
        }
        let headerStart = text.index(text.startIndex, offsetBy: 5)
        let header = String(text[headerStart..<comma])
        guard header.contains(";base64") else {
            throw NexusHermesError.server(status: 400, message: "Audio payload must be base64 encoded")
        }
        let headerMIME = header.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map(String.init)
            .flatMap { $0.isEmpty ? nil : $0 } ?? "audio/webm"
        let declared = declaredMIMEType?.trimmingCharacters(in: .whitespacesAndNewlines)
        let mimeType = (declared?.isEmpty == false ? declared! : headerMIME)
        let normalizedMIME = mimeType.split(separator: ";", maxSplits: 1).first.map(String.init)?.lowercased() ?? ""
        guard normalizedMIME.hasPrefix("audio/") || normalizedMIME == "video/webm" else {
            throw NexusHermesError.server(status: 400, message: "Payload must be an audio recording")
        }
        let encoded = String(text[text.index(after: comma)...])
        guard let data = Data(base64Encoded: encoded) else {
            throw NexusHermesError.server(status: 400, message: "Audio payload is not valid base64")
        }
        guard !data.isEmpty else {
            throw NexusHermesError.server(status: 400, message: "Audio recording is empty")
        }
        guard data.count <= transcriptionMaxBytes else {
            throw NexusHermesError.server(status: 413, message: "Audio recording is too large")
        }
        return AudioPayload(data: data, mimeType: mimeType)
    }

    /// 便捷入口：从原始字节构造 `data:audio/...;base64,...`（先校验 MIME 与上限）。
    public static func makeDataURL(audio: Data, mimeType: String) throws -> String {
        let normalized = mimeType.split(separator: ";", maxSplits: 1).first.map(String.init)?.lowercased() ?? ""
        guard normalized.hasPrefix("audio/") || normalized == "video/webm" else {
            throw NexusHermesError.server(status: 400, message: "Payload must be an audio recording")
        }
        guard !audio.isEmpty else {
            throw NexusHermesError.server(status: 400, message: "Audio recording is empty")
        }
        guard audio.count <= transcriptionMaxBytes else {
            throw NexusHermesError.server(status: 413, message: "Audio recording is too large")
        }
        return "data:\(mimeType);base64,\(audio.base64EncodedString())"
    }
}
