import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 生产 WebSocket 实现：基于 `URLSessionWebSocketTask`（iOS/macOS 及 Swift 6.1.2 Linux 均可用）。
///
/// Linux 注意：corelibs 默认发送 `Connection: keep-alive`，严格 WebSocket 服务端会拒绝；
/// 这里在 Linux 上显式覆盖为 `Connection: Upgrade`。wss/子协议/大帧仍以系统实现为准。
public final class URLSessionWebSocketEngine: WebSocketEngine, @unchecked Sendable {
    public let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func connect(_ request: WebSocketConnectRequest) async throws -> any GatewaySocket {
        var urlRequest = URLRequest(url: request.url)
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        #if os(Linux)
        // Linux FoundationNetworking 默认 Connection: keep-alive；RFC 6455 升级必须为 Upgrade。
        urlRequest.setValue("Upgrade", forHTTPHeaderField: "Connection")
        #endif
        if !request.subprotocols.isEmpty {
            urlRequest.setValue(request.subprotocols.joined(separator: ", "), forHTTPHeaderField: "Sec-WebSocket-Protocol")
        }
        let task = session.webSocketTask(with: urlRequest)
        task.resume()
        return URLSessionWebSocketAdapter(task: task)
    }
}

final class URLSessionWebSocketAdapter: GatewaySocket, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    init(task: URLSessionWebSocketTask) {
        self.task = task
    }

    func send(_ text: String) async throws {
        do {
            try await task.send(.string(text))
        } catch let error as NexusHermesError {
            throw error
        } catch {
            throw NexusHermesError.network("websocket send failed")
        }
    }

    func receive() async throws -> WebSocketFrame {
        do {
            let message = try await task.receive()
            switch message {
            case .string(let text):
                return .text(text)
            case .data(let data):
                return .binary(data)
            @unknown default:
                throw NexusHermesError.protocolViolation("unsupported websocket message")
            }
        } catch let error as NexusHermesError {
            throw error
        } catch {
            if let urlError = error as? URLError, urlError.code == .cancelled {
                throw NexusHermesError.cancelled
            }
            throw NexusHermesError.network("websocket receive failed")
        }
    }

    func close() async {
        #if os(Linux)
        // Linux corelibs 在 receive 回调活跃时立刻 cancel 可能触发 libcurl multi 递归调用；
        // 延后一小段时间再 cancel，避免崩溃同时仍释放连接。
        let task = self.task
        Task.detached {
            try? await Task.sleep(nanoseconds: 100_000_000)
            task.cancel()
        }
        #else
        task.cancel(with: .normalClosure, reason: nil)
        #endif
    }
}
