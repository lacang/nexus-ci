import XCTest
@testable import NexusHermesKit

final class NotificationServiceTests: XCTestCase {
    private let baseURL = URL(string: "https://example.test/prefix")!
    private let syntheticToken = "synthetic-device-token-0123456789abcdef"
    private let syntheticLease = "0123456789abcdef0123456789abcdef"

    private func makeClient(_ transport: MockHTTPTransport, auth: HTTPAuth? = .bearer("dash-token")) -> HTTPClient {
        if let auth = auth {
            return HTTPClient(baseURL: baseURL, transport: transport, authProvider: { auth })
        }
        return HTTPClient(baseURL: baseURL, transport: transport)
    }

    private func jsonBody(_ request: HTTPRequest) throws -> [String: Any] {
        let data = try XCTUnwrap(request.body)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func assertNotificationServerError<T>(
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

    // MARK: Push pairing

    func testPairingStatusAndUnpair() async throws {
        let statusJSON = """
        {"paired":true,"install_id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","relay_url":"https://relay.example.test","source":"plugin","notifications_ready":true}
        """
        let unpairedJSON = """
        {"paired":false,"install_id":null,"relay_url":null,"source":null,"notifications_ready":false}
        """
        let transport = MockHTTPTransport { request in
            switch request.method {
            case "GET":
                return HTTPResponse(statusCode: 200, body: Data(statusJSON.utf8))
            case "DELETE":
                return HTTPResponse(statusCode: 200, body: Data(unpairedJSON.utf8))
            default:
                return HTTPResponse(statusCode: 404, body: Data("{\"detail\":\"unexpected method\"}".utf8))
            }
        }
        let service = HermesPushPairingService(http: makeClient(transport))
        let status = try await service.status(profile: "work")
        XCTAssertEqual(status.paired, true)
        XCTAssertEqual(status.installID, String(repeating: "a", count: 64))
        XCTAssertEqual(status.relayURL, "https://relay.example.test")
        XCTAssertEqual(status.source, PushPairingSource.plugin)
        XCTAssertEqual(status.notificationsReady, true)

        let getRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(getRequest.method, "GET")
        XCTAssertEqual(getRequest.url.path, "/prefix/api/plugins/hermes-mobile-app-connector/pair")
        XCTAssertEqual(getRequest.url.query, "profile=work")
        XCTAssertEqual(getRequest.headers["Authorization"], "Bearer dash-token")

        let afterUnpair = try await service.unpair(profile: "work")
        XCTAssertEqual(afterUnpair.paired, false)
        XCTAssertNil(afterUnpair.installID)
        XCTAssertNil(afterUnpair.relayURL)
        XCTAssertNil(afterUnpair.source)
        XCTAssertEqual(afterUnpair.notificationsReady, false)
        let deleteRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(deleteRequest.method, "DELETE")
        XCTAssertEqual(deleteRequest.url.path, "/prefix/api/plugins/hermes-mobile-app-connector/pair")
        XCTAssertEqual(deleteRequest.url.query, "profile=work")
    }

    func testPairRequestEncodingIdempotencyConflictAndValidation() async throws {
        let installKey = "synthetic-install-key-0123456789abcdef"
        let previewKey = Data(repeating: 0xAB, count: 32).base64EncodedString()
        let resultJSON = """
        {"install_key":"\(installKey)","install_id":"\(String(repeating: "b", count: 64))","preview_key":"\(previewKey)","relay_url":"https://relay.example.test","source":"plugin","notifications_ready":true}
        """
        let transport = MockHTTPTransport { request in
            if request.method == "POST" {
                return HTTPResponse(statusCode: 200, body: Data(resultJSON.utf8))
            }
            return HTTPResponse(statusCode: 404, body: Data("{\"detail\":\"unexpected\"}".utf8))
        }
        let service = HermesPushPairingService(http: makeClient(transport))

        let result = try await service.pair(
            relayURL: "https://relay.example.test/",
            installKey: installKey,
            profile: "work"
        )
        XCTAssertEqual(result.installKey, installKey)
        XCTAssertEqual(result.installID, String(repeating: "b", count: 64))
        XCTAssertEqual(result.previewKey, previewKey)
        XCTAssertEqual(result.relayURL, "https://relay.example.test")
        XCTAssertEqual(result.source, "plugin")
        XCTAssertEqual(result.notificationsReady, true)

        let pairRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(pairRequest.method, "POST")
        XCTAssertEqual(pairRequest.url.path, "/prefix/api/plugins/hermes-mobile-app-connector/pair")
        XCTAssertEqual(pairRequest.url.query, "profile=work")
        XCTAssertEqual(pairRequest.headers["Authorization"], "Bearer dash-token")
        XCTAssertEqual(pairRequest.headers["Content-Type"], "application/json")
        let body = try jsonBody(pairRequest)
        XCTAssertEqual(body["relay_url"] as? String, "https://relay.example.test/")
        XCTAssertEqual(body["install_key"] as? String, installKey)
        XCTAssertFalse(String(describing: result).contains(installKey))
        XCTAssertFalse(String(describing: result).contains(previewKey))

        // 幂等：同 key 重复配对返回相同 install_id / install_key / preview_key。
        let second = try await service.pair(relayURL: "https://relay.example.test", installKey: installKey)
        XCTAssertEqual(second, result)
        XCTAssertEqual(transport.requests.count, 2)

        // install_key 省略时不发送该字段（服务端负责生成或沿用）。
        _ = try await service.pair(relayURL: "https://relay.example.test")
        let noKeyRequest = try XCTUnwrap(transport.requests.last)
        let noKeyBody = try jsonBody(noKeyRequest)
        XCTAssertNil(noKeyBody["install_key"])
        XCTAssertEqual(noKeyBody["relay_url"] as? String, "https://relay.example.test")

        // 冲突：服务端 409。
        let conflictTransport = MockHTTPTransport { _ in
            HTTPResponse(statusCode: 409, body: Data("{\"detail\":\"This install is already paired with another install key.\"}".utf8))
        }
        let conflictService = HermesPushPairingService(http: makeClient(conflictTransport))
        do {
            _ = try await conflictService.pair(relayURL: "https://relay.example.test", installKey: installKey)
            XCTFail("expected conflict")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .conflict("This install is already paired with another install key."))
        }

        // 本地校验：不回显值，不发送请求。
        let sentBefore = transport.requests.count
        assertNotificationServerError(
            try PushPairingValidator.validateRelayURL("http://relay.example.test"),
            status: 400,
            messageContains: "Invalid relay_url"
        )
        assertNotificationServerError(
            try PushPairingValidator.validateRelayURL("https://user:pass@relay.example.test"),
            status: 400,
            messageContains: "user name or password"
        )
        assertNotificationServerError(
            try PushPairingValidator.validateRelayURL("https://relay.example.test/?token=abc"),
            status: 400,
            messageContains: "query string"
        )
        assertNotificationServerError(
            try PushPairingValidator.validateRelayURL("https://relay.example.test:0"),
            status: 400,
            messageContains: "port"
        )
        assertNotificationServerError(
            try PushPairingValidator.validateInstallKey("short"),
            status: 400,
            messageContains: "Invalid install_key"
        )
        XCTAssertNoThrow(try PushPairingValidator.validateRelayURL("http://127.0.0.1:8080/relay"))
        XCTAssertNoThrow(try PushPairingValidator.validateRelayURL("http://localhost:8080"))
        XCTAssertNoThrow(try PushPairingValidator.validateInstallKey(installKey))
        XCTAssertEqual(transport.requests.count, sentBefore)

        // 415 / 503 映射。
        let notJSON = MockHTTPTransport { _ in
            HTTPResponse(statusCode: 415, body: Data("{\"detail\":\"The request body must be JSON sent as Content-Type: application/json.\"}".utf8))
        }
        let notJSONService = HermesPushPairingService(http: makeClient(notJSON))
        do {
            _ = try await notJSONService.pair(relayURL: "https://relay.example.test")
            XCTFail("expected 415")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error.httpStatusCode, 415)
        }
        let busy = MockHTTPTransport { _ in
            HTTPResponse(statusCode: 503, body: Data("{\"detail\":\"Could not save pairing state.\"}".utf8))
        }
        let busyService = HermesPushPairingService(http: makeClient(busy))
        do {
            _ = try await busyService.pair(relayURL: "https://relay.example.test")
            XCTFail("expected 503")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .server(status: 503, message: "Could not save pairing state."))
        }
    }

    // MARK: Device registration

    func testDeviceRegistrationAndLocalValidation() async throws {
        let transport = MockHTTPTransport { _ in
            HTTPResponse(statusCode: 200, body: Data("{\"status\":\"registered\"}".utf8))
        }
        let service = HermesMobileDeviceService(http: makeClient(transport))
        let scope = MobileDeviceScope(
            calendarIDs: ["cal-1"],
            calendars: [MobileDeviceCalendarScope(id: "cal-1", title: "Work", writable: true)],
            healthMetrics: ["steps", "heart_rate"],
            healthWriteMetrics: ["water"],
            contactFields: ["phone", "email"]
        )
        let registration = MobileDeviceRegistration(
            name: "Synthetic iPhone",
            grants: ["calendar.read", "reminders.write", "health.read", "alarms.manage"],
            token: syntheticToken,
            scope: scope,
            features: ["reminders.update", "reminders.query"]
        )
        let result = try await service.registerDevice(
            deviceID: "device-1",
            registration: registration,
            profile: "work"
        )
        XCTAssertEqual(result.status, "registered")

        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "PUT")
        XCTAssertEqual(request.url.path, "/prefix/api/plugins/hermes-mobile-app-connector/devices/device-1")
        XCTAssertEqual(request.url.query, "profile=work")
        XCTAssertEqual(request.headers["Authorization"], "Bearer dash-token")
        XCTAssertEqual(request.headers["Content-Type"], "application/json")
        let body = try jsonBody(request)
        XCTAssertEqual(body["name"] as? String, "Synthetic iPhone")
        XCTAssertEqual(body["grants"] as? [String], ["calendar.read", "reminders.write", "health.read", "alarms.manage"])
        XCTAssertEqual(body["token"] as? String, syntheticToken)
        XCTAssertEqual(body["features"] as? [String], ["reminders.update", "reminders.query"])
        let scopeBody = try XCTUnwrap(body["scope"] as? [String: Any])
        XCTAssertEqual(scopeBody["calendar_ids"] as? [String], ["cal-1"])
        XCTAssertEqual(scopeBody["health_metrics"] as? [String], ["steps", "heart_rate"])
        XCTAssertEqual(scopeBody["health_write_metrics"] as? [String], ["water"])
        XCTAssertEqual(scopeBody["contact_fields"] as? [String], ["phone", "email"])
        let calendars = try XCTUnwrap(scopeBody["calendars"] as? [[String: Any]])
        XCTAssertEqual(calendars.first?["id"] as? String, "cal-1")
        XCTAssertEqual(calendars.first?["writable"] as? Bool, true)
        XCTAssertFalse(String(describing: registration).contains(syntheticToken))

        // 本地校验（422 / 409），不发送请求。
        let noNetwork = MockHTTPTransport { _ in
            XCTFail("transport must not be called for invalid registration")
            return HTTPResponse(statusCode: 200, body: Data("{}".utf8))
        }
        let validationService = HermesMobileDeviceService(http: makeClient(noNetwork))
        do {
            _ = try await validationService.registerDevice(
                deviceID: "device-1",
                registration: MobileDeviceRegistration(
                    name: "x",
                    grants: Array(repeating: "calendar.read", count: 17),
                    token: syntheticToken,
                    scope: MobileDeviceScope()
                )
            )
            XCTFail("expected grants limit 422")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error.httpStatusCode, 422)
        }
        do {
            _ = try await validationService.registerDevice(
                deviceID: "device-1",
                registration: MobileDeviceRegistration(
                    name: "x",
                    grants: [],
                    token: syntheticToken,
                    scope: MobileDeviceScope(),
                    features: Array(repeating: "reminders.update", count: 65)
                )
            )
            XCTFail("expected features limit 422")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error.httpStatusCode, 422)
        }
        do {
            _ = try await validationService.registerDevice(
                deviceID: "device-1",
                registration: MobileDeviceRegistration(name: "x", grants: [], token: String(repeating: "t", count: 31))
            )
            XCTFail("expected token length 422")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error.httpStatusCode, 422)
        }
        do {
            _ = try await validationService.registerDevice(
                deviceID: "device-1",
                registration: MobileDeviceRegistration(name: "x", grants: ["bogus"], token: syntheticToken)
            )
            XCTFail("expected unknown permission 409")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .conflict("Unknown permission"))
        }
        do {
            _ = try await validationService.registerDevice(
                deviceID: "device-1",
                registration: MobileDeviceRegistration(
                    name: "x",
                    grants: [],
                    token: syntheticToken,
                    scope: MobileDeviceScope(healthMetrics: ["not_a_metric"])
                )
            )
            XCTFail("expected invalid scope 409")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .conflict("Invalid Health selection"))
        }
        do {
            _ = try await validationService.registerDevice(
                deviceID: "device-1",
                registration: MobileDeviceRegistration(
                    name: "x",
                    grants: [],
                    token: syntheticToken,
                    scope: MobileDeviceScope(
                        calendarIDs: ["cal-1"],
                        calendars: [MobileDeviceCalendarScope(id: "cal-2", title: "Other", writable: false)]
                    )
                )
            )
            XCTFail("expected calendar detail scope 409")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .conflict("Calendar details must belong to a selected calendar"))
        }
        XCTAssertTrue(noNetwork.requests.isEmpty)
    }

    // MARK: Device queue: pending / results

    func testDevicePendingAndResultWithLease() async throws {
        let pendingJSON = """
        {"requests":[{"id":"req-1","profile":"default","device_id":"device-1","operation":"calendar.events","arguments":{"calendar_ids":["cal-1"],"days":7},"status":"running","created_at":1760000000,"expires_at":1760000300,"result":null,"lease":"\(syntheticLease)"}]}
        """
        let completedJSON = """
        {"id":"req-1","profile":"default","device_id":"device-1","operation":"calendar.events","arguments":{"calendar_ids":["cal-1"],"days":7},"status":"succeeded","created_at":1760000000,"expires_at":1760000300,"result":{"status":"succeeded","data":{"events":[]},"observed_at":"2026-12-25T00:00:00Z"}}
        """
        let transport = MockHTTPTransport { request in
            if request.url.path.hasSuffix("/pending") {
                return HTTPResponse(statusCode: 200, body: Data(pendingJSON.utf8))
            }
            if request.url.path.contains("/results/") {
                return HTTPResponse(statusCode: 200, body: Data(completedJSON.utf8))
            }
            return HTTPResponse(statusCode: 404, body: Data("{\"detail\":\"unexpected path\"}".utf8))
        }

        // 设备 token 模式：HTTPClient 未配置 dashboard auth 时只带设备 token 头。
        let deviceOnlyService = HermesMobileDeviceService(http: makeClient(transport, auth: nil))
        let pending = try await deviceOnlyService.claimPending(
            deviceID: "device-1",
            deviceToken: syntheticToken,
            profile: "work"
        )
        XCTAssertEqual(pending.requests.count, 1)
        let claimed = try XCTUnwrap(pending.requests.first)
        XCTAssertEqual(claimed.id, "req-1")
        XCTAssertEqual(claimed.profile, "default")
        XCTAssertEqual(claimed.deviceID, "device-1")
        XCTAssertEqual(claimed.operation, "calendar.events")
        XCTAssertEqual(claimed.arguments["calendar_ids"]?[0]?.stringValue, "cal-1")
        XCTAssertEqual(claimed.status, "running")
        XCTAssertEqual(claimed.createdAt, 1760000000)
        XCTAssertEqual(claimed.expiresAt, 1760000300)
        XCTAssertNil(claimed.result)
        let lease = try XCTUnwrap(claimed.lease)
        XCTAssertEqual(lease.count, 32)
        XCTAssertEqual(lease, syntheticLease)

        let pendingRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(pendingRequest.method, "POST")
        XCTAssertEqual(pendingRequest.url.path, "/prefix/api/plugins/hermes-mobile-app-connector/devices/device-1/pending")
        XCTAssertEqual(pendingRequest.url.query, "profile=work")
        XCTAssertEqual(pendingRequest.headers["X-Hermes-Mobile-Device-Token"], syntheticToken)
        XCTAssertNil(pendingRequest.headers["Authorization"])
        XCTAssertNil(pendingRequest.body)

        // 配置了 dashboard authProvider 时同时带 Bearer（与部署的 dashboard 鉴权兼容）。
        let dashboardService = HermesMobileDeviceService(http: makeClient(transport))
        _ = try await dashboardService.claimPending(deviceID: "device-1", deviceToken: syntheticToken)
        let combinedRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(combinedRequest.headers["Authorization"], "Bearer dash-token")
        XCTAssertEqual(combinedRequest.headers["X-Hermes-Mobile-Device-Token"], syntheticToken)

        // 回传结果：携带同一 lease 与 observed_at。
        let completion = MobileDeviceCompletion(
            lease: lease,
            result: MobileDeviceResult(
                status: .succeeded,
                data: .object(["events": .array([])]),
                observedAt: "2026-12-25T00:00:00Z"
            )
        )
        let completed = try await deviceOnlyService.submitResult(
            deviceID: "device-1",
            requestID: "req-1",
            completion: completion,
            deviceToken: syntheticToken,
            profile: "work"
        )
        XCTAssertEqual(completed.id, "req-1")
        XCTAssertEqual(completed.status, "succeeded")
        XCTAssertEqual(completed.result?["status"]?.stringValue, "succeeded")
        XCTAssertEqual(completed.result?["observed_at"]?.stringValue, "2026-12-25T00:00:00Z")

        let resultRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(resultRequest.method, "POST")
        XCTAssertEqual(resultRequest.url.path, "/prefix/api/plugins/hermes-mobile-app-connector/devices/device-1/results/req-1")
        XCTAssertEqual(resultRequest.url.query, "profile=work")
        XCTAssertEqual(resultRequest.headers["X-Hermes-Mobile-Device-Token"], syntheticToken)
        let resultBody = try jsonBody(resultRequest)
        XCTAssertEqual(resultBody["lease"] as? String, syntheticLease)
        let resultPayload = try XCTUnwrap(resultBody["result"] as? [String: Any])
        XCTAssertEqual(resultPayload["status"] as? String, "succeeded")
        XCTAssertEqual(resultPayload["observed_at"] as? String, "2026-12-25T00:00:00Z")
        XCTAssertNotNil(resultPayload["data"])
        XCTAssertFalse(String(describing: completion).contains(syntheticLease))
    }

    func testDeviceQueueLocalValidationAndErrorMapping() async throws {
        let transport = MockHTTPTransport { request in
            switch request.url.path {
            case let p where p.hasSuffix("/pending"):
                return HTTPResponse(statusCode: 403, body: Data("{\"detail\":\"Device is not paired\"}".utf8))
            case let p where p.contains("/results/"):
                return HTTPResponse(statusCode: 409, body: Data("{\"detail\":\"Request expired, was revoked, or belongs to another execution\"}".utf8))
            default:
                return HTTPResponse(statusCode: 401, body: Data("{\"detail\":\"Device pairing token required\"}".utf8))
            }
        }
        let service = HermesMobileDeviceService(http: makeClient(transport, auth: nil))

        // 短 token 本地 401，不发请求。
        do {
            _ = try await service.claimPending(deviceID: "device-1", deviceToken: "short")
            XCTFail("expected local 401")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .unauthorized("Device pairing token required"))
        }
        XCTAssertTrue(transport.requests.isEmpty)

        // 服务端 403。
        do {
            _ = try await service.claimPending(deviceID: "device-1", deviceToken: syntheticToken)
            XCTFail("expected 403")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .forbidden("Device is not paired"))
        }

        // lease 长度必须 32（422），不发请求。
        let before = transport.requests.count
        do {
            _ = try await service.submitResult(
                deviceID: "device-1",
                requestID: "req-1",
                completion: MobileDeviceCompletion(
                    lease: "too-short",
                    result: MobileDeviceResult(status: .unavailable, observedAt: "2026-12-25T00:00:00Z")
                ),
                deviceToken: syntheticToken
            )
            XCTFail("expected 422")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error.httpStatusCode, 422)
        }
        XCTAssertEqual(transport.requests.count, before)

        // 服务端 409。
        do {
            _ = try await service.submitResult(
                deviceID: "device-1",
                requestID: "req-1",
                completion: MobileDeviceCompletion(
                    lease: syntheticLease,
                    result: MobileDeviceResult(status: .failed, error: "synthetic", observedAt: "2026-12-25T00:00:00Z")
                ),
                deviceToken: syntheticToken
            )
            XCTFail("expected 409")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .conflict("Request expired, was revoked, or belongs to another execution"))
        }

        // 结果超过 128000 字节（本地 409）。
        let huge = String(repeating: "x", count: MobileDeviceLimits.maxResultBytes + 1)
        do {
            try MobileDeviceValidator.validateCompletion(
                lease: syntheticLease,
                result: MobileDeviceResult(status: .succeeded, data: .string(huge), observedAt: "2026-12-25T00:00:00Z")
            )
            XCTFail("expected oversized result")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error, .conflict("Invalid device result"))
        }
    }

    // MARK: Constants

    func testMobileDeviceCatalogConstants() {
        XCTAssertEqual(MobileDeviceTool.allCases.count, 16)
        XCTAssertEqual(
            Set(MobileDeviceCatalog.toolNames),
            Set([
                "mobile_devices", "mobile_request_result", "mobile_calendar_events", "mobile_calendar_create",
                "mobile_reminders_list", "mobile_reminder_create", "mobile_reminder_complete", "mobile_reminder_update",
                "mobile_health_summary", "mobile_health_log", "mobile_location", "mobile_contacts_search",
                "mobile_alarms_list", "mobile_alarm_create", "mobile_timer_start", "mobile_alarm_cancel",
            ])
        )
        XCTAssertEqual(MobileDeviceGrant.allCases.count, 9)
        XCTAssertEqual(
            Set(MobileDeviceCatalog.grantNames),
            Set([
                "calendar.read", "calendar.write", "reminders.read", "reminders.write",
                "health.read", "health.write", "location.read", "contacts.read", "alarms.manage",
            ])
        )
        XCTAssertEqual(MobileDeviceOperation.allCases.count, 14)
        XCTAssertEqual(MobileDeviceFeature.allCases.count, 2)
        XCTAssertNil(MobileDeviceTool.mobileDevices.grant)
        XCTAssertNil(MobileDeviceTool.mobileRequestResult.grant)
        XCTAssertEqual(MobileDeviceTool.mobileCalendarEvents.grant, .calendarRead)
        XCTAssertEqual(MobileDeviceOperation.timersStart.grant, .alarmsManage)
        XCTAssertEqual(MobileDeviceCatalog.healthWriteMetrics.count, 12)
        XCTAssertEqual(MobileDeviceCatalog.healthMetrics.count, 35)
        XCTAssertEqual(MobileDeviceCatalog.contactFields, ["phone", "email", "birthday", "address"])
        XCTAssertEqual(MobileDeviceCatalog.healthIntervals, ["hour", "day", "week", "month"])
        XCTAssertEqual(MobileDeviceLimits.maxGrants, 16)
        XCTAssertEqual(MobileDeviceLimits.maxFeatures, 64)
        XCTAssertEqual(MobileDeviceLimits.maxPendingPerClaim, 4)
        XCTAssertEqual(MobileDeviceLimits.claimLeaseSeconds, 35)
        XCTAssertEqual(MobileDeviceLimits.maxPendingRequests, 32)
        XCTAssertEqual(MobileDeviceLimits.defaultRequestTTL, 300)
        XCTAssertEqual(MobileDeviceLimits.leaseLength, 32)
        XCTAssertEqual(MobileDeviceLimits.protocolVersion, 2)
        XCTAssertEqual(MobileDeviceLimits.pluginVersion, "2.0.4")
        XCTAssertEqual(PushPairingSource.plugin, "plugin")
        XCTAssertEqual(PushPairingSource.environment, "environment")
        XCTAssertEqual(PushPairingSource.config, "config")
    }
}
