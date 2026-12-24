import Foundation

/// Hermes 移动 connector 的 push 配对服务（`/api/plugins/hermes-mobile-app-connector/pair`）。
///
/// 认证：dashboard 认证（`HTTPClient.authProvider` 或显式 `auth`）。
/// 不实现 relay 出站 `/notify`、`/activity`、`/devices/{id}/wake`（私有 relay 未开源，见 SERVICES-B.md）。
public struct HermesPushPairingService: Sendable {
    public let http: HTTPClient

    public init(http: HTTPClient) {
        self.http = http
    }

    public static let basePath = "api/plugins/hermes-mobile-app-connector/pair"

    // MARK: - GET /pair

    public func status(
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> PushPairStatus {
        try await http.json(
            PushPairStatus.self,
            path: Self.basePath,
            method: "GET",
            query: Self.profileQuery(profile),
            auth: auth,
            timeout: timeout
        )
    }

    // MARK: - POST /pair

    /// 配对：未配对时生成/采用 install_key；已配对且同 key 时幂等返回；不同 key 服务端 409。
    /// 返回值包含 `installKey` / `previewKey` 密钥材料，调用方必须只存 Keychain，不得写入日志/磁盘。
    public func pair(
        relayURL: String,
        installKey: String? = nil,
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> PushPairResult {
        try PushPairingValidator.validateRelayURL(relayURL)
        if let installKey {
            try PushPairingValidator.validateInstallKey(installKey)
        }
        let request = PushPairRequest(relayURL: relayURL, installKey: installKey)
        return try await sendPair(request, profile: profile, auth: auth, timeout: timeout)
    }

    public func pair(
        _ request: PushPairRequest,
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> PushPairResult {
        try PushPairingValidator.validateRelayURL(request.relayURL)
        if let installKey = request.installKey {
            try PushPairingValidator.validateInstallKey(installKey)
        }
        return try await sendPair(request, profile: profile, auth: auth, timeout: timeout)
    }

    private func sendPair(
        _ request: PushPairRequest,
        profile: String?,
        auth: HTTPAuth?,
        timeout: TimeInterval?
    ) async throws -> PushPairResult {
        try await http.json(
            PushPairResult.self,
            path: Self.basePath,
            method: "POST",
            query: Self.profileQuery(profile),
            body: try http.encodeJSON(request),
            auth: auth,
            timeout: timeout
        )
    }

    // MARK: - DELETE /pair

    /// 只删除插件自己的 `pairing.json`；平台/环境变量配置与 preview key 保留，响应为剩余状态。
    public func unpair(
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> PushPairStatus {
        try await http.json(
            PushPairStatus.self,
            path: Self.basePath,
            method: "DELETE",
            query: Self.profileQuery(profile),
            auth: auth,
            timeout: timeout
        )
    }

    static func profileQuery(_ profile: String?) -> [String: String] {
        guard let profile, !profile.isEmpty else { return [:] }
        return ["profile": profile]
    }
}
