import XCTest
@testable import NexusHermesKit

private let automationsBaseURL = URL(string: "https://example.test/prefix")!

private func autoJSON(_ json: String, status: Int = 200, headers: [String: String] = [:]) -> HTTPResponse {
    HTTPResponse(statusCode: status, headers: headers, body: Data(json.utf8))
}

private func autoQuery(_ request: HTTPRequest, _ name: String) -> String? {
    URLComponents(url: request.url, resolvingAgainstBaseURL: false)?
        .queryItems?.first(where: { $0.name == name })?.value
}

private func autoBody(_ request: HTTPRequest) -> [String: Any]? {
    guard let body = request.body else { return nil }
    return (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
}

private func autoClient(_ transport: MockHTTPTransport) -> HTTPClient {
    HTTPClient(baseURL: automationsBaseURL, transport: transport, authProvider: { .bearer("synthetic-token") })
}

final class AutomationsTests: XCTestCase {

    func testJobsEmptyAndLenientDecode() async throws {
        let emptyTransport = MockHTTPTransport { _ in autoJSON("[]") }
        let emptyService = AutomationsService(http: autoClient(emptyTransport))
        let empty = try await emptyService.jobs()
        XCTAssertTrue(empty.isEmpty)
        let emptyRequest = try XCTUnwrap(emptyTransport.requests.last)
        XCTAssertEqual(emptyRequest.method, "GET")
        XCTAssertEqual(emptyRequest.url.path, "/prefix/api/cron/jobs")
        XCTAssertEqual(autoQuery(emptyRequest, "profile"), "all")

        let transport = MockHTTPTransport { _ in
            autoJSON("""
            [{"id":"j1","name":"Daily","prompt":"Summarize","schedule":{"kind":"cron","expr":"0 9 * * *","display":"09:00"},
              "enabled":true,"state":"active","deliver":"local","repeat":{"times":3,"completed":1},
              "last_status":"ok","next_run_at":"2026-12-26T01:00:00Z","future_field":{"x":1}},
             {"id":"j2","schedule":"every 2h","enabled":false,"deliver":"push"}]
            """)
        }
        let service = AutomationsService(http: autoClient(transport))
        let jobs = try await service.jobs(profile: "work")
        XCTAssertEqual(jobs.count, 2)
        XCTAssertEqual(jobs[0].id, "j1")
        XCTAssertEqual(jobs[0].name, "Daily")
        XCTAssertEqual(jobs[0].schedule?["expr"]?.stringValue, "0 9 * * *")
        XCTAssertEqual(jobs[0].enabled, true)
        XCTAssertEqual(jobs[0].state, "active")
        XCTAssertEqual(jobs[0].deliver, "local")
        XCTAssertEqual(jobs[0].repeatRule?.times, 3)
        XCTAssertEqual(jobs[0].repeatRule?.completed, 1)
        XCTAssertEqual(jobs[0].nextRunAt, "2026-12-26T01:00:00Z")
        XCTAssertEqual(jobs[1].id, "j2")
        XCTAssertEqual(jobs[1].schedule?.stringValue, "every 2h")
        XCTAssertEqual(jobs[1].enabled, false)
        XCTAssertEqual(autoQuery(try XCTUnwrap(transport.requests.last), "profile"), "work")
    }

    func testJobAndRunsQueries() async throws {
        let transport = MockHTTPTransport { request in
            if request.url.path.hasSuffix("/runs") {
                return autoJSON("{\"runs\":[{\"id\":\"r1\"}],\"total\":1}")
            }
            return autoJSON("{\"id\":\"j1\",\"name\":\"Daily\",\"schedule\":{\"expr\":\"0 9 * * *\"},\"enabled\":true}")
        }
        let service = AutomationsService(http: autoClient(transport))
        let job = try await service.job(id: "j1", profile: "work")
        XCTAssertEqual(job.id, "j1")
        var request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url.path, "/prefix/api/cron/jobs/j1")
        XCTAssertEqual(autoQuery(request, "profile"), "work")

        let runs = try await service.runs(jobID: "j1", profile: "work", limit: 5)
        XCTAssertEqual(runs["total"]?.intValue, 1)
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url.path, "/prefix/api/cron/jobs/j1/runs")
        XCTAssertEqual(autoQuery(request, "limit"), "5")
        XCTAssertEqual(autoQuery(request, "profile"), "work")
    }

    func testCreateJobEncodingAndRepeatValues() async throws {
        let transport = MockHTTPTransport { _ in
            autoJSON("{\"id\":\"j-new\",\"name\":\"Daily\",\"schedule\":\"0 9 * * *\",\"enabled\":true,\"deliver\":\"push\"}")
        }
        let service = AutomationsService(http: autoClient(transport))
        let requestBody = CronJobCreate(
            schedule: "0 9 * * *",
            prompt: "Say hi",
            name: "Daily",
            deliver: "push",
            paused: false,
            repeatRule: .forever,
            skills: ["s1"],
            model: "m1",
            provider: "p1",
            baseURL: "https://example.test/v1",
            script: "/tmp/script.sh",
            contextFrom: .array([.string("j0")]),
            enabledToolsets: [],
            workdir: "/tmp",
            noAgent: true,
            timezone: "Asia/Shanghai",
            graceMinutes: 5,
            catchUp: true,
            wrapResponse: false
        )
        let job = try await service.createJob(requestBody, profile: "work")
        XCTAssertEqual(job.id, "j-new")
        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.path, "/prefix/api/cron/jobs")
        XCTAssertEqual(autoQuery(request, "profile"), "work")
        let body = try XCTUnwrap(autoBody(request))
        XCTAssertEqual(body["schedule"] as? String, "0 9 * * *")
        XCTAssertEqual(body["prompt"] as? String, "Say hi")
        XCTAssertEqual(body["name"] as? String, "Daily")
        XCTAssertEqual(body["deliver"] as? String, "push")
        XCTAssertEqual(body["paused"] as? Bool, false)
        XCTAssertEqual(body["repeat"] as? String, "forever")
        XCTAssertEqual(body["skills"] as? [String], ["s1"])
        XCTAssertEqual(body["model"] as? String, "m1")
        XCTAssertEqual(body["provider"] as? String, "p1")
        XCTAssertEqual(body["base_url"] as? String, "https://example.test/v1")
        XCTAssertEqual(body["script"] as? String, "/tmp/script.sh")
        XCTAssertEqual((body["context_from"] as? [String]) ?? [], ["j0"])
        XCTAssertEqual((body["enabled_toolsets"] as? [String]) ?? [], [])
        XCTAssertEqual(body["workdir"] as? String, "/tmp")
        XCTAssertEqual(body["no_agent"] as? Bool, true)
        XCTAssertEqual(body["timezone"] as? String, "Asia/Shanghai")
        XCTAssertEqual(body["grace_minutes"] as? Int, 5)
        XCTAssertEqual(body["catch_up"] as? Bool, true)
        XCTAssertEqual(body["wrap_response"] as? Bool, false)

        let numberData = try JSONEncoder().encode(CronRepeatValue.count(3))
        XCTAssertEqual(String(decoding: numberData, as: UTF8.self), "3")
        let foreverData = try JSONEncoder().encode(CronRepeatValue.forever)
        XCTAssertEqual(String(decoding: foreverData, as: UTF8.self), "\"forever\"")
    }

    func testPausedDraftTargetsAndCreate() async throws {
        let transport = MockHTTPTransport { request in
            if request.method == "GET" {
                return autoJSON("{\"install_id\":\"i1\",\"profile\":\"work\"}")
            }
            return autoJSON("{\"id\":\"draft-1\",\"name\":\"Paused\",\"schedule\":\"0 9 * * *\",\"enabled\":false,\"state\":\"paused\"}")
        }
        let service = AutomationsService(http: autoClient(transport))
        let target = try await service.pausedTarget(draftID: "draft-1", profile: "work")
        XCTAssertEqual(target.installID, "i1")
        XCTAssertEqual(target.profile, "work")
        var request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.url.path, "/prefix/api/cron/jobs/paused/draft-1")
        XCTAssertEqual(autoQuery(request, "profile"), "work")

        let create = CronJobCreate(schedule: "0 9 * * *", prompt: "later", name: "Paused", paused: true)
        let job = try await service.createPausedJob(
            draftID: "draft-1", request: create, profile: "work",
            expectedProfile: "work", expectedInstall: "i1"
        )
        XCTAssertEqual(job.id, "draft-1")
        XCTAssertEqual(job.enabled, false)
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.path, "/prefix/api/cron/jobs/paused/draft-1")
        XCTAssertEqual(autoQuery(request, "profile"), "work")
        XCTAssertEqual(autoQuery(request, "expected_profile"), "work")
        XCTAssertEqual(autoQuery(request, "expected_install"), "i1")
        let body = try XCTUnwrap(autoBody(request))
        XCTAssertEqual(body["paused"] as? Bool, true)
    }

    func testUpdatePauseResumeTriggerCancelDelete() async throws {
        let transport = MockHTTPTransport { request in
            switch (request.method, request.url.path) {
            case ("PUT", "/prefix/api/cron/jobs/j1"):
                return autoJSON("{\"id\":\"j1\",\"name\":\"Renamed\",\"schedule\":\"0 10 * * *\",\"enabled\":true}")
            case ("POST", "/prefix/api/cron/jobs/j1/pause"):
                return autoJSON("{\"id\":\"j1\",\"enabled\":false,\"state\":\"paused\"}")
            case ("POST", "/prefix/api/cron/jobs/j1/resume"):
                return autoJSON("{\"id\":\"j1\",\"enabled\":true,\"state\":\"active\"}")
            case ("POST", "/prefix/api/cron/jobs/j1/trigger"):
                return autoJSON("{\"id\":\"j1\",\"enabled\":true,\"last_run_at\":\"2026-12-25T00:00:00Z\"}")
            case ("POST", "/prefix/api/cron/jobs/j1/cancel"):
                return autoJSON("{\"cancelled\":true,\"job_id\":\"j1\",\"run_id\":\"r1\"}")
            case ("DELETE", "/prefix/api/cron/jobs/j1"):
                return autoJSON("{\"ok\":true}")
            default:
                return autoJSON("{}", status: 404)
            }
        }
        let service = AutomationsService(http: autoClient(transport))

        let updated = try await service.updateJob(
            id: "j1",
            updates: ["name": .string("Renamed"), "schedule": .string("0 10 * * *")],
            profile: "work"
        )
        XCTAssertEqual(updated.name, "Renamed")
        var request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "PUT")
        XCTAssertEqual(request.url.path, "/prefix/api/cron/jobs/j1")
        XCTAssertEqual(autoQuery(request, "profile"), "work")
        let body = try XCTUnwrap(autoBody(request))
        let updates = try XCTUnwrap(body["updates"] as? [String: Any])
        XCTAssertEqual(updates["name"] as? String, "Renamed")
        XCTAssertEqual(updates["schedule"] as? String, "0 10 * * *")

        let paused = try await service.pauseJob(id: "j1", profile: "work")
        XCTAssertEqual(paused.enabled, false)
        XCTAssertEqual(paused.state, "paused")
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.path, "/prefix/api/cron/jobs/j1/pause")
        XCTAssertEqual(autoQuery(request, "profile"), "work")

        let resumed = try await service.resumeJob(id: "j1", profile: "work")
        XCTAssertEqual(resumed.enabled, true)
        XCTAssertEqual(requestQueryForMethod(transport, "POST", "/prefix/api/cron/jobs/j1/resume"), "work")

        let triggered = try await service.triggerJob(id: "j1", profile: "work")
        XCTAssertEqual(triggered.lastRunAt, "2026-12-25T00:00:00Z")

        let cancelled = try await service.cancelJob(id: "j1", profile: "work")
        XCTAssertEqual(cancelled.cancelled, true)
        XCTAssertEqual(cancelled.jobID, "j1")
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url.path, "/prefix/api/cron/jobs/j1/cancel")

        let deleted = try await service.deleteJob(id: "j1", profile: "work", undoSession: "s1")
        XCTAssertEqual(deleted.ok, true)
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "DELETE")
        XCTAssertEqual(request.url.path, "/prefix/api/cron/jobs/j1")
        XCTAssertEqual(autoQuery(request, "undo_session"), "s1")
    }

    private func requestQueryForMethod(_ transport: MockHTTPTransport, _ method: String, _ path: String) -> String? {
        transport.requests.last(where: { $0.method == method && $0.url.path == path })
            .flatMap { autoQuery($0, "profile") }
    }

    func testDeliveryTargetsBlueprintsAndInstantiate() async throws {
        let transport = MockHTTPTransport { request in
            switch request.url.path {
            case "/prefix/api/cron/delivery-targets":
                return autoJSON("{\"targets\":[{\"id\":\"local\",\"name\":\"Local (save only)\",\"home_target_set\":true,\"home_env_var\":null},{\"id\":\"telegram\",\"name\":\"Telegram\",\"home_target_set\":false,\"home_env_var\":\"TELEGRAM_HOME_CHAT\"}]}")
            case "/prefix/api/cron/blueprints":
                return autoJSON("{\"blueprints\":[{\"key\":\"morning-brief\",\"title\":\"Morning brief\"}]}")
            case "/prefix/api/cron/blueprints/instantiate":
                return autoJSON("{\"id\":\"j9\",\"name\":\"Morning\",\"schedule\":\"0 7 * * *\",\"enabled\":true}")
            default:
                return autoJSON("{}", status: 404)
            }
        }
        let service = AutomationsService(http: autoClient(transport))
        let targets = try await service.deliveryTargets(profile: "work")
        XCTAssertEqual(targets.count, 2)
        XCTAssertEqual(targets[0].id, "local")
        XCTAssertEqual(targets[0].homeTargetSet, true)
        XCTAssertEqual(targets[1].id, "telegram")
        XCTAssertEqual(targets[1].homeEnvVar, "TELEGRAM_HOME_CHAT")
        XCTAssertEqual(autoQuery(try XCTUnwrap(transport.requests.last), "profile"), "work")

        let blueprints = try await service.blueprints()
        XCTAssertEqual(blueprints["blueprints"]?[0]?["key"]?.stringValue, "morning-brief")

        let job = try await service.instantiateBlueprint(
            blueprint: "morning-brief", values: ["topic": .string("AI")], profile: "work"
        )
        XCTAssertEqual(job.id, "j9")
        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.path, "/prefix/api/cron/blueprints/instantiate")
        XCTAssertEqual(autoQuery(request, "profile"), "work")
        let body = try XCTUnwrap(autoBody(request))
        XCTAssertEqual(body["blueprint"] as? String, "morning-brief")
        XCTAssertEqual((body["values"] as? [String: Any])?["topic"] as? String, "AI")
    }

    func testEmptyDeliveryTargets() async throws {
        let transport = MockHTTPTransport { _ in autoJSON("{\"targets\":[]}") }
        let service = AutomationsService(http: autoClient(transport))
        let targets = try await service.deliveryTargets()
        XCTAssertTrue(targets.isEmpty)
    }

    func testCronErrorMappingAndSensitiveErrors() async throws {
        let cases: [(Int, [String: String], String, NexusHermesError)] = [
            (401, [:], "unauth", .unauthorized("unauth")),
            (403, [:], "forbidden", .forbidden("forbidden")),
            (404, [:], "Job not found", .notFound("Job not found")),
            (409, [:], "Job is already running", .conflict("Job is already running")),
            (429, ["Retry-After": "9"], "slow down", .rateLimited(retryAfter: 9, message: "slow down")),
            (503, [:], "storage_unavailable", .server(status: 503, message: "storage_unavailable")),
        ]
        for (status, headers, message, expected) in cases {
            let transport = MockHTTPTransport { _ in
                autoJSON("{\"detail\":\"\(message)\"}", status: status, headers: headers)
            }
            let service = AutomationsService(http: autoClient(transport))
            do {
                _ = try await service.pauseJob(id: "j1")
                XCTFail("expected error for \(status)")
            } catch let error as NexusHermesError {
                XCTAssertEqual(error, expected, "status \(status)")
            }
        }
    }

    func testCronJobMissingFieldsFallback() async throws {
        let transport = MockHTTPTransport { _ in
            autoJSON("{\"id\":\"j1\"}")
        }
        let service = AutomationsService(http: autoClient(transport))
        let job = try await service.job(id: "j1")
        XCTAssertEqual(job.id, "j1")
        XCTAssertEqual(job.enabled, false)
        XCTAssertNil(job.name)
        XCTAssertNil(job.schedule)
    }
}
