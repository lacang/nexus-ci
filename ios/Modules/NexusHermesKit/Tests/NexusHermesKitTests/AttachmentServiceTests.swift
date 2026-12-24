import XCTest
@testable import NexusHermesKit

final class AttachmentServiceTests: XCTestCase {
    private let baseURL = URL(string: "https://example.test/prefix")!

    private func makeClient(
        _ transport: MockHTTPTransport,
        auth: HTTPAuth? = .bearer("test-token")
    ) -> HTTPClient {
        if let auth = auth {
            return HTTPClient(baseURL: baseURL, transport: transport, authProvider: { auth })
        }
        return HTTPClient(baseURL: baseURL, transport: transport)
    }

    private func jsonBody(_ request: HTTPRequest) throws -> [String: Any] {
        let data = try XCTUnwrap(request.body)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func multipartBoundary(_ request: HTTPRequest) throws -> String {
        let contentType = try XCTUnwrap(request.headers["Content-Type"])
        let prefix = "multipart/form-data; boundary="
        XCTAssertTrue(contentType.hasPrefix(prefix))
        return String(contentType.dropFirst(prefix.count))
    }

    private func assertServerError<T>(
        _ expression: @autoclosure () throws -> T,
        status: Int,
        messageContains: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            guard let hermes = error as? NexusHermesError,
                  case .server(let code, let message) = hermes else {
                XCTFail("expected .server(\(status)), got \(error)", file: file, line: line)
                return
            }
            XCTAssertEqual(code, status, file: file, line: line)
            XCTAssertTrue((message ?? "").contains(messageContains), "message=\(message ?? "nil")", file: file, line: line)
        }
    }

    // MARK: 常量与本地大小校验

    func testLimitsAndLocalSizeValidation() {
        XCTAssertEqual(AttachmentLimits.chatFileMaxBytes, 16 * 1024 * 1024)
        XCTAssertEqual(AttachmentLimits.chatImageMaxBytes, 25 * 1024 * 1024)
        XCTAssertEqual(AttachmentLimits.chatMediaMaxBytes, 64 * 1024 * 1024)
        XCTAssertEqual(AttachmentLimits.managedFileMaxBytes, 100 * 1024 * 1024)
        XCTAssertEqual(AttachmentLimits.webSocketImageMaxBytes, 25 * 1024 * 1024)
        XCTAssertEqual(AttachmentLimits.webSocketMediaMaxBytes, 64 * 1024 * 1024)
        XCTAssertEqual(AttachmentLimits.chatFileBodyMaxBytes, 16 * 1024 * 1024 + 64 * 1024)
        XCTAssertEqual(
            AttachmentLimits.chatImageBodyMaxBytes,
            4 * ((25 * 1024 * 1024 + 2) / 3) + 64 * 1024
        )
        XCTAssertTrue(AttachmentLimits.imageExtensions.contains(".png"))
        XCTAssertTrue(AttachmentLimits.audioExtensions.contains(".mp3"))
        XCTAssertTrue(AttachmentLimits.videoExtensions.contains(".mp4"))
        XCTAssertEqual(AttachmentLimits.mediaMIMEType(for: "clip.mp3"), "audio/mpeg")
        XCTAssertEqual(AttachmentLimits.mediaMIMEType(for: "clip.aiff"), "audio/aiff")
        XCTAssertEqual(AttachmentLimits.mediaMIMEType(for: "clip.flv"), "video/flv")
        XCTAssertNil(AttachmentLimits.mediaMIMEType(for: "clip.txt"))

        XCTAssertNoThrow(try AttachmentLimits.validateChatFile(byteCount: AttachmentLimits.chatFileMaxBytes))
        assertServerError(
            try AttachmentLimits.validateChatFile(byteCount: AttachmentLimits.chatFileMaxBytes + 1),
            status: 413,
            messageContains: "16 MiB"
        )
        XCTAssertNoThrow(try AttachmentLimits.validateChatImage(byteCount: AttachmentLimits.chatImageMaxBytes))
        assertServerError(
            try AttachmentLimits.validateChatImage(byteCount: AttachmentLimits.chatImageMaxBytes + 1),
            status: 413,
            messageContains: "25 MB"
        )
        XCTAssertNoThrow(try AttachmentLimits.validateChatMedia(byteCount: AttachmentLimits.chatMediaMaxBytes))
        assertServerError(
            try AttachmentLimits.validateChatMedia(byteCount: AttachmentLimits.chatMediaMaxBytes + 1),
            status: 413,
            messageContains: "64 MB"
        )
        XCTAssertNoThrow(try AttachmentLimits.validateManagedFile(byteCount: AttachmentLimits.managedFileMaxBytes))
        assertServerError(
            try AttachmentLimits.validateManagedFile(byteCount: AttachmentLimits.managedFileMaxBytes + 1),
            status: 413,
            messageContains: "File is too large"
        )
        XCTAssertNoThrow(try AttachmentLimits.validateWebSocketImage(byteCount: AttachmentLimits.webSocketImageMaxBytes))
        assertServerError(
            try AttachmentLimits.validateWebSocketImage(byteCount: AttachmentLimits.webSocketImageMaxBytes + 1),
            status: 413,
            messageContains: "25 MB"
        )
        XCTAssertNoThrow(try AttachmentLimits.validateWebSocketMedia(byteCount: AttachmentLimits.webSocketMediaMaxBytes))
        assertServerError(
            try AttachmentLimits.validateWebSocketMedia(byteCount: AttachmentLimits.webSocketMediaMaxBytes + 1),
            status: 413,
            messageContains: "64 MB"
        )
    }

