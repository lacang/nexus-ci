import Foundation
import XCTest
@testable import NexusCore

final class NexusProjectPresentationTests:XCTestCase {
    func testProjectNumericDateNeverUsesEnglishMonth(){
        XCTAssertEqual(NexusProjectDisplayDate.numeric("2026-12-24"),"2026-12-24")
        XCTAssertEqual(NexusProjectDisplayDate.numeric("2026-12-28 18:34"),"2026-12-28 18:34")
        let formatted=NexusProjectDisplayDate.numeric("2026-12-28T10:34:00.000Z")
        XCTAssertNotNil(formatted)
        XCTAssertNotNil(formatted?.range(of:#"^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$"#,options:.regularExpression))
        XCTAssertNil(NexusProjectDisplayDate.numeric("Dec 28 at 18:34"))
    }
    func testEpochScaleAndUnknownAreNotFabricated(){
        XCTAssertEqual(NexusProjectDisplayDate.numeric(1798454040),NexusProjectDisplayDate.numeric(1798454040000))
        XCTAssertNil(NexusProjectDisplayDate.numeric(0.0))
        XCTAssertNil(NexusProjectDisplayDate.numeric(Double.infinity))
        XCTAssertNil(NexusProjectDisplayDate.numeric("not a time"))
    }
}
