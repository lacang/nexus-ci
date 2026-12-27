import Foundation
import XCTest
@testable import NexusCore

final class NexusWorkbenchPresentationTests:XCTestCase {
    private func session(_ raw:String)throws->NexusWorkbenchSession {
        try JSONDecoder().decode(NexusWorkbenchSession.self,from:Data(raw.utf8))
    }
    private func agent(_ id:String)throws->NexusWorkbenchAgent {
        try JSONDecoder().decode(NexusWorkbenchAgent.self,from:Data("""
        {"id":"\(id)","kind":"dsh","name":"DSH","status":"online","status_known":true}
        """.utf8))
    }
    func testRecentDatesAndCrossSourceIdentity()throws {
        let s1=try session(#"{"id":"shared","title":"old","updated_at":"2026-12-27T20:00:00Z"}"#)
        let s2=try session(#"{"id":"shared","title":"new","updated_at":1798405200000}"#)
        let first=NexusWorkbenchRow(agent:try agent("dsh"),session:s1)
        let second=NexusWorkbenchRow(agent:try agent("dsh-mac"),session:s2)
        XCTAssertNotEqual(first.id,second.id)
        XCTAssertEqual(NexusWorkbenchPresentation.recent([first,second]).first?.id,second.id)
        XCTAssertNotNil(NexusWorkbenchDate.label(.string("1798405200000")))
        XCTAssertNil(NexusWorkbenchDate.label(.string("unknown")))
    }
    func testChronologyAndKnownRequestIdentity()throws {
        let rows=try JSONDecoder().decode([NexusWorkbenchMessage].self,from:Data(#"""
        [{"id":"reply","role":"assistant","text":"done","ts":1798405200000,"request_id":"turn-1","duration_ms":78000},
         {"id":"question","role":"user","text":"start","ts":1798405190000}]
        """#.utf8))
        XCTAssertEqual(NexusWorkbenchPresentation.chronological(rows).compactMap(\.identity),["question","reply"])
        XCTAssertEqual(rows.first?.request_id,"turn-1")
        XCTAssertEqual(NexusWorkbenchPresentation.timeLabel(rows.first?.duration_ms),"用时 1 分 18 秒")
        XCTAssertNil(NexusWorkbenchPresentation.timeLabel(nil))
        let unknown=try JSONDecoder().decode([NexusWorkbenchMessage].self,from:Data(#"[{"id":"z"},{"id":"a"}]"#.utf8))
        XCTAssertEqual(NexusWorkbenchPresentation.chronological(unknown).compactMap(\.identity),["z","a"])
    }
    func testOfficialLocalePreferenceAndScope() {
        let script=HermesOfficialLocale.initializationScript(home:URL(string:"https://example.org:8443/")!)
        XCTAssertTrue(script?.contains("location.origin") == true)
        XCTAssertTrue(script?.contains("hermes-locale") == true)
        XCTAssertNil(HermesOfficialLocale.setScript("unsupported"))
        XCTAssertNotNil(HermesOfficialLocale.setScript("zh"))
        XCTAssertNil(HermesOfficialLocale.initializationScript(home:URL(string:"http://example.org")!))
    }
}
