import XCTest
@testable import NexusHermesKit

final class MessageStoreTests: XCTestCase {
    private func startEvent(session: String, turn: String = "t1", userText: String? = nil, submission: String? = nil) -> GatewayEvent {
        var payload: [String: JSONValue] = ["turn_id": .string(turn)]
        if let userText { payload["user_text"] = .string(userText) }
        if let submission { payload["user_submission_id"] = .string(submission) }
        return gatewayEvent("message.start", sessionID: session, payload: .object(payload))
    }

    private func deltaEvent(session: String, turn: String = "t1", segment: Int = 0, offset: Int, text: String?) -> GatewayEvent {
        var payload: [String: JSONValue] = [
            "turn_id": .string(turn),
            "segment": .int(segment),
            "offset": .int(offset),
        ]
        if let text { payload["text"] = .string(text) } else { payload["text"] = .null }
        return gatewayEvent("message.delta", sessionID: session, payload: .object(payload))
    }

    func testNormalStreamingMergesOptimisticUserAndReturnsFinalText() async {
        let store = MessageStore()
        let optimistic = await store.appendOptimisticUser(sessionID: "s1", text: "你好", clientMessageID: "c1", submissionID: "sub1")
        XCTAssertEqual(optimistic.status, .pending)

        _ = await store.apply(event: startEvent(session: "s1", userText: "你好", submission: "sub1"), fallbackSessionID: "s1")
        _ = await store.apply(event: deltaEvent(session: "s1", offset: 0, text: "你"), fallbackSessionID: "s1")
        _ = await store.apply(event: deltaEvent(session: "s1", offset: 1, text: "好"), fallbackSessionID: "s1")
        _ = await store.apply(
            event: gatewayEvent("message.complete", sessionID: "s1", payload: .object([
                "text": .string("你好！"),
                "status": .string("complete"),
                "outcome": .string("completed"),
                "usage": .object(["total": .int(8)]),
            ])),
            fallbackSessionID: "s1"
        )

        let messages = await store.messages(for: "s1")
        XCTAssertEqual(messages.filter { $0.role == .user }.count, 1, "optimistic user must not duplicate on message.start")
        XCTAssertEqual(messages.first?.role, .user)
        XCTAssertEqual(messages.first?.turnID, "t1")
        XCTAssertEqual(messages.last?.role, .assistant)
        XCTAssertEqual(messages.last?.text, "你好！")
        XCTAssertEqual(messages.last?.status, .completed)
        XCTAssertEqual(messages.last?.usage?["total"]?.intValue, 8)
        let turn = await store.turnState(for: "s1")
        XCTAssertEqual(turn, .completed)
    }

    func testDeltaOffsetsDedupeAndSegmentsAndInterim() async {
        let store = MessageStore()
        _ = await store.apply(event: startEvent(session: "s1"), fallbackSessionID: "s1")
        _ = await store.apply(event: deltaEvent(session: "s1", segment: 0, offset: 0, text: "你好"), fallbackSessionID: "s1")
        // 同 offset 乱序/重复：忽略。
        _ = await store.apply(event: deltaEvent(session: "s1", segment: 0, offset: 0, text: "你好"), fallbackSessionID: "s1")
        // 与已应用范围重叠：只应用未覆盖的尾。
        _ = await store.apply(event: deltaEvent(session: "s1", segment: 0, offset: 1, text: "好世界"), fallbackSessionID: "s1")
        // 旧 segment 迟到：忽略。
        _ = await store.apply(event: deltaEvent(session: "s1", segment: 0, offset: 0, text: "旧"), fallbackSessionID: "s1")
        var assistant = await store.messages(for: "s1").first { $0.role == .assistant }
        XCTAssertEqual(assistant?.text, "你好世界")

        // null text 表示段边界；新段 offset 0 追加。
        _ = await store.apply(event: deltaEvent(session: "s1", segment: 1, offset: 0, text: nil), fallbackSessionID: "s1")
        _ = await store.apply(event: deltaEvent(session: "s1", segment: 1, offset: 0, text: "！"), fallbackSessionID: "s1")
        assistant = await store.messages(for: "s1").first { $0.role == .assistant }
        XCTAssertEqual(assistant?.text, "你好世界！")

        // 已流式的 interim 不重复建气泡。
        _ = await store.apply(
            event: gatewayEvent("message.interim", sessionID: "s1", payload: .object([
                "text": .string("你好世界！"), "already_streamed": .bool(true), "turn_id": .string("t1"), "segment": .int(1),
            ])),
            fallbackSessionID: "s1"
        )
        let countAfterInterim = await store.messages(for: "s1").count
        XCTAssertEqual(countAfterInterim, 1)

        _ = await store.apply(
            event: gatewayEvent("message.interim", sessionID: "s1", payload: .object([
                "text": .string("补充说明"), "already_streamed": .bool(false), "turn_id": .string("t1"), "segment": .int(2),
            ])),
            fallbackSessionID: "s1"
        )
        _ = await store.apply(
            event: gatewayEvent("message.interim", sessionID: "s1", payload: .object([
                "text": .string("补充说明"), "already_streamed": .bool(false), "turn_id": .string("t1"), "segment": .int(2),
            ])),
            fallbackSessionID: "s1"
        )
        let messages = await store.messages(for: "s1")
        XCTAssertEqual(messages.filter { $0.isInterim && $0.text == "补充说明" }.count, 1)
    }

