import XCTest
import NexusHermesKit
@testable import NexusHermesKitUI

final class P2LogicTests: XCTestCase {
    func testAttachmentKindAndLimits() {
        XCTAssertEqual(HermesAttachmentPolicy.kind(filename: "photo.jpg", mimeType: "image/jpeg"), .image)
        XCTAssertEqual(HermesAttachmentPolicy.kind(filename: "clip.m4a", mimeType: "application/octet-stream"), .media)
        XCTAssertEqual(HermesAttachmentPolicy.kind(filename: "notes.pdf", mimeType: "application/pdf"), .file)
        XCTAssertNil(HermesAttachmentPolicy.validationErrorKey(filename: "photo.jpg", mimeType: "image/jpeg", byteCount: 25 * 1024 * 1024))
        XCTAssertEqual(HermesAttachmentPolicy.validationErrorKey(filename: "photo.jpg", mimeType: "image/jpeg", byteCount: 25 * 1024 * 1024 + 1), "attachments.imageLimit")
        XCTAssertEqual(HermesAttachmentPolicy.validationErrorKey(filename: "notes.pdf", mimeType: "application/pdf", byteCount: 16 * 1024 * 1024 + 1), "attachments.limit")
        XCTAssertEqual(HermesAttachmentPolicy.validationErrorKey(filename: "clip.mp4", mimeType: "video/mp4", byteCount: 64 * 1024 * 1024 + 1), "attachments.limit")
        XCTAssertEqual(HermesAttachmentPolicy.validationErrorKey(filename: "empty.txt", mimeType: "text/plain", byteCount: 0), "attachments.emptyFile")
    }

    func testVoiceStateMachine() {
        XCTAssertTrue(HermesVoiceStateMachine.canStartRecording(.idle))
        XCTAssertFalse(HermesVoiceStateMachine.canStartRecording(.recording))
        XCTAssertEqual(HermesVoiceStateMachine.afterStartRecording(.idle), .recording)
        XCTAssertEqual(HermesVoiceStateMachine.afterStopRecording(.recording), .transcribing)
        XCTAssertEqual(HermesVoiceStateMachine.afterTranscription(.transcribing, success: true), .idle)
        guard case .failed = HermesVoiceStateMachine.afterTranscription(.transcribing, success: false, error: "x") else {
            return XCTFail("expected failed")
        }
        XCTAssertTrue(HermesVoiceStateMachine.canStartRecording(.failed("x")))
        XCTAssertEqual(HermesVoiceStateMachine.afterSpeak(.idle, started: true), .speaking)
        XCTAssertEqual(HermesVoiceStateMachine.afterStopSpeaking(.speaking), .idle)
    }

    func testNotificationRouterShowAndClear() {
        let show = GatewayEvent(
            type: "notification.show",
            sessionID: "s1",
            seq: 1,
            payload: .object(["key": .string("k1"), "text": .string("Synthetic notice")])
        )
        let draft = HermesNotificationRouter.showDraft(for: show)
        XCTAssertEqual(draft?.key, "k1")
        XCTAssertEqual(draft?.kind, .gateway)
        XCTAssertEqual(draft?.body, "Synthetic notice")

        let background = GatewayEvent(
            type: "background.complete",
            sessionID: "s1",
            seq: 2,
            payload: .object(["task_id": .string("task-1"), "text": .string("Done")])
        )
        XCTAssertEqual(HermesNotificationRouter.showDraft(for: background)?.kind, .background)
        XCTAssertEqual(HermesNotificationRouter.showDraft(for: background)?.key, "background-task-1")

        let approval = GatewayEvent(
            type: "approval.request",
            sessionID: "s1",
            seq: 3,
            payload: .object(["prompt_id": .string("p1")])
        )
        XCTAssertEqual(HermesNotificationRouter.showDraft(for: approval)?.kind, .approval)

        let clear = GatewayEvent(
            type: "notification.clear",
            sessionID: nil,
            seq: 4,
            payload: .object(["key": .string("k1")])
        )
        XCTAssertEqual(HermesNotificationRouter.clearKey(for: clear), "k1")
        let clearAll = GatewayEvent(
            type: "notification.clear",
            sessionID: nil,
            seq: 5,
            payload: .object(["scope": .string("all")])
        )
        XCTAssertEqual(HermesNotificationRouter.clearKey(for: clearAll), "*")
    }

    func testNotificationFeedDedupeAndClear() {
        func item(_ key: String, _ text: String) -> HermesInAppNotification {
            HermesInAppNotification(
                id: UUID().uuidString,
                key: key,
                title: "Title",
                body: text,
                kind: .gateway,
                sessionID: nil,
                createdAt: Date(),
                isRead: false
            )
        }
        var feed = HermesNotificationFeed()
        XCTAssertTrue(feed.upsert(item("k1", "one")))
        XCTAssertFalse(feed.upsert(item("k1", "updated")))
        XCTAssertEqual(feed.items.count, 1)
        XCTAssertEqual(feed.items.first?.body, "updated")
        XCTAssertEqual(feed.unreadCount, 1)
        feed.markRead(id: feed.items[0].id)
        XCTAssertEqual(feed.unreadCount, 0)
        _ = feed.upsert(item("k2", "two"))
        feed.clear(key: "k1")
        XCTAssertEqual(feed.items.map(\.key), ["k2"])
        feed.clear(key: "anything", scope: "all")
        XCTAssertTrue(feed.items.isEmpty)
    }
}
