import Foundation

// MARK: - 常量：16 个 mobile_device 工具 / 9 个 grant / 14 个 operation

/// mobile_device 工具集的 grant 名称（与 `device/bridge.py::OPERATIONS` 的值一致）。
public enum MobileDeviceGrant: String, CaseIterable, Sendable {
    case calendarRead = "calendar.read"
    case calendarWrite = "calendar.write"
    case remindersRead = "reminders.read"
    case remindersWrite = "reminders.write"
    case healthRead = "health.read"
    case healthWrite = "health.write"
    case locationRead = "location.read"
    case contactsRead = "contacts.read"
    case alarmsManage = "alarms.manage"
}

/// 官方 connector 暴露的 16 个 `mobile_device` 工具（`plugin.yaml::provides_tools`）。
public enum MobileDeviceTool: String, CaseIterable, Sendable {
    case mobileDevices = "mobile_devices"
    case mobileRequestResult = "mobile_request_result"
    case mobileCalendarEvents = "mobile_calendar_events"
    case mobileCalendarCreate = "mobile_calendar_create"
    case mobileRemindersList = "mobile_reminders_list"
    case mobileReminderCreate = "mobile_reminder_create"
    case mobileReminderComplete = "mobile_reminder_complete"
    case mobileReminderUpdate = "mobile_reminder_update"
    case mobileHealthSummary = "mobile_health_summary"
    case mobileHealthLog = "mobile_health_log"
    case mobileLocation = "mobile_location"
    case mobileContactsSearch = "mobile_contacts_search"
    case mobileAlarmsList = "mobile_alarms_list"
    case mobileAlarmCreate = "mobile_alarm_create"
    case mobileTimerStart = "mobile_timer_start"
    case mobileAlarmCancel = "mobile_alarm_cancel"

    /// 工具所需 grant；`mobile_devices` / `mobile_request_result` 不要求 grant。
    public var grant: MobileDeviceGrant? {
        switch self {
        case .mobileDevices, .mobileRequestResult:
            return nil
        case .mobileCalendarEvents: return .calendarRead
        case .mobileCalendarCreate: return .calendarWrite
        case .mobileRemindersList: return .remindersRead
        case .mobileReminderCreate, .mobileReminderComplete, .mobileReminderUpdate: return .remindersWrite
        case .mobileHealthSummary: return .healthRead
        case .mobileHealthLog: return .healthWrite
        case .mobileLocation: return .locationRead
        case .mobileContactsSearch: return .contactsRead
        case .mobileAlarmsList, .mobileAlarmCreate, .mobileTimerStart, .mobileAlarmCancel: return .alarmsManage
        }
    }
}

/// 设备队列中的 14 个 operation（`OPERATIONS` 的键）。
public enum MobileDeviceOperation: String, CaseIterable, Sendable {
    case calendarEvents = "calendar.events"
    case calendarCreate = "calendar.create"
    case remindersList = "reminders.list"
    case remindersCreate = "reminders.create"
    case remindersComplete = "reminders.complete"
    case remindersUpdate = "reminders.update"
    case healthSummary = "health.summary"
    case healthLog = "health.log"
    case locationCurrent = "location.current"
    case contactsSearch = "contacts.search"
    case alarmsList = "alarms.list"
    case alarmsCreate = "alarms.create"
    case timersStart = "timers.start"
    case alarmsCancel = "alarms.cancel"

    public var grant: MobileDeviceGrant {
        switch self {
        case .calendarEvents: return .calendarRead
        case .calendarCreate: return .calendarWrite
        case .remindersList: return .remindersRead
        case .remindersCreate, .remindersComplete, .remindersUpdate: return .remindersWrite
        case .healthSummary: return .healthRead
        case .healthLog: return .healthWrite
        case .locationCurrent: return .locationRead
        case .contactsSearch: return .contactsRead
        case .alarmsList, .alarmsCreate, .timersStart, .alarmsCancel: return .alarmsManage
        }
    }
}

