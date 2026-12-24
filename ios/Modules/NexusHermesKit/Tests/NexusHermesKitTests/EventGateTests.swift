import XCTest
@testable import NexusHermesKit

final class EventGateTests: XCTestCase {
    func testSeqDedupeIgnoresOlderAndDuplicateSequences() async {
        let gate = SessionEventGate()
        let e1 = gatewayEvent("message.start", sessionID: "s1", seq: 1)
        let e2 = gatewayEvent("message.delta", sessionID: "s1", seq: 2)
        let e3 = gatewayEvent("message.delta", sessionID: "s1", seq: 3)

        guard case .deliver(let d1, let sid1) = await gate.accept(e1) else { return XCTFail("seq1") }
        XCTAssertEqual(sid1, "s1")
        XCTAssertEqual(d1.type, "message.start")
        _ = await gate.accept(e2)
        guard case .deliver = await gate.accept(e3) else { return XCTFail("seq3") }
        let duplicate = await gate.accept(e2)
        XCTAssertEqual(duplicate, .duplicate(sessionID: "s1", seq: 2))
        let older = await gate.accept(gatewayEvent("message.delta", sessionID: "s1", seq: 1))
        XCTAssertEqual(older, .duplicate(sessionID: "s1", seq: 1))
        let last = await gate.lastSequence(for: "s1")
        XCTAssertEqual(last, 3)
        let stored = await gate.watermark(for: "s1")
        XCTAssertEqual(stored.lastSequence, 3)
    }

    func testEventsWithoutSeqPassThroughAndUnscopedHandled() async {
        let gate = SessionEventGate()
        let global = gatewayEvent("sessions.changed", payload: .object([:]))
        guard case .deliver(let event, let sid) = await gate.accept(global) else { return XCTFail("global") }
        XCTAssertNil(sid)
        XCTAssertEqual(event.type, "sessions.changed")
        let noSeq = gatewayEvent("status.update", sessionID: "s1", payload: .object(["text": .string("x")]))
        guard case .deliver = await gate.accept(noSeq) else { return XCTFail("no seq") }
        let last = await gate.lastSequence(for: "s1")
        XCTAssertEqual(last, 0)
    }

    func testHoldBuffersLiveFramesAndMergesWithReplayWindow() async {
        let gate = SessionEventGate()
        _ = await gate.accept(gatewayEvent("message.delta", sessionID: "s1", seq: 1, payload: .object(["text": .string("a")])))
        await gate.beginReplayHold(for: "s1")
        let held = await gate.accept(gatewayEvent("message.delta", sessionID: "s1", seq: 3, payload: .object(["text": .string("c")])))
        XCTAssertEqual(held, .held(sessionID: "s1"))
        let heldCount = await gate.heldCount(for: "s1")
        XCTAssertEqual(heldCount, 1)
        let window = ReplayWindow(
            events: [
                gatewayEvent("message.delta", sessionID: "s1", seq: 1, payload: .object(["text": .string("a")])),
                gatewayEvent("message.delta", sessionID: "s1", seq: 2, payload: .object(["text": .string("b")])),
                gatewayEvent("message.delta", sessionID: "s1", seq: 3, payload: .object(["text": .string("c")])),
            ],
            latestSeq: 3,
            lastSequence: 3
        )
        let result = await gate.completeReplay(sessionID: "s1", window: window)
        XCTAssertEqual(result.outcome, .applied)
        XCTAssertEqual(result.events.compactMap(\.seq), [2, 3])
        let mergedLast = await gate.lastSequence(for: "s1")
        XCTAssertEqual(mergedLast, 3)
        let holding = await gate.isHolding("s1")
        XCTAssertFalse(holding)
    }

    func testSnapshotRequiredClearsCursorAndReturnsLiveFrames() async {
        let gate = SessionEventGate()
        _ = await gate.accept(gatewayEvent("message.delta", sessionID: "s1", seq: 5))
        let result = await gate.completeReplay(
            sessionID: "s1",
            window: ReplayWindow(events: [gatewayEvent("message.delta", sessionID: "s1", seq: 6)], snapshotRequired: true)
        )
        XCTAssertEqual(result.outcome, .snapshotRequired)
        XCTAssertTrue(result.events.isEmpty)
        let last = await gate.lastSequence(for: "s1")
        XCTAssertEqual(last, 0)
    }

    func testSessionEpochChangeTriggersSnapshotRequiredAndClearsCursor() async {
        let gate = SessionEventGate()
        await gate.setReplayEpoch(sessionID: "s1", replayEpoch: "epoch-1")
        _ = await gate.accept(gatewayEvent("message.delta", sessionID: "s1", seq: 4))
        let result = await gate.completeReplay(
            sessionID: "s1",
            window: ReplayWindow(
                events: [gatewayEvent("message.delta", sessionID: "s1", seq: 5)],
                replayEpoch: "epoch-2"
            )
        )
        XCTAssertEqual(result.outcome, .snapshotRequired)
        XCTAssertTrue(result.events.isEmpty)
        let last = await gate.lastSequence(for: "s1")
        XCTAssertEqual(last, 0)
    }

