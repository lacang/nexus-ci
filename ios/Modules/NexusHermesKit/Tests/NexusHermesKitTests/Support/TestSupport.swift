import Foundation
import XCTest
@testable import NexusHermesKit

// MARK: - HTTP 测试替身

final class MockHTTPTransport: HTTPTransport, HTTPStreamingTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [HTTPRequest] = []
    private var handler: (@Sendable (HTTPRequest) async throws -> HTTPResponse)?
    private var streamHandler: (@Sendable (HTTPRequest) -> AsyncThrowingStream<String, Error>)?

    init(handler: (@Sendable (HTTPRequest) async throws -> HTTPResponse)? = nil) {
        self.handler = handler
    }

    func setHandler(_ handler: @escaping @Sendable (HTTPRequest) async throws -> HTTPResponse) {
        lock.lock()
        self.handler = handler
        lock.unlock()
    }

    func setStreamHandler(_ handler: @escaping @Sendable (HTTPRequest) -> AsyncThrowingStream<String, Error>) {
        lock.lock()
        self.streamHandler = handler
        lock.unlock()
    }

    var requests: [HTTPRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        lock.lock()
        recorded.append(request)
        let current = handler
        lock.unlock()
        guard let current else {
            throw NexusHermesError.network("mock transport has no handler")
        }
        return try await current(request)
    }

    func streamLines(_ request: HTTPRequest) -> AsyncThrowingStream<String, Error> {
        lock.lock()
        recorded.append(request)
        let current = streamHandler
        lock.unlock()
        guard let current else {
            return AsyncThrowingStream { continuation in
                continuation.finish(throwing: NexusHermesError.network("mock transport has no stream handler"))
            }
        }
        return current(request)
    }
}

// MARK: - WebSocket 测试替身

actor FakeSocket: GatewaySocket {
    private var incoming: [WebSocketFrame] = []
    private var waiters: [CheckedContinuation<WebSocketFrame, Error>] = []
    private var sentFrames: [String] = []
    private var closed = false

    func send(_ text: String) async throws {
        guard !closed else { throw NexusHermesError.notConnected }
        sentFrames.append(text)
    }

    func receive() async throws -> WebSocketFrame {
        if !incoming.isEmpty {
            return incoming.removeFirst()
        }
        if closed {
            throw NexusHermesError.cancelled
        }
        return try await withCheckedThrowingContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func close() async {
        closed = true
        let pendingWaiters = waiters
        waiters.removeAll()
        for waiter in pendingWaiters {
            waiter.resume(throwing: NexusHermesError.cancelled)
        }
    }

    func push(_ frame: WebSocketFrame) {
        if !waiters.isEmpty {
            let waiter = waiters.removeFirst()
            waiter.resume(returning: frame)
        } else {
            incoming.append(frame)
        }
    }

    func pushText(_ text: String) {
        push(.text(text))
    }

    func frames() -> [String] {
        sentFrames
    }

    func waitForSent(count: Int, timeout: TimeInterval = 2.0) async throws -> [String] {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if sentFrames.count >= count { return sentFrames }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        throw NSError(domain: "FakeSocket", code: 1, userInfo: [NSLocalizedDescriptionKey: "timed out waiting for \(count) sent frames, got \(sentFrames.count)"])
    }
}

final class FakeWebSocketEngine: WebSocketEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var requestLog: [WebSocketConnectRequest] = []
    private var connectResults: [Result<any GatewaySocket, Error>] = []
    private var defaultSocket: FakeSocket?

    init(socket: FakeSocket? = nil) {
        self.defaultSocket = socket
    }

    func enqueue(_ socket: FakeSocket) {
        lock.lock()
        connectResults.append(.success(socket))
        lock.unlock()
    }

    func enqueueFailure(_ error: Error = NexusHermesError.network("synthetic connect failure")) {
        lock.lock()
        connectResults.append(.failure(error))
        lock.unlock()
    }

    var requests: [WebSocketConnectRequest] {
        lock.lock()
        defer { lock.unlock() }
        return requestLog
    }

    var connectCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return requestLog.count
    }

    func connect(_ request: WebSocketConnectRequest) async throws -> any GatewaySocket {
        lock.lock()
        requestLog.append(request)
        let result: Result<any GatewaySocket, Error>
        if !connectResults.isEmpty {
            result = connectResults.removeFirst()
        } else if let defaultSocket {
            result = .success(defaultSocket)
        } else {
            result = .failure(NexusHermesError.network("no fake socket configured"))
        }
        lock.unlock()
        return try result.get()
    }
}

// MARK: - 测试辅助

func makeTemporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-hermeskit-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

extension XCTestCase {
    func waitUntil(_ condition: @escaping () -> Bool, timeout: TimeInterval = 2.0, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("condition not met within \(timeout)s", file: file, line: line)
    }
}