/// App 版本在 grants 之外声明的能力（`device/bridge.py::FEATURES`）。
public enum MobileDeviceFeature: String, CaseIterable, Sendable {
    case remindersUpdate = "reminders.update"
    case remindersQuery = "reminders.query"
}

/// 官方 connector 的常量与白名单集合。
public enum MobileDeviceCatalog {
    public static let toolNames: [String] = MobileDeviceTool.allCases.map(\.rawValue)
    public static let grantNames: [String] = MobileDeviceGrant.allCases.map(\.rawValue)
    public static let operationNames: [String] = MobileDeviceOperation.allCases.map(\.rawValue)
    public static let featureNames: [String] = MobileDeviceFeature.allCases.map(\.rawValue)
    public static let contactFields: Set<String> = ["phone", "email", "birthday", "address"]
    public static let healthIntervals: Set<String> = ["hour", "day", "week", "month"]

    public static let healthWriteMetrics: Set<String> = [
        "weight", "body_fat", "dietary_energy", "protein", "carbohydrates", "fat", "sugar", "fiber",
        "sodium", "caffeine", "water", "mindful_minutes",
    ]

    public static let healthMetrics: Set<String> = healthWriteMetrics.union([
        "steps", "walking_running_distance", "cycling_distance", "flights_climbed", "active_energy",
        "resting_energy", "exercise_minutes", "stand_minutes", "heart_rate", "resting_heart_rate",
        "walking_heart_rate", "heart_rate_variability", "vo2_max", "respiratory_rate", "blood_oxygen",
        "blood_pressure", "blood_glucose", "wrist_temperature", "lean_body_mass", "body_mass_index",
        "height", "sleep", "workouts",
    ])
}

/// connector 的限制常量（`device/bridge.py` / `dashboard/device_api.py` / `openapi.yaml`）。
public enum MobileDeviceLimits {
    /// 注册体 `grants` 最多 16 项。
    public static let maxGrants = 16
    /// 注册体 `features` 最多 64 项。
    public static let maxFeatures = 64
    public static let nameMinLength = 1
    public static let nameMaxLength = 128
    public static let tokenMinLength = 32
    public static let tokenMaxLength = 128
    public static let deviceIDMaxLength = 128
    public static let maxCalendarIDs = 128
    public static let maxCalendars = 128
    /// 同设备单次 claim 最多 4 条。
    public static let maxPendingPerClaim = 4
    /// claim 租约 35 秒。
    public static let claimLeaseSeconds: TimeInterval = 35
    /// 每 profile 最多 32 条 pending/running。
    public static let maxPendingRequests = 32
    public static let maxRequestArgumentsBytes = 16000
    public static let maxResultBytes = 128000
    public static let defaultRequestTTL = 300
    public static let minRequestTTL = 15
    public static let maxRequestTTL = 900
    public static let requestRetentionSeconds: TimeInterval = 24 * 60 * 60
    public static let spentKeyRetentionSeconds: TimeInterval = 30 * 24 * 60 * 60
    /// `GET setup` 的 protocol_version / plugin version（参考值，不用于 route 注册）。
    public static let protocolVersion = 2
    public static let pluginVersion = "2.0.4"
    /// `Completion.lease` 固定长度（FastAPI `min_length=32, max_length=32`）。
    public static let leaseLength = 32
}

// MARK: - Push pairing models

/// `source` 字段取值（`platforms.push` / 环境变量 / 插件 pairing.json）。
public enum PushPairingSource {
    public static let plugin = "plugin"
    public static let environment = "environment"
    public static let config = "config"
}