    func testReasoningAndThinkingAreAttachedToAssistant() async {
        let store = MessageStore()
        _ = await store.apply(event: startEvent(session: "s1"), fallbackSessionID: "s1")
        _ = await store.apply(event: gatewayEvent("thinking.delta", sessionID: "s1", payload: .object(["text": .string("想")])), fallbackSessionID: "s1")
        _ = await store.apply(event: gatewayEvent("thinking.delta", sessionID: "s1", payload: .object(["text": .string("法")])), fallbackSessionID: "s1")
        _ = await store.apply(event: gatewayEvent("reasoning.delta", sessionID: "s1", payload: .object(["text": .string("推理")])), fallbackSessionID: "s1")
        _ = await store.apply(event: deltaEvent(session: "s1", offset: 0, text: "答复"), fallbackSessionID: "s1")
        let assistant = await store.messages(for: "s1").first { $0.role == .assistant }
        XCTAssertEqual(assistant?.thinking, "想法")
        XCTAssertEqual(assistant?.reasoning, "推理")
        XCTAssertEqual(assistant?.text, "答复")
    }

    func testToolLifecycleProgressSuccessAndRedelivery() async {
        let store = MessageStore()
        _ = await store.apply(event: startEvent(session: "s1"), fallbackSessionID: "s1")
        _ = await store.apply(
            event: gatewayEvent("tool.start", sessionID: "s1", payload: .object([
                "tool_id": .string("tool-1"), "name": .string("bash"), "args": .object(["cmd": .string("ls")]),
            ])),
            fallbackSessionID: "s1"
        )
        _ = await store.apply(
            event: gatewayEvent("tool.progress", sessionID: "s1", payload: .object([
                "tool_id": .string("tool-1"), "name": .string("bash"), "fraction": .double(0.5), "message": .string("一半"),
            ])),
            fallbackSessionID: "s1"
        )
        var assistant = await store.messages(for: "s1").first { $0.role == .assistant }
        XCTAssertEqual(assistant?.toolCalls.first?.phase, .running)
        XCTAssertEqual(assistant?.toolCalls.first?.fraction, 0.5)
        let runningTurn = await store.turnState(for: "s1")
        let runningTools = await store.hasRunningTools(sessionID: "s1")
        XCTAssertEqual(runningTurn, .toolRunning)
        XCTAssertTrue(runningTools)

        // 实测 result 可能是字符串化 JSON。
        _ = await store.apply(
            event: gatewayEvent("tool.complete", sessionID: "s1", payload: .object([
                "tool_id": .string("tool-1"),
                "name": .string("bash"),
                "is_error": .bool(false),
                "result": .string("{\"ok\":true}"),
                "duration_s": .double(1.2),
            ])),
            fallbackSessionID: "s1"
        )
        assistant = await store.messages(for: "s1").first { $0.role == .assistant }
        XCTAssertEqual(assistant?.toolCalls.first?.phase, .completed)
        XCTAssertEqual(assistant?.toolCalls.first?.result?["ok"]?.boolValue, true)
        XCTAssertNil(assistant?.toolCalls.first?.fraction)
        XCTAssertEqual(assistant?.toolCalls.first?.durationS, 1.2)
        let streamingTurn = await store.turnState(for: "s1")
        XCTAssertEqual(streamingTurn, .streaming)

        // 重投 tool.complete：不重复创建 tool 行、不覆盖终态。
        _ = await store.apply(
            event: gatewayEvent("tool.complete", sessionID: "s1", payload: .object([
                "tool_id": .string("tool-1"), "name": .string("bash"), "is_error": .bool(true),
            ])),
            fallbackSessionID: "s1"
        )
        assistant = await store.messages(for: "s1").first { $0.role == .assistant }
        XCTAssertEqual(assistant?.toolCalls.count, 1)
        XCTAssertEqual(assistant?.toolCalls.first?.phase, .completed)
    }

