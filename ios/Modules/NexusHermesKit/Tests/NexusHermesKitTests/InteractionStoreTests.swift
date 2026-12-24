import XCTest
@testable import NexusHermesKit

final class InteractionStoreTests: XCTestCase {
    func testCanonicalApprovalParkDedupeAndAnswerState() async throws {
        let store = InteractionStore(approvalTimeout: 300)
        let params = JSONValue.object([
            "prompt_id": .string("p1"), "execution_generation": .int(3),
            "command": .string("rm -rf build"), "choices": .array([.string("once"), .string("deny")]),
            "timeout_s": .double(300),
        ])
        let first = await store.parkApproval(params: params, sessionID: "s1")
        XCTAssertEqual(first.id, "p1")
        XCTAssertEqual(first.kind, .approval)
        XCTAssertEqual(first.sessionID, "s1")
        XCTAssertEqual(first.executionGeneration, 3)
        XCTAssertEqual(first.choices, ["once", "deny"])
        XCTAssertEqual(first.state, .pending)

        // 重放/重复投递不重复入队，也不重置原始卡片。
        let replay = await store.parkApproval(params: params, sessionID: "s1", isReplayed: true)
        XCTAssertEqual(replay.id, "p1")
        let pending = await store.pending()
        XCTAssertEqual(pending.count, 1)
        XCTAssertTrue(pending[0].isReplayed)

        let answering = try await store.beginAnswer(id: "p1")
        XCTAssertEqual(answering.state, .answering)
        // 并发第二端回答：被拒绝。
        do {
            _ = try await store.beginAnswer(id: "p1")
            XCTFail("expected conflict while answering")
        } catch let error as NexusHermesError {
            guard case .conflict = error else { return XCTFail("expected conflict, got \(error)") }
        }
        await store.finishAnswer(id: "p1")
        let done = await store.interaction(id: "p1")
        XCTAssertEqual(done?.state, .answered)
        // 已回答后再次回答被拒绝。
        do {
            _ = try await store.beginAnswer(id: "p1")
            XCTFail("expected conflict after answered")
        } catch let error as NexusHermesError {
            guard case .conflict = error else { return XCTFail("expected conflict, got \(error)") }
        }
    }

    func testSettleAndCancelClearPendingCards() async {
        let store = InteractionStore()
        _ = await store.parkApproval(params: .object(["prompt_id": .string("p1")]), sessionID: "s1")
        _ = await store.parkClarify(params: .object(["prompt_id": .string("p2"), "question": .string("选哪个"), "choices": .array([.string("A"), .string("B")])]), sessionID: "s1")
        let pending = await store.pending(sessionID: "s1")
        XCTAssertEqual(pending.count, 2)

        await store.settle(id: "p1")
        let settled = await store.interaction(id: "p1")
        XCTAssertEqual(settled?.state, .settledOther)
        do {
            _ = try await store.beginAnswer(id: "p1")
            XCTFail("expected settled conflict")
        } catch let error as NexusHermesError {
            guard case .conflict = error else { return XCTFail("expected conflict") }
        } catch {
            XCTFail("unexpected error: \(error)")
        }

        await store.cancel(id: "p2", reason: "request_cancel")
        let cancelled = await store.interaction(id: "p2")
        XCTAssertEqual(cancelled?.state, .cancelled)
        let remaining = await store.pending()
        XCTAssertTrue(remaining.isEmpty)
    }

    func testExpireMarksTimedOutWithoutAutoAnswer() async throws {
        let fixedNow = Date(timeIntervalSince1970: 1000)
        let store = InteractionStore(now: { fixedNow }, approvalTimeout: 300)
        _ = await store.parkApproval(params: .object(["prompt_id": .string("p1")]), sessionID: "s1")
        let notYet = await store.expire(now: fixedNow.addingTimeInterval(299))
        XCTAssertTrue(notYet.isEmpty)
        let expired = await store.expire(now: fixedNow.addingTimeInterval(301))
        XCTAssertEqual(expired.map(\.id), ["p1"])
        let item = await store.interaction(id: "p1")
        XCTAssertEqual(item?.state, .timedOut)
        let pending = await store.pending()
        XCTAssertTrue(pending.isEmpty)
        do {
            _ = try await store.beginAnswer(id: "p1")
            XCTFail("expected timeout")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .timeout)
        }
    }

    func testLegacyServerRequestAwaitAnswerAndCancel() async throws {
        let store = InteractionStore()
        let request = ServerRequest(
            id: .string("srq-1"),
            method: "approval",
            params: .object([
                "request_id": .string("req-1"), "session_id": .string("s1"),
                "command": .string("ls"), "choices": .array([.string("once"), .string("deny")]),
            ])
        )
        let task = Task { await store.handleServerRequest(request) }
        _ = await waitUntilAsync { await store.pending(sessionID: "s1").count == 1 }
        let item = await store.pending().first
        XCTAssertEqual(item?.id, "req-1")
        guard case .legacyServerRequest(let rpcID)? = item?.source else {
            return XCTFail("expected legacy source")
        }
        XCTAssertEqual(rpcID, .string("srq-1"))
        let resolved = await store.resolveLegacy(id: "req-1", result: .object(["choice": .string("once")]))
        XCTAssertTrue(resolved)
        let reply = await task.value
        XCTAssertEqual(reply, .result(.object(["choice": .string("once")])))

        // 取消/超时不自动回答；服务端显式 cancel 才结束 legacy handler。
        let request2 = ServerRequest(
            id: .string("srq-2"),
            method: "clarify",
            params: .object(["request_id": .string("req-2"), "session_id": .string("s1"), "question": .string("继续？"), "choices": .array([.string("是")])])
        )
        let task2 = Task { await store.handleServerRequest(request2) }
        _ = await waitUntilAsync { await store.pending(sessionID: "s1").count == 1 }
        _ = await store.expire(now: Date().addingTimeInterval(100_000))
        let timedOut = await store.interaction(id: "req-2")
        XCTAssertEqual(timedOut?.state, .timedOut)
        await store.cancel(id: "req-2", reason: "server_cancelled")
        let reply2 = await task2.value
        if case .error(let code, let message, _) = reply2 {
            XCTAssertEqual(code, -32000)
            XCTAssertEqual(message, "server_cancelled")
        } else {
            XCTFail("expected error reply on cancel")
        }
    }

    func testOpenRequestsRestoreIsIdempotentAndClarifySingleQuestion() async {
        let store = InteractionStore()
        let entry = OpenRequestEntry(
            id: "srq-9",
            method: "clarify",
            params: .object(["prompt_id": .string("p9"), "question": .string("选 A 还是 B"), "choices": .array([.string("A"), .string("B")])])
        )
        let first = await store.restoreOpenRequests([entry], sessionID: "s1")
        XCTAssertEqual(first.count, 1)
        XCTAssertEqual(first.first?.source, .replayedOpenRequest(.string("srq-9")))
        XCTAssertTrue(first.first?.isReplayed ?? false)
        XCTAssertEqual(first.first?.questions?.first?.question, "选 A 还是 B")
        let second = await store.restoreOpenRequests([entry], sessionID: "s1")
        XCTAssertEqual(second.count, 1)
        let all = await store.all(sessionID: "s1")
        XCTAssertEqual(all.count, 1)
    }

    func testUnknownServerRequestIsUnhandled() async {
        let store = InteractionStore()
        let request = ServerRequest(id: .string("srq-3"), method: "sudo", params: .object([:]))
        let reply = await store.handleServerRequest(request)
        XCTAssertEqual(reply, .unhandled)
        let pending = await store.pending()
        XCTAssertTrue(pending.isEmpty)
    }
}
