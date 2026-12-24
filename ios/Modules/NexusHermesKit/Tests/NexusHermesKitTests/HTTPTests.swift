import XCTest
@testable import NexusHermesKit

private struct SimpleBody: Codable, Equatable {
    var name: String
}

final class HTTPTests: XCTestCase {
    private let baseURL = URL(string: "https://example.test/prefix")!

    func testURLBuildingAndQueryEncoding() throws {
        let client = HTTPClient(baseURL: baseURL, transport: MockHTTPTransport())
        let url = try client.makeURL(path: "api/auth/ws-ticket", query: ["b": "two words", "a": "1&2"])
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, "example.test")
        XCTAssertEqual(components.path, "/prefix/api/auth/ws-ticket")
        let items = components.queryItems ?? []
        XCTAssertEqual(items.map(\.name), ["a", "b"])
        XCTAssertEqual(items.first { $0.name == "a" }?.value, "1&2")
        XCTAssertEqual(items.first { $0.name == "b" }?.value, "two words")
    }

    func testBearerAndSessionTokenHeaders() async throws {
        let transport = MockHTTPTransport { _ in HTTPResponse(statusCode: 200, body: Data("{}".utf8)) }
        let bearer = HTTPClient(baseURL: baseURL, transport: transport, authProvider: { .bearer("abc") })
        _ = try await bearer.send(path: "api/thing")
        let bearerRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(bearerRequest.headers["Authorization"], "Bearer abc")
        XCTAssertNil(bearerRequest.headers["X-Hermes-Session-Token"])

        let session = HTTPClient(baseURL: baseURL, transport: transport, authProvider: { .sessionToken("session-xyz") })
        _ = try await session.send(path: "api/thing")
        let sessionRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(sessionRequest.headers["Authorization"], "Bearer session-xyz")
        XCTAssertEqual(sessionRequest.headers["X-Hermes-Session-Token"], "session-xyz")

        // 显式 auth 覆盖 authProvider；显式 .none 不携带任何凭据。
        _ = try await bearer.send(path: "api/public", auth: HTTPAuth.none)
        let publicRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertNil(publicRequest.headers["Authorization"])
    }

    func testPostPutDeleteJSONAndBodyEncoding() async throws {
        let transport = MockHTTPTransport { request in
            let body = Data("{\"name\":\"ok\"}".utf8)
            return HTTPResponse(statusCode: 200, body: body)
        }
        let client = HTTPClient(baseURL: baseURL, transport: transport)
        let response: SimpleBody = try await client.postJSON(SimpleBody.self, path: "api/echo", body: SimpleBody(name: "hello"), auth: HTTPAuth.none)
        XCTAssertEqual(response.name, "ok")
        let post = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(post.method, "POST")
        XCTAssertEqual(post.url.path, "/prefix/api/echo")
        XCTAssertEqual(post.headers["Content-Type"], "application/json")
        let decodedBody = try JSONDecoder().decode(SimpleBody.self, from: try XCTUnwrap(post.body))
        XCTAssertEqual(decodedBody.name, "hello")

        _ = try await client.putJSON(SimpleBody.self, path: "api/echo", body: SimpleBody(name: "put"), auth: HTTPAuth.none)
        XCTAssertEqual(transport.requests.last?.method, "PUT")
        _ = try await client.deleteJSON(SimpleBody.self, path: "api/echo", auth: HTTPAuth.none)
        XCTAssertEqual(transport.requests.last?.method, "DELETE")
    }

    func testErrorClassification() async throws {
        let cases: [(Int, String, [String: String], NexusHermesError)] = [
            (401, "{\"detail\":\"unauthenticated\"}", [:], .unauthorized("unauthenticated")),
            (403, "{\"error\":\"forbidden\"}", [:], .forbidden("forbidden")),
            (404, "{\"detail\":\"missing\"}", [:], .notFound("missing")),
            (409, "{\"detail\":\"conflict\"}", [:], .conflict("conflict")),
            (429, "{\"detail\":\"slow down\"}", ["Retry-After": "7"], .rateLimited(retryAfter: 7, message: "slow down")),
            (500, "{\"error\":{\"message\":\"boom\"}}", [:], .server(status: 500, message: "boom")),
            (503, "service unavailable", [:], .server(status: 503, message: "service unavailable")),
        ]
        for (status, body, headers, expected) in cases {
            let transport = MockHTTPTransport { _ in HTTPResponse(statusCode: status, headers: headers, body: Data(body.utf8)) }
            let client = HTTPClient(baseURL: baseURL, transport: transport)
            do {
                _ = try await client.send(path: "api/x")
                XCTFail("expected error for status \(status)")
            } catch let error as NexusHermesError {
                XCTAssertEqual(error, expected, "status \(status)")
                XCTAssertEqual(error.httpStatusCode, status)
            }
        }
    }

    func testTransportErrorsAndDecoding() async throws {
        let timeoutTransport = MockHTTPTransport { _ in throw URLError(.timedOut) }
        let timeoutClient = HTTPClient(baseURL: baseURL, transport: timeoutTransport)
        do {
            _ = try await timeoutClient.send(path: "api/x")
            XCTFail("expected timeout")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .timeout)
        }

        let offlineTransport = MockHTTPTransport { _ in throw URLError(.notConnectedToInternet) }
        let offlineClient = HTTPClient(baseURL: baseURL, transport: offlineTransport)
        do {
            _ = try await offlineClient.send(path: "api/x")
            XCTFail("expected network error")
        } catch let error as NexusHermesError {
            guard case .network = error else { return XCTFail("expected .network, got \(error)") }
        }

        let badJSON = MockHTTPTransport { _ in HTTPResponse(statusCode: 200, body: Data("not-json".utf8)) }
        let badClient = HTTPClient(baseURL: baseURL, transport: badJSON)
        do {
            let _: SimpleBody = try await badClient.getJSON(SimpleBody.self, path: "api/x")
            XCTFail("expected decoding error")
        } catch let error as NexusHermesError {
            guard case .decoding = error else { return XCTFail("expected .decoding, got \(error)") }
        }
    }

    func testCancellation() async throws {
        let transport = MockHTTPTransport { _ in
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return HTTPResponse(statusCode: 200, body: Data("{}".utf8))
        }
        let client = HTTPClient(baseURL: baseURL, transport: transport)
        let task = Task { try await client.send(path: "api/slow", timeout: 5) }
        try await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .cancelled)
        } catch is CancellationError {
            // 也接受裸 CancellationError（取决于取消发生时机）。
        }
    }

    func testMultipartUploadBody() async throws {
        let transport = MockHTTPTransport { _ in HTTPResponse(statusCode: 200, body: Data("{}".utf8)) }
        let client = HTTPClient(baseURL: baseURL, transport: transport, authProvider: { .bearer("tok") })
        let response = try await client.uploadMultipart(
            path: "api/upload",
            fieldName: "file",
            fileName: "bad\"name\r\n.txt",
            mimeType: "text/plain",
            data: Data("hello".utf8),
            fields: ["profile": "default"]
        )
        XCTAssertEqual(response.statusCode, 200)
        let request = try XCTUnwrap(transport.requests.last)
        let contentType = try XCTUnwrap(request.headers["Content-Type"])
        XCTAssertTrue(contentType.hasPrefix("multipart/form-data; boundary="))
        let boundary = String(contentType.dropFirst("multipart/form-data; boundary=".count))
        let body = try XCTUnwrap(request.body)
        let bodyText = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(bodyText.contains("--\(boundary)\r\n"))
        XCTAssertTrue(bodyText.contains("name=\"profile\"\r\n\r\ndefault\r\n"))
        XCTAssertTrue(bodyText.contains("name=\"file\"; filename=\"bad'name.txt\""))
        XCTAssertTrue(bodyText.contains("Content-Type: text/plain\r\n\r\nhello\r\n"))
        XCTAssertTrue(bodyText.hasSuffix("--\(boundary)--\r\n"))
        XCTAssertEqual(request.headers["Authorization"], "Bearer tok")
    }

    func testSSEParserCommentsMultiLineAndCRLF() {
        var parser = SSEParser()
        XCTAssertNil(parser.feed(line: ": keepalive"))
        XCTAssertNil(parser.feed(line: "event: message.delta"))
        XCTAssertNil(parser.feed(line: "id: 12"))
        XCTAssertNil(parser.feed(line: "data: {\"a\":1}"))
        XCTAssertNil(parser.feed(line: "data: {\"b\":2}"))
        let first = parser.feed(line: "")
        XCTAssertEqual(first?.id, "12")
        XCTAssertEqual(first?.event, "message.delta")
        XCTAssertEqual(first?.data, "{\"a\":1}\n{\"b\":2}")

        XCTAssertNil(parser.feed(line: "data: line1\r"))
        let second = parser.feed(line: "\r")
        XCTAssertEqual(second?.data, "line1")
        XCTAssertNil(parser.feed(line: ""))
    }

    func testSSEClientStreamsEventsOverMockTransport() async throws {
        let transport = MockHTTPTransport()
        transport.setStreamHandler { _ in
            AsyncThrowingStream { continuation in
                continuation.yield(": ping")
                continuation.yield("")
                continuation.yield("data: {\"type\":\"message.delta\",\"text\":\"你\"}")
                continuation.yield("")
                continuation.yield("data: {\"type\":\"done\",\"text\":\"你好\"}")
                continuation.yield("")
                continuation.finish()
            }
        }
        let client = HTTPClient(baseURL: baseURL, transport: transport, authProvider: { .bearer("t") })
        var events: [SSEEvent] = []
        for try await event in client.sse(path: "api/stream") {
            events.append(event)
        }
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0].data, "{\"type\":\"message.delta\",\"text\":\"你\"}")
        XCTAssertEqual(events[1].data, "{\"type\":\"done\",\"text\":\"你好\"}")
        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.headers["Accept"], "text/event-stream")
        XCTAssertEqual(request.headers["Authorization"], "Bearer t")
    }

    func testSSEClientThrowsWhenTransportDoesNotStream() async throws {
        final class NonStreamingTransport: HTTPTransport, @unchecked Sendable {
            func send(_ request: HTTPRequest) async throws -> HTTPResponse {
                HTTPResponse(statusCode: 200)
            }
        }
        let client = HTTPClient(baseURL: baseURL, transport: NonStreamingTransport())
        do {
            for try await _ in client.sse(path: "api/stream") {}
            XCTFail("expected unsupported streaming")
        } catch let error as NexusHermesError {
            guard case .unsupportedPlatform = error else { return XCTFail("expected .unsupportedPlatform, got \(error)") }
        }
    }
}
