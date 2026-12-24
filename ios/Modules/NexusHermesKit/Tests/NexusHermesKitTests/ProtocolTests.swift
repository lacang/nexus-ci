import XCTest
@testable import NexusHermesKit

final class ProtocolTests: XCTestCase {
    // MARK: JSONValue

    func testJSONValueRoundTripPreservesTypesAndUnknownFields() throws {
        let json = """
        {"s":"x","i":42,"d":1.5,"b":true,"n":null,"a":[1,"two",false],"o":{"k":"v"}}
        """
        let value = try XCTUnwrap(JSONValue(jsonString: json))
        XCTAssertEqual(value["s"]?.stringValue, "x")
        XCTAssertEqual(value["i"]?.intValue, 42)
        XCTAssertEqual(value["d"]?.doubleValue, 1.5)
        XCTAssertEqual(value["b"]?.boolValue, true)
        XCTAssertTrue(value["n"]?.isNull == true)
        XCTAssertEqual(value["a"]?[0]?.intValue, 1)
        XCTAssertEqual(value["a"]?[1]?.stringValue, "two")
        XCTAssertEqual(value["o"]?["k"]?.stringValue, "v")

        let encoded = try value.encodedString()
        let decoded = try XCTUnwrap(JSONValue(jsonString: encoded))
        XCTAssertEqual(decoded, value)
        XCTAssertEqual(decoded["missing"], nil)
    }

    func testJSONValueSubscriptAndFromEncodable() throws {
        let value = try JSONValue.fromEncodable(["key": "value"])
        XCTAssertEqual(value["key"]?.stringValue, "value")
        XCTAssertNil(value[5])
        XCTAssertEqual(JSONValue.null.displayText, "null")
    }

    // MARK: JSON-RPC 编解码

    func testRequestEncodeAndDecodePreservesUnknownFields() throws {
        let request = JSONRPCRequest(
            id: .number(1),
            method: "session.create",
            params: .object(["request_id": .string("create-1"), "source": .string("gui")])
        )
        let line = try JSONRPCCodec.encodeLine(request)
        XCTAssertTrue(line.hasSuffix("\n"))
        let inbound = try JSONRPCCodec.decodeInbound(line: line)
        guard case .request(let decoded) = inbound else {
            return XCTFail("expected request")
        }
        XCTAssertEqual(decoded.id, .number(1))
        XCTAssertEqual(decoded.method, "session.create")
        XCTAssertEqual(decoded.params?["request_id"]?.stringValue, "create-1")

        let rawWithExtra = """
        {"jsonrpc":"2.0","id":9,"method":"custom.unknown","params":{"keep":true},"extra":{"x":1}}
        """
        let custom = try JSONRPCCodec.decodeInbound(line: rawWithExtra)
        guard case .request(let customRequest) = custom else {
            return XCTFail("expected custom request")
        }
        XCTAssertEqual(customRequest.raw?["extra"]?["x"]?.intValue, 1)
        XCTAssertEqual(customRequest.params?["keep"]?.boolValue, true)
    }

    func testResponseResultErrorAndStringIDs() throws {
        let resultLine = try JSONRPCCodec.encodeLine(
            JSONRPCResponse(id: .number(7), result: .object(["ok": .bool(true)]))
        )
        guard case .response(let result) = try JSONRPCCodec.decodeInbound(line: resultLine) else {
            return XCTFail("expected response")
        }
        XCTAssertEqual(result.id, .number(7))
        XCTAssertEqual(result.result?["ok"]?.boolValue, true)
        XCTAssertNil(result.error)

        let errorLine = """
        {"jsonrpc":"2.0","id":"srq-7","error":{"code":-32601,"message":"Method not found","data":{"reason":"missing"}}}
        """
        guard case .response(let errorResponse) = try JSONRPCCodec.decodeInbound(line: errorLine) else {
            return XCTFail("expected error response")
        }
        XCTAssertEqual(errorResponse.id, .string("srq-7"))
        XCTAssertEqual(errorResponse.error?.code, -32601)
        XCTAssertEqual(errorResponse.error?.message, "Method not found")
        XCTAssertEqual(errorResponse.error?.data?["reason"]?.stringValue, "missing")
    }