    func testFailedToolShowsFailedNotCompleted() async {
        let store = MessageStore()
        _ = await store.apply(event: startEvent(session: "s1"), fallbackSessionID: "s1")
        _ = await store.apply(
            event: gatewayEvent("tool.start", sessionID: "s1", payload: .object(["tool_id": .string("tool-x"), "name": .string("read_file")])),
            fallbackSessionID: "s1"
        )
        _ = await store.apply(
            event: gatewayEvent("tool.complete", sessionID: "s1", payload: .object([
                "tool_id": .string("tool-x"), "name": .string("read_file"), "is_error": .bool(true),
                "result": .string("permission denied"),
            ])),
            fallbackSessionID: "s1"
        )
        let assistant = await store.messages(for: "s1").first { $0.role == .assistant }
        let tool = assistant?.toolCalls.first { $0.toolID == "tool-x" }
        XCTAssertEqual(tool?.phase, .failed)
        XCTAssertNotNil(tool?.error)
        let latest = await store.latestToolPhase(sessionID: "s1")
        XCTAssertEqual(latest, .failed)
        // 失败工具没有被标成 completed。
        XCTAssertNotEqual(tool?.phase, .completed)
    }

    func testErrorThenDoneDoesNotSwallowError() async {
        let store = MessageStore()
        _ = await store.apply(event: startEvent(session: "s1"), fallbackSessionID: "s1")
        _ = await store.apply(event: deltaEvent(session: "s1", offset: 0, text: "部分"), fallbackSessionID: "s1")
        _ = await store.apply(
            event: gatewayEvent("error", sessionID: "s1", payload: .object(["message": .string("模型失败")])),
            fallbackSessionID: "s1"
        )
        _ = await store.apply(
            event: gatewayEvent("message.complete", sessionID: "s1", payload: .object([
                "text": .string("部分"), "status": .string("complete"), "outcome": .string("completed"),
            ])),
            fallbackSessionID: "s1"
        )
        let turn = await store.turnState(for: "s1")
        XCTAssertEqual(turn, .failed("模型失败"))
        let assistant = await store.messages(for: "s1").last
        XCTAssertEqual(assistant?.status, .failed)
        XCTAssertEqual(assistant?.error, "模型失败")
    }

    func testMessageCompleteWithErrorStatusKeepsPartialTextAndError() async {
        let store = MessageStore()
        _ = await store.apply(event: startEvent(session: "s1"), fallbackSessionID: "s1")
        _ = await store.apply(event: deltaEvent(session: "s1", offset: 0, text: "前缀"), fallbackSessionID: "s1")
        _ = await store.apply(
            event: gatewayEvent("message.complete", sessionID: "s1", payload: .object([
                "text": .string("前缀"),
                "status": .string("error"),
                "outcome": .string("failed"),
                "failure_reason": .string("truncated"),
                "error_surface": .object(["layer": .string("provider"), "code": .string("truncated")]),
            ])),
            fallbackSessionID: "s1"
        )
        let turn = await store.turnState(for: "s1")
        XCTAssertTrue(turn.isFailed)
        let assistant = await store.messages(for: "s1").last
        XCTAssertEqual(assistant?.text, "前缀")
        XCTAssertEqual(assistant?.status, .failed)
        XCTAssertEqual(assistant?.error, "truncated")
    }

    func testStopAndInterruptedCompleteState() async {
        let store = MessageStore()
        _ = await store.apply(event: startEvent(session: "s1"), fallbackSessionID: "s1")
        _ = await store.apply(event: deltaEvent(session: "s1", offset: 0, text: "正在输出"), fallbackSessionID: "s1")
        await store.setTurnState(.stopping, for: "s1")
        let stoppingTurn = await store.turnState(for: "s1")
        XCTAssertEqual(stoppingTurn, .stopping)
        _ = await store.apply(
            event: gatewayEvent("message.complete", sessionID: "s1", payload: .object([
                "text": .string("正在输出"), "status": .string("interrupted"), "outcome": .string("interrupted"),
            ])),
            fallbackSessionID: "s1"
        )
        let interruptedTurn = await store.turnState(for: "s1")
        XCTAssertEqual(interruptedTurn, .interrupted)
        let assistant = await store.messages(for: "s1").last
        XCTAssertEqual(assistant?.status, .interrupted)
        XCTAssertEqual(assistant?.interrupted, true)
    }

