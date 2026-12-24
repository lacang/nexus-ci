import Foundation

// MARK: - 通用

/// 多数写接口返回的 `{"ok": true}`；未知字段忽略，缺失按 nil。
public struct OKResult: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var message: String?
    public var error: String?

    public init(ok: Bool? = nil, message: String? = nil, error: String? = nil) {
        self.ok = ok
        self.message = message
        self.error = error
    }
}

// MARK: - 模型

public struct ModelCapabilities: Codable, Sendable, Equatable {
    public var supportsTools: Bool?
    public var supportsVision: Bool?
    public var supportsReasoning: Bool?
    public var contextWindow: Int?
    public var maxOutputTokens: Int?
    public var modelFamily: String?

    public init(supportsTools: Bool? = nil, supportsVision: Bool? = nil, supportsReasoning: Bool? = nil,
                contextWindow: Int? = nil, maxOutputTokens: Int? = nil, modelFamily: String? = nil) {
        self.supportsTools = supportsTools
        self.supportsVision = supportsVision
        self.supportsReasoning = supportsReasoning
        self.contextWindow = contextWindow
        self.maxOutputTokens = maxOutputTokens
        self.modelFamily = modelFamily
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        supportsTools = try? c.decodeIfPresent(Bool.self, forKey: .supportsTools)
        supportsVision = try? c.decodeIfPresent(Bool.self, forKey: .supportsVision)
        supportsReasoning = try? c.decodeIfPresent(Bool.self, forKey: .supportsReasoning)
        contextWindow = try? c.decodeIfPresent(Int.self, forKey: .contextWindow)
        maxOutputTokens = try? c.decodeIfPresent(Int.self, forKey: .maxOutputTokens)
        modelFamily = try? c.decodeIfPresent(String.self, forKey: .modelFamily)
    }

    enum CodingKeys: String, CodingKey {
        case supportsTools = "supports_tools"
        case supportsVision = "supports_vision"
        case supportsReasoning = "supports_reasoning"
        case contextWindow = "context_window"
        case maxOutputTokens = "max_output_tokens"
        case modelFamily = "model_family"
    }
}

/// `GET /api/model/info`。字段缺失/类型漂移时回退到空值，不因未知字段失败。
public struct ModelInfo: Codable, Sendable, Equatable {
    public var model: String
    public var provider: String
    public var autoContextLength: Int
    public var configContextLength: Int
    public var effectiveContextLength: Int
    public var capabilities: ModelCapabilities

    public init(model: String = "", provider: String = "", autoContextLength: Int = 0,
                configContextLength: Int = 0, effectiveContextLength: Int = 0,
                capabilities: ModelCapabilities = ModelCapabilities()) {
        self.model = model
        self.provider = provider
        self.autoContextLength = autoContextLength
        self.configContextLength = configContextLength
        self.effectiveContextLength = effectiveContextLength
        self.capabilities = capabilities
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        model = (try? c.decodeIfPresent(String.self, forKey: .model)) ?? ""
        provider = (try? c.decodeIfPresent(String.self, forKey: .provider)) ?? ""
        autoContextLength = (try? c.decodeIfPresent(Int.self, forKey: .autoContextLength)) ?? 0
        configContextLength = (try? c.decodeIfPresent(Int.self, forKey: .configContextLength)) ?? 0
        effectiveContextLength = (try? c.decodeIfPresent(Int.self, forKey: .effectiveContextLength)) ?? 0
        capabilities = (try? c.decodeIfPresent(ModelCapabilities.self, forKey: .capabilities)) ?? ModelCapabilities()
    }

    enum CodingKeys: String, CodingKey {
        case model, provider
        case autoContextLength = "auto_context_length"
        case configContextLength = "config_context_length"
        case effectiveContextLength = "effective_context_length"
        case capabilities
    }
}

/// `GET /api/model/recommended-default`。
public struct RecommendedModel: Codable, Sendable, Equatable {
    public var provider: String
    public var model: String
    public var freeTier: Bool?

