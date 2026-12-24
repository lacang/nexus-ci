import XCTest
import NexusHermesKit
@testable import NexusHermesKitUI

/// 回归：UI 新建会话不得传固定/重复 title。
/// 实测 Hermes 1.1.0：`session.create` 相同 title 会复用已有 session 并返回历史，
/// 因此 UI 新建会话必须省略 title（nil），靠每次新生成的 request_id 保证唯一。
final class NewSessionPolicyTests: XCTestCase {
    private func encodedObject(_ params: SessionCreateParams) throws -> [String: Any] {
        let data = try JSONEncoder().encode(params)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testUINewSessionOmitsTitleToAvoidServerSideReuse() throws {
        XCTAssertNil(HermesSessionCreationPolicy.newSessionTitle)
        let params = HermesSessionCreationPolicy.newSessionParams(requestID: "req-1")
        XCTAssertNil(params.title)
        let object = try encodedObject(params)
        XCTAssertNil(object["title"], "session.create 不应带 title：相同 title 会被后端复用为旧会话")
        XCTAssertEqual(object["source"] as? String, "gui")
        XCTAssertEqual(object["request_id"] as? String, "req-1")
    }

    func testEachNewSessionUsesItsOwnRequestIDAndStillNoTitle() throws {
        let first = try encodedObject(HermesSessionCreationPolicy.newSessionParams(requestID: "req-a"))
        let second = try encodedObject(HermesSessionCreationPolicy.newSessionParams(requestID: "req-b"))
        XCTAssertEqual(first["request_id"] as? String, "req-a")
        XCTAssertEqual(second["request_id"] as? String, "req-b")
        XCTAssertNotEqual(first["request_id"] as? String, second["request_id"] as? String)
        XCTAssertNil(first["title"])
        XCTAssertNil(second["title"])
        // requestID 省略时由 HermesClient.createSession 自动生成唯一 request_id（不发送固定 title）。
        let auto = HermesSessionCreationPolicy.newSessionParams()
        XCTAssertNil(auto.requestID)
        XCTAssertNil(auto.title)
    }
}