/// `POST /pair` 请求体：`{relay_url, install_key?}`。
public struct PushPairRequest: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public var relayURL: String
    public var installKey: String?

    public init(relayURL: String, installKey: String? = nil) {
        self.relayURL = relayURL
        self.installKey = installKey
    }

    public enum CodingKeys: String, CodingKey {
        case relayURL = "relay_url"
        case installKey = "install_key"
    }

    public var description: String {
        "PushPairRequest(relayURL: \(relayURL), installKey: \(installKey == nil ? "-" : "***"))"
    }

    public var debugDescription: String { description }
}

/// `POST /pair` 响应：`{install_key, install_id, preview_key, relay_url, source, notifications_ready}`。
/// `installKey` 与 `previewKey` 是密钥材料，仅交给 App Keychain；本类型不会落盘，`description` 已脱敏。
public struct PushPairResult: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public var installKey: String
    public var installID: String
    public var previewKey: String
    public var relayURL: String
    public var source: String
    public var notificationsReady: Bool

    public init(
        installKey: String,
        installID: String,
        previewKey: String,
        relayURL: String,
        source: String,
        notificationsReady: Bool
    ) {
        self.installKey = installKey
        self.installID = installID
        self.previewKey = previewKey
        self.relayURL = relayURL
        self.source = source
        self.notificationsReady = notificationsReady
    }

    public enum CodingKeys: String, CodingKey {
        case installKey = "install_key"
        case installID = "install_id"
        case previewKey = "preview_key"
        case relayURL = "relay_url"
        case source
        case notificationsReady = "notifications_ready"
    }

    public var description: String {
        "PushPairResult(installID: \(installID), relayURL: \(relayURL), source: \(source), notificationsReady: \(notificationsReady), installKey: ***, previewKey: ***)"
    }

    public var debugDescription: String { description }
}

/// `GET /pair` 与 `DELETE /pair` 响应：`{paired, install_id, relay_url, source, notifications_ready}`。
public struct PushPairStatus: Codable, Sendable, Equatable {
    public var paired: Bool
    public var installID: String?
    public var relayURL: String?
    public var source: String?
    public var notificationsReady: Bool

    public init(paired: Bool, installID: String? = nil, relayURL: String? = nil, source: String? = nil, notificationsReady: Bool) {
        self.paired = paired
        self.installID = installID
        self.relayURL = relayURL
        self.source = source
        self.notificationsReady = notificationsReady
    }

    public enum CodingKeys: String, CodingKey {
        case paired
        case installID = "install_id"
        case relayURL = "relay_url"
        case source
        case notificationsReady = "notifications_ready"
    }
}

// MARK: - Device models

public struct MobileDeviceCalendarScope: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var writable: Bool

    public init(id: String, title: String, writable: Bool) {
        self.id = id
        self.title = title
        self.writable = writable
    }
}

/// `PUT /devices/{device_id}` 的 `scope`：Calendar / Health / Contacts 的共享范围。
public struct MobileDeviceScope: Codable, Sendable, Equatable {
    public var calendarIDs: [String]
    public var calendars: [MobileDeviceCalendarScope]
    public var healthMetrics: [String]
    public var healthWriteMetrics: [String]?
    public var contactFields: [String]

    public init(
        calendarIDs: [String] = [],
        calendars: [MobileDeviceCalendarScope] = [],
        healthMetrics: [String] = [],
        healthWriteMetrics: [String]? = nil,
        contactFields: [String] = []
    ) {
        self.calendarIDs = calendarIDs
        self.calendars = calendars
        self.healthMetrics = healthMetrics
        self.healthWriteMetrics = healthWriteMetrics
        self.contactFields = contactFields
    }

    public enum CodingKeys: String, CodingKey {
        case calendarIDs = "calendar_ids"
        case calendars
        case healthMetrics = "health_metrics"
        case healthWriteMetrics = "health_write_metrics"
        case contactFields = "contact_fields"
    }
}