    public init(provider: String = "", model: String = "", freeTier: Bool? = nil) {
        self.provider = provider
        self.model = model
        self.freeTier = freeTier
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = (try? c.decodeIfPresent(String.self, forKey: .provider)) ?? ""
        model = (try? c.decodeIfPresent(String.self, forKey: .model)) ?? ""
        freeTier = try? c.decodeIfPresent(Bool.self, forKey: .freeTier)
    }

    enum CodingKeys: String, CodingKey {
        case provider, model
        case freeTier = "free_tier"
    }
}

/// `POST /api/model/set` 请求体。
public struct ModelAssignment: Codable, Sendable, Equatable {
    /// `main` 或 `auxiliary`。
    public var scope: String
    public var provider: String
    public var model: String
    /// auxiliary 槽位名；空串表示全部辅助槽位，`__reset__` 表示全部重置为 auto。
    public var task: String
    public var reasoningEffort: String?
    public var baseURL: String?
    public var apiKey: String?
    /// 昂贵模型确认；服务端返回 `confirm_required` 时需用户确认后重发 true。
    public var confirmExpensiveModel: Bool
    public var profile: String?

    public init(scope: String, provider: String, model: String, task: String = "",
                reasoningEffort: String? = nil, baseURL: String? = nil, apiKey: String? = nil,
                confirmExpensiveModel: Bool = false, profile: String? = nil) {
        self.scope = scope
        self.provider = provider
        self.model = model
        self.task = task
        self.reasoningEffort = reasoningEffort
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.confirmExpensiveModel = confirmExpensiveModel
        self.profile = profile
    }

    enum CodingKeys: String, CodingKey {
        case scope, provider, model, task, profile
        case reasoningEffort = "reasoning_effort"
        case baseURL = "base_url"
        case apiKey = "api_key"
        case confirmExpensiveModel = "confirm_expensive_model"
    }
}

/// `POST /api/model/set` 结果：可能成功，也可能先要求确认昂贵模型。
public struct ModelSetResult: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var scope: String?
    public var provider: String?
    public var model: String?
    public var task: String?
    public var confirmRequired: Bool?
    public var confirmMessage: String?

    public init(ok: Bool? = nil, scope: String? = nil, provider: String? = nil, model: String? = nil,
                task: String? = nil, confirmRequired: Bool? = nil, confirmMessage: String? = nil) {
        self.ok = ok
        self.scope = scope
        self.provider = provider
        self.model = model
        self.task = task
        self.confirmRequired = confirmRequired
        self.confirmMessage = confirmMessage
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try? c.decodeIfPresent(Bool.self, forKey: .ok)
        scope = try? c.decodeIfPresent(String.self, forKey: .scope)
        provider = try? c.decodeIfPresent(String.self, forKey: .provider)
        model = try? c.decodeIfPresent(String.self, forKey: .model)
        task = try? c.decodeIfPresent(String.self, forKey: .task)
        confirmRequired = try? c.decodeIfPresent(Bool.self, forKey: .confirmRequired)
        confirmMessage = try? c.decodeIfPresent(String.self, forKey: .confirmMessage)
    }

    enum CodingKeys: String, CodingKey {
        case ok, scope, provider, model, task
        case confirmRequired = "confirm_required"
        case confirmMessage = "confirm_message"
    }
}

// MARK: - Skills

public struct SkillInfo: Codable, Sendable, Equatable, Identifiable {
    public var name: String
    public var description: String
    public var category: String
    public var path: String?
    public var locked: Bool?
    public var enabled: Bool
    public var usage: JSONValue?
    public var provenance: String?
    public var revoked: String?

    public var id: String { path ?? name }

    public init(name: String, description: String = "", category: String = "", path: String? = nil,
                locked: Bool? = nil, enabled: Bool = true, usage: JSONValue? = nil,
                provenance: String? = nil, revoked: String? = nil) {
        self.name = name
        self.description = description
        self.category = category
        self.path = path
        self.locked = locked
        self.enabled = enabled
        self.usage = usage
        self.provenance = provenance
        self.revoked = revoked
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        description = (try? c.decodeIfPresent(String.self, forKey: .description)) ?? ""
        category = (try? c.decodeIfPresent(String.self, forKey: .category)) ?? ""
        path = try? c.decodeIfPresent(String.self, forKey: .path)
        locked = try? c.decodeIfPresent(Bool.self, forKey: .locked)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        usage = try? c.decodeIfPresent(JSONValue.self, forKey: .usage)
        provenance = try? c.decodeIfPresent(String.self, forKey: .provenance)
        revoked = try? c.decodeIfPresent(String.self, forKey: .revoked)
    }

