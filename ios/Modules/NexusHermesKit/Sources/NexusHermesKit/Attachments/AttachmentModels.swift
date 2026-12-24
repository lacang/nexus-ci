import Foundation

// MARK: - REST 响应/请求模型（字段来自 M1 审计 §3.12 与上游 uploads.py/files.py）

/// `file-upload` 返回的 `staged_upload` 收据；可原样作为 WS `file.attach` 的 `staged_upload`。
public struct StagedUploadDescriptor: Codable, Sendable, Equatable {
    public var installID: String
    public var path: String
    public var profileHome: String

    public init(installID: String, path: String, profileHome: String) {
        self.installID = installID
        self.path = path
        self.profileHome = profileHome
    }

    public enum CodingKeys: String, CodingKey {
        case installID = "install_id"
        case path
        case profileHome = "profile_home"
    }
}

/// `POST /api/chat/file-upload` 响应：`{ok, path, size, staged_upload?}`。
public struct ChatFileUploadResponse: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var path: String
    public var size: Int?
    public var stagedUpload: StagedUploadDescriptor?

    public init(ok: Bool? = nil, path: String, size: Int? = nil, stagedUpload: StagedUploadDescriptor? = nil) {
        self.ok = ok
        self.path = path
        self.size = size
        self.stagedUpload = stagedUpload
    }

    public enum CodingKeys: String, CodingKey {
        case ok, path, size
        case stagedUpload = "staged_upload"
    }
}

/// `POST /api/chat/image-upload` 与 `/api/chat/media-upload` 的 JSON 请求体。
/// 注意：两个端点接收的是 data URL JSON，不是 multipart。
public struct ChatMediaUploadRequest: Codable, Sendable, Equatable {
    public var dataURL: String
    public var filename: String?

    public init(dataURL: String, filename: String? = nil) {
        self.dataURL = dataURL
        self.filename = filename
    }

    public enum CodingKeys: String, CodingKey {
        case dataURL = "data_url"
        case filename
    }
}

/// `POST /api/chat/image-upload` 响应：`{ok, path, name, bytes, mime_type}`。
public struct ChatImageUploadResponse: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var path: String
    public var name: String?
    public var bytes: Int?
    public var mimeType: String?

    public init(ok: Bool? = nil, path: String, name: String? = nil, bytes: Int? = nil, mimeType: String? = nil) {
        self.ok = ok
        self.path = path
        self.name = name
        self.bytes = bytes
        self.mimeType = mimeType
    }

    public enum CodingKeys: String, CodingKey {
        case ok, path, name, bytes
        case mimeType = "mime_type"
    }
}

/// `POST /api/chat/media-upload` 响应：与图片上传同形。
public struct ChatMediaUploadResponse: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var path: String
    public var name: String?
    public var bytes: Int?
    public var mimeType: String?

    public init(ok: Bool? = nil, path: String, name: String? = nil, bytes: Int? = nil, mimeType: String? = nil) {
        self.ok = ok
        self.path = path
        self.name = name
        self.bytes = bytes
        self.mimeType = mimeType
    }

    public enum CodingKeys: String, CodingKey {
        case ok, path, name, bytes
        case mimeType = "mime_type"
    }
}

/// `POST /api/files/upload` 的 JSON 请求体：`{path, data_url, overwrite}`。
public struct ManagedFileUploadRequest: Codable, Sendable, Equatable {
    public var path: String
    public var dataURL: String
    public var overwrite: Bool

    public init(path: String, dataURL: String, overwrite: Bool = true) {
        self.path = path
        self.dataURL = dataURL
        self.overwrite = overwrite
    }

    public enum CodingKeys: String, CodingKey {
        case path
        case dataURL = "data_url"
        case overwrite
    }
}

/// `_managed_file_entry`：条目元数据。
public struct ManagedFileEntry: Codable, Sendable, Equatable {
    public var name: String?
    public var path: String?
    public var isDirectory: Bool?
    public var size: Int?
    public var mtime: Double?
    public var mimeType: String?
    public var brokenLink: Bool?

    public init(
        name: String? = nil,
        path: String? = nil,
        isDirectory: Bool? = nil,
        size: Int? = nil,
        mtime: Double? = nil,
        mimeType: String? = nil,
        brokenLink: Bool? = nil
    ) {
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.size = size
        self.mtime = mtime
        self.mimeType = mimeType
        self.brokenLink = brokenLink
    }

    public enum CodingKeys: String, CodingKey {
        case name, path, size, mtime
        case isDirectory = "is_directory"
        case mimeType = "mime_type"
        case brokenLink = "broken_link"
    }
}

/// `/api/files/upload` 与 `/api/files/upload-stream` 的响应（`_managed_write_result`）。
public struct ManagedFileWriteResponse: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var entry: ManagedFileEntry?
    public var path: String?
    public var root: String?
    public var lockedRoot: String?
    public var canChangePath: Bool?

    public init(
        ok: Bool? = nil,
        entry: ManagedFileEntry? = nil,
        path: String? = nil,
        root: String? = nil,
        lockedRoot: String? = nil,
        canChangePath: Bool? = nil
    ) {
        self.ok = ok
        self.entry = entry
        self.path = path
        self.root = root
        self.lockedRoot = lockedRoot
        self.canChangePath = canChangePath
    }

    public enum CodingKeys: String, CodingKey {
        case ok, entry, path, root
        case lockedRoot = "locked_root"
        case canChangePath = "can_change_path"
    }
}

