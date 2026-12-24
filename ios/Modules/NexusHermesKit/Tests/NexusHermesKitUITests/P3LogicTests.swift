import XCTest
@testable import NexusHermesKitUI

final class P3LogicTests: XCTestCase {
    private func url(_ string: String) -> URL {
        URL(string: string)!
    }

    func testDeepLinkParseConversationAndNew() {
        XCTAssertEqual(
            HermesDeepLink.parse(url("nexus-hermes://conversation?session_id=s%201")),
            .conversation(sessionID: "s 1")
        )
        XCTAssertEqual(
            HermesDeepLink.parse(url("nexus-hermes://chat?session=abc")),
            .conversation(sessionID: "abc")
        )
        XCTAssertEqual(
            HermesDeepLink.parse(url("nexus-hermes://new?prompt=%E4%BD%A0%E5%A5%BD")),
            .newConversation(prompt: "你好")
        )
        XCTAssertEqual(
            HermesDeepLink.parse(url("nexus-hermes://new")),
            .newConversation(prompt: nil)
        )
    }

    func testDeepLinkParseOtherRoutesAndInvalid() {
        XCTAssertEqual(HermesDeepLink.parse(url("nexus-hermes://notifications")), .notifications)
        XCTAssertEqual(HermesDeepLink.parse(url("nexus-hermes://settings")), .settings)
        XCTAssertNil(HermesDeepLink.parse(url("nexus-hermes://unknown")))
        XCTAssertNil(HermesDeepLink.parse(url("nexus://conversation?session_id=s1")))
        XCTAssertNil(HermesDeepLink.parse(url("https://example.test/conversation")))
    }

    func testDeepLinkRoundTrip() {
        let conversation = HermesDeepLink.conversation(sessionID: "session-1")
        XCTAssertEqual(HermesDeepLink.parse(conversation.url!), conversation)
        let new = HermesDeepLink.newConversation(prompt: "总结一下")
        XCTAssertEqual(HermesDeepLink.parse(new.url!), new)
        XCTAssertEqual(HermesDeepLink.notifications.url.flatMap(HermesDeepLink.parse), .notifications)
        XCTAssertEqual(HermesDeepLink.settings.url.flatMap(HermesDeepLink.parse), .settings)
    }
}

final class P3LiveActivityPolicyTests: XCTestCase {
    func testPhaseMapping() {
        XCTAssertEqual(HermesLiveActivityPhaseMapper.phaseKey(for: .streaming), "status.generation.generating")
        XCTAssertEqual(HermesLiveActivityPhaseMapper.phaseKey(for: .toolRunning), "status.tools.running")
        XCTAssertEqual(HermesLiveActivityPhaseMapper.phaseKey(for: .waitingInput), "status.generation.waitingForInput")
        XCTAssertEqual(HermesLiveActivityPhaseMapper.phaseKey(for: .stopping), "chat.stop.stopping")
        XCTAssertNil(HermesLiveActivityPhaseMapper.phaseKey(for: .idle))
        XCTAssertNil(HermesLiveActivityPhaseMapper.phaseKey(for: .completed))
        XCTAssertNil(HermesLiveActivityPhaseMapper.phaseKey(for: .failed("x")))
    }
}
