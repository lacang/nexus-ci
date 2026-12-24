import Foundation

/// 定时任务的有限重复值：服务端接受整数或字符串（`forever` / `once` / `"3"`）。
public enum CronRepeatValue: Sendable, Equatable, Encodable {
    case count(Int)
    case text(String)

    public static let forever = CronRepeatValue.text("forever")
    public static let once = CronRepeatValue.text("once")

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .count(let value):
            try container.encode(value)
        case .text(let value):
            try container.encode(value)
        }
    }
}

/// `POST /api/cron/jobs` 请求体。可选字段为 nil 时不发送；`paused` / `deliver` 等使用服务端默认值。
public struct CronJobCreate: Encodable, Sendable, Equatable {
    public var paused: Bool
    public var pausedReason: String?
    public var prompt: String
    public var schedule: String
    public var name: String
    public var deliver: String
    public var repeatRule: CronRepeatValue?
    public var skills: [String]?
    public var model: String?
    public var provider: String?
    public var baseURL: String?
    public var script: String?
    public var contextFrom: JSONValue?
    public var enabledToolsets: [String]?
    public var workdir: String?
    public var noAgent: Bool
    public var timezone: String?
    public var graceMinutes: Int?
    public var catchUp: Bool?
    public var wrapResponse: Bool?

    public init(
        schedule: String,
        prompt: String = "",
        name: String = "",
        deliver: String = "local",
        paused: Bool = false,
        pausedReason: String? = nil,
        repeatRule: CronRepeatValue? = nil,
        skills: [String]? = nil,
        model: String? = nil,
        provider: String? = nil,
        baseURL: String? = nil,
        script: String? = nil,
        contextFrom: JSONValue? = nil,
        enabledToolsets: [String]? = nil,
        workdir: String? = nil,
        noAgent: Bool = false,
        timezone: String? = nil,
        graceMinutes: Int? = nil,
        catchUp: Bool? = nil,
        wrapResponse: Bool? = nil
    ) {
        self.schedule = schedule
        self.prompt = prompt
        self.name = name
        self.deliver = deliver
        self.paused = paused
        self.pausedReason = pausedReason
        self.repeatRule = repeatRule
        self.skills = skills
        self.model = model
        self.provider = provider
        self.baseURL = baseURL
        self.script = script
        self.contextFrom = contextFrom
        self.enabledToolsets = enabledToolsets
        self.workdir = workdir
        self.noAgent = noAgent
        self.timezone = timezone
        self.graceMinutes = graceMinutes
        self.catchUp = catchUp
        self.wrapResponse = wrapResponse
    }

    enum CodingKeys: String, CodingKey {
        case paused, prompt, schedule, name, deliver, skills, model, provider, script
        case repeatRule = "repeat"
        case timezone, workdir
        case pausedReason = "paused_reason"
        case baseURL = "base_url"
        case contextFrom = "context_from"
        case enabledToolsets = "enabled_toolsets"
        case noAgent = "no_agent"
        case graceMinutes = "grace_minutes"
        case catchUp = "catch_up"
        case wrapResponse = "wrap_response"
    }
}

public struct CronJobRepeat: Codable, Sendable, Equatable {
    public var times: Int?
    public var completed: Int?

    public init(times: Int? = nil, completed: Int? = nil) {
        self.times = times
        self.completed = completed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        times = try? c.decodeIfPresent(Int.self, forKey: .times)
        completed = try? c.decodeIfPresent(Int.self, forKey: .completed)
    }

    enum CodingKeys: String, CodingKey { case times, completed }
}

