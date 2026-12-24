import Foundation
import XCTest
@testable import NexusHermesKit

func gatewayEvent(
    _ type: String,
    sessionID: String? = nil,
    seq: Int? = nil,
    payload: JSONValue = .object([:]),
    extra: [String: JSONValue] = [:]
) -> GatewayEvent {
    var params = extra
    params["type"] = .string(type)
    if let sessionID { params["session_id"] = .string(sessionID) }
    if let seq { params["seq"] = .int(seq) }
    params["payload"] = payload
    return GatewayEvent(params: .object(params))!
}

func readyEvent(
    resumedHandshake: Bool? = nil,
    heartbeat: Bool? = nil,
    sessionAuthority: Bool? = nil,
    replayEpoch: String? = nil
) -> GatewayEvent {
    var payload: [String: JSONValue] = [:]
    if let resumedHandshake { payload["resumed_handshake"] = .bool(resumedHandshake) }
    if let heartbeat { payload["heartbeat"] = .bool(heartbeat) }
    if let sessionAuthority { payload["session_authority"] = .bool(sessionAuthority) }
    if let replayEpoch { payload["replay_epoch"] = .string(replayEpoch) }
    return gatewayEvent("gateway.ready", payload: .object(payload))
}

func eventNotificationLine(_ event: GatewayEvent) throws -> String {
    let object = JSONValue.object([
        "jsonrpc": .string("2.0"),
        "method": .string("event"),
        "params": event.raw,
    ])
    return try object.encodedString() + "\n"
}

func pushEvent(_ event: GatewayEvent, to socket: FakeSocket) async {
    if let line = try? eventNotificationLine(event) {
        await socket.pushText(line)
    }
}

func rpcResult(_ request: JSONRPCRequest, _ result: JSONValue) -> JSONRPCResponse {
    JSONRPCResponse(id: request.id, result: result)
}

func rpcError(_ request: JSONRPCRequest, code: Int = -32601, message: String = "Method not found") -> JSONRPCResponse {
    JSONRPCResponse(id: request.id, error: JSONRPCError(code: code, message: message))
}

func waitUntilAsync(
    timeout: TimeInterval = 10.0,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ condition: @escaping @Sendable () async -> Bool
) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    XCTFail("condition not met within \(timeout)s", file: file, line: line)
    return false
}

final class RequestRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [JSONRPCRequest] = []
    func append(_ request: JSONRPCRequest) {
        lock.lock(); items.append(request); lock.unlock()
    }
    var requests: [JSONRPCRequest] {
        lock.lock(); defer { lock.unlock() }
        return items
    }
    func methods() -> [String] { requests.map(\.method) }
    func requests(method: String) -> [JSONRPCRequest] { requests.filter { $0.method == method } }
}

/// 从 FakeSocket 读取客户端发出的 JSON-RPC 请求并按 handler 自动回复；用于 HermesClient 编排测试。
final class FakeGatewayResponder: @unchecked Sendable {
    typealias Handler = @Sendable (JSONRPCRequest) async -> JSONRPCResponse?

    private let socket: FakeSocket
    private let recorder = RequestRecorder()
    private let handler: Handler
    private var task: Task<Void, Never>?
    private var consumed = 0

    init(socket: FakeSocket, handler: @escaping Handler) {
        self.socket = socket
        self.handler = handler
    }

    var requests: [JSONRPCRequest] { recorder.requests }
    func requests(method: String) -> [JSONRPCRequest] { recorder.requests(method: method) }
    func methods() -> [String] { recorder.methods() }

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                let frames = await self.socket.frames()
                while self.consumed < frames.count {
                    let line = frames[self.consumed]
                    self.consumed += 1
                    guard case .request(let request)? = try? JSONRPCCodec.decodeInbound(line: line) else { continue }
                    self.recorder.append(request)
                    if let response = await self.handler(request) {
                        if let responseLine = try? JSONRPCCodec.encodeLine(response) {
                            await self.socket.pushText(responseLine)
                        }
                    }
                }
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    deinit { task?.cancel() }
}