    func testOversizedUploadIsRejectedBeforeNetwork() async throws {
        let transport = MockHTTPTransport { _ in
            XCTFail("transport must not be called for oversized upload")
            return HTTPResponse(statusCode: 200, body: Data("{}".utf8))
        }
        let service = HermesAttachmentService(http: makeClient(transport))
        do {
            _ = try await service.uploadChatFile(data: Data(count: AttachmentLimits.chatFileMaxBytes + 1))
            XCTFail("expected 413")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error.httpStatusCode, 413)
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    // MARK: chat/file-upload

    func testChatFileUploadMultipartAndProfileQuery() async throws {
        let responseJSON = """
        {"ok":true,"path":"/home/u/.hermes/uploads/web-abc-report.txt","size":11,"staged_upload":{"install_id":"install-1","path":"/home/u/.hermes/uploads/web-abc-report.txt","profile_home":"/home/u/.hermes"}}
        """
        let transport = MockHTTPTransport { _ in
            HTTPResponse(statusCode: 200, body: Data(responseJSON.utf8))
        }
        let service = HermesAttachmentService(http: makeClient(transport))
        let result = try await service.uploadChatFile(
            data: Data("hello world".utf8),
            fileName: "report.txt",
            mimeType: "text/plain",
            profile: "work"
        )
        XCTAssertEqual(result.ok, true)
        XCTAssertEqual(result.path, "/home/u/.hermes/uploads/web-abc-report.txt")
        XCTAssertEqual(result.size, 11)
        XCTAssertEqual(result.stagedUpload?.installID, "install-1")
        XCTAssertEqual(result.stagedUpload?.profileHome, "/home/u/.hermes")

        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.path, "/prefix/api/chat/file-upload")
        XCTAssertEqual(request.url.query, "profile=work")
        XCTAssertEqual(request.headers["Authorization"], "Bearer test-token")
        let boundary = try multipartBoundary(request)
        let bodyText = String(decoding: try XCTUnwrap(request.body), as: UTF8.self)
        XCTAssertTrue(bodyText.contains("--\(boundary)\r\n"))
        XCTAssertTrue(bodyText.contains("Content-Disposition: form-data; name=\"file\"; filename=\"report.txt\""))
        XCTAssertTrue(bodyText.contains("Content-Type: text/plain\r\n\r\nhello world\r\n"))
        XCTAssertTrue(bodyText.hasSuffix("--\(boundary)--\r\n"))
        XCTAssertFalse(bodyText.contains("Content-Type: application/json"))
    }

    // MARK: chat/image-upload

