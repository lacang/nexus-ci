import Foundation

/// Hermes Gateway REST 客户端：baseURL + Bearer/session token、JSON 编解码、错误分类、
/// multipart 上传与 SSE 流读取。与 `GatewayClient` 共享 `NexusHermesError`。
public struct HTTPClient: Sendable {
    public let baseURL: URL
    public let transport: any HTTPTransport
    public let defaultTimeout: TimeInterval
    public let defaultHeaders: [String: String]
    public let authProvider: (@Sendable () async throws -> HTTPAuth?)?

    public init(
        baseURL: URL,
        transport: any HTTPTransport = URLSessionHTTPTransport(),
        defaultTimeout: TimeInterval = 30,
        defaultHeaders: [String: String] = [:],
        authProvider: (@Sendable () async throws -> HTTPAuth?)? = nil
    ) {
        self.baseURL = baseURL
        self.transport = transport
        self.defaultTimeout = defaultTimeout
        self.defaultHeaders = defaultHeaders
        self.authProvider = authProvider
    }

    // MARK: - URL / 请求构造

    public func makeURL(path: String, query: [String: String] = [:]) throws -> URL {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw NexusHermesError.protocolViolation("Invalid base URL")
        }
        var basePath = components.path
        while basePath.hasSuffix("/") { basePath.removeLast() }
        var relative = path
        while relative.hasPrefix("/") { relative.removeFirst() }
        components.path = basePath + "/" + relative
        var items = components.queryItems ?? []
        for key in query.keys.sorted() {
            if let value = query[key] {
                items.append(URLQueryItem(name: key, value: value))
            }
        }
        components.queryItems = items.isEmpty ? nil : items
        guard let url = components.url else {
            throw NexusHermesError.protocolViolation("Cannot build HTTP URL")
        }
        return url
    }

    private func resolvedAuth(_ explicit: HTTPAuth?) async throws -> HTTPAuth {
        if let explicit { return explicit }
        if let provider = authProvider, let value = try await provider() {
            return value
        }
        return .none
    }

    private func makeRequest(
        path: String,
        method: String,
        query: [String: String],
        body: Data?,
        headers: [String: String],
        auth: HTTPAuth?,
        timeout: TimeInterval?,
        accept: String
    ) async throws -> HTTPRequest {
        let url = try makeURL(path: path, query: query)
        let effectiveAuth = try await resolvedAuth(auth)
        var allHeaders = defaultHeaders
        allHeaders["Accept"] = accept
        for (name, value) in effectiveAuth.headers {
            allHeaders[name] = value
        }
        if body != nil {
            allHeaders["Content-Type"] = "application/json"
        }
        for (name, value) in headers {
            allHeaders[name] = value
        }
        return HTTPRequest(
            method: method,
            url: url,
            headers: allHeaders,
            body: body,
            timeout: timeout ?? defaultTimeout
        )
    }

    // MARK: - 发送与错误分类

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        if Task.isCancelled { throw NexusHermesError.cancelled }
        do {
            let response = try await transport.send(request)
            if let error = Self.error(for: response) {
                throw error
            }
            return response
        } catch let error as NexusHermesError {
            throw error
        } catch {
            throw Self.mapTransportError(error)
        }
    }

    public func send(
        path: String,
        method: String = "GET",
        query: [String: String] = [:],
        body: Data? = nil,
        headers: [String: String] = [:],
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> HTTPResponse {
        let request = try await makeRequest(
            path: path,
            method: method,
            query: query,
            body: body,
            headers: headers,
            auth: auth,
            timeout: timeout,
            accept: "application/json"
        )
        return try await send(request)
    }

    // MARK: - JSON

    public func encodeJSON<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            return try encoder.encode(value)
        } catch {
            throw NexusHermesError.decoding("encode request body: \(error)")
        }
    }

    public func jsonValue(
        path: String,
        method: String = "GET",
        query: [String: String] = [:],
        body: Data? = nil,
        headers: [String: String] = [:],
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> JSONValue {
        let response = try await send(
            path: path,
            method: method,
            query: query,
            body: body,
            headers: headers,
            auth: auth,
            timeout: timeout
        )
        guard let value = JSONValue(data: response.body) else {
            throw NexusHermesError.decoding("response is not valid JSON")
        }
        return value
    }

    public func json<T: Decodable>(
        _ type: T.Type,
        path: String,
        method: String = "GET",
        query: [String: String] = [:],
        body: Data? = nil,
        headers: [String: String] = [:],
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> T {
        let response = try await send(
            path: path,
            method: method,
            query: query,
            body: body,
            headers: headers,
            auth: auth,
            timeout: timeout
        )
        do {
            return try JSONDecoder().decode(T.self, from: response.body)
        } catch {
            throw NexusHermesError.decoding("decode \(String(describing: T.self)): \(error)")
        }
    }

    public func getJSON<T: Decodable>(_ type: T.Type, path: String, query: [String: String] = [:], auth: HTTPAuth? = nil) async throws -> T {
        try await json(type, path: path, method: "GET", query: query, auth: auth)
    }

    public func postJSON<T: Decodable, Body: Encodable>(
        _ type: T.Type,
        path: String,
        body: Body,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> T {
        try await json(type, path: path, method: "POST", body: try encodeJSON(body), auth: auth, timeout: timeout)
    }

    public func putJSON<T: Decodable, Body: Encodable>(
        _ type: T.Type,
        path: String,
        body: Body,
        auth: HTTPAuth? = nil
    ) async throws -> T {
        try await json(type, path: path, method: "PUT", body: try encodeJSON(body), auth: auth)
    }

    public func deleteJSON<T: Decodable>(_ type: T.Type, path: String, auth: HTTPAuth? = nil) async throws -> T {
        try await json(type, path: path, method: "DELETE", auth: auth)
    }

    // MARK: - Multipart

    public func uploadMultipart(
        path: String,
        fieldName: String = "file",
        fileName: String,
        mimeType: String = "application/octet-stream",
        data: Data,
        fields: [String: String] = [:],
        headers: [String: String] = [:],
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> HTTPResponse {
        var form = MultipartFormData()
        for key in fields.keys.sorted() {
            if let value = fields[key] { form.addField(name: key, value: value) }
        }
        form.addFile(name: fieldName, fileName: fileName, mimeType: mimeType, data: data)
        let finalized = form.finalized()
        var allHeaders = headers
        allHeaders["Content-Type"] = finalized.contentType
        return try await send(
            path: path,
            method: "POST",
            body: finalized.body,
            headers: allHeaders,
            auth: auth,
            timeout: timeout
        )
    }

    // MARK: - SSE

    /// 读取 SSE 流；逐帧产出 `SSEEvent`。调用方取消迭代即取消底层请求。
    public func sse(
        path: String,
        method: String = "GET",
        query: [String: String] = [:],
        body: Data? = nil,
        headers: [String: String] = [:],
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) -> AsyncThrowingStream<SSEEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let streaming = transport as? any HTTPStreamingTransport else {
                        throw NexusHermesError.unsupportedPlatform("HTTP transport does not support streaming")
                    }
                    var sseHeaders = headers
                    sseHeaders["Accept"] = "text/event-stream"
                    sseHeaders["Cache-Control"] = "no-cache"
                    let request = try await makeRequest(
                        path: path,
                        method: method,
                        query: query,
                        body: body,
                        headers: sseHeaders,
                        auth: auth,
                        timeout: timeout,
                        accept: "text/event-stream"
                    )
                    var parser = SSEParser()
                    for try await line in streaming.streamLines(request) {
                        try Task.checkCancellation()
                        if let event = parser.feed(line: line) {
                            continuation.yield(event)
                        }
                    }
                    if let event = parser.finish() {
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch let error as NexusHermesError {
                    continuation.finish(throwing: error)
                } catch is CancellationError {
                    continuation.finish(throwing: NexusHermesError.cancelled)
                } catch {
                    continuation.finish(throwing: Self.mapTransportError(error))
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    // MARK: - 错误映射

    public static func error(for response: HTTPResponse) -> NexusHermesError? {
        guard response.statusCode >= 400 else { return nil }
        let message = errorMessage(from: response.body)
        switch response.statusCode {
        case 401: return .unauthorized(message)
        case 403: return .forbidden(message)
        case 404: return .notFound(message)
        case 409: return .conflict(message)
        case 429:
            let retryAfter = response.header("retry-after").flatMap(TimeInterval.init)
            return .rateLimited(retryAfter: retryAfter, message: message)
        default:
            return .server(status: response.statusCode, message: message)
        }
    }

    public static func errorMessage(from data: Data) -> String? {
        if let value = JSONValue(data: data) {
            if let detail = value["detail"]?.stringValue, !detail.isEmpty { return detail }
            if let message = value["message"]?.stringValue, !message.isEmpty { return message }
            if let error = value["error"] {
                if let text = error.stringValue, !text.isEmpty { return text }
                if let text = error["message"]?.stringValue, !text.isEmpty { return text }
                if let code = error["code"]?.stringValue, !code.isEmpty { return code }
            }
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
        return String(text.prefix(200))
    }

    public static func mapTransportError(_ error: Error) -> NexusHermesError {
        if let error = error as? NexusHermesError { return error }
        if error is CancellationError { return .cancelled }
        if let decoding = error as? DecodingError {
            return .decoding(String(describing: decoding))
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled: return .cancelled
            case .timedOut: return .timeout
            default: return .network(urlError.localizedDescription)
            }
        }
        return .network((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
    }
}