    func testNotificationAndInvalidFrames() throws {
        let notification = """
        {"jsonrpc":"2.0","method":"event","params":{"type":"message.delta","session_id":"s1","seq":2,"payload":{"text":"hi"}}}
        """
        guard case .notification(let method, let params, let raw) = try JSONRPCCodec.decodeInbound(line: notification) else {
            return XCTFail("expected notification")
        }
        XCTAssertEqual(method, "event")
        XCTAssertEqual(params?["type"]?.stringValue, "message.delta")
        XCTAssertEqual(raw["method"]?.stringValue, "event")

        let invalid = try JSONRPCCodec.decodeInbound(line: "{\"jsonrpc\":\"2.0\"}")
        guard case .invalid = invalid else { return XCTFail("expected invalid frame") }
        XCTAssertThrowsError(try JSONRPCCodec.decodeInbound(line: "not json"))
    }

    func testServerToClientRequestWithStringID() throws {
        let line = """
        {"jsonrpc":"2.0","id":"srq-7","method":"approval","params":{"request_id":"req-1","command":"ls","choices":["once","deny"],"session_id":"s1"}}
        """
        guard case .request(let request) = try JSONRPCCodec.decodeInbound(line: line) else {
            return XCTFail("expected server request")
        }
        XCTAssertEqual(request.id, .string("srq-7"))
        XCTAssertEqual(request.method, "approval")
        let serverRequest = ServerRequest(id: request.id!, method: request.method, params: request.params ?? .object([:]), raw: request.raw)
        XCTAssertEqual(serverRequest.approval?.requestID, "req-1")
        XCTAssertEqual(serverRequest.approval?.choices, ["once", "deny"])
        XCTAssertEqual(serverRequest.sessionID, "s1")
    }

    // MARK: 分帧

    func testLineFramerCrossFrameMultipleFramesAndCRLF() {
        var framer = LineFramer()
        XCTAssertEqual(framer.append("{\"a\":1}\n{\"b\":"), ["{\"a\":1}"])
        XCTAssertEqual(framer.append("2}\r\n\r\n"), ["{\"b\":2}"])
        XCTAssertEqual(framer.bufferedByteCount, 0)
        XCTAssertEqual(framer.append("{\"tail\":true}"), [])
        XCTAssertEqual(framer.finish(), "{\"tail\":true}")
        XCTAssertNil(framer.finish())
    }

    func testLineFramerLargeFrameAndUTF8SplitAcrossChunks() throws {
        var framer = LineFramer()
        let largeValue = String(repeating: "x", count: 1_000_000)
        let largeLine = "{\"v\":\"\(largeValue)\"}\n"
        var produced: [String] = []
        for chunkStart in stride(from: 0, to: largeLine.utf8.count, by: 7_919) {
            let start = largeLine.utf8.index(largeLine.utf8.startIndex, offsetBy: chunkStart)
            let end = largeLine.utf8.index(start, offsetBy: min(7_919, largeLine.utf8.count - chunkStart))
            produced.append(contentsOf: framer.append(data: Data(largeLine.utf8[start..<end])))
        }
        XCTAssertEqual(produced.count, 1)
        XCTAssertEqual(produced.first?.count, largeLine.count - 1)

        // 中文字节被拆到两个 WebSocket 帧中，解码后仍完整。
        let chinese = "{\"text\":\"你好，世界\"}\n".data(using: .utf8)!
        let split = chinese.count / 2
        var utf8Framer = LineFramer()
        XCTAssertEqual(utf8Framer.append(data: chinese.prefix(split)), [])
        let lines = utf8Framer.append(data: chinese.suffix(from: chinese.index(chinese.startIndex, offsetBy: split)))
        XCTAssertEqual(lines, ["{\"text\":\"你好，世界\"}"])
    }

    // MARK: 事件

