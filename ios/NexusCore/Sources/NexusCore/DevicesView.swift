import SwiftUI

private struct DeviceCatalogEntry: Identifiable {
    let id: String
    let title: String
    let icon: String
    let subtitle: String
}

private let deviceCatalog: [DeviceCatalogEntry] = [
    .init(id: "server", title: "云服务器", icon: "server.rack", subtitle: "指标 · 容器 · 镜像 · 日志 · 服务 · 定时 · 智能体 · API 健康 · 存储 · 备份"),
    .init(id: "mac", title: "Mac", icon: "laptopcomputer", subtitle: "系统 · 项目 · DSH/Codex · 进程 · 服务 · 文件浏览与上传下载"),
    .init(id: "zero", title: "天枢 Zero", icon: "ipad.and.iphone", subtitle: "设备状态与能力"),
    .init(id: "mitv", title: "MiTV", icon: "tv", subtitle: "电视与投屏能力"),
    .init(id: "c152", title: "C152", icon: "talk", subtitle: "通话设备能力"),
    .init(id: "p4x", title: "P4X", icon: "cpu", subtitle: "设备状态与能力"),
]

struct DevicesView: View {
    @ObservedObject var model: AppModel

    private func legacy(_ id: String) -> DeviceItem? { model.devices.first { $0.id == id } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(deviceCatalog) { d in
                        NavigationLink {
                            DevicePanelView(model: model, deviceId: d.id)
                        } label: {
                            HStack(spacing: NexusSpace.md) {
                                Image(systemName: d.icon)
                                    .font(.title3)
                                    .foregroundStyle(Color.nexusTextSecondary)
                                    .frame(width: 30)
                                VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                    HStack(spacing: NexusSpace.xs) {
                                        Text(legacy(d.id)?.displayName ?? d.title)
                                            .font(NexusFont.footnote.weight(.semibold))
                                            .foregroundStyle(Color.nexusTextPrimary)
                                        if let l = legacy(d.id) {
                                            StatusPill(l.statusText, tone: l.online == true ? .success : (l.status == "fault" ? .warning : .neutral))
                                        }
                                    }
                                    Text(d.subtitle).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(2)
                                }
                            }
                        }
                    }
                } footer: {
                    Text("每台设备独立面板；不可用能力显示原因；白名单动作需二次确认与口令解锁并写入审计。")
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(NexusBackdrop())
            .scrollContentBackground(.hidden).background(NexusBackdrop()).navigationTitle("设备")
            .nexusGlobalToolbar(model)
            .refreshable { await model.refreshDevicesLegacy() }
            .task { await model.refreshDevicesLegacy() }
        }
    }
}

struct DevicePanelView: View {
    @ObservedObject var model: AppModel
    let deviceId: String

    var body: some View {
        switch deviceId {
        case "server": ServerPanelView(model: model)
        case "mac": MacPanelView(model: model)
        default: GenericDevicePanelView(model: model, deviceId: deviceId)
        }
    }
}

// MARK: - 云服务器面板
private struct ServerActionRequest: Identifiable {
    let id = UUID()
    let action: String
    let target: String
    let label: String
}

struct ServerPanelView: View {
    @ObservedObject var model: AppModel
    @State private var panel: ServerPanel?
    @State private var error: String?
    @State private var loading = true
    @State private var pendingConfirm: ServerActionRequest?
    @State private var pendingAfterUnlock: ServerActionRequest?
    @State private var showUnlock = false
    @State private var outcome: String?
    @State private var outcomeOK = true
    @State private var logsName: String?
    @State private var logsText: String?
    @State private var logsError: String?

