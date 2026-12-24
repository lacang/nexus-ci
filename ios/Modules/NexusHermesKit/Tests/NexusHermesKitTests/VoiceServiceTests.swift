import XCTest
@testable import NexusHermesKit

final class VoiceServiceTests: XCTestCase {
    private let baseURL = URL(string: "https://example.test/prefix")!

    private func makeClient(_ transport: MockHTTPTransport, auth: HTTPAuth? = .bearer("test-token")) -> HTTPClient {
        if let auth = auth {
            return HTTPClient(baseURL: baseURL, transport: transport, authProvider: { auth })
        }
        return HTTPClient(baseURL: baseURL, transport: transport)
    }

    private func jsonBody(_ request: HTTPRequest) throws -> [String: Any] {
        let data = try XCTUnwrap(request.body)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func assertVoiceServerError<T>(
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

    // MARK: Transcribe

    func testTranscribeValidationRequestAndResponse() async throws {
        let audio = Data("synthetic-audio".utf8)
        let dataURL = "data:audio/wav;base64,\(audio.base64EncodedString())"
        let responseJSON = """
        {"ok":true,"transcript":"hello from synthetic audio","provider":"local-whisper"}
        """
        let transport = MockHTTPTransport { _ in
            HTTPResponse(statusCode: 200, body: Data(responseJSON.utf8))
        }
        let service = HermesVoiceService(http: makeClient(transport))
        let result = try await service.transcribe(dataURL: dataURL, mimeType: "audio/wav", profile: "work")
        XCTAssertEqual(result.ok, true)
        XCTAssertEqual(result.transcript, "hello from synthetic audio")
        XCTAssertEqual(result.provider, "local-whisper")

        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.path, "/prefix/api/audio/transcribe")
        XCTAssertEqual(request.url.query, "profile=work")
        XCTAssertEqual(request.headers["Authorization"], "Bearer test-token")
        let body = try jsonBody(request)
        XCTAssertEqual(body["data_url"] as? String, dataURL)
        XCTAssertEqual(body["mime_type"] as? String, "audio/wav")

        assertVoiceServerError(
            try VoiceLimits.validateTranscription(dataURL: "not-a-data-url"),
            status: 400,
            messageContains: "Invalid audio payload"
        )
        assertVoiceServerError(
            try VoiceLimits.validateTranscription(dataURL: "data:audio/wav,AAAA"),
            status: 400,
            messageContains: "base64"
        )
        assertVoiceServerError(
            try VoiceLimits.validateTranscription(dataURL: "data:audio/wav;base64,!!!!"),
            status: 400,
            messageContains: "not valid base64"
        )
        assertVoiceServerError(
            try VoiceLimits.validateTranscription(dataURL: "data:text/plain;base64,AAAA"),
            status: 400,
            messageContains: "audio recording"
        )
        assertVoiceServerError(
            try VoiceLimits.validateTranscription(dataURL: "data:audio/webm;base64,"),
            status: 400,
            messageContains: "empty"
        )
        let oversized = Data(count: VoiceLimits.transcriptionMaxBytes + 1)
        assertVoiceServerError(
            try VoiceLimits.makeDataURL(audio: oversized, mimeType: "audio/wav"),
            status: 413,
            messageContains: "too large"
        )
    }

    func testTranscribeConvenienceAndErrorMapping() async throws {
        let transport = MockHTTPTransport { request in
            if request.url.path.hasSuffix("/api/audio/transcribe") {
                return HTTPResponse(statusCode: 200, body: Data("{\"ok\":true,\"transcript\":\"\"}".utf8))
            }
            return HTTPResponse(statusCode: 404, body: Data("{\"detail\":\"missing\"}".utf8))
        }
        let service = HermesVoiceService(http: makeClient(transport))
        let result = try await service.transcribe(audio: Data("abc".utf8), mimeType: "audio/webm")
        XCTAssertEqual(result.transcript, "")
        let request = try XCTUnwrap(transport.requests.last)
        let body = try jsonBody(request)
        XCTAssertTrue((body["data_url"] as? String)?.hasPrefix("data:audio/webm;base64,") == true)
        XCTAssertEqual(body["mime_type"] as? String, "audio/webm")

        for (status, expected) in [
            (401, NexusHermesError.unauthorized("login required")),
            (403, NexusHermesError.forbidden("not allowed")),
            (413, NexusHermesError.server(status: 413, message: "Audio recording is too large")),
        ] {
            let detail: String
            switch status {
            case 401: detail = "login required"
            case 403: detail = "not allowed"
            default: detail = "Audio recording is too large"
            }
            let failing = MockHTTPTransport { _ in
                HTTPResponse(statusCode: status, body: Data("{\"detail\":\"\(detail)\"}".utf8))
            }
            let failingService = HermesVoiceService(http: makeClient(failing))
            do {
                _ = try await failingService.transcribe(dataURL: "data:audio/webm;base64,\(Data("x".utf8).base64EncodedString())")
                XCTFail("expected error for \(status)")
            } catch let error as NexusHermesError {
                XCTAssertEqual(error, expected)
                XCTAssertEqual(error.httpStatusCode, status)
            }
        }
    }

    // MARK: voice-config / live status / gemini models / elevenlabs voices

    func testVoiceConfigStatusModelsAndElevenLabs() async throws {
        let transport = MockHTTPTransport { request in
            switch request.url.path {
            case "/prefix/api/audio/voice-config":
                let body = """
                {"ok":true,"stt":{"mode":"direct","wire":"openai-multipart","provider":"openai","base_url":"https://api.example.test/v1","api_key":"synthetic-provider-key","model":"whisper-1","language":"zh","timeout_s":60.0,"label":"OpenAI","streaming":true,"streaming_conversation":false,"preview":false,"preview_conversation":false},"tts":{"mode":"relay","reason":"local provider","available":true}}
                """
                return HTTPResponse(statusCode: 200, body: Data(body.utf8))
            case "/prefix/api/audio/voice-live/status":
                let body = """
                {"ok":true,"selected":"auto","mode":"gemini-live","available":true,"reason":null,"model":"gemini-3.8-live","voice":"Kore","greeting":true,"auto_candidates":["gemini-live"],"engines":{"gemini-live":{"available":true,"reason":null,"model":"gemini-3.8-live","voice":"Kore","auth":"api_key","credentials":{"subscription":false,"api_key":true}},"gpt-live":{"available":false,"reason":"no credential","model":"","voice":"","nous_login":null}}}
                """
                return HTTPResponse(statusCode: 200, body: Data(body.utf8))
            case "/prefix/api/audio/voice-live/gemini/models":
                let body = """
                {"ok":true,"available":true,"models":[{"id":"gemini-3.8-live","label":"Gemini 3.8 Live","description":"synthetic","conversational":true}],"default":"gemini-3.8-live"}
                """
                return HTTPResponse(statusCode: 200, body: Data(body.utf8))
            case "/prefix/api/audio/elevenlabs/voices":
                let body = """
                {"available":true,"voices":[{"voice_id":"voice-1","name":"Alpha","label":"Alpha (premade)"},{"voice_id":"voice-2","name":"Beta","label":"Beta"}]}
                """
                return HTTPResponse(statusCode: 200, body: Data(body.utf8))
            default:
                return HTTPResponse(statusCode: 404, body: Data("{\"detail\":\"unexpected path\"}".utf8))
            }
        }
        let service = HermesVoiceService(http: makeClient(transport))

        let config = try await service.voiceConfig(profile: "work")
        XCTAssertEqual(config.ok, true)
        XCTAssertEqual(config.stt?.mode, "direct")
        XCTAssertEqual(config.stt?.provider, "openai")
        XCTAssertEqual(config.stt?.baseURL, "https://api.example.test/v1")
        XCTAssertEqual(config.stt?.apiKey, "synthetic-provider-key")
        XCTAssertEqual(config.stt?.model, "whisper-1")
        XCTAssertEqual(config.stt?.timeoutSeconds, 60.0)
        XCTAssertEqual(config.stt?.streaming, true)
        XCTAssertEqual(config.tts?.mode, "relay")
        XCTAssertEqual(config.tts?.reason, "local provider")
        XCTAssertEqual(config.tts?.available, true)
        XCTAssertFalse(String(describing: config.stt!).contains("synthetic-provider-key"), "api key must be redacted")
        let configRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(configRequest.url.query, "profile=work")

        let status = try await service.voiceLiveStatus(profile: "work")
        XCTAssertEqual(status.selected, "auto")
        XCTAssertEqual(status.mode, "gemini-live")
        XCTAssertEqual(status.available, true)
        XCTAssertEqual(status.greeting, true)
        XCTAssertEqual(status.autoCandidates, ["gemini-live"])
        XCTAssertEqual(status.engines?["gemini-live"]?.available, true)
        XCTAssertEqual(status.engines?["gpt-live"]?.available, false)
        XCTAssertEqual(status.engines?["gpt-live"]?.reason, "no credential")

        let models = try await service.geminiLiveModels(includeAll: true, profile: "work")
        XCTAssertEqual(models.available, true)
        XCTAssertEqual(models.models?.first?.id, "gemini-3.8-live")
        XCTAssertEqual(models.models?.first?.conversational, true)
        XCTAssertEqual(models.defaultModel, "gemini-3.8-live")
        let modelsRequest = try XCTUnwrap(transport.requests.last)
        let queryItems = URLComponents(url: modelsRequest.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(queryItems.first { $0.name == "include_all" }?.value, "true")
        XCTAssertEqual(queryItems.first { $0.name == "profile" }?.value, "work")

        let voices = try await service.elevenLabsVoices(profile: "work")
        XCTAssertEqual(voices.available, true)
        XCTAssertEqual(voices.voices?.map(\.voiceID), ["voice-1", "voice-2"])
        XCTAssertEqual(voices.voices?.first?.label, "Alpha (premade)")
        XCTAssertEqual(transport.requests.last?.url.query, "profile=work")
    }

    // MARK: Voice live session / release

    func testVoiceLiveSessionAndRelease() async throws {
        let transport = MockHTTPTransport { request in
            if request.url.path.hasSuffix("/api/audio/voice-live/session") {
                let body = """
                {"ok":true,"engine":"gpt-live","greeting":"你好","token":"synthetic-ephemeral-token","url":"wss://live.example.test/ws","model":"gpt-live-model","voice":"voice_1","expires_at":"2026-12-25T04:00:00Z","resumed":false,"release_id":"rel-1","session":{"id":"call-1"},"transport":{"type":"webrtc","sdp":"v=0"},"protocol":"chatgpt-realtime","session_update":{"type":"session.update","session":{"instructions":"synthetic"}},"auth_fallback":{"reason":"synthetic"}}
                """
                return HTTPResponse(statusCode: 200, body: Data(body.utf8))
            }
            if request.url.path.hasSuffix("/api/audio/voice-live/release") {
                let body = """
                {"ok":true,"outcome":"confirmed","usage":{"seconds":3}}
                """
                return HTTPResponse(statusCode: 200, body: Data(body.utf8))
            }
            return HTTPResponse(statusCode: 404, body: Data("{\"detail\":\"unexpected path\"}".utf8))
        }
        let service = HermesVoiceService(http: makeClient(transport))
        let request = VoiceLiveSessionRequest(
            engine: "gpt-live",
            sdp: "v=0\r\n",
            history: [.object(["role": .string("user"), "text": .string("synthetic")])],
            model: "gpt-live-model",
            voice: "voice_1",
            resumeHandle: "handle-1",
            noSearch: true
        )
        let result = try await service.createVoiceLiveSession(request, profile: "work")
        XCTAssertEqual(result.engine, "gpt-live")
        XCTAssertEqual(result.greeting, "你好")
        XCTAssertEqual(result.token, "synthetic-ephemeral-token")
        XCTAssertEqual(result.releaseID, "rel-1")
        XCTAssertEqual(result.wireProtocol, "chatgpt-realtime")
        XCTAssertEqual(result.transport?.type, "webrtc")
        XCTAssertEqual(result.transport?.sdp, "v=0")
        XCTAssertEqual(result.session?["id"]?.stringValue, "call-1")
        XCTAssertEqual(result.sessionUpdate?["type"]?.stringValue, "session.update")
        XCTAssertEqual(result.expiresAt?.stringValue, "2026-12-25T04:00:00Z")
        XCTAssertEqual(result.model, "gpt-live-model")
        XCTAssertEqual(result.voice, "voice_1")
        XCTAssertEqual(result.resumed, false)
        XCTAssertFalse(String(describing: result).contains("synthetic-ephemeral-token"), "token must be redacted")

        let sessionRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(sessionRequest.method, "POST")
        XCTAssertEqual(sessionRequest.url.path, "/prefix/api/audio/voice-live/session")
        XCTAssertEqual(sessionRequest.url.query, "profile=work")
        let sessionBody = try jsonBody(sessionRequest)
        XCTAssertEqual(sessionBody["engine"] as? String, "gpt-live")
        XCTAssertEqual(sessionBody["sdp"] as? String, "v=0\r\n")
        XCTAssertEqual(sessionBody["model"] as? String, "gpt-live-model")
        XCTAssertEqual(sessionBody["voice"] as? String, "voice_1")
        XCTAssertEqual(sessionBody["resume_handle"] as? String, "handle-1")
        XCTAssertEqual(sessionBody["no_search"] as? Bool, true)
        XCTAssertEqual((sessionBody["history"] as? [[String: Any]])?.first?["text"] as? String, "synthetic")

        let release = try await service.releaseVoiceLiveSession(
            VoiceLiveReleaseRequest(engine: "gpt-live", releaseID: "rel-1"),
            profile: "work"
        )
        XCTAssertEqual(release.ok, true)
        XCTAssertEqual(release.outcome, "confirmed")
        XCTAssertEqual(release.usage?["seconds"]?.intValue, 3)
        let releaseRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(releaseRequest.url.path, "/prefix/api/audio/voice-live/release")
        let releaseBody = try jsonBody(releaseRequest)
        XCTAssertEqual(releaseBody["engine"] as? String, "gpt-live")
        XCTAssertEqual(releaseBody["release_id"] as? String, "rel-1")
    }

    func testVoiceLiveErrorMapping() async throws {
        let badRequest = MockHTTPTransport { _ in
            HTTPResponse(statusCode: 400, body: Data("{\"detail\":\"GPT-Live needs the renderer's SDP offer\"}".utf8))
        }
        let badService = HermesVoiceService(http: makeClient(badRequest))
        do {
            _ = try await badService.createVoiceLiveSession(VoiceLiveSessionRequest(engine: "gpt-live", sdp: ""))
            XCTFail("expected 400")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .server(status: 400, message: "GPT-Live needs the renderer's SDP offer"))
        }

        let unavailable = MockHTTPTransport { _ in
            HTTPResponse(statusCode: 503, body: Data("{\"detail\":\"missing credential\"}".utf8))
        }
        let unavailableService = HermesVoiceService(http: makeClient(unavailable))
        do {
            _ = try await unavailableService.createVoiceLiveSession(VoiceLiveSessionRequest(engine: "gemini-live"))
            XCTFail("expected 503")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .server(status: 503, message: "missing credential"))
        }
    }

