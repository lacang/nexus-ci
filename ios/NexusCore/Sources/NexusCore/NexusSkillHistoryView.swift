import SwiftUI

struct NexusSkillHistoryView:View {
    let skill:NexusLocalSkill
    let restore:(NexusSkillRevision)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var pending:NexusSkillRevision?
    var body:some View {
        NavigationStack {
            List {
                Section {
                    Text("版本仅保存在本机。更新时保留最近最多 8 版，受历史文本容量限制；停用状态不会因恢复而改变。").font(.footnote)
                }
                Section("当前版本") { Text(skill.version ?? "未声明版本"); Text(skill.name) }
                Section("旧版本") {
                    if (skill.revisions ?? []).isEmpty {Text("暂无旧版本；下次保存内容改动时会留下记录。").foregroundStyle(.secondary)}
                    ForEach(skill.revisions ?? []) { revision in
                        DisclosureGroup {
                            Text("来源："+(revision.source ?? "未记录")).font(.caption)
                            Text("名称："+revision.name)
                            if revision.description != skill.description {Text("旧简介："+(revision.description ?? "无"))}
                            Text("旧文本").font(.headline)
                            Text(revision.instruction).font(.caption).textSelection(.enabled)
                            if revision.instruction != skill.instruction {
                                DisclosureGroup("对照当前文本") {Text(skill.instruction).font(.caption).textSelection(.enabled)}
                            }
                            Button("恢复此版本") {pending=revision}.disabled(revision.matches(skill))
                        } label: { VStack(alignment:.leading) {Text(revision.version ?? "未声明版本");Text(revision.date,style:.date).font(.caption);Text(revision.date,style:.time).font(.caption)} }
                    }
                }
            }
            .navigationTitle("技能版本历史")
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("关闭"){dismiss()} } }
            .confirmationDialog("恢复这份本机技能文本？",isPresented:Binding(get:{pending != nil},set:{if !$0 {pending=nil}}),presenting:pending) { r in
                Button("确认恢复"){restore(r)}
                Button("取消",role:.cancel){}
            } message:{ _ in Text("当前文本也会记入历史；不执行技能，不变更任何工具授权。") }
        }
    }
}