/// `PUT /devices/{device_id}` 请求体：`{name, grants, token, scope, features?}`。
/// `token` 为设备配对密钥，`description` 已脱敏；由 App Keychain 持有，本类型不落盘。
public struct MobileDeviceRegistration: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public var name: String
    public var grants: [String]
    public var token: String
    public var scope: MobileDeviceScope
    public var features: [String]?

    public init(
        name: String,
        grants: [String],
        token: String,
        scope: MobileDeviceScope = MobileDeviceScope(),
        features: [String]? = nil
    ) {
        self.name = name
        self.grants = grants
        self.token = token
        self.scope = scope
        self.features = features
    }

    public var description: String {
        "MobileDeviceRegistration(name: \(name), grants: \(grants.count), token: ***, features: \(features?.count ?? 0))"
    }

    public var debugDescription: String { description }
}

public struct MobileDeviceRegistrationResult: Codable, Sendable, Equatable {
    public var status: String

    public init(status: String) {
        self.status = status
    }
}

/// 设备队列中的请求记录（`Store._public`，claim 时额外带 `lease`）。
public struct MobileDeviceRequest: Codable, Sendable, Equatable {
    public var id: String
    public var profile: String?
    public var deviceID: String?
    public var operation: String
    public var arguments: JSONValue
    public var status: String
    public var createdAt: Double
    public var expiresAt: Double
    public var result: JSONValue?
    public var lease: String?

    public init(
        id: String,
        profile: String? = nil,
        deviceID: String? = nil,
        operation: String,
        arguments: JSONValue = .object([:]),
        status: String,
        createdAt: Double,
        expiresAt: Double,
        result: JSONValue? = nil,
        lease: String? = nil
    ) {
        self.id = id
        self.profile = profile
        self.deviceID = deviceID
        self.operation = operation
        self.arguments = arguments
        self.status = status
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.result = result
        self.lease = lease
    }

    public enum CodingKeys: String, CodingKey {
        case id, profile, operation, arguments, status, result, lease
        case deviceID = "device_id"
        case createdAt = "created_at"
        case expiresAt = "expires_at"
    }
}

/// `POST /devices/{device_id}/pending` 响应：`{requests: [...]}`。
public struct MobileDevicePendingResponse: Codable, Sendable, Equatable {
    public var requests: [MobileDeviceRequest]

    public init(requests: [MobileDeviceRequest]) {
        self.requests = requests
    }
}

/// 设备回传结果的状态（`bridge.py::complete` / `openapi.yaml::DeviceResult`）。
public enum MobileDeviceResultStatus: String, Codable, CaseIterable, Sendable {
    case succeeded
    case unavailable
    case failed
}

/// `POST /devices/{device_id}/results/{request_id}` 的 `result`：`{status, data?, error?, observed_at}`。
public struct MobileDeviceResult: Codable, Sendable, Equatable {
    public var status: MobileDeviceResultStatus
    public var data: JSONValue?
    public var error: String?
    public var observedAt: String

    public init(
        status: MobileDeviceResultStatus,
        data: JSONValue? = nil,
        error: String? = nil,
        observedAt: String
    ) {
        self.status = status
        self.data = data
        self.error = error
        self.observedAt = observedAt
    }

    public enum CodingKeys: String, CodingKey {
        case status, data, error
        case observedAt = "observed_at"
    }
}

/// `POST /devices/{device_id}/results/{request_id}` 请求体：`{lease, result}`。
public struct MobileDeviceCompletion: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    public var lease: String
    public var result: MobileDeviceResult

    public init(lease: String, result: MobileDeviceResult) {
        self.lease = lease
        self.result = result
    }

    public var description: String {
        "MobileDeviceCompletion(lease: ***, result.status: \(result.status.rawValue))"
    }

    public var debugDescription: String { description }
}

// MARK: - Pairing validation

