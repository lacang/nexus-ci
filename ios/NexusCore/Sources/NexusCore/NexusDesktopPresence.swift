import Foundation

/// Read-only local avatar event snapshot. It carries no conversation or credentials.
/// Freshness is mandatory; nil/stale/rollback never asserts online or actual activity.
struct NexusDesktopPresence:Decodable,Equatable,Sendable {
    let schema:Int,sequence:Int64,observedMS:Int64,state:String,online:Bool?
    enum CodingKeys:String,CodingKey {case schema,sequence,state,online;case observedMS="observed_ms"}
    static let states:Set<String>=Set(["idle","typing","thinking","reading","searching","coding","tool","dispatching","listening","speaking","completed","approval","error","offline"])
    static func decode(_ data:Data)->Self? {
        guard (1...4096).contains(data.count),let json=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
              Set(json.keys).isSubset(of:["schema","sequence","observed_ms","state","online"]),
              let r=try? JSONDecoder().decode(Self.self,from:data),r.schema==1,r.sequence>=0,
              states.contains(r.state),(r.state=="offline" ? r.online==false:r.online != false) else{return nil}
        return r
    }
    func accept(after prior:Self?,nowMS:Int64=Int64(Date().timeIntervalSince1970*1000))->Self? {
        guard nowMS>=0,observedMS>=0,observedMS<=nowMS+1000,observedMS>=nowMS-15_000 else{return nil}
        if let prior {
            if sequence<prior.sequence || observedMS<prior.observedMS{return nil}
            if sequence==prior.sequence && self != prior{return nil}
        }
        return self
    }
    static func read(_ url:URL)async->Self? {
        await Task.detached(priority:.utility){
            guard url.isFileURL,url.pathExtension.lowercased()=="json",
                  let a=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
                  a.isRegularFile==true,a.isSymbolicLink != true,let n=a.fileSize,(1...4096).contains(n),
                  let f=try? FileHandle(forReadingFrom:url) else{return nil}
            defer{try? f.close()}
            guard let bytes=try? f.read(upToCount:4097),bytes.count==n else{return nil}
            return decode(bytes)
        }.value
    }
}
