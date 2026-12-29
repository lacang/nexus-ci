import XCTest
@testable import NexusCore

final class NexusAutomaticCapabilities47Tests: XCTestCase {
    func testAdvertisingExactProtocolVersion() throws {
        let decode=JSONDecoder()
        let yes=try decode.decode(NexusAutomaticCapabilities.Advertisement.self,from:Data(#"{"automatic_scope_version":3}"#.utf8))
        let legacy=try decode.decode(NexusAutomaticCapabilities.Advertisement.self,from:Data(#"{"items":[]}"#.utf8))
        let future=try decode.decode(NexusAutomaticCapabilities.Advertisement.self,from:Data(#"{"automatic_scope_version":4}"#.utf8))
        XCTAssertTrue(yes.supported)
        XCTAssertFalse(legacy.supported)
        XCTAssertFalse(future.supported)
    }
    func testAutomaticDefaultAndOptOut() {
        let name="NexusAutomaticCapabilities47-"+UUID().uuidString
        let defaults=UserDefaults(suiteName:name)!
        defer{defaults.removePersistentDomain(forName:name)}
        XCTAssertTrue(NexusAutomaticCapabilities.enabled(in:defaults))
        defaults.set(false,forKey:NexusAutomaticCapabilities.settingKey)
        XCTAssertFalse(NexusAutomaticCapabilities.enabled(in:defaults))
    }
    func testCapabilitySelfTestAndExpandedHistoryAdvertisement() throws {
        XCTAssertTrue(NexusAutomaticCapabilities.requiresPersonalMemory("进行自我测试，尤其是工具和记忆，技能"))
        XCTAssertFalse(NexusAutomaticCapabilities.requiresPersonalMemory("帮我写一个工具自检脚本"))
        let newer=try JSONDecoder().decode(NexusAutomaticCapabilities.Advertisement.self,from:Data(#"{"automatic_scope_version":3,"history_capacity":512,"history_byte_limit":4194304}"#.utf8))
        XCTAssertEqual(newer.history_capacity,512)
        let older=try JSONDecoder().decode(NexusAutomaticCapabilities.Advertisement.self,from:Data(#"{"automatic_scope_version":3}"#.utf8))
        XCTAssertNil(older.history_capacity)
    }
    func testAutomaticQuickContextPreservesPrivacyFloorAndOldExplicitLimit() {
        struct Row {let id=UUID();let text:String}
        let rows=(0..<80).map{Row(text:"消息 \($0)")}
        let auto=NexusQuickRecipient.projected(rows,floor:rows[10].id,turns:0,id:{$0.id},text:{$0.text})
        XCTAssertEqual(auto.count,70)
        XCTAssertEqual(auto.first?.id,rows[10].id)
        XCTAssertEqual(NexusQuickRecipient.projected(rows,floor:nil,turns:5,id:{$0.id},text:{$0.text}).count,10)
        XCTAssertTrue(NexusQuickRecipient.projected(rows,floor:UUID(),turns:0,id:{$0.id},text:{$0.text}).isEmpty)
        let large=(0..<30).map{_ in Row(text:String(repeating:"共",count:200_000))}
        let bounded=NexusQuickRecipient.projected(large,floor:nil,turns:0,id:{$0.id},text:{$0.text})
        XCTAssertLessThan(bounded.count,large.count)
        XCTAssertLessThanOrEqual(bounded.reduce(0){$0+NexusQuickRecipient.historyText($1.text).utf8.count},NexusQuickRecipient.historyBytes)
    }
    func testRecipientURLs() {
        XCTAssertTrue(NexusAutomaticCapabilities.isSecureDestination("https://example.invalid/v1"))
        XCTAssertTrue(NexusAutomaticCapabilities.isSecureDestination("http://127.0.0.1:8080/v1"))
        for address in ["http://example.invalid/v1","https://user:pass@example.invalid","https://example.invalid?v=1","https://example.invalid#x","ftp://example.invalid"] {
            XCTAssertFalse(NexusAutomaticCapabilities.isSecureDestination(address))
        }
    }
}
