import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct NexusServerDocument: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let text: String
    let source: String
    let project_id: String?
    let created_at: Int
    let updated_at: Int
    let revision: Int
}
struct NexusServerDocumentList: Decodable { let items: [NexusServerDocument] }
enum NexusServerLibrary {
    static func payload(_ value: NexusSavedDocument, expected: Int = 0) throws -> Data {
        var body: [String:Any] = ["id":value.id.uuidString.lowercased(),"title":value.title,"text":value.text,"source":value.source,"expected_revision":expected]
        if let project = value.projectID { body["project_id"] = project }
        return try JSONSerialization.data(withJSONObject:body)
    }
    @MainActor static func upload(_ value: NexusSavedDocument, model: AppModel) async throws -> NexusServerDocument {
        try await model.client.decode(NexusServerDocument.self,path:"api/nexus/library",method:"PUT",body:payload(value))
    }
}

struct NexusDocumentsView: View {
    @ObservedObject var model: AppModel
    var projectScope: String? = nil
    @State private var rows: [NexusServerDocument] = []
    @State private var local: [NexusSavedDocument] = []
    @State private var query = ""
    @State private var failure: String?
    @State private var busy = false
    @State private var draft: Draft?
    @State private var read: NexusServerDocument?
    @State private var removing: NexusServerDocument?
    @State private var migrate = false
    @State private var importing = false
    @State private var loaded = false
    @State private var readTicket=UUID()
    @State private var editAfterRead:NexusServerDocument?
    private var origin: String { SharedScope.fence(model,nonce:"server-library") }
    struct Draft: Identifiable {
        let id: String
        var title: String
        var text: String
        var source: String
        var project: String?
        var revision: Int
        let origin: String
    }
    var body: some View {
        List {
            Section {
                Button { draft=Draft(id:UUID().uuidString.lowercased(),title:"",text:"",source:"新建",project:projectScope,revision:0,origin:origin) } label: { Label("新建资料",systemImage:"plus") }
                    .disabled(origin.isEmpty)
                Button { importing=true } label: { Label("上传文字文件",systemImage:"square.and.arrow.up") }.disabled(origin.isEmpty)
                NavigationLink { NexusBinaryLibraryView(model:model,projectScope:projectScope) } label: { Label("共享文件",systemImage:"folder") }
                NavigationLink { NexusKnowledgeView(model:model) } label: { Label("知识库",systemImage:"books.vertical") }
                if busy { ProgressView("同步中") }
                if let failure { Text(failure).font(.caption).foregroundStyle(.red) }
                if !loaded && !busy { Button("重新同步"){Task{await refresh()}} }
            }
            Section("服务器资料") {
                ForEach(rows.filter{query.isEmpty || ($0.title+" "+$0.text).localizedCaseInsensitiveContains(query)}) { row in
                    Button { read=row } label: {
                        VStack(alignment:.leading,spacing:4) {
                            Text(row.title).font(.headline)
                            Text(row.text).lineLimit(2).font(.caption).foregroundStyle(.secondary)
                            Text(NexusSkillDisplay.date(row.updated_at) ?? "").font(.caption2).foregroundStyle(.secondary)
                        }
                    }.contextMenu {
                        Button("编辑"){ edit(row) }
                        Button("删除",role:.destructive){ removing=row }
                    }.swipeActions { Button("删除",role:.destructive){removing=row} }
                }
                if rows.isEmpty && loaded { Text("暂无资料").foregroundStyle(.secondary) }
            }
            if !local.isEmpty {
                Section("本机旧资料") {
                    Text("服务器没有的旧资料可以一次迁移，原件保留。").font(.caption).foregroundStyle(.secondary)
                    Button("迁移本机资料（\(local.count) 项）"){migrate=true}.disabled(busy || origin.isEmpty)
                    NavigationLink("离线旧资料与草稿"){NexusLocalDocumentsView(model:model,projectScope:projectScope)}
                }
            } else {
                Section { NavigationLink("离线草稿"){NexusLocalDocumentsView(model:model,projectScope:projectScope)} }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(projectScope==nil ? "资料空间":"工程资料")
        .searchable(text:$query,prompt:"搜索资料标题与正文")
        .task(id:origin){readTicket=UUID();busy=false;rows=[];local=[];loaded=false;draft=nil;read=nil;editAfterRead=nil;removing=nil;await refresh()}
        .refreshable {await refresh()}
        .sheet(item:$read,onDismiss:{if let pending=editAfterRead{editAfterRead=nil;edit(pending)}}){ doc in
            NavigationStack {
                NexusReadableText(title:doc.title,text:doc.text)
                .navigationTitle(doc.title)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction){Button("关闭"){read=nil}}
                    ToolbarItem(placement:.primaryAction){Menu {
                        Button("编辑"){editAfterRead=doc;read=nil}
                        
                        NavigationLink("历史版本"){NexusServerDocumentHistory(model:model,id:doc.id,sourceOrigin:SharedScope.fence(model,nonce:"history"))}
                    } label: {Image(systemName:"ellipsis.circle")}}
                }
            }
        }
        .sheet(item:$draft){ item in
            NexusServerDocumentEditor(draft:item,model:model,save:{value in await save(value)})
        }
        .confirmationDialog("删除服务器资料？",isPresented:Binding(get:{removing != nil},set:{if !$0{removing=nil}}),presenting:removing){ doc in
            Button("删除",role:.destructive){ removing=nil;Task{await delete(doc)} }
            Button("取消",role:.cancel){}
        } message:{ _ in Text("全部设备将同步删除，历史版本可追溯。") }
        .confirmationDialog("迁移本机资料到当前服务器？",isPresented:$migrate,titleVisibility:.visible){
            Button("迁移"){Task{await importLocal()}}
            Button("取消",role:.cancel){}
        } message:{ Text("仅上传当前资料空间中的 \(local.count) 条旧资料，不自动发送给模型，不删除本机原件。") }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.text,.json,.sourceCode]){ result in
            do {
                let url=try result.get()
                let opened=url.startAccessingSecurityScopedResource()
                defer {if opened{url.stopAccessingSecurityScopedResource()}}
                let info=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
                guard info.isRegularFile==true,info.isSymbolicLink != true,let size=info.fileSize,size<=256_000 else{throw URLError(.dataLengthExceedsMaximum)}
                draft=Draft(id:UUID().uuidString.lowercased(),title:String(url.lastPathComponent.prefix(160)),text:try readNexusText(url),source:"上传文件",project:projectScope,revision:0,origin:origin)
            } catch {failure="文件无法读取。"}
        }
    }
    private func edit(_ row:NexusServerDocument){
        draft=Draft(id:row.id,title:row.title,text:row.text,source:row.source,project:row.project_id,revision:row.revision,origin:origin)
    }
    @MainActor private func refresh() async {
        let fence=origin
        guard !fence.isEmpty else {rows=[];loaded=false;return}
        let ticket=UUID();readTicket=ticket
        busy=true;failure=nil
        defer {if origin==fence,readTicket==ticket{busy=false}}
        do {
            let path="api/nexus/library"+(projectScope.map{"?project_id="+nexusQueryEncode($0)} ?? "")
            let result=try await model.client.decode(NexusServerDocumentList.self,path:path)
            guard origin==fence,readTicket==ticket else{return}
            rows=result.items;loaded=true
        } catch {if origin==fence,readTicket==ticket{failure="服务器同步失败；已保留此前记录和离线原件。";loaded=false}}
        guard origin==fence,readTicket==ticket else{return}
        let present=Set(rows.map{$0.id.lowercased()})
        local=((try? NexusDocumentStore.readChecked(model.serverURL)) ?? []).filter{(projectScope==nil || $0.projectID==projectScope) && !present.contains($0.id.uuidString.lowercased())}
    }
    @MainActor private func save(_ value:Draft) async -> String? {
        let fence=origin
        guard !fence.isEmpty,value.origin==fence else{return "服务器已切换，请先保留草稿。"}
        var body:[String:Any]=["id":value.id,"title":value.title,"text":value.text,"source":value.source,"expected_revision":value.revision]
        if let project=value.project{body["project_id"]=project}
        do{
            let receipt=try await model.client.decode(NexusServerDocument.self,path:"api/nexus/library",method:"PUT",body:try JSONSerialization.data(withJSONObject:body))
            guard origin==fence else{return "服务器已切换。"}
            guard receipt.id==value.id,receipt.title==value.title,receipt.text==value.text else{return "保存回执与资料不一致，未确认成功。"}
            await refresh()
            return nil
        }catch{return "保存未确认，已保留草稿；请刷新后重试。"}
    }
    @MainActor private func delete(_ row:NexusServerDocument) async {
        let fence=origin
        guard !fence.isEmpty else{return}
        do{
            _=try await model.client.raw("api/nexus/library/"+row.id+"?expected_revision="+String(row.revision),method:"DELETE")
            guard fence==origin else{return}
            await refresh()
        }catch{if fence==origin{failure=error.localizedDescription}}
    }
    @MainActor private func importLocal() async {
        let fence=origin
        let selected=local
        guard !fence.isEmpty else{return}
        busy=true
        var failed=0
        for item in selected {guard fence==origin else{return};do{_=try await NexusServerLibrary.upload(item,model:model)}catch{failed+=1}}
        await refresh()
        if fence==origin,failed>0{failure="\(failed) 项未迁移，原件保留，可重试。"}
    }
}

