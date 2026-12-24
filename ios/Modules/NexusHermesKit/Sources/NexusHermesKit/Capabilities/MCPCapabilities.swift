import Foundation

/// MCP 服务器管理、测试与 OAuth 流程（Dashboard 管理面）。
public struct MCPCapabilitiesService: Sendable {
    public let http: HTTPClient

    public init(http: HTTPClient) {
        self.http = http
    }

    /// `GET /api/mcp/servers`：服务端按名称排序返回 `{"servers":[...]}`，这里解包成数组。
    public func servers(profile: String? = nil) async throws -> [MCPServer] {
        let wrapper: MCPServerList = try await http.getJSON(
            MCPServerList.self,
            path: "api/mcp/servers",
            query: CapabilitiesHTTP.query(profile: profile)
        )
        return wrapper.servers
    }

    /// `POST /api/mcp/servers`：新增 HTTP（url）或 stdio（command/args/env）服务器。
    /// 响应是单行摘要；名称重复或插件提供的服务器由服务端返回 409/400。
    public func addServer(_ server: MCPServerCreate, profile: String? = nil) async throws -> MCPServer {
        try await CapabilitiesHTTP.postJSON(
            http,
            MCPServer.self,
            path: "api/mcp/servers",
            body: server,
            query: CapabilitiesHTTP.query(profile: profile ?? server.profile)
        )
    }

    /// `PUT /api/mcp/servers`：整表替换 `mcp_servers`（GUI mcp.json 编辑器保存）。
    public func replaceServers(_ servers: [String: JSONValue], profile: String? = nil) async throws -> OKResult {
        struct Body: Encodable { let servers: [String: JSONValue] }
        return try await CapabilitiesHTTP.putJSON(
            http,
            OKResult.self,
            path: "api/mcp/servers",
            body: Body(servers: servers),
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `DELETE /api/mcp/servers/{name}`
    public func removeServer(name: String, profile: String? = nil) async throws -> JSONValue {
        try await CapabilitiesHTTP.deleteJSON(
            http,
            path: "api/mcp/servers/\(CapabilitiesHTTP.pathComponent(name))",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `POST /api/mcp/servers/{name}/test?refresh=...`
    public func testServer(name: String, refresh: Bool = false, profile: String? = nil) async throws -> MCPTestResult {
        var extra: [String: String] = [:]
        if refresh { extra["refresh"] = "true" }
        let path = "api/mcp/servers/\(CapabilitiesHTTP.pathComponent(name))/test"
        return try await http.json(
            MCPTestResult.self,
            path: path,
            method: "POST",
            query: CapabilitiesHTTP.query(profile: profile, extra: extra)
        )
    }

    /// `POST /api/mcp/servers/{name}/auth`：启动 MCP OAuth，返回授权 URL/状态。
    /// 服务端限制同时进行中的流程数量；重复同一服务器返回 409，过多返回 429。
    public func startOAuth(name: String, profile: String? = nil) async throws -> MCPOAuthFlow {
        let path = "api/mcp/servers/\(CapabilitiesHTTP.pathComponent(name))/auth"
        return try await http.json(
            MCPOAuthFlow.self,
            path: path,
            method: "POST",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `GET /api/mcp/oauth/flows/{flow_id}`
    public func oauthFlow(flowID: String, profile: String? = nil) async throws -> MCPOAuthFlow {
        try await http.json(
            MCPOAuthFlow.self,
            path: "api/mcp/oauth/flows/\(CapabilitiesHTTP.pathComponent(flowID))",
            method: "GET",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `DELETE /api/mcp/oauth/flows/{flow_id}`（幂等；过期返回 `status: expired`）
    public func cancelOAuthFlow(flowID: String, profile: String? = nil) async throws -> JSONValue {
        try await CapabilitiesHTTP.deleteJSON(
            http,
            path: "api/mcp/oauth/flows/\(CapabilitiesHTTP.pathComponent(flowID))",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `GET /api/mcp/oauth/callback/{server_name}?code=&state=&error=&iss=`
    /// 正常由系统浏览器回调；这里返回原始 HTTP 响应（服务端返回 HTML 页面，不保证 JSON）。
    public func oauthCallback(
        serverName: String,
        code: String? = nil,
        state: String? = nil,
        error: String? = nil,
        iss: String? = nil
    ) async throws -> HTTPResponse {
        var query: [String: String] = [:]
        if let code { query["code"] = code }
        if let state { query["state"] = state }
        if let error { query["error"] = error }
        if let iss { query["iss"] = iss }
        let path = "api/mcp/oauth/callback/\(CapabilitiesHTTP.pathComponent(serverName))"
        return try await http.send(path: path, method: "GET", query: query)
    }

    /// `PUT /api/mcp/servers/{name}/enabled`
    public func setEnabled(name: String, enabled: Bool, profile: String? = nil) async throws -> MCPEnabledResult {
        struct Body: Encodable { let enabled: Bool }
        let path = "api/mcp/servers/\(CapabilitiesHTTP.pathComponent(name))/enabled"
        return try await CapabilitiesHTTP.putJSON(
            http,
            MCPEnabledResult.self,
            path: path,
            body: Body(enabled: enabled),
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `PUT /api/mcp/servers/{name}/tools`：持久化 include/exclude 工具过滤。
    public func setTools(
        name: String,
        include: [String]? = nil,
        exclude: [String]? = nil,
        profile: String? = nil
    ) async throws -> MCPToolsResult {
        struct Body: Encodable {
            let include: [String]?
            let exclude: [String]?
        }
        let path = "api/mcp/servers/\(CapabilitiesHTTP.pathComponent(name))/tools"
        return try await CapabilitiesHTTP.putJSON(
            http,
            MCPToolsResult.self,
            path: path,
            body: Body(include: include, exclude: exclude),
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `GET /api/mcp/catalog`：服务端已移除目录，当前恒返回 `{"entries":[],"diagnostics":[]}`。
    public func catalog() async throws -> JSONValue {
        try await CapabilitiesHTTP.jsonValue(http, path: "api/mcp/catalog")
    }

    /// `POST /api/mcp/catalog/install`：服务端已移除目录，当前恒返回 HTTP 410。
    /// 保留以便完整映射端点；新代码应使用 `addServer`。
    public func installCatalogEntry(_ entry: JSONValue) async throws -> JSONValue {
        let response = try await http.send(
            path: "api/mcp/catalog/install",
            method: "POST",
            body: try entry.encodedData()
        )
        return JSONValue(data: response.body) ?? .null
    }
}

private struct MCPServerList: Decodable {
    let servers: [MCPServer]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        servers = (try? c.decodeIfPresent([MCPServer].self, forKey: .servers)) ?? []
    }

    enum CodingKeys: String, CodingKey { case servers }
}