    var body: some View {
        List {
            if let err = error {
                Section { ErrorBanner(err) { Task { await load() } } }
            }
            if loading && panel == nil {
                Section { LoadingRow("正在读取云服务器面板…") }
            }
            if let outcome {
                Section {
                    Text(outcome).font(NexusFont.footnote).foregroundStyle(outcomeOK ? Color.nexusSuccess : Color.nexusDanger)
                }
            }
            if let p = panel {
                overviewSection(p)
                metricsSection(p)
                containersSection(p)
                imagesSection(p)
                servicesSection(p)
                cronSection(p)
                agentsSection(p)
                healthSection(p)
                storageSection(p)
                backupsSection(p)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NexusBackdrop())
        .scrollContentBackground(.hidden).background(NexusBackdrop()).navigationTitle("云服务器")
        .refreshable { await load() }
        .task { await load() }
        .confirmationDialog(
            pendingConfirm?.label ?? "确认执行？",
            isPresented: Binding(get: { pendingConfirm != nil }, set: { if !$0 { pendingConfirm = nil } }),
            titleVisibility: .visible
        ) {
            if let req = pendingConfirm {
                Button("确认执行") {
                    let request = req
                    pendingConfirm = nil
                    Task { await execute(request) }
                }
            }
            Button("取消", role: .cancel) { pendingConfirm = nil }
        } message: {
            Text("白名单容器动作会写入审计，执行前会再次校验口令解锁。")
        }
        .sheet(isPresented: $showUnlock) {
            UnlockSheet(model: model) {
                if let req = pendingAfterUnlock {
                    pendingAfterUnlock = nil
                    Task { await perform(req) }
                }
            }
        }
        .sheet(item: Binding(get: { logsName.map { ServerLogName(name: $0) } }, set: { logsName = $0?.name })) { sel in
            NavigationStack {
                List {
                    if let logsError { ErrorBanner(logsError) }
                    if let logsText {
                        Section(sel.name) {
                            ScrollView(.horizontal, showsIndicators: false) {
                                Text(logsText).font(NexusFont.monoSmall).textSelection(.enabled).padding(NexusSpace.md)
                            }
                            .background(Color.nexusCodeBackground)
                            .clipShape(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous))
                        }
                        Section { Button("复制日志") { NexusPlatform.copy(logsText) } }
                    } else if logsError == nil {
                        Section { LoadingRow("正在读取容器日志…") }
                    }
                }
                .scrollContentBackground(.hidden).background(NexusBackdrop()).navigationTitle("容器日志")
                .toolbar { ToolbarItem(placement: .primaryAction) { Button("关闭") { logsName = nil; logsText = nil; logsError = nil } } }
                .task { await loadLogs(sel.name) }
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let r: ServerPanel = try await model.client.decode(ServerPanel.self, path: "api/devices/server/panel")
            panel = r
            error = r.error
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func loadLogs(_ name: String) async {
        logsText = nil
        logsError = nil
        do {
            let enc = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
            let r: ContainerLogsResponse = try await model.client.decode(ContainerLogsResponse.self, path: "api/devices/server/containers/\(enc)/logs?tail=100")
            logsText = r.logs ?? "未获取到日志"
        } catch {
            logsError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func execute(_ req: ServerActionRequest) async {
        if model.elevatedRemaining <= 0 {
            pendingAfterUnlock = req
            showUnlock = true
            return
        }
        await perform(req)
    }

    private func perform(_ req: ServerActionRequest) async {
        outcome = nil
        let r = await model.performAction(path: "api/devices/server/action", payload: [
            "action": req.action,
            "target": req.target,
            "confirm": true,
            "note": "Nexus iOS 手动操作",
        ])
        if r.needsUnlock {
            pendingAfterUnlock = req
            showUnlock = true
            return
        }
        outcomeOK = r.ok
        outcome = r.ok ? "已执行：\(req.label)\(r.message.map { " · \($0)" } ?? "")" : "执行失败：\(r.message ?? "未知错误")"
        if r.ok { await load() }
    }

    @ViewBuilder
    private func overviewSection(_ p: ServerPanel) -> some View {
        Section("概览") {
            HStack(spacing: NexusSpace.sm) {
                Text("状态").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary).frame(width: 76, alignment: .leading)
                StatusPill(p.online == true ? "在线" : "离线", tone: p.online == true ? .success : .neutral)
                Spacer()
            }
            KeyValueRow("主机名", p.hostname)
            KeyValueRow("系统", p.os)
            KeyValueRow("内核", p.kernel)
            KeyValueRow("运行时长", p.uptime_sec.map { nexusDuration(Int($0)) } ?? "未获取到")
            KeyValueRow("来源", p.source)
            KeyValueRow("读取时间", nexusClock(p.fetched_at))
        }
    }

    @ViewBuilder
    private func metricsSection(_ p: ServerPanel) -> some View {
        Section("指标") {
            if let m = p.metrics {
                if let cpu = m.cpu {
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        HStack {
                            Text("CPU").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                            Spacer()
                            Text(cpu.usage_pct.map { String(format: "%.1f%%", $0) } ?? "未获取到")
                                .font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                        }
                        if let pct = cpu.usage_pct {
                            ProgressView(value: min(max(pct / 100, 0), 1))
                                .tint(pct > 90 ? Color.nexusDanger : (pct > 75 ? Color.nexusWarning : Color.nexusAccent))
                        }
                        KeyValueRow("核心数", cpu.cores.map { "\($0)" } ?? "未获取到")
                        KeyValueRow("负载", cpu.load.map { $0.map { String(format: "%.2f", $0) }.joined(separator: " / ") } ?? "未获取到")
                    }
                }
                if let mem = m.memory {
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        HStack {
                            Text("内存").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                            Spacer()
                            Text("\(nexusBytes(mem.used)) / \(nexusBytes(mem.total))").font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                        }
                        if let total = mem.total, total > 0, let used = mem.used {
                            ProgressView(value: min(max(used / total, 0), 1))
                        }
                        KeyValueRow("可用", nexusBytes(mem.available))
                    }
                }
                if let disk = m.disk {
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        HStack {
                            Text("磁盘").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                            Spacer()
                            Text(disk.pct.map { String(format: "%.1f%%", $0) } ?? "\(nexusBytes(disk.used)) / \(nexusBytes(disk.total))")
                                .font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                        }
                        if let pct = disk.pct {
                            ProgressView(value: min(max(pct / 100, 0), 1))
                        }
                        KeyValueRow("已用", nexusBytes(disk.used))
                        KeyValueRow("可用", nexusBytes(disk.available))
                    }
                }
                if let net = m.network {
                    KeyValueRow("网络接收", "\(nexusBytes(net.rx_bytes))\(net.rx_rate.map { " · \(nexusBytes($0))/s" } ?? "")")
                    KeyValueRow("网络发送", "\(nexusBytes(net.tx_bytes))\(net.tx_rate.map { " · \(nexusBytes($0))/s" } ?? "")")
                    if let ifs = net.interfaces, !ifs.isEmpty {
                        KeyValueRow("网卡", ifs.map { $0.displayText }.joined(separator: "、"))
                    }
                }
            } else {
                Text("未获取到指标").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            }
        }
    }

    @ViewBuilder
    private func containersSection(_ p: ServerPanel) -> some View {
        let allowed = p.actions_allowed ?? []
        Section("容器") {
            let list = p.containers ?? []
            if list.isEmpty {
                Text("未获取到容器列表").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(Array(list.enumerated()), id: \.offset) { _, c in
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        HStack(spacing: NexusSpace.xs) {
                            Text(c.name ?? "容器").font(NexusFont.footnote.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
                            StatusPill(c.state ?? c.status ?? "未知", tone: NexusTone.status(c.state ?? c.status))
                            Spacer()
                        }
                        if let img = c.image, !img.isEmpty {
                            Text(img).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextSecondary).lineLimit(2)
                        }
                        if let st = c.status, !st.isEmpty {
                            Text(st).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(2)
                        }
                        if let ports = c.ports, !ports.displayText.isEmpty {
                            KeyValueRow("端口", ports.displayText)
                        }
                        HStack(spacing: NexusSpace.sm) {
                            Button("日志") {
                                logsName = c.name
                                logsText = nil
                                logsError = nil
                            }
                            .font(NexusFont.caption)
                            if let name = c.name {
                                if allowed.contains("container_restart") {
                                    actionButton("重启", action: "container_restart", name: name)
                                }
                                if allowed.contains("container_start") {
                                    actionButton("启动", action: "container_start", name: name)
                                }
                                if allowed.contains("container_stop") {
                                    actionButton("停止", action: "container_stop", name: name)
                                }
                            }
                        }
                    }
                    .padding(.vertical, NexusSpace.xs)
                }
            }
            if allowed.isEmpty {
                Text("未开放容器动作：服务端白名单为空。").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
            }
        }
    }

