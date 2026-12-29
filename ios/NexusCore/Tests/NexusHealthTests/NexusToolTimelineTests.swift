import XCTest
@testable import NexusCore

final class NexusToolTimelineTests:XCTestCase {
    func testObservedPhasesAndSessionIsolation() {
        var log=NexusLiveToolLog(session:"one")
        log.record(NexusToolTimeline.phase("read_file","started"),textCount:2,name:"read_file",phase:"started")
        log.record(NexusToolTimeline.phase("read_file","completed"),textCount:2,name:"read_file",phase:"completed")
        XCTAssertEqual(log.records.count,1)
        XCTAssertEqual(log.events.count,2)
        XCTAssertTrue(log.rows(for:"two").isEmpty)
        XCTAssertTrue(log.positions(for:nil).isEmpty)
        XCTAssertEqual(log.positions(for:"one"),[2])
        XCTAssertEqual(NexusToolTimeline.presentation(log.records[0]).icon,"doc.text")
        XCTAssertEqual(NexusToolTimeline.endedTitle(log.events.map{$0.phase}),"已完成")
        XCTAssertNotEqual(NexusToolTimeline.endedTitle(["started"]),"已完成")
        XCTAssertNotEqual(NexusToolTimeline.endedTitle(["started","failed"]),"已完成")
        XCTAssertEqual(NexusToolTimeline.receipt(nil,events:log.events)?.tool_events?.count,2)
    }
    func testChronologicalInterleavingAndReadableChinese() {
        var log=NexusLiveToolLog(session:"one")
        log.record("正在调用 检索工程资料",textCount:1)
        log.record("工具完成 · 检索工程资料",textCount:3)
        XCTAssertEqual(log.records.count,2)
        XCTAssertEqual(NexusToolTimeline.split("abcd",offsets:log.offsets,count:2).parts,["a","bc"])
        XCTAssertEqual(NexusToolTimeline.presentation(log.records[0]).label,"正在检索工程资料")
    }
}


final class NexusSessionBusyRejectionTests:XCTestCase {
    func testOnlyExplicitBusyIsSafeToRestore() {
        let path="api/agents/hermes/sessions/abc/message"
        func body(_ value:String)->Data {Data(value.utf8)}
        XCTAssertTrue(NexusSessionBusyRejection.matches(path:path,status:409,data:body(#"{"status":"busy"}"#)))
        XCTAssertFalse(NexusSessionBusyRejection.matches(path:path,status:409,data:body(#"{"status":"duplicate"}"#)))
        XCTAssertFalse(NexusSessionBusyRejection.matches(path:path,status:409,data:body(#"{"detail":"generic"}"#)))
        XCTAssertFalse(NexusSessionBusyRejection.matches(path:path,status:503,data:body(#"{"status":"busy"}"#)))
        XCTAssertFalse(NexusSessionBusyRejection.matches(path:"api/agents/dsh/sessions/abc/message",status:409,data:body(#"{"status":"busy"}"#)))
        XCTAssertTrue(NexusSessionBusyRejection.matches(path:"api/chat/sessions/abc/messages",status:409,data:body(#"{"detail":"该会话正在生成中"}"#)))
        XCTAssertFalse(NexusSessionBusyRejection.matches(path:"api/chat/sessions/abc/messages",status:409,data:body(#"{"detail":"已确认的供应商、模型或地址发生变化，请重新确认发送"}"#)))
    }
}