    func testTruncatedSkipsWindowAndAdvancesToHead() async {
        let gate = SessionEventGate()
        _ = await gate.accept(gatewayEvent("message.delta", sessionID: "s1", seq: 1))
        await gate.beginReplayHold(for: "s1")
        _ = await gate.accept(gatewayEvent("message.delta", sessionID: "s1", seq: 4))
        _ = await gate.accept(gatewayEvent("message.delta", sessionID: "s1", seq: 12))
        let result = await gate.completeReplay(
            sessionID: "s1",
            window: ReplayWindow(
                events: [gatewayEvent("message.delta", sessionID: "s1", seq: 2), gatewayEvent("message.delta", sessionID: "s1", seq: 3)],
                latestSeq: 10,
                truncated: true
            )
        )
        XCTAssertEqual(result.outcome, .truncated)
        XCTAssertEqual(result.events.compactMap(\.seq), [12])
        let last = await gate.lastSequence(for: "s1")
        XCTAssertEqual(last, 12)
    }

    func testProcessReplayEpochChangeClearsAllWatermarks() async {
        let gate = SessionEventGate()
        _ = await gate.accept(gatewayEvent("message.delta", sessionID: "s1", seq: 2, extra: ["replay_epoch": .string("p1")]))
        _ = await gate.accept(gatewayEvent("message.delta", sessionID: "s2", seq: 3, extra: ["replay_epoch": .string("p1")]))
        let first = await gate.adoptProcessReplayEpoch("p1")
        XCTAssertTrue(first.isEmpty)
        let same = await gate.adoptProcessReplayEpoch("p1")
        XCTAssertTrue(same.isEmpty)
        let cleared = await gate.adoptProcessReplayEpoch("p2")
        XCTAssertEqual(cleared, ["s1", "s2"])
        let last1 = await gate.lastSequence(for: "s1")
        let last2 = await gate.lastSequence(for: "s2")
        XCTAssertEqual(last1, 0)
        XCTAssertEqual(last2, 0)
    }

    func testNotFoundClearsWatermarkAndErrorKeepsIt() async {
        let gate = SessionEventGate()
        _ = await gate.accept(gatewayEvent("message.delta", sessionID: "s1", seq: 2))
        let failed = await gate.completeReplay(sessionID: "s1", window: ReplayWindow(error: "upstream error"))
        XCTAssertEqual(failed.outcome, .failed("upstream error"))
        let kept = await gate.lastSequence(for: "s1")
        XCTAssertEqual(kept, 2)
        let notFound = await gate.completeReplay(sessionID: "s1", window: ReplayWindow(error: "not_found"))
        XCTAssertEqual(notFound.outcome, .notFound)
        let cleared = await gate.lastSequence(for: "s1")
        XCTAssertEqual(cleared, 0)
    }

    func testWatermarksPersistThroughInjectedStore() async {
        let store = InMemorySessionWatermarkStore()
        let gate = SessionEventGate(store: store)
        _ = await gate.accept(gatewayEvent("message.delta", sessionID: "s1", seq: 9))
        let snapshot = await store.snapshot()
        XCTAssertEqual(snapshot.first?.sessionID, "s1")
        XCTAssertEqual(snapshot.first?.lastSequence, 9)

        let reloaded = SessionEventGate(store: store)
        let last = await reloaded.lastSequence(for: "s1")
        XCTAssertEqual(last, 9)
    }
    func testLineFramerAppendFrameHandlesNoTrailingNewline() {
        var framer = LineFramer()
        // 实测 Hermes WS text frame 是完整 JSON 但无换行。
        XCTAssertEqual(framer.appendFrame("{\"a\":1}"), ["{\"a\":1}"])
        XCTAssertEqual(framer.bufferedByteCount, 0)
        // 仍兼容 cross-frame 拼接。
        XCTAssertEqual(framer.appendFrame("{\"a\":"), [])
        XCTAssertEqual(framer.appendFrame("1}"), ["{\"a\":1}"])
        // 多行帧与无换行尾帧混合。
        let multi = "{\"a\":1}\n{\"b\":2}\n{\"c\":3}"
        XCTAssertEqual(framer.appendFrame(multi), ["{\"a\":1}", "{\"b\":2}", "{\"c\":3}"])
    }

    func testGatewayReadyDecodesRealPayloadShape() throws {
        let payload = JSONValue.object([
            "reply_surface": .bool(true),
            "heartbeat": .bool(true),
            "resumed_handshake": .bool(true),
            "session_authority": .bool(true),
            "replay_epoch": .string("proc-1"),
            "skin_profile": .string("default"),
            "skin_etag": .string("etag-1"),
            "change_events": .bool(true),
            "profile_skins": .array([]),
        ])
        let ready = try payload.decoded(GatewayReadyPayload.self)
        XCTAssertEqual(ready.resumedHandshake, true)
        XCTAssertEqual(ready.sessionAuthority?.boolValue, true)
        XCTAssertEqual(ready.replayEpoch?.stringValue, "proc-1")
        XCTAssertEqual(ready.replySurface?.boolValue, true)
    }

}
