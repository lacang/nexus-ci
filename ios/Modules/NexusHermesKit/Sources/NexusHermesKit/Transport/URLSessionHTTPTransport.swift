import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// URLSession 实现：普通请求用 `data(for:)`，SSE 流复用同一个 URLSession，
/// 通过 task identifier 把回调路由到各自的 `SSEStreamDelegate`。
/// 不再为每条 SSE 流新建/销毁 URLSession，保留连接/TLS 复用。
public final class URLSessionHTTPTransport: HTTPTransport, HTTPStreamingTransport, @unchecked Sendable {
    public let session: URLSession

    /// Shared session used by `streamLines`; exposed for configuration/tests.
    public var streamSession: URLSession { SSESessionHolder.shared.session }

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        if Task.isCancelled { throw NexusHermesError.cancelled }
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        urlRequest.httpBody = request.body
        if let timeout = request.timeout {
            urlRequest.timeoutInterval = timeout
        }
        do {
            let (data, response) = try await session.data(for: urlRequest)
            guard let http = response as? HTTPURLResponse else {
                throw NexusHermesError.protocolViolation("Non-HTTP response")
            }
            var headers: [String: String] = [:]
            for (key, value) in http.allHeaderFields {
                headers[String(describing: key)] = String(describing: value)
            }
            return HTTPResponse(statusCode: http.statusCode, headers: headers, body: data)
        } catch let error as NexusHermesError {
            throw error
        } catch {
            throw HTTPClient.mapTransportError(error)
        }
    }

    public func streamLines(_ request: HTTPRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let holder = SSESessionHolder.shared
            let delegate = SSEStreamDelegate(continuation: continuation)
            var urlRequest = URLRequest(url: request.url)
            urlRequest.httpMethod = request.method
            for (name, value) in request.headers {
                urlRequest.setValue(value, forHTTPHeaderField: name)
            }
            urlRequest.httpBody = request.body
            if let timeout = request.timeout {
                urlRequest.timeoutInterval = timeout
            }
            let task = holder.session.dataTask(with: urlRequest)
            holder.delegate.register(delegate, for: task.taskIdentifier)
            continuation.onTermination = { [weak holder, weak delegate] _ in
                task.cancel()
                if let delegate {
                    holder?.delegate.unregister(taskIdentifier: task.taskIdentifier, delegate: delegate)
                }
            }
            task.resume()
        }
    }
}

/// Owns the single long-lived streaming URLSession and its delegate router.
private final class SSESessionHolder: @unchecked Sendable {
    static let shared = SSESessionHolder()
    let delegate: SSESessionDelegate
    let session: URLSession

    private init() {
        let delegate = SSESessionDelegate()
        let configuration = URLSessionConfiguration.default
        configuration.httpMaximumConnectionsPerHost = 5
        #if canImport(Darwin)
        configuration.waitsForConnectivity = true
        #endif
        self.delegate = delegate
        self.session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }
}

/// Routes URLSession delegate callbacks to per-task stream delegates. The session
/// is shared and never invalidated when one stream is cancelled.
private final class SSESessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private var delegates: [Int: SSEStreamDelegate] = [:]
    private let lock = NSLock()

    func register(_ delegate: SSEStreamDelegate, for taskIdentifier: Int) {
        lock.lock()
        delegates[taskIdentifier] = delegate
        lock.unlock()
    }

    func unregister(taskIdentifier: Int, delegate: SSEStreamDelegate? = nil) {
        lock.lock()
        if let delegate, delegates[taskIdentifier] !== delegate {
            lock.unlock()
            return
        }
        delegates.removeValue(forKey: taskIdentifier)
        lock.unlock()
    }

    private func take(_ taskIdentifier: Int) -> SSEStreamDelegate? {
        lock.lock()
        let delegate = delegates[taskIdentifier]
        lock.unlock()
        return delegate
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        take(dataTask.taskIdentifier)?.receive(response: response)
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        take(dataTask.taskIdentifier)?.receive(data: data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let identifier = task.taskIdentifier
        let delegate = take(identifier)
        delegate?.complete(error: error)
        unregister(taskIdentifier: identifier)
    }
}

private final class SSEStreamDelegate: @unchecked Sendable {
    let continuation: AsyncThrowingStream<String, Error>.Continuation
    private var statusCode = 0
    private var headers: [String: String] = [:]
    private var errorBody = Data()
    private var buffer = Data()
    private var finished = false

    init(continuation: AsyncThrowingStream<String, Error>.Continuation) {
        self.continuation = continuation
    }

    func receive(response: URLResponse) {
        if let http = response as? HTTPURLResponse {
            statusCode = http.statusCode
            var normalized: [String: String] = [:]
            for (key, value) in http.allHeaderFields {
                normalized[String(describing: key)] = String(describing: value)
            }
            headers = normalized
        }
    }

    func receive(data: Data) {
        guard !finished else { return }
        if statusCode >= 400 {
            errorBody.append(data)
            return
        }
        buffer.append(data)
        emitCompleteLines()
    }

    func complete(error: Error?) {
        guard !finished else { return }
        finished = true
        if let error {
            if (error as? URLError)?.code == .cancelled {
                continuation.finish(throwing: NexusHermesError.cancelled)
            } else {
                continuation.finish(throwing: HTTPClient.mapTransportError(error))
            }
            return
        }
        if statusCode >= 400 {
            let response = HTTPResponse(statusCode: statusCode, headers: headers, body: errorBody)
            continuation.finish(throwing: HTTPClient.error(for: response) ?? NexusHermesError.server(status: statusCode, message: HTTPClient.errorMessage(from: errorBody)))
            return
        }
        if !buffer.isEmpty, let remaining = String(data: buffer, encoding: .utf8), !remaining.isEmpty {
            continuation.yield(remaining)
            buffer.removeAll()
        }
        continuation.finish()
    }

    private func emitCompleteLines() {
        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
            var lineData = buffer.subdata(in: buffer.startIndex..<newlineIndex)
            if lineData.last == 0x0D { lineData.removeLast() }
            buffer.removeSubrange(buffer.startIndex...newlineIndex)
            if let line = String(data: lineData, encoding: .utf8) {
                continuation.yield(line)
            }
        }
    }
}
