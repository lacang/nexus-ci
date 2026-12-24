import Foundation

/// Hermes REST 附件服务（M3 服务线 B）。
///
/// 支持：
/// - `POST /api/chat/file-upload`（multipart `file`，16 MiB，`?profile=`）
/// - `POST /api/chat/image-upload`（JSON data URL，25 MiB，`?profile=`）
/// - `POST /api/chat/media-upload`（JSON data URL，64 MiB，`?profile=`）
/// - `POST /api/files/upload`（JSON data URL，100 MiB，指定 `path`）
/// - `POST /api/files/upload-stream`（multipart `file` + `path` + `overwrite`，100 MiB）
///
/// 所有请求经 `HTTPClient` 发送，自动继承其 `authProvider`（Bearer/session token）；
/// 401/403/404/409/429/413/5xx 与解码错误统一为 `NexusHermesError`。
public struct HermesAttachmentService: Sendable {
    public let http: HTTPClient

    public init(http: HTTPClient) {
        self.http = http
    }

    // MARK: - Chat file upload（multipart, 16 MiB）

    public func uploadChatFile(
        data: Data,
        fileName: String = "attachment",
        mimeType: String = "application/octet-stream",
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> ChatFileUploadResponse {
        try AttachmentLimits.validateChatFile(byteCount: data.count)
        var form = MultipartFormData()
        form.addFile(
            name: "file",
            fileName: fileName.isEmpty ? "attachment" : fileName,
            mimeType: mimeType,
            data: data
        )
        let finalized = form.finalized()
        let response = try await http.send(
            path: "api/chat/file-upload",
            method: "POST",
            query: Self.profileQuery(profile),
            body: finalized.body,
            headers: ["Content-Type": finalized.contentType],
            auth: auth,
            timeout: timeout
        )
        return try Self.decode(ChatFileUploadResponse.self, from: response.body)
    }

    // MARK: - Chat image upload（JSON data URL, 25 MiB）

    public func uploadChatImage(
        dataURL: String,
        filename: String? = nil,
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> ChatImageUploadResponse {
        let validated = try AttachmentLimits.validatedImageDataURL(dataURL)
        let request = ChatMediaUploadRequest(dataURL: validated.encodedString(), filename: filename)
        return try await http.json(
            ChatImageUploadResponse.self,
            path: "api/chat/image-upload",
            method: "POST",
            query: Self.profileQuery(profile),
            body: try http.encodeJSON(request),
            auth: auth,
            timeout: timeout
        )
    }

    /// 便捷入口：从原始图片字节构造 data URL；`mimeType` 默认按 magic bytes 推断，无法识别时用 `image/png`。
    public func uploadChatImage(
        data: Data,
        filename: String? = nil,
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> ChatImageUploadResponse {
        let detected = AttachmentLimits.detectedImageExtension(data)
        let mimeType: String
        switch detected {
        case ".png": mimeType = "image/png"
        case ".jpg", ".jpeg": mimeType = "image/jpeg"
        case ".gif": mimeType = "image/gif"
        case ".webp": mimeType = "image/webp"
        case ".bmp": mimeType = "image/bmp"
        case ".heic": mimeType = "image/heic"
        case ".avif": mimeType = "image/avif"
        default: mimeType = "image/png"
        }
        let dataURL = AttachmentDataURL(data: data, mimeType: mimeType).encodedString()
        return try await uploadChatImage(
            dataURL: dataURL,
            filename: filename,
            profile: profile,
            auth: auth,
            timeout: timeout
        )
    }

    // MARK: - Chat media upload（JSON data URL, 64 MiB）

    public func uploadChatMedia(
        dataURL: String,
        filename: String,
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> ChatMediaUploadResponse {
        let validated = try AttachmentLimits.validatedMediaDataURL(dataURL, filename: filename)
        let request = ChatMediaUploadRequest(dataURL: validated.payload.encodedString(), filename: filename)
        return try await http.json(
            ChatMediaUploadResponse.self,
            path: "api/chat/media-upload",
            method: "POST",
            query: Self.profileQuery(profile),
            body: try http.encodeJSON(request),
            auth: auth,
            timeout: timeout
        )
    }

    /// 便捷入口：从原始字节构造 data URL；MIME 按文件名后缀推导（服务端仍按后缀判断类型）。
    public func uploadChatMedia(
        data: Data,
        filename: String,
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> ChatMediaUploadResponse {
        guard let mime = AttachmentLimits.mediaMIMEType(for: filename) else {
            throw NexusHermesError.server(status: 400, message: "Unsupported audio or video type")
        }
        let dataURL = AttachmentDataURL(data: data, mimeType: mime).encodedString()
        return try await uploadChatMedia(
            dataURL: dataURL,
            filename: filename,
            profile: profile,
            auth: auth,
            timeout: timeout
        )
    }

    // MARK: - Managed files（JSON data URL / multipart stream, 100 MiB）

    public func uploadManagedFile(
        path: String,
        dataURL: String,
        overwrite: Bool = true,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> ManagedFileWriteResponse {
        guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NexusHermesError.server(status: 400, message: "path is required")
        }
        let validated = try AttachmentLimits.validatedManagedDataURL(dataURL)
        let request = ManagedFileUploadRequest(path: path, dataURL: validated.encodedString(), overwrite: overwrite)
        return try await http.json(
            ManagedFileWriteResponse.self,
            path: "api/files/upload",
            method: "POST",
            body: try http.encodeJSON(request),
            auth: auth,
            timeout: timeout
        )
    }

    public func uploadManagedFile(
        path: String,
        data: Data,
        mimeType: String = "application/octet-stream",
        overwrite: Bool = true,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> ManagedFileWriteResponse {
        try AttachmentLimits.validateManagedFile(byteCount: data.count)
        let dataURL = AttachmentDataURL(data: data, mimeType: mimeType).encodedString()
        return try await uploadManagedFile(
            path: path,
            dataURL: dataURL,
            overwrite: overwrite,
            auth: auth,
            timeout: timeout
        )
    }

    public func uploadManagedFileStream(
        path: String,
        data: Data,
        fileName: String = "file",
        mimeType: String = "application/octet-stream",
        overwrite: Bool = true,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> ManagedFileWriteResponse {
        guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NexusHermesError.server(status: 400, message: "path is required")
        }
        try AttachmentLimits.validateManagedFile(byteCount: data.count)
        var form = MultipartFormData()
        form.addField(name: "path", value: path)
        form.addField(name: "overwrite", value: overwrite ? "true" : "false")
        form.addFile(name: "file", fileName: fileName.isEmpty ? "file" : fileName, mimeType: mimeType, data: data)
        let finalized = form.finalized()
        let response = try await http.send(
            path: "api/files/upload-stream",
            method: "POST",
            body: finalized.body,
            headers: ["Content-Type": finalized.contentType],
            auth: auth,
            timeout: timeout
        )
        return try Self.decode(ManagedFileWriteResponse.self, from: response.body)
    }

    // MARK: - Helpers

    static func profileQuery(_ profile: String?) -> [String: String] {
        guard let profile, !profile.isEmpty else { return [:] }
        return ["profile": profile]
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw NexusHermesError.decoding("decode \(String(describing: type)): \(error)")
        }
    }
}
