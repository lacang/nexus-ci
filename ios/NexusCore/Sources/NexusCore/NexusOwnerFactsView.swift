import SwiftUI
import Foundation

struct NexusOwnerFactsView:View {
    @ObservedObject var model:AppModel
    @Environment(\.scenePhase) private var scene
    @State private var facts:[NexusOwnerFact]=[]
    @State private var serverFacts:[SharedItem]=[]
    @State private var serverError:String?
    @State private var edit:Request?
    @State private var removing:NexusOwnerFact?
    @State private var error:String?
    struct Request:Identifiable {let id=UUID();let original:NexusOwnerFact?;let origin:String}
    private var origin:String {SharedScope.fence(model,nonce:"owner-memory")}
    private var factList:some View {
        List {
            Section("记忆范围") {
                Text("服务器记忆与本机记忆均可在会话中按需选用。")
                Text("服务器 Hermes 的原始记忆不在这里修改；已发给模型的内容也不能从对方收回。").font(.caption).foregroundStyle(.secondary)
                Button("新增记忆"){edit=Request(original:nil,origin:origin)}.disabled(origin.isEmpty)
            }
            Section("Hermes 服务器记忆") {
                if let serverError {Text(serverError).font(.caption).foregroundStyle(.secondary)}
                ForEach(serverFacts){fact in
                    DisclosureGroup(fact.label) {
                        Text(fact.preview).textSelection(.enabled)
                        if let source=fact.source{Text(source).font(.caption).foregroundStyle(.secondary)}
                    }
                }
                if serverFacts.isEmpty && serverError==nil {Text("暂无可读取条目").foregroundStyle(.secondary)}
                Button("重新同步"){Task{await reloadServer()}}
            }
            Section("本机未过期记忆") {
                if let error {Text(error).foregroundStyle(.red)}
                if facts.isEmpty && error==nil {Text("暂无手动保存的记忆").foregroundStyle(.secondary)}
                ForEach(facts){fact in
                    DisclosureGroup {
                        Text(fact.text).textSelection(.enabled)
                        Button("编辑文字或有效期"){edit=Request(original:fact,origin:origin)}
                        Button(fact.active ? "撤回可引用状态":"恢复为可选（不自动分享）"){toggle(fact)}
                        Button("删除本机记忆",role:.destructive){removing=fact}
                    } label:{
                        VStack(alignment:.leading) {
                            Text(fact.title)
                        Text(summary(fact))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }.navigationTitle("我的共享记忆")
        .task(id:origin){edit=nil;removing=nil;reload();await reloadServer()}
        .task(id:facts.compactMap(\.expiresAt).min()){
            guard let expiry=facts.compactMap(\.expiresAt).min() else{return}
            while expiry>Date() {
                let wait=max(0.01,min(60,expiry.timeIntervalSinceNow))
                do{try await Task.sleep(nanoseconds:UInt64(wait*1_000_000_000))}catch{return}
            }
            guard !Task.isCancelled else{return}
            if let selected=edit?.original,let deadline=selected.expiresAt,deadline<=Date(){edit=nil}
            reload()
        }
        .onChange(of:scene){next in
            if next == .active {reload()} else {facts=[];serverFacts=[];edit=nil;removing=nil;error=nil}
        }
    }
    private func summary(_ fact:NexusOwnerFact)->String {
        let until = fact.expiresAt.map { "至 " + $0.formatted() } ?? "长期"
        let state = fact.active ? "逐轮可选" : "已撤回"
        return until + " · " + state
    }
    var body:some View {
        factList
        .sheet(item:$edit){req in
            NexusOwnerFactEditor(original:req.original){value in
                guard !origin.isEmpty,req.origin==origin,scene == .active else{return false}
                do {try NexusOwnerFactStore.save(value,original:req.original,server:model.serverURL);reload();return true}
                catch {self.error="记忆未保存；可能已过期或被其他页面改动。";return false}
            }
        }
        .confirmationDialog("删除这条本机记忆？",isPresented:Binding(get:{removing != nil},set:{if !$0 {removing=nil}}),presenting:removing){ fact in
            Button("确认删除",role:.destructive){
                guard !origin.isEmpty,scene == .active else{return}
                do{try NexusOwnerFactStore.remove(fact,server:model.serverURL);reload()}catch{self.error="删除未完成，请重新读取。"}
            }
            Button("取消",role:.cancel){}
        } message:{ _ in Text("本机旧的逐轮授权也将失效，不删除已发送的对话。") }
    }
    @MainActor private func reloadServer() async {
        let fence=origin;serverFacts=[];serverError=nil
        guard !fence.isEmpty else{return}
        do {
            let result=try await model.client.decode(SharedCatalog.self,path:"api/nexus/shared-capabilities?kinds=memory")
            guard origin==fence else{return}
            serverFacts=result.items.filter{$0.kind=="memory"}
            if result.source_observations?.contains(where:{["unknown","unavailable","unconfigured"].contains($0.state)})==true {serverError="部分来源暂未接通。"}
        }catch{if origin==fence{serverError="服务器记忆暂不可读取。"}}
    }
    private func toggle(_ old:NexusOwnerFact){
        guard !origin.isEmpty,scene == .active else{return}
        var next=old;next.active.toggle()
        do{try NexusOwnerFactStore.save(next,original:old,server:model.serverURL);reload()}catch{self.error="未修改；请刷新重试。"}
    }
    private func reload(){
        facts=[];error=nil
        guard !origin.isEmpty,scene == .active else{return}
        do{try NexusOwnerFactStore.purgeExpired(server:model.serverURL);facts=try NexusOwnerFactStore.live(server:model.serverURL)}
        catch{self.error="无法安全读取原记忆，没有覆盖文件。"}
    }
}
private struct NexusOwnerFactEditor:View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft:NexusOwnerFact
    @State private var ttl="keep"
    @State private var failed=false
    let save:(NexusOwnerFact)->Bool
    init(original:NexusOwnerFact?,save:@escaping(NexusOwnerFact)->Bool){
        _draft=State(initialValue:original ?? NexusOwnerFact(title:"",text:""));self.save=save
    }
    var body:some View {
        NavigationStack{
            Form{
                TextField("记忆标题",text:$draft.title)
                TextEditor(text:$draft.text).frame(minHeight:120)
                Picker("有效期",selection:$ttl) {
                    Text(draft.expiresAt.map{"保持至 "+$0.formatted()} ?? "长期保留").tag("keep")
                    if draft.expiresAt != nil {Text("改为长期").tag("long")}
                    Text("从保存起 1 小时").tag("hour")
                    Text("从保存起 1 天").tag("day")
                    Text("从保存起 7 天").tag("week")
                }
                Toggle("允许在逐轮授权中选择",isOn:$draft.active)
                Text("过期、编辑、撤回或删除后，尚未发送的旧选择立即失效。过期内容不再可读，并在下次整理或写入时清理。").font(.caption)
                if failed{Text("未保存，请核对范围或返回重新读取。").foregroundStyle(.red)}
                Button("保存到本机"){
                    var next=draft
                    if ttl=="long" {next.expiresAt=nil}
                    if let seconds=["hour":3600,"day":86400,"week":604800][ttl] {next.expiresAt=Date().addingTimeInterval(Double(seconds))}
                    if save(next){dismiss()}else{failed=true}
                }.disabled(draft.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || draft.title.count>120 || draft.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || draft.text.count>4000)
            }.navigationTitle("编辑本机记忆")
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}}
        }
    }
}