/// `GET /api/cron/jobs` / `GET /api/cron/jobs/{id}` 的任务记录。
/// `schedule` 保留原始 JSON（服务端可能是对象或字符串）；未知字段忽略。
public struct CronJob: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var profile: String?
    public var profileName: String?
    public var hermesHome: String?
    public var isDefaultProfile: Bool?
    public var name: String?
    public var prompt: String?
    public var script: String?
    public var skills: [String]?
    public var schedule: JSONValue?
    public var scheduleDisplay: String?
    public var repeatRule: CronJobRepeat?
    public var enabled: Bool
    public var state: String?
    public var deliver: String?
    public var model: String?
    public var provider: String?
    public var baseURL: String?
    public var noAgent: Bool?
    public var contextFrom: JSONValue?
    public var enabledToolsets: [String]?
    public var workdir: String?
    public var lastRunAt: String?
    public var nextRunAt: String?
    public var schedulerHeartbeatAgeS: Double?
    public var lastStatus: String?
    public var lastError: String?
    public var lastDeliveryError: String?
    public var lastFireError: JSONValue?
    public var pausedReason: String?

    public init(id: String = "", name: String? = nil, prompt: String? = nil, schedule: JSONValue? = nil,
                enabled: Bool = false, state: String? = nil, deliver: String? = nil) {
        self.id = id
        self.name = name
        self.prompt = prompt
        self.schedule = schedule
        self.enabled = enabled
        self.state = state
        self.deliver = deliver
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        profile = try? c.decodeIfPresent(String.self, forKey: .profile)
        profileName = try? c.decodeIfPresent(String.self, forKey: .profileName)
        hermesHome = try? c.decodeIfPresent(String.self, forKey: .hermesHome)
        isDefaultProfile = try? c.decodeIfPresent(Bool.self, forKey: .isDefaultProfile)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        prompt = try? c.decodeIfPresent(String.self, forKey: .prompt)
        script = try? c.decodeIfPresent(String.self, forKey: .script)
        skills = try? c.decodeIfPresent([String].self, forKey: .skills)
        schedule = try? c.decodeIfPresent(JSONValue.self, forKey: .schedule)
        scheduleDisplay = try? c.decodeIfPresent(String.self, forKey: .scheduleDisplay)
        repeatRule = try? c.decodeIfPresent(CronJobRepeat.self, forKey: .repeatRule)
        enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        state = try? c.decodeIfPresent(String.self, forKey: .state)
        deliver = try? c.decodeIfPresent(String.self, forKey: .deliver)
        model = try? c.decodeIfPresent(String.self, forKey: .model)
        provider = try? c.decodeIfPresent(String.self, forKey: .provider)
        baseURL = try? c.decodeIfPresent(String.self, forKey: .baseURL)
        noAgent = try? c.decodeIfPresent(Bool.self, forKey: .noAgent)
        contextFrom = try? c.decodeIfPresent(JSONValue.self, forKey: .contextFrom)
        enabledToolsets = try? c.decodeIfPresent([String].self, forKey: .enabledToolsets)
        workdir = try? c.decodeIfPresent(String.self, forKey: .workdir)
        lastRunAt = try? c.decodeIfPresent(String.self, forKey: .lastRunAt)
        nextRunAt = try? c.decodeIfPresent(String.self, forKey: .nextRunAt)
        schedulerHeartbeatAgeS = try? c.decodeIfPresent(Double.self, forKey: .schedulerHeartbeatAgeS)
        lastStatus = try? c.decodeIfPresent(String.self, forKey: .lastStatus)
        lastError = try? c.decodeIfPresent(String.self, forKey: .lastError)
        lastDeliveryError = try? c.decodeIfPresent(String.self, forKey: .lastDeliveryError)
        lastFireError = try? c.decodeIfPresent(JSONValue.self, forKey: .lastFireError)
        pausedReason = try? c.decodeIfPresent(String.self, forKey: .pausedReason)
    }

    enum CodingKeys: String, CodingKey {
        case id, profile, name, prompt, script, skills, schedule, enabled, state, deliver
        case repeatRule = "repeat"
        case model, provider
        case baseURL = "base_url"
        case noAgent = "no_agent"
        case contextFrom = "context_from"
        case enabledToolsets = "enabled_toolsets"
        case workdir
        case profileName = "profile_name"
        case hermesHome = "hermes_home"
        case isDefaultProfile = "is_default_profile"
        case scheduleDisplay = "schedule_display"
        case lastRunAt = "last_run_at"
        case nextRunAt = "next_run_at"
        case schedulerHeartbeatAgeS = "scheduler_heartbeat_age_s"
        case lastStatus = "last_status"
        case lastError = "last_error"
        case lastDeliveryError = "last_delivery_error"
        case lastFireError = "last_fire_error"
        case pausedReason = "paused_reason"
    }
}

public struct CronDeliveryTarget: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var homeTargetSet: Bool
    public var homeEnvVar: String?

    public init(id: String, name: String, homeTargetSet: Bool = false, homeEnvVar: String? = nil) {
        self.id = id
        self.name = name
        self.homeTargetSet = homeTargetSet
        self.homeEnvVar = homeEnvVar
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        homeTargetSet = (try? c.decodeIfPresent(Bool.self, forKey: .homeTargetSet)) ?? false
        homeEnvVar = try? c.decodeIfPresent(String.self, forKey: .homeEnvVar)
    }

    enum CodingKeys: String, CodingKey {
        case id, name
        case homeTargetSet = "home_target_set"
        case homeEnvVar = "home_env_var"
    }
}

public struct CronDeliveryTargets: Decodable, Sendable, Equatable {
    public var targets: [CronDeliveryTarget]

    public init(targets: [CronDeliveryTarget] = []) {
        self.targets = targets
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        targets = (try? c.decodeIfPresent([CronDeliveryTarget].self, forKey: .targets)) ?? []
    }

    enum CodingKeys: String, CodingKey { case targets }
}

public struct PausedCronTarget: Codable, Sendable, Equatable {
    public var installID: String?
    public var profile: String?

    public init(installID: String? = nil, profile: String? = nil) {
        self.installID = installID
        self.profile = profile
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        installID = try? c.decodeIfPresent(String.self, forKey: .installID)
        profile = try? c.decodeIfPresent(String.self, forKey: .profile)
    }

    enum CodingKeys: String, CodingKey {
        case profile
        case installID = "install_id"
    }
}

public struct CronCancelResult: Codable, Sendable, Equatable {
    public var jobID: String?
    public var cancelled: Bool?
    public var message: String?
    public var error: String?

    public init(jobID: String? = nil, cancelled: Bool? = nil, message: String? = nil, error: String? = nil) {
        self.jobID = jobID
        self.cancelled = cancelled
        self.message = message
        self.error = error
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        jobID = try? c.decodeIfPresent(String.self, forKey: .jobID)
        cancelled = try? c.decodeIfPresent(Bool.self, forKey: .cancelled)
        message = try? c.decodeIfPresent(String.self, forKey: .message)
        error = try? c.decodeIfPresent(String.self, forKey: .error)
    }

    enum CodingKeys: String, CodingKey {
        case cancelled, message, error
        case jobID = "job_id"
    }
}
