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
    @State private var error = ""
    @State private var unlock = false
    @State private var busy = false
    var body: some View {
        NavigationStack {
            Form {
                Section(change.title) {
                    if change.action == "create" || change.action == "edit" {
                        if change.action == "edit" { Text("留空的字段保持原值").foregroundStyle(.secondary) }
                        TextField("任务名称",text:$name)
                        TextField("时间，例如 0 9 * * 1",text:$schedule)
                        TextField("交给 Dot 的指令",text:$prompt,axis:.vertical).lineLimit(3...10)
                        Menu("常用时间 · 服务器时区") {
                            Button("每天早上 9 点") { schedule = "0 9 * * *" }
                            Button("每周一早上 9 点") { schedule = "0 9 * * 1" }
                            Button("每周五下午 6 点") { schedule = "0 18 * * 5" }
                        }
                    } else { Text("确认"+change.verb+"此任务？") }
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                Button("确认"+change.verb,role:change.action == "delete" ? .destructive : nil) { apply() }
                    .disabled(busy || (change.action == "create" && (name.isEmpty || prompt.isEmpty || schedule.isEmpty)))
            }.navigationTitle(change.verb+"定时任务")
            .toolbar { Button("取消") { dismiss() }.disabled(busy) }
            .sheet(isPresented:$unlock) { UnlockSheet(model:model) { apply() } }
        }
    }
    func apply() {
        guard !busy else { return }
        if model.elevatedRemaining <= 0 { unlock = true; return }
        busy = true
        Task {
            let result = await model.performAction(path:"api/nexus/schedules",payload:["action":change.action,"id":change.job,"name":name,"schedule":schedule,"prompt":prompt])
            busy = false
            if result.ok { await model.refreshTasksV2(); dismiss() }
            else if result.needsUnlock { unlock = true }
            else { error = result.message ?? "没有收到确认" }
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
                Button(item) { model.dotDraft += "请使用「"+item+"」，"; model.showFeatureHub = false; model.selectedTab = .dot; dismiss() }
            }
        }
    }
}
