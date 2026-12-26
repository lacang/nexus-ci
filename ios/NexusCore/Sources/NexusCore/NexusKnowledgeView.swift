import Foundation
import SwiftUI
struct NexusKnowledgeStatus:Decodable {
    struct Source:Decodable,Identifiable {
        let label:String
        let state:String?
        let documents:Int?
        let last_sync:Int?
        var id:String {label}
    }
    let status:String
    let engine:String?
    let documents:Int?
    let chunks:Int?
    let state:String?
    let observed_at:Int?
    let last_sync:Int?
    let model:String?
    let sources:[Source]?
    let scope:String
}
struct NexusKnowledgeView:View {
    @ObservedObject var model:AppModel
    @State private var data:NexusKnowledgeStatus?
    @State private var failure:String?
    @State private var busy=false
    var body:some View {
        List {
            Section("实际 Basic Memory 状态") {
                if busy {ProgressView("读取已配置的实际状态")}
                if let failure {Text(failure).foregroundStyle(.red)}
                if let data {
                    Text(data.status=="available" ? "服务器状态接口已返回":"状态未接通").font(.headline)
                    Text(data.scope).font(.caption).foregroundStyle(.secondary)
                    if data.status=="available" {
                        KeyValueRow("索引文档",data.documents.map(String.init) ?? "未知",missingIfEmpty:false)
                        KeyValueRow("索引分块",data.chunks.map(String.init) ?? "未知",missingIfEmpty:false)
                        KeyValueRow("索引状态",data.state ?? "未知",missingIfEmpty:false)
                        KeyValueRow("模型",data.model ?? "未知",missingIfEmpty:false)
                        KeyValueRow("源端观察时间",date(data.observed_at),missingIfEmpty:false)
                        KeyValueRow("最近同步",date(data.last_sync),missingIfEmpty:false)
                    }
                }
                Button("重新读取状态"){Task{await refresh()}}.disabled(busy)
            }
            if let sources=data?.sources {
                Section("已授权的状态数据源"){
                    if sources.isEmpty {Text("未返回数据源，具体来源未知。").foregroundStyle(.secondary)}
                    ForEach(sources) {s in
                        KeyValueRow(s.label,s.state ?? "未知",missingIfEmpty:false)
                        KeyValueRow("文档",s.documents.map(String.init) ?? "未知",missingIfEmpty:false)
                        KeyValueRow("最近同步",date(s.last_sync),missingIfEmpty:false)
                    }
                }
            }
        }.navigationTitle("知识库状态").task{await refresh()}.refreshable{await refresh()}
    }
    private func date(_ value:Int?)->String {
        guard let value,value>0 else{return "未知"}
        return Date(timeIntervalSince1970:Double(value)).formatted()
    }
    @MainActor private func refresh() async {
        busy=true;failure=nil;defer{busy=false}
        do{data=try await model.client.decode(NexusKnowledgeStatus.self,path:"api/nexus/knowledge-status")}
        catch{data=nil;failure="未取得真实知识库状态："+error.localizedDescription}
    }
}
