import XCTest
@testable import NexusHermesKit

final class P4ClarifyTests: XCTestCase {
    func testClarifyCancelledParamsEncodeOutcome() throws {
        let params = ClarifyRespondParams(
            sessionID: "s1",
            executionGeneration: 2,
            promptID: "p1",
            answer: nil,
            answers: nil,
            outcome: "cancelled"
        )
        let data = try JSONEncoder().encode(params)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["outcome"] as? String, "cancelled")
        XCTAssertEqual(json["prompt_id"] as? String, "p1")
    }

    func testClarifyCancelResultContainsCancelledOutcome() {
        let item = PendingInteraction(
            id: "i1",
            kind: .clarify,
            sessionID: "s1",
            source: .canonicalPrompt(promptID: "p1", executionGeneration: 2),
            promptID: "p1"
        )
        let result = HermesClient.clarifyResult(item: item, answers: nil, answer: nil, outcome: "cancelled")
        XCTAssertEqual(result["outcome"]?.stringValue, "cancelled")
        XCTAssertEqual(result["answers"]?.objectValue?.isEmpty, true)
    }
}
