import SwiftUI
import Foundation

struct NexusSkillMarketView:View {
    @ObservedObject var model:AppModel
    @State private var market:Market?
    @State private var query=""
    @State private var category="全部"
    @State private var failure:String?
    @State private var busy=false
    @State private var selected:Item?
    @State private var receipt:String?
    struct Item:Decodable,Identifiable {
        let id:String,title:String,repo:String,path:String,ref:String,description:String,description_original:String,translation_state:String,url:String
        let stars:Int?
        let category:String?
        let pushed_at:String?
        let installed:Bool
        let approved_install:Bool
    }
    struct Market:Decodable {let status:String;let items:[Item];let observed_at:Int?;let ranking:String?}
    struct Receipt:Decodable {let status:String;let name:String;let sha256:String;let runtime:String;let call_verified:Bool}
    private var origin:String{SharedScope.fence(model,nonce:"skill-market")}
    var body:some View{
        List{
            Section {
                if let stamp=market?.observed_at {Text("GitHub 数据 · "+Date(timeIntervalSince1970:Double(stamp)/1000).formatted()).font(.caption).foregroundStyle(.secondary)}
                if market?.status=="stale" {Label("显示上次榜单",systemImage:"clock").foregroundStyle(.orange)}
                if busy{ProgressView("读取技能")}
                if let failure {Text(failure).foregroundStyle(.red).font(.caption)}
                if let receipt {Text(receipt).font(.caption).foregroundStyle(.secondary)}
                Picker("分类",selection:$category){ForEach(["全部","办公","开发","效率","投资","其他"],id:\.self){Text($0).tag($0)}}.pickerStyle(.menu)
                Button("刷新热榜"){Task{await refresh()}}.disabled(busy)
            }
            if let market{
                Section("推荐 · GitHub 仓库星标"){
                    ForEach(market.items.filter{(category=="全部" || ($0.category ?? "其他")==category) && (query.isEmpty || ($0.title+" "+$0.description+" "+$0.repo).localizedCaseInsensitiveContains(query))}){item in
                        HStack(alignment:.top,spacing:12){
                            Image(systemName:item.installed ? "checkmark.seal.fill":"sparkles").font(.title2).foregroundStyle(item.installed ? Color.green:Color.accentColor)
                                .frame(width:40,height:40)
                            VStack(alignment:.leading,spacing:5){
                                Text(item.title).font(.headline)
                                Text(item.description).font(.caption).foregroundStyle(.secondary).lineLimit(4)
                                Text(item.repo+(item.stars.map{" · ★ "+String($0)} ?? "")).font(.caption2).foregroundStyle(.secondary)
                                if item.translation_state=="original"{Text("新版本译文待同步，显示原文").font(.caption2).foregroundStyle(.secondary)}
                                if let url=URL(string:item.url),url.host=="github.com"{Link("查看技能原文",destination:url).font(.caption)}
                            }
                            Spacer(minLength:0)
                            if item.installed{Image(systemName:"checkmark.circle.fill").foregroundStyle(.green)}
                            else if item.approved_install{
                                Button{selected=item}label:{Image(systemName:"plus.circle.fill").font(.title2)}.buttonStyle(.plain).disabled(busy)
                            }else{Image(systemName:"lock").foregroundStyle(.secondary).accessibilityLabel("待审核安装")}
                        }.padding(.vertical,6)
                    }
                    if market.items.isEmpty{Text("暂未获取真实榜单").foregroundStyle(.secondary)}
                }
            }
        }.navigationTitle("技能热榜").searchable(text:$query,prompt:"搜索技能")
        .task(id:origin){market=nil;await refresh()}.refreshable{await refresh()}
        .confirmationDialog("安装已审核技能？",isPresented:Binding(get:{selected != nil},set:{if !$0{selected=nil}}),presenting:selected){item in
            Button("安装"){selected=nil;Task{await install(item)}}
            Button("取消",role:.cancel){}
        }message:{item in Text("安装 \(item.title) 的固定审核版本。未经审核的外部脚本不会执行。")}
    }
    @MainActor private func refresh() async {
        let fence=origin
        guard !fence.isEmpty else{market=nil;return}
        busy=true;failure=nil;defer{if fence==origin{busy=false}}
        do{let value=try await model.client.decode(Market.self,path:"api/nexus/skills-market");if fence==origin {market=value}}
        catch{if fence==origin{failure="无法读取真实榜单："+error.localizedDescription}}
    }
    @MainActor private func install(_ item:Item) async {
        let fence=origin;guard !fence.isEmpty else{return}
        busy=true;defer{if origin==fence{busy=false}}
        do{
            let data=try JSONSerialization.data(withJSONObject:["id":item.id])
            let value=try await model.client.decode(Receipt.self,path:"api/nexus/skills-market/install",method:"POST",body:data)
            guard origin==fence else{return}
            receipt=value.call_verified ? "实际调用已验证":"已写入服务器技能目录，实际调用待验证"
            await refresh()
        }catch{if origin==fence{failure=error.localizedDescription}}
    }
}
