import SwiftUI

private struct NotificationPolicyReply: Decodable {
    let enabled: Bool
    let timezone: String
    let start: String
    let end: String
    let minimum_priority: String
    let exceptions: [String]
    let error: String?
}

struct NexusNotificationPolicyView: View {
    @ObservedObject var model: AppModel
    @State private var loaded = false
    @State private var loading = false
    @State private var saving = false
    @State private var enabled = false
    @State private var timezone = "Asia/Shanghai"
    @State private var start = "22:00"
    @State private var end = "08:00"
    @State private var priority = "high"
    @State private var exceptions: Set<String> = []
    @State private var error: String?
    @State private var receipt: String?
    private let priorities = ["low", "normal", "high", "critical"]
    private let kinds: [(String, String)] = [
        ("approval","待审批"), ("question","待回答"), ("error","错误"),
        ("alert","告警"), ("failed","失败"), ("incident","事件"),
        ("completed","完成"), ("info","信息"), ("success","成功"), ("warning","警告"), ("task","任务")
    ]

    var body: some View {
        Form {
            Section {
                Text("免打扰只影响提醒资格，不删除、不变更历史与未读状态。优先级和例外类型仍可提醒；以服务器回执为准。")
                    .font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                if loading { ProgressView("读取服务器策略…") }
                if let error { ErrorBanner(error) }
                if let receipt { InlineMessage(receipt, tone: .success) }
            }
            if loaded {
                Section("免打扰") {
                    Toggle("启用免打扰", isOn: $enabled)
                    TextField("IANA 时区", text: $timezone)
                        .autocorrectionDisabled()
                    Menu("常用时区") {
                        ForEach(["Asia/Shanghai", "UTC", "Asia/Tokyo", "America/New_York", "Europe/London"], id: \.self) { zone in
                            Button(zone) { timezone = zone; receipt = nil }
                        }
                    }
                    TextField("开始（HH:mm）", text: $start)
                    TextField("结束（HH:mm）", text: $end)
                    Text("例如 22:00 至次日 08:00；启用时起止时间不得相同。")
                        .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                    Picker("仍可提醒的最低优先级", selection: $priority) {
                        ForEach(priorities, id: \.self) { item in Text(priorityName(item)).tag(item) }
                    }
                }
                Section("例外类型（始终允许提醒）") {
                    ForEach(kinds.indices, id: \.self) { index in
                        let (key, name) = kinds[index]
                        Toggle(name, isOn: Binding(get: { exceptions.contains(key) }, set: { value in
                            if value { exceptions.insert(key) } else { exceptions.remove(key) }
                            receipt = nil
                        }))
                    }
                }
                Section {
                    Button(saving ? "保存中…" : "保存到服务器") { Task { await save() } }
                        .disabled(saving || loading || !valid || !model.authenticated || model.locked)
                }
            }
            Button("重新读取服务器策略") { Task { await load() } }.disabled(loading || saving)
        }
        .nexusGroupedList()
        .navigationTitle("通知与免打扰")
        .task { await load() }
        .disabled(!model.authenticated || model.locked)
    }

