import Foundation
@testable import NexusCore

func runBuild42TraceChecks(_ check:(Bool,String)->Void) {
    let request=UUID().uuidString
    let second=UUID().uuidString
    let local=NexusDeliveryEvidence(requestID:request)
    check(local.initiated && !local.accepted && !local.consumed,"trace initiation does not prove acceptance or consumption")
    let agent=NexusTurnStatusWire(status:"running",gateway_state:nil,request_id:nil,session_id:nil,terminal:false)
    let receipt=agent.evidence(requestID:request,session:"s1",provider:false)
    check(receipt?.accepted == true && receipt?.consumed == false,"trace running not falsely read")
    let wrong=NexusTurnStatusWire(status:nil,gateway_state:"completed",request_id:second,session_id:"s1",terminal:true)
    check(wrong.evidence(requestID:request,session:"s1",provider:true)==nil,"trace wrong request receipt rejected")
    let wrongSession=NexusTurnStatusWire(status:nil,gateway_state:"running",request_id:request,session_id:"s2",terminal:false)
    check(wrongSession.evidence(requestID:request,session:"s1",provider:true)==nil,"trace wrong session receipt rejected")
    let provider=NexusTurnStatusWire(status:nil,gateway_state:"running",request_id:request.lowercased(),session_id:"s1",terminal:false)
    check(provider.evidence(requestID:request,session:"s1",provider:true)?.accepted == true,"trace provider exact UUID receipt")
    var rows=[ChatMessage(role:"user",text:"one",delivery:local),ChatMessage(role:"user",text:"two",delivery:.init(requestID:second))]
    rows.noteConsumed(request)
    let firstRead=rows[0].delivery?.consumed == true
    let secondRead=rows[1].delivery?.consumed == true
    check(firstRead && !secondRead,"trace exact turn evidence isolated from concurrent turn")
    if let receipt {rows.noteAccepted(receipt)}
    check(rows[0].delivery?.accepted == true && rows[0].delivery?.consumed == true,"trace reordered receipt cannot erase observed evidence")
    let unknown=NexusTurnStatusWire(status:nil,gateway_state:"unknown",request_id:second,session_id:"s1",terminal:false)
    check(unknown.evidence(requestID:second,session:"s1",provider:true)?.accepted == false,"trace unknown gateway remains unconfirmed")
    let legacy=ChatMessage(role:"user",text:"legacy")
    check(legacy.delivery==nil,"trace historical legacy message has no fabricated receipt")
}
