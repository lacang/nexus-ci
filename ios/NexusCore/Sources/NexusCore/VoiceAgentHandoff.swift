#if os(iOS)
import SwiftUI
import Foundation

/// An explicitly confirmed user text turn in the existing agent conversation.
/// Not a read-only adapter or a new agent. Never retained by the voice turn's
/// stop/cancel task; only existing AppModel text receipts determine status.
@MainActor final class VoiceAgentHandoff:ObservableObject {
    struct Proposal:Identifiable,Equatable {
        let id:UUID
        let text:String
        let voiceConfirmable:Bool
    }
    @Published private(set) var proposal:Proposal?
    @Published private(set) var status=""
    @Published private(set) var submitting=false
    @Published private(set) var editorOpen=false
    private let model:AppModel
    private let server:String
    private let owner:String?
    private let target:String?
    private var submitted=Set<String>()
    private var closed=false
    init(model:AppModel,target:String?) {
        self.model=model;self.target=target;server=model.serverURL;owner=model.cookie
    }
    var permitted:Bool {
        guard !closed,let target,!target.isEmpty,let owner,!owner.isEmpty else {return false}
        return model.authenticated && !model.locked && model.serverURL==server &&
            model.cookie==owner && model.dotSessionId==target &&
            model.chatPrivacyPermits("hermes",target) && !model.chatPrivacyProtected("hermes",target)
    }
    var canSubmit:Bool {permitted && !submitting && !model.dotPreparing && !model.dotStreaming}
    var destination:String {target == nil ? "未建立 Dot 文字会话":"原 Dot 文字会话"}
    @discardableResult func propose(_ text:String,voiceConfirmable:Bool=false)->Bool {
        guard !closed else{return false}
        let clean=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !clean.isEmpty,clean.count<=4000 else {return false}
        if let proposal,proposal.text==clean {return true}
        guard proposal==nil else {status="已有待确认草稿；请先确认或取消。";return false}
        proposal=Proposal(id:UUID(),text:clean,voiceConfirmable:voiceConfirmable)
        status="后台任务草稿待确认"
        return true
    }
    func replaceDraft(_ text:String) {
        let clean=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !closed,!clean.isEmpty,clean.count<=4000 else {return}
        if proposal?.text != clean {proposal=Proposal(id:UUID(),text:clean,voiceConfirmable:false)}
    }
    func discard(){proposal=nil;status=""}
    func closeDraft(){proposal=nil;closed=true;editorOpen=false}
    func reopenDraft(){closed=false}
    func editor(_ open:Bool){editorOpen=open}
    func submitCurrent(){
        guard !editorOpen,let proposal,proposal.voiceConfirmable else {status="该草稿需先校对文字，未派发。";return}
        submit(proposal.id)
    }
    func submit(_ id:UUID) {
        guard let item=proposal,item.id==id,canSubmit,let target,let owner else {
            status="原文字会话或授权未就绪；尚未派发。";return
        }
        guard !submitted.contains(item.text) else {status="这段任务已确认提交过；请到文字会话核对，不重复派发。";return}
        submitted.insert(item.text)
        submitting=true;proposal=nil
        status="正在向原文字会话提交，等待回执"
        let app=model,server=self.server
        // This Task belongs to the explicitly confirmed text request. Ending
        // the call only removes proposals; it cannot cancel this task.
        Task { [weak self,app] in
            defer {self?.submitting=false}
            guard app.authenticated,!app.locked,app.cookie==owner,app.serverURL==server,
                  app.dotSessionId==target,app.chatPrivacyPermits("hermes",target),
                  !app.chatPrivacyProtected("hermes",target),!app.dotPreparing,!app.dotStreaming else {
                self?.status="会话状态变化，本次未派发；请回原文字会话核对。"
                return
            }
            await app.sendDot(item.text,requestID:item.id,consumeComposer:false)
            guard app.authenticated,app.cookie==owner,app.serverURL==server,
                  app.dotSessionId==target,app.chatPrivacyPermits("hermes",target) else {return}
            if app.dotRun==item.id && app.dotCompletionStamp != nil && app.dotError==nil {
                self?.status="后台回复已写入原文字会话"
            } else {
                self?.status="任务结果待核对；请查看原文字会话，不自动重试。"
            }
        }
    }
}

struct VoiceAgentHandoffPanel:View {
    @ObservedObject var handoff:VoiceAgentHandoff
    var offerLast:(()->Void)?=nil
    var continueAsChat:(()->Void)?=nil
    @Environment(\.dismiss) private var dismiss
    @State private var text=""
    @State private var confirmID:UUID?
    @State private var confirm=false
    var body:some View {
        NavigationStack {
            Form {
                Section("交给后台") {
                    Text(handoff.destination).font(.headline)
                    Text("确认后将校对的文字送进 Dot 原有执行会话，使用该智能体现有权限；可能调用已授权的工具或产生用量。语音通话继续，不会自动重发。结果以原文字会话和真实回执为准。").font(.footnote)
                    if let offerLast {
                        Button("取最近说的话（需校对）"){offerLast();text=handoff.proposal?.text ?? text}
                    }
                    TextField("要交给后台的任务",text:$text,axis:.vertical).lineLimit(3...7)
                    Button("核对并确认") {
                        handoff.replaceDraft(text)
                        confirmID=handoff.proposal?.id;confirm=confirmID != nil
                    }.disabled(!handoff.canSubmit || text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || text.count>4000)
                    if let continueAsChat,handoff.proposal != nil {
                        Button("不要派单，继续纯聊"){continueAsChat();dismiss()}
                    }
                    Button("取消草稿",role:.cancel){handoff.discard();text="";dismiss()}
                    if !handoff.permitted {Text("原 Dot 文字会话未建立、已切换或未授权，请回文字页核对。").font(.footnote)}
                    if !handoff.status.isEmpty {Text(handoff.status).font(.footnote)}
                }
            }.navigationTitle("后台任务")
                .toolbar {ToolbarItem(placement:.confirmationAction){Button("关闭"){dismiss()}}}
                .onAppear {handoff.editor(true);text=handoff.proposal?.text ?? ""}
                .onDisappear {handoff.editor(false)}
                .confirmationDialog("确定送到原 Dot 文字会话？",isPresented:$confirm,titleVisibility:.visible) {
                    Button("确认发送") {if let confirmID {handoff.submit(confirmID)};confirmID=nil;dismiss()}
                    Button("取消",role:.cancel){confirmID=nil}
                } message:{Text(handoff.proposal?.text ?? "草稿已取消")}
        }
    }
}
#endif
