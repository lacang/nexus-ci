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
    let draft:String
    let pinned:Bool
    let archived:Bool
    let last_provider:String
    let rows:[QuickSyncMessage]
    init(_ thread:QuickThread) {
        id=thread.id;title=thread.title;draft=thread.draft;pinned=thread.pinned;archived=thread.archived
        last_provider=thread.lastProvider;rows=thread.rows.map(QuickSyncMessage.init)
    }
    func sameContent(_ other:Self) -> Bool { draft==other.draft && rows==other.rows && last_provider==other.last_provider }
    func local(copy:Bool) -> QuickThread {
        let readableTitle = title.isEmpty ? "同步对话" : title
        return QuickThread(id:copy ? UUID():id,rows:rows.map(\.chat),draft:draft,pinned:pinned,archived:archived,
            title:copy ? String((readableTitle+"（同步副本）").prefix(80)) : readableTitle,lastProvider:last_provider)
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
        var known=([current]+history).filter { !$0.temporary && (!$0.rows.isEmpty || !$0.draft.isEmpty) }.map(QuickSyncThread.init)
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
struct QuickHistorySyncView: View {
    @ObservedObject var app:AppModel
    @ObservedObject var q:QuickStore
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    @State private var remote:QuickSyncSnapshot?
    @State private var loading=false
    @State private var error:String?
    @State private var info:String?
    @State private var upload=false
    @State private var restore=false
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        NavigationStack {
            List {
                Section {
                    Text("仅在你确认后，同步普通短对话的文字历史到当前 Nexus 私有服务器。不会发送给模型。不含临时对话、图片/文件、工具权限或密钥；文字回复可能包含你曾共享的资料，请先确认。").font(.footnote).foregroundStyle(.secondary)
                    Text("服务器保留最新一次上传的文字快照并使用版本锁；其他设备已更新时不会覆盖。").font(.footnote).foregroundStyle(.secondary)
                }
                Section("本机记录") {
                    Text("\(q.exportThreads.count) 个可同步普通对话")
                    if q.hasProtectedHistory { Text("存在隐私保护会话，禁止替换服务器快照，以免外发或误删远端旧记录。").font(.footnote).foregroundStyle(.secondary) }
                }
                remoteSection
                Section("同步操作") {
                    Button("上传本机文字快照（替换服务器快照）",role:.destructive) { upload=true }
                        .disabled(loading || q.busy || remote==nil || q.hasProtectedHistory)
                    Button("恢复服务器文字对话（合并保留本机）") { restore=true }
                        .disabled(loading || q.busy || (remote?.threads.isEmpty ?? true))
                    Button("刷新服务器版本") { Task { await refresh() } }.disabled(loading)
                    if loading { ProgressView() }
                    if let info { Text(info).font(.caption).foregroundStyle(.secondary) }
                    if let error { Text(error).font(.caption).foregroundStyle(.red) }
                }
            }
            .navigationTitle("跨设备文字历史")
            .toolbar { Button("关闭") { dismiss() } }
            .task { await refresh() }
            .confirmationDialog("确认替换服务器快照？",isPresented:$upload,titleVisibility:.visible) {
                Button("确认上传",role:.destructive) { Task { await push() } }
                Button("取消",role:.cancel) {}
            } message: { Text("将替换服务器现有文字快照。不会修改本机历史；如果版本已变化则拒绝覆盖。") }
            .confirmationDialog("合并服务器文字记录？",isPresented:$restore,titleVisibility:.visible) {
                Button("确认恢复") {
                    if let remote { let count=q.mergeSynced(remote.threads);info="已合并 \(count) 个对话；相同内容不会重复，本机附件和原记录保留。" }
                }
                Button("取消",role:.cancel) {}
            } message: { Text("不同内容的同一会话保存为同步副本，不覆盖本机记录。服务器快照无附件。") }
        }
    }
    @ViewBuilder private var remoteSection:some View {
        Section("当前服务器快照") {
            if let remote {
                Text("\(remote.threads.count) 个对话 · 版本 \(remote.revision)")
                if let updated=remote.updated_at {
                    Text(Date(timeIntervalSince1970:TimeInterval(updated)),style:.date)
                    Text(Date(timeIntervalSince1970:TimeInterval(updated)),style:.time)
                }
            } else { Text("状态未核实").foregroundStyle(.secondary) }
        }
    }
    @MainActor private func refresh() async {
        guard !loading else { return }
        loading=true;error=nil;remote=nil
        defer { loading=false }
        do { remote=try await app.client.decode(QuickSyncSnapshot.self,path:"api/chat/quick-archive") }
        catch { if let api=error as? APIError,api.statusCode==401 { app.handleUnauthorized() };self.error="服务器快照读取失败，无法核实版本。"}
    }
    @MainActor private func push() async {
        guard !loading, !q.busy, !q.hasProtectedHistory, let remote else { return }
        loading=true;error=nil
        do {
            let payload=QuickSyncUpload(confirmed:true,expected_revision:remote.revision,threads:q.exportThreads)
            let data=try JSONEncoder().encode(payload)
            guard data.count<=8*1024*1024 else { throw URLError(.dataLengthExceedsMaximum) }
            let (body,_)=try await app.client.raw("api/chat/quick-archive",method:"PUT",body:data,timeout:15)
            let ack=try JSONDecoder().decode(QuickSyncReceipt.self,from:body)
            info="服务器已确认版本 \(ack.revision)，\(ack.thread_count) 个文字对话"
        } catch {
            let api=error as? APIError
            if api?.statusCode==401 { app.handleUnauthorized() }
            self.error=api?.statusCode==409 ? "服务器已被其他设备更新，未覆盖，刷新后重新决定。" : "无法确认上传；请刷新服务器快照。"
        }
        loading=false
        let note=error
        await refresh()
        if error==nil { error=note }
    }
}
