import Foundation

/// A user-requested, local snapshot, not a server backup. Only use explicit
/// allowlisted metadata; AttachmentItem also holds server paths and signed URLs.
struct NexusConversationExport: Encodable, Sendable {
    struct RemoteFile: Encodable, Sendable {
        let name: String?
        let mediaType: String?
        let bytes: Int?
        let contentIncluded = false
    }
    struct Row: Encodable, Sendable {
        let role: String
        let text: String
        let timestamp: Int
        let model: String?
        let interrupted: Bool
        let remoteFiles: [RemoteFile]
        let localImageCount: Int
        let localImagesBase64: [Data]?
    }
    let format = "nexus.loaded-conversation.v1"
    let scope = "loaded-messages-only"
    let localImagesIncluded: Bool
    let messages: [Row]
    static let limit = 16 * 1024 * 1024

    static func snapshot(_ input:[ChatMessage], images:Bool) throws -> Self {
        guard !input.isEmpty, input.count <= 10_000 else { throw ExportError.bounds }
        var budget = limit, rows:[Row] = []
        func charge(_ bytes:Int) throws {
            guard bytes >= 0, bytes <= budget else { throw ExportError.bounds }
            budget -= bytes
        }
        for message in input {
            try charge(128)
            try charge(message.text.utf8.count)
            try charge(message.role.utf8.count)
            try charge(message.model?.utf8.count ?? 0)
            guard message.attachments.count <= 512, message.localImages.count <= 64 else { throw ExportError.bounds }
            let files = try message.attachments.map { file -> RemoteFile in
                try charge(80)
                try charge(file.name?.utf8.count ?? 0); try charge(file.media_type?.utf8.count ?? 0)
                let basename = file.name.map { value in
                    let pathOnly = value.prefix { $0 != "?" && $0 != "#" }
                    return (String(pathOnly) as NSString).lastPathComponent
                }
                return RemoteFile(name:basename, mediaType:file.media_type, bytes:file.size)
            }
            if images {
                for image in message.localImages {
                    guard image.count <= limit else { throw ExportError.bounds }
                    try charge(4 * ((image.count + 2) / 3))
                }
            }
            rows.append(Row(role:message.role,text:message.text,timestamp:message.ts,model:message.model,
                            interrupted:message.interrupted,remoteFiles:files,localImageCount:message.localImages.count,
                            localImagesBase64:images ? message.localImages : nil))
        }
        return Self(localImagesIncluded:images,messages:rows)
    }
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= Self.limit else { throw ExportError.bounds }
        return data
    }
    enum ExportError: Error { case bounds }
}