    func testMultiSessionIsolationNoCrossWrite() async {
        let store = MessageStore()
        _ = await store.apply(event: startEvent(session: "s1", turn: "t1"), fallbackSessionID: "s2")
        _ = await store.apply(event: deltaEvent(session: "s1", turn: "t1", offset: 0, text: "一号"), fallbackSessionID: "s2")
        _ = await store.apply(event: startEvent(session: "s2", turn: "t2"), fallbackSessionID: "s1")
        _ = await store.apply(event: deltaEvent(session: "s2", turn: "t2", offset: 0, text: "二号"), fallbackSessionID: "s1")
        _ = await store.apply(event: deltaEvent(session: "s1", turn: "t1", offset: 2, text: "继续"), fallbackSessionID: "s2")

        let m1 = await store.messages(for: "s1")
        let m2 = await store.messages(for: "s2")
        XCTAssertEqual(m1.last?.text, "一号继续")
        XCTAssertEqual(m2.last?.text, "二号")
        XCTAssertEqual(m1.last?.turnID, "t1")
        XCTAssertEqual(m2.last?.turnID, "t2")
        let t1 = await store.turnState(for: "s1")
        let t2 = await store.turnState(for: "s2")
        XCTAssertEqual(t1, .streaming)
        XCTAssertEqual(t2, .streaming)
    }

    func testOptimisticDedupeByClientIDAndSubmissionIDAndDifferentTextAllowed() async {
        let store = MessageStore()
        let first = await store.appendOptimisticUser(sessionID: "s1", text: "同样的话", clientMessageID: "c1", submissionID: "sub1")
        let duplicate = await store.appendOptimisticUser(sessionID: "s1", text: "同样的话", clientMessageID: "c1", submissionID: "sub1")
        let second = await store.appendOptimisticUser(sessionID: "s1", text: "同样的话", clientMessageID: "c2", submissionID: "sub2")
        XCTAssertEqual(first.id, duplicate.id)
        XCTAssertNotEqual(first.id, second.id)
        let messages = await store.messages(for: "s1")
        XCTAssertEqual(messages.count, 2)

        let ack = await store.markSubmissionAcknowledged(sessionID: "s1", clientMessageID: "c1", submissionID: "sub1", admissionID: "a1", serverMessageID: "row-1")
        XCTAssertTrue(ack)
        let updated = await store.messages(for: "s1").first { $0.id == first.id }
        XCTAssertEqual(updated?.status, .sent)
        XCTAssertEqual(updated?.serverMessageID, "row-1")
        XCTAssertEqual(updated?.admissionID, "a1")

        let ok = await store.markSubmissionFailed(sessionID: "s1", clientMessageID: "c2", submissionID: "sub2", error: "失败")
        XCTAssertTrue(ok)
        let failed = await store.messages(for: "s1").first { $0.id == second.id }
        XCTAssertEqual(failed?.status, .failed)
        XCTAssertEqual(failed?.error, "失败")
    }

    func testMergeSnapshotPreservesPendingOptimisticAndDedupesPersisted() async {
        let store = MessageStore()
        _ = await store.appendOptimisticUser(sessionID: "s1", text: "已落库", clientMessageID: "c1", submissionID: "sub1")
        _ = await store.appendOptimisticUser(sessionID: "s1", text: "未落库", clientMessageID: "c2", submissionID: "sub2")
        let raw: [JSONValue] = [
            .object(["id": .string("row-1"), "role": .string("user"), "text": .string("已落库"), "submission_id": .string("sub1")]),
            .object(["id": .string("row-2"), "role": .string("assistant"), "content": .string("回答")]),
        ]
        await store.mergeSnapshotMessages(raw, sessionID: "s1")
        let messages = await store.messages(for: "s1")
        XCTAssertEqual(messages.filter { $0.role == .user }.count, 2, "persisted optimistic should dedupe, pending one retained")
        XCTAssertTrue(messages.contains { $0.text == "未落库" && $0.status == .pending })
        XCTAssertTrue(messages.contains { $0.text == "回答" && $0.role == .assistant })
    }

    func testBackgroundCompletionRecordedWithoutOverwritingTurn() async {
        let store = MessageStore()
        _ = await store.apply(event: startEvent(session: "s1"), fallbackSessionID: "s1")
        _ = await store.apply(event: deltaEvent(session: "s1", offset: 0, text: "进行中"), fallbackSessionID: "s1")
        _ = await store.apply(
            event: gatewayEvent("background.complete", sessionID: "s1", payload: .object([
                "task_id": .string("bg_1"), "text": .string("后台完成"),
            ])),
            fallbackSessionID: "s1"
        )
        let completions = await store.backgroundCompletions(for: "s1")
        XCTAssertEqual(completions.first?.taskID, "bg_1")
        XCTAssertEqual(completions.first?.text, "后台完成")
        let backgroundTurn = await store.turnState(for: "s1")
        XCTAssertEqual(backgroundTurn, .streaming)
        let background = await store.messages(for: "s1").first { $0.isBackground }
        XCTAssertEqual(background?.text, "后台完成")
    }
}
