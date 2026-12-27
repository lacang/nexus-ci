// Offline contract for the intended approved Apple test batch; no network calls.
import Foundation
@main struct QuickRecipientContract {
    static func main(){
        let ids=(0..<7).map{_ in UUID()},sid=UUID()
        func target(_ host:String,_ keyHash:String="A",_ rows:[UUID]?=nil)->NexusQuickRecipient{
            let recent=rows ?? ids
            return NexusQuickRecipient(thread:sid,server:"https://nexus.example",provider:"fixture",model:"M",
                base:"https://"+host+"/v1",ownerHash:keyHash,visibleRows:recent,contentMarks:recent.map{$0.uuidString},host:host)
        }
        let a=target("first.example"),b=target("second.example")
        precondition(a != b && a != target("first.example","B") && a != target("first.example","A",[]))
        var changedTurn=a;changedTurn.outgoingMark="new-draft"
        precondition(changedTurn != a)
        precondition(a.endpointHash != target("first.example","B").endpointHash)
        precondition(b.needsConsent(lastProvider:"fixture",previousEndpoint:a.endpointHash,hasHistory:true))
        precondition(a.needsConsent(lastProvider:"fixture",previousEndpoint:nil,hasHistory:true))
        precondition(!a.needsConsent(lastProvider:"fixture",previousEndpoint:a.endpointHash,hasHistory:true))
        precondition(!b.needsConsent(lastProvider:"fixture",previousEndpoint:a.endpointHash,hasHistory:false))
        precondition(NexusQuickRecipient.bounded(ids,floor:ids[4],turns:5,id:{$0})==Array(ids[4...]))
        precondition(NexusQuickRecipient.bounded(ids,floor:UUID(),turns:5,id:{$0}).isEmpty)
        precondition(NexusQuickRecipient.bounded(ids,floor:nil,turns:1,id:{$0})==Array(ids.suffix(2)))
    }
}