    enum CodingKeys: String, CodingKey {
        case name, description, category, path, locked, enabled, usage, provenance, revoked
    }
}

public struct SkillContent: Codable, Sendable, Equatable {
    public var name: String
    public var content: String
    public var path: String

    public init(name: String, content: String, path: String = "") {
        self.name = name
        self.content = content
        self.path = path
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        content = (try? c.decodeIfPresent(String.self, forKey: .content)) ?? ""
        path = (try? c.decodeIfPresent(String.self, forKey: .path)) ?? ""
    }

    enum CodingKeys: String, CodingKey { case name, content, path }
}

public struct SkillWriteResult: Codable, Sendable, Equatable {
    public var success: Bool?
    public var message: String?
    public var path: String?
    public var error: String?

    public init(success: Bool? = nil, message: String? = nil, path: String? = nil, error: String? = nil) {
        self.success = success
        self.message = message
        self.path = path
        self.error = error
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        success = try? c.decodeIfPresent(Bool.self, forKey: .success)
        message = try? c.decodeIfPresent(String.self, forKey: .message)
        path = try? c.decodeIfPresent(String.self, forKey: .path)
        error = try? c.decodeIfPresent(String.self, forKey: .error)
    }

    enum CodingKeys: String, CodingKey { case success, message, path, error }
}

public struct SkillMutationResult: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var name: String?
    public var locked: Bool?
    public var enabled: Bool?
    public var message: String?
    public var error: String?

    public init(ok: Bool? = nil, name: String? = nil, locked: Bool? = nil, enabled: Bool? = nil,
                message: String? = nil, error: String? = nil) {
        self.ok = ok
        self.name = name
        self.locked = locked
        self.enabled = enabled
        self.message = message
        self.error = error
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try? c.decodeIfPresent(Bool.self, forKey: .ok)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        locked = try? c.decodeIfPresent(Bool.self, forKey: .locked)
        enabled = try? c.decodeIfPresent(Bool.self, forKey: .enabled)
        message = try? c.decodeIfPresent(String.self, forKey: .message)
        error = try? c.decodeIfPresent(String.self, forKey: .error)
    }

    enum CodingKeys: String, CodingKey { case ok, name, locked, enabled, message, error }
}

// MARK: - Plugins

public struct PluginCapabilityConsent: Codable, Sendable, Equatable {
    public var sha: String
    public var hash: String

    public init(sha: String, hash: String) {
        self.sha = sha
        self.hash = hash
    }
}

public struct AgentPluginInstallRequest: Codable, Sendable, Equatable {
    public var identifier: String
    public var force: Bool?
    public var enable: Bool?
    public var catalogName: String?
    public var ref: String?
    public var inspectedSHA: String?
    public var capabilityConsent: PluginCapabilityConsent?

    public init(identifier: String = "", force: Bool? = nil, enable: Bool? = nil,
                catalogName: String? = nil, ref: String? = nil, inspectedSHA: String? = nil,
                capabilityConsent: PluginCapabilityConsent? = nil) {
        self.identifier = identifier
        self.force = force
        self.enable = enable
        self.catalogName = catalogName
        self.ref = ref
        self.inspectedSHA = inspectedSHA
        self.capabilityConsent = capabilityConsent
    }

    enum CodingKeys: String, CodingKey {
        case identifier, force, enable, ref
        case catalogName = "catalog_name"
        case inspectedSHA = "inspected_sha"
        case capabilityConsent = "capability_consent"
    }
}

// MARK: - MCP

