import Foundation
import SwiftUI

/// Three separately verified facts; a local request is not server acceptance,
/// and a server reservation is not proof the model has started consuming it.
public struct NexusDeliveryEvidence: Codable, Equatable {
    public let requestID: String
    public var initiated: Bool
    public var accepted: Bool
    public var consumed: Bool
    public init(requestID:String,initiated:Bool=true,accepted:Bool=false,consumed:Bool=false) {
        self.requestID=requestID; self.initiated=initiated
        self.accepted=accepted; self.consumed=consumed
    }
    func sameRequest(_ other:String) -> Bool {
        if let a=UUID(uuidString:requestID),let b=UUID(uuidString:other){return a==b}
        return requestID==other
    }
    mutating func merge(_ other:Self) {
        guard sameRequest(other.requestID) else {return}
        initiated = initiated || other.initiated
        accepted = accepted || other.accepted
        consumed = consumed || other.consumed
    }
}
extension Array where Element == ChatMessage {
    mutating func noteConsumed(_ requestID:String) {
        guard let index=lastIndex(where:{$0.role=="user" && $0.delivery?.sameRequest(requestID)==true}) else {return}
        self[index].delivery?.consumed=true
    }
    mutating func noteAccepted(_ evidence:NexusDeliveryEvidence) {
        guard let index=lastIndex(where:{$0.role=="user" && $0.delivery?.sameRequest(evidence.requestID)==true}) else {return}
        self[index].delivery?.merge(evidence)
    }
}
struct NexusTurnStatusWire: Decodable {
    var status:String?
    var gateway_state:String?
    var request_id:String?
    var session_id:String?
    var terminal:Bool?
    func evidence(requestID:String,session:String,provider:Bool)->NexusDeliveryEvidence? {
        // Legacy agent receipt endpoints bind the return to the exact GET path.
        // Provider responses explicitly include both IDs, and must match.
        if let request_id,!NexusDeliveryEvidence(requestID:requestID).sameRequest(request_id){return nil}
        if let session_id,session_id != session {return nil}
        if provider && (request_id==nil || session_id==nil){return nil}
        let s=provider ? gateway_state : status
        guard let s else{return nil}
        let accepted:Bool
        if provider {accepted=["running","stopping","gateway_stopped","gateway_closed","completed"].contains(s)}
        else {accepted=["accepted","running","completed","cancelled","error","unknown","stop_pending","stop_acknowledged","stop_failed"].contains(s)}
        // No gateway lifecycle status alone proves consumption. Exact live
        // delta/tool evidence or a correlated actual assistant message does.
        return NexusDeliveryEvidence(requestID:requestID,initiated:true,accepted:accepted)
    }
}
struct NexusReceiptContext: Equatable {
    let scope:String             // privacy scope (hermes, dsh, provider:<id>)
    let session:String
    let provider:Bool
    var privacySession:String?=nil
    var endpoint:String {
        let sid=pathSegment(session)
        if provider {return "api/chat/sessions/"+sid+"/turn-status"}
        return "api/agents/"+pathSegment(scope)+"/sessions/"+sid+"/turn-status"
    }
}
func pathSegment(_ value:String)->String {
    value.addingPercentEncoding(withAllowedCharacters:CharacterSet(charactersIn:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? ""
}
@MainActor struct NexusDeliveryReceiptRow:View {
    let evidence:NexusDeliveryEvidence?
    let model:AppModel?
    let context:NexusReceiptContext?
    let live:Bool
    let confirmedReply:Bool
    var onReceipt:((NexusDeliveryEvidence)->Void)?=nil
    @Environment(\.scenePhase) private var scene
    @ObservedObject private var privacy=NexusChatPrivacy.shared
    @State private var observed:NexusDeliveryEvidence?
    @State private var checking=false
    @State private var cycle=0
    private var identity:String {
        let owner=model.flatMap {NexusTaskEventCursor.scope(server:$0.serverURL,cookie:$0.cookie)} ?? ""
        let fields:[String]=[owner,context?.scope ?? "",context?.session ?? "",evidence?.requestID ?? "",
                             String(privacy.policy.epoch),String(scene == .active),String(cycle),String(live)]
        return fields.joined(separator:"|")
    }
    private var effective:NexusDeliveryEvidence? {
        guard var value=evidence else{return nil}
        if let observed {value.merge(observed)}
        if confirmedReply {value.consumed=true}
        return value
    }
    var body:some View {
        HStack(spacing:8) {
            if let confirmed=effective {
                if confirmed.consumed { fact("已读",known:true,symbol:"checkmark.circle.fill") }
                else if confirmed.accepted { fact("已送达",known:true,symbol:"checkmark") }
                else if confirmed.initiated { fact("已发送",known:true,symbol:"paperplane") }
            }
            if live,model != nil,context != nil,evidence != nil,effective?.accepted != true,effective?.consumed != true {
                Button {cycle += 1} label:{Image(systemName:"arrow.clockwise").font(.caption2).padding(6)}
                    .disabled(checking).accessibilityLabel("重新核对本条服务器回执")
            }
        }
        .font(.caption2).foregroundStyle(.secondary)
        .task(id:identity) { observed=nil; await verify() }
        .accessibilityIdentifier("chat.deliveryReceipt")
    }
    private func fact(_ title:String,known:Bool,symbol:String)->some View {
        Label(known ? title : title+"未确认",systemImage:known ? symbol : "circle.dashed")
            .foregroundStyle(known ? Color.primary.opacity(0.72):Color.secondary)
    }
    private func verify() async {
        guard let model,let context,let evidence,live,!evidence.accepted else{return}
        guard !evidence.requestID.isEmpty else {return}
        let bound=model.client
        let server=model.serverURL
        let owner=model.cookie
        func permitted()->Bool {
            !Task.isCancelled && scene == .active && model.authenticated && !model.locked && model.serverURL==server &&
                model.cookie==owner && model.chatPrivacyPermits(context.scope,context.privacySession ?? context.session)
        }
        guard permitted() else{observed=nil;return}
        checking=true;defer{checking=false}
        for attempt in 0..<5 {
            guard permitted() else{return}
            if attempt>0 {try? await Task.sleep(nanoseconds:UInt64(attempt)*1_000_000_000)}
            guard permitted() else{return}
            do {
                let target=context.endpoint+"?request_id="+pathSegment(evidence.requestID)
                let (bytes,_)=try await bound.raw(target,timeout:3)
                let wire=try JSONDecoder().decode(NexusTurnStatusWire.self,from:bytes)
                guard permitted(),let result=wire.evidence(requestID:evidence.requestID,session:context.session,provider:context.provider) else{return}
                if var prior=observed,prior.sameRequest(result.requestID){prior.merge(result);observed=prior}
                else {observed=result}
                if result.accepted { onReceipt?(result);return }
            } catch {
                if !permitted(){return}
            }
        }
    }
}

/// One persistent live response slot. Pulse has no fabricated progress count
/// or fabricated "thinking" content; the same bubble grows into streamed text.
struct NexusGrowingReply:View {
    let text:String
    let status:String
    let active:Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.nexusChatGeometry) private var geometry
    @AppStorage("nexus.reduceMotion") private var reduceApp=false
    private var motion:Bool {active && !reduce && !reduceApp}
    private var label:String {status.isEmpty ? "等待回复…":status}
    var body:some View {
        Group {
            if let geometry {liveContent.nexusDotMessageSurface(user:false,geometry:geometry)}
            else if text.isEmpty {liveContent.padding(12).background(.thinMaterial,in:RoundedRectangle(cornerRadius:20,style:.continuous))}
            else {liveContent}
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .animation(motion ? .spring(response:0.3,dampingFraction:0.88):nil,value:text.isEmpty)
        .accessibilityIdentifier("chat.liveStatus")
    }
    private var liveContent:some View {
        VStack(alignment:.leading,spacing:8) {
            if text.isEmpty {
                VStack(alignment:.leading,spacing:7) {
                    dots
                    Text(label).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }.accessibilityLabel(label)
            } else {
                MarkdownText(text)
                if !status.isEmpty {Text(status).font(.caption).foregroundStyle(.secondary)}
            }
        }
    }
    @ViewBuilder private var dots:some View {
        if motion {
            TimelineView(.animation(minimumInterval:0.09)) { time in
                let phase=time.date.timeIntervalSinceReferenceDate*5
                HStack(spacing:5) {
                    ForEach(0..<3){i in
                        let pulse=(sin(phase-Double(i)*1.2)+1)/2
                        Circle().fill(Color.secondary).frame(width:7,height:7)
                            .opacity(0.3+pulse*0.7).scaleEffect(CGFloat(0.85+pulse*0.25))
                    }
                }
            }.accessibilityHidden(true)
        } else {
            HStack(spacing:5){ForEach(0..<3){_ in Circle().fill(Color.secondary).frame(width:7,height:7)}}
                .accessibilityHidden(true)
        }
    }
}