/// `POST /pair` 的本地校验，规则与文案来自 `push/pairing.py`；错误正文只报字段与规则，不回显值。
public enum PushPairingValidator {
    public static let relayURLRule = "The push relay URL must start with https:// (http:// only for localhost)."
    public static let relayURLUserinfoRule = "The push relay URL must not carry a user name or password (user:pass@)."
    public static let relayURLQueryRule = "The push relay URL must not carry a query string (?) or fragment (#)."
    public static let relayURLPortRule = "The push relay URL's port must be a number from 1 to 65535."
    public static let relayURLCharactersRule = "The push relay URL must not contain spaces, tabs, line breaks or other control characters."
    public static let installKeyRule = "The install key must be 32 to 256 URL-safe characters (letters, digits, '-' or '_')."
    public static let installKeyRegexDescription = "^[A-Za-z0-9_-]{32,256}$"

    public static func validateRelayURL(_ relayURL: String) throws {
        let candidate = strippedTrailingSlashes(relayURL)
        if let problem = relayURLProblem(candidate) {
            throw NexusHermesError.server(status: 400, message: "Invalid relay_url. \(problem)")
        }
    }

    public static func validateInstallKey(_ installKey: String) throws {
        guard isInstallKeyValid(installKey) else {
            throw NexusHermesError.server(status: 400, message: "Invalid install_key. \(installKeyRule)")
        }
    }

    public static func isInstallKeyValid(_ installKey: String) -> Bool {
        let count = installKey.count
        guard count >= 32, count <= 256 else { return false }
        return installKey.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            guard v < 0x80 else { return false }
            let isDigit = v >= 48 && v <= 57
            let isUpper = v >= 65 && v <= 90
            let isLower = v >= 97 && v <= 122
            return isDigit || isUpper || isLower || v == 45 || v == 95
        }
    }

    /// 返回拒绝原因；nil 表示合法。
    public static func relayURLProblem(_ raw: String) -> String? {
        guard !raw.isEmpty else { return relayURLRule }
        if raw.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value >= 0x7F }) {
            return relayURLCharactersRule
        }
        guard let schemeSeparator = raw.range(of: "://") else { return relayURLRule }
        let scheme = raw[..<schemeSeparator.lowerBound].lowercased()
        let remainder = String(raw[schemeSeparator.upperBound...])
        let authority: String
        if let slash = remainder.firstIndex(of: "/") {
            authority = String(remainder[..<slash])
        } else {
            authority = remainder
        }
        guard !authority.isEmpty else { return relayURLRule }
        if authority.contains("@") { return relayURLUserinfoRule }
        if raw.contains("?") || raw.contains("#") { return relayURLQueryRule }

        var host = ""
        var portString: String?
        if authority.hasPrefix("[") {
            guard let close = authority.firstIndex(of: "]") else { return relayURLRule }
            let hostStart = authority.index(after: authority.startIndex)
            host = String(authority[hostStart..<close])
            let rest = authority[authority.index(after: close)...]
            if rest.isEmpty {
                // no port
            } else if rest.hasPrefix(":") {
                portString = String(rest.dropFirst())
            } else {
                return relayURLRule
            }
        } else {
            let pieces = authority.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            host = String(pieces[0])
            if pieces.count > 1 { portString = String(pieces[1]) }
        }
        guard !host.isEmpty else { return relayURLRule }
        if let portString {
            guard !portString.isEmpty,
                  portString.allSatisfy({ $0.isNumber }),
                  let port = Int(portString),
                  (1...65535).contains(port) else {
                return relayURLPortRule
            }
        }
        let lowerHost = host.lowercased()
        let allowed: Bool
        if scheme == "https" {
            allowed = true
        } else if scheme == "http" {
            allowed = ["127.0.0.1", "localhost", "::1"].contains(lowerHost)
        } else {
            allowed = false
        }
        return allowed ? nil : relayURLRule
    }

    private static func strippedTrailingSlashes(_ value: String) -> String {
        var result = value
        while result.hasSuffix("/") { result.removeLast() }
        return result
    }
}

// MARK: - Device validation

