import SwiftUI
import Foundation

private struct RegistryEntry:Decodable,Identifiable {
    let id:String, kind:String, name:String, description:String, source:String, status:String
    let method:String, inputs:String, output:String, permission:String
    let observed_at:Int?, same_name_count:Int
    var glyph:String {
        switch kind {case "service":return "network";case "model":return "cpu";case "project":return "folder";default:return "doc.text"}
    }
}
private struct RegistryReceipt:Decodable {
    let schema:String,category:String,state:String,note:String,read_at:Int
    let items:[RegistryEntry],warnings:[String],truncated:Bool
}
struct NexusCapabilityRegistryView:View{
    @ObservedObject var model:AppModel
    @State private var category="services"
    @State private var text=""
    @State private var value:RegistryReceipt?
    @State private var loading=false
    @State private var error:String?
    @State private var readKey=""
    @State private var request=UUID()
    private let choices=[("services","自建接口"),("models","模型"),("projects","工程"),("dsh_server","DSH 服务器技能"),("dsh_mac","DSH Mac 技能")]
    private var session:String{SharedScope.fence(model,nonce:"registry")}
    private var key:String{session+"|"+category}
    var body:some View{
        List{
            Section{
                Picker("查看类别",selection:$category){ForEach(choices,id:\.0){pair in Text(pair.1).tag(pair.0)}}
                Text("这里只读你选的这一类，不发模型请求、不扫描设备，也不会把能力自动授给聊天。").font(.caption).foregroundStyle(.secondary)
            }
            if loading {ProgressView("读取本类目录")}
            if let error{Text(error).foregroundStyle(.red);Button("重试"){Task{await reload()}}}
            if readKey==key,let v=value{
                Section("本次读取"){
                    Text(Date(timeIntervalSince1970:TimeInterval(v.read_at)).formatted())
                    Text(v.note).font(.caption).foregroundStyle(.secondary)
                    if v.state=="unconfigured"{Text("本节点没有经审核的快照，实际能力未知。")}
                    if v.state=="invalid_snapshot"{Text("本节点的快照无法核验，未加载。").foregroundStyle(.orange)}
                    if v.truncated{Text("条目较多，达到本次目录上限。").foregroundStyle(.orange)}
                    ForEach(Array(v.warnings.enumerated()),id:\.offset){ x in Text(x.element).font(.caption).foregroundStyle(.orange) }
                }
                let visible=v.items.filter{ text.isEmpty || ($0.name+" "+$0.source+" "+$0.status).localizedCaseInsensitiveContains(text) }
                Section("目录条目 · "+String(visible.count)){
                    if visible.isEmpty && (v.state=="read" || v.state=="snapshot"){Text(text.isEmpty ? "当前可见范围没有条目":"没有匹配的条目").foregroundStyle(.secondary)}
                    ForEach(visible){item in
                        DisclosureGroup{
                            VStack(alignment:.leading,spacing:6){
                                Text(item.description);Text("来源："+item.source);Text("调用方式："+item.method)
                                Text("输入："+item.inputs);Text("输出："+item.output);Text("权限："+item.permission)
                                if let at=item.observed_at{Text("来源记录时间："+Date(timeIntervalSince1970:TimeInterval(at)).formatted())}
                                if item.same_name_count>1{Text("此页另有同名条目，按来源区分，不代表两者可以互换。").foregroundStyle(.orange)}
                            }.font(.caption).frame(maxWidth:.infinity,alignment:.leading)
                        } label:{Label{VStack(alignment:.leading){Text(item.name);Text(item.status).font(.caption).foregroundStyle(.secondary)}}icon:{Image(systemName:item.glyph)}}
                    }
                }
            }
        }.navigationTitle("能力注册表").searchable(text:$text,prompt:"按名称、来源或状态筛选")
        .task(id:key){text="";await reload()}.refreshable{await reload()}
    }
    @MainActor private func reload() async{
        let token=UUID(),source=key,kind=category;request=token;readKey="";value=nil;error=nil
        guard !session.isEmpty else{loading=false;return}
        loading=true;defer{if token==request{loading=false}}
        do{
            let received=try await model.client.decode(RegistryReceipt.self,path:"api/nexus/capability-registry?kind="+kind)
            guard !Task.isCancelled,request==token,source==key else{return}
            guard received.schema=="nexus.registry/1",received.category==kind else{error="目录协议或来源不匹配，未展示。";return}
            readKey=source;value=received
        }catch{
            if !Task.isCancelled,request==token,source==key{self.error="此服务未提供可核实的目录，或当前无法连接；不代表没有能力。"}
        }
    }
}
