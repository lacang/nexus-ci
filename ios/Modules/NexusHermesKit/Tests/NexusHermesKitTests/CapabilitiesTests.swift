import XCTest
@testable import NexusHermesKit

private let testBaseURL = URL(string: "https://example.test/prefix")!

private func jsonResponse(_ json: String, status: Int = 200, headers: [String: String] = [:]) -> HTTPResponse {
    HTTPResponse(statusCode: status, headers: headers, body: Data(json.utf8))
}

private func requestQuery(_ request: HTTPRequest, _ name: String) -> String? {
    URLComponents(url: request.url, resolvingAgainstBaseURL: false)?
        .queryItems?.first(where: { $0.name == name })?.value
}

private func requestJSONBody(_ request: HTTPRequest) -> [String: Any]? {
    guard let body = request.body else { return nil }
    return (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
}

private func makeClient(
    _ transport: MockHTTPTransport,
    token: String = "synthetic-token"
) -> HTTPClient {
    HTTPClient(baseURL: testBaseURL, transport: transport, authProvider: { .bearer(token) })
}

final class CapabilitiesTests: XCTestCase {

    // MARK: - Models

    func testModelInfoDecodingAndBearerInjection() async throws {
        let transport = MockHTTPTransport { _ in
            jsonResponse("""
            {"model":"nous/example","provider":"nous","auto_context_length":200000,
             "config_context_length":0,"effective_context_length":200000,
             "capabilities":{"supports_tools":true,"supports_vision":false,"context_window":200000},
             "unknown_field":{"kept":"ignored"}}
            """)
        }
        let service = CapabilitiesService(http: makeClient(transport))
        let info = try await service.modelInfo(profile: "work")
        XCTAssertEqual(info.model, "nous/example")
        XCTAssertEqual(info.provider, "nous")
        XCTAssertEqual(info.autoContextLength, 200000)
        XCTAssertEqual(info.effectiveContextLength, 200000)
        XCTAssertEqual(info.capabilities.supportsTools, true)
        XCTAssertEqual(info.capabilities.contextWindow, 200000)
        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.url.path, "/prefix/api/model/info")
        XCTAssertEqual(requestQuery(request, "profile"), "work")
        XCTAssertEqual(request.headers["Authorization"], "Bearer synthetic-token")
    }

    func testModelOptionsQueryAndRecommendedDefault() async throws {
        let transport = MockHTTPTransport { request in
            if request.url.path.hasSuffix("/api/model/options") {
                return jsonResponse("{\"providers\":[{\"slug\":\"nous\",\"models\":[\"a\"]}],\"extra\":1}")
            }
            return jsonResponse("{\"provider\":\"nous\",\"model\":\"nous/default\",\"free_tier\":true}")
        }
        let service = CapabilitiesService(http: makeClient(transport))
        let options = try await service.modelOptions(
            profile: "work", refresh: true, includeUnconfigured: true, explicitOnly: true, pickerUsage: true
        )
        XCTAssertEqual(options["providers"]?[0]?["slug"]?.stringValue, "nous")
        let optionsRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(requestQuery(optionsRequest, "profile"), "work")
        XCTAssertEqual(requestQuery(optionsRequest, "refresh"), "true")
        XCTAssertEqual(requestQuery(optionsRequest, "include_unconfigured"), "true")
        XCTAssertEqual(requestQuery(optionsRequest, "explicit_only"), "true")
        XCTAssertEqual(requestQuery(optionsRequest, "picker_usage"), "true")

        let recommended = try await service.recommendedDefaultModel(provider: "nous", profile: "work")
        XCTAssertEqual(recommended.provider, "nous")
        XCTAssertEqual(recommended.model, "nous/default")
        XCTAssertEqual(recommended.freeTier, true)
        let recommendedRequest = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(recommendedRequest.url.path, "/prefix/api/model/recommended-default")
        XCTAssertEqual(requestQuery(recommendedRequest, "provider"), "nous")
        XCTAssertEqual(requestQuery(recommendedRequest, "profile"), "work")
    }

    func testSetModelEncodesAuxiliaryBodyAndConfirmation() async throws {
        let transport = MockHTTPTransport { _ in
            jsonResponse("{\"ok\":false,\"scope\":\"auxiliary\",\"provider\":\"p\",\"model\":\"m\",\"confirm_required\":true,\"confirm_message\":\"plus cher\"}")
        }
        let service = CapabilitiesService(http: makeClient(transport))
        let assignment = ModelAssignment(
            scope: "auxiliary", provider: "p", model: "m", task: "title",
            reasoningEffort: "high", baseURL: "https://example.test/v1", apiKey: "synthetic-key",
            confirmExpensiveModel: false, profile: "work"
        )
        let result = try await service.setModel(assignment)
        XCTAssertEqual(result.ok, false)
        XCTAssertEqual(result.confirmRequired, true)
        XCTAssertEqual(result.confirmMessage, "plus cher")
        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.path, "/prefix/api/model/set")
        XCTAssertEqual(requestQuery(request, "profile"), "work")
        let body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertEqual(body["scope"] as? String, "auxiliary")
        XCTAssertEqual(body["provider"] as? String, "p")
        XCTAssertEqual(body["model"] as? String, "m")
        XCTAssertEqual(body["task"] as? String, "title")
        XCTAssertEqual(body["reasoning_effort"] as? String, "high")
        XCTAssertEqual(body["base_url"] as? String, "https://example.test/v1")
        XCTAssertEqual(body["api_key"] as? String, "synthetic-key")
        XCTAssertEqual(body["confirm_expensive_model"] as? Bool, false)
        XCTAssertEqual(body["profile"] as? String, "work")
    }

    // MARK: - Skills

    func testSkillsEmptyAndLenientDecode() async throws {
        let emptyTransport = MockHTTPTransport { _ in jsonResponse("[]") }
        let emptyService = CapabilitiesService(http: makeClient(emptyTransport))
        let empty = try await emptyService.skills()
        XCTAssertEqual(empty, [])
        let emptyRequest = try XCTUnwrap(emptyTransport.requests.last)
        XCTAssertEqual(emptyRequest.url.path, "/prefix/api/skills")
        XCTAssertNil(requestQuery(emptyRequest, "profile"))

        let transport = MockHTTPTransport { _ in
            jsonResponse("""
            [{"name":"alpha","description":"A","category":"general","path":"/x","locked":false,
              "enabled":true,"usage":{"count":3},"provenance":"hub","unknown":"x"},
             {"name":"beta","enabled":false,"revoked":"removed"}]
            """)
        }
        let service = CapabilitiesService(http: makeClient(transport))
        let skills = try await service.skills(profile: "work")
        XCTAssertEqual(skills.count, 2)
        XCTAssertEqual(skills[0].name, "alpha")
        XCTAssertEqual(skills[0].provenance, "hub")
        XCTAssertEqual(skills[0].usage?["count"]?.intValue, 3)
        XCTAssertEqual(skills[1].name, "beta")
        XCTAssertEqual(skills[1].enabled, false)
        XCTAssertEqual(skills[1].revoked, "removed")
        XCTAssertEqual(requestQuery(try XCTUnwrap(transport.requests.last), "profile"), "work")
    }

    func testSkillMutationsEndpointsBodiesAndQueries() async throws {
        let transport = MockHTTPTransport { request in
            switch (request.method, request.url.path) {
            case ("PUT", "/prefix/api/skills/lock"):
                return jsonResponse("{\"ok\":true,\"name\":\"alpha\",\"locked\":true}")
            case ("PUT", "/prefix/api/skills/toggle"):
                return jsonResponse("{\"ok\":true,\"name\":\"alpha\",\"enabled\":false}")
            case ("GET", "/prefix/api/skills/content"):
                return jsonResponse("{\"name\":\"alpha\",\"content\":\"# Hi\",\"path\":\"/skills/alpha/SKILL.md\"}")
            case ("POST", "/prefix/api/skills"):
                return jsonResponse("{\"success\":true,\"message\":\"created\",\"path\":\"/skills/new\"}")
            case ("PUT", "/prefix/api/skills/content"):
                return jsonResponse("{\"success\":true,\"message\":\"updated\"}")
            default:
                return jsonResponse("{}", status: 404)
            }
        }
        let service = CapabilitiesService(http: makeClient(transport))
        let lock = try await service.setSkillLock(name: "alpha", locked: true, path: "/skills/alpha", profile: "work")
        XCTAssertEqual(lock.ok, true)
        XCTAssertEqual(lock.locked, true)
        var request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "PUT")
        XCTAssertEqual(requestQuery(request, "profile"), "work")
        var body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertEqual(body["name"] as? String, "alpha")
        XCTAssertEqual(body["locked"] as? Bool, true)
        XCTAssertEqual(body["path"] as? String, "/skills/alpha")

        let toggle = try await service.setSkillEnabled(name: "alpha", enabled: false, profile: "work")
        XCTAssertEqual(toggle.enabled, false)
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url.path, "/prefix/api/skills/toggle")
        body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertEqual(body["enabled"] as? Bool, false)

        let content = try await service.skillContent(name: "alpha", path: "/skills/alpha", profile: "work")
        XCTAssertEqual(content.content, "# Hi")
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url.path, "/prefix/api/skills/content")
        XCTAssertEqual(requestQuery(request, "name"), "alpha")
        XCTAssertEqual(requestQuery(request, "path"), "/skills/alpha")
        XCTAssertEqual(requestQuery(request, "profile"), "work")

        let created = try await service.createSkill(name: "new", content: "# New", category: "ops", profile: "work")
        XCTAssertEqual(created.success, true)
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "POST")
        body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertEqual(body["category"] as? String, "ops")

        let updated = try await service.updateSkillContent(name: "new", content: "# Newer", path: "/skills/new", profile: "work")
        XCTAssertEqual(updated.success, true)
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "PUT")
        XCTAssertEqual(request.url.path, "/prefix/api/skills/content")
        body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertEqual(body["content"] as? String, "# Newer")
    }

    // MARK: - Plugins

    func testPluginReadEndpoints() async throws {
        let transport = MockHTTPTransport { request in
            switch request.url.path {
            case "/prefix/api/dashboard/plugins":
                return jsonResponse("[{\"name\":\"p1\",\"label\":\"P1\"},{\"name\":\"p2\"}]")
            case "/prefix/api/dashboard/plugins/hub":
                return jsonResponse("{\"plugins\":[{\"name\":\"p1\"}],\"providers\":[]}")
            case "/prefix/api/dashboard/plugins/catalog":
                return jsonResponse("{\"entries\":[{\"name\":\"p1\"}],\"diagnostics\":[]}")
            default:
                return jsonResponse("{}", status: 404)
            }
        }
        let service = CapabilitiesService(http: makeClient(transport))
        let plugins = try await service.dashboardPlugins(profile: "work")
        XCTAssertEqual(plugins.count, 2)
        XCTAssertEqual(plugins[0]["name"]?.stringValue, "p1")
        XCTAssertEqual(requestQuery(try XCTUnwrap(transport.requests.last), "profile"), "work")

        let hub = try await service.pluginsHub(profile: "work")
        XCTAssertEqual(hub["plugins"]?[0]?["name"]?.stringValue, "p1")
        XCTAssertEqual(requestQuery(try XCTUnwrap(transport.requests.last), "profile"), "work")

        let catalog = try await service.pluginsCatalog()
        XCTAssertEqual(catalog["entries"]?[0]?["name"]?.stringValue, "p1")
    }

    func testPluginMutationEndpoints() async throws {
        let transport = MockHTTPTransport { _ in jsonResponse("{\"ok\":true}") }
        let service = CapabilitiesService(http: makeClient(transport))

        _ = try await service.installAgentPlugin(
            AgentPluginInstallRequest(identifier: "github:owner/repo", enable: true, ref: String(repeating: "a", count: 40))
        )
        var request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.path, "/prefix/api/dashboard/agent-plugins/install")
        var body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertEqual(body["identifier"] as? String, "github:owner/repo")
        XCTAssertEqual(body["enable"] as? Bool, true)
        XCTAssertEqual(body["ref"] as? String, String(repeating: "a", count: 40))

        _ = try await service.updateAllAgentPlugins()
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.path, "/prefix/api/dashboard/agent-plugins/update-all")
        XCTAssertNil(request.body)

        _ = try await service.activateAgentPlugin(name: "p1", home: "/home/u/.hermes")
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url.path, "/prefix/api/dashboard/agent-plugins/activate")
        body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertEqual(body["name"] as? String, "p1")
        XCTAssertEqual(body["home"] as? String, "/home/u/.hermes")

        _ = try await service.setAgentPluginEnabled(name: "p1", enabled: true)
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.path, "/prefix/api/dashboard/agent-plugins/p1/enable")
        XCTAssertNil(requestQuery(request, "force"))

        _ = try await service.setAgentPluginEnabled(name: "p1", enabled: false, force: true)
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url.path, "/prefix/api/dashboard/agent-plugins/p1/disable")
        XCTAssertEqual(requestQuery(request, "force"), "true")

        _ = try await service.updateAgentPlugin(name: "p1", acceptCapabilities: true)
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url.path, "/prefix/api/dashboard/agent-plugins/p1/update")
        body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertEqual(body["accept_capabilities"] as? Bool, true)
        XCTAssertNil(body["force"])

        _ = try await service.deleteAgentPlugin(name: "p1", force: true)
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "DELETE")
        XCTAssertEqual(request.url.path, "/prefix/api/dashboard/agent-plugins/p1")
        XCTAssertEqual(requestQuery(request, "force"), "true")
    }

    func testPluginNamePathEscaping() async throws {
        let transport = MockHTTPTransport { _ in jsonResponse("{\"ok\":true}") }
        let service = CapabilitiesService(http: makeClient(transport))
        _ = try await service.setAgentPluginEnabled(name: "my plugin/x", enabled: true)
        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertTrue(request.url.absoluteString.contains("my%20plugin/x"), request.url.absoluteString)
    }

    // MARK: - MCP

    func testMCPServersDecodeAndEmpty() async throws {
        let emptyTransport = MockHTTPTransport { _ in jsonResponse("{\"servers\":[]}") }
        let emptyService = MCPCapabilitiesService(http: makeClient(emptyTransport))
        let empty = try await emptyService.servers(profile: "work")
        XCTAssertEqual(empty, [])
        let emptyRequest = try XCTUnwrap(emptyTransport.requests.last)
        XCTAssertEqual(emptyRequest.url.path, "/prefix/api/mcp/servers")
        XCTAssertEqual(requestQuery(emptyRequest, "profile"), "work")

        let transport = MockHTTPTransport { _ in
            jsonResponse("""
            {"servers":[{"name":"fs","transport":"stdio","command":"npx","args":["-y","fs"],
              "env":{"KEY":"«redacted:abc»"},"auth":null,"enabled":true,"tools":null,
              "source":"config","plugin":null,"description":"files"},
             {"name":"remote","transport":"http","url":"https://mcp.example.test","enabled":false,"source":"plugin","plugin":"p1"}]}
            """)
        }
        let service = MCPCapabilitiesService(http: makeClient(transport))
        let servers = try await service.servers()
        XCTAssertEqual(servers.count, 2)
        XCTAssertEqual(servers[0].name, "fs")
        XCTAssertEqual(servers[0].args, ["-y", "fs"])
        XCTAssertEqual(servers[0].env["KEY"], "«redacted:abc»")
        XCTAssertEqual(servers[1].name, "remote")
        XCTAssertEqual(servers[1].enabled, false)
        XCTAssertEqual(servers[1].source, "plugin")
    }

    func testMCPMutationsAndOAuthFlow() async throws {
        let transport = MockHTTPTransport { request in
            switch (request.method, request.url.path) {
            case ("POST", "/prefix/api/mcp/servers"):
                return jsonResponse("{\"name\":\"new\",\"transport\":\"http\",\"url\":\"https://mcp.example.test\",\"enabled\":true}")
            case ("PUT", "/prefix/api/mcp/servers"):
                return jsonResponse("{\"ok\":true}")
            case ("DELETE", "/prefix/api/mcp/servers/new"):
                return jsonResponse("{\"ok\":true}")
            case ("POST", "/prefix/api/mcp/servers/new/test"):
                return jsonResponse("{\"ok\":true,\"tools\":[{\"name\":\"t1\",\"description\":\"d\"}]}")
            case ("POST", "/prefix/api/mcp/servers/new/auth"):
                return jsonResponse("{\"flow_id\":\"f1\",\"server_name\":\"new\",\"status\":\"authorization_required\",\"authorization_url\":\"https://auth.example.test\",\"home_target_set\":true}")
            case ("GET", "/prefix/api/mcp/oauth/flows/f1"):
                return jsonResponse("{\"flow_id\":\"f1\",\"server_name\":\"new\",\"status\":\"approved\",\"tools\":[]}")
            case ("DELETE", "/prefix/api/mcp/oauth/flows/f1"):
                return jsonResponse("{\"ok\":true,\"status\":\"cancelled\"}")
            case ("PUT", "/prefix/api/mcp/servers/new/enabled"):
                return jsonResponse("{\"ok\":true,\"name\":\"new\",\"enabled\":false}")
            case ("PUT", "/prefix/api/mcp/servers/new/tools"):
                return jsonResponse("{\"ok\":true,\"name\":\"new\",\"tools\":{\"include\":[\"t1\"]}}")
            case ("GET", "/prefix/api/mcp/catalog"):
                return jsonResponse("{\"entries\":[],\"diagnostics\":[]}")
            case ("POST", "/prefix/api/mcp/catalog/install"):
                return jsonResponse("{\"detail\":\"removed\"}", status: 410)
            default:
                return jsonResponse("{}", status: 404)
            }
        }
        let service = MCPCapabilitiesService(http: makeClient(transport))

        let added = try await service.addServer(MCPServerCreate(name: "new", url: "https://mcp.example.test", auth: "none"), profile: "work")
        XCTAssertEqual(added.name, "new")
        var request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url.path, "/prefix/api/mcp/servers")
        XCTAssertEqual(requestQuery(request, "profile"), "work")
        var body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertEqual(body["name"] as? String, "new")
        XCTAssertEqual(body["url"] as? String, "https://mcp.example.test")

        let replaced = try await service.replaceServers(["new": .object(["url": .string("https://mcp.example.test")])], profile: "work")
        XCTAssertEqual(replaced.ok, true)
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "PUT")
        body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertNotNil(body["servers"])

        let removed = try await service.removeServer(name: "new")
        XCTAssertEqual(removed["ok"]?.boolValue, true)
        XCTAssertEqual(try XCTUnwrap(transport.requests.last).method, "DELETE")

        let test = try await service.testServer(name: "new", refresh: true, profile: "work")
        XCTAssertEqual(test.ok, true)
        XCTAssertEqual(test.tools?[0]?["name"]?.stringValue, "t1")
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(requestQuery(request, "refresh"), "true")
        XCTAssertEqual(requestQuery(request, "profile"), "work")

        let flow = try await service.startOAuth(name: "new", profile: "work")
        XCTAssertEqual(flow.flowID, "f1")
        XCTAssertEqual(flow.authorizationURL, "https://auth.example.test")
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.path, "/prefix/api/mcp/servers/new/auth")

        let status = try await service.oauthFlow(flowID: "f1")
        XCTAssertEqual(status.status, "approved")
        let cancel = try await service.cancelOAuthFlow(flowID: "f1")
        XCTAssertEqual(cancel["status"]?.stringValue, "cancelled")

        let enabled = try await service.setEnabled(name: "new", enabled: false)
        XCTAssertEqual(enabled.enabled, false)
        let tools = try await service.setTools(name: "new", include: ["t1"], exclude: ["bad"])
        XCTAssertEqual(tools.ok, true)
        body = try XCTUnwrap(requestJSONBody(try XCTUnwrap(transport.requests.last)))
        XCTAssertEqual((body["include"] as? [String]) ?? [], ["t1"])
        XCTAssertEqual((body["exclude"] as? [String]) ?? [], ["bad"])

        let catalog = try await service.catalog()
        XCTAssertEqual(catalog["entries"]?.arrayValue?.count, 0)

        do {
            _ = try await service.installCatalogEntry(.object(["name": .string("x")]))
            XCTFail("expected 410")
        } catch let error as NexusHermesError {
            XCTAssertEqual(error.httpStatusCode, 410)
        }
    }

    func testMCPCallbackReturnsRawResponseAndQuery() async throws {
        let transport = MockHTTPTransport { _ in
            HTTPResponse(statusCode: 200, headers: ["Content-Type": "text/html"], body: Data("<html>ok</html>".utf8))
        }
        let service = MCPCapabilitiesService(http: makeClient(transport))
        let response = try await service.oauthCallback(serverName: "my server", code: "c1", state: "s1", error: nil, iss: "https://idp.test")
        XCTAssertEqual(response.statusCode, 200)
        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertTrue(request.url.absoluteString.contains("/api/mcp/oauth/callback/my%20server"), request.url.absoluteString)
        XCTAssertEqual(requestQuery(request, "code"), "c1")
        XCTAssertEqual(requestQuery(request, "state"), "s1")
        XCTAssertEqual(requestQuery(request, "iss"), "https://idp.test")
        XCTAssertNil(requestQuery(request, "error"))
    }

    // MARK: - Toolsets

    func testToolsetsEmptyDecodeAndConfig() async throws {
        let emptyTransport = MockHTTPTransport { _ in jsonResponse("[]") }
        let emptyService = ToolsetsCapabilitiesService(http: makeClient(emptyTransport))
        let empty = try await emptyService.toolsets(profile: "work")
        XCTAssertEqual(empty, [])
        XCTAssertEqual(requestQuery(try XCTUnwrap(emptyTransport.requests.last), "profile"), "work")

        let transport = MockHTTPTransport { request in
            if request.url.path.hasSuffix("/config") {
                return jsonResponse("""
                {"name":"web","has_category":true,"active_provider":"firecrawl",
                 "providers":[{"name":"firecrawl","badge":"BYOK","tag":"","env_vars":[
                    {"key":"FIRECRAWL_API_KEY","prompt":"Key","is_set":true}],
                    "post_setup":null,"requires_nous_auth":false,"is_active":true,"status":"ready"}]}
                """)
            }
            return jsonResponse("""
            [{"name":"web","label":"Web","description":"search","platform":"cli","platform_label":"CLI",
              "enabled":true,"available":true,"configured":true,"tools":["web_search","web_extract"],"extra":1}]
            """)
        }
        let service = ToolsetsCapabilitiesService(http: makeClient(transport))
        let toolsets = try await service.toolsets()
        XCTAssertEqual(toolsets.count, 1)
        XCTAssertEqual(toolsets[0].name, "web")
        XCTAssertEqual(toolsets[0].tools, ["web_search", "web_extract"])
        XCTAssertEqual(toolsets[0].configured, true)

        let config = try await service.toolsetConfig(name: "web", profile: "work")
        XCTAssertEqual(config.name, "web")
        XCTAssertEqual(config.hasCategory, true)
        XCTAssertEqual(config.providers.count, 1)
        XCTAssertEqual(config.providers[0].envVars.first?.key, "FIRECRAWL_API_KEY")
        XCTAssertEqual(config.providers[0].envVars.first?.isSet, true)
        XCTAssertEqual(requestQuery(try XCTUnwrap(transport.requests.last), "profile"), "work")
    }

    func testToolsetMutationsAndEnvRedactionGuard() async throws {
        let transport = MockHTTPTransport { request in
            if request.url.path.hasSuffix("/env") {
                return jsonResponse("{\"ok\":true,\"name\":\"web\",\"saved\":[\"FIRECRAWL_API_KEY\"],\"skipped\":[],\"is_set\":{\"FIRECRAWL_API_KEY\":true}}")
            }
            if request.url.path.hasSuffix("/terminal/backends") {
                return jsonResponse("{\"active\":\"local\",\"backends\":[{\"name\":\"local\",\"active\":true}]}")
            }
            return jsonResponse("{\"ok\":true}")
        }
        let service = ToolsetsCapabilitiesService(http: makeClient(transport))

        let toggle = try await service.setToolsetEnabled(name: "web", enabled: false, profile: "work")
        XCTAssertEqual(toggle.ok, true)
        var request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "PUT")
        XCTAssertEqual(request.url.path, "/prefix/api/tools/toolsets/web")
        XCTAssertEqual(requestQuery(request, "profile"), "work")
        var body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertEqual(body["enabled"] as? Bool, false)

        // 脱敏占位符：客户端直接拒绝，不发送请求。
        let before = transport.requests.count
        for redacted in ["«redacted:abcd1234»", "«redacted-secret»", "***", "abcd...wxyz"] {
            do {
                _ = try await service.saveToolsetEnv(name: "web", env: ["FIRECRAWL_API_KEY": redacted])
                XCTFail("expected redaction guard for \(redacted)")
            } catch let error as NexusHermesError {
                guard case .protocolViolation = error else { return XCTFail("expected protocolViolation, got \(error)") }
            }
        }
        XCTAssertEqual(transport.requests.count, before)

        let saved = try await service.saveToolsetEnv(
            name: "web", env: ["FIRECRAWL_API_KEY": "synthetic-real-key", "OTHER": ""], profile: "work"
        )
        XCTAssertEqual(saved.ok, true)
        XCTAssertEqual(saved.saved, ["FIRECRAWL_API_KEY"])
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url.path, "/prefix/api/tools/toolsets/web/env")
        body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertEqual((body["env"] as? [String: String])?["FIRECRAWL_API_KEY"], "synthetic-real-key")

        _ = try await service.setToolsetModel(name: "image_gen", model: "m1", provider: "p1")
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url.path, "/prefix/api/tools/toolsets/image_gen/model")
        body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertEqual(body["model"] as? String, "m1")
        XCTAssertEqual(body["provider"] as? String, "p1")

        _ = try await service.setToolsetProvider(name: "web", provider: "firecrawl", capability: "search")
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url.path, "/prefix/api/tools/toolsets/web/provider")
        body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertEqual(body["capability"] as? String, "search")

        let models = try await service.toolsetModels(name: "image_gen", provider: "p1")
        XCTAssertNotNil(models)
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(requestQuery(request, "provider"), "p1")

        _ = try await service.runToolsetPostSetup(name: "web", key: "install-browser")
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.path, "/prefix/api/tools/toolsets/web/post-setup")

        let backends = try await service.terminalBackends()
        XCTAssertEqual(backends["active"]?.stringValue, "local")
        _ = try await service.setTerminalBackend(backend: "docker")
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "PUT")
        XCTAssertEqual(request.url.path, "/prefix/api/tools/terminal/backend")
        body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertEqual(body["backend"] as? String, "docker")
    }

    // MARK: - Config / Env / Providers

    func testConfigReadAndUpdate() async throws {
        let transport = MockHTTPTransport { request in
            if request.method == "GET" {
                return jsonResponse("{\"model\":{\"default\":\"nous/example\"},\"dashboard\":{\"theme\":\"dark\"}}")
            }
            return jsonResponse("{\"ok\":true}")
        }
        let service = ConfigEnvironmentCapabilitiesService(http: makeClient(transport))
        let config = try await service.config(profile: "work", includeDefaults: false)
        XCTAssertEqual(config["model"]?["default"]?.stringValue, "nous/example")
        var request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url.path, "/prefix/api/config")
        XCTAssertEqual(requestQuery(request, "profile"), "work")
        XCTAssertEqual(requestQuery(request, "include_defaults"), "false")

        let result = try await service.updateConfig(
            ConfigUpdate(
                config: .object(["dashboard": .object(["theme": .string("light")])]),
                unset: [["personalities", "poet"]],
                profile: "work"
            )
        )
        XCTAssertEqual(result.ok, true)
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "PUT")
        XCTAssertEqual(requestQuery(request, "profile"), "work")
        let body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertEqual((body["unset"] as? [[String]]) ?? [], [["personalities", "poet"]])
        XCTAssertEqual(((body["config"] as? [String: Any])?["dashboard"] as? [String: Any])?["theme"] as? String, "light")
    }

    func testEnvReadSetDeleteRevealAndRedactionGuard() async throws {
        let transport = MockHTTPTransport { request in
            switch (request.method, request.url.path) {
            case ("GET", "/prefix/api/env"):
                return jsonResponse("""
                {"OPENAI_API_KEY":{"is_set":true,"redacted_value":"«redacted:abcd»","description":"Key",
                  "is_password":true,"category":"provider","tools":["chat"],"advanced":false,"custom":false},
                 "CUSTOM_VAR":{"is_set":false,"is_password":true,"custom":true}}
                """)
            case ("PUT", "/prefix/api/env"):
                return jsonResponse("{\"ok\":true,\"key\":\"OPENAI_API_KEY\"}")
            case ("DELETE", "/prefix/api/env"):
                return jsonResponse("{\"ok\":true,\"removed\":true}")
            case ("POST", "/prefix/api/env/reveal"):
                return jsonResponse("{\"key\":\"OPENAI_API_KEY\",\"value\":\"synthetic-revealed\"}")
            default:
                return jsonResponse("{}", status: 404)
            }
        }
        let service = ConfigEnvironmentCapabilitiesService(http: makeClient(transport))
        let env = try await service.env(profile: "work")
        XCTAssertEqual(env.count, 2)
        XCTAssertEqual(env["OPENAI_API_KEY"]?.isSet, true)
        XCTAssertEqual(env["OPENAI_API_KEY"]?.redactedValue, "«redacted:abcd»")
        XCTAssertEqual(env["OPENAI_API_KEY"]?.isPassword, true)
        XCTAssertEqual(env["CUSTOM_VAR"]?.isSet, false)
        XCTAssertEqual(env["CUSTOM_VAR"]?.custom, true)
        XCTAssertEqual(requestQuery(try XCTUnwrap(transport.requests.last), "profile"), "work")

        // 脱敏占位符不写回，且不发送请求。
        let before = transport.requests.count
        for redacted in ["«redacted:abcd»", "«redacted-secret»", "***", "abcd...wxyz"] {
            do {
                _ = try await service.setEnv(key: "OPENAI_API_KEY", value: redacted)
                XCTFail("expected redaction guard for \(redacted)")
            } catch let error as NexusHermesError {
                guard case .protocolViolation = error else { return XCTFail("expected protocolViolation, got \(error)") }
            }
        }
        XCTAssertEqual(transport.requests.count, before)

        let setResult = try await service.setEnv(key: "OPENAI_API_KEY", value: "synthetic-real-key", profile: "work", providerSetup: true)
        XCTAssertEqual(setResult["ok"]?.boolValue, true)
        var request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "PUT")
        XCTAssertEqual(requestQuery(request, "profile"), "work")
        var body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertEqual(body["key"] as? String, "OPENAI_API_KEY")
        XCTAssertEqual(body["value"] as? String, "synthetic-real-key")
        XCTAssertEqual(body["provider_setup"] as? Bool, true)

        let deleteResult = try await service.deleteEnv(key: "OPENAI_API_KEY", profile: "work")
        XCTAssertEqual(deleteResult["ok"]?.boolValue, true)
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "DELETE")
        XCTAssertEqual(request.url.path, "/prefix/api/env")
        body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertEqual(body["key"] as? String, "OPENAI_API_KEY")

        let revealed = try await service.revealEnv(key: "OPENAI_API_KEY", profile: "work")
        XCTAssertEqual(revealed.key, "OPENAI_API_KEY")
        XCTAssertEqual(revealed.value, "synthetic-revealed")
        request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.path, "/prefix/api/env/reveal")
    }

    func testProviderValidation() async throws {
        let transport = MockHTTPTransport { _ in
            jsonResponse("{\"ok\":false,\"reachable\":true,\"message\":\"That API key was rejected.\",\"models\":[\"m1\"]}")
        }
        let service = ConfigEnvironmentCapabilitiesService(http: makeClient(transport))
        let result = try await service.validateProvider(
            key: "OPENAI_API_KEY", value: "synthetic-key", apiKey: "synthetic-probe", profile: "work"
        )
        XCTAssertEqual(result.ok, false)
        XCTAssertEqual(result.reachable, true)
        XCTAssertEqual(result.message, "That API key was rejected.")
        XCTAssertEqual(result.models, ["m1"])
        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.url.path, "/prefix/api/providers/validate")
        let body = try XCTUnwrap(requestJSONBody(request))
        XCTAssertEqual(body["key"] as? String, "OPENAI_API_KEY")
        XCTAssertEqual(body["api_key"] as? String, "synthetic-probe")
    }

    // MARK: - Errors & edge cases

    func testServiceErrorClassification() async throws {
        let cases: [(Int, [String: String], NexusHermesError)] = [
            (401, [:], .unauthorized("nope")),
            (403, [:], .forbidden("forbidden")),
            (404, [:], .notFound("missing")),
            (409, [String: String](), .conflict("conflict")),
            (429, ["Retry-After": "7"], .rateLimited(retryAfter: 7, message: "slow down")),
            (503, [:], .server(status: 503, message: "unavailable")),
        ]
        for (status, headers, expected) in cases {
            let message: String
            switch status {
            case 401: message = "nope"
            case 403: message = "forbidden"
            case 404: message = "missing"
            case 409: message = "conflict"
            case 429: message = "slow down"
            default: message = "unavailable"
            }
            let transport = MockHTTPTransport { _ in
                jsonResponse("{\"detail\":\"\(message)\"}", status: status, headers: headers)
            }
            let service = CapabilitiesService(http: makeClient(transport))
            do {
                _ = try await service.modelInfo()
                XCTFail("expected error for \(status)")
            } catch let error as NexusHermesError {
                XCTAssertEqual(error, expected, "status \(status)")
            }
        }
    }

    func testEmptyResponsesAndQueryWithoutProfile() async throws {
        let transport = MockHTTPTransport { request in
            if request.url.path.contains("skills") { return jsonResponse("[]") }
            if request.url.path.contains("mcp/servers") { return jsonResponse("{\"servers\":[]}") }
            if request.url.path.contains("toolsets") { return jsonResponse("[]") }
            return jsonResponse("{}")
        }
        let service = CapabilitiesService(http: makeClient(transport))
        let skills = try await service.skills()
        XCTAssertTrue(skills.isEmpty)
        XCTAssertNil(requestQuery(try XCTUnwrap(transport.requests.last), "profile"))

        let mcp = MCPCapabilitiesService(http: makeClient(transport))
        let servers = try await mcp.servers()
        XCTAssertTrue(servers.isEmpty)
        XCTAssertNil(requestQuery(try XCTUnwrap(transport.requests.last), "profile"))

        let tools = ToolsetsCapabilitiesService(http: makeClient(transport))
        let toolsets = try await tools.toolsets()
        XCTAssertTrue(toolsets.isEmpty)
    }
}
