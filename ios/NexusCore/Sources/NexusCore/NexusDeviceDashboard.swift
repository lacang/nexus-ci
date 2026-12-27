import SwiftUI

struct NexusRuntimeSignal: View {
    let online: Bool?
    let fetched: Int?
    let values: [(String, Double?)]
    let receive: Double?
    let send: Double?
    let samples: [Double]

    private var stale: Bool {
        guard let fetched else { return true }
        let time = Double(fetched) / (fetched > 10_000_000_000 ? 1000 : 1)
        return abs(Date().timeIntervalSince1970 - time) > 120
    }

    private var readings: [Double] { values.compactMap { valid($0.1) } }
    private func valid(_ v: Double?) -> Double? {
        guard let v, v.isFinite, v >= 0, v <= 100 else { return nil }
        return v
    }
    private var state: (String, Color) {
        if stale { return ("状态待刷新", .secondary) }
        if online == false { return ("离线", .nexusDanger) }
        guard online == true else { return ("连接待确认", .secondary) }
        guard let peak = readings.max() else { return ("在线 · 负载未知", .secondary) }
        if peak >= 95 { return ("资源压力过高", .nexusDanger) }
        if peak >= 80 { return ("负载较高", .nexusWarning) }
        if readings.count == values.count && peak < 40 { return ("负载较低", .nexusSuccess) }
        return ("在线 · 已知资源正常", .nexusSuccess)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Circle().fill(state.1).frame(width:12,height:12)
                Text(state.0).font(.title2.weight(.semibold)).foregroundStyle(state.1)
                Spacer()
                if stale { Image(systemName:"clock.badge.exclamationmark") }
            }
            Text("最近采样 " + nexusClock(fetched)).font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:85))],spacing:10) {
                ForEach(Array(values.enumerated()),id:\.offset) { _, item in
                    VStack(spacing:6) {
                        ZStack {
                            Circle().stroke(Color.secondary.opacity(0.15),lineWidth:8)
                            if let v = valid(item.1), !stale, online == true {
                                Circle().trim(from:0,to:CGFloat(v/100)).stroke(v >= 95 ? Color.nexusDanger : v >= 80 ? Color.nexusWarning : Color.nexusAccent,style:StrokeStyle(lineWidth:8,lineCap:.round)).rotationEffect(.degrees(-90))
                                Text(String(format:"%.0f%%",v)).font(.headline)
                            } else { Text("—").foregroundStyle(.secondary) }
                        }.frame(width:66,height:66)
                        Text(item.0).font(.caption)
                    }.accessibilityElement(children:.combine)
                }
            }
            HStack {
                Label((!stale && online == true ? receive : nil).map { nexusBytes($0) + "/s" } ?? "接收未知",systemImage:"arrow.down")
                Spacer()
                Label((!stale && online == true ? send : nil).map { nexusBytes($0) + "/s" } ?? "发送未知",systemImage:"arrow.up")
            }.font(.caption).foregroundStyle(.secondary)
            if samples.count > 1 {
                Text("CPU 本次查看期间采样趋势").font(.caption).foregroundStyle(.secondary)
                GeometryReader { g in
                    Path { p in
                        for (i,s) in samples.enumerated() {
                            let pt = CGPoint(x:g.size.width * CGFloat(i)/CGFloat(samples.count-1),y:g.size.height * (1-CGFloat(s)/100))
                            if i == 0 { p.move(to:pt) } else { p.addLine(to:pt) }
                        }
                    }.stroke(Color.nexusAccent,style:StrokeStyle(lineWidth:2,lineCap:.round,lineJoin:.round))
                }.frame(height:42)
            }
        }
        .padding(.vertical,12)
    }
}

func nexusUsagePercent(used: Double?, total: Double?) -> Double? {
    guard let used, let total, used.isFinite, total.isFinite, used >= 0, total > 0, used <= total else { return nil }
    return used / total * 100
}

struct MiTVControlsView: View {
    @ObservedObject var model: AppModel
    let device: GenericDeviceInfo
    let onRefresh: () async -> Void
    @State private var proposed: String?
    @State private var pending = false
    @State private var message: String?
    @State private var unlock = false
    private func allows(_ name: String) -> Bool {
        device.online == true && device.capabilities?.contains(where: { $0.name == name && $0.available == true }) == true
    }
    var body: some View {
        Section("遥控") {
            HStack(spacing:20) {
                Button { proposed = "volume_down" } label: { Label("降低音量",systemImage:"speaker.minus") }
                    .buttonStyle(.bordered).disabled(pending || !allows("volume"))
                Button { proposed = "volume_up" } label: { Label("增大音量",systemImage:"speaker.plus") }
                    .buttonStyle(.bordered).disabled(pending || !allows("volume"))
            }
            Button { proposed = "open_mitvhub" } label: { Label("打开电视中心",systemImage:"tv") }
                .disabled(pending || !allows("open_mitvhub"))
            if model.elevatedRemaining <= 0 && device.online == true {
                Button("解锁设备控制") { unlock = true }
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
        .confirmationDialog("确认电视操作？",isPresented:Binding(get:{proposed != nil},set:{if !$0 { proposed=nil }})) {
            Button("确认执行") {
                if let action = proposed {
                    proposed=nil
                    Task { await execute(action) }
                }
            }
            Button("取消",role:.cancel) { proposed=nil }
        }
        .sheet(isPresented:$unlock) { UnlockSheet(model:model) {} }
    }

    private struct Receipt: Decodable { var ok: Bool?; var device: String?; var action: String?; var audit: String? }
    @MainActor private func execute(_ action:String) async {
        guard !pending, model.authenticated, !model.locked, model.elevatedRemaining > 0,
              device.online == true, [ "volume_up", "volume_down", "open_mitvhub" ].contains(action),
              allows(action == "open_mitvhub" ? "open_mitvhub" : "volume") else {
            message="设备或权限状态已改变，未提交操作。"; return
        }
        let server=model.serverURL, login=model.cookie
        pending=true
        defer { pending=false }
        do {
            let result:Receipt = try await model.decode(Receipt.self,path:"api/devices/mitv/action",method:"POST",payload:["action":action])
            guard server == model.serverURL, login == model.cookie, !model.locked else { return }
            message=result.ok == true && result.device == "mitv" && result.action == action && result.audit == "recorded" ? "命令已获云桥回执，请查看最新电视状态。" : "未取得明确回执，请查看设备状态，勿重复操作。"
        } catch {
            message="未确认操作结果，请查看设备状态，勿重复操作。"
        }
        await onRefresh()
    }
}
