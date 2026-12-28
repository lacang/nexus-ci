import XCTest
@testable import NexusCore

final class NexusToolTimelineTests:XCTestCase {
    func testTextAndToolEventsKeepChronologicalOrder() {
        let x=NexusToolTimeline.split("先检查✅接着搜索最后回答",offsets:[4,8],count:2)
        XCTAssertEqual(x.parts,["先检查✅","接着搜索"])
        XCTAssertEqual(x.tail,"最后回答")
        XCTAssertEqual(x.parts.joined()+x.tail,"先检查✅接着搜索最后回答")
    }
    func testInvalidOrMissingOffsetsDoNotDropText() {
        let x=NexusToolTimeline.split("abc",offsets:[8,-1],count:3)
        XCTAssertEqual(x.parts,["abc","",""])
        XCTAssertEqual(x.tail,"")
        XCTAssertEqual(NexusToolTimeline.split("",offsets:[],count:1).parts,[""])
    }
    func testKnownLabelsKeepObservedStates() {
        XCTAssertEqual(NexusToolTimeline.presentation("正在调用 web_search").label,"正在联网搜索")
        XCTAssertEqual(NexusToolTimeline.presentation("工具完成 · github").label,"已完成：查看 GitHub")
        XCTAssertEqual(NexusToolTimeline.presentation("工具失败 · terminal").label,"未完成：执行命令")
        XCTAssertEqual(NexusToolTimeline.presentation("工具状态未确认 · unknown_tool").label,"待核实：unknown_tool")
    }
}
