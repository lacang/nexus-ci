import Foundation

/// 配置、环境变量（脱敏/显式揭示）与 provider 凭据校验。
///
/// 安全约定：
/// - `GET /api/env` 只返回脱敏预览；`setEnv` / `saveToolsetEnv` 在客户端即拒绝把预览占位符写回。
/// - `revealEnv` 会返回真实密钥，必须在用户明确操作后调用；**不要**记录返回值/请求。
public struct ConfigEnvironmentCapabilitiesService: Sendable {
    public let http: HTTPClient

    public init(http: HTTPClient) {
        self.http = http
    }

    /// `GET /api/config`（`include_defaults` 默认 true；返回当前 config.yaml 的 JSON）
    public func config(profile: String? = nil, includeDefaults: Bool = true) async throws -> JSONValue {
        let extra = ["include_defaults": includeDefaults ? "true" : "false"]
        return try await CapabilitiesHTTP.jsonValue(
            http,
            path: "api/config",
            query: CapabilitiesHTTP.query(profile: profile, extra: extra)
        )
    }

    /// `PUT /api/config`：深合并保存；仅允许 `personalities` / `agent.personalities` 的条目级 unset。
    /// 包管理安装（NixOS）保存会返回 409；不要重试。
    public func updateConfig(_ update: ConfigUpdate) async throws -> OKResult {
        try await CapabilitiesHTTP.putJSON(
            http,
            OKResult.self,
            path: "api/config",
            body: update,
            query: CapabilitiesHTTP.query(profile: update.profile)
        )
    }

    /// `GET /api/config/defaults`（公开、只读）
    public func configDefaults() async throws -> JSONValue {
        try await CapabilitiesHTTP.jsonValue(http, path: "api/config/defaults")
    }

    /// `GET /api/config/schema`
    public func configSchema(profile: String? = nil) async throws -> JSONValue {
        try await CapabilitiesHTTP.jsonValue(
            http,
            path: "api/config/schema",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `GET /api/env`：按变量名返回脱敏信息（`redacted_value` 只是占位符）。
    public func env(profile: String? = nil) async throws -> [String: EnvVarInfo] {
        try await http.getJSON(
            [String: EnvVarInfo].self,
            path: "api/env",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `PUT /api/env`：写入一个环境变量（真实密钥）。
    /// 若值为脱敏占位符（`«redacted:…»`、`«redacted-secret»`、`***`、`abcd...wxyz`）
    /// 在发请求前即拒绝，避免把预览写回。
    public func setEnv(
        key: String,
        value: String,
        profile: String? = nil,
        providerSetup: Bool? = nil
    ) async throws -> JSONValue {
        if EnvRedaction.isRedactedPreview(value) {
            throw NexusHermesError.protocolViolation(
                "Refusing to save a redacted credential preview for \(key); re-enter the full secret to replace it."
            )
        }
        struct Body: Encodable {
            let key: String
            let value: String
            let providerSetup: Bool?
            enum CodingKeys: String, CodingKey {
                case key, value
                case providerSetup = "provider_setup"
            }
        }
        return try await CapabilitiesHTTP.putJSON(
            http,
            JSONValue.self,
            path: "api/env",
            body: Body(key: key, value: value, providerSetup: providerSetup),
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `DELETE /api/env`（body `{"key": ...}`）。
    public func deleteEnv(key: String, profile: String? = nil) async throws -> JSONValue {
        struct Body: Encodable { let key: String }
        let body = try http.encodeJSON(Body(key: key))
        return try await CapabilitiesHTTP.deleteJSON(
            http,
            path: "api/env",
            query: CapabilitiesHTTP.query(profile: profile),
            body: body
        )
    }

    /// `POST /api/env/reveal`：返回单个环境变量真实值。
    ///
    /// **高风险**：仅应在用户明确要求“查看/复制”时调用；服务端限流（5 次/30s）、
    /// 需要 session token 且写审计日志。调用方负责不打印、不落盘、不进入日志。
    public func revealEnv(key: String, profile: String? = nil) async throws -> RevealedEnvValue {
        struct Body: Encodable { let key: String }
        return try await CapabilitiesHTTP.postJSON(
            http,
            RevealedEnvValue.self,
            path: "api/env/reveal",
            body: Body(key: key),
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `POST /api/providers/validate`：先探测再保存；`reachable=false` 表示网络不可达，
    /// 调用方可按产品策略决定是否仍允许保存。
    public func validateProvider(
        key: String,
        value: String,
        apiKey: String? = nil,
        profile: String? = nil
    ) async throws -> ProviderValidationResult {
        struct Body: Encodable {
            let key: String
            let value: String
            let apiKey: String?
            enum CodingKeys: String, CodingKey {
                case key, value
                case apiKey = "api_key"
            }
        }
        return try await CapabilitiesHTTP.postJSON(
            http,
            ProviderValidationResult.self,
            path: "api/providers/validate",
            body: Body(key: key, value: value, apiKey: apiKey),
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }
}
