import Foundation
import CryptoKit

private struct QuickSavedMessage: Codable {
    var id: UUID
    var role: String
    var text: String
    var ts: Int
    var interrupted: Bool
    var attachments: [AttachmentItem]
    var images: [Data]
    var model: String?
    var delivery: NexusDeliveryEvidence?
    var publicReceipt: ProviderPublicReceipt?
    var unavailableImage:Bool?
    init(_ message: ChatMessage) {
        id=message.id; role=message.role; text=message.text; ts=message.ts
        interrupted=message.interrupted; attachments=message.attachments; images=message.localImages; model=message.model; delivery=message.delivery
        publicReceipt=message.publicReceipt;unavailableImage=message.unavailableImage
    }
    var message: ChatMessage {
        var result=ChatMessage(id:id,role:role,text:text,ts:ts,interrupted:interrupted,attachments:attachments,localImages:images,model:model,publicReceipt:publicReceipt,delivery:delivery)
        result.unavailableImage=unavailableImage ?? false
        return result
    }
}
private struct QuickSavedThread: Codable {
    var id: UUID
    var rows: [QuickSavedMessage]
    var draft: String
    var pinned: Bool
    var archived: Bool
    var title: String
    var lastProvider: String
    var lastProviderEndpointHash:String?
    var historyFloor:UUID?
    var attachedImages: [Data]
    var failedText: String?
    var failedAttachments: [Data]
    var routePreference:QuickRoutePreference?
    init(_ thread: QuickThread) {
        id=thread.id; rows=thread.rows.map(QuickSavedMessage.init); draft=thread.draft
        pinned=thread.pinned; archived=thread.archived; title=thread.title; lastProvider=thread.lastProvider
        lastProviderEndpointHash=thread.lastProviderEndpointHash;historyFloor=thread.historyFloor
        attachedImages=thread.attachedImages; failedText=thread.failedText;failedAttachments=thread.failedAttachments;routePreference=thread.routePreference
    }
    var thread: QuickThread {
        QuickThread(id:id,rows:rows.map(\.message),draft:draft,pinned:pinned,archived:archived,title:title,lastProvider:lastProvider,lastProviderEndpointHash:lastProviderEndpointHash,historyFloor:historyFloor,attachedImages:attachedImages,failedText:failedText,failedAttachments:failedAttachments,routePreference:routePreference)
    }
}
private struct QuickArchiveFile: Codable {
    var current: QuickSavedThread
    var history: [QuickSavedThread]
    var images: [Data]
    var failed: String?
    var failedImages: [Data]
}
struct QuickArchive {
    static let maximumBytes = 64 * 1024 * 1024
    struct Restored {
        var current: QuickThread
        var history: [QuickThread]
        var images: [Data]
        var failed: String?
        var failedImages: [Data]
    }
    static func url(for server: String) throws -> URL {
        let root = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        var folder = root.appendingPathComponent("Nexus-QuickHistory",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var excluded = URLResourceValues(); excluded.isExcludedFromBackup = true
        try? folder.setResourceValues(excluded)
        let id = SHA256.hash(data:Data(server.utf8)).map { String(format:"%02x",$0) }.joined()
        return folder.appendingPathComponent(id+".json")
    }
    static func load(_ url: URL) throws -> Restored? {
        guard FileManager.default.fileExists(atPath:url.path) else { return nil }
        guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0) <= maximumBytes else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        let data = try Data(contentsOf:url)
        let restored = try JSONDecoder().decode(QuickArchiveFile.self,from:data)
        return Restored(current:restored.current.thread,history:restored.history.map(\.thread),images:restored.images,failed:restored.failed,failedImages:restored.failedImages)
    }
    static func save(_ url: URL,current:QuickThread,history:[QuickThread],images:[Data],failed:String?,failedImages:[Data]) throws {
        // Temporary conversations, draft, failed text and images must never be archived.
        var visible = current.temporary ? QuickThread() : current
        visible.attachedImages=[];visible.failedText=nil;visible.failedAttachments=[]
        let snapshot = QuickArchiveFile(current:QuickSavedThread(visible),
            history:history.filter{!$0.temporary}.map(QuickSavedThread.init),
            images:current.temporary ? [] : images,failed:current.temporary ? nil : failed,
            failedImages:current.temporary ? [] : failedImages)
        let data = try JSONEncoder().encode(snapshot)
        guard data.count<=maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }
        #if os(iOS)
        try data.write(to:url,options:[.atomic,.completeFileProtection])
        #else
        try data.write(to:url,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
        #endif
    }
}
