import SwiftUI
import Foundation

private struct NexusHandoffManifest:Decodable {
    struct Entry:Decodable {let id:UUID}
    let schema:String, revision:Int, items:[Entry]
}
private struct NexusHandoffUpload:Encodable {
    let confirmed:Bool,expected_revision:Int,include_drafts:Bool,threads:[QuickSyncThread]
}
private struct NexusHandoffRestore:Encodable {
    let confirmed:Bool,expected_revision:Int,include_drafts:Bool,ids:[UUID]
}
private struct NexusHandoffArchiveReceipt:Decodable {
    let revision:Int,selected_count:Int
}
private struct NexusHandoffAttachment:Encodable {
    let message_id:String,name:String,media_type:String,data_base64:String?,source_attachment_id:String?
}
private struct NexusHandoffImage {
    let messageID:String,name:String,media:String,data:Data?,sourceAttachmentID:String?
    var transfer:NexusHandoffAttachment {NexusHandoffAttachment(message_id:messageID,name:name,media_type:media,data_base64:data?.base64EncodedString(),source_attachment_id:sourceAttachmentID)}
}
private struct NexusHandoffRequest:Encodable {
    let source_session_id:String,target_agent:String,project_id:String?,goal:String?,message_ids:[String]?,request_id:String,confirmed:Bool,attachments:[NexusHandoffAttachment]
}
private struct NexusHandoffReceipt:Decodable {
    let state:String,source_session_id:String,target_agent:String,target_session_id:String?,task_id:String?,request_id:String,project_id:String?,error:String?
}