    func testCoreEventsAreTyped() throws {
        let delta = GatewayEvent(params: try XCTUnwrap(JSONValue(jsonString: """
        {"type":"message.delta","session_id":"s1","seq":2,"payload":{"text":"你","turn_id":"t1","segment":0,"offset":0},"extra":"keep"}
        """)))
        XCTAssertEqual(delta?.type, "message.delta")
        XCTAssertEqual(delta?.sessionID, "s1")
        XCTAssertEqual(delta?.seq, 2)
        XCTAssertEqual(delta?.raw["extra"]?.stringValue, "keep")
        guard case .messageDelta(let payload)? = delta?.kind else {
            return XCTFail("expected messageDelta")
        }
        XCTAssertEqual(payload.text, "你")
        XCTAssertEqual(payload.turnID, "t1")
        XCTAssertEqual(payload.segment, 0)
        XCTAssertEqual(payload.offset, 0)

        let complete = GatewayEvent(params: try XCTUnwrap(JSONValue(jsonString: """
        {"type":"message.complete","session_id":"s1","seq":3,"payload":{"text":"你好","status":"completed","usage":{"total":8},"persisted_turn":{"id":"t1"}}}
        """)))
        guard case .messageComplete(let completePayload)? = complete?.kind else {
            return XCTFail("expected messageComplete")
        }
        XCTAssertEqual(completePayload.text, "你好")
        XCTAssertEqual(completePayload.status, "completed")
        XCTAssertEqual(completePayload.usage?["total"]?.intValue, 8)

        let toolStart = GatewayEvent(params: try XCTUnwrap(JSONValue(jsonString: """
        {"type":"tool.start","session_id":"s1","seq":4,"payload":{"tool_id":"tool-1","name":"bash","args":{"cmd":"ls"},"args_text":"ls"}}
        """)))
        guard case .toolStart(let startPayload)? = toolStart?.kind else { return XCTFail("expected toolStart") }
        XCTAssertEqual(startPayload.toolID, "tool-1")
        XCTAssertEqual(startPayload.name, "bash")
        XCTAssertEqual(startPayload.args?["cmd"]?.stringValue, "ls")

        let toolComplete = GatewayEvent(params: try XCTUnwrap(JSONValue(jsonString: """
        {"type":"tool.complete","session_id":"s1","seq":5,"payload":{"tool_id":"tool-1","name":"bash","duration_s":1.25,"result":{"ok":true},"summary":"done"}}
        """)))
        guard case .toolComplete(let completeTool)? = toolComplete?.kind else { return XCTFail("expected toolComplete") }
        XCTAssertEqual(completeTool.toolID, "tool-1")
        XCTAssertEqual(completeTool.durationS, 1.25)
        XCTAssertEqual(completeTool.result?["ok"]?.boolValue, true)

        let toolProgress = GatewayEvent(params: try XCTUnwrap(JSONValue(jsonString: """
        {"type":"tool.progress","session_id":"s1","seq":6,"payload":{"tool_id":"tool-1","name":"bash","fraction":0.5,"message":"half"}}
        """)))
        guard case .toolProgress(let progress)? = toolProgress?.kind else { return XCTFail("expected toolProgress") }
        XCTAssertEqual(progress.fraction, 0.5)
        XCTAssertEqual(progress.message, "half")

        let reasoning = GatewayEvent(params: try XCTUnwrap(JSONValue(jsonString: """
        {"type":"reasoning.delta","session_id":"s1","payload":{"text":"thinking"}}
        """)))
        guard case .reasoningDelta(let reasoningPayload)? = reasoning?.kind else { return XCTFail("expected reasoningDelta") }
        XCTAssertEqual(reasoningPayload.text, "thinking")

        let approvalCancelled = GatewayEvent(params: try XCTUnwrap(JSONValue(jsonString: """
        {"type":"approval.cancelled","session_id":"s1","payload":{"stored_session_id":"s1","reason":"interrupt","cancelled_count":2,"request_ids":["r1","r2"]}}
        """)))
        guard case .approvalCancelled(let cancelled)? = approvalCancelled?.kind else { return XCTFail("expected approvalCancelled") }
        XCTAssertEqual(cancelled.reason, "interrupt")
        XCTAssertEqual(cancelled.cancelledCount, 2)
        XCTAssertEqual(cancelled.requestIDs?.count, 2)

        let requestCancel = GatewayEvent(params: try XCTUnwrap(JSONValue(jsonString: """
        {"type":"request.cancel","session_id":"s1","payload":{"id":"srq-7","method":"approval","reason":"resolved_elsewhere"}}
        """)))
        guard case .requestCancel(let cancel)? = requestCancel?.kind else { return XCTFail("expected requestCancel") }
        XCTAssertEqual(cancel.id, .string("srq-7"))
        XCTAssertEqual(cancel.method, "approval")

        let replayGap = GatewayEvent(params: try XCTUnwrap(JSONValue(jsonString: """
        {"type":"session.replay_gap","session_id":"s1","payload":{"replay_epoch":"e1","latest_seq":99}}
        """)))
        guard case .sessionReplayGap(let gap)? = replayGap?.kind else { return XCTFail("expected replayGap") }
        XCTAssertEqual(gap.latestSeq, 99)

        let background = GatewayEvent(params: try XCTUnwrap(JSONValue(jsonString: """
        {"type":"background.complete","payload":{"task_id":"bg-1","text":"done","question":"q?"}}
        """)))
        guard case .backgroundComplete(let bg)? = background?.kind else { return XCTFail("expected backgroundComplete") }
        XCTAssertEqual(bg.taskID, "bg-1")
        XCTAssertEqual(bg.question, "q?")

        let genericError = GatewayEvent(params: try XCTUnwrap(JSONValue(jsonString: """
        {"type":"error","session_id":"s1","payload":{"message":"boom","code":"E1","error_surface":"chat"}}
        """)))
        guard case .error(let errorPayload)? = genericError?.kind else { return XCTFail("expected error") }
        XCTAssertEqual(errorPayload.message, "boom")
        XCTAssertEqual(errorPayload.code?.stringValue, "E1")

        let status = GatewayEvent(params: try XCTUnwrap(JSONValue(jsonString: """
        {"type":"status.update","session_id":"s1","payload":{"kind":"status","text":"working"}}
        """)))
        guard case .statusUpdate(let statusPayload)? = status?.kind else { return XCTFail("expected statusUpdate") }
        XCTAssertEqual(statusPayload.kind, "status")
        XCTAssertEqual(statusPayload.text, "working")
    }

