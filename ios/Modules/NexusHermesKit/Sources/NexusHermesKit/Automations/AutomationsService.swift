import Foundation

/// 定时任务（cron / Automations）REST 服务。
///
/// 端点来自 `hermes_cli/web_routers/cron.py`；WS 侧 `cron.submit/cancel/recover/status`
/// 未在本服务实现（由会话/WS 层按需补充）。所有方法只读/写 Hermes 自身状态，
/// 不自动执行生产升级。
public struct AutomationsService: Sendable {
    public let http: HTTPClient

    public init(http: HTTPClient) {
        self.http = http
    }

    /// `GET /api/cron/jobs?profile=all|...`：默认聚合所有 profile（服务端去重）。
    public func jobs(profile: String = "all") async throws -> [CronJob] {
        try await http.getJSON(
            [CronJob].self,
            path: "api/cron/jobs",
            query: CapabilitiesHTTP.query(profile: profile.isEmpty ? "all" : profile)
        )
    }

    /// `GET /api/cron/jobs/{job_id}`
    public func job(id: String, profile: String? = nil) async throws -> CronJob {
        try await http.getJSON(
            CronJob.self,
            path: "api/cron/jobs/\(CapabilitiesHTTP.pathComponent(id))",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `GET /api/cron/jobs/{job_id}/runs?limit=...`（返回服务端原始结构；含 agent 会话与脚本运行）
    public func runs(jobID: String, profile: String? = nil, limit: Int = 20) async throws -> JSONValue {
        let extra: [String: String] = ["limit": String(limit)]
        return try await CapabilitiesHTTP.jsonValue(
            http,
            path: "api/cron/jobs/\(CapabilitiesHTTP.pathComponent(jobID))/runs",
            query: CapabilitiesHTTP.query(profile: profile, extra: extra)
        )
    }

    /// `POST /api/cron/jobs`
    public func createJob(_ request: CronJobCreate, profile: String? = nil) async throws -> CronJob {
        try await CapabilitiesHTTP.postJSON(
            http,
            CronJob.self,
            path: "api/cron/jobs",
            body: request,
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `GET /api/cron/jobs/paused/{draft_id}?profile=...`：解析实际目标 profile/install_id。
    public func pausedTarget(draftID: String, profile: String) async throws -> PausedCronTarget {
        try await http.getJSON(
            PausedCronTarget.self,
            path: "api/cron/jobs/paused/\(CapabilitiesHTTP.pathComponent(draftID))",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `POST /api/cron/jobs/paused/{draft_id}?profile=...`：创建暂停草稿。
    /// `expectedProfile` / `expectedInstall` 用于校验目标机器/配置未变化（不匹配返回 409）。
    public func createPausedJob(
        draftID: String,
        request: CronJobCreate,
        profile: String,
        expectedProfile: String? = nil,
        expectedInstall: String? = nil
    ) async throws -> CronJob {
        var extra: [String: String] = [:]
        if let expectedProfile { extra["expected_profile"] = expectedProfile }
        if let expectedInstall { extra["expected_install"] = expectedInstall }
        return try await CapabilitiesHTTP.postJSON(
            http,
            CronJob.self,
            path: "api/cron/jobs/paused/\(CapabilitiesHTTP.pathComponent(draftID))",
            body: request,
            query: CapabilitiesHTTP.query(profile: profile, extra: extra)
        )
    }

    /// `GET /api/cron/delivery-targets`
    public func deliveryTargets(profile: String? = nil) async throws -> [CronDeliveryTarget] {
        let wrapper: CronDeliveryTargets = try await http.getJSON(
            CronDeliveryTargets.self,
            path: "api/cron/delivery-targets",
            query: CapabilitiesHTTP.query(profile: profile)
        )
        return wrapper.targets
    }

    /// `PUT /api/cron/jobs/{job_id}`：`updates` 为可更新字段（name/prompt/schedule/deliver/...）。
    public func updateJob(
        id: String,
        updates: [String: JSONValue],
        profile: String? = nil
    ) async throws -> CronJob {
        struct Body: Encodable { let updates: [String: JSONValue] }
        return try await CapabilitiesHTTP.putJSON(
            http,
            CronJob.self,
            path: "api/cron/jobs/\(CapabilitiesHTTP.pathComponent(id))",
            body: Body(updates: updates),
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `POST /api/cron/jobs/{job_id}/pause`（已结束的 job 服务端返回 409）。
    public func pauseJob(id: String, profile: String? = nil) async throws -> CronJob {
        try await http.json(
            CronJob.self,
            path: "api/cron/jobs/\(CapabilitiesHTTP.pathComponent(id))/pause",
            method: "POST",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `POST /api/cron/jobs/{job_id}/resume`
    public func resumeJob(id: String, profile: String? = nil) async throws -> CronJob {
        try await http.json(
            CronJob.self,
            path: "api/cron/jobs/\(CapabilitiesHTTP.pathComponent(id))/resume",
            method: "POST",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `POST /api/cron/jobs/{job_id}/trigger`：立即运行一次；已运行/被其他 scheduler 认领返回 409。
    public func triggerJob(id: String, profile: String? = nil) async throws -> CronJob {
        try await http.json(
            CronJob.self,
            path: "api/cron/jobs/\(CapabilitiesHTTP.pathComponent(id))/trigger",
            method: "POST",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `POST /api/cron/jobs/{job_id}/cancel`：停止该 job 当前运行（不改 schedule）；
    /// 无运行中返回 `cancelled: false`。
    public func cancelJob(id: String, profile: String? = nil) async throws -> CronCancelResult {
        try await http.json(
            CronCancelResult.self,
            path: "api/cron/jobs/\(CapabilitiesHTTP.pathComponent(id))/cancel",
            method: "POST",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `DELETE /api/cron/jobs/{job_id}?undo_session=...`
    public func deleteJob(
        id: String,
        profile: String? = nil,
        undoSession: String? = nil
    ) async throws -> OKResult {
        var extra: [String: String] = [:]
        if let undoSession, !undoSession.isEmpty { extra["undo_session"] = undoSession }
        return try await http.json(
            OKResult.self,
            path: "api/cron/jobs/\(CapabilitiesHTTP.pathComponent(id))",
            method: "DELETE",
            query: CapabilitiesHTTP.query(profile: profile, extra: extra)
        )
    }

    /// `GET /api/cron/blueprints`（返回 `{blueprints: [...]}` 的表单 schema）
    public func blueprints(profile: String? = nil) async throws -> JSONValue {
        try await CapabilitiesHTTP.jsonValue(
            http,
            path: "api/cron/blueprints",
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }

    /// `POST /api/cron/blueprints/instantiate`：按 blueprint 槽位值创建任务。
    public func instantiateBlueprint(
        blueprint: String,
        values: [String: JSONValue] = [:],
        profile: String? = nil
    ) async throws -> CronJob {
        struct Body: Encodable {
            let blueprint: String
            let values: [String: JSONValue]
        }
        return try await CapabilitiesHTTP.postJSON(
            http,
            CronJob.self,
            path: "api/cron/blueprints/instantiate",
            body: Body(blueprint: blueprint, values: values),
            query: CapabilitiesHTTP.query(profile: profile)
        )
    }
}
