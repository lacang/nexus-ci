import Foundation
import XCTest
@testable import NexusCore

final class NexusWorkbenchUsabilityAuditTests:XCTestCase {
    private func decode<T:Decodable>(_ type:T.Type,_ value:[String:Any])throws->T {
        try JSONDecoder().decode(type,from:JSONSerialization.data(withJSONObject:value))
    }
    func testHistoryLoadingAndPartialAreDistinct() {
        XCTAssertTrue(NexusWorkbenchReadPhase.idle.awaitingFirstResult)
        XCTAssertTrue(NexusWorkbenchReadPhase.loading.awaitingFirstResult)
        XCTAssertFalse(NexusWorkbenchReadPhase.ready.awaitingFirstResult)
        XCTAssertFalse(NexusWorkbenchReadPhase.partial.awaitingFirstResult)
        XCTAssertFalse(NexusWorkbenchReadPhase.failed.awaitingFirstResult)
        XCTAssertFalse(NexusWorkbenchReadPhase.unavailable.awaitingFirstResult)
        XCTAssertEqual(NexusWorkbenchPresentation.inventoryLimit,100)
    }
    func testProjectGroupsUseMostRecentSourceDate()throws {
        let agent=try decode(NexusWorkbenchAgent.self,["id":"dsh","kind":"server","name":"云端 DSH"])
        let old=try decode(NexusWorkbenchSession.self,["id":"s1","project_id":"a","project_title":"早","updated_at":"2026-12-27T10:00:00Z"])
        let fresh=try decode(NexusWorkbenchSession.self,["id":"s2","project_id":"b","project_title":"新","updated_at":"2026-12-28T10:00:00Z"])
        let noDate=try decode(NexusWorkbenchSession.self,["id":"s3","project_id":"z","project_title":"无时间"])
        XCTAssertEqual(NexusWorkbenchPresentation.projectOrder(["a":[.init(agent:agent,session:old)],"b":[.init(agent:agent,session:fresh)],"z":[.init(agent:agent,session:noDate)]]),["b","a","z"])
    }
    func testAssistantInternalImagePathAndCaption()throws {
        let marker="@image:/opt/data/cache/documents/native-inputs/"+String(repeating:"a",count:64)+"/img_"+String(repeating:"b",count:12)+".jpg"
        let image=try decode(NexusWorkbenchMessage.self,["role":"assistant","text":marker])
        XCTAssertNil(image.visibleBody)
        XCTAssertTrue(image.imageUnavailable)
        let caption=try decode(NexusWorkbenchMessage.self,["role":"assistant","text":marker+"\n参考图"])
        XCTAssertEqual(caption.visibleBody,"参考图")
        let code=try decode(NexusWorkbenchMessage.self,["role":"assistant","text":"```\n"+marker+"\n```"])
        XCTAssertNotNil(code.visibleBody)
        XCTAssertFalse(code.imageUnavailable)
    }
    func testTraceNeverLabelsUnconfirmedOrFailedCallsCompleted() {
        func operation(_ id:String,_ kind:String,_ status:String)->NexusTraceOperation {
            .init(id:id,name:"工具",kind:kind,status:status,started_at:nil,finished_at:nil,request_id:nil,duration_ms:nil,raw_available:nil,arguments:nil,command:nil,output:nil,exit_code:nil)
        }
        let partial=NexusTracePresentation.summary([operation("a","search","started"),operation("b","command","failed"),operation("c","list","result_received")])
        XCTAssertTrue(partial.contains("1 次结果未确认"))
        XCTAssertTrue(partial.contains("1 次失败"))
        XCTAssertFalse(partial.contains("已执行"))
        XCTAssertEqual(NexusTracePresentation.summary([operation("a","search","result_received")]),"已执行 1 次搜索")
    }
}
