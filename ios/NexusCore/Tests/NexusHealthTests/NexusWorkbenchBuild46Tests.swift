import Foundation
import XCTest
@testable import NexusCore

final class NexusWorkbenchBuild46Tests: XCTestCase {
    private let aid=String(repeating:"a",count:32)
    private let fixtureDigest=String(repeating:"b",count:64)
    private func picture(_ agent:String="hermes",_ session:String="s-1",_ id:String?=nil,_ size:Int=120)->[String:Any] {
        ["id":id ?? aid,"name":"图片.jpg","kind":"image","media_type":"image/jpeg","agent":agent,"session_id":session,
         "size":size,"sha256":fixtureDigest,"download_url":"https://untrusted.invalid/other","server_path":"/private/path"]
    }
    private func decode<T:Decodable>(_ type:T.Type,_ dictionary:[String:Any])throws->T {
        try JSONDecoder().decode(type,from:JSONSerialization.data(withJSONObject:dictionary))
    }
    func testDateDisplayHasOnlyNumericsAndKeepsUserText()throws {
        let d=try XCTUnwrap(ISO8601DateFormatter().date(from:"2026-12-28T10:19:05Z"))
        let china=try XCTUnwrap(TimeZone(secondsFromGMT:8*3600))
        XCTAssertEqual(NexusWorkbenchDate.format(d,timeZone:china),"12-28 18:19")
        XCTAssertEqual(NexusWorkbenchDate.format(d,timeOnly:true,timeZone:china),"18:19")
        XCTAssertEqual(NexusWorkbenchDate.displayTitle("回报 · Dec 28 17:50"),"回报 · 12-28 17:50")
        XCTAssertEqual(NexusWorkbenchDate.displayTitle("回报 · Dec 8 at 07:16"),"回报 · 12-08 07:16")
        XCTAssertEqual(NexusWorkbenchDate.displayTitle("Dec 28 at 18:19 meeting"),"Dec 28 at 18:19 meeting")
        XCTAssertEqual(NexusWorkbenchDate.displayTitle("@image:/opt/data/cache/documents/native-inputs/abc"),"图片会话")
    }
    func testOldImageMarkerNeverBecomesFetchableURL()throws {
        let marker="@image:/opt/data/cache/documents/native-inputs/"+String(repeating:"1",count:64)+"/img_"+String(repeating:"2",count:12)+".jpg"
        let old=try decode(NexusWorkbenchMessage.self,["role":"user","text":marker])
        XCTAssertNil(old.visibleBody)
        XCTAssertTrue(old.imageUnavailable)
        XCTAssertTrue(old.pictures.isEmpty)
        XCTAssertEqual(old.body,marker)
        let caption=try decode(NexusWorkbenchMessage.self,["role":"user","text":marker+"\n用户说明"])
        XCTAssertEqual(caption.visibleBody,"用户说明")
        XCTAssertTrue(caption.imageUnavailable)
        let quoted=try decode(NexusWorkbenchMessage.self,["role":"user","text":"quoted: "+marker])
        XCTAssertEqual(quoted.visibleBody,"quoted: "+marker)
        XCTAssertFalse(quoted.imageUnavailable)
    }
    func testImageOnlyHistoryDecodedWithBoundPathAndNoCaption()throws {
        let row=try decode(NexusWorkbenchMessage.self,["id":"u","role":"user","text":"请查看图片","attachments":[picture()]])
        XCTAssertNil(row.visibleBody)
        XCTAssertFalse(row.imageUnavailable)
        let item=try XCTUnwrap(row.pictures.first)
        XCTAssertEqual(NexusWorkbenchPicturePolicy.path(item,agent:"hermes",session:"s-1"),
                       "api/agents/hermes/sessions/s-1/attachments/"+aid+"/download?inline=1")
        XCTAssertNil(NexusWorkbenchPicturePolicy.path(item,agent:"dsh",session:"s-1"))
        XCTAssertNil(NexusWorkbenchPicturePolicy.path(item,agent:"hermes",session:"other"))
        XCTAssertNil(NexusWorkbenchPicturePolicy.path(item,agent:"hermes",session:"../other"))
        let oversized=try decode(AttachmentItem.self,picture("hermes","s-1",nil,8_388_609))
        XCTAssertNil(NexusWorkbenchPicturePolicy.path(oversized,agent:"hermes",session:"s-1"))
        let traversal=try decode(AttachmentItem.self,picture("hermes","s-1","../../unsafe"))
        XCTAssertNil(NexusWorkbenchPicturePolicy.path(traversal,agent:"hermes",session:"s-1"))
    }
    func testMissingAttachmentReceiptShowsUnavailableAndKeepsCaption()throws {
        let row=try decode(NexusWorkbenchMessage.self,["role":"user","text":"问题描述","unavailable_image":true])
        XCTAssertEqual(row.visibleBody,"问题描述")
        XCTAssertTrue(row.imageUnavailable)
        let empty=try decode(NexusWorkbenchMessage.self,["role":"user","text":"","attachments":[picture()]])
        XCTAssertEqual(empty.pictures.count,1)
        XCTAssertNil(empty.visibleBody)
        XCTAssertFalse(empty.imageUnavailable)
    }
}