    // MARK: Speak / leases

    func testSpeakAndLeases() async throws {
        let transport = MockHTTPTransport { request in
            switch request.url.path {
            case "/prefix/api/audio/speak":
                let body = """
                {"ok":true,"data_url":"data:audio/mpeg;base64,AAAA","mime_type":"audio/mpeg","provider":"edge-tts"}
                """
                return HTTPResponse(statusCode: 200, body: Data(body.utf8))
            case "/prefix/api/audio/tts-lease":
                let body = """
                {"ok":true,"lease":"desktop:read-aloud","active":true,"leases":["desktop:read-aloud"],"action":"warmed","provider":"edge","warmed":true,"elapsed_ms":12}
                """
                return HTTPResponse(statusCode: 200, body: Data(body.utf8))
            case "/prefix/api/audio/stt-lease":
                let body = """
                {"ok":true,"lease":"desktop:voice-input:renderer","active":false,"action":"noop","warmed":false}
                """
                return HTTPResponse(statusCode: 200, body: Data(body.utf8))
            default:
                return HTTPResponse(statusCode: 404, body: Data("{\"detail\":\"unexpected path\"}".utf8))
            }
        }
        let service = HermesVoiceService(http: makeClient(transport))

        let spoken = try await service.speak(text: "  你好  ", profile: "work")
        XCTAssertEqual(spoken.ok, true)
        XCTAssertEqual(spoken.dataURL, "data:audio/mpeg;base64,AAAA")
        XCTAssertEqual(spoken.mimeType, "audio/mpeg")
        XCTAssertEqual(spoken.provider, "edge-tts")
        let speakRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(speakRequest.url.path, "/prefix/api/audio/speak")
        XCTAssertEqual(speakRequest.url.query, "profile=work")
        XCTAssertEqual(try jsonBody(speakRequest)["text"] as? String, "你好")

        do {
            _ = try await service.speak(text: "   ")
            XCTFail("expected empty text rejection")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .server(status: 400, message: "Text is required"))
        }
        XCTAssertEqual(transport.requests.count, 1, "empty text must not send")

