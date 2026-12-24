import Foundation

/// Hermes 附件上传限制与本地校验（M1 审计 §3.12 / `web_upload_limit.py` / `hermes_constants.py`）。
///
/// 大小上限来自上游源码，客户端在上传前先做同样的检查，避免把明显超限的请求发到 handler。
/// HTTP 错误语义与 `HTTPClient` 一致：本地 413 映射为 `.server(status: 413, message:)`，
/// 本地参数/类型错误映射为 `.server(status: 400, ...)`。
public enum AttachmentLimits {
    // MARK: 常量

    /// `POST /api/chat/file-upload`：16 MiB（`WEBAPP_ATTACHMENT_MAX_BYTES`）。
    public static let chatFileMaxBytes = 16 * 1024 * 1024
    /// `POST /api/chat/image-upload`：25 MiB（`CHAT_IMAGE_MAX_BYTES`）。
    public static let chatImageMaxBytes = 25 * 1024 * 1024
    /// `POST /api/chat/media-upload`：64 MiB（`CHAT_MEDIA_MAX_BYTES`）。
    public static let chatMediaMaxBytes = 64 * 1024 * 1024
    /// `POST /api/files/upload` / `upload-stream`：100 MiB（`_MANAGED_FILE_MAX_BYTES`）。
    public static let managedFileMaxBytes = 100 * 1024 * 1024
    /// WS `image.attach_bytes`：25 MiB decoded（`prompt_attachments.py`）。
    public static let webSocketImageMaxBytes = 25 * 1024 * 1024
    /// WS `media.attach_bytes`：64 MiB decoded（`prompt_attachments.py`）。
    public static let webSocketMediaMaxBytes = 64 * 1024 * 1024

    /// 上游 multipart 请求体比原始文件多出的头部/边界余量（64 KiB）。
    public static let multipartOverheadAllowance = 64 * 1024
    /// 上游分块上传读取块大小（1 MiB）。
    public static let uploadChunkBytes = 1024 * 1024

    /// 请求体总上限，与 `web_upload_limit.py` 的 `CHAT_*_BODY_MAX_BYTES` 对齐。
    public static let chatFileBodyMaxBytes = chatFileMaxBytes + multipartOverheadAllowance
    public static let chatImageBodyMaxBytes = 4 * ((chatImageMaxBytes + 2) / 3) + multipartOverheadAllowance
    public static let chatMediaBodyMaxBytes = 4 * ((chatMediaMaxBytes + 2) / 3) + multipartOverheadAllowance

    /// `/api/chat/image-upload` 源码接受的后缀（PNG/JPEG/GIF/WebP/BMP；HEIC/AVIF 由服务端转码）。
    public static let imageExtensions: Set<String> = [".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp"]

    /// 上游 `AUDIO_EXTENSIONS`（agent/media_input.py）。
    public static let audioExtensions: Set<String> = [
        ".wav", ".mp3", ".m4a", ".aac", ".ogg", ".oga", ".opus", ".flac", ".weba", ".aiff", ".aif", ".amr",
    ]

    /// 上游 `VIDEO_EXTENSIONS`（agent/media_input.py）。
    public static let videoExtensions: Set<String> = [
        ".mp4", ".mov", ".m4v", ".mkv", ".avi", ".mpeg", ".mpg", ".3gp", ".wmv", ".flv", ".webm",
    ]

    public static let mediaExtensions: Set<String> = audioExtensions.union(videoExtensions)

    /// 上游 `_CHAT_MEDIA_MIMES`（files.py）。
    public static let mediaMIMETypes: [String: String] = [
        ".wav": "audio/wav", ".mp3": "audio/mpeg", ".m4a": "audio/mp4", ".aac": "audio/aac",
        ".ogg": "audio/ogg", ".oga": "audio/ogg", ".opus": "audio/ogg", ".flac": "audio/flac",
        ".weba": "audio/webm", ".mp4": "video/mp4", ".m4v": "video/mp4", ".mov": "video/quicktime",
        ".webm": "video/webm", ".mkv": "video/x-matroska", ".avi": "video/x-msvideo",
        ".mpeg": "video/mpeg", ".mpg": "video/mpeg",
    ]

    // MARK: 本地大小校验

    public static func validateChatFile(byteCount: Int) throws {
        if byteCount > chatFileMaxBytes {
            throw NexusHermesError.server(status: 413, message: "File is too large; cap is 16 MiB")
        }
    }

    public static func validateChatImage(byteCount: Int) throws {
        if byteCount > chatImageMaxBytes {
            throw NexusHermesError.server(status: 413, message: "Image is too large; cap is 25 MB")
        }
    }

    public static func validateChatMedia(byteCount: Int) throws {
        if byteCount > chatMediaMaxBytes {
            throw NexusHermesError.server(status: 413, message: "Clip is too large; cap is 64 MB")
        }
    }

    public static func validateManagedFile(byteCount: Int) throws {
        if byteCount > managedFileMaxBytes {
            throw NexusHermesError.server(status: 413, message: "File is too large")
        }
    }

    public static func validateWebSocketImage(byteCount: Int) throws {
        if byteCount > webSocketImageMaxBytes {
            throw NexusHermesError.server(
                status: 413,
                message: "image too large (\(byteCount) bytes; cap is 25 MB)"
            )
        }
    }

    public static func validateWebSocketMedia(byteCount: Int) throws {
        if byteCount > webSocketMediaMaxBytes {
            throw NexusHermesError.server(
                status: 413,
                message: "media too large (\(byteCount) bytes; cap is 64 MB)"
            )
        }
    }

