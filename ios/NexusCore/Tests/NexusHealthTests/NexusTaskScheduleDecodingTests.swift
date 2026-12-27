import XCTest
@testable import NexusCore

final class NexusTaskScheduleDecodingTests: XCTestCase {
    func testLegacyMixedScheduleRowsAndMalformedDate() throws {
        let raw=Data(#"""
        {"scheduled":[{"id":"a","agent":"hermes","started_at":"2026-12-28T00:00:00Z","next_run_at":"1798416000000","schedule_scope":"personal"},
          {"id":"b","agent":"dsh","started_at":"invalid","updated_at":1798416000,"schedule_scope":"operations"},
          {"id":33},{"id":"c","started_at":null}],
         "tasks":[{"id":"d","started_at":1798416000000}],
         "fetched_at":"1798416000000"}
        """#.utf8)
        let response=try JSONDecoder().decode(TasksV2Response.self,from:raw)
        XCTAssertEqual(response.scheduled?.map(\.id),["a","b","c"])
        XCTAssertEqual(response.scheduled?.first?.next_run_at,1798416000000)
        XCTAssertNotNil(response.scheduled?.first?.started_at)
        XCTAssertNil(response.scheduled?[1].started_at)
        XCTAssertEqual(response.scheduled?[1].updated_at,1798416000000)
        XCTAssertEqual(response.scheduled?[1].timestamp_warnings,["started_at"])
        XCTAssertNotNil(response.errors?["decode_scheduled"])
        XCTAssertEqual(response.tasks?.first?.started_at,1798416000000)
    }

    func testUnknownDateFieldNotFakeZeroOrEpoch() throws {
        let input=Data(#"{"id":"a","started_at":true,"updated_at":null,"finished_at":"999999999999999999999"}"#.utf8)
        let task=try JSONDecoder().decode(TaskV2.self,from:input)
        XCTAssertNil(task.started_at);XCTAssertNil(task.finished_at);XCTAssertNil(task.updated_at)
        XCTAssertEqual(Set(task.timestamp_warnings ?? []),Set(["started_at","finished_at"]))
    }
}