        let tts = try await service.ttsLease(lease: " desktop:read-aloud ", active: true, profile: "work")
        XCTAssertEqual(tts.ok, true)
        XCTAssertEqual(tts.lease, "desktop:read-aloud")
        XCTAssertEqual(tts.active, true)
        XCTAssertEqual(tts.leases, ["desktop:read-aloud"])
        XCTAssertEqual(tts.action, "warmed")
        XCTAssertEqual(tts.provider, "edge")
        XCTAssertEqual(tts.warmed, true)
        XCTAssertEqual(tts.elapsedMS, 12)
        let ttsRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(ttsRequest.url.path, "/prefix/api/audio/tts-lease")
        let ttsBody = try jsonBody(ttsRequest)
        XCTAssertEqual(ttsBody["lease"] as? String, "desktop:read-aloud")
        XCTAssertEqual(ttsBody["active"] as? Bool, true)

        let stt = try await service.sttLease(lease: "desktop:voice-input:renderer", active: false, profile: "work")
        XCTAssertEqual(stt.ok, true)
        XCTAssertEqual(stt.action, "noop")
        XCTAssertEqual(stt.warmed, false)
        let sttRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(sttRequest.url.path, "/prefix/api/audio/stt-lease")
        XCTAssertEqual(sttRequest.url.query, "profile=work")
        let sttBody = try jsonBody(sttRequest)
        XCTAssertEqual(sttBody["lease"] as? String, "desktop:voice-input:renderer")
        XCTAssertEqual(sttBody["active"] as? Bool, false)