    func testUnknownAndMalformedEventsPassThroughLosslessly() throws {
        let unknownParams = try XCTUnwrap(JSONValue(jsonString: """
        {"type":"future.event","session_id":"s1","seq":9,"payload":{"nested":{"a":[1,2,3]},"raw":"字"}}
        """))
        let event = try XCTUnwrap(GatewayEvent(params: unknownParams))
        guard case .unknown(let type, let payload) = event.kind else {
            return XCTFail("expected unknown event")
        }
        XCTAssertEqual(type, "future.event")
        XCTAssertEqual(payload["nested"]?["a"]?[1]?.intValue, 2)
        XCTAssertEqual(payload["raw"]?.stringValue, "字")
        XCTAssertEqual(event.raw, unknownParams)

        // 已知类型但 payload 类型不合法：不能崩溃或丢数据，降级为 unknown。
        let malformedParams = try XCTUnwrap(JSONValue(jsonString: """
        {"type":"message.delta","payload":{"text":123}}
        """))
        let malformed = try XCTUnwrap(GatewayEvent(params: malformedParams))
        guard case .unknown(let malformedType, let malformedPayload) = malformed.kind else {
            return XCTFail("expected malformed known event to degrade to unknown")
        }
        XCTAssertEqual(malformedType, "message.delta")
        XCTAssertEqual(malformedPayload["text"]?.intValue, 123)
    }

    // MARK: 参数/结果模型

    func testMethodParamsUseSnakeCaseAndKeepTypedFields() throws {
        let create = SessionCreateParams(
            requestID: "create-1",
            source: "gui",
            model: "m1",
            provider: "p1",
            client: ClientIdentity(name: "nexus-ios", version: "0.7.0", kind: "mobile")
        )
        let createJSON = try JSONValue.fromEncodable(create)
        XCTAssertEqual(createJSON["request_id"]?.stringValue, "create-1")
        XCTAssertEqual(createJSON["source"]?.stringValue, "gui")
        XCTAssertEqual(createJSON["client"]?["name"]?.stringValue, "nexus-ios")
        XCTAssertEqual(createJSON["client"]?["kind"]?.stringValue, "mobile")

        let events = SessionEventsSinceParams(sessionID: "s1", lastSeen: 4, lastSequence: 4, replayEpoch: "e1")
        let eventsJSON = try JSONValue.fromEncodable(events)
        XCTAssertEqual(eventsJSON["session_id"]?.stringValue, "s1")
        XCTAssertEqual(eventsJSON["last_seen"]?.intValue, 4)
        XCTAssertEqual(eventsJSON["last_sequence"]?.intValue, 4)
        XCTAssertEqual(eventsJSON["replay_epoch"]?.stringValue, "e1")

        let approval = ApprovalRespondParams(sessionID: "s1", executionGeneration: 2, promptID: "p1", choice: "once", include: [1])
        let approvalJSON = try JSONValue.fromEncodable(approval)
        XCTAssertEqual(approvalJSON["execution_generation"]?.intValue, 2)
        XCTAssertEqual(approvalJSON["prompt_id"]?.stringValue, "p1")
        XCTAssertEqual(approvalJSON["include"]?[0]?.intValue, 1)

        let clarify = ClarifyRespondParams(sessionID: "s1", executionGeneration: 2, promptID: "p1", answers: ["q1": .string("a")])
        let clarifyJSON = try JSONValue.fromEncodable(clarify)
        XCTAssertEqual(clarifyJSON["answers"]?["q1"]?.stringValue, "a")
        XCTAssertNil(clarifyJSON["answer"])
    }

