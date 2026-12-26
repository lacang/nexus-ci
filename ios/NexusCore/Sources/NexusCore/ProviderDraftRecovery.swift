import Foundation
import CryptoKit

/// Local-only drafts are partitioned by exact server/provider/session, including the unsent new-chat slot.
struct ProviderDraftAttachment:Codable,Equatable {
    let id:UUID
    let name:String
    let mime:String
    let data:Data
}
struct ProviderDraftAttempt:Codable,Equatable,Identifiable {
    let id:UUID
    let text:String
    let images:[ProviderDraftAttachment]
    let files:[ProviderDraftAttachment]
    var outcome:String = "review"
}
struct ProviderDraftRecord:Codable,Equatable {
    var text=""
    var images:[ProviderDraftAttachment]=[]
    var files:[ProviderDraftAttachment]=[]
    var attempt:ProviderDraftAttempt?
    var empty:Bool {text.isEmpty && images.isEmpty && files.isEmpty && attempt==nil}
}
enum ProviderDraftArchive {
    @MainActor private static var volatile:[String:ProviderDraftRecord]=[:]
    @MainActor static func keepInMemory(_ value:ProviderDraftRecord,key:String){volatile[key]=value}
    @MainActor static func memory(_ key:String)->ProviderDraftRecord?{volatile[key]}
    @MainActor static func clearMemory(_ key:String){volatile[key]=nil}
    static func key(server:String,provider:String,session:String?)->String {
        let fields=[server,provider,session ?? ""]
        let encoded=fields.map{String($0.utf8.count)+":"+$0}.joined(separator:"|")
        return SHA256.hash(data:Data(encoded.utf8)).map{String(format:"%02x",$0)}.joined()
    }
    private static func path(_ key:String) throws->URL {
        guard key.count==64,key.allSatisfy({"0123456789abcdef".contains($0)}) else{throw URLError(.badURL)}
        let root=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        return root.appendingPathComponent("NexusProviderDraft-"+key+".json")
    }
    static func read(_ key:String)throws->ProviderDraftRecord {
        let url=try path(key)
        guard FileManager.default.fileExists(atPath:url.path) else{return ProviderDraftRecord()}
        let data=try Data(contentsOf:url)
        guard data.count<=64*1024*1024 else{throw URLError(.dataLengthExceedsMaximum)}
        return try JSONDecoder().decode(ProviderDraftRecord.self,from:data)
    }
    static func write(_ value:ProviderDraftRecord,key:String)throws {
        _=try read(key) // Existing unreadable recovery may not be discarded by an automatic save.
        var total=value.images.reduce(0){$0+$1.data.count}+value.files.reduce(0){$0+$1.data.count}
        if let attempt=value.attempt {
            total+=attempt.images.reduce(0){$0+$1.data.count}+attempt.files.reduce(0){$0+$1.data.count}
        }
        guard total<=40*1024*1024,value.text.utf8.count<=256_000,(value.attempt?.text.utf8.count ?? 0)<=256_000 else{throw URLError(.dataLengthExceedsMaximum)}
        let data=try JSONEncoder().encode(value)
        guard data.count<=64*1024*1024 else{throw URLError(.dataLengthExceedsMaximum)}
        var url=try path(key)
        #if os(iOS)
        try data.write(to:url,options:[.atomic,.completeFileProtection])
        #else
        try data.write(to:url,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
        #endif
        var metadata=URLResourceValues()
        metadata.isExcludedFromBackup=true
        try? url.setResourceValues(metadata)
    }
    /// Reconcile only the exact in-flight attempt. A later or other-session draft cannot be erased.
    static func reconcile(_ value:ProviderDraftRecord,id:UUID,outcome:ProviderSendOutcome)->ProviderDraftRecord {
        guard var attempt=value.attempt,attempt.id==id else{return value}
        var result=value
        if outcome == .completed {result.attempt=nil}
        else{attempt.outcome=outcome == .notDispatched ? "not_dispatched":"review";result.attempt=attempt}
        return result
    }
    static func restore(_ value:ProviderDraftRecord)->ProviderDraftRecord? {
        guard let attempt=value.attempt,value.text.isEmpty,value.images.isEmpty,value.files.isEmpty else{return nil}
        var result=value
        result.text=attempt.text;result.images=attempt.images;result.files=attempt.files;result.attempt=nil
        return result
    }
}
public enum ProviderSendOutcome:Equatable {
    case notDispatched
    case completed
    case needsReview
}