/// `GET /api/mcp/servers` 的单行摘要；未知字段忽略。
public struct MCPServer: Codable, Sendable, Equatable, Identifiable {
    public var name: String
    public var transport: String?
    public var url: String?
    public var command: String?
    public var args: [String]
    public var env: [String: String]
    public var auth: String?
    public var enabled: Bool
    public var tools: JSONValue?
    public var source: String?
    public var plugin: String?
    public var description: String?

    public var id: String { name }

    public init(name: String, transport: String? = nil, url: String? = nil, command: String? = nil,
                args: [String] = [], env: [String: String] = [:], auth: String? = nil,
                enabled: Bool = true, tools: JSONValue? = nil, source: String? = nil,
                plugin: String? = nil, description: String? = nil) {
        self.name = name
        self.transport = transport
        self.url = url
        self.command = command
        self.args = args
        self.env = env
        self.auth = auth
        self.enabled = enabled
        self.tools = tools
        self.source = source
        self.plugin = plugin
        self.description = description
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        transport = try? c.decodeIfPresent(String.self, forKey: .transport)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        command = try? c.decodeIfPresent(String.self, forKey: .command)
        args = (try? c.decodeIfPresent([String].self, forKey: .args)) ?? []
        env = (try? c.decodeIfPresent([String: String].self, forKey: .env)) ?? [:]
        auth = try? c.decodeIfPresent(String.self, forKey: .auth)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
        tools = try? c.decodeIfPresent(JSONValue.self, forKey: .tools)
        source = try? c.decodeIfPresent(String.self, forKey: .source)
        plugin = try? c.decodeIfPresent(String.self, forKey: .plugin)
        description = try? c.decodeIfPresent(String.self, forKey: .description)
    }

    enum CodingKeys: String, CodingKey {
        case name, transport, url, command, args, env, auth, enabled, tools, source, plugin, description
    }
}

public struct MCPServerCreate: Codable, Sendable, Equatable {
    public var name: String
    public var url: String?
    public var command: String?
    public var args: [String]?
    public var env: [String: String]?
    public var auth: String?
    public var bearerToken: String?
    public var profile: String?

    public init(name: String, url: String? = nil, command: String? = nil, args: [String]? = nil,
                env: [String: String]? = nil, auth: String? = nil, bearerToken: String? = nil,
                profile: String? = nil) {
        self.name = name
        self.url = url
        self.command = command
        self.args = args
        self.env = env
        self.auth = auth
        self.bearerToken = bearerToken
        self.profile = profile
    }

    enum CodingKeys: String, CodingKey {
        case name, url, command, args, env, auth, profile
        case bearerToken = "bearer_token"
    }
}

public struct MCPTestResult: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var error: String?
    public var tools: JSONValue?
    public var prompts: JSONValue?
    public var resources: JSONValue?

    public init(ok: Bool? = nil, error: String? = nil, tools: JSONValue? = nil,
                prompts: JSONValue? = nil, resources: JSONValue? = nil) {
        self.ok = ok
        self.error = error
        self.tools = tools
        self.prompts = prompts
        self.resources = resources
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try? c.decodeIfPresent(Bool.self, forKey: .ok)
        error = try? c.decodeIfPresent(String.self, forKey: .error)
        tools = try? c.decodeIfPresent(JSONValue.self, forKey: .tools)
        prompts = try? c.decodeIfPresent(JSONValue.self, forKey: .prompts)
        resources = try? c.decodeIfPresent(JSONValue.self, forKey: .resources)
    }

    enum CodingKeys: String, CodingKey { case ok, error, tools, prompts, resources }
}

public struct MCPOAuthFlow: Codable, Sendable, Equatable {
    public var flowID: String
    public var serverName: String
    public var status: String?
    public var authorizationURL: String?
    public var error: String?
    public var tools: JSONValue?
    public var homeTargetSet: Bool?
    public var homeEnvVar: String?

