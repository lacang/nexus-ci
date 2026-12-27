import Foundation
import XCTest
@testable import NexusCore
final class NexusWorkbenchTests:XCTestCase {
    private func decode<T:Decodable>(_ type:T.Type,_ source:String)throws->T {try JSONDecoder().decode(type,from:Data(source.utf8))}
    func testUnknownStatusAndCapabilities()throws {
        let r=try decode(NexusWorkbenchAgentsResponse.self,#"{"agents":[{"id":"super-agent","kind":"connector","name":"Super Agent","status":"online","status_known":false,"capabilities":{"continue_session":false}}]}"#)
        XCTAssertEqual(r.agents[0].statusLabel,"状态未知")
        XCTAssertFalse(r.agents[0].permits("continue_session"))
        XCTAssertFalse(r.agents[0].permits("full_access"))
    }
    func testSafePath()throws {
        XCTAssertEqual(try NexusWorkbenchContract.path(agent:"dsh-mac",session:"会话 1"),"api/workbench/v1/agents/dsh-mac/sessions/%E4%BC%9A%E8%AF%9D%201")
        for x in [".","..","a/b","a\\b","%2F"] {XCTAssertThrowsError(try NexusWorkbenchContract.path(agent:x))}
    }
    func testApprovalScopeAndExpiryAreNotInvented()throws {
        let r=try decode(NexusWorkbenchApprovalsResponse.self,#"{"requests":[{"id":"a","kind":"tool","status":"pending","scope":null,"expires_at":null},{"id":"b","status":"approved","scope":"one file"},{"id":"c","status":"pending","scope":"one command","allowed_decisions":["reject"]}],"complete":false}"#)
        XCTAssertFalse(NexusWorkbenchContract.approvalHasExplicitScope(r.requests[0]))
        XCTAssertFalse(r.requests[1].permits("approve"))
        XCTAssertTrue(NexusWorkbenchContract.approvalHasExplicitScope(r.requests[2]))
        XCTAssertFalse(r.requests[2].permits("approve"));XCTAssertTrue(r.requests[2].permits("reject"))
    }
    func testHistoryTextAndAttachment()throws {
        let r=try decode(NexusWorkbenchMessagesResponse.self,#"{"messages":[{"id":12,"role":"user","text":"你好"},{"role":"assistant","content":[{"type":"text","text":"实际历史"},{"type":"image","url":"https://x"}]},{"role":"tool","content":{"secret":"not shown"}}],"complete":false}"#)
        XCTAssertEqual(r.messages[0].body,"你好");XCTAssertEqual(r.messages[1].body,"实际历史");XCTAssertNil(r.messages[2].body)
        XCTAssertEqual(r.complete,false)
    }
    func testMacReceiptAndUncertainStatus()throws {
        let r=try decode(NexusWorkbenchReceipt.self,#"{"accepted":true,"task_id":"mac-task","session_id":"s"}"#)
        XCTAssertEqual(r.task_id,"mac-task");XCTAssertEqual(r.accepted,true)
        let state=try decode(NexusWorkbenchState.self,#"{"session":{"id":"s","status":"running","status_known":false},"events":[{"seq":1,"type":"task.tool","data":{"name":"Read"}}],"complete":false}"#)
        XCTAssertEqual(state.session?.statusLabel,"状态未知")
        XCTAssertEqual(state.events.first?.preview,"Read")
    }
}
