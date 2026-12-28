import Foundation
import XCTest
@testable import NexusCore

final class NexusDotPixel47Tests: XCTestCase {
    func testMeasuredGeometryAndContrast() {
        let g=NexusChatGeometry(width:393)
        XCTAssertEqual(g.contentInset,393*39/707,accuracy:0.01)
        XCTAssertEqual(g.composerInset(keyboard:false),393*38/707,accuracy:0.01)
        XCTAssertGreaterThanOrEqual(g.controlDiameter,44)
        XCTAssertLessThan(g.bubbleMaximum(assistant:false),g.bubbleMaximum(assistant:true))
        XCTAssertTrue(NexusDotSurface.usesReferencePink(pigment:0xFD1AAF,increasedContrast:false))
        XCTAssertFalse(NexusDotSurface.usesReferencePink(pigment:0xFD1AAF,increasedContrast:true))
        XCTAssertFalse(NexusDotSurface.usesReferencePink(pigment:0x1678BF,increasedContrast:false))
    }
    func testFailureMarkerExactAndRetryCorrelated() {
        let marker=NexusDotFailureNotice.upstream
        XCTAssertTrue(NexusDotFailureNotice.matches(marker))
        XCTAssertFalse(NexusDotFailureNotice.matches("引用："+marker))
        let id="R1"
        let user=ChatMessage(role:"user",text:"原请求",delivery:.init(requestID:id))
        let failure=ChatMessage(role:"assistant",text:marker,delivery:.init(requestID:id,initiated:false))
        XCTAssertEqual(NexusDotFailureNotice.retryDraft(messages:[user,failure],index:1),"原请求")
        let other=ChatMessage(role:"assistant",text:marker,delivery:.init(requestID:"R2"))
        XCTAssertNil(NexusDotFailureNotice.retryDraft(messages:[user,other],index:1))
        var photo=user
        photo.localImages=[Data([1])]
        XCTAssertNil(NexusDotFailureNotice.retryDraft(messages:[photo,failure],index:1))
    }
}
