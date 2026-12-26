import Foundation

/// A task identity and a conversation identity are different namespaces.
struct NexusTaskStopIntent {
    enum Kind {case session, macTask, codexSession}
    let kind:Kind
    let path:String
    static func target(_ task:TaskV2)->Self? {
        guard task.can_stop==true, let agent=task.agent else {return nil}
        switch agent {
        case "dsh","hermes","codex":
            guard task.session_agent==agent,let sid=task.session_id,let encoded=component(sid) else {return nil}
            return .init(kind:agent=="codex" ? .codexSession:.session,
                         path:agent=="codex" ? "api/codex/sessions/"+encoded+"/stop" : "api/agents/"+agent+"/sessions/"+encoded+"/stop")
        case "dsh-mac":
            guard let encoded=component(task.id) else {return nil}
            return .init(kind:.macTask,path:"api/dsh-mac/tasks/"+encoded+"/cancel")
        default:return nil
        }
    }
    private static func component(_ id:String)->String? {
        guard !id.isEmpty,id.utf8.count<=512,id != ".",id != "..",!id.contains("/"),!id.contains("\\"),
              id.rangeOfCharacter(from:.controlCharacters)==nil else {return nil}
        return id.addingPercentEncoding(withAllowedCharacters:.alphanumerics.union(CharacterSet(charactersIn:"-_.")))
    }
}
struct NexusTaskStopReply:Decodable {
    let ok:Bool
    let pending:Bool?
    let terminal:Bool?
    let status:String?
    func accepted(for kind:NexusTaskStopIntent.Kind)->Bool {
        guard ok else {return false}
        switch kind {
        case .session:
            return (pending==true && terminal==false && status=="pending") ||
                (pending==false && terminal==true && status=="cancelled")
        case .macTask,.codexSession:return true // adapters acknowledge the request; not the end of the job.
        }
    }
}
