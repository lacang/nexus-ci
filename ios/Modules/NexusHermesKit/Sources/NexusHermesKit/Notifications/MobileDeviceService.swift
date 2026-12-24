import Foundation

/// Hermes 移动 connector 的设备授权与设备队列服务。
///
/// 支持：
/// - `PUT /api/plugins/hermes-mobile-app-connector/devices/{device_id}?profile=`（dashboard 认证）
/// - `POST .../devices/{device_id}/pending?profile=`（`X-Hermes-Mobile-Device-Token`）
/// - `POST .../devices/{device_id}/results/{request_id}?profile=`（`X-Hermes-Mobile-Device-Token`）
///
/// 设备队列请求默认继承 `HTTPClient` 的 `authProvider`（dashboard Bearer/session token）；
/// 部署若只要求设备 token，可显式传 `auth: .none`。设备 token 始终通过
/// `X-Hermes-Mobile-Device-Token` 头发送，不写日志。
public struct HermesMobileDeviceService: Sendable {
    public let http: HTTPClient

    public init(http: HTTPClient) {
        self.http = http
    }

    public static let basePath = "api/plugins/hermes-mobile-app-connector"
    public static let deviceTokenHeader = "X-Hermes-Mobile-Device-Token"

    // MARK: - Device registration

    public func registerDevice(
        deviceID: String,
        registration: MobileDeviceRegistration,
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> MobileDeviceRegistrationResult {
        try MobileDeviceValidator.validateRegistration(registration, deviceID: deviceID)
        let path = "\(Self.basePath)/devices/\(Self.pathSegment(deviceID))"
        return try await http.json(
            MobileDeviceRegistrationResult.self,
            path: path,
            method: "PUT",
            query: Self.profileQuery(profile),
            body: try http.encodeJSON(registration),
            auth: auth,
            timeout: timeout
        )
    }

    // MARK: - Pending claim（单次最多 4 条，租约 35s）

    public func claimPending(
        deviceID: String,
        deviceToken: String,
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> MobileDevicePendingResponse {
        try MobileDeviceValidator.validateDeviceID(deviceID)
        try MobileDeviceValidator.validateDeviceToken(deviceToken)
        let path = "\(Self.basePath)/devices/\(Self.pathSegment(deviceID))/pending"
        return try await http.json(
            MobileDevicePendingResponse.self,
            path: path,
            method: "POST",
            query: Self.profileQuery(profile),
            headers: [Self.deviceTokenHeader: deviceToken],
            auth: auth,
            timeout: timeout
        )
    }

    // MARK: - Result submission

    public func submitResult(
        deviceID: String,
        requestID: String,
        completion: MobileDeviceCompletion,
        deviceToken: String,
        profile: String? = nil,
        auth: HTTPAuth? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> MobileDeviceRequest {
        try MobileDeviceValidator.validateDeviceID(deviceID)
        try MobileDeviceValidator.validateDeviceToken(deviceToken)
        guard !requestID.isEmpty else {
            throw NexusHermesError.server(status: 400, message: "request_id is required")
        }
        try MobileDeviceValidator.validateCompletion(lease: completion.lease, result: completion.result)
        let path = "\(Self.basePath)/devices/\(Self.pathSegment(deviceID))/results/\(Self.pathSegment(requestID))"
        return try await http.json(
            MobileDeviceRequest.self,
            path: path,
            method: "POST",
            query: Self.profileQuery(profile),
            body: try http.encodeJSON(completion),
            headers: [Self.deviceTokenHeader: deviceToken],
            auth: auth,
            timeout: timeout
        )
    }

    // MARK: - Helpers

    /// 对 URL path 段做百分号编码，避免 device_id/request_id 中的 `/`、`?`、`#` 改变路由。
    static func pathSegment(_ value: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    static func profileQuery(_ profile: String?) -> [String: String] {
        guard let profile, !profile.isEmpty else { return [:] }
        return ["profile": profile]
    }
}
