import XCTest
import NexusHermesKit
@testable import NexusHermesKitUI

final class P1LogicTests: XCTestCase {
    func testServerURLNormalization() {
        XCTAssertEqual(HermesServerURL.normalize("https://example.test/hermes-app/"), "https://example.test/hermes-app")
        XCTAssertEqual(HermesServerURL.normalize("  http://localhost:8080  "), "http://localhost:8080")
        XCTAssertNil(HermesServerURL.normalize("ftp://example.test"))
        XCTAssertNil(HermesServerURL.normalize("not a url"))
    }

    func testConfigRedactionMasksSensitiveKeysRecursively() throws {
        let value = JSONValue.object([
            "model": .string("test-model"),
            "api_key": .string("synthetic-secret"),
            "nested": .object([
                "provider_token": .string("synthetic-token"),
                "safe": .string("visible"),
            ]),
        ])
        let text = HermesConfigRedactor.redactedText(value)
        XCTAssertFalse(text.contains("synthetic-secret"))
        XCTAssertFalse(text.contains("synthetic-token"))
        XCTAssertTrue(text.contains("test-model"))
        XCTAssertTrue(text.contains("visible"))
    }

    func testAutomationValidation() {
        let valid = HermesAutomationDraft(name: "Daily", schedule: "0 9 * * *", prompt: "Summarize", deliver: "local")
        XCTAssertTrue(HermesAutomationValidator.validate(valid).isEmpty)
        let invalid = HermesAutomationDraft(name: "", schedule: "bad schedule", prompt: "", deliver: "")
        XCTAssertEqual(HermesAutomationValidator.validate(invalid).count, 4)
        XCTAssertNotNil(HermesAutomationValidator.scheduleError("0 9 * *"))
        XCTAssertNil(HermesAutomationValidator.scheduleError("@daily"))
        XCTAssertNotNil(HermesAutomationValidator.nameError(String(repeating: "a", count: 121)))
    }

    func testServerStorePersistence() throws {
        let suite = "NexusHermesKitUITests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = HermesServerStore(defaults: defaults)
        let profile = HermesServerProfile(id: "p1", name: "Test", serverURL: "https://example.test")
        store.save([profile])
        store.setActiveID("p1")
        XCTAssertEqual(store.load(), [profile])
        XCTAssertEqual(store.activeID(), "p1")
        store.setActiveID(nil)
        XCTAssertNil(store.activeID())
    }
}