    public init(flowID: String = "", serverName: String = "", status: String? = nil,
                authorizationURL: String? = nil, error: String? = nil, tools: JSONValue? = nil,
                homeTargetSet: Bool? = nil, homeEnvVar: String? = nil) {
        self.flowID = flowID
        self.serverName = serverName
        self.status = status
        self.authorizationURL = authorizationURL
        self.error = error
        self.tools = tools
        self.homeTargetSet = homeTargetSet
        self.homeEnvVar = homeEnvVar
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        flowID = (try? c.decodeIfPresent(String.self, forKey: .flowID)) ?? ""
        serverName = (try? c.decodeIfPresent(String.self, forKey: .serverName)) ?? ""
        status = try? c.decodeIfPresent(String.self, forKey: .status)
        authorizationURL = try? c.decodeIfPresent(String.self, forKey: .authorizationURL)
        error = try? c.decodeIfPresent(String.self, forKey: .error)
        tools = try? c.decodeIfPresent(JSONValue.self, forKey: .tools)
        homeTargetSet = try? c.decodeIfPresent(Bool.self, forKey: .homeTargetSet)
        homeEnvVar = try? c.decodeIfPresent(String.self, forKey: .homeEnvVar)
    }

    enum CodingKeys: String, CodingKey {
        case status, error, tools
        case flowID = "flow_id"
        case serverName = "server_name"
        case authorizationURL = "authorization_url"
        case homeTargetSet = "home_target_set"
        case homeEnvVar = "home_env_var"
    }
}

public struct MCPEnabledResult: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var name: String?
    public var enabled: Bool?

    public init(ok: Bool? = nil, name: String? = nil, enabled: Bool? = nil) {
        self.ok = ok
        self.name = name
        self.enabled = enabled
    }
}

public struct MCPToolsResult: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var name: String?
    public var tools: JSONValue?

    public init(ok: Bool? = nil, name: String? = nil, tools: JSONValue? = nil) {
        self.ok = ok
        self.name = name
        self.tools = tools
    }
}

// MARK: - Tools / Toolsets

public struct ToolsetInfo: Codable, Sendable, Equatable, Identifiable {
    public var name: String
    public var label: String
    public var description: String
    public var platform: String
    public var platformLabel: String
    public var enabled: Bool
    public var available: Bool?
    public var configured: Bool
    public var tools: [String]

    public var id: String { name }

    public init(name: String, label: String = "", description: String = "", platform: String = "",
                platformLabel: String = "", enabled: Bool = false, available: Bool? = nil,
                configured: Bool = false, tools: [String] = []) {
        self.name = name
        self.label = label
        self.description = description
        self.platform = platform
        self.platformLabel = platformLabel
        self.enabled = enabled
        self.available = available
        self.configured = configured
        self.tools = tools
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? ""
        description = (try? c.decodeIfPresent(String.self, forKey: .description)) ?? ""
        platform = (try? c.decodeIfPresent(String.self, forKey: .platform)) ?? ""
        platformLabel = (try? c.decodeIfPresent(String.self, forKey: .platformLabel)) ?? ""
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        available = try? c.decodeIfPresent(Bool.self, forKey: .available)
        configured = (try? c.decodeIfPresent(Bool.self, forKey: .configured)) ?? false
        tools = (try? c.decodeIfPresent([String].self, forKey: .tools)) ?? []
    }

    enum CodingKeys: String, CodingKey {
        case name, label, description, platform, enabled, available, configured, tools
        case platformLabel = "platform_label"
    }
}

public struct ToolsetToggleResult: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var name: String?
    public var platform: String?
    public var enabled: Bool?
    public var postSetupStarted: String?

    public init(ok: Bool? = nil, name: String? = nil, platform: String? = nil,
                enabled: Bool? = nil, postSetupStarted: String? = nil) {
        self.ok = ok
        self.name = name
        self.platform = platform
        self.enabled = enabled
        self.postSetupStarted = postSetupStarted
    }
}

public struct ToolsetProviderEnvVar: Codable, Sendable, Equatable {
    public var key: String
    public var prompt: String?
    public var url: String?
    public var defaultValue: String?
    public var isSet: Bool?

