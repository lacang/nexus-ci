import Foundation
import CryptoKit

/// This journal is an anti-double-submit guard, not proof that a provider accepted
/// a request. Only a locally generated correlation UUID and non-content metadata are saved.
@MainActor
enum NexusImageSubmissionJournal {
    struct Entry:Codable,Equatable {
        let id:UUID
        let at:Date
        let mode:String
        let count:Int
    }
    enum Slot:Equatable {case empty;case pending(Entry);case unreadable}
    private static var live=[UUID:String]()
    static func isLive(_ id:UUID)->Bool{live[id] != nil}
    static func finishWaiting(_ id:UUID){live.removeValue(forKey:id)}
    private static func file(_ profile:String,root:URL?)throws->URL {
        let base:URL
        if let root {base=root}else{
            base=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:false).appendingPathComponent("NexusPendingImageSubmissions",isDirectory:true)
        }
        let hash=SHA256.hash(data:Data(profile.utf8)).map{String(format:"%02x",$0)}.joined()
        return base.appendingPathComponent(hash+".json",isDirectory:false)
    }
    static func read(_ profile:String,root:URL?=nil)->Slot {
        do {
            let url=try file(profile,root:root)
            let attrs=try FileManager.default.attributesOfItem(atPath:url.path)
            guard attrs[.type] as? FileAttributeType == .typeRegular,let size=attrs[.size] as? NSNumber,size.intValue<=2048 else{return .unreadable}
            let e=try JSONDecoder().decode(Entry.self,from:Data(contentsOf:url))
            guard ["generate","edit"].contains(e.mode),(1...3).contains(e.count) else{return .unreadable}
            return .pending(e)
        } catch let e as NSError {
            if e.domain==NSCocoaErrorDomain && (e.code==NSFileNoSuchFileError || e.code==NSFileReadNoSuchFileError){return .empty}
            return .unreadable
        }
    }
    static func reserve(_ profile:String,id:UUID,edit:Bool,count:Int,root:URL?=nil)throws->Entry {
        guard (1...3).contains(count),read(profile,root:root) == .empty else{throw CocoaError(.fileWriteFileExists)}
        let url=try file(profile,root:root)
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        let e=Entry(id:id,at:Date(),mode:edit ? "edit":"generate",count:count)
        // Exclusive creation: a second window cannot silently overwrite a pending request.
        try JSONEncoder().encode(e).write(to:url,options:.withoutOverwriting)
        live[id]=profile
        return e
    }
    /// Only the current token may settle a known request. Manual acknowledgement cannot
    /// unlink an in-flight operation, a directory, symlink, or another window's newer token.
    @discardableResult static func settle(_ profile:String,id:UUID,root:URL?=nil)->Bool {
        guard case let .pending(e)=read(profile,root:root),e.id==id,let url=try? file(profile,root:root) else{return false}
        do {try FileManager.default.removeItem(at:url);return true}catch{return false}
    }
    @discardableResult static func acknowledge(_ profile:String,expected:Slot,root:URL?=nil)->Bool {
        let observed=read(profile,root:root);guard observed==expected else{return false}
        switch observed {
        case .empty:return true
        case .pending(let e):return live[e.id] == nil && settle(profile,id:e.id,root:root)
        case .unreadable:
            guard !live.values.contains(profile),let url=try? file(profile,root:root),let attrs=try? FileManager.default.attributesOfItem(atPath:url.path),
                  attrs[.type] as? FileAttributeType == .typeRegular else{return false}
            do {try FileManager.default.removeItem(at:url);return true}catch{return false}
        }
    }
}
