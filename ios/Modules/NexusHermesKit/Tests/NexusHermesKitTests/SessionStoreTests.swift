import XCTest
@testable import NexusHermesKit

final class SessionStoreTests: XCTestCase {
    func testRuntimesArePerSessionAndSwitchingActiveDoesNotClearOthers() async {
        let store = SessionStore()
        await store.apply(snapshot: SessionSnapshot(sessionID: "s1", storedSessionID: "s1", running: true, authorityEpoch: 1, replayEpoch: "e1", lastSequence: 4, revision: 2, executionGeneration: 3), sessionID: "s1")
        await store.apply(snapshot: SessionSnapshot(sessionID: "s2", storedSessionID: "s2", running: false, lastSequence: 7, revision: 5, executionGeneration: 1), sessionID: "s2")
        await store.setActive("s1")
        await store.setActive("s2")

        let active = await store.activeSessionID
        XCTAssertEqual(active, "s2")
        let r1 = await store.runtime("s1")
        let r2 = await store.runtime("s2")
        XCTAssertEqual(r1?.running, true)
        XCTAssertEqual(r1?.executionGeneration, 3)
        XCTAssertEqual(r1?.lastSequence, 4)
        XCTAssertEqual(r2?.running, false)
        XCTAssertEqual(r2?.lastSequence, 7)
        XCTAssertEqual(r2?.revision, 5)
    }

    func testEventApplyUpdatesOnlyTargetSessionAndTitleFromSessionInfo() async {
        let store = SessionStore()
        await store.ensure("s1")
        await store.ensure("s2")
        await store.apply(event: gatewayEvent("message.start", sessionID: "s1", seq: 1, extra: ["execution_generation": .int(4), "authority_epoch": .int(9)]), fallbackSessionID: "s2")
        let r1 = await store.runtime("s1")
        let r2 = await store.runtime("s2")
        XCTAssertEqual(r1?.running, true)
        XCTAssertEqual(r1?.executionGeneration, 4)
        XCTAssertEqual(r1?.authorityEpoch, 9)
        XCTAssertEqual(r1?.lastSequence, 1)
        XCTAssertEqual(r2?.running, false)
        XCTAssertEqual(r2?.lastSequence, 0)

        // 实测没有 session.title 事件，标题来自 session.info.payload.title。
        await store.apply(event: gatewayEvent("session.info", sessionID: "s1", seq: 2, payload: .object(["title": .string("新标题"), "running": .bool(false), "execution_generation": .int(5)])), fallbackSessionID: nil)
        let updated = await store.runtime("s1")
        XCTAssertEqual(updated?.title, "新标题")
        XCTAssertEqual(updated?.running, false)
        XCTAssertEqual(updated?.executionGeneration, 5)
        let other = await store.runtime("s2")
        XCTAssertNil(other?.title)
    }

    func testReplayEpochChangeClearsWatermarksAndOpenRequestsAreTracked() async {
        let store = SessionStore()
        await store.apply(snapshot: SessionSnapshot(sessionID: "s1", running: false, replayEpoch: "e1", lastSequence: 9), sessionID: "s1")
        await store.apply(snapshot: SessionSnapshot(sessionID: "s2", running: false, replayEpoch: "e1", lastSequence: 4), sessionID: "s2")
        let cleared = await store.applyReplayEpoch("e2")
        XCTAssertEqual(cleared, ["s1", "s2"])
        let r1 = await store.runtime("s1")
        XCTAssertEqual(r1?.lastSequence, 0)
        XCTAssertEqual(r1?.replayEpoch, "e2")

        await store.recordOpenRequests([OpenRequestEntry(id: "srq-1", method: "approval", params: .object([:]))], sessionID: "s1")
        let withOpen = await store.runtime("s1")
        XCTAssertEqual(withOpen?.openRequests.first?.id, "srq-1")
        await store.clearOpenRequests(sessionID: "s1")
        let clearedOpen = await store.runtime("s1")
        XCTAssertTrue(clearedOpen?.openRequests.isEmpty ?? false)
    }

    func testAttachedSessionsAndRemove() async {
        let store = SessionStore()
        await store.markAttached("s1", attached: true)
        await store.markAttached("s2", attached: true)
        let attached = await store.attachedSessions()
        XCTAssertEqual(attached, ["s1", "s2"])
        await store.setActive("s1")
        await store.remove("s1")
        let active = await store.activeSessionID
        XCTAssertNil(active)
        let remaining = await store.attachedSessions()
        XCTAssertEqual(remaining, ["s2"])
    }

    func testCatalogPaginationMergeAndFilter() async {
        let catalog = SessionCatalog()
        let page1 = SessionListPage(
            sessions: [
                SessionSummary(id: "s1", title: "部署服务", source: "gui", running: true),
                SessionSummary(id: "s2", title: "日报", source: "cron", archived: true),
            ],
            scope: "stored",
            nextCursor: "c2"
        )
        await catalog.apply(page: page1, append: false)
        var sessions = await catalog.sessions
        XCTAssertEqual(sessions.count, 2)
        var cursor = await catalog.cursor
        XCTAssertEqual(cursor, "c2")

        let page2 = SessionListPage(
            sessions: [
                SessionSummary(id: "s1", title: "部署服务（更新）", source: "gui", running: false),
                SessionSummary(id: "s3", title: "模型讨论", source: "gui"),
            ],
            scope: "stored",
            nextCursor: nil
        )
        await catalog.apply(page: page2, append: true)
        sessions = await catalog.sessions
        XCTAssertEqual(sessions.count, 3)
        cursor = await catalog.cursor
        XCTAssertNil(cursor)
        let s1 = await catalog.session(id: "s1")
        XCTAssertEqual(s1?.title, "部署服务（更新）")
        XCTAssertEqual(s1?.running, false)

        let visible = await catalog.filtered(query: "部署", includeArchived: false)
        XCTAssertEqual(visible.map(\.id), ["s1"])
        let archivedVisible = await catalog.filtered(query: "日报", includeArchived: true)
        XCTAssertEqual(archivedVisible.map(\.id), ["s2"])

        await catalog.setArchived(id: "s1", archived: true)
        await catalog.rename(id: "s3", title: "新名字")
        let renamed = await catalog.session(id: "s3")
        XCTAssertEqual(renamed?.title, "新名字")
        let s1Archived = await catalog.session(id: "s1")
        XCTAssertEqual(s1Archived?.archived, true)

        await catalog.remove(id: "s2")
        let final = await catalog.sessions
        XCTAssertEqual(final.map(\.id).sorted(), ["s1", "s3"])
    }

    func testTranscriptMessageParserSupportsContentPartsAndSubmissionIDs() {
        let value = JSONValue.object(["messages": .array([
            .object([
                "id": .string("m1"), "role": .string("user"),
                "content": .array([.object(["type": .string("text"), "text": .string("你好")])]),
                "submission_id": .string("sub1"), "turn_id": .string("t1"),
            ]),
            .object(["id": .string("m2"), "role": .string("assistant"), "text": .string("回答"), "ts": .int(1700000000)]),
        ])])
        let parsed = TranscriptMessageParser.messages(from: value, sessionID: "s1")
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed[0].role, .user)
        XCTAssertEqual(parsed[0].text, "你好")
        XCTAssertEqual(parsed[0].submissionID, "sub1")
        XCTAssertEqual(parsed[0].turnID, "t1")
        XCTAssertEqual(parsed[1].role, .assistant)
        XCTAssertEqual(parsed[1].text, "回答")
        XCTAssertEqual(parsed[1].serverMessageID, "m2")
    }
}
