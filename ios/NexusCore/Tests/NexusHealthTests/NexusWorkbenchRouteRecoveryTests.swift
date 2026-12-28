import Foundation
import XCTest
@testable import NexusCore

final class NexusWorkbenchRouteRecoveryTests:XCTestCase {
    func testProofDistinguishesSessionOwnerEpochAndTask() {
        let epoch=UUID(),id="r1"
        let created=NexusWorkbenchRouteProof(owner:"ownerA",agent:"dsh",session:"new",epoch:epoch,taskID:nil,requestID:nil)
        XCTAssertNotEqual(created,.init(owner:"ownerA",agent:"dsh",session:"existing",epoch:epoch,taskID:nil,requestID:nil))
        XCTAssertNotEqual(created,.init(owner:"ownerB",agent:"dsh",session:"new",epoch:epoch,taskID:nil,requestID:nil))
        XCTAssertNotEqual(created,.init(owner:"ownerA",agent:"dsh",session:"new",epoch:UUID(),taskID:nil,requestID:nil))
        XCTAssertNotEqual(created,.init(owner:"ownerA",agent:"dsh",session:"new",epoch:epoch,taskID:nil,requestID:id))
        XCTAssertNotEqual(created,.init(owner:"ownerA",agent:"dsh",session:"new",epoch:epoch,taskID:"different-run",requestID:nil))
    }
    func testExactReceiptOnlyAndHoldPreservesOriginal() throws {
        let decoder=JSONDecoder()
        func receipt(_ status:String,_ sid:String,_ rid:String)throws->NexusWorkbenchTurnReceipt {
            try decoder.decode(NexusWorkbenchTurnReceipt.self,from:JSONSerialization.data(withJSONObject:["status":status,"session_id":sid,"request_id":rid]))
        }
        XCTAssertTrue(try receipt("accepted","s","REQ").accepted(session:"s",request:"req"))
        XCTAssertFalse(try receipt("accepted","other","REQ").accepted(session:"s",request:"req"))
        XCTAssertFalse(try receipt("accepted","s","other").accepted(session:"s",request:"req"))
        XCTAssertFalse(try receipt("unknown","s","REQ").accepted(session:"s",request:"req"))
        XCTAssertFalse(try receipt("error","s","REQ").accepted(session:"s",request:"req"))
        let photo=NexusWorkbenchPhoto(data:Data([1,2]))
        let hold=NexusWorkbenchSubmissionHold(request:"req",text:"原请求",photoIDs:[photo.id])
        XCTAssertTrue(hold.matches(" 原请求 ",[photo]))
        XCTAssertFalse(hold.matches("原请求",[]))
        XCTAssertFalse(hold.matches("新请求",[photo]))
    }
    @MainActor func testDraftScopeAndClearingCannotBeResurrected() {
        let store=NexusNativeWorkbenchDraftStore(),owner="server-cookie-A"
        store.bind(owner)
        let a=NexusNativeWorkbenchDraftStore.sessionKey("dsh","same")
        let b=NexusNativeWorkbenchDraftStore.sessionKey("hermes","same")
        let new=NexusNativeWorkbenchDraftStore.newKey("dsh")
        let hold=NexusWorkbenchSubmissionHold(request:"req",text:"草稿",photoIDs:[])
        store.save(owner:owner,key:a,value:.init(text:"草稿",held:hold,requestID:"req",taskID:"task",remoteRunAccepted:true))
        store.save(owner:owner,key:new,value:.init(text:"新稿"))
        XCTAssertEqual(store.read(owner:owner,key:a)?.held?.request,"req")
        XCTAssertEqual(store.read(owner:owner,key:a)?.taskID,"task")
        XCTAssertEqual(store.read(owner:owner,key:new)?.text,"新稿")
        XCTAssertNil(store.read(owner:owner,key:b))
        XCTAssertNil(store.read(owner:"server-cookie-B",key:a))
        store.clear()
        store.save(owner:owner,key:a,value:.init(text:"旧页面迟到"))
        store.bind("server-cookie-B")
        XCTAssertNil(store.read(owner:owner,key:a))
        XCTAssertNil(store.read(owner:"server-cookie-B",key:a))
    }
    @MainActor func testCreationTicketCannotBeReplacedOrClearedByAnotherRun() {
        let store=NexusNativeWorkbenchDraftStore(),a=UUID(),b=UUID()
        store.bind("owner")
        XCTAssertTrue(store.beginCreation(owner:"owner",agent:"dsh",ticket:a))
        XCTAssertFalse(store.beginCreation(owner:"owner",agent:"hermes",ticket:b))
        store.endCreation(owner:"owner",ticket:b,confirmed:true)
        XCTAssertEqual(store.creationState(owner:"owner")?.ticket,a)
        store.endCreation(owner:"owner",ticket:a,confirmed:false)
        XCTAssertEqual(store.creationState(owner:"owner")?.inFlight,false)
        XCTAssertFalse(store.beginCreation(owner:"owner",agent:"dsh",ticket:b))
        store.endCreation(owner:"owner",ticket:a,confirmed:true)
        XCTAssertNil(store.creationState(owner:"owner"))
        XCTAssertTrue(store.beginCreation(owner:"owner",agent:"dsh",ticket:b))
        store.bind("other")
        XCTAssertNil(store.creationState(owner:"other"))
    }
}