/// 设备注册/队列请求的本地校验（对齐 `dashboard/device_api.py`、`openapi.yaml`、`device/bridge.py`）。
/// 422 表示 FastAPI 请求体约束；409 表示 bridge 拒绝；401 表示缺少/过短的设备 token。
public enum MobileDeviceValidator {
    public static func validateDeviceID(_ deviceID: String) throws {
        guard !deviceID.isEmpty, deviceID.count <= MobileDeviceLimits.deviceIDMaxLength else {
            throw NexusHermesError.conflict("Invalid device registration")
        }
    }

    public static func validateDeviceToken(_ token: String) throws {
        guard token.count >= MobileDeviceLimits.tokenMinLength else {
            throw NexusHermesError.unauthorized("Device pairing token required")
        }
    }

    public static func validateRegistration(_ registration: MobileDeviceRegistration, deviceID: String? = nil) throws {
        if let deviceID { try validateDeviceID(deviceID) }
        guard (MobileDeviceLimits.nameMinLength...MobileDeviceLimits.nameMaxLength).contains(registration.name.count) else {
            throw NexusHermesError.server(status: 422, message: "name must be 1 to 128 characters")
        }
        guard registration.grants.count <= MobileDeviceLimits.maxGrants else {
            throw NexusHermesError.server(status: 422, message: "grants must contain at most 16 items")
        }
        let knownGrants = Set(MobileDeviceCatalog.grantNames)
        guard registration.grants.allSatisfy({ knownGrants.contains($0) }) else {
            throw NexusHermesError.conflict("Unknown permission")
        }
        guard (MobileDeviceLimits.tokenMinLength...MobileDeviceLimits.tokenMaxLength).contains(registration.token.count) else {
            throw NexusHermesError.server(status: 422, message: "token must be 32 to 128 characters")
        }
        if let features = registration.features {
            guard features.count <= MobileDeviceLimits.maxFeatures else {
                throw NexusHermesError.server(status: 422, message: "features must contain at most 64 items")
            }
        }
        try validateScope(registration.scope)
    }

    public static func validateScope(_ scope: MobileDeviceScope) throws {
        guard scope.calendarIDs.count <= MobileDeviceLimits.maxCalendarIDs else {
            throw NexusHermesError.conflict("Invalid calendar selection")
        }
        guard scope.calendarIDs.allSatisfy({ !$0.isEmpty && $0.count <= 256 }) else {
            throw NexusHermesError.conflict("Invalid calendar selection")
        }
        guard scope.healthMetrics.allSatisfy({ MobileDeviceCatalog.healthMetrics.contains($0) }) else {
            throw NexusHermesError.conflict("Invalid Health selection")
        }
        if let write = scope.healthWriteMetrics {
            guard write.allSatisfy({ MobileDeviceCatalog.healthWriteMetrics.contains($0) }) else {
                throw NexusHermesError.conflict("Invalid Health logging selection")
            }
        }
        guard scope.contactFields.allSatisfy({ MobileDeviceCatalog.contactFields.contains($0) }) else {
            throw NexusHermesError.conflict("Invalid contact detail selection")
        }
        guard scope.calendars.count <= MobileDeviceLimits.maxCalendars else {
            throw NexusHermesError.conflict("Invalid calendar details")
        }
        let selectedIDs = Set(scope.calendarIDs)
        guard scope.calendars.allSatisfy({ selectedIDs.contains($0.id) }) else {
            throw NexusHermesError.conflict("Calendar details must belong to a selected calendar")
        }
    }

    public static func validateCompletion(lease: String, result: MobileDeviceResult) throws {
        guard lease.count == MobileDeviceLimits.leaseLength else {
            throw NexusHermesError.server(status: 422, message: "lease must be exactly 32 characters")
        }
        let encodedSize = (try? JSONEncoder().encode(result).count) ?? Int.max
        guard encodedSize <= MobileDeviceLimits.maxResultBytes else {
            throw NexusHermesError.conflict("Invalid device result")
        }
    }
}