/// Explicit private-chat → execution boundary. Uploads only this durable short
/// session, no local draft, other threads, credentials or inherited grants.
@MainActor struct NexusWorkbenchHandoffView:View {
    @ObservedObject var model:AppModel
    @ObservedObject var q:QuickStore
    @ObservedObject private var privacy=NexusChatPrivacy.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @State private var agents=[NexusWorkbenchAgent]()
    @State private var target=""
    @State private var project=""
    @State private var goal=""
    @State private var pickMessages=false
    @State private var chosen=Set<UUID>()
    @State private var source:UUID?
    @State private var origin=""
    @State private var nonce=UUID().uuidString
    @State private var working=false
    @State private var attempted=false
    @State private var confirm=false
    @State private var textOnly=false
    @State private var note:String?
    @State private var receipt:NexusHandoffReceipt?
    private var handoffReceiptKey:String? {
        guard let id=source else{return nil}
        let key=SharedScope.fence(model,nonce:"handoff-receipt:"+id.uuidString)
        return key.isEmpty ? nil:"nexus.handoff.receipt.v1."+key
    }
    private var fence:String {
        guard scene == .active,model.quick,q.ownsSyncArchive(model.serverURL),
              !q.current.temporary,!q.busy,let key=model.chatPrivacyKey("quick",q.current.id.uuidString),
              !privacy.isProtected(key),model.chatPrivacyPermits("quick",q.current.id.uuidString) else{return ""}
        return SharedScope.fence(model,nonce:"handoff:"+nonce)
    }
    private var current:Bool {!origin.isEmpty && origin==fence && source==q.current.id}
    private var visibleRows:[ChatMessage] {current ? q.current.rows.filter{["user","assistant"].contains($0.role)}:[]}
    private var selected:[ChatMessage] {pickMessages ? visibleRows.filter{chosen.contains($0.id)}:visibleRows}
    private var attachmentPlan:(items:[NexusHandoffImage],omitted:Int) {
        var items=[NexusHandoffImage](),omitted=0
        let supportsImages=["hermes","dsh"].contains(target)
        for message in selected {
            // Reuse only a real durable-source attachment reference, never trust a
            // guessed ID from ephemeral model sessions or unrelated conversations.
            omitted += message.unavailableImage ? 1:0
            for item in message.attachments {
                guard supportsImages,items.count<4,item.agent=="quick",
                      item.session_id?.lowercased()==q.current.id.uuidString.lowercased(),
                      item.id.range(of:"^[a-fA-F0-9]{32}$",options:.regularExpression) != nil,
                      let name=item.name,!name.isEmpty,let media=item.media_type,!media.isEmpty,
                      (item.size ?? 0)<=4*1024*1024 else {omitted+=1;continue}
                items.append(NexusHandoffImage(messageID:message.id.uuidString,name:name,media:media,data:nil,sourceAttachmentID:item.id))
            }
            for (offset,bytes) in message.localImages.enumerated() {
                guard supportsImages,items.count<4,bytes.count<=4*1024*1024,
                      let media=Self.imageMedia(bytes) else{omitted+=1;continue}
                let ext=media=="image/jpeg" ? "jpg":String(media.dropFirst(6))
                items.append(NexusHandoffImage(messageID:message.id.uuidString,
                    name:"image-"+String(offset+1)+"."+ext,media:media,data:bytes,sourceAttachmentID:nil))
            }
        }
        return (items,omitted)
    }
    private static func imageMedia(_ bytes:Data)->String? {
        if bytes.starts(with:[0xff,0xd8,0xff]){return "image/jpeg"}
        if bytes.starts(with:[0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a]){return "image/png"}
        if bytes.count>=12,bytes.prefix(4)==Data("RIFF".utf8),bytes.dropFirst(8).prefix(4)==Data("WEBP".utf8){return "image/webp"}
        return nil
    }
    private var canSubmit:Bool {current && !working && !attempted && !selected.isEmpty && !target.isEmpty && (attachmentPlan.omitted==0 || textOnly)}
    var body:some View {
        NavigationStack {
            Form {
                if !current {Text("当前对话不可转交，未提交任何任务。")}
                else {
                    Section("目标"){
                        Picker("智能体",selection:$target) {
                            Text("请选择").tag("")
                            ForEach(agents){a in Text(a.name).tag(a.id)}
                        }
                        Picker("关联工程",selection:$project) {
                            Text("不关联").tag("")
                            ForEach(model.projectsV2){p in Text(p.displayName).tag(p.id)}
                        }
                        TextField("补充任务目标（可选）",text:$goal,axis:.vertical).lineLimit(2...5)
                    }.disabled(working || attempted)
                    Section("转交 "+q.current.name) {
                        Toggle("只选择相关消息",isOn:$pickMessages)
                        if pickMessages {
                            ForEach(visibleRows){m in
                                Button {
                                    if chosen.contains(m.id){chosen.remove(m.id)}else{chosen.insert(m.id)}
                                }label:{
                                    Label((m.role=="user" ? "我：":"助手：")+String(m.text.prefix(120)),systemImage:chosen.contains(m.id) ? "checkmark.circle.fill":"circle").lineLimit(3)
                                }.buttonStyle(.plain)
                            }
                        }
                        Text("将本会话文字安全同步到服务器，目标智能体只接收所选消息。不传草稿、其他会话、未授权记忆或技能。原对话保留。").font(.footnote).foregroundStyle(.secondary)
                        if !attachmentPlan.items.isEmpty {Label("随任务转交 \(attachmentPlan.items.count) 项附件",systemImage:"paperclip").font(.footnote)}
                        if attachmentPlan.omitted>0 {
                            Toggle("确认略过未支持的附件",isOn:$textOnly)
                            Text("当前有 \(attachmentPlan.omitted) 项附件无法通过所选智能体原生接口转交（未确认归属的远端文件、不支持或超限资料等）。可用附件仍一起转交；原文件、图片保留在本机来源会话。").font(.footnote).foregroundStyle(.orange)
                        }
                    }.disabled(working || attempted)
                    Section {
                        Button("转为长任务"){confirm=true}.disabled(!canSubmit)
                        if working{ProgressView()}
                        if let note{Text(note).font(.footnote).foregroundStyle(.secondary)}
                        if let receipt,receipt.state=="submitted",let sid=receipt.target_session_id,!sid.isEmpty {
                            Button("打开长任务") {
                                NexusGlobalSearchNavigation.shared.target=NexusGlobalSearchTarget(agent:receipt.target_agent,session:sid,messageID:nil,server:model.serverURL,owner:model.cookie)
                                model.openNativeWorkbench()
                                dismiss()
                            }
                            Button("另外创建一项不同的任务") {
                                self.receipt=nil;attempted=false;note=nil;nonce=UUID().uuidString;origin=fence
                                goal="";project="";pickMessages=false;chosen=Set(visibleRows.map(\.id))
                                Task{await loadTargets()}
                            }.disabled(working)
                        }
                    }
                }
            }.navigationTitle("转为长任务").toolbar {
                ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}.disabled(working && !attempted)}
            }
        }
        .interactiveDismissDisabled(working && !attempted)
        .onChange(of:target){_ in textOnly=false}
        .onChange(of:pickMessages){_ in textOnly=false}
        .onChange(of:chosen){_ in textOnly=false}
        .task {
            source=q.current.id
            if let key=handoffReceiptKey,let prior=UserDefaults.standard.dictionary(forKey:key) as? [String:String],
               let request=prior["request"],let agent=prior["agent"],UUID(uuidString:request) != nil {
                nonce=request;origin=fence;attempted=true;target=agent
                if current,let id=source {working=true;defer{working=false};await pollReceipt(model.client,source:id,agent:agent,requestID:request)}
                return
            }
            origin=fence
            chosen=Set(visibleRows.map(\.id))
            await loadTargets()
        }
        .confirmationDialog("确认交给选定智能体？",isPresented:$confirm,titleVisibility:.visible){
            Button("确认转交"){Task{await submit()}}.disabled(!canSubmit)
            Button("取消",role:.cancel){}
        }message:{Text("当前会话文字将同步到服务器，所选 \(selected.count) 条消息交给目标智能体。原会话保留。")}
    }
    private func loadTargets() async {
        guard current else{return}
        do {
            let r=try await model.client.decode(NexusWorkbenchAgentsResponse.self,path:NexusWorkbenchContract.root)
            guard current,!Task.isCancelled else{return}
            agents=r.agents.filter{$0.permits("create_session") && $0.permits("continue_session") && $0.status_known==true}
            target=agents.first(where:{$0.id=="dsh"})?.id ?? agents.first?.id ?? ""
            if agents.isEmpty{note="当前没有已确认可创建长任务的智能体。"}
        }catch{if current {note="暂时不能读取智能体列表。"}}
    }
    private func pollReceipt(_ client:APIClient,source:UUID,agent:String,requestID:String) async {
        for _ in 0..<30 {
            guard current,!Task.isCancelled else{return}
            try? await Task.sleep(nanoseconds:2_000_000_000)
            do {
                let r=try await client.decode(NexusHandoffReceipt.self,path:"api/nexus/short-handoff/"+requestID)
                guard current,!Task.isCancelled,r.source_session_id.lowercased()==source.uuidString.lowercased(),
                      r.target_agent==agent,r.request_id.lowercased()==requestID.lowercased() else{return}
                receipt=r
                if r.state=="submitted" {note="目标智能体已接收。请在工作台核对实际进度。";return}
                if r.state=="failed"{note="未确认派发。请先核对服务器回执，不要重复提交。";return}
            }catch{if !current{return}}
        }
        if current {note="请求仍未确认派发。请在服务器核对，不要重复提交。"}
    }
    private func submit() async {
        guard canSubmit,let source else{return}
        let selectedIDs=pickMessages ? selected.map{$0.id.uuidString}:nil
        let selectedAttachments=attachmentPlan.items.map(\.transfer)
        let chosenTarget=target, chosenProject=project.isEmpty ? nil:project
        let captured=QuickSyncThread(q.current)
        var snapshot=captured;snapshot.draft=""
        let requestID=nonce,chosenGoal=goal.trimmingCharacters(in:.whitespacesAndNewlines)
        let client=model.client
        guard client.baseURL.scheme=="https",client.csrf?.isEmpty==false else{note="需要已认证 HTTPS 连接。";return}
        working=true;defer{working=false}
        do {
            let manifest=try await client.decode(NexusHandoffManifest.self,path:"api/chat/quick-archive/manifest")
            guard current,!Task.isCancelled,manifest.schema=="nexus.quick-manifest/1" else{return}
            if manifest.items.contains(where:{$0.id==source}) {
                let restore=try JSONEncoder().encode(NexusHandoffRestore(confirmed:true,expected_revision:manifest.revision,include_drafts:false,ids:[source]))
                let remote=try await client.decode(QuickSyncSnapshot.self,path:"api/chat/quick-archive/restore",method:"POST",body:restore)
                guard current,!Task.isCancelled,remote.revision==manifest.revision,
                      remote.threads.count==1,let prior=remote.threads.first,prior.id==source else{throw APIError.invalidResponse}
                // An append-only history update is safe; don't overwrite edits from another device.
                guard prior.rows.count<=snapshot.rows.count,Array(snapshot.rows.prefix(prior.rows.count))==prior.rows else{
                    note="服务器已有不同版本的同一会话。未覆盖，也未提交任务；先同步核对。";return
                }
            }
            guard current,!Task.isCancelled,QuickSyncThread(q.current)==captured else{return}
            let upload=try JSONEncoder().encode(NexusHandoffUpload(confirmed:true,expected_revision:manifest.revision,include_drafts:false,threads:[snapshot]))
            guard upload.count<=8*1024*1024 else{note="会话内容超过当前同步范围，请先缩小。";return}
            let ack=try await client.decode(NexusHandoffArchiveReceipt.self,path:"api/chat/quick-archive",method:"PATCH",body:upload)
            guard current,!Task.isCancelled,ack.revision==manifest.revision+1,ack.selected_count==1,
                  QuickSyncThread(q.current)==captured else{throw APIError.invalidResponse}
            let submission=try JSONEncoder().encode(NexusHandoffRequest(source_session_id:source.uuidString,target_agent:chosenTarget,project_id:chosenProject,
                goal:chosenGoal.isEmpty ? nil:chosenGoal,message_ids:selectedIDs,request_id:requestID,confirmed:true,attachments:selectedAttachments))
            attempted=true // Never automatically repeat an uncertain dispatch.
            if let key=handoffReceiptKey {UserDefaults.standard.set(["request":requestID,"agent":chosenTarget],forKey:key)}
            let r=try await client.decode(NexusHandoffReceipt.self,path:"api/nexus/short-handoff",method:"POST",body:submission)
            guard current,!Task.isCancelled,r.source_session_id.lowercased()==source.uuidString.lowercased(),
                  r.target_agent==chosenTarget,r.request_id.lowercased()==requestID.lowercased() else{throw APIError.invalidResponse}
            receipt=r
            switch r.state {
            case "submitted":note="目标智能体已接收。请在工作台核对实际进度。"
            case "pending":
                note="服务器已登记请求，等待目标智能体确认。"
                await pollReceipt(client,source:source,agent:chosenTarget,requestID:requestID)
            default:note="服务器未确认任务接收。请核对回执，勿直接重发。"
            }
        }catch {
            if current {
                if attempted {note="任务提交结果未确认；不要直接重复派发。请先到工作台或服务器核对。"}
                else {note="未能安全同步来源会话，未派发长任务。请核对同步状态。"}
            }
        }
    }
}