// MARK: - WS JSON-RPC 附件 payload（纯模型，不依赖 GatewayClient）

/// Gateway WS 附件方法名（与 M1 审计 §3.12 对齐）。
public enum AttachmentGatewayMethod {
    public static let fileAttach = "file.attach"
    public static let imageAttachBytes = "image.attach_bytes"
    public static let mediaAttachBytes = "media.attach_bytes"
}

/// WS `file.attach` 参数：`{session_id, profile?, path?, data_url?, name?, staged_upload?}`。
/// 把 `ChatFileUploadResponse.stagedUpload` 原样传给 `staged_upload` 即可让服务端校验上传收据。
public struct FileAttachParams: Codable, Sendable, Equatable {
    public var sessionID: String
    public var profile: String?
    public var path: String?
    public var dataURL: String?
    public var name: String?
    public var stagedUpload: StagedUploadDescriptor?

    public init(
        sessionID: String,
        profile: String? = nil,
        path: String? = nil,
        dataURL: String? = nil,
        name: String? = nil,
        stagedUpload: StagedUploadDescriptor? = nil
    ) {
        self.sessionID = sessionID
        self.profile = profile
        self.path = path
        self.dataURL = dataURL
        self.name = name
        self.stagedUpload = stagedUpload
    }

    public static func hostPath(
        sessionID: String,
        path: String,
        name: String? = nil,
        profile: String? = nil
    ) -> FileAttachParams {
        FileAttachParams(sessionID: sessionID, profile: profile, path: path, name: name)
    }

    public static func dataURL(
        sessionID: String,
        dataURL: String,
        name: String? = nil,
        profile: String? = nil
    ) -> FileAttachParams {
        FileAttachParams(sessionID: sessionID, profile: profile, dataURL: dataURL, name: name)
    }

    public static func staged(
        sessionID: String,
        descriptor: StagedUploadDescriptor,
        name: String? = nil,
        profile: String? = nil
    ) -> FileAttachParams {
        FileAttachParams(sessionID: sessionID, profile: profile, name: name, stagedUpload: descriptor)
    }

    public enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case profile, path, name
        case dataURL = "data_url"
        case stagedUpload = "staged_upload"
    }
}

/// WS `image.attach_bytes` 参数：`{session_id, profile?, content_base64?/data?, filename?, ext?}`。
/// 上限 25 MiB decoded；magic bytes 由服务端决定类型。
public struct ImageAttachBytesParams: Codable, Sendable, Equatable {
    public var sessionID: String
    public var profile: String?
    public var contentBase64: String?
    public var data: String?
    public var filename: String?
    public var ext: String?

    public init(
        sessionID: String,
        profile: String? = nil,
        contentBase64: String? = nil,
        data: String? = nil,
        filename: String? = nil,
        ext: String? = nil
    ) {
        self.sessionID = sessionID
        self.profile = profile
        self.contentBase64 = contentBase64
        self.data = data
        self.filename = filename
        self.ext = ext
    }

    /// 从原始字节构造；先做 25 MiB 本地上限检查。
    public static func from(
        data: Data,
        sessionID: String,
        filename: String? = nil,
        ext: String? = nil,
        profile: String? = nil
    ) throws -> ImageAttachBytesParams {
        try AttachmentLimits.validateWebSocketImage(byteCount: data.count)
        return ImageAttachBytesParams(
            sessionID: sessionID,
            profile: profile,
            contentBase64: data.base64EncodedString(),
            filename: filename,
            ext: ext
        )
    }

    public enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case profile, data, filename, ext
        case contentBase64 = "content_base64"
    }
}

/// WS `media.attach_bytes` 参数；上限 64 MiB decoded，`filename`/`ext` 决定音频/视频。
public struct MediaAttachBytesParams: Codable, Sendable, Equatable {
    public var sessionID: String
    public var profile: String?
    public var contentBase64: String?
    public var data: String?
    public var filename: String?
    public var ext: String?

    public init(
        sessionID: String,
        profile: String? = nil,
        contentBase64: String? = nil,
        data: String? = nil,
        filename: String? = nil,
        ext: String? = nil
    ) {
        self.sessionID = sessionID
        self.profile = profile
        self.contentBase64 = contentBase64
        self.data = data
        self.filename = filename
        self.ext = ext
    }

    /// 从原始字节构造；先做 64 MiB 本地上限检查。
    public static func from(
        data: Data,
        sessionID: String,
        filename: String? = nil,
        ext: String? = nil,
        profile: String? = nil
    ) throws -> MediaAttachBytesParams {
        try AttachmentLimits.validateWebSocketMedia(byteCount: data.count)
        return MediaAttachBytesParams(
            sessionID: sessionID,
            profile: profile,
            contentBase64: data.base64EncodedString(),
            filename: filename,
            ext: ext
        )
    }

    public enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case profile, data, filename, ext
        case contentBase64 = "content_base64"
    }
}