    private func actionButton(_ title: String, action: String, name: String) -> some View {
        Button(title) {
            pendingConfirm = ServerActionRequest(action: action, target: name, label: "\(title)容器 \(name)")
        }
        .font(NexusFont.caption)
        .buttonStyle(.bordered)
        .tint(action == "container_stop" ? Color.nexusDanger : Color.nexusAccent)
    }

    @ViewBuilder
    private func imagesSection(_ p: ServerPanel) -> some View {
        let list = p.images ?? []
        if !list.isEmpty {
            DisclosureGroup("镜像（\(list.count)）") {
                ForEach(Array(list.enumerated()), id: \.offset) { _, img in
                    HStack(spacing: NexusSpace.sm) {
                        VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                            Text("\(img.repo ?? "镜像"):\(img.tag ?? "")").font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary)
                            if let id = img.id, !id.isEmpty {
                                Text(id).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                            }
                        }
                        Spacer()
                        Text(nexusBytes(img.size)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                    }
                }
            }
            .font(NexusFont.footnote)
        }
    }

    @ViewBuilder
    private func servicesSection(_ p: ServerPanel) -> some View {
        let list = p.services ?? []
        if !list.isEmpty {
            Section("服务") {
                ForEach(Array(list.enumerated()), id: \.offset) { _, s in
                    HStack(spacing: NexusSpace.sm) {
                        Text(s.name ?? "服务").font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary)
                        Spacer()
                        if let sub = s.sub, !sub.isEmpty {
                            Text(sub).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                        }
                        StatusPill(s.state ?? "未知", tone: NexusTone.status(s.state))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func cronSection(_ p: ServerPanel) -> some View {
        let list = p.cron ?? []
        if !list.isEmpty {
            DisclosureGroup("定时任务（\(list.count)）") {
                ForEach(Array(list.enumerated()), id: \.offset) { _, c in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        Text("\(c.user ?? "用户") · \(c.schedule ?? "—")").font(NexusFont.caption).foregroundStyle(Color.nexusTextPrimary)
                        Text(c.command ?? "").font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextSecondary).lineLimit(3)
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
            .font(NexusFont.footnote)
        }
    }

    @ViewBuilder
    private func agentsSection(_ p: ServerPanel) -> some View {
        let list = p.agents ?? []
        if !list.isEmpty {
            Section("智能体") {
                ForEach(Array(list.enumerated()), id: \.offset) { _, a in
                    HStack(spacing: NexusSpace.sm) {
                        Text(a.name ?? "智能体").font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary)
                        Spacer()
                        if let pid = a.pid {
                            Text("PID \(pid)").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                        }
                        StatusPill(a.status ?? "未知", tone: NexusTone.status(a.status))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func healthSection(_ p: ServerPanel) -> some View {
        let list = p.api_health ?? []
        if !list.isEmpty {
            Section("API 健康") {
                ForEach(Array(list.enumerated()), id: \.offset) { _, h in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        HStack(spacing: NexusSpace.xs) {
                            Text(h.name ?? "接口").font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                            StatusPill(h.ok == true ? "正常" : "异常", tone: h.ok == true ? .success : .danger)
                            Spacer()
                            if let ms = h.latency_ms {
                                Text(String(format: "%.0f ms", ms)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                            }
                        }
                        if let u = h.url, !u.isEmpty {
                            Text(u).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextSecondary).lineLimit(1)
                        }
                        if let st = h.status, !st.displayText.isEmpty {
                            Text("HTTP \(st.displayText)").font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                        }
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
        }
    }

    @ViewBuilder
    private func storageSection(_ p: ServerPanel) -> some View {
        let list = p.storage ?? []
        if !list.isEmpty {
            Section("存储") {
                ForEach(Array(list.enumerated()), id: \.offset) { _, s in
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        HStack {
                            Text(s.mount ?? "挂载点").font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextPrimary)
                            Spacer()
                            Text(s.pct.map { String(format: "%.1f%%", $0) } ?? "未获取到").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                        }
                        if let pct = s.pct {
                            ProgressView(value: min(max(pct / 100, 0), 1))
                        }
                        Text("\(nexusBytes(s.used)) / \(nexusBytes(s.total)) · 可用 \(nexusBytes(s.available))")
                            .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func backupsSection(_ p: ServerPanel) -> some View {
        let list = p.backups ?? []
        if !list.isEmpty {
            Section("备份") {
                ForEach(Array(list.enumerated()), id: \.offset) { _, b in
                    VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                        if let path = b.path, !path.isEmpty { CopyablePathRow(path: path) }
                        Text("\(nexusBytes(b.size)) · \(nexusTimeAgoValue(b.mtime))")
                            .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
        }
    }
}

private struct ServerLogName: Identifiable {
    let name: String
    var id: String { name }
}

// MARK: - Mac 面板
private struct MacActionRequest: Identifiable {
    let id = UUID()
    let action: String
    let label: String
}

struct MacPanelView: View {
    @ObservedObject var model: AppModel
    @State private var panel: MacPanel?
    @State private var error: String?
    @State private var loading = true
    @State private var pendingConfirm: MacActionRequest?
    @State private var pendingAfterUnlock: MacActionRequest?
    @State private var showUnlock = false
    @State private var outcome: String?
    @State private var outcomeOK = true
    @State private var browseRoot: String?
    @State private var rootForBrowser = ""

    var body: some View {
        List {
            if let err = error {
                Section { ErrorBanner(err) { Task { await load() } } }
            }
            if loading && panel == nil {
                Section { LoadingRow("正在读取 Mac 面板…") }
            }
            if let outcome {
                Section {
                    Text(outcome).font(NexusFont.footnote).foregroundStyle(outcomeOK ? Color.nexusSuccess : Color.nexusDanger)
                }
            }
            if let p = panel {
                overviewSection(p)
                metricsSection(p)
                projectsSection(p)
                runtimeSection(p)
                processesSection(p)
                servicesSection(p)
                capabilitiesSection(p)
                filesSection(p)
                actionsSection(p)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NexusBackdrop())
        .scrollContentBackground(.hidden).background(NexusBackdrop()).navigationTitle("Mac")
        .refreshable { await load() }
        .task { await load() }
        .confirmationDialog(
            pendingConfirm?.label ?? "确认执行？",
            isPresented: Binding(get: { pendingConfirm != nil }, set: { if !$0 { pendingConfirm = nil } }),
            titleVisibility: .visible
        ) {
            if let req = pendingConfirm {
                Button("确认执行") {
                    let request = req
                    pendingConfirm = nil
                    Task { await execute(request) }
                }
            }
            Button("取消", role: .cancel) { pendingConfirm = nil }
        } message: {
            Text("白名单动作需口令解锁并写入审计；桥接重启前会备份。")
        }
        .sheet(isPresented: $showUnlock) {
            UnlockSheet(model: model) {
                if let req = pendingAfterUnlock {
                    pendingAfterUnlock = nil
                    Task { await perform(req) }
                }
            }
        }
        .sheet(isPresented: Binding(get: { browseRoot != nil }, set: { if !$0 { browseRoot = nil } })) {
            NavigationStack {
                FileBrowserView(model: model, mode: .macDevice, initialPath: rootForBrowser)
                    .toolbar { ToolbarItem(placement: .primaryAction) { Button("关闭") { browseRoot = nil } } }
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let r: MacPanel = try await model.client.decode(MacPanel.self, path: "api/devices/mac/panel")
            panel = r
            error = r.error
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func execute(_ req: MacActionRequest) async {
        if model.elevatedRemaining <= 0 {
            pendingAfterUnlock = req
            showUnlock = true
            return
        }
        await perform(req)
    }

    private func perform(_ req: MacActionRequest) async {
        outcome = nil
        let r = await model.performAction(path: "api/devices/mac/action", payload: [
            "action": req.action,
            "confirm": true,
        ])
        if r.needsUnlock {
            pendingAfterUnlock = req
            showUnlock = true
            return
        }
        outcomeOK = r.ok
        outcome = r.ok ? "已执行：\(req.label)\(r.message.map { " · \($0)" } ?? "")" : "执行失败：\(r.message ?? "未知错误")"
        if r.ok { await load() }
    }

    @ViewBuilder
    private func overviewSection(_ p: MacPanel) -> some View {
        Section("概览") {
            HStack(spacing: NexusSpace.sm) {
                Text("状态").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary).frame(width: 76, alignment: .leading)
                StatusPill(p.online == true ? "在线" : "离线", tone: p.online == true ? .success : .neutral)
                Spacer()
            }
            KeyValueRow("主机名", p.hostname)
            KeyValueRow("系统", p.os)
            KeyValueRow("型号", p.model)
            KeyValueRow("运行时长", p.uptime_sec.map { nexusDuration(Int($0)) } ?? "未获取到")
            KeyValueRow("来源", p.source)
            KeyValueRow("读取时间", nexusClock(p.fetched_at))
        }
    }

    @ViewBuilder
    private func metricsSection(_ p: MacPanel) -> some View {
        let extraKeys: [String] = (p.metrics?.objectValue?.keys.sorted() ?? []).filter { !["cpu_load", "memory", "disk", "network"].contains($0) }
        Section("指标") {
            if let m = p.metrics {
                if let load = m["cpu_load"] {
                    KeyValueRow("CPU 负载", load.displayText)
                }
                if let mem = m["memory"]?.objectValue {
                    KeyValueRow("内存", "\(nexusBytes(mem["used"]?.doubleValue)) / \(nexusBytes(mem["total"]?.doubleValue)) · 可用 \(nexusBytes(mem["available"]?.doubleValue))")
                }
                if let disk = m["disk"]?.objectValue {
                    KeyValueRow("磁盘", "\(nexusBytes(disk["used"]?.doubleValue)) / \(nexusBytes(disk["total"]?.doubleValue))\((disk["pct"]?.doubleValue).map { String(format: " · %.1f%%", $0) } ?? "")")
                }
                if let net = m["network"]?.objectValue {
                    KeyValueRow("网络接收", "\(nexusBytes(net["rx_bytes"]?.doubleValue))\(net["rx_rate"]?.doubleValue.map { " · \(nexusBytes($0))/s" } ?? "")")
                    KeyValueRow("网络发送", "\(nexusBytes(net["tx_bytes"]?.doubleValue))\(net["tx_rate"]?.doubleValue.map { " · \(nexusBytes($0))/s" } ?? "")")
                }
                ForEach(extraKeys, id: \.self) { key in
                    KeyValueRow(key, m[key]?.displayText)
                }
            } else {
                Text("未获取到指标").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            }
        }
    }

    @ViewBuilder
    private func projectsSection(_ p: MacPanel) -> some View {
        let list = p.projects ?? []
        if !list.isEmpty {
            Section("项目") {
                ForEach(Array(list.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        HStack(spacing: NexusSpace.xs) {
                            Text(item["name"]?.stringValue ?? "项目").font(NexusFont.footnote.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
                            if let branch = item["branch"]?.stringValue, !branch.isEmpty {
                                StatusPill(branch, tone: .neutral)
                            }
                        }
                        if let path = item["path"]?.stringValue, !path.isEmpty {
                            CopyablePathRow(path: path)
                        }
                        if let lc = item["last_commit"]?.stringValue ?? item["last_commit"]?.displayText, !lc.isEmpty {
                            Text("最后提交：\(lc)").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).lineLimit(2)
                        }
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
        }
    }

    @ViewBuilder
    private func runtimeSection(_ p: MacPanel) -> some View {
        Section("DSH / Codex") {
            KeyValueRow("DSH", p.dsh?.running == true ? "运行中\(p.dsh?.version.map { " · \($0)" } ?? "")" : "未运行")
            KeyValueRow("Codex", p.codex?.version)
            KeyValueRow("Codex 认证", p.codex?.auth == true ? "已认证" : "未认证")
        }
    }

    @ViewBuilder
    private func processesSection(_ p: MacPanel) -> some View {
        let list = p.processes ?? []
        if !list.isEmpty {
            DisclosureGroup("进程（\(list.count)）") {
                ForEach(Array(list.enumerated()), id: \.offset) { _, proc in
                    HStack(spacing: NexusSpace.sm) {
                        Text(proc.name ?? "进程").font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary)
                        Spacer()
                        if let pid = proc.pid { Text("PID \(pid)").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary) }
                        Text("CPU \(proc.cpu?.displayText ?? "—") · 内存 \(proc.mem?.displayText ?? "—")")
                            .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                    }
                    .padding(.vertical, NexusSpace.xxs)
                }
            }
            .font(NexusFont.footnote)
        }
    }

    @ViewBuilder
    private func servicesSection(_ p: MacPanel) -> some View {
        let list = p.services ?? []
        if !list.isEmpty {
            Section("服务") {
                ForEach(Array(list.enumerated()), id: \.offset) { _, s in
                    HStack(spacing: NexusSpace.sm) {
                        Text(s.label ?? "服务").font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                        Spacer()
                        StatusPill(s.status ?? "未知", tone: NexusTone.status(s.status))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func capabilitiesSection(_ p: MacPanel) -> some View {
        let caps = p.capabilities ?? []
        if !caps.isEmpty {
            Section("能力") {
                ForEach(caps) { cap in
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        HStack(spacing: NexusSpace.xs) {
                            Text(cap.name ?? "能力").font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                            StatusPill(cap.available == true ? "可用" : "不可用", tone: cap.available == true ? .success : .warning)
                        }
                        if let d = cap.detail, !d.isEmpty {
                            Text(d).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                        }
                        if cap.available != true {
                            Text("原因：\(cap.reason?.isEmpty == false ? (cap.reason ?? "") : "服务端未说明原因")")
                                .font(NexusFont.caption2).foregroundStyle(Color.nexusWarning)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func filesSection(_ p: MacPanel) -> some View {
        Section("文件浏览与上传下载") {
            let roots = p.files_roots ?? []
            if roots.isEmpty {
                Text("未获取到白名单根目录").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(Array(roots.enumerated()), id: \.offset) { _, root in
                    HStack(spacing: NexusSpace.sm) {
                        Text(root).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                        Spacer()
                        Button("浏览") {
                            rootForBrowser = root
                            browseRoot = root
                        }
                        .font(NexusFont.caption)
                    }
                }
            }
            Text("上传写入 ~/Downloads/nexus-inbox/；仅白名单根目录内可浏览与下载。")
                .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
        }
    }

    @ViewBuilder
    private func actionsSection(_ p: MacPanel) -> some View {
        let allowed = p.actions_allowed ?? []
        Section("白名单动作") {
            if allowed.isEmpty {
                Text("未开放白名单动作").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            } else {
                ForEach(allowed, id: \.self) { action in
                    Button(role: .destructive) {
                        pendingConfirm = MacActionRequest(action: action, label: actionLabel(action))
                    } label: {
                        Label(actionLabel(action), systemImage: "exclamationmark.triangle")
                    }
                }
            }
        }
    }

    private func actionLabel(_ action: String) -> String {
        switch action {
        case "bridge_restart": return "重启 Mac 桥接"
        default: return action
        }
    }
}

// MARK: - 其他设备（Zero / MiTV / C152 / P4X）
struct GenericDevicePanelView: View {
    @ObservedObject var model: AppModel
    let deviceId: String
    @State private var device: GenericDeviceInfo?
    @State private var error: String?
    @State private var loading = true

    private var title: String {
        switch deviceId {
        case "zero": return "天枢 Zero"
        case "mitv": return "MiTV"
        case "c152": return "C152"
        case "p4x": return "P4X"
        default: return deviceId.uppercased()
        }
    }

    private var icon: String {
        switch deviceId {
        case "zero": return "ipad.and.iphone"
        case "mitv": return "tv"
        case "c152": return "talk"
        case "p4x": return "cpu"
        default: return "desktopcomputer"
        }
    }

    var body: some View {
        List {
            if let err = error {
                Section { ErrorBanner(err) { Task { await load() } } }
            }
            if loading && device == nil {
                Section { LoadingRow("正在读取设备能力…") }
            }
            if let d = device {
                Section("概览") {
                    HStack(spacing: NexusSpace.sm) {
                        Image(systemName: icon).foregroundStyle(Color.nexusTextSecondary)
                        Text(d.name ?? title).font(NexusFont.headline).foregroundStyle(Color.nexusTextPrimary)
                        Spacer()
                        StatusPill(d.online == true ? "在线" : (d.status == "offline" ? "离线" : "状态未知"), tone: d.online == true ? .success : .neutral)
                    }
                    KeyValueRow("状态", d.status)
                    KeyValueRow("摘要", d.summary)
                    if let detail = d.detail, !detail.displayText.isEmpty {
                        KeyValueRow("详情", detail.displayText)
                    }
                    KeyValueRow("来源", d.source)
                    KeyValueRow("读取时间", nexusClock(d.fetched_at))
                }
                Section("能力") {
                    let caps = d.capabilities ?? []
                    if caps.isEmpty {
                        Text("未获取到能力清单").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                    } else {
                        ForEach(caps) { cap in
                            VStack(alignment: .leading, spacing: NexusSpace.xs) {
                                HStack(spacing: NexusSpace.xs) {
                                    Text(cap.name ?? "能力").font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                                    StatusPill(cap.available == true ? "可用" : "不可用", tone: cap.available == true ? .success : .warning)
                                }
                                if let de = cap.detail, !de.isEmpty {
                                    Text(de).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                                }
                                if cap.available != true {
                                    Text("原因：\(cap.reason?.isEmpty == false ? (cap.reason ?? "") : "服务端未说明原因")")
                                        .font(NexusFont.caption2).foregroundStyle(Color.nexusWarning)
                                }
                            }
                        }
                    }
                }
            } else if error == nil && !loading {
                Section {
                    EmptyStateView("未获取到设备面板", systemImage: "desktopcomputer", description: "服务端未返回该设备信息。")
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NexusBackdrop())
        .scrollContentBackground(.hidden).background(NexusBackdrop()).navigationTitle(title)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let r: GenericDevicePanelResponse = try await model.client.decode(GenericDevicePanelResponse.self, path: "api/devices/\(deviceId)/panel")
            device = r.device
            error = device == nil ? "服务端未返回设备信息" : nil
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
