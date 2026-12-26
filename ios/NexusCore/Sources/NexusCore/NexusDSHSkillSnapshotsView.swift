import SwiftUI
import Foundation

struct NexusDSHSkillSnapshotsView:View {
    @ObservedObject var model:AppModel
    let imported:(NexusLocalSkill)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var node="server"
    @State private var query=""
    @State private var listing:Snapshot?
    @State private var pending:SkillText?
    @State private var busy=false
    @State private var generation=UUID()
    @State private var error:String?
    private struct Entry:Identifiable,Decodable {let name:String,sha256:String;var id:String{name}}
    private struct Snapshot:Decodable {let node:String,state:String,source:String,exported_at:Int?,stale:Bool?,skills:[Entry]}
    private struct SkillText:Decodable {let node:String,exported_at:Int,name:String,sha256:String,text:String}
    private func title(_ node:String)->String {node=="mac" ? "DSH Mac":"DSH Server"}
    private var context:String {model.serverURL+"|"+node+"|"+String(model.authenticated)}
    var body:some View{
        NavigationStack {
            List {
                Section {
                    Picker("来源节点",selection:$node){Text("Server").tag("server");Text("Mac").tag("mac")}.pickerStyle(.segmented)
                    Text("这里只读取该节点已审核、已同步的技能快照，不探测机器，也不代表节点当前在线。导入仅保存本机文本，不执行。").font(.caption)
                }
                if busy {ProgressView("正在读取已选快照")}
                if let error {Text(error).foregroundStyle(.red)}
                if let listing,listing.node==node {
                    Section(title(node)+" · 技能目录") {
                        if listing.state=="snapshot",let time=listing.exported_at {
                            Text("导出时间："+Date(timeIntervalSince1970:Double(time)).formatted()).font(.caption)
                            if listing.stale==true {Text("快照已超过七天，可能与节点现状不同。").font(.caption).foregroundStyle(.orange)}
                            if listing.skills.isEmpty {Text("已同步目录为空。")}
                            ForEach(listing.skills.filter{query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)}) { row in
                                Button {Task{await open(row)}} label:{Label(row.name,systemImage:"doc.text.magnifyingglass")}.disabled(busy)
                            }
                        } else {Text(listing.state=="unconfigured" ? "此节点尚未同步技能清单；未知，不代表没有技能。" : "清单校验未通过；不会导入或展示旧数据。")}
                    }
                }
                if let pending,pending.node==node {
                    Section("预览 · "+pending.name) {
                        Text("来源："+title(node)+" 已审核快照").font(.caption)
                        Text("内容摘要："+String(pending.sha256.prefix(12))).font(.caption)
                        Text(pending.text).font(.caption).textSelection(.enabled)
                        Button("继续审核这份文本") {
                            guard model.authenticated,let listing,listing.node==pending.node,
                                  listing.skills.contains(where:{$0.name==pending.name && $0.sha256==pending.sha256}) else{return}
                            imported(NexusSkillStore.candidate(pending.text,fallback:pending.name,source:title(node)+" 已同步 · "+pending.name+" · "+String(NexusDocumentStore.namespace(model.serverURL).prefix(16)),version:pending.sha256))
                        }
                    }
                }
            }.navigationTitle("DSH 已同步技能").searchable(text:$query,prompt:"按技能名搜索")
            .task(id:context){await reload()}.refreshable{await reload()}
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}}}
        }
    }
    @MainActor private func reload() async {
        let stamp=UUID(),origin=context,n=node;generation=stamp;listing=nil;pending=nil;error=nil;busy=false
        guard model.authenticated else {error="请先登录私有天枢服务器。";return}
        busy=true;defer{if generation==stamp {busy=false}}
        do {
            let data=try await model.client.decode(Snapshot.self,path:"api/nexus/dsh-skills/"+n)
            guard origin==context,generation==stamp else{return}
            guard data.node==n,data.source=="operator_reviewed_snapshot" else{throw URLError(.cannotParseResponse)}
            listing=data
        } catch{if origin==context,generation==stamp {self.error="未能读取所选节点的清单。"}}
    }
    @MainActor private func open(_ row:Entry) async {
        guard !busy,model.authenticated,listing?.node==node else{return}
        let stamp=UUID(),origin=context,n=node;generation=stamp;pending=nil;error=nil;busy=true
        defer{if generation==stamp {busy=false}}
        do{
            let path="api/nexus/dsh-skills/"+n+"/preview?name="+nexusQueryEncode(row.name)+"&sha256="+nexusQueryEncode(row.sha256)
            let result=try await model.client.decode(SkillText.self,path:path)
            guard generation==stamp,context==origin else{return}
            guard result.node==n,result.name==row.name,result.sha256==row.sha256,
                  result.exported_at==listing?.exported_at else{throw URLError(.cannotParseResponse)}
            pending=result
        } catch{if generation==stamp,context==origin {self.error="未能读取同一版本，可能已更新。请下拉刷新后重新选择。"}}
    }
}