private struct NexusServerDocumentEditor:View {
    @Environment(\.dismiss) private var dismiss
    @State var draft:NexusDocumentsView.Draft
    @ObservedObject var model:AppModel
    let save:(NexusDocumentsView.Draft) async -> String?
    @State private var failure:String?
    @State private var busy=false
    var body:some View {
        NavigationStack {
            Form {
                TextField("标题",text:$draft.title)
                TextEditor(text:$draft.text).frame(minHeight:220)
                Picker("所属工程",selection:$draft.project){
                    Text("无").tag(String?.none)
                    if let id=draft.project,!model.projectsV2.contains(where:{$0.id==id}){Text("未取得工程名称").tag(Optional(id))}
                    ForEach(model.projectsV2){Text($0.displayName).tag(Optional($0.id))}
                }
                if let failure{Text(failure).foregroundStyle(.red)}
                Button("保存并同步"){Task{busy=true;failure=await save(draft);busy=false;if failure==nil{dismiss()}}}
                    .disabled(busy || draft.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || draft.text.isEmpty || draft.text.utf8.count>256_000)
                Button("保留离线草稿"){
                    do{guard draft.origin==SharedScope.fence(model,nonce:"server-library") else{throw URLError(.resourceUnavailable)}
                        try NexusDocumentStore.add(NexusSavedDocument(title:draft.title,text:draft.text,source:"离线草稿",projectID:draft.project),server:model.serverURL)
                        dismiss()
                    }catch{failure="无法保存离线草稿，文字仍保留。"}
                }.disabled(busy || draft.title.isEmpty || draft.text.isEmpty)
            }.scrollDismissesKeyboard(.interactively).navigationTitle("编辑资料").toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}.disabled(busy)}}
        }.interactiveDismissDisabled(busy)
    }
}

