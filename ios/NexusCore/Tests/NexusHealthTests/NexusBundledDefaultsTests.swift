import XCTest
@testable import NexusCore

final class NexusBundledDefaultsTests: XCTestCase {
    func testOnlyHTTPSWithoutEmbeddedCredentials() {
        XCTAssertEqual(NexusBundledDefaults.validatedServer("https://example.test/nexus"), "https://example.test/nexus")
        XCTAssertNil(NexusBundledDefaults.validatedServer("http://example.test/nexus"))
        XCTAssertNil(NexusBundledDefaults.validatedServer("https://user:secret@example.test/nexus"))
        XCTAssertNil(NexusBundledDefaults.validatedServer("https://example.test/nexus?token=secret"))
        XCTAssertNil(NexusBundledDefaults.validatedServer("https://example.test/nexus#fragment"))
        XCTAssertNil(NexusBundledDefaults.validatedServer(nil))
    }
}
