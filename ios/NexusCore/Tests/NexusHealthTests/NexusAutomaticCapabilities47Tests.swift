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
    func testRecipientURLs() {
        XCTAssertTrue(NexusAutomaticCapabilities.isSecureDestination("https://example.invalid/v1"))
        XCTAssertTrue(NexusAutomaticCapabilities.isSecureDestination("http://127.0.0.1:8080/v1"))
        for address in ["http://example.invalid/v1","https://user:pass@example.invalid","https://example.invalid?v=1","https://example.invalid#x","ftp://example.invalid"] {
            XCTAssertFalse(NexusAutomaticCapabilities.isSecureDestination(address))
        }
    }
}
