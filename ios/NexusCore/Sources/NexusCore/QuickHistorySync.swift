import Foundation
import SwiftUI

struct QuickSyncMessage: Codable, Equatable {
    let id:UUID
    let role:String
    let text:String
    let ts:Int
    let interrupted:Bool
    let model:String?
    init(_ row:ChatMessage) { id=row.id;role=row.role;text=row.text;ts=row.ts;interrupted=row.interrupted;model=row.model }
    var chat:ChatMessage { ChatMessage(id:id,role:role,text:text,ts:ts,interrupted:interrupted,model:model) }
}
struct QuickSyncThread: Codable, Equatable, Identifiable {
    let id:UUID
    let title:String
    var draft:String
    let pinned:Bool
    let archived:Bool
    let last_provider:String
    let history_floor:UUID?
    let rows:[QuickSyncMessage]
    init(_ thread:QuickThread) {
        id=thread.id;title=thread.title;draft=thread.draft;pinned=thread.pinned;archived=thread.archived
        last_provider=thread.lastProvider;history_floor=thread.historyFloor;rows=thread.rows.map(QuickSyncMessage.init)
    }
    func sameContent(_ other:Self) -> Bool { draft==other.draft && rows==other.rows && last_provider==other.last_provider && history_floor==other.history_floor }
    func local(copy:Bool) -> QuickThread {
        let readableTitle = title.isEmpty ? "同步对话" : title
        return QuickThread(id:copy ? UUID():id,rows:rows.map(\.chat),draft:draft,pinned:pinned,archived:archived,
            title:copy ? String((readableTitle+"（同步副本）").prefix(80)) : readableTitle,lastProvider:last_provider,historyFloor:history_floor)
    }
}
struct QuickSyncSnapshot: Codable {
    let revision:Int
    let updated_at:Int?
    let threads:[QuickSyncThread]
}
struct QuickSyncUpload: Encodable {
    let confirmed:Bool
    let expected_revision:Int
    let threads:[QuickSyncThread]
}
struct QuickSyncReceipt: Decodable {
    let revision:Int
    let updated_at:Int
    let thread_count:Int
}
@MainActor extension QuickStore {
    var hasProtectedHistory: Bool { ([current] + history).contains { privacyProtected($0) } }
    var exportThreads: [QuickSyncThread] {
        ([current]+history).filter { !$0.temporary && !privacyProtected($0) && (!$0.rows.isEmpty || !$0.draft.isEmpty) }.map(QuickSyncThread.init)
    }
    func mergeSynced(_ threads:[QuickSyncThread]) -> Int {
        guard !busy else { return 0 }
        var known=([current]+history).filter { !$0.temporary && !privacyProtected($0) && (!$0.rows.isEmpty || !$0.draft.isEmpty) }.map(QuickSyncThread.init)
        var inserted=0
        for item in threads {
            if privacyProtected(item.local(copy: false)) { continue }
            if known.contains(where:{$0.sameContent(item)}) { continue }
            let duplicate=known.contains(where:{$0.id==item.id})
            let restored=item.local(copy:duplicate)
            history.insert(restored,at:0)
            known.append(QuickSyncThread(restored));inserted+=1
        }
        return inserted
    }
}
private struct QuickManifest:Decodable{
    struct Entry:Decodable,Identifiable{let id:UUID;let title:String;let rows:Int}
    let schema:String,revision:Int,updated_at:Int?,items:[Entry]
}
private struct QuickSelectedUpload:Encodable{let confirmed:Bool,expected_revision:Int,include_drafts:Bool,threads:[QuickSyncThread]}
private struct QuickSelectedDownload:Encodable{let confirmed:Bool,expected_revision:Int,include_drafts:Bool,ids:[UUID]}
private struct QuickMergeReceipt:Decodable{let revision:Int,thread_count:Int,selected_count:Int,preserved_count:Int}
struct QuickHistorySyncView:View{
    @ObservedObject var app:AppModel
    @ObservedObject var q:QuickStore
    @ObservedObject private var privacy=NexusChatPrivacy.shared
    @Environment(\.scenePhase) private var scene
    @Environment(\.dismiss) private var dismiss
    @State private var remote:QuickManifest?
    @State private var loading=false
    @State private var error:String?
    @State private var info:String?
    @State private var localSelection=Set<UUID>()
    @State private var remoteSelection=Set<UUID>()
    @State private var includeDrafts=false
    @State private var request=UUID()
    @State private var manifestOrigin=""
    @State private var plan:Plan?
    private struct Plan:Identifiable{
        let id=UUID(),origin:String,revision:Int,drafts:Bool,rows:[QuickSyncThread],ids:[UUID],upload:Bool
    }
    private var origin:String{
        guard scene == .active,q.ownsSyncArchive(app.serverURL) else{return ""}
        return SharedScope.fence(app,nonce:"quick-sync")
    }
    private var local:[QuickSyncThread]{origin.isEmpty ? [] : q.exportThreads.filter{includeDrafts || !$0.rows.isEmpty}}
    private var visibleRemote:[QuickManifest.Entry]{
        guard !origin.isEmpty,manifestOrigin==origin else{return []}
        return (remote?.items ?? []).filter{!q.privacyProtected(QuickThread(id:$0.id))}
    }
    private var selectedRows:[QuickSyncThread]{
        local.filter{localSelection.contains($0.id)}.map{t in var copy=t;if !includeDrafts{copy.draft=""};return copy}
    }
    private var selectedRemoteIDs:[UUID]{visibleRemote.map(\.id).filter{remoteSelection.contains($0)}}
    var body:some View{
        NavigationStack{ syncContent }
    }
    private var syncContent:some View {
        syncList
        .navigationTitle("跨设备文字历史").toolbar{Button("关闭"){dismiss()}}
            .task(id:origin){
                request=UUID();remote=nil;manifestOrigin="";localSelection=[];remoteSelection=[];includeDrafts=false;plan=nil;error=nil;info=nil;loading=false
                if !origin.isEmpty{await refresh()}
            }
            .confirmationDialog("确认所选同步范围？",isPresented:Binding(get:{plan != nil},set:{if !$0{plan=nil}}),titleVisibility:.visible,presenting:plan){p in
                Button(p.upload ? "确认上传所选并更新同 ID 会话":"确认读取并合并所选"){Task{await perform(p)}}
                Button("取消",role:.cancel){}
        }message:{p in Text(planDescription(p))}
        }
    private func planDescription(_ p:Plan)->String{
        let summary = p.upload ? "更新服务器所选 \(p.rows.count) 个对话，其余远端记录保留。" : "仅读取所选 \(p.ids.count) 个对话，同名不同内容保留本机副本。"
        return summary + (p.drafts ? "包含草稿。" : "不传草稿。")
    }
    private var syncList:some View {
        List {
            Section("同步范围"){
                    Text("打开本页只读取远端标题及条数，不下载正文。只传你勾选的普通短对话；不含附件、临时或隐私保护会话、共享授权。正文仍可能包含敏感资料，请核对所选范围；明显的明文凭据会拦截。").font(.footnote)
                    Toggle("包含选中会话的草稿",isOn:$includeDrafts)
                    Text("默认不传草稿，也不清空对方已有草稿。上传只更新所选会话，不替换整库。").font(.caption).foregroundStyle(.secondary)
                }
                Section("从本机选 · 上传"){
                    ForEach(local){t in pick(t.title.isEmpty ? "未命名短对话":t.title,count:t.rows.count,id:t.id,local:true)}
                    if local.isEmpty {Text("没有可同步的普通文字对话").foregroundStyle(.secondary)}
                    Button("上传所选 "+String(selectedRows.count)+" 个对话"){prepare(true)}
                        .disabled(loading || q.busy || manifestOrigin != origin || remote==nil || selectedRows.isEmpty)
                }
                Section("从服务器选 · 恢复"){
                    if let r=remote,manifestOrigin==origin,!origin.isEmpty{Text("远端版本 \(r.revision) · \(visibleRemote.count) 个可见对话").font(.caption)}
                    ForEach(visibleRemote){t in pick(t.title.isEmpty ? "未命名短对话":t.title,count:t.rows,id:t.id,local:false)}
                    Button("恢复所选 "+String(selectedRemoteIDs.count)+" 个对话"){prepare(false)}.disabled(loading || q.busy || selectedRemoteIDs.isEmpty)
                    Button("刷新远端清单"){Task{await refresh()}}.disabled(loading || origin.isEmpty)
                    if loading{ProgressView()}
                    if let info{Text(info).font(.caption)}
                    if let error{Text(error).foregroundStyle(.red).font(.caption)}
            }
        }
    }
    private func pick(_ title:String,count:Int,id:UUID,local isLocal:Bool)->some View{
        let checked=(isLocal ? localSelection : remoteSelection).contains(id)
        return Button{
            if isLocal{if checked{localSelection.remove(id)}else{localSelection.insert(id)}}
            else{if checked{remoteSelection.remove(id)}else{remoteSelection.insert(id)}}
        }label:{HStack{Image(systemName:checked ? "checkmark.circle.fill":"circle");Text(title).lineLimit(2);Spacer();Text(String(count)+" 条").font(.caption).foregroundStyle(.secondary)}}
        .disabled(loading).accessibilityLabel(title+(checked ? "，已选择":"，未选择"))
    }
    private func prepare(_ up:Bool){
        guard !q.busy,!loading,!origin.isEmpty,manifestOrigin==origin,let remote else{return}
        plan=Plan(origin:origin,revision:remote.revision,drafts:includeDrafts,rows:up ? selectedRows : [],ids:up ? [] : selectedRemoteIDs,upload:up)
    }
    @MainActor private func refresh() async{
        let source=origin,token=UUID();guard !source.isEmpty else{return}
        request=token;loading=true;error=nil;remote=nil;manifestOrigin="";remoteSelection=[]
        defer{if token==request{loading=false}}
        do{
            let r=try await app.client.decode(QuickManifest.self,path:"api/chat/quick-archive/manifest")
            guard token==request,source==origin,!Task.isCancelled else{return}
            guard r.schema=="nexus.quick-manifest/1" else{throw URLError(.badServerResponse)}
            remote=r;manifestOrigin=source
        }catch{if token==request,source==origin,!Task.isCancelled{self.error="无法读取远端清单。旧服务不支持按所选同步，不会退回上传整库。"}}
    }
    @MainActor private func perform(_ p:Plan) async{
        guard !loading,!q.busy,!origin.isEmpty,origin==p.origin,manifestOrigin==p.origin,remote?.revision==p.revision,includeDrafts==p.drafts else{return}
        let token=UUID();request=token;loading=true;error=nil;info=nil
        defer{if token==request{loading=false}}
        do{
            let client=app.client
            if p.upload{
                guard !p.rows.isEmpty,p.rows==selectedRows else{throw URLError(.userAuthenticationRequired)}
                let data=try JSONEncoder().encode(QuickSelectedUpload(confirmed:true,expected_revision:p.revision,include_drafts:p.drafts,threads:p.rows))
                guard data.count<=8*1024*1024 else{throw URLError(.dataLengthExceedsMaximum)}
                let (raw,_)=try await client.raw("api/chat/quick-archive",method:"PATCH",body:data,timeout:20)
                guard token==request,p.origin==origin,!Task.isCancelled else{return}
                let ack=try JSONDecoder().decode(QuickMergeReceipt.self,from:raw)
                guard ack.revision==p.revision+1,ack.selected_count==p.rows.count else{throw URLError(.badServerResponse)}
                info="已上传 "+String(ack.selected_count)+" 个，其余 "+String(ack.preserved_count)+" 个保留。";localSelection=[]
                await refresh()
            }else{
                guard !p.ids.isEmpty,p.ids==selectedRemoteIDs else{throw URLError(.dataNotAllowed)}
                let data=try JSONEncoder().encode(QuickSelectedDownload(confirmed:true,expected_revision:p.revision,include_drafts:p.drafts,ids:p.ids))
                let (raw,_)=try await client.raw("api/chat/quick-archive/restore",method:"POST",body:data,timeout:20)
                guard token==request,p.origin==origin,!Task.isCancelled,!q.busy,p.ids==selectedRemoteIDs else{return}
                guard raw.count<=8*1024*1024+4096 else{throw URLError(.dataLengthExceedsMaximum)}
                let snap=try JSONDecoder().decode(QuickSyncSnapshot.self,from:raw)
                guard snap.revision==p.revision,snap.threads.map(\.id)==p.ids,p.drafts || snap.threads.allSatisfy({$0.draft.isEmpty}) else{throw URLError(.badServerResponse)}
                let count=q.mergeSynced(snap.threads);remoteSelection=[];info="已合并 "+String(count)+" 个新对话；相同内容跳过，本机原记录保留。"
            }
        }catch{
            guard token==request,p.origin==origin,!Task.isCancelled else{return}
            if let api=error as? APIError,api.statusCode==409{self.error="服务器版本已变化；未覆盖，请刷新清单后重选。"}
            else if let api=error as? APIError,api.statusCode==400,api.errorDescription?.contains("明文凭据")==true{self.error="所选记录疑似包含明文凭据，服务器未接受上传。请减少范围并先检查该对话。"}
            else{self.error="未获得相符回执；请刷新清单核对后再决定。"}
        }
    }
}
