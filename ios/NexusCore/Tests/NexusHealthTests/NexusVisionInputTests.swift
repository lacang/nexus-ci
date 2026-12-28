import Foundation
import XCTest
@testable import NexusCore
final class NexusVisionInputTests:XCTestCase {
    func testStableSlotsRetainRepeatedImageOrder() {
        let jpeg=Data([0xff,0xd8,0xff,1,2,3])
        XCTAssertEqual(NexusVisionInput.mime(jpeg),"image/jpeg")
        XCTAssertEqual(NexusVisionInput.slot(jpeg,index:0),NexusVisionInput.slot(jpeg,index:0))
        XCTAssertNotEqual(NexusVisionInput.slot(jpeg,index:0),NexusVisionInput.slot(jpeg,index:1))
        XCTAssertEqual(Set((0..<100).map{NexusVisionInput.slot(jpeg,index:$0)}).count,100)
        XCTAssertNil(NexusVisionInput.mime(Data("file:///secret".utf8)))
    }
    func testLegacyFallbackNeverSilentlyDropsAttachments()throws {
        let png=Data([0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a])
        let legacy=try NexusVisionInput.legacy([png,png])
        let rows=try XCTUnwrap(legacy.fields["images"] as? [[String:String]])
        XCTAssertEqual(rows.count,2)
        XCTAssertEqual(rows[1]["mediaType"],"image/png")
        XCTAssertEqual(rows[1]["name"],"image-2.png")
        let provider=try NexusVisionInput.legacy([png],provider:true)
        XCTAssertEqual((provider.fields["images"] as? [[String:String]])?.first?["media_type"],"image/png")
        XCTAssertThrowsError(try NexusVisionInput.legacy(Array(repeating:png,count:100)))
        XCTAssertThrowsError(try NexusVisionInput.legacy([Data("not-image".utf8)]))
    }
}