private struct NexusServerDocumentHistory:View {
    @ObservedObject var model:AppModel
    let id:String
    let sourceOrigin:String
    private var origin:String{SharedScope.fence(model,nonce:"history")}
    @State private var items:[NexusServerDocument]=[]
    @State private var failure:String?
    var body:some View {
        List{
            if let failure{Text(failure).foregroundStyle(.red)}
            ForEach(items,id:\.revision){item in DisclosureGroup("版本 \(item.revision)"){Text(item.text).textSelection(.enabled)}}
        }.navigationTitle("历史版本").task(id:origin){
            items=[];failure=nil
            let fence=origin;guard !fence.isEmpty,fence==sourceOrigin else{failure="资料所属服务器已切换。";return}
            do{let value=try await model.client.decode(NexusServerDocumentList.self,path:"api/nexus/library/"+id+"/history");if fence==origin{items=value.items.filter{$0.id==id}}}
            catch{if fence==origin{failure="无法读取历史版本。"}}
        }
    }
}

/// A chat reply becomes a server document only after user opens and confirms this editor.
struct NexusRemoteDocumentSaveView:View {
    let document:NexusSavedDocument
    @ObservedObject var model:AppModel
    let allowed:()->Bool
    @State private var draft:NexusDocumentsView.Draft?
    var body:some View {
        Group{
            if let draft {
                NexusServerDocumentEditor(draft:draft,model:model,save:{value in
                    guard allowed(),value.origin==SharedScope.fence(model,nonce:"server-library"),!value.origin.isEmpty else{return "原会话已切换，不发送资料。"}
                    var body:[String:Any]=["id":value.id,"title":value.title,"text":value.text,"source":value.source,"expected_revision":value.revision]
                    if let project=value.project{body["project_id"]=project}
                    do{_=try await model.client.decode(NexusServerDocument.self,path:"api/nexus/library",method:"PUT",body:try JSONSerialization.data(withJSONObject:body));return nil}
                    catch{return error.localizedDescription}
                })
            }else{ProgressView()}
        }.task{
            guard allowed() else{return}
            draft=NexusDocumentsView.Draft(id:document.id.uuidString.lowercased(),title:document.title,text:document.text,source:document.source,project:document.projectID,revision:0,origin:SharedScope.fence(model,nonce:"server-library"))
        }
    }
}
