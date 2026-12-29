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
                        }.accessibilityIdentifier("device.catalog."+d.id)
                    }
                } footer: {
                    Text("每台设备独立面板；不可用能力显示原因；白名单动作需二次确认与口令解锁并写入审计。")
                }
            }
            .listStyle(.plain)
            .nexusNavigationSurface()
            .navigationTitle("设备")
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
        case "zero", "mitv", "c152", "p4x": GenericDevicePanelView(model: model, deviceId: deviceId)
        case "dsh", "hermes", "taiyi", "nexus": ServerPanelView(model: model)
        case "dsh-mac", "dshmac": MacPanelView(model: model)
        default: EmptyStateView("未确认设备目标", systemImage:"questionmark.circle",description:"该标识没有已验证设备接口。")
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
    @State private var cpuSamples: [Double] = []
    @State private var error: String?
    @State private var latestRequest = UUID()
    @State private var loading = true
    @State private var pendingConfirm: ServerActionRequest?
    @State private var pendingAfterUnlock: ServerActionRequest?
    @State private var showUnlock = false
    @State private var performingAction = false
    @State private var outcome: String?
    @State private var outcomeOK = true
    @State private var logsName: String?
    @State private var logsText: String?
    @State private var logsError: String?

    var body: some View {
        List {
            Section("模型服务器能力") {
                NavigationLink("能力索引"){NexusCapabilityIndexView(model:model)}
                    .accessibilityIdentifier("device.capability.index")
                NavigationLink("统一执行器与任务审批"){ServerOperatorView(model:model)}.accessibilityIdentifier("device.server.operator")
            }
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
                Section {
                    NexusRuntimeSignal(online:error == nil ? p.online : nil,fetched:p.fetched_at,values:dashboardMetrics(p),
                    receive:p.metrics?.network?.rx_rate,send:p.metrics?.network?.tx_rate,samples:cpuSamples)
                }
                Section("当前工作") { NexusDeviceWorkload(model:model,deviceId:"server") }
                if error != nil || !NexusOperationsPresentation.recent(p.fetched_at) {
                    Section { Label("下方是最近取得的主机记录，非当前在线证明。",systemImage:"clock")
                        .font(.caption).foregroundStyle(.secondary) }
                }
                agentsSection(p)
                Section {
                    DisclosureGroup("服务与接口详情") {
                        servicesSection(p)
                        healthSection(p)
                        containersSection(p)
                    }
                    DisclosureGroup("资源与存储详情") {
                        metricsSection(p)
                        storageSection(p)
                        backupsSection(p)
                    }
                    DisclosureGroup("主机技术详情") {
                        cronSection(p)
                        imagesSection(p)
                        overviewSection(p)
                    }
                }
                if !p.decodeWarnings.isEmpty {
                    Section { Text("部分数据暂不可读：\(p.decodeWarnings.map(nexusDeviceWarningLabel).joined(separator: "、"))。其余数据仍可查看。").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary) }
                }
                Section("诊断") { DeviceHistoryLink(model:model,deviceId:"server") }
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.interactively)
        .nexusNavigationSurface()
        .navigationTitle("云服务器")
        .modifier(DevicePanelRefresh(read: { force in await load(force: force) }))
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
                        Section { Button("复制日志") { NexusPlatform.copy(logsText) }.buttonStyle(NexusPressStyle(hapticOnPress:false)) }
                    } else if logsError == nil {
                        Section { LoadingRow("正在读取容器日志…") }
                    }
                }
                .navigationTitle("容器日志")
                .toolbar { ToolbarItem(placement: .primaryAction) { Button("关闭") { logsName = nil; logsText = nil; logsError = nil } } }
                .task { await loadLogs(sel.name) }
            }
        }
    }

    @MainActor
    private func load(force: Bool = false) async {
        let request = UUID()
        latestRequest = request
        loading = true
        defer { if latestRequest == request { loading = false } }
        do {
            let r: ServerPanel = try await model.client.decode(ServerPanel.self, path: "api/devices/server/panel" + (force ? "?force=true" : ""))
            guard latestRequest == request, !Task.isCancelled else { return }
            if r.online != true { cpuSamples=[] }
            if r.online == true, r.fetched_at != panel?.fetched_at,
               let cpu = r.metrics?.cpu?.usage_pct, cpu.isFinite, cpu >= 0, cpu <= 100 {
                cpuSamples = Array((cpuSamples + [cpu]).suffix(24))
            }
            panel = r
            error = r.error
            if force || !NexusOperationsPresentation.recent(model.tasksV2?.fetched_at,seconds:30) {
                await model.refreshTasksV2()
            }
        } catch {
            guard latestRequest == request, !Task.isCancelled else { return }
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func dashboardMetrics(_ p:ServerPanel)->[NexusRuntimeMetric] {
        let memory=p.metrics?.memory, disk=p.metrics?.disk
        var rows:[NexusRuntimeMetric]=[
            .init("CPU",p.metrics?.cpu?.usage_pct),
            .init("内存",nexusUsagePercent(used:memory?.used,total:memory?.total),capacity:NexusRuntimeMetric.capacity(memory?.used,memory?.total)),
            .init("系统盘",disk?.pct,capacity:NexusRuntimeMetric.capacity(disk?.used,disk?.total))
        ]
        if let data=(p.storage ?? []).first(where: { $0.mount != nil && $0.mount != "/" && $0.mount == "/opt/hermes-agent/data/pv-extra" }) ??
            (p.storage ?? []).first(where: { $0.mount != nil && $0.mount != "/" }) {
            rows.append(.init("数据盘",data.pct,capacity:NexusRuntimeMetric.capacity(data.used,data.total)))
        }
        return rows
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

    @MainActor private func perform(_ req: ServerActionRequest) async {
        guard !performingAction else { return }
        performingAction = true
        defer { performingAction = false }
        outcome = nil
        let r = await model.submitObservedDeviceAction(path: "api/devices/server/action", payload: [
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
        outcome = r.ok ? "已执行：\(req.label)\(r.message.map { " · \($0)" } ?? "")" : "未收到完成回执：\(r.message ?? "原因未知")。先查看操作回执和设备状态，不要直接重试。"
        if r.ok { await load(force: true) }
    }

    @ViewBuilder
    private func overviewSection(_ p: ServerPanel) -> some View {
        Section("概览") {
            HStack(spacing: NexusSpace.sm) {
                Text("状态").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary).frame(width: 76, alignment: .leading)
                StatusPill(p.online == true ? "在线" : (p.online == false ? "离线" : "状态未知"), tone: p.online == true ? .success : .neutral)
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
                            // This field lists target container names, not action verbs.
                            if p.online == true, let name = c.name, allowed.contains(name) {
                                actionButton("重启", action: "container_restart", name: name)
                                actionButton("启动", action: "container_start", name: name)
                                actionButton("停止", action: "container_stop", name: name)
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
        .disabled(performingAction)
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
                        Text(img.sizeText ?? nexusBytes(img.size)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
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
                        if a.name == "taiyi" && a.status == "scheduled" {
                            StatusPill("定时待命",tone:.neutral)
                        } else if a.status == "running" {
                            StatusPill("进程在运行",tone:.success)
                        } else if a.name == "taiyi" {
                            StatusPill("未见常驻执行进程",tone:.neutral)
                        } else {
                            StatusPill("进程状态待核实",tone:.neutral)
                        }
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
                        Text("\(b.sizeText ?? nexusBytes(b.size)) · \(nexusTimeAgoValue(b.mtime))")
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
    @State private var cpuSamples: [Double] = []
    @State private var error: String?
    @State private var latestRequest = UUID()
    @State private var loading = true
    @State private var pendingConfirm: MacActionRequest?
    @State private var pendingAfterUnlock: MacActionRequest?
    @State private var showUnlock = false
    @State private var performingAction = false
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
                Section {
                    NexusRuntimeSignal(online:error == nil ? p.online : nil,fetched:p.fetched_at,values:dashboardMetrics(p), receive:p.metrics?["network"]?["rx_rate"]?.doubleValue,send:p.metrics?["network"]?["tx_rate"]?.doubleValue,samples:cpuSamples)
                }
                Section("当前工作") { NexusDeviceWorkload(model:model,deviceId:"mac") }
                if error != nil || !NexusOperationsPresentation.recent(p.fetched_at) {
                    Section { Label("下方是最近取得的主机记录，非当前在线证明。",systemImage:"clock")
                        .font(.caption).foregroundStyle(.secondary) }
                }
                runtimeSection(p)
                projectsSection(p)
                Section {
                    DisclosureGroup("资源与进程详情") {
                        metricsSection(p)
                        processesSection(p)
                        servicesSection(p)
                    }
                    DisclosureGroup("设备技术详情") {
                        capabilitiesSection(p)
                        overviewSection(p)
                    }
                }
                if !p.decodeWarnings.isEmpty {
                    Section { Text("部分数据暂不可读：\(p.decodeWarnings.map(nexusDeviceWarningLabel).joined(separator: "、"))。其余数据仍可查看。").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary) }
                }
                Section {
                    DisclosureGroup("文件与授权操作") {
                        actionsSection(p)
                        filesSection(p)
                    }
                }
                Section("诊断") { DeviceHistoryLink(model:model,deviceId:"mac") }
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.interactively)
        .nexusNavigationSurface()
        .navigationTitle("Mac")
        .modifier(DevicePanelRefresh(read: { force in await load(force: force) }))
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

    @MainActor
    private func load(force: Bool = false) async {
        let request = UUID()
        latestRequest = request
        loading = true
        defer { if latestRequest == request { loading = false } }
        do {
            let r: MacPanel = try await model.client.decode(MacPanel.self, path: "api/devices/mac/panel" + (force ? "?force=true" : ""))
            guard latestRequest == request, !Task.isCancelled else { return }
            if r.online != true { cpuSamples=[] }
            if r.online == true, r.fetched_at != panel?.fetched_at,
               let cpu = r.metrics?["cpu_usage_pct"]?.doubleValue, cpu.isFinite, cpu >= 0, cpu <= 100 {
                cpuSamples = Array((cpuSamples + [cpu]).suffix(24))
            }
            panel = r
            error = r.error
            if force || !NexusOperationsPresentation.recent(model.tasksV2?.fetched_at,seconds:30) {
                await model.refreshTasksV2()
            }
        } catch {
            guard latestRequest == request, !Task.isCancelled else { return }
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func dashboardMetrics(_ p:MacPanel)->[NexusRuntimeMetric] {
        let memory=p.metrics?["memory"], disk=p.metrics?["disk"]
        let memUsed=memory?["used"]?.doubleValue, memTotal=memory?["total"]?.doubleValue
        return [
            .init("CPU",p.metrics?["cpu_usage_pct"]?.doubleValue),
            .init("内存",nexusUsagePercent(used:memUsed,total:memTotal),capacity:NexusRuntimeMetric.capacity(memUsed,memTotal)),
            .init("磁盘",disk?["pct"]?.doubleValue,capacity:NexusRuntimeMetric.capacity(disk?["used"]?.doubleValue,disk?["total"]?.doubleValue))
        ]
    }

    private func execute(_ req: MacActionRequest) async {
        if model.elevatedRemaining <= 0 {
            pendingAfterUnlock = req
            showUnlock = true
            return
        }
        await perform(req)
    }

    @MainActor private func perform(_ req: MacActionRequest) async {
        guard !performingAction else { return }
        performingAction = true
        defer { performingAction = false }
        outcome = nil
        let r = await model.submitObservedDeviceAction(path: "api/devices/mac/action", payload: [
            "action": req.action,
            "confirm": true,
        ])
        if r.needsUnlock {
            pendingAfterUnlock = req
            showUnlock = true
            return
        }
        outcomeOK = r.ok
        outcome = r.ok ? "已执行：\(req.label)\(r.message.map { " · \($0)" } ?? "")" : "未收到完成回执：\(r.message ?? "原因未知")。先查看操作回执和设备状态，不要直接重试。"
        if r.ok { await load(force: true) }
    }

    @ViewBuilder
    private func overviewSection(_ p: MacPanel) -> some View {
        Section("概览") {
            HStack(spacing: NexusSpace.sm) {
                Text("状态").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary).frame(width: 76, alignment: .leading)
                StatusPill(p.online == true ? "在线" : (p.online == false ? "离线" : "状态未知"), tone: p.online == true ? .success : .neutral)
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
                    KeyValueRow(mem["method"]?.stringValue == "free_inactive_speculative_estimate" ? "内存（可用量为估算）" : "内存", "\(nexusBytes(mem["used"]?.doubleValue)) / \(nexusBytes(mem["total"]?.doubleValue)) · 可用 \(nexusBytes(mem["available"]?.doubleValue))")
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
            Section("项目目录") {
                Text("发现 \(list.count) 个项目目录，目录存在不代表正在执行。").font(.caption).foregroundStyle(.secondary)
                ForEach(Array(list.enumerated()), id: \.offset) { _, item in
                    DisclosureGroup(item["name"]?.stringValue ?? "项目") {
                        KeyValueRow("分支",item["branch"]?.stringValue)
                        if let path = item["path"]?.stringValue, !path.isEmpty { CopyablePathRow(path: path) }
                        KeyValueRow("最后提交",item["last_commit"]?.stringValue)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func runtimeSection(_ p: MacPanel) -> some View {
        Section("智能体连接") {
            KeyValueRow("DSH", p.dsh?.running == true ? "发现桌面进程" : "桌面进程状态待核实")
            KeyValueRow("Codex", p.codex?.authDisplay ?? "认证状态未知")
            DisclosureGroup("版本详情") {
                KeyValueRow("DSH 版本",p.dsh?.version)
                KeyValueRow("Codex 版本",p.codex?.version)
            }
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
                            StatusPill(cap.available == true ? "可用" : (cap.available == false ? "不可用" : "状态未知"), tone: cap.available == true ? .success : .warning)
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
                    .disabled(performingAction || p.online != true || p.capabilities?.first(where: { $0.name == action })?.available != true)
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
    @State private var latestRequest = UUID()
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
                    if deviceId == "mitv" {
                        let result = d.detail?["result"]
                        Text(d.online == true ? "电视实际在线" : (d.online == false ? "电视离线" : "电视连接待确认"))
                            .font(.title2.weight(.semibold))
                        if d.online == true {
                            KeyValueRow("音量", result?["volume"]?.displayText)
                            KeyValueRow("播放状态", result?["playback"]?.displayText ?? result?["playing"]?.displayText)
                        }
                        if d.online != true, d.detail?["control_bridge_reachable"]?.boolValue == true {
                            Text("云桥可达，尚未取得电视自身在线状态。").font(.caption).foregroundStyle(.secondary)
                        }
                    } else { KeyValueRow("摘要", d.summary) }
                    DisclosureGroup("技术详情") {
                    if let detail = d.detail, let feed = detail["device_telemetry"] {
                        DeviceTelemetryFields(feed: feed)
                    }
                    if let detail = d.detail, let fields = detail.objectValue {
                        let safeDetail = JSONValue.object(fields.filter { $0.key != "device_telemetry" })
                        if !safeDetail.displayText.isEmpty { KeyValueRow("详情", safeDetail.displayText) }
                    }
                    KeyValueRow("来源", d.source)
                    KeyValueRow("读取时间", nexusClock(d.fetched_at))
                    }
                }
                if deviceId == "mitv" { MiTVControlsView(model:model,device:d,onRefresh:{ await load(force:true) }) }
                DeviceHistoryLink(model: model, deviceId: deviceId)
                Section("能力") {
                    let caps = d.capabilities ?? []
                    if caps.isEmpty {
                        Text("未获取到能力清单").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                    } else {
                        ForEach(caps) { cap in
                            VStack(alignment: .leading, spacing: NexusSpace.xs) {
                                HStack(spacing: NexusSpace.xs) {
                                    Text(cap.name ?? "能力").font(NexusFont.footnote.weight(.medium)).foregroundStyle(Color.nexusTextPrimary)
                                    StatusPill(cap.available == true ? "可用" : (cap.available == false ? "不可用" : "状态未知"), tone: cap.available == true ? .success : .warning)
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
        .scrollDismissesKeyboard(.interactively)
        .nexusNavigationSurface()
        .navigationTitle(title)
        .modifier(DevicePanelRefresh(read: { force in await load(force: force) }))
    }

    @MainActor
    private func load(force: Bool = false) async {
        let request = UUID()
        latestRequest = request
        loading = true
        defer { if latestRequest == request { loading = false } }
        do {
            let r: GenericDevicePanelResponse = try await model.client.decode(GenericDevicePanelResponse.self, path: "api/devices/\(deviceId)/panel" + (force ? "?force=true" : ""))
            guard latestRequest == request, !Task.isCancelled else { return }
            device = r.device
            error = device == nil ? "服务端未返回设备信息" : nil
        } catch {
            guard latestRequest == request, !Task.isCancelled else { return }
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

// Poll only the visible panel while foregrounded. Pull-to-refresh bypasses the
// backend snapshot cache; timer ticks use it to coalesce readers.
private struct DevicePanelRefresh: ViewModifier {
    @Environment(\.scenePhase) private var phase
    let read: (Bool) async -> Void

    func body(content: Content) -> some View {
        content
            .refreshable { await read(true) }
            .task(id: phase) {
                guard phase == .active else { return }
                await read(false)
                while !Task.isCancelled {
                    let refreshSeconds = await MainActor.run { min(max(NexusRemoteConfigStore.shared.dashboardRefreshSeconds,5),120) }
                    do { try await Task.sleep(nanoseconds: UInt64(refreshSeconds) * 1_000_000_000) } catch { return }
                    guard !Task.isCancelled else { return }
                    await read(false)
                }
            }
    }
}

private struct DeviceHistoryLink: View {
    @ObservedObject var model: AppModel
    let deviceId: String
    var body: some View {
        Section {
            NavigationLink {
                DeviceObservationHistoryView(model: model, deviceId: deviceId)
            } label: {
                Label("设备观测历史", systemImage: "clock.arrow.circlepath")
            }
            NavigationLink {
                DeviceDiagnosticsView(model: model, deviceId: deviceId)
            } label: {
                Label("连接诊断", systemImage: "waveform.path.ecg")
            }
            if deviceId == "server" || deviceId == "mac" {
                NavigationLink {
                    DeviceOperationReceiptsView(model: model, scope: deviceId)
                } label: {
                    Label("设备操作回执", systemImage: "list.bullet.rectangle")
                }
            }
        }
    }
}

private struct DeviceObservationPage: Decodable {
    struct Row: Decodable, Identifiable {
        let observed_at: Int64
        let status: String
        let control_bridge_reachable: Bool?
        var id: Int64 { observed_at }
        var label: String {
            switch status {
            case "online": return "在线"
            case "offline": return "明确离线"
            case "fault": return "通道异常"
            case "unavailable": return "未接入"
            default: return "状态未知"
            }
        }
    }
    let device: String
    let items: [Row]
    let last_confirmed_online_at: Int64?
}

private struct DeviceObservationHistoryView: View {
    @ObservedObject var model: AppModel
    let deviceId: String
    @State private var rows: [DeviceObservationPage.Row] = []
    @State private var lastOnline: Int64?
    @State private var error: String?
    @State private var loading = true
    var body: some View {
        List {
            if let error {
                Section { ErrorBanner(error) { Task { await load() } } }
            } else if loading && rows.isEmpty {
                Section { LoadingRow("正在读取历史…") }
            } else if rows.isEmpty {
                Text("尚无观测记录。读取设备面板后，新的观测才会保存在这里。")
            }
            if !loading && error == nil {
                Section("最后确认在线") {
                    if let lastOnline {
                        Text(Date(timeIntervalSince1970: Double(lastOnline) / 1000), format: .dateTime.year().month().day().hour().minute().second())
                    } else {
                        Text("暂无明确在线观测")
                    }
                    Text("这是服务端读到在线证据的时间，不是设备上报的最后心跳。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        HStack {
                            Text(row.label)
                            Spacer()
                            Text(Date(timeIntervalSince1970: Double(row.observed_at) / 1000), format: .dateTime.month().day().hour().minute().second())
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let reachable = row.control_bridge_reachable {
                            Text(reachable ? "控制桥可达" : "控制桥不可达")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text("只记录读取面板时实际取得的观测，最多保留最近 64 条。没有记录不代表设备关机。")
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.interactively)
        .nexusNavigationSurface()
        .navigationTitle("观测历史")
        .task(id: deviceId) { await load() }
        .refreshable { await load() }
    }
    @MainActor
    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let page = try await model.client.decode(DeviceObservationPage.self, path: "api/devices/\(deviceId)/history")
            if Task.isCancelled { return }
            guard page.device == deviceId else { throw URLError(.cannotParseResponse) }
            rows = page.items
            lastOnline = page.last_confirmed_online_at
            error = nil
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }
}

private struct DeviceOperationReceiptPage: Decodable {
    struct Row: Decodable, Identifiable {
        let operation_id: String
        let action: String
        let target: String
        let status: String
        let updated_at: Int64
        var id: String { operation_id }
        var statusLabel: String {
            switch status {
            case "completed": return "已收到完成回执"
            case "failed": return "执行失败"
            case "awaiting_receipt": return "已登记，未收到结果"
            default: return "结果未知，请勿直接重试"
            }
        }
        var actionLabel: String {
            switch action {
            case "container_restart": return "重启容器"
            case "container_start": return "启动容器"
            case "container_stop": return "停止容器"
            case "mac_bridge_restart": return "重启 Mac 桥"
            case "incident_resolve": return "事件结案"
            default: return "设备操作"
            }
        }
    }
    let scope: String
    let items: [Row]
}

struct DeviceOperationReceiptsView: View {
    @ObservedObject var model: AppModel
    let scope: String
    @State private var rows: [DeviceOperationReceiptPage.Row] = []
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        List {
            if let error {
                Section { ErrorBanner(error) { Task { await load() } } }
            } else if loading && rows.isEmpty {
                Section { LoadingRow("正在读取操作回执…") }
            } else if rows.isEmpty {
                Text("尚无可追溯的新操作回执。旧日志不会补造流水号。")
            }
            Section {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        Text("\(row.actionLabel) · \(row.target)").font(.headline)
                        Text(row.statusLabel)
                        Text(Date(timeIntervalSince1970: Double(row.updated_at) / 1000), format: .dateTime.month().day().hour().minute().second())
                        Text("流水号：" + row.operation_id).textSelection(.enabled)
                    }.font(.caption)
                }
            } footer: {
                Text("仅显示日志末段里最近 40 个已登记操作。没有完成回执不等于执行失败。")
            }
        }.listStyle(.plain)
        .nexusNavigationSurface()
        .navigationTitle("操作回执")
        .task(id: scope) { await load() }
        .refreshable { await load() }
    }
    @MainActor private func load() async {
        loading = true
        defer { loading = false }
        do {
            let response = try await model.client.decode(DeviceOperationReceiptPage.self, path: "api/ops/receipts/\(scope)")
            guard !Task.isCancelled else { return }
            guard response.scope == scope else { throw URLError(.cannotParseResponse) }
            rows = response.items
            error = nil
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }
}

private struct DeviceTelemetryFields: View {
    let feed: JSONValue
    private func when(_ key: String) -> String? {
        guard let ms = feed[key]?.doubleValue, ms.isFinite, ms > 0 else { return nil }
        return Date(timeIntervalSince1970: ms / 1000).formatted(date: .abbreviated, time: .standard)
    }
    private var freshness: String {
        switch feed["state"]?.stringValue {
        case "fresh": return "在有效期内"
        case "stale": return "已过期，不据此判断当前状态"
        case "missing": return "尚未收到设备上报"
        case "identity_mismatch": return "设备标识不匹配，已忽略"
        case "invalid_time": return "设备时间无效，已忽略"
        case "unsafe_permissions": return "同步文件权限不可信，已忽略"
        default: return "同步源不可用"
        }
    }
    var body: some View {
        KeyValueRow("同步源", freshness)
        if let time = when("observed_at_ms") { KeyValueRow("上游观测时间", time) }
        if let time = when("last_heartbeat_at_ms") {
            let state = feed["heartbeat_freshness"]?.stringValue
            let label = state == "fresh" ? "设备最后心跳（有效期内）" : state == "stale" ? "设备最后心跳（已过期）" : "设备最后心跳（鲜度未知）"
            KeyValueRow(label, time)
        }
        if let binding = feed["binding"]?.objectValue,
           let state = binding["state"]?.stringValue,
           let ms = binding["observed_at_ms"]?.doubleValue, ms.isFinite, ms > 0 {
            let actual = state == "paired" ? "已配对" : state == "unpaired" ? "未配对" : state == "revoked" ? "已撤销" : "未知"
            let historical = binding["freshness"]?.stringValue != "fresh"
            KeyValueRow(historical ? "上次配对记录（非当前）" : "上游配对记录", actual)
            KeyValueRow("配对来源观测", Date(timeIntervalSince1970: ms / 1000).formatted(date: .abbreviated, time: .standard))
        }
        if let version = feed["software_version"]?.stringValue { KeyValueRow("实报版本", version) }
        if let foreground = feed["foreground_app_id"]?.stringValue { KeyValueRow("实际前台应用", foreground) }
        if let v = feed["hub_foreground"]?.boolValue { KeyValueRow("MiTV Hub 前台", v ? "是" : "否") }
        if let v = feed["jarvis_foreground"]?.boolValue { KeyValueRow("贾维斯前台", v ? "是" : "否") }
    }
}

private struct DeviceDiagnosticPage: Decodable {
    struct Check: Decodable, Identifiable {
        let key: String
        let title: String
        let state: String
        let evidence: String
        var id: String { key }
        var label: String {
            switch state {
            case "yes": return "是"
            case "no": return "否"
            case "fresh": return "有效期内"
            case "stale": return "已过期"
            case "unconfigured": return "未配置"
            case "present": return "有记录"
            case "identity_mismatch": return "标识不匹配"
            case "missing": return "无上报"
            case "invalid_time", "invalid_snapshot": return "上报无效"
            case "unsafe_permissions", "unreadable", "invalid_directory": return "来源不可用"
            default: return "未知"
            }
        }
    }
    let device: String
    let observed_at: Int64?
    let upstream_observed_at: Int64?
    let last_heartbeat_at_ms: Int64?
    let heartbeat_freshness: String?
    let panel_fetched_at: Int64?
    let checks: [Check]
}

private struct DeviceDiagnosticsView: View {
    @ObservedObject var model: AppModel
    let deviceId: String
    @State private var page: DeviceDiagnosticPage?
    @State private var latestRequest = UUID()
    @State private var error: String?
    var body: some View {
        List {
            if let error { Section { ErrorBanner(error) { Task { await load(force: true) } } } }
            if let page {
                Section {
                    if let ts = page.panel_fetched_at ?? page.observed_at {
                        KeyValueRow("后端面板采集", Date(timeIntervalSince1970: Double(ts) / 1000).formatted(date: .abbreviated, time: .standard))
                    }
                    if let ts = page.upstream_observed_at {
                        KeyValueRow("上游在线证据", Date(timeIntervalSince1970: Double(ts) / 1000).formatted(date: .abbreviated, time: .standard))
                    }
                    if let beat = page.last_heartbeat_at_ms {
                        KeyValueRow(page.heartbeat_freshness == "stale" ? "设备最后心跳（已过期）" : "设备最后心跳", Date(timeIntervalSince1970: Double(beat) / 1000).formatted(date: .abbreviated, time: .standard))
                    }
                    ForEach(page.checks) { check in
                        VStack(alignment: .leading, spacing: NexusSpace.xs) {
                            HStack { Text(check.title); Spacer(); Text(check.label) }
                            Text(check.evidence).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("来自同一次设备面板观测。诊断不启动、停止或控制设备。")
                }
            } else if error == nil {
                LoadingRow("正在读取诊断…")
            }
        }.listStyle(.plain)
        .nexusNavigationSurface()
        .navigationTitle("连接诊断")
        .task(id: deviceId) { await load() }
        .refreshable { await load(force: true) }
    }
    @MainActor private func load(force: Bool = false) async {
        let request = UUID()
        latestRequest = request
        do {
            let next = try await model.client.decode(DeviceDiagnosticPage.self, path: "api/devices/\(deviceId)/diagnostics" + (force ? "?force=true" : ""))
            guard latestRequest == request, !Task.isCancelled else { return }
            guard next.device == deviceId else { throw URLError(.cannotParseResponse) }
            page = next
            error = nil
        } catch {
            guard latestRequest == request, !Task.isCancelled else { return }
            page = nil
            self.error = error.localizedDescription
        }
    }
}