    // MARK: 类型辅助

    /// 返回小写 `.ext`（含点）；无后缀返回空串。
    public static func fileExtension(of filename: String) -> String {
        let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
        return ext.isEmpty ? "" : "." + ext
    }

    /// 上游 media-upload 的 MIME 推导：先查 `_CHAT_MEDIA_MIMES`，否则 `audio/<ext>` / `video/<ext>`。
    public static func mediaMIMEType(for filename: String) -> String? {
        let ext = fileExtension(of: filename)
        guard mediaExtensions.contains(ext) else { return nil }
        if let mapped = mediaMIMETypes[ext] { return mapped }
        let subtype = String(ext.dropFirst())
        return audioExtensions.contains(ext) ? "audio/\(subtype)" : "video/\(subtype)"
    }

    /// 按 magic bytes 识别图片类型；HEIC/AVIF 允许（服务端尝试转 PNG）。
    /// 返回 `.png` / `.jpg` / `.gif` / `.webp` / `.bmp` / `.heic` / `.avif`，无法识别返回 nil。
    public static func detectedImageExtension(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(16))
        if bytes.count >= 8, Array(bytes[0..<8]) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] {
            return ".png"
        }
        if bytes.count >= 3, Array(bytes[0..<3]) == [0xFF, 0xD8, 0xFF] {
            return ".jpg"
        }
        if bytes.count >= 6 {
            let header = String(decoding: bytes[0..<6], as: UTF8.self)
            if header == "GIF87a" || header == "GIF89a" { return ".gif" }
        }
        if bytes.count >= 2, Array(bytes[0..<2]) == [0x42, 0x4D] {
            return ".bmp"
        }
        if bytes.count >= 12,
           String(decoding: bytes[0..<4], as: UTF8.self) == "RIFF",
           String(decoding: bytes[8..<12], as: UTF8.self) == "WEBP" {
            return ".webp"
        }
        if bytes.count >= 12, String(decoding: bytes[4..<8], as: UTF8.self) == "ftyp" {
            let brand = String(decoding: bytes[8..<12], as: UTF8.self).lowercased()
            if ["heic", "heix", "hevc", "hevx", "mif1", "msf1"].contains(brand) { return ".heic" }
            if ["avif", "avis"].contains(brand) { return ".avif" }
        }
        return nil
    }

    // MARK: data URL 校验

    /// 校验 data URL、图片 MIME、25 MiB 上限和 magic bytes，返回规范化后的 data URL。
    /// 对应 `files.py::_decode_data_url` + `_decode_chat_image_upload`。
    public static func validatedImageDataURL(_ dataURL: String) throws -> AttachmentDataURL {
        let payload = try AttachmentDataURL.decode(dataURL)
        guard payload.mimeType.lowercased().hasPrefix("image/") else {
            throw NexusHermesError.server(status: 400, message: "Upload payload must be an image")
        }
        try validateChatImage(byteCount: payload.data.count)
        guard detectedImageExtension(payload.data) != nil else {
            throw NexusHermesError.server(status: 400, message: "Unsupported image type")
        }
        return payload
    }

    /// 校验 data URL、64 MiB 上限与文件后缀，返回 (payload, 文件名对应的 MIME)。
    /// 对应 `files.py::_decode_data_url` + `upload_chat_media`。
    public static func validatedMediaDataURL(_ dataURL: String, filename: String) throws -> (payload: AttachmentDataURL, mimeType: String) {
        let payload = try AttachmentDataURL.decode(dataURL)
        try validateChatMedia(byteCount: payload.data.count)
        guard let mime = mediaMIMEType(for: filename) else {
            throw NexusHermesError.server(status: 400, message: "Unsupported audio or video type")
        }
        return (payload, mime)
    }

    /// 校验 `/api/files/upload` 的 data URL 与 100 MiB 上限。
    public static func validatedManagedDataURL(_ dataURL: String) throws -> AttachmentDataURL {
        let payload = try AttachmentDataURL.decode(dataURL)
        try validateManagedFile(byteCount: payload.data.count)
        return payload
    }
}

/// `data:<mime>;base64,<base64>` 的 Foundation-only 编解码。
/// 错误映射与上游 `files.py::_decode_data_url` 一致：400 `.server`。
public struct AttachmentDataURL: Sendable, Equatable {
    public let data: Data
    public let mimeType: String

    public init(data: Data, mimeType: String) {
        self.data = data
        self.mimeType = mimeType
    }

    public func encodedString() -> String {
        "data:\(mimeType);base64,\(data.base64EncodedString())"
    }

    public static func decode(_ dataURL: String) throws -> AttachmentDataURL {
        let text = dataURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("data:"), let comma = text.firstIndex(of: ",") else {
            throw NexusHermesError.server(status: 400, message: "Upload payload must be a data URL")
        }
        let headerStart = text.index(text.startIndex, offsetBy: 5)
        let header = String(text[headerStart..<comma])
        guard header.contains(";base64") else {
            throw NexusHermesError.server(status: 400, message: "Upload payload must be base64 encoded")
        }
        let mime = header.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map(String.init)
            .flatMap { $0.isEmpty ? nil : $0 } ?? "application/octet-stream"
        let encoded = String(text[text.index(after: comma)...])
        guard let data = Data(base64Encoded: encoded) else {
            throw NexusHermesError.server(status: 400, message: "Upload payload is not valid base64")
        }
        return AttachmentDataURL(data: data, mimeType: mime)
    }
}
