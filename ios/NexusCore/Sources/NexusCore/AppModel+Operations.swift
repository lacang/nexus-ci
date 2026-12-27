import Foundation

extension AppModel {
    private func enc(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    // MARK: 任务中心 v2
    public func fetchTasksV2() async -> (value: TasksV2Response?, error: String?) {
        let server=serverURL,login=cookie
        func current()->Bool { authenticated && !locked && serverURL==server && cookie==login }
        do {
            let r: TasksV2Response = try await client.decode(TasksV2Response.self, path: "api/tasks/v2")
            guard current() else {return (nil,"任务来源已变化")}
            return (r, nil)
        } catch let e as APIError {
            guard current() else{return (nil,"任务来源已变化")}
            if e.statusCode == 401 { handleUnauthorized();return (nil,"登录已失效") }
            return (tasksV2, "暂时无法读取任务，之前的记录仍可查看。")
        } catch {
            guard current() else{return (nil,"任务来源已变化")}
            return (tasksV2, "任务读取失败")
        }
    }

    public func refreshTasksV2() async {
        guard authenticated, !locked else { return }
        let server=serverURL,login=cookie
        let r = await fetchTasksV2()
        guard authenticated, !locked, serverURL==server, cookie==login else{return}
        if let v = r.value { tasksV2 = v }
        tasksV2Error = r.error
    }

    public func taskDetailV2(agent: String, id: String) async -> (detail: TaskV2Detail?, error: String?) {
        do {
            let r: TaskV2Detail = try await client.decode(TaskV2Detail.self, path: "api/tasks/v2/\(enc(agent))/\(enc(id))")
            return (r, nil)
        } catch let e as APIError {
            if e.statusCode == 401 { handleUnauthorized() }
            return (nil, e.errorDescription ?? "任务详情读取失败")
        } catch {
            return (nil, "任务详情读取失败")
        }
    }

    public func stopV2Task(_ task: TaskV2) async -> ActionResult {
        guard authenticated,!locked,let target=NexusTaskStopIntent.target(task) else {return .failure("服务器未提供可核实的停止目标。")}
        let server=serverURL,login=cookie
        do {
            let reply=try await client.decode(NexusTaskStopReply.self,path:target.path,method:"POST",body:Data("{}".utf8))
            guard authenticated,!locked,serverURL==server,cookie==login else {return .failure("登录已切换，未更新任务状态。")}
            guard reply.accepted(for:target.kind) else {return .failure("服务端没有返回明确的停止回执，请先刷新任务状态。")}
            await refreshTasksV2()
            return .success("已请求停止")
        } catch let e as APIError {
            if e.statusCode==401,server==serverURL,login==cookie {handleUnauthorized()}
            return .failure(e.errorDescription ?? "停止失败",needsUnlock:e.isElevationRequired)
        } catch {return .failure((error as? LocalizedError)?.errorDescription ?? "未确认停止")}
    }

    // MARK: 工程中心 v2
    public func fetchProjectsV2() async -> (value: [ProjectV2], error: String?) {
        let server=serverURL, login=cookie
        do {
            let r: ProjectV2Response = try await client.decode(ProjectV2Response.self, path: "api/projects/v2")
            return (r.projects ?? [], nil)
        } catch let e as APIError {
            guard authenticated, !locked, serverURL == server, cookie == login else { return ([],"工程来源已改变") }
            if e.statusCode == 401 { handleUnauthorized() }
            return (projectsV2, e.errorDescription ?? "工程列表读取失败")
        } catch {
            return (projectsV2, "工程列表读取失败")
        }
    }

    public func refreshProjectsV2() async {
        guard authenticated, !locked else { return }
        let server=serverURL, login=cookie
        let r = await fetchProjectsV2()
        guard authenticated, !locked, serverURL == server, cookie == login else { return }
        projectsV2 = r.value
        projectsV2Error = r.error
    }

    public func projectDetailV2(_ id: String, force: Bool = false) async -> (detail: ProjectV2Detail?, error: String?) {
        let server=serverURL, login=cookie
        func current()->Bool { authenticated && !locked && login != nil && serverURL == server && cookie == login }
        guard current(), !id.isEmpty else { return (nil,"请先解锁并登录") }
        if !force, let cached=projectDetails[id], cached.project?.id == id { return (cached,nil) }
        do {
            let r:ProjectV2Detail = try await client.decode(ProjectV2Detail.self,path:"api/projects/v2/\(enc(id))")
            guard current() else { return (nil,"工程来源已改变") }
            guard let p=r.project, p.id == id else { return (nil,"服务端未返回所请求的工程") }
            projectDetails[id]=r
            if let idx=projectsV2.firstIndex(where:{ $0.id == id }) { projectsV2[idx]=p }
            return (r,nil)
        } catch let e as APIError {
            guard current() else { return (nil,"工程来源已改变") }
            if e.statusCode == 401 { handleUnauthorized(); return (nil,"登录已失效") }
            if e.statusCode == 403 || e.statusCode == 404 { projectDetails.removeValue(forKey:id); return (nil,e.errorDescription ?? "无法访问该工程") }
            return (projectDetails[id],e.errorDescription ?? "工程详情读取失败")
        } catch {
            guard current() else { return (nil,"工程来源已改变") }
            return (projectDetails[id],"工程详情读取失败")
        }
    }
}
