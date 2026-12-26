import Foundation
struct NexusLocalSkill: Identifiable, Codable {
    var id = UUID()
    var name: String
    var instruction: String
    // Optional for backward compatibility with already installed v0.9 entries.
    var source: String?
    var version: String?
    var description: String?
    var enabled: Bool?
    var revisions: [NexusSkillRevision]?
    var isEnabled: Bool { enabled != false }
}


/// Content snapshots only. Neither account permissions nor enabled state are restored.
struct NexusSkillRevision: Identifiable, Codable, Equatable {
    var id = UUID()
    var date: Date
    var name: String
    var instruction: String
    var source: String?
    var version: String?
    var description: String?
    init(_ skill:NexusLocalSkill, at:Date) {
        date=at; name=skill.name; instruction=skill.instruction
        source=skill.source; version=skill.version; description=skill.description
    }
    func matches(_ s:NexusLocalSkill) -> Bool {
        name==s.name && instruction==s.instruction && source==s.source && version==s.version && description==s.description
    }
    var byteCost:Int {
        var bytes = name.utf8.count + instruction.utf8.count
        bytes += source?.utf8.count ?? 0
        bytes += version?.utf8.count ?? 0
        bytes += description?.utf8.count ?? 0
        return bytes
    }
}
enum NexusSkillHistory {
    static let limit=8, byteLimit=512_000
    static func replacing(_ old:NexusLocalSkill,with incoming:NexusLocalSkill,preserveEnabled:Bool,now:Date=Date())->NexusLocalSkill {
        var next=incoming
        next.id=old.id
        if preserveEnabled { next.enabled=old.enabled }
        let previous=NexusSkillRevision(old,at:now)
        var history=old.revisions ?? []
        if !previous.matches(next) { history.insert(previous,at:0) }
        var kept=[NexusSkillRevision](),size=0
        for entry in history.prefix(limit) {
            guard entry.byteCost<=byteLimit-size else {continue}
            kept.append(entry);size+=entry.byteCost
        }
        next.revisions=kept.isEmpty ? nil:kept
        return next
    }
    static func restoring(_ revisionID:UUID,in current:NexusLocalSkill)->NexusLocalSkill? {
        guard let revision=current.revisions?.first(where:{$0.id==revisionID}) else{return nil}
        var next=current
        next.name=revision.name;next.instruction=revision.instruction;next.source=revision.source
        next.version=revision.version;next.description=revision.description
        return replacing(current,with:next,preserveEnabled:true)
    }
}