    public init(key: String, prompt: String? = nil, url: String? = nil, defaultValue: String? = nil,
                isSet: Bool? = nil) {
        self.key = key
        self.prompt = prompt
        self.url = url
        self.defaultValue = defaultValue
        self.isSet = isSet
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = (try? c.decodeIfPresent(String.self, forKey: .key)) ?? ""
        prompt = try? c.decodeIfPresent(String.self, forKey: .prompt)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        defaultValue = try? c.decodeIfPresent(String.self, forKey: .defaultValue)
        isSet = try? c.decodeIfPresent(Bool.self, forKey: .isSet)
    }

    enum CodingKeys: String, CodingKey {
        case key, prompt, url
        case defaultValue = "default"
        case isSet = "is_set"
    }
}

public struct ToolsetProvider: Codable, Sendable, Equatable {
    public var name: String
    public var badge: String?
    public var tag: String?
    public var envVars: [ToolsetProviderEnvVar]
    public var postSetup: String?
    public var requiresNousAuth: Bool?
    public var isActive: Bool?
    public var status: String?

    public init(name: String, badge: String? = nil, tag: String? = nil,
                envVars: [ToolsetProviderEnvVar] = [], postSetup: String? = nil,
                requiresNousAuth: Bool? = nil, isActive: Bool? = nil, status: String? = nil) {
        self.name = name
        self.badge = badge
        self.tag = tag
        self.envVars = envVars
        self.postSetup = postSetup
        self.requiresNousAuth = requiresNousAuth
        self.isActive = isActive
        self.status = status
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        badge = try? c.decodeIfPresent(String.self, forKey: .badge)
        tag = try? c.decodeIfPresent(String.self, forKey: .tag)
        envVars = (try? c.decodeIfPresent([ToolsetProviderEnvVar].self, forKey: .envVars)) ?? []
        postSetup = try? c.decodeIfPresent(String.self, forKey: .postSetup)
        requiresNousAuth = try? c.decodeIfPresent(Bool.self, forKey: .requiresNousAuth)
        isActive = try? c.decodeIfPresent(Bool.self, forKey: .isActive)
        status = try? c.decodeIfPresent(String.self, forKey: .status)
    }

    enum CodingKeys: String, CodingKey {
        case name, badge, tag, postSetup, isActive, status
        case envVars = "env_vars"
        case requiresNousAuth = "requires_nous_auth"
    }
}

public struct ToolsetConfig: Codable, Sendable, Equatable {
    public var name: String
    public var hasCategory: Bool?
    public var providers: [ToolsetProvider]
    public var activeProvider: String?

    public init(name: String, hasCategory: Bool? = nil, providers: [ToolsetProvider] = [],
                activeProvider: String? = nil) {
        self.name = name
        self.hasCategory = hasCategory
        self.providers = providers
        self.activeProvider = activeProvider
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        hasCategory = try? c.decodeIfPresent(Bool.self, forKey: .hasCategory)
        providers = (try? c.decodeIfPresent([ToolsetProvider].self, forKey: .providers)) ?? []
        activeProvider = try? c.decodeIfPresent(String.self, forKey: .activeProvider)
    }

    enum CodingKeys: String, CodingKey {
        case name, providers
        case hasCategory = "has_category"
        case activeProvider = "active_provider"
    }
}

public struct ToolsetEnvResult: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var name: String?
    public var saved: [String]
    public var skipped: [String]
    public var isSet: [String: Bool]

    public init(ok: Bool? = nil, name: String? = nil, saved: [String] = [],
                skipped: [String] = [], isSet: [String: Bool] = [:]) {
        self.ok = ok
        self.name = name
        self.saved = saved
        self.skipped = skipped
        self.isSet = isSet
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try? c.decodeIfPresent(Bool.self, forKey: .ok)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        saved = (try? c.decodeIfPresent([String].self, forKey: .saved)) ?? []
        skipped = (try? c.decodeIfPresent([String].self, forKey: .skipped)) ?? []
        isSet = (try? c.decodeIfPresent([String: Bool].self, forKey: .isSet)) ?? [:]
    }

    enum CodingKeys: String, CodingKey {
        case ok, name, saved, skipped
        case isSet = "is_set"
    }
}

// MARK: - Config / Env / Providers

