import SwiftUI

struct NexusRuntimeMetric: Identifiable {
    let label: String
    let value: Double?
    let capacity: String?
    var id: String { label }
    init(_ label:String,_ value:Double?,capacity:String?=nil) {
        self.label=label; self.value=value; self.capacity=capacity
    }
    static func capacity(_ used:Double?,_ total:Double?) -> String? {
        guard let used, let total, used.isFinite, total.isFinite, used >= 0, total > 0 else { return nil }
        return nexusBytes(used) + " / " + nexusBytes(total)
    }
}

struct NexusRuntimeSignal: View {
    let online: Bool?
    let fetched: Int?
    let values: [NexusRuntimeMetric]
    let receive: Double?
    let send: Double?
    let samples: [Double]

    private var readable: Bool { online == true && NexusOperationsPresentation.recent(fetched) }
    private var state: NexusOperationsPresentation.ResourceState {
        NexusOperationsPresentation.resourceState(online:online,fetched:fetched,values:values.map(\.value),receive:receive,send:send)
    }
    private var tint:Color {
        switch state {
        case .critical,.disconnected: return .nexusDanger
        case .busy: return .nexusWarning
        case .idle,.moderate: return .nexusSuccess
        default: return .secondary
        }
    }
    private var columns:[GridItem] { Array(repeating: GridItem(.flexible(minimum:0),spacing:8,alignment:.top),count: max(1,min(values.count,4))) }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:8) {
                Circle().fill(tint).frame(width:9,height:9)
                Text(state.label).font(.headline).foregroundStyle(tint)
                Spacer()
            }
            Text("最近采样 " + nexusClock(fetched)).font(.caption2).foregroundStyle(.secondary)
            LazyVGrid(columns:columns,alignment:.center,spacing:12) {
                ForEach(values) { item in
                    metric(item)
                }
            }
            HStack {
                Label(rate(receive, direction:"接收"),systemImage:"arrow.down")
                Spacer(minLength:8)
                Label(rate(send, direction:"发送"),systemImage:"arrow.up")
            }.font(.caption).foregroundStyle(.secondary)
            if readable && samples.count >= 3 {
                HStack {
                    Text("本次 CPU 采样 · \(samples.count) 次")
                    Spacer()
                    if let peak=samples.max(){Text("峰值 \(Int(peak.rounded()))%")}
                }.font(.caption2).foregroundStyle(.secondary)
                GeometryReader { g in
                    Path { p in
                        for (i,s) in samples.enumerated() {
                            let pt = CGPoint(x:g.size.width * CGFloat(i)/CGFloat(samples.count-1),y:g.size.height * (1-CGFloat(s)/100))
                            if i == 0 { p.move(to:pt) } else { p.addLine(to:pt) }
                        }
                    }.stroke(Color.nexusAccent,style:StrokeStyle(lineWidth:2,lineCap:.round,lineJoin:.round))
                }.frame(height:32)
                .accessibilityLabel("本次展示期间的实际 CPU 使用率趋势")
            }
        }.padding(.vertical,8)
    }
    private func metric(_ item:NexusRuntimeMetric) -> some View {
        VStack(spacing:5) {
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.13),lineWidth:6)
                if readable,let v=NexusOperationsPresentation.validPercent(item.value) {
                    Circle().trim(from:0,to:CGFloat(v/100))
                        .stroke(v >= 95 ? Color.nexusDanger : v >= 80 ? Color.nexusWarning : Color.nexusAccent,style:StrokeStyle(lineWidth:6,lineCap:.round))
                        .rotationEffect(.degrees(-90))
                    Text(String(format:"%.0f%%",v)).font(.subheadline.weight(.semibold)).monospacedDigit()
                } else {
                    Text("—").foregroundStyle(.secondary)
                }
            }.frame(width:58,height:58)
            Text(item.label).font(.caption.weight(.medium)).lineLimit(1).frame(height:18)
            Text(readable ? (item.capacity ?? (item.value == nil ? "未取得" : " ")) : "待刷新")
                .font(.caption2).foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.7)
                .frame(maxWidth:.infinity).frame(height:28,alignment:.top)
        }.frame(maxWidth:.infinity,alignment:.top).accessibilityElement(children:.combine)
    }
    private func rate(_ value:Double?,direction:String) -> String {
        if readable,let v=NexusOperationsPresentation.validRate(value) {return direction + " " + nexusBytes(v) + "/s"}
        return direction + " 未取得速率"
    }
}

/// Host-assigned tasks only; the codex-host mapping is not assumed to be Mac.
/// A fresh task list is a bounded view, never evidence of available execution slots.
struct NexusDeviceWorkload: View {
    @ObservedObject var model:AppModel
    let deviceId:String
    var body:some View {
        let snapshot=model.tasksV2
        let fresh=model.tasksV2Error == nil && NexusOperationsPresentation.recent(snapshot?.fetched_at)
        let rows=(snapshot?.tasks ?? []).filter{ $0.device == deviceId && NexusOperationsPresentation.taskStatus($0.status) != nil }
        let partial = !(snapshot?.errors ?? [:]).isEmpty
        VStack(alignment:.leading,spacing:10) {
            if !fresh {
                Label("任务状态待核实",systemImage:"clock").foregroundStyle(Color.nexusTextSecondary)
            } else {
                HStack {
                    Text(rows.isEmpty ? "本机未报告活动任务" : "本机报告 \(rows.count) 项活动任务").font(.headline)
                    Spacer(minLength:4)
                    if partial {Text("部分来源未覆盖").font(.caption2).foregroundStyle(Color.nexusWarning)}
                }
                ForEach(Array(rows.prefix(5).enumerated()),id:\.offset) { _,task in
                    if let agent=task.agent,!agent.isEmpty {
                        NavigationLink {
                            TaskDetailV2View(model:model,agent:agent,taskId:task.id)
                        } label: {
                            VStack(alignment:.leading,spacing:3) {
                                Text(model.chatPrivacyTargetPermits(NexusTarget(type:"task",id:task.id,agent:agent)) ? (task.title ?? "未命名任务") : "受保护任务").lineLimit(2)
                                Text(model.agentName(agent) + " · " + (NexusOperationsPresentation.taskStatus(task.status) ?? "状态未知"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if rows.count > 5 { Text("还有 \(rows.count-5) 项，见任务中心").font(.caption2).foregroundStyle(.secondary) }
            }
            Text("可用执行槽未获主机报告，无法判断能否再接任务。")
                .font(.caption2).foregroundStyle(.secondary)
        }.padding(.vertical,4)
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