    private func priorityName(_ key: String) -> String {
        ["low":"低", "normal":"普通", "high":"高", "critical":"紧急"][key] ?? key
    }
    private func minute(_ value: String) -> Bool {
        value.range(of: #"^(?:[01][0-9]|2[0-3]):[0-5][0-9]$"#, options: .regularExpression) != nil
    }
    private var valid: Bool {
        TimeZone(identifier: timezone) != nil && minute(start) && minute(end) && (!enabled || start != end)
    }
    @MainActor private func accept(_ reply: NotificationPolicyReply) {
        enabled = reply.enabled; timezone = reply.timezone; start = reply.start; end = reply.end
        priority = reply.minimum_priority; exceptions = Set(reply.exceptions)
        loaded = true; error = reply.error
    }
    @MainActor private func load() async {
        guard model.authenticated, !model.locked, !loading, !saving else { return }
        loading = true; receipt = nil; error = nil
        defer { loading = false }
        do {
            let reply = try await model.client.decode(NotificationPolicyReply.self, path: "api/nexus/notification-policy")
            guard !Task.isCancelled, model.authenticated, !model.locked else { return }
            accept(reply)
        } catch {
            loaded = false
            if let api = error as? APIError, api.statusCode == 401 { model.handleUnauthorized() }
            self.error = (error as? APIError)?.statusCode == 404 ? "当前服务器尚未提供免打扰接口。" : "无法读取服务器免打扰策略，请重试。"
        }
    }
    @MainActor private func save() async {
        guard valid, loaded, !saving, model.authenticated, !model.locked else { return }
        saving = true; receipt = nil; error = nil
        defer { saving = false }
        let payload: [String: Any] = ["enabled":enabled, "timezone":timezone, "start":start, "end":end,
                                      "minimum_priority":priority, "exceptions":Array(exceptions).sorted()]
        do {
            let reply = try await model.client.decode(NotificationPolicyReply.self, path: "api/nexus/notification-policy",
                                                       method: "PUT", body: model.jsonBody(payload))
            guard model.authenticated, !model.locked else { return }
            accept(reply)
            if reply.error == nil {
                receipt = "上一次保存已由服务器确认；修改后需再次保存。"
                await model.refreshNotifications()
            }
        } catch {
            if let api = error as? APIError, api.statusCode == 401 { model.handleUnauthorized() }
            self.error = (error as? LocalizedError)?.errorDescription ?? "保存未确认，请重新读取服务器策略。"
        }
    }
}

struct NexusDSHNode: Decodable, Identifiable {
    let id: String
    let name: String
    let web_url: String
    let enabled: Bool
    var home: URL? {
        guard id.range(of: #"^[a-z][a-z0-9_-]{0,39}$"#, options: .regularExpression) != nil,
              web_url.count <= 500, !web_url.contains(where: { $0.isWhitespace }),
              !web_url.contains("\\"), !web_url.contains("%"), !web_url.contains("?"), !web_url.contains("#"),
              let c = URLComponents(string: web_url), c.scheme == "https", c.host?.isEmpty == false,
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              c.port.map({ (1...65535).contains($0) }) ?? true,
              !c.path.lowercased().contains("/m/api"), !c.path.lowercased().contains("/mobile-access/pair"),
              !c.path.contains("..") else { return nil }
        return c.url
    }
}
private struct DSHNodesReply: Decodable { let items: [NexusDSHNode]; let error: String? }
private struct DSHNodeHealth: Decodable { let online: Bool?; let error: String?; let scope: String? }

struct NexusDSHNodesView: View {
    @ObservedObject var model: AppModel
    @State private var nodes: [NexusDSHNode] = []
    @State private var health: [String: DSHNodeHealth] = [:]
    @State private var checking: Set<String> = []
    @State private var loaded = false
    @State private var loading = false
    @State private var error: String?
    @Environment(\.openURL) private var openURL
    var body: some View {
        List {
            Section {
                Text("以下节点来自当前服务器登记，不改变原来的服务器与家中 Mac。网页使用独立登录，不带 Nexus Cookie、密钥或节点健康检查凭据。")
                    .font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                if loading { ProgressView("读取动态节点…") }
                if let error { ErrorBanner(error) }
                if loaded && nodes.isEmpty { Text("服务器未发布额外节点。").foregroundStyle(Color.nexusTextSecondary) }
            }
            ForEach(nodes) { node in
                Section(node.name) {
                    HStack {
                        Text("认证健康检查")
                        Spacer()
                        if checking.contains(node.id) { ProgressView().controlSize(.small) }
                        else if health[node.id]?.online == true && health[node.id]?.scope == "authenticated_bootstrap" {
                            StatusPill("已确认", tone: .success)
                        } else if health[node.id] != nil { StatusPill("未确认", tone: .warning) }
                        else { StatusPill("未检查", tone: .neutral) }
                    }
                    if let err = health[node.id]?.error { Text(err).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary) }
                    Button("检查此节点") { Task { await check(node) } }
                        .disabled(checking.contains(node.id) || !node.enabled || node.home == nil)
                    if let url = node.home {
                        Button { openURL(url) } label: { Label("独立网页登录（系统浏览器）", systemImage: "safari") }
                            .disabled(!node.enabled)
                    } else { Text("节点网址未通过本机 HTTPS 校验。").font(NexusFont.caption).foregroundStyle(Color.nexusWarning) }
                }
            }
            Button("重新读取节点登记") { Task { await load() } }.disabled(loading || !checking.isEmpty)
        }
        .nexusGroupedList()
        .navigationTitle("其他 DSH 节点")
        .task { await load() }
        .disabled(!model.authenticated || model.locked)
    }
    @MainActor private func load() async {
        guard !loading, !model.locked, model.authenticated else { return }
        loading = true; loaded = false; error = nil; nodes = []; health = [:]
        defer { loading = false }
        do {
            let value = try await model.client.decode(DSHNodesReply.self, path: "api/nexus/dsh-nodes")
            guard !Task.isCancelled, model.authenticated, !model.locked else { return }
            guard value.items.count <= 30, Set(value.items.map(\.id)).count == value.items.count else {
                error = "节点登记身份重复或数量异常，未显示。"; return
            }
            nodes = value.items.filter { $0.enabled }; error = value.error; loaded = value.error == nil
        } catch {
            if let api = error as? APIError, api.statusCode == 401 { model.handleUnauthorized() }
            self.error = (error as? APIError)?.statusCode == 404 ? "当前服务器未提供动态 DSH 节点登记接口。" : "未能确认动态节点登记。"
        }
    }
    @MainActor private func check(_ node: NexusDSHNode) async {
        guard model.authenticated, !model.locked, node.enabled, node.home != nil, !checking.contains(node.id) else { return }
        checking.insert(node.id); health[node.id] = nil
        defer { checking.remove(node.id) }
        do {
            let reply = try await model.client.decode(DSHNodeHealth.self, path: "api/nexus/dsh-nodes/\(node.id)/health",
                                                       method: "POST", body: model.jsonBody([:]))
            guard model.authenticated, !model.locked else { return }
            health[node.id] = reply
        } catch {
            if let api = error as? APIError, api.statusCode == 401 { model.handleUnauthorized() }
            health[node.id] = DSHNodeHealth(online: nil, error: "未确认节点健康；请检查服务器配置。", scope: nil)
        }
    }
}
