import Foundation
@main struct ProviderRecoveryChecks {
    static func main() {
        let id=UUID()
        let image=ProviderDraftAttachment(id:UUID(),name:"sample.png",mime:"image/png",data:Data([1,2,3]))
        let file=ProviderDraftAttachment(id:UUID(),name:"sample.txt",mime:"text/plain",data:Data("draft".utf8))
        let attempt=ProviderDraftAttempt(id:id,text:"original",images:[image],files:[file],outcome:"review")
        var state=ProviderDraftRecord()
        state.attempt=attempt
        state.text="new draft typed while sending"
        let changed=ProviderDraftArchive.reconcile(state,id:id,outcome:.needsReview)
        precondition(changed.attempt?.images==[image] && changed.attempt?.files==[file])
        precondition(changed.text==state.text)
        precondition(ProviderDraftArchive.restore(changed)==nil)
        let wrongTurn=ProviderDraftArchive.reconcile(state,id:UUID(),outcome:.completed)
        precondition(wrongTurn==state)
        let confirmed=ProviderDraftArchive.reconcile(state,id:id,outcome:.completed)
        precondition(confirmed.attempt==nil && confirmed.text==state.text)
        state.text=""
        let restored=ProviderDraftArchive.restore(state)
        precondition(restored?.text=="original" && restored?.images==[image] && restored?.files==[file] && restored?.attempt==nil)
        let keyA=ProviderDraftArchive.key(server:"https://a",provider:"provider",session:"1")
        precondition(keyA != ProviderDraftArchive.key(server:"https://a",provider:"provider",session:"2"))
        precondition(keyA != ProviderDraftArchive.key(server:"https://b",provider:"provider",session:"1"))
        precondition(keyA != ProviderDraftArchive.key(server:"https://a",provider:"other",session:"1"))
        print("provider recovery checks passed")
    }
}
