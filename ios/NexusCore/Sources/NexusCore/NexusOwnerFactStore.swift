import Foundation

struct NexusOwnerFact:Identifiable,Codable,Equatable {
    var id=UUID()
    var revision=0
    var title:String
    var text:String
    var expiresAt:Date?
    var active:Bool=true
    var updatedAt=Date()
}
enum NexusOwnerFactStore {
    private static func path(_ server:String)throws->URL {
        let dir=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        return dir.appendingPathComponent("NexusOwnerFacts-"+NexusDocumentStore.namespace(server)+".json")
    }
    private static func all(_ server:String)throws->[NexusOwnerFact] {
        let path=try path(server)
        guard FileManager.default.fileExists(atPath:path.path) else{return []}
        let attrs=try path.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard attrs.isSymbolicLink != true,attrs.isRegularFile==true,(attrs.fileSize ?? Int.max)<=2_000_000 else{throw URLError(.cannotDecodeContentData)}
        return try JSONDecoder().decode([NexusOwnerFact].self,from:Data(contentsOf:path))
    }
    static func live(server:String,now:Date=Date())throws->[NexusOwnerFact] {
        try all(server).filter{($0.expiresAt ?? .distantFuture)>now}
    }
    static func id(_ fact:NexusOwnerFact,server:String)->String {
        "local.fact."+NexusDocumentStore.namespace(server)+"."+fact.id.uuidString+"."+String(fact.revision)
    }
    static func matches(_ item:SharedItem,server:String)->Bool{
        guard let facts=try? live(server:server) else{return false}
        return facts.contains{$0.active && id($0,server:server)==item.id && $0.title==item.label && $0.text==item.preview}
    }
    private static func write(_ entries:[NexusOwnerFact],server:String)throws{
        guard entries.count<=120,entries.allSatisfy({!$0.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.title.count<=120 && !$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.text.count<=4000}) else{throw URLError(.dataLengthExceedsMaximum)}
        var url=try path(server)
        let data=try JSONEncoder().encode(entries)
        guard data.count<=2_000_000 else{throw URLError(.dataLengthExceedsMaximum)}
        #if os(iOS)
        try data.write(to:url,options:[.atomic,.completeFileProtection])
        #else
        try data.write(to:url,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
        #endif
        var attrs=URLResourceValues();attrs.isExcludedFromBackup=true;try? url.setResourceValues(attrs)
    }
    static func purgeExpired(server:String,now:Date=Date())throws {
        let old=try all(server),next=old.filter{($0.expiresAt ?? .distantFuture)>now}
        if next.count != old.count {try write(next,server:server)}
    }
    static func save(_ value:NexusOwnerFact,original:NexusOwnerFact?,server:String,now:Date=Date())throws {
        var current=try live(server:server,now:now)
        var stored=value;stored.updatedAt=now
        guard (stored.expiresAt ?? .distantFuture)>now else{throw URLError(.resourceUnavailable)}
        if let original{
            guard original.id==value.id,let idx=current.firstIndex(where:{$0.id==original.id && $0.revision==original.revision}) else{throw URLError(.resourceUnavailable)}
            stored.revision=original.revision+1;current[idx]=stored
        } else{
            guard !current.contains(where:{$0.id==value.id}) else{throw URLError(.resourceUnavailable)}
            stored.revision=1;current.insert(stored,at:0)
        }
        try write(current,server:server)
    }
    static func remove(_ original:NexusOwnerFact,server:String)throws {
        var current=try live(server:server)
        guard let idx=current.firstIndex(where:{$0.id==original.id && $0.revision==original.revision}) else{throw URLError(.resourceUnavailable)}
        current.remove(at:idx);try write(current,server:server)
    }
}