    func testChatImageUploadJSONAndValidation() async throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x01])
        let dataURL = "data:image/png;base64,\(png.base64EncodedString())"
        let responseJSON = """
        {"ok":true,"path":"/home/u/.hermes/images/dashboard_x_shot.png","name":"dashboard_x_shot.png","bytes":10,"mime_type":"image/png"}
        """
        let transport = MockHTTPTransport { _ in
            HTTPResponse(statusCode: 200, body: Data(responseJSON.utf8))
        }
        let service = HermesAttachmentService(http: makeClient(transport))
        let result = try await service.uploadChatImage(
            dataURL: dataURL,
            filename: "shot.png",
            profile: "work"
        )
        XCTAssertEqual(result.path, "/home/u/.hermes/images/dashboard_x_shot.png")
        XCTAssertEqual(result.name, "dashboard_x_shot.png")
        XCTAssertEqual(result.bytes, 10)
        XCTAssertEqual(result.mimeType, "image/png")

        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.path, "/prefix/api/chat/image-upload")
        XCTAssertEqual(request.url.query, "profile=work")
        XCTAssertEqual(request.headers["Authorization"], "Bearer test-token")
        XCTAssertEqual(request.headers["Content-Type"], "application/json")
        let body = try jsonBody(request)
        XCTAssertEqual(body["filename"] as? String, "shot.png")
        XCTAssertEqual(body["data_url"] as? String, dataURL)

        assertServerError(
            try AttachmentLimits.validatedImageDataURL("not-a-data-url"),
            status: 400,
            messageContains: "must be a data URL"
        )
        assertServerError(
            try AttachmentLimits.validatedImageDataURL("data:image/png,AAAA"),
            status: 400,
            messageContains: "base64"
        )
        assertServerError(
            try AttachmentLimits.validatedImageDataURL("data:image/png;base64,!!!!"),
            status: 400,
            messageContains: "not valid base64"
        )
        assertServerError(
            try AttachmentLimits.validatedImageDataURL("data:text/plain;base64,AAAA"),
            status: 400,
            messageContains: "must be an image"
        )
        assertServerError(
            try AttachmentLimits.validatedImageDataURL("data:image/png;base64,AAAA"),
            status: 400,
            messageContains: "Unsupported image type"
        )
        assertServerError(
            try AttachmentLimits.validateChatImage(byteCount: AttachmentLimits.chatImageMaxBytes + 1),
            status: 413,
            messageContains: "25 MB"
        )
        // HEIC/AVIF magic 允许（服务端负责转码）。
        let heic = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63, 0x00, 0x00])
        XCTAssertEqual(AttachmentLimits.detectedImageExtension(heic), ".heic")
        XCTAssertNoThrow(try AttachmentLimits.validatedImageDataURL("data:image/heic;base64,\(heic.base64EncodedString())"))
    }

    // MARK: chat/media-upload

    func testChatMediaUploadAndValidation() async throws {
        let data = Data("fake-mp3-content".utf8)
        let responseJSON = """
        {"ok":true,"path":"/home/u/.hermes/images/dashboard_x_clip.mp3","name":"dashboard_x_clip.mp3","bytes":16,"mime_type":"audio/mpeg"}
        """
        let transport = MockHTTPTransport { _ in
            HTTPResponse(statusCode: 200, body: Data(responseJSON.utf8))
        }
        let service = HermesAttachmentService(http: makeClient(transport))
        let result = try await service.uploadChatMedia(data: data, filename: "clip.mp3", profile: "work")
        XCTAssertEqual(result.path, "/home/u/.hermes/images/dashboard_x_clip.mp3")
        XCTAssertEqual(result.mimeType, "audio/mpeg")
        XCTAssertEqual(result.bytes, 16)

        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url.path, "/prefix/api/chat/media-upload")
        XCTAssertEqual(request.url.query, "profile=work")
        let body = try jsonBody(request)
        XCTAssertEqual(body["filename"] as? String, "clip.mp3")
        let sentDataURL = try XCTUnwrap(body["data_url"] as? String)
        XCTAssertTrue(sentDataURL.hasPrefix("data:audio/mpeg;base64,"))
        XCTAssertEqual(Data(base64Encoded: String(sentDataURL.dropFirst("data:audio/mpeg;base64,".count))), data)

        assertServerError(
            try AttachmentLimits.validatedMediaDataURL("data:audio/mpeg;base64,AAAA", filename: "clip.txt"),
            status: 400,
            messageContains: "Unsupported audio or video type"
        )
        assertServerError(
            try AttachmentLimits.validateChatMedia(byteCount: AttachmentLimits.chatMediaMaxBytes + 1),
            status: 413,
            messageContains: "64 MB"
        )
    }

    // MARK: managed /api/files/upload & upload-stream

    func testManagedFileUploadJSONAndUploadStream() async throws {
        let responseJSON = """
        {"ok":true,"entry":{"name":"out.bin","path":"/home/u/out.bin","is_directory":false,"size":5,"mtime":1760000000.5,"mime_type":"application/octet-stream"},"path":"/home/u/out.bin","root":"/home/u","locked_root":"/home/u","can_change_path":false}
        """
        let transport = MockHTTPTransport { _ in
            HTTPResponse(statusCode: 200, body: Data(responseJSON.utf8))
        }
        let service = HermesAttachmentService(http: makeClient(transport))
        let jsonResult = try await service.uploadManagedFile(
            path: "/home/u/out.bin",
            data: Data([1, 2, 3, 4, 5]),
            overwrite: false
        )
        XCTAssertEqual(jsonResult.ok, true)
        XCTAssertEqual(jsonResult.entry?.name, "out.bin")
        XCTAssertEqual(jsonResult.entry?.size, 5)
        XCTAssertEqual(jsonResult.root, "/home/u")
        XCTAssertEqual(jsonResult.lockedRoot, "/home/u")
        XCTAssertEqual(jsonResult.canChangePath, false)

        let jsonRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(jsonRequest.method, "POST")
        XCTAssertEqual(jsonRequest.url.path, "/prefix/api/files/upload")
        XCTAssertEqual(jsonRequest.headers["Authorization"], "Bearer test-token")
        let jsonBody = try jsonBody(jsonRequest)
        XCTAssertEqual(jsonBody["path"] as? String, "/home/u/out.bin")
        XCTAssertEqual(jsonBody["overwrite"] as? Bool, false)
        let dataURL = try XCTUnwrap(jsonBody["data_url"] as? String)
        XCTAssertTrue(dataURL.hasPrefix("data:application/octet-stream;base64,"))

        // upload-stream：multipart file + path + overwrite
        let streamResult = try await service.uploadManagedFileStream(
            path: "/home/u/out.bin",
            data: Data("abc".utf8),
            fileName: "out.bin",
            mimeType: "text/plain",
            overwrite: false
        )
        XCTAssertEqual(streamResult.path, "/home/u/out.bin")
        let streamRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(streamRequest.method, "POST")
        XCTAssertEqual(streamRequest.url.path, "/prefix/api/files/upload-stream")
        let boundary = try multipartBoundary(streamRequest)
        let bodyText = String(decoding: try XCTUnwrap(streamRequest.body), as: UTF8.self)
        XCTAssertTrue(bodyText.contains("name=\"path\"\r\n\r\n/home/u/out.bin\r\n"))
        XCTAssertTrue(bodyText.contains("name=\"overwrite\"\r\n\r\nfalse\r\n"))
        XCTAssertTrue(bodyText.contains("name=\"file\"; filename=\"out.bin\""))
        XCTAssertTrue(bodyText.contains("Content-Type: text/plain\r\n\r\nabc\r\n"))
        XCTAssertTrue(bodyText.hasSuffix("--\(boundary)--\r\n"))

        // 409 / 413 分类
        let conflictTransport = MockHTTPTransport { _ in
            HTTPResponse(statusCode: 409, body: Data("{\"detail\":\"File already exists\"}".utf8))
        }
        let conflictService = HermesAttachmentService(http: makeClient(conflictTransport))
        do {
            _ = try await conflictService.uploadManagedFile(path: "/home/u/out.bin", data: Data("x".utf8))
            XCTFail("expected conflict")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .conflict("File already exists"))
        }

        let tooLargeTransport = MockHTTPTransport { _ in
            HTTPResponse(statusCode: 413, body: Data("{\"detail\":\"File is too large\"}".utf8))
        }
        let tooLargeService = HermesAttachmentService(http: makeClient(tooLargeTransport))
        do {
            _ = try await tooLargeService.uploadManagedFileStream(path: "/home/u/x", data: Data("x".utf8))
            XCTFail("expected 413")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .server(status: 413, message: "File is too large"))
        }
    }

    // MARK: 401/403/413 映射

    func testAttachmentErrorMapping() async throws {
        for (status, expected) in [
            (401, NexusHermesError.unauthorized("login required")),
            (403, NexusHermesError.forbidden("not allowed")),
            (413, NexusHermesError.server(status: 413, message: "Upload request is too large")),
        ] {
            let detail: String
            switch status {
            case 401: detail = "login required"
            case 403: detail = "not allowed"
            default: detail = "Upload request is too large"
            }
            let transport = MockHTTPTransport { _ in
                HTTPResponse(statusCode: status, body: Data("{\"detail\":\"\(detail)\"}".utf8))
            }
            let service = HermesAttachmentService(http: makeClient(transport))
            do {
                _ = try await service.uploadChatFile(data: Data("x".utf8))
                XCTFail("expected error for \(status)")
            } catch let error as NexusHermesError {
                XCTAssertEqual(error, expected)
                XCTAssertEqual(error.httpStatusCode, status)
            }
        }
    }

    // MARK: WS 附件 payload 纯模型

    func testWebSocketAttachmentPayloadModels() throws {
        XCTAssertEqual(AttachmentGatewayMethod.fileAttach, "file.attach")
        XCTAssertEqual(AttachmentGatewayMethod.imageAttachBytes, "image.attach_bytes")
        XCTAssertEqual(AttachmentGatewayMethod.mediaAttachBytes, "media.attach_bytes")

        let descriptor = StagedUploadDescriptor(
            installID: "install-1",
            path: "/home/u/.hermes/uploads/web-abc-report.txt",
            profileHome: "/home/u/.hermes"
        )
        let fileParams = FileAttachParams.staged(
            sessionID: "s1",
            descriptor: descriptor,
            name: "report.txt",
            profile: "work"
        )
        let fileJSON = try JSONValue.fromEncodable(fileParams)
        XCTAssertEqual(fileJSON["session_id"]?.stringValue, "s1")
        XCTAssertEqual(fileJSON["profile"]?.stringValue, "work")
        XCTAssertEqual(fileJSON["name"]?.stringValue, "report.txt")
        XCTAssertEqual(fileJSON["staged_upload"]?["install_id"]?.stringValue, "install-1")
        XCTAssertEqual(fileJSON["staged_upload"]?["profile_home"]?.stringValue, "/home/u/.hermes")
        XCTAssertNil(fileJSON["path"])
        XCTAssertNil(fileJSON["data_url"])

        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let imageParams = try ImageAttachBytesParams.from(
            data: png,
            sessionID: "s1",
            filename: "shot.png",
            ext: "png",
            profile: "work"
        )
        let imageJSON = try JSONValue.fromEncodable(imageParams)
        XCTAssertEqual(imageJSON["session_id"]?.stringValue, "s1")
        XCTAssertEqual(imageJSON["content_base64"]?.stringValue, png.base64EncodedString())
        XCTAssertEqual(imageJSON["filename"]?.stringValue, "shot.png")
        XCTAssertEqual(imageJSON["ext"]?.stringValue, "png")
        XCTAssertNil(imageJSON["data"])

        let mediaParams = try MediaAttachBytesParams.from(
            data: Data("clip".utf8),
            sessionID: "s1",
            filename: "clip.mp3",
            ext: "mp3"
        )
        let mediaJSON = try JSONValue.fromEncodable(mediaParams)
        XCTAssertEqual(mediaJSON["content_base64"]?.stringValue, Data("clip".utf8).base64EncodedString())
        XCTAssertEqual(mediaJSON["filename"]?.stringValue, "clip.mp3")

        assertServerError(
            try AttachmentLimits.validateWebSocketImage(byteCount: AttachmentLimits.webSocketImageMaxBytes + 1),
            status: 413,
            messageContains: "25 MB"
        )
    }
}