/// `GET /api/env` 单行；`redactedValue` 仅是展示占位符，**绝不能**写回 PUT/DELETE。
public struct EnvVarInfo: Codable, Sendable, Equatable {
    public var isSet: Bool
    public var redactedValue: String?
    public var description: String?
    public var url: String?
    public var category: String?
    public var isPassword: Bool?
    public var tools: [String]
    public var advanced: Bool?
    public var channelManaged: Bool?
    public var provider: String?
    public var providerLabel: String?
    public var custom: Bool?

    public init(isSet: Bool = false, redactedValue: String? = nil, description: String? = nil,
                url: String? = nil, category: String? = nil, isPassword: Bool? = nil,
                tools: [String] = [], advanced: Bool? = nil, channelManaged: Bool? = nil,
                provider: String? = nil, providerLabel: String? = nil, custom: Bool? = nil) {
        self.isSet = isSet
        self.redactedValue = redactedValue
        self.description = description
        self.url = url
        self.category = category
        self.isPassword = isPassword
        self.tools = tools
        self.advanced = advanced
        self.channelManaged = channelManaged
        self.provider = provider
        self.providerLabel = providerLabel
        self.custom = custom
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isSet = (try? c.decodeIfPresent(Bool.self, forKey: .isSet)) ?? false
        redactedValue = try? c.decodeIfPresent(String.self, forKey: .redactedValue)
        description = try? c.decodeIfPresent(String.self, forKey: .description)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        category = try? c.decodeIfPresent(String.self, forKey: .category)
        isPassword = try? c.decodeIfPresent(Bool.self, forKey: .isPassword)
        tools = (try? c.decodeIfPresent([String].self, forKey: .tools)) ?? []
        advanced = try? c.decodeIfPresent(Bool.self, forKey: .advanced)
        channelManaged = try? c.decodeIfPresent(Bool.self, forKey: .channelManaged)
        provider = try? c.decodeIfPresent(String.self, forKey: .provider)
        providerLabel = try? c.decodeIfPresent(String.self, forKey: .providerLabel)
        custom = try? c.decodeIfPresent(Bool.self, forKey: .custom)
    }

    enum CodingKeys: String, CodingKey {
        case isSet = "is_set"
        case redactedValue = "redacted_value"
        case description, url, category
        case isPassword = "is_password"
        case tools, advanced
        case channelManaged = "channel_managed"
        case provider
        case providerLabel = "provider_label"
        case custom
    }
}

public struct ConfigUpdate: Codable, Sendable, Equatable {
    /// 只提交需要改动的子树；服务端深合并，省略的键保留。
    public var config: JSONValue
    /// 仅允许 `personalities` / `agent.personalities` 的单个条目路径。
    public var unset: [[String]]?
    public var profile: String?

    public init(config: JSONValue, unset: [[String]]? = nil, profile: String? = nil) {
        self.config = config
        self.unset = unset
        self.profile = profile
    }
}

public struct RevealedEnvValue: Codable, Sendable, Equatable {
    public var key: String
    public var value: String

    public init(key: String, value: String) {
        self.key = key
        self.value = value
    }
}

public struct ProviderValidationResult: Codable, Sendable, Equatable {
    public var ok: Bool?
    public var reachable: Bool?
    public var message: String?
    public var models: [String]?
    public var resolvedBaseURL: String?

    public init(ok: Bool? = nil, reachable: Bool? = nil, message: String? = nil,
                models: [String]? = nil, resolvedBaseURL: String? = nil) {
        self.ok = ok
        self.reachable = reachable
        self.message = message
        self.models = models
        self.resolvedBaseURL = resolvedBaseURL
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try? c.decodeIfPresent(Bool.self, forKey: .ok)
        reachable = try? c.decodeIfPresent(Bool.self, forKey: .reachable)
        message = try? c.decodeIfPresent(String.self, forKey: .message)
        models = try? c.decodeIfPresent([String].self, forKey: .models)
        resolvedBaseURL = try? c.decodeIfPresent(String.self, forKey: .resolvedBaseURL)
    }

    enum CodingKeys: String, CodingKey {
        case ok, reachable, message, models
        case resolvedBaseURL = "resolved_base_url"
    }
}
