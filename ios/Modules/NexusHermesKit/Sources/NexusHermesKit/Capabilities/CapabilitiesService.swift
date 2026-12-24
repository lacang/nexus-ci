import Foundation

/// 模型、技能、插件（Dashboard 管理面）能力服务。
///
/// 只封装 M1 审计过的 Hermes REST 端点；响应尽量宽松解码（`JSONValue` 或字段带默认值）。
/// 不记录请求/响应正文、API Key 或 token。
public struct CapabilitiesService: Sendable {
    public let http: HTTPClient

    public init(http: HTTPClient) {
        self.http = http
    }

    // MARK: - Models

    /// `GET /api/model/info`
    public func modelInfo(profile: String? = nil) async throws -> ModelInfo {
        try await http.getJSON(
            ModelInfo.self,
            path: "api/model/info",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `GET /api/model/options`：完整 picker payload 字段较多且随版本扩展，保留为 `JSONValue`。
    /// 查询参数：`refresh`、`include_unconfigured`、`explicit_only`、`picker_usage`。
    public func modelOptions(
        profile: String? = nil,
        refresh: Bool = false,
        includeUnconfigured: Bool = false,
        explicitOnly: Bool = false,
        pickerUsage: Bool = false
    ) async throws -> JSONValue {
        var extra: [String: String] = [:]
        if refresh { extra["refresh"] = "true" }
        if includeUnconfigured { extra["include_unconfigured"] = "true" }
        if explicitOnly { extra["explicit_only"] = "true" }
        if pickerUsage { extra["picker_usage"] = "true" }
        return try await CapabilitiesHTTP.jsonValue(
            http,
            path: "api/model/options",
            query: CapabilitiesHTTP.query(profile: profile, extra: extra)
        )
    }

    /// `GET /api/model/recommended-default?provider=...`
    public func recommendedDefaultModel(provider: String = "", profile: String? = nil) async throws -> RecommendedModel {
        var extra: [String: String] = [:]
        if !provider.isEmpty { extra["provider"] = provider }
        return try await http.getJSON(
            RecommendedModel.self,
            path: "api/model/recommended-default",
            query: CapabilitiesHTTP.query(profile: profile, extra: extra)
        )
    }

    /// `POST /api/model/set`（写入 config.yaml，仅对新会话生效）。
    /// 昂贵模型未确认时服务端返回 `confirmRequired == true`；由用户确认后带
    /// `confirmExpensiveModel: true` 重发。**不**自动重试确认。
    public func setModel(_ assignment: ModelAssignment, profile: String? = nil) async throws -> ModelSetResult {
        try await CapabilitiesHTTP.postJSON(
            http,
            ModelSetResult.self,
            path: "api/model/set",
            body: assignment,
            query: CapabilitiesHTTP.query(profile: profile ?? assignment.profile)
        )
    }

    // MARK: - Skills

    /// `GET /api/skills`（数组；空列表返回 `[]`）。
    public func skills(profile: String? = nil) async throws -> [SkillInfo] {
        try await http.getJSON(
            [SkillInfo].self,
            path: "api/skills",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `PUT /api/skills/lock`（仅禁止 agent 编辑；用户自己的编辑仍允许）。
    public func setSkillLock(
        name: String,
        locked: Bool,
        path: String? = nil,
        profile: String? = nil
    ) async throws -> SkillMutationResult {
        let body = SkillLockRequest(name: name, locked: locked, path: path)
        return try await CapabilitiesHTTP.putJSON(
            http,
            SkillMutationResult.self,
            path: "api/skills/lock",
            body: body,
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `PUT /api/skills/toggle`
    public func setSkillEnabled(
        name: String,
        enabled: Bool,
        path: String? = nil,
        profile: String? = nil
    ) async throws -> SkillMutationResult {
        let body = SkillToggleRequest(name: name, enabled: enabled, path: path)
        return try await CapabilitiesHTTP.putJSON(
            http,
            SkillMutationResult.self,
            path: "api/skills/toggle",
            body: body,
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `GET /api/skills/content?name=...&path=...`
    public func skillContent(name: String, path: String? = nil, profile: String? = nil) async throws -> SkillContent {
        var extra = ["name": name]
        if let path, !path.isEmpty { extra["path"] = path }
        return try await http.getJSON(
            SkillContent.self,
            path: "api/skills/content",
            query: CapabilitiesHTTP.query(profile: profile, extra: extra)
        )
    }

    /// `POST /api/skills`（创建技能）。
    public func createSkill(
        name: String,
        content: String,
        category: String? = nil,
        profile: String? = nil
    ) async throws -> SkillWriteResult {
        let body = SkillCreateRequest(name: name, content: content, category: category)
        return try await CapabilitiesHTTP.postJSON(
            http,
            SkillWriteResult.self,
            path: "api/skills",
            body: body,
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `PUT /api/skills/content`（整文件替换 SKILL.md）。
    public func updateSkillContent(
        name: String,
        content: String,
        path: String? = nil,
        profile: String? = nil
    ) async throws -> SkillWriteResult {
        let body = SkillContentUpdateRequest(name: name, content: content, path: path)
        return try await CapabilitiesHTTP.putJSON(
            http,
            SkillWriteResult.self,
            path: "api/skills/content",
            body: body,
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    // MARK: - Plugins (Dashboard / Agent Plugins)

    /// `GET /api/dashboard/plugins`（dashboard 插件列表；逐项保留原始 JSON 形状）。
    public func dashboardPlugins(profile: String? = nil) async throws -> [JSONValue] {
        try await http.getJSON(
            [JSONValue].self,
            path: "api/dashboard/plugins",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `GET /api/dashboard/plugins/hub`（需登录/会话 token；返回合并的插件 hub）。
    public func pluginsHub(profile: String? = nil) async throws -> JSONValue {
        try await CapabilitiesHTTP.jsonValue(
            http,
            path: "api/dashboard/plugins/hub",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `GET /api/dashboard/plugins/catalog`（需登录/会话 token；目录 + 已安装状态）。
    public func pluginsCatalog() async throws -> JSONValue {
        try await CapabilitiesHTTP.jsonValue(http, path: "api/dashboard/plugins/catalog")
    }

    /// `POST /api/dashboard/agent-plugins/install`
    /// 支持 `identifier` 或 `catalogName`；返回服务端动作结果（可能含 `consent_required`）。
    public func installAgentPlugin(_ request: AgentPluginInstallRequest) async throws -> JSONValue {
        try await http.postJSON(
            JSONValue.self,
            path: "api/dashboard/agent-plugins/install",
            body: request
        )
    }

    /// `POST /api/dashboard/agent-plugins/update-all`
    public func updateAllAgentPlugins() async throws -> JSONValue {
        try await CapabilitiesHTTP.postEmpty(http, path: "api/dashboard/agent-plugins/update-all")
    }

    /// `POST /api/dashboard/agent-plugins/activate`（另一个进程安装/启用后让后端热加载）
    public func activateAgentPlugin(name: String, home: String) async throws -> JSONValue {
        struct Body: Encodable { let name: String; let home: String }
        return try await http.postJSON(
            JSONValue.self,
            path: "api/dashboard/agent-plugins/activate",
            body: Body(name: name, home: home)
        )
    }

    /// `POST /api/dashboard/agent-plugins/{name}/enable|disable`
    public func setAgentPluginEnabled(
        name: String,
        enabled: Bool,
        force: Bool = false
    ) async throws -> JSONValue {
        let action = enabled ? "enable" : "disable"
        let path = "api/dashboard/agent-plugins/\(CapabilitiesHTTP.pathComponent(name))/\(action)"
        var extra: [String: String] = [:]
        if !enabled && force { extra["force"] = "true" }
        return try await CapabilitiesHTTP.jsonValue(
            http,
            path: path,
            method: "POST",
            query: extra
        )
    }

    /// `POST /api/dashboard/agent-plugins/{name}/update`
    /// 可选 `accept_capabilities` / `force`（服务端 `consent_required`/`scan_blocked` 后由用户确认）。
    public func updateAgentPlugin(
        name: String,
        acceptCapabilities: Bool = false,
        force: Bool = false
    ) async throws -> JSONValue {
        struct Body: Encodable {
            let acceptCapabilities: Bool?
            let force: Bool?
            enum CodingKeys: String, CodingKey {
                case acceptCapabilities = "accept_capabilities"
                case force
            }
        }
        var body: Body?
        if acceptCapabilities || force {
            body = Body(
                acceptCapabilities: acceptCapabilities ? true : nil,
                force: force ? true : nil
            )
        }
        let path = "api/dashboard/agent-plugins/\(CapabilitiesHTTP.pathComponent(name))/update"
        if let body {
            return try await http.postJSON(JSONValue.self, path: path, body: body)
        }
        return try await CapabilitiesHTTP.postEmpty(http, path: path)
    }

    /// `DELETE /api/dashboard/agent-plugins/{name}?force=...`
    public func deleteAgentPlugin(name: String, force: Bool = false) async throws -> JSONValue {
        var extra: [String: String] = [:]
        if force { extra["force"] = "true" }
        let path = "api/dashboard/agent-plugins/\(CapabilitiesHTTP.pathComponent(name))"
        return try await CapabilitiesHTTP.deleteJSON(http, path: path, query: extra)
    }
}

// MARK: - Private request bodies

private struct SkillLockRequest: Encodable {
    let name: String
    let locked: Bool
    let path: String?
}

private struct SkillToggleRequest: Encodable {
    let name: String
    let enabled: Bool
    let path: String?
}

private struct SkillCreateRequest: Encodable {
    let name: String
    let content: String
    let category: String?
}

private struct SkillContentUpdateRequest: Encodable {
    let name: String
    let content: String
    let path: String?
}
