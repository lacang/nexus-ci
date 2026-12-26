import SwiftUI
struct ScheduleChange: Identifiable {
    let id = UUID()
    var action:String
    var job:String
    var title:String
    var verb:String { ["edit":"编辑","create":"新增","resume":"恢复","pause":"暂停","run":"立即执行","delete":"删除"][action] ?? action }
}
struct ScheduleAction: View {
    @ObservedObject var model: AppModel
    let change: ScheduleChange
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var schedule = ""
    @State private var prompt = ""
    @State private var useTimezone = false
    @State private var timezone = "Asia/Shanghai"
    @State private var confirmed = false
    @State private var receiptText: String?
    private struct ScheduleReceipt: Decodable {
        let timezone: String
        let upstream_timezone: String
        let upstream_schedule: String
    }
    private struct ScheduleReply: Decodable {
        let ok: Bool
        let message: String?
        let schedule_receipt: ScheduleReceipt?
    }
    private var scheduling: Bool { change.action == "create" || change.action == "edit" }
    private var zoneValid: Bool { !useTimezone || (TimeZone(identifier: timezone) != nil && !schedule.trimmingCharacters(in: .whitespaces).isEmpty) }
    @State private var error = ""
    @State private var unlock = false
    @State private var busy = false
    var body: some View {
        NavigationStack {
            Form {
                Section(change.title) {
                    if scheduling {
                        if change.action == "edit" { Text("留空的字段保持原值").foregroundStyle(.secondary) }
                        TextField("任务名称",text:$name)
                        TextField("时间，例如 0 9 * * 1",text:$schedule)
                        TextField("交给 Dot 的指令",text:$prompt,axis:.vertical).lineLimit(3...10)
                        Toggle("指定 IANA 时区", isOn: $useTimezone)
                        if useTimezone {
                            TextField("时区，如 Asia/Shanghai", text: $timezone).autocorrectionDisabled()
                            Menu("常用时区") {
                                ForEach(["Asia/Shanghai", "UTC", "Asia/Tokyo", "America/New_York", "Europe/London"], id: \.self) { zone in
                                    Button(zone) { timezone = zone }
                                }
                            }
                            Text("指定时区时必须填写完整 cron。服务器尚未确认调度时区或规则不能无损转换时，会拒绝操作。").font(.footnote).foregroundStyle(.secondary)
                        } else { Text("不指定时区：沿用服务器现有调度规则，实际时区未由本页确认。").font(.footnote).foregroundStyle(.secondary) }
                        Menu(useTimezone ? "常用时间 · 所选时区" : "常用时间 · 服务器默认") {
                            Button("每天早上 9 点") { schedule = "0 9 * * *" }
                            Button("每周一早上 9 点") { schedule = "0 9 * * 1" }
                            Button("每周五下午 6 点") { schedule = "0 18 * * 5" }
                        }
                    } else { Text("确认"+change.verb+"此任务？") }
                }.disabled(busy || confirmed)
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if let receiptText { Text(receiptText).foregroundStyle(.secondary).textSelection(.enabled) }
                if confirmed { Button("完成") { dismiss() } }
                else { Button("确认"+change.verb,role:change.action == "delete" ? .destructive : nil) { apply() }
                    .disabled(busy || !zoneValid || (change.action == "create" && (name.isEmpty || prompt.isEmpty || schedule.isEmpty))) }
            }.navigationTitle(change.verb+"定时任务")
            .toolbar { Button("取消") { dismiss() }.disabled(busy) }
            .sheet(isPresented:$unlock) { UnlockSheet(model:model) { apply() } }
        }
    }
    func apply() {
        guard !busy, !confirmed, zoneValid, model.authenticated, !model.locked else { return }
        if model.elevatedRemaining <= 0 { unlock = true; return }
        busy = true; error = ""
        Task {
            defer { busy = false }
            var payload: [String: Any] = ["action":change.action, "id":change.job, "name":name,
                                          "schedule":schedule, "prompt":prompt]
            if scheduling && useTimezone { payload["timezone"] = timezone }
            do {
                let result = try await model.client.decode(ScheduleReply.self, path: "api/nexus/schedules",
                                                            method: "POST", body: model.jsonBody(payload))
                guard result.ok else { error = result.message ?? "没有收到确认"; return }
                confirmed = true // do not repeat a successful mutation
                await model.refreshTasksV2()
                await model.refreshNotifications()
                await model.refreshOpsCenter()
                if scheduling && useTimezone {
                    if let receipt = result.schedule_receipt {
                        receiptText = "Hermes 已接收：\(receipt.timezone) → \(receipt.upstream_timezone)\n实际调度：\(receipt.upstream_schedule)"
                    } else {
                        receiptText = "Hermes 返回成功，但未收到时区回执。请查看任务状态，避免重复操作。"
                    }
                } else { dismiss() }
            } catch let api as APIError {
                if api.statusCode == 401 { model.handleUnauthorized() }
                if api.isElevationRequired { unlock = true }
                else { self.error = api.errorDescription ?? "操作失败，请核实任务状态。" }
            } catch {
                self.error = "执行未确认，请先查看任务状态，避免重复操作。"
            }
        }
    }
}
struct ToolDirectory: View {
    @ObservedObject var model:AppModel
    @Environment(\.dismiss) var dismiss
    @State private var query = ""
    @State private var result:Reply?
    @State private var error = ""
    struct Reply:Decodable { var tools:[String]; var skills:[String]; var errors:[String] }
    var body:some View {
        List {
            if !error.isEmpty { Text(error).foregroundStyle(.secondary) }
            if let result {
                rows("已启用工具",result.tools)
                rows("已安装技能",result.skills)
                if !result.errors.isEmpty { Text(result.errors.joined(separator:"\n")).foregroundStyle(.secondary) }
                Text("点选后添加到 Dot 草稿，实际调用以对话中的工具记录为准。").font(.footnote)
            }
        }.navigationTitle("Hermes 工具与技能").searchable(text:$query)
            .task { do { result = try await model.client.decode(Reply.self,path:"api/nexus/tools") } catch { self.error = error.localizedDescription } }
    }
    func rows(_ label:String,_ items:[String]) -> some View {
        Section(label) {
            ForEach(items.filter{query.isEmpty || $0.localizedCaseInsensitiveContains(query)},id:\.self) { item in
                Button(item) { guard model.chatPrivacyPermits("hermes", model.dotSessionId) else { return }; model.dotDraft += "请使用「"+item+"」，"; model.showFeatureHub = false; model.selectedTab = .dot; dismiss() }.disabled(!model.chatPrivacyPermits("hermes", model.dotSessionId))
            }
        }
    }
}
