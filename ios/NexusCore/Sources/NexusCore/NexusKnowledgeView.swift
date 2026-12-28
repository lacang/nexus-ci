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
    @State private var index:Index?
    @State private var failure:String?
    @State private var query=""
    @State private var busy=false
    @State private var selection:Document?
    @State private var generation=UUID()
    @State private var openingID:String?
    @State private var openingTicket=UUID()
    private var origin:String {SharedScope.fence(model,nonce:"knowledge")}
    struct Row:Decodable,Identifiable {let id:String;let title:String;let sha256:String;let updated_at:Int}
    struct Index:Decodable {let items:[Row];let matched:Int;let scanned:Int;let bounded:Bool;let next_offset:Int?;let observed_at:Int}
    struct Document:Decodable,Identifiable {let id:String;let title:String;var text:String;let sha256:String;let updated_at:Int}
    var body:some View {
        List {
            Section {
                if index != nil {
                    Label("知识库已连接",systemImage:"checkmark.circle.fill").foregroundStyle(.green).font(.headline)
                    if let index {Text("\(index.matched) 份匹配资料").font(.subheadline)}
                } else if !busy {Label("知识库暂不可读取",systemImage:"exclamationmark.circle").foregroundStyle(.secondary)}
                if busy {ProgressView("同步中")}
                if let failure {Text(failure).foregroundStyle(.red).font(.caption)}
                Button("刷新"){Task{await refresh()}}.disabled(busy)
            }
            if let index {
                Section("资料") {
                    ForEach(index.items){row in
                        Button {Task{await open(row)}} label:{
                            HStack{Image(systemName:"doc.text").foregroundStyle(Color.nexusAccent);VStack(alignment:.leading,spacing:4){Text(row.title).font(.headline);if let date=NexusSkillDisplay.date(row.updated_at){Text(date).font(.caption).foregroundStyle(.secondary)}};Spacer();if openingID==row.id{ProgressView().controlSize(.small)}else{Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)}}
                        }
                    }
                    if index.items.isEmpty {Text("未找到匹配资料").foregroundStyle(.secondary)}
                    if index.next_offset != nil {Button("查看更多"){Task{await refresh(append:true)}}.disabled(busy)}
                    if index.bounded {Text("搜索范围达到服务器上限。").font(.caption).foregroundStyle(.secondary)}
                }
            }
            if let data {
                Section {
                    DisclosureGroup("索引与同步详情") {
                        KeyValueRow("索引状态",data.status=="available" ? data.state ?? "未知":"未接通",missingIfEmpty:false)
                        KeyValueRow("文档",data.documents.map(String.init) ?? "未知",missingIfEmpty:false)
                        KeyValueRow("分块",data.chunks.map(String.init) ?? "未知",missingIfEmpty:false)
                        Text(data.scope).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }.navigationTitle("知识库").searchable(text:$query,prompt:"搜索 Markdown 正文")
        .scrollDismissesKeyboard(.interactively)
        .task(id:origin){index=nil;selection=nil;openingTicket=UUID();openingID=nil;await refresh()}
        .task(id:query){do{try await Task.sleep(nanoseconds:300_000_000)}catch{return};await refresh()}
        .refreshable{await refresh()}
        .sheet(item:$selection){ document in
            NexusKnowledgeDocumentView(model:model,document:document,onSaved:{Task{await refresh()}})
        }
    }
    @MainActor private func refresh(append:Bool=false) async {
        let fence=origin
        let token=UUID();generation=token
        guard !fence.isEmpty else{index=nil;return}
        busy=true;failure=nil;defer{if generation==token{busy=false}}
        let offset=append ? index?.next_offset ?? 0 : 0
        let status=try? await model.client.decode(NexusKnowledgeStatus.self,path:"api/nexus/knowledge-status")
        do{
            let result=try await model.client.decode(Index.self,path:"api/nexus/knowledge/documents?query="+nexusQueryEncode(query)+"&offset="+String(offset))
            guard generation==token,origin==fence else{return}
            data=status
            index=Index(items:(append ? index?.items ?? [] : [])+result.items,matched:result.matched,scanned:result.scanned,bounded:result.bounded,next_offset:result.next_offset,observed_at:result.observed_at)
        }catch{guard generation==token,origin==fence else{return};data=status;if !append{index=nil};failure="知识库暂不可读取，请下拉刷新。"+(append ? "已保留此前资料。":"")}
    }
    @MainActor private func open(_ row:Row) async {
        let fence=origin
        guard !fence.isEmpty else{return}
        let ticket=UUID();openingTicket=ticket;openingID=row.id;failure=nil
        defer{if ticket==openingTicket{openingID=nil}}
        do{let doc=try await model.client.decode(Document.self,path:"api/nexus/knowledge/document?id="+nexusQueryEncode(row.id));guard fence==origin,ticket==openingTicket else{return};guard doc.id==row.id else{failure="资料回执不匹配，请刷新。";return};selection=doc}
        catch{if fence==origin,ticket==openingTicket{failure="暂时无法打开这份资料，请重试。"}}
    }
}
private struct NexusKnowledgeDocumentView:View {
    @ObservedObject var model:AppModel
    @Environment(\.dismiss) var dismiss
    @State var document:NexusKnowledgeView.Document
    let onSaved:()->Void
    @State private var editing=false
    @State private var failure:String?
    @State private var busy=false
    @State private var origin=""
    var body:some View{
        NavigationStack{
            VStack{
                if let failure{Text(failure).foregroundStyle(.red).padding()}
                if editing{TextEditor(text:$document.text).padding()}
                else{NexusReadableText(title:document.title,text:document.text)}
            }.scrollDismissesKeyboard(.interactively).navigationTitle(document.title)
             .toolbar{
                ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}.disabled(busy)}
                ToolbarItem(placement:.primaryAction){Button(editing ? "保存":"编辑"){if editing{Task{await save()}}else{editing=true}}.disabled(busy)}
             }.task{origin=SharedScope.fence(model,nonce:"knowledge-edit")}
        }.interactiveDismissDisabled(busy)
    }
    @MainActor private func save() async {
        guard !origin.isEmpty,origin==SharedScope.fence(model,nonce:"knowledge-edit") else{failure="服务器已切换，保留草稿。";return}
        busy=true;defer{busy=false}
        do{
            let body=try JSONSerialization.data(withJSONObject:["id":document.id,"text":document.text,"expected_sha256":document.sha256])
            let updated=try await model.client.decode(NexusKnowledgeView.Document.self,path:"api/nexus/knowledge/document",method:"PUT",body:body)
            guard origin==SharedScope.fence(model,nonce:"knowledge-edit") else{return}
            document=updated;editing=false;failure=nil;onSaved()
        }catch{failure="保存未完成；已保留草稿。请核对是否已被修改或暂不可写。"}
    }
}
