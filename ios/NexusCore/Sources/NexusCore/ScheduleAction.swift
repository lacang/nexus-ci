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
    @State private var useTimezone = true
    @State private var timezone = TimeZone.current.identifier
    @State private var changeTiming = false
    @State private var customSchedule = false
    @State private var weekly = false
    @State private var weekday = 1
    @State private var hour = 9
    @State private var minute = 0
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
    private var changesSchedule:Bool {change.action == "create" || (change.action == "edit" && changeTiming)}
    private var selectedSchedule:String {
        guard changesSchedule else{return ""}
        if customSchedule{return schedule.trimmingCharacters(in:.whitespacesAndNewlines)}
        return "\(minute) \(hour) * * "+(weekly ? String(weekday):"*")
    }
    private var zoneValid:Bool {!changesSchedule || (!selectedSchedule.isEmpty && (!useTimezone || TimeZone(identifier:timezone) != nil))}
    private var createValid:Bool {change.action != "create" || (!name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && !prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)}
    private var hasEditChanges:Bool {change.action != "edit" || changesSchedule || !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
    private let weekdays=["星期日","星期一","星期二","星期三","星期四","星期五","星期六"]
    private var timeBinding:Binding<Date> {
        Binding(get:{
            Calendar.current.date(bySettingHour:hour,minute:minute,second:0,of:Date()) ?? Date()
        },set:{day in
            let components=Calendar.current.dateComponents([.hour,.minute],from:day)
            hour=components.hour ?? 9;minute=components.minute ?? 0
        })
    }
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
                        TextField("让 Dot 做什么",text:$prompt,axis:.vertical).lineLimit(3...10)
                        if change.action == "edit" { Toggle("修改执行时间",isOn:$changeTiming) }
                        if changesSchedule {
                            if !customSchedule {
                                Picker("重复",selection:$weekly){Text("每天").tag(false);Text("每周").tag(true)}
                                if weekly {
                                    Picker("星期",selection:$weekday){
                                        ForEach(0..<weekdays.count,id:\.self){index in Text(weekdays[index]).tag(index)}
                                    }
                                }
                                DatePicker("时间",selection:timeBinding,displayedComponents:.hourAndMinute)
                                    .environment(\.locale,Locale(identifier:"zh_CN"))
                            }
                            DisclosureGroup("高级时间设置"){
                                Toggle("使用自定义 Cron",isOn:$customSchedule)
                                if customSchedule {
                                    TextField("如 0 9 * * 1",text:$schedule).autocorrectionDisabled()
                                }
                                Toggle("指定执行时区",isOn:$useTimezone)
                                if useTimezone {
                                    TextField("时区，如 Asia/Shanghai",text:$timezone).autocorrectionDisabled()
                                    Menu("常用时区"){
                                        ForEach(["Asia/Shanghai","UTC","Asia/Tokyo","America/New_York","Europe/London"],id:\.self){zone in
                                            Button(zone){timezone=zone}
                                        }
                                    }
                                } else {
                                    Text("使用服务器调度时区，可能与你的本机时间不同。").font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            if useTimezone {
                                Text("按 \(timezone == TimeZone.current.identifier ? "本机时区":timezone) 执行。服务器无法确认时区或转换时将拒绝保存。").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } else { Text("确认"+change.verb+"此任务？") }
                }.disabled(busy || confirmed)
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if let receiptText { Text(receiptText).foregroundStyle(.secondary).textSelection(.enabled) }
                if confirmed { Button("完成") { dismiss() } }
                else { Button("确认"+change.verb,role:change.action == "delete" ? .destructive : nil) { apply() }
                    .disabled(busy || !zoneValid || !createValid || !hasEditChanges) }
            }.navigationTitle(change.verb+"定时任务")
            .scrollDismissesKeyboard(.interactively)
            .toolbar { Button("取消") { dismiss() }.disabled(busy) }
            .sheet(isPresented:$unlock) { UnlockSheet(model:model) { apply() } }
        }
    }
    func apply() {
        guard !busy, !confirmed, zoneValid, createValid, hasEditChanges, model.authenticated, !model.locked else { return }
        if model.elevatedRemaining <= 0 { unlock = true; return }
        busy = true; error = ""
        Task {
            defer { busy = false }
            var payload: [String: Any] = ["action":change.action, "id":change.job, "name":name,
                                          "schedule":selectedSchedule, "prompt":prompt]
            if changesSchedule && useTimezone { payload["timezone"] = timezone }
            do {
                let result = try await model.client.decode(ScheduleReply.self, path: "api/nexus/schedules",
                                                            method: "POST", body: model.jsonBody(payload))
                guard result.ok else { error = result.message ?? "没有收到确认"; return }
                confirmed = true // do not repeat a successful mutation
                await model.refreshTasksV2()
                await model.refreshNotifications()
                await model.refreshOpsCenter()
                if changesSchedule && useTimezone {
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
            .scrollDismissesKeyboard(.interactively)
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