    func testDecodeSessionSnapshotListAndEvents() throws {
        let snapshotJSON = """
        {"session_id":"s1","stored_session_id":"s1","messages":[{"role":"user","text":"hi"}],"message_count":1,"running":true,"authority_epoch":1,"replay_epoch":"e1","last_sequence":5,"subscription_id":"sub1","revision":2,"execution_generation":3,"pending":[],"prompts":[],"info":{"source":"gui"},"todo_state":{"items":[]},"open_requests":[{"id":"srq-7","method":"approval","params":{"request_id":"req-1"}}]}
        """
        let snapshot = try JSONDecoder().decode(SessionSnapshot.self, from: Data(snapshotJSON.utf8))
        XCTAssertEqual(snapshot.sessionID, "s1")
        XCTAssertEqual(snapshot.storedSessionID, "s1")
        XCTAssertTrue(snapshot.running == true)
        XCTAssertEqual(snapshot.executionGeneration, 3)
        XCTAssertEqual(snapshot.openRequests?.first?.method, "approval")

        let listJSON = """
        {"sessions":[{"session_id":"s1","id":"s1","title":"T","source":"gui","started_at":1,"message_count":2,"running":false,"last_active_at":3,"pinned":true}],"scope":"stored","next_cursor":"c2"}
        """
        let list = try JSONDecoder().decode(SessionListResult.self, from: Data(listJSON.utf8))
        XCTAssertEqual(list.sessions?.first?.title, "T")
        XCTAssertEqual(list.sessions?.first?.pinned, true)
        XCTAssertEqual(list.nextCursor, "c2")

        let eventsJSON = """
        {"events":[{"type":"message.delta","session_id":"s1","payload":{"text":"x"},"replay_epoch":"e1","seq":7}],"latest_seq":8,"last_sequence":7,"epoch":"ep1","replay_epoch":"e1","truncated":false,"snapshot_required":false,"count":1,"open_requests":[{"id":"srq-1","method":"clarify","params":{}}]}
        """
        let events = try JSONDecoder().decode(SessionEventsResult.self, from: Data(eventsJSON.utf8))
        XCTAssertEqual(events.events?.count, 1)
        XCTAssertEqual(events.events?.first?.type, "message.delta")
        XCTAssertEqual(events.events?.first?.seq, 7)
        XCTAssertEqual(events.events?.first?.sessionID, "s1")
        XCTAssertEqual(events.latestSeq, 8)
        XCTAssertEqual(events.snapshotRequired, false)
        XCTAssertEqual(events.openRequests?.first?.id, "srq-1")
    }

    func testDecodeServerRequestsAndResults() throws {
        let approvalJSON = try XCTUnwrap(JSONValue(jsonString: """
        {"request_id":"req-1","command":"rm -rf build","description":"danger","choices":["once","session","always","deny"],"kind":"command","risk":{"level":"high"},"jobs":[{"job_id":"j1","kind":"cron"}],"tool_name":"bash"}
        """))
        let approval = try approvalJSON.decoded(ApprovalRequest.self)
        XCTAssertEqual(approval.requestID, "req-1")
        XCTAssertEqual(approval.choices?.count, 4)
        XCTAssertEqual(approval.kind, "command")
        XCTAssertEqual(approval.jobs?.first?.jobID, "j1")

        let clarifyJSON = try XCTUnwrap(JSONValue(jsonString: """
        {"questions":[{"qid":"q1","question":"pick","choices":["a","b"],"multi_select":false}]}
        """))
        let clarify = try clarifyJSON.decoded(ClarifyRequest.self)
        XCTAssertEqual(clarify.questions?.first?.qid, "q1")
        XCTAssertEqual(clarify.questions?.first?.multiSelect, false)

        let resultJSON = JSONValue(jsonString: "{\"status\":\"resolved\",\"prompt_id\":\"p1\"}")!
        let result = try resultJSON.decoded(PromptResponseResult.self)
        XCTAssertEqual(result.status, "resolved")
        XCTAssertEqual(result.promptID, "p1")

        let runtimeJSON = """
        {"instance_id":"i1","profile_id":"default","authority_epoch":1,"capabilities":["session-client-v1"],"session_create":{"sources":["gui"]}}
        """
        let runtime = try JSONDecoder().decode(RuntimeDescribeResult.self, from: Data(runtimeJSON.utf8))
        XCTAssertEqual(runtime.capabilities, ["session-client-v1"])
        XCTAssertEqual(runtime.profileID, "default")
    }
}
