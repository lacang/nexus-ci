import Foundation
import SwiftUI

struct NexusSearchView:View {
    @ObservedObject var model:AppModel
    @State private var query=""
    @State private var adapter:Status?
    @State private var results:[ResultRow]=[]
    @State private var source=""
    @State private var busy=false
    @State private var error:String?
    @State private var approval=false
    @State private var approvedQuery=""
    @State private var approvedID=""
    @State private var saveResult:NexusSavedDocument?
    @State private var saveServer=""
    struct Status:Decodable{let configured:Bool;let adapter_id:String?;let destination:String?;let scope:String}
    struct ResultRow:Decodable{let title:String;let snippet:String;let url:String}
    struct Response:Decodable{let results:[ResultRow];let source:String}
    var body:some View {
        List{
            searchSection
            resultsSection
        }.nexusGroupedList()
            .nexusNavigationSurface()
            .navigationTitle("联网搜索")
            .task{await refresh()}
            .confirmationDialog("确认发送此搜索词？",isPresented:$approval,titleVisibility:.visible){
                Button("同意仅发送搜索词"){Task{await execute()}}
                Button("取消",role:.cancel){}
            }message:{Text("接收方："+(adapter?.destination ?? "未知")+"\n仅发送："+approvedQuery+"\n不会提交个人记忆、对话历史或项目。")}
            .sheet(item:$saveResult){doc in NexusDocumentEditor(draft:doc,model:model,onSave:{value in
                guard saveServer==model.serverURL else{return false}
                do{try NexusDocumentStore.add(value,server:saveServer);return true}catch{self.error="保存失败："+error.localizedDescription;return false}
            })}
    }
    private var searchSection:some View {
        Section{
            Text(adapter?.scope ?? "正在核对搜索服务").font(.caption).foregroundStyle(.secondary)
            if let destination=adapter?.destination {Text("接收方 "+destination).font(.caption)}
            NexusGlassSearchField(text:$query,prompt:"输入本次搜索词",clearLabel:"清空搜索词",disablesAutocorrection:false)
                .disabled(busy || approval)
            Button("确认搜索"){approvedQuery=query;approvedID=adapter?.adapter_id ?? "";approval=true}
              .disabled(adapter?.configured != true || busy || query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || query.count>300)
            if busy{ProgressView("等待真实搜索结果")}
            if let error{Text(error).foregroundStyle(.red)}
            Button("刷新实际连接状态"){Task{await refresh()}}.disabled(busy)
        }
    }
    private var resultsSection:some View {
        Section("实际来源"){
            if !source.isEmpty{Text(source).font(.caption).foregroundStyle(.secondary)}
            ForEach(Array(results.enumerated()),id:\.offset){_,row in
                VStack(alignment:.leading,spacing:6){
                    Text(row.title).font(.headline)
                    Text(row.snippet).font(.caption)
                    if let url=URL(string:row.url),url.scheme=="https"{Link(row.url,destination:url).font(.caption).lineLimit(2)}
                    Button("审核保存搜索结果"){
                        saveServer=model.serverURL
                        saveResult=NexusSavedDocument(title:String(row.title.prefix(160)),text:row.snippet+"\n来源："+row.url,source:"联网搜索引用")
                    }.font(.caption)
                }
            }
        }
    }
    @MainActor private func refresh() async {
        do{adapter=try await model.client.decode(Status.self,path:"api/nexus/search-status")}
        catch{adapter=nil;self.error="无法核实已配置搜索服务"}
    }
    @MainActor private func execute() async {
        busy=true;results=[];source="";error=nil;defer{busy=false}
        do{
            let reply:Response=try await model.decode(Response.self,path:"api/nexus/search",method:"POST",
                payload:["confirmed":true,"query":approvedQuery,"adapter_id":approvedID])
            results=reply.results;source=reply.source
            if results.isEmpty{source+=" · 无可引用结果"}
        }catch{self.error="未取得真实搜索结果："+error.localizedDescription}
    }
}