        do {
            _ = try await service.ttsLease(lease: "  ")
            XCTFail("expected empty lease rejection")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .server(status: 400, message: "lease is required"))
        }
    }

    // MARK: Audio WS 纯模型

    func testAudioStreamPathsAndMessageModels() throws {
        XCTAssertEqual(VoiceWebSocketPath.transcribeStream, "/api/audio/transcribe-stream")
        XCTAssertEqual(VoiceWebSocketPath.speakStream, "/api/audio/speak-stream")

        let start = try JSONValue.fromEncodable(TranscribeStreamStartFrame(sampleRate: 16000))
        XCTAssertEqual(start["sample_rate"]?.intValue, 16000)
        let end = try JSONValue.fromEncodable(TranscribeStreamEndFrame())
        XCTAssertEqual(end["eos"]?.boolValue, true)

        let partial = try JSONDecoder().decode(
            TranscribeStreamServerEvent.self,
            from: Data("{\"type\":\"partial\",\"text\":\"你\"}".utf8)
        )
        XCTAssertEqual(partial.type, "partial")
        XCTAssertEqual(partial.text, "你")
        let final = try JSONDecoder().decode(
            TranscribeStreamServerEvent.self,
            from: Data("{\"type\":\"final\",\"transcript\":\"你好\",\"provider\":\"whisper\"}".utf8)
        )
        XCTAssertEqual(final.transcript, "你好")
        XCTAssertEqual(final.provider, "whisper")
        let error = try JSONDecoder().decode(
            TranscribeStreamServerEvent.self,
            from: Data("{\"type\":\"error\",\"message\":\"no live STT\"}".utf8)
        )
        XCTAssertEqual(error.message, "no live STT")

        let frame = try JSONValue.fromEncodable(SpeakStreamClientFrame(text: "hi", done: true))
        XCTAssertEqual(frame["text"]?.stringValue, "hi")
        XCTAssertEqual(frame["done"]?.boolValue, true)
        XCTAssertNil(frame["stop"])
        let speakStart = try JSONDecoder().decode(
            SpeakStreamServerEvent.self,
            from: Data("{\"type\":\"start\",\"sample_rate\":24000,\"channels\":1}".utf8)
        )
        XCTAssertEqual(speakStart.type, "start")
        XCTAssertEqual(speakStart.sampleRate, 24000)
        XCTAssertEqual(speakStart.channels, 1)
        let fallback = try JSONDecoder().decode(
            SpeakStreamServerEvent.self,
            from: Data("{\"type\":\"fallback\",\"error\":\"synthesis failed\"}".utf8)
        )
        XCTAssertEqual(fallback.error, "synthesis failed")
    }
}
