import Foundation

/// 工具集（toolset）、provider/model 选择与终端后端（Dashboard 管理面）。
public struct ToolsetsCapabilitiesService: Sendable {
    public let http: HTTPClient

    public init(http: HTTPClient) {
        self.http = http
    }

    /// `GET /api/tools/toolsets`（数组；空列表 `[]`）。
    public func toolsets(profile: String? = nil) async throws -> [ToolsetInfo] {
        try await http.getJSON(
            [ToolsetInfo].self,
            path: "api/tools/toolsets",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `PUT /api/tools/toolsets/{name}`：启用/禁用工具集（可能触发后台 post-setup 安装）。
    public func setToolsetEnabled(
        name: String,
        enabled: Bool,
        profile: String? = nil
    ) async throws -> ToolsetToggleResult {
        struct Body: Encodable { let enabled: Bool }
        return try await CapabilitiesHTTP.putJSON(
            http,
            ToolsetToggleResult.self,
            path: "api/tools/toolsets/\(CapabilitiesHTTP.pathComponent(name))",
            body: Body(enabled: enabled),
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `GET /api/tools/toolsets/{name}/config`
    public func toolsetConfig(name: String, profile: String? = nil) async throws -> ToolsetConfig {
        try await http.getJSON(
            ToolsetConfig.self,
            path: "api/tools/toolsets/\(CapabilitiesHTTP.pathComponent(name))/config",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `GET /api/tools/toolsets/{name}/models?provider=...`
    public func toolsetModels(
        name: String,
        provider: String? = nil,
        profile: String? = nil
    ) async throws -> JSONValue {
        var extra: [String: String] = [:]
        if let provider, !provider.isEmpty { extra["provider"] = provider }
        return try await CapabilitiesHTTP.jsonValue(
            http,
            path: "api/tools/toolsets/\(CapabilitiesHTTP.pathComponent(name))/models",
            query: CapabilitiesHTTP.query(profile: profile, extra: extra)
        )
    }

    /// `PUT /api/tools/toolsets/{name}/model`
    public func setToolsetModel(
        name: String,
        model: String,
        provider: String? = nil,
        profile: String? = nil
    ) async throws -> JSONValue {
        struct Body: Encodable { let model: String; let provider: String? }
        return try await CapabilitiesHTTP.putJSON(
            http,
            JSONValue.self,
            path: "api/tools/toolsets/\(CapabilitiesHTTP.pathComponent(name))/model",
            body: Body(model: model, provider: provider),
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `PUT /api/tools/toolsets/{name}/provider`
    /// `capability` 仅 `web` 支持：`search` / `extract`；留空写整工具集 provider。
    public func setToolsetProvider(
        name: String,
        provider: String,
        capability: String? = nil,
        profile: String? = nil
    ) async throws -> JSONValue {
        struct Body: Encodable { let provider: String; let capability: String? }
        return try await CapabilitiesHTTP.putJSON(
            http,
            JSONValue.self,
            path: "api/tools/toolsets/\(CapabilitiesHTTP.pathComponent(name))/provider",
            body: Body(provider: provider, capability: capability),
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `PUT /api/tools/toolsets/{name}/env`：空值表示保持不变；拒绝写入脱敏占位符。
    /// 服务端只允许该工具集可见 provider 的 env 键；未知键返回 400。
    public func saveToolsetEnv(
        name: String,
        env: [String: String],
        profile: String? = nil
    ) async throws -> ToolsetEnvResult {
        for (key, value) in env {
            if EnvRedaction.isRedactedPreview(value) {
                throw NexusHermesError.protocolViolation(
                    "Refusing to save redacted preview for \(key); re-enter the full secret to replace it."
                )
            }
        }
        struct Body: Encodable { let env: [String: String] }
        return try await CapabilitiesHTTP.putJSON(
            http,
            ToolsetEnvResult.self,
            path: "api/tools/toolsets/\(CapabilitiesHTTP.pathComponent(name))/env",
            body: Body(env: env),
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `POST /api/tools/toolsets/{name}/post-setup`（后台安装动作）
    public func runToolsetPostSetup(
        name: String,
        key: String,
        profile: String? = nil
    ) async throws -> JSONValue {
        struct Body: Encodable { let key: String }
        return try await CapabilitiesHTTP.postJSON(
            http,
            JSONValue.self,
            path: "api/tools/toolsets/\(CapabilitiesHTTP.pathComponent(name))/post-setup",
            body: Body(key: key),
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `GET /api/tools/terminal/backends`（返回 `{active, backends}`）
    public func terminalBackends(profile: String? = nil) async throws -> JSONValue {
        try await CapabilitiesHTTP.jsonValue(
            http,
            path: "api/tools/terminal/backends",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `PUT /api/tools/terminal/backend`
    public func setTerminalBackend(backend: String, profile: String? = nil) async throws -> JSONValue {
        struct Body: Encodable { let backend: String }
        return try await CapabilitiesHTTP.putJSON(
            http,
            JSONValue.self,
            path: "api/tools/terminal/backend",
            body: Body(backend: backend),
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }
}
