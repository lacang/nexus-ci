import Foundation

extension AppModel {
    private func enc(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    // MARK: 任务中心 v2
    public func fetchTasksV2() async -> (value: TasksV2Response?, error: String?) {
        do {
            let r: TasksV2Response = try await client.decode(TasksV2Response.self, path: "api/tasks/v2")
            return (r, nil)
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            return (tasksV2, e.errorDescription ?? CoreL10n.string("任务读取失败"))
        } catch {
            return (tasksV2, CoreL10n.string("任务读取失败"))
        }
    }

    public func refreshTasksV2() async {
        guard authenticated, !locked else { return }
        let r = await fetchTasksV2()
        if let v = r.value { tasksV2 = v }
        tasksV2Error = r.error
    }

    public func taskDetailV2(agent: String, id: String) async -> (detail: TaskV2Detail?, error: String?) {
        do {
            let r: TaskV2Detail = try await client.decode(TaskV2Detail.self, path: "api/tasks/v2/\(enc(agent))/\(enc(id))")
            return (r, nil)
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            return (nil, e.errorDescription ?? CoreL10n.string("任务详情读取失败"))
        } catch {
            return (nil, CoreL10n.string("任务详情读取失败"))
        }
    }

    public func stopV2Task(_ task: TaskV2) async -> ActionResult {
        let agent = task.agent ?? "hermes"
        let path = TaskStopEndpoint.path(agent: agent, id: task.id)
        do {
            _ = try await client.raw(path, method: "POST", body: Data("{}".utf8))
            await refreshTasksV2()
            return .success(CoreL10n.string("已请求停止"))
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            return .failure(e.errorDescription ?? CoreL10n.string("停止失败"), needsUnlock: e.isElevationRequired)
        } catch {
            return .failure((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    // MARK: 工程中心 v2
    public func fetchProjectsV2() async -> (value: [ProjectV2], error: String?) {
        do {
            let r: ProjectV2Response = try await client.decode(ProjectV2Response.self, path: "api/projects/v2")
            return (r.projects ?? [], nil)
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            return (projectsV2, e.errorDescription ?? CoreL10n.string("工程列表读取失败"))
        } catch {
            return (projectsV2, CoreL10n.string("工程列表读取失败"))
        }
    }

    public func refreshProjectsV2() async {
        guard authenticated, !locked else { return }
        let r = await fetchProjectsV2()
        projectsV2 = r.value
        projectsV2Error = r.error
    }

    public func projectDetailV2(_ id: String, force: Bool = false) async -> (detail: ProjectV2Detail?, error: String?) {
        if !force, let cached = projectDetails[id] { return (cached, nil) }
        do {
            let r: ProjectV2Detail = try await client.decode(ProjectV2Detail.self, path: "api/projects/v2/\(enc(id))")
            projectDetails[id] = r
            if let p = r.project, let idx = projectsV2.firstIndex(where: { $0.id == p.id }) {
                projectsV2[idx] = p
            }
            return (r, nil)
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            return (projectDetails[id], e.errorDescription ?? CoreL10n.string("工程详情读取失败"))
        } catch {
            return (projectDetails[id], CoreL10n.string("工程详情读取失败"))
        }
    }
}
