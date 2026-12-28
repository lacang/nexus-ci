import Foundation
import SwiftUI

struct NexusWorkbenchAgent: Decodable, Identifiable {
    let id:String, kind:String, name:String, status:String?, source:String?, status_known:Bool?, device_id:String?
    let capabilities:[String:Bool]?
    let reason:String?
    func permits(_ operation:String)->Bool {capabilities?[operation] == true}
    var statusLabel:String {status_known == true ? NexusWorkbenchStatus.label(status) : "状态未知"}
}
enum NexusWorkbenchStatus {
    static func label(_ raw:String?)->String {
        switch raw?.lowercased() {
        case "running","active","streaming","working":return "运行中"
        case "queued","pending":return "排队中"
        case "awaiting_approval","needs_approval","waiting_approval","blocked":return "等待处理"
        case "completed","complete","done","succeeded":return "已完成"
        case "idle","ready":return "空闲"
        case "online","connected":return "在线"
        case "offline","disconnected":return "离线"
        case "failed","error":return "失败"
        case "cancelled","canceled","stopped":return "已停止"
        default:return "状态未知"
        }
    }
}
struct NexusWorkbenchSession: Decodable, Identifiable {
    let id:String, title:String?, status:String?,status_known:Bool?,updated_at:JSONValue?,created_at:JSONValue?,task_id:String?
    let project_id:String?, project_title:String?, internal_session:Bool?
    var statusLabel:String {status_known == true ? NexusWorkbenchStatus.label(status) : "状态未知"}
    var displayTitle:String {NexusWorkbenchDate.displayTitle(title)}
}
struct NexusWorkbenchEvent: Decodable,Identifiable {
    let seq:Int?, type:String, ts:JSONValue?, data:JSONValue?
    var id:Int {seq ?? 0}
    var title:String {
        switch type {
        case "tool_call","tool.call","tool.started","task.tool":return "工具调用"
        case "tool_result","tool.result","tool.completed":return "工具返回"
        case "task.status","task.stage":return "进度更新"
        case "task.failed","tool.failed":return "执行失败"
        case "task.cancelled","task.stop_requested":return "停止请求"
        case "task.started","session.started","task.created":return "开始执行"
        case "task.completed","session.completed":return "执行结束"
        case "message","assistant.message","user.message","assistant.delta":return "对话"
        case "approval.request","approval.requested":return "审批请求"
        default:return type
        }
    }
    var preview:String? {
        for key in ["text","summary","message","name","tool","title","detail","status"] {
            if let x=data?[key], case .string(let value)=x, !value.isEmpty {return String(value.prefix(12000))}
        }
        return nil
    }
}
struct NexusWorkbenchApproval: Decodable,Identifiable {
    let id:String,kind:String?,status:String?,source:String?,created_at:JSONValue?
    let title:String?, detail:String?, scope:JSONValue?, expires_at:JSONValue?
    let decisions:[String]?, allowed_decisions:[String]?
    var pending:Bool {["pending","requested","awaiting_approval"].contains(status?.lowercased() ?? "")}
    func permits(_ decision:String)->Bool {pending && (allowed_decisions ?? decisions ?? ["approve","reject"]).contains(decision)}
}
struct NexusWorkbenchAgentsResponse: Decodable {let agents:[NexusWorkbenchAgent]}
struct NexusWorkbenchSessionsResponse: Decodable {let sessions:[NexusWorkbenchSession];let complete:Bool?;let reason:String?}
struct NexusWorkbenchState: Decodable {let session:NexusWorkbenchSession?;let events:[NexusWorkbenchEvent];let complete:Bool?;let reason:String?;let next_after:Int?;let has_more:Bool?;let available_from:Int?;let cursor_reset:JSONValue?}
struct NexusWorkbenchMessage:Decodable {
    let id:JSONValue?,role:String?,text:String?,content:JSONValue?,created_at:JSONValue?,ts:JSONValue?
    let request_id:String?, duration_ms:Int?, scoped_id:String?, source_turn_id:String?
    let attachments:[AttachmentItem]?, unavailable_image:Bool?
    var pictures:[AttachmentItem] {(attachments ?? []).filter{$0.kind=="image"}}
    var visibleBody:String? {
        guard let body else{return nil}
        if role != "user"{return body.isEmpty ? nil:body}
        let text=NexusWorkbenchDate.withoutLegacyImageMarker(body)
        if text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{return nil}
        if (!pictures.isEmpty || unavailable_image==true) && text=="请查看图片"{return nil}
        return text
    }
    var imageUnavailable:Bool {
        pictures.isEmpty && (unavailable_image==true || (role=="user" && body.map{NexusWorkbenchDate.containsLegacyImageMarker($0)}==true))
    }
    var identity:String? { scoped_id ?? id?.stringValue }
    var stableKey:String? {identity.map{(role ?? "")+":"+$0}}
    var date:Date? { NexusWorkbenchDate.parse(ts ?? created_at) }
    var body:String? {
        if let text,!text.isEmpty{return text}
        if case .string(let s)? = content {return s}
        if let parts=content?.arrayValue{
            let visible=parts.compactMap {block -> String? in
                guard ["text","output_text","input_text"].contains(block["type"]?.stringValue ?? "") else{return nil}
                return block["text"]?.stringValue
            }.joined(separator:"\n")
            return visible.isEmpty ? nil:visible
        }
        return nil
    }
}
struct NexusWorkbenchMessagesResponse:Decodable {let messages:[NexusWorkbenchMessage];let complete:Bool?;let reason:String?}
struct NexusWorkbenchApprovalsResponse: Decodable {let requests:[NexusWorkbenchApproval];let complete:Bool?;let reason:String?}
struct NexusWorkbenchReceipt:Decodable {let accepted:Bool?;let ok:Bool?;let session:NexusWorkbenchSession?;let message:String?;let status:String?;let task_id:String?}
/// Original adapters return ISO dates, numeric seconds or epoch milliseconds.
enum NexusWorkbenchDate {
    static func parse(_ value:JSONValue?) -> Date? {
        guard let value else{return nil}
        if let raw=value.doubleValue, raw.isFinite, raw>0 {
            let seconds = raw>=100_000_000_000 ? raw/1000 : raw
            guard seconds>=946684800,seconds<=4102444800 else{return nil}
            return Date(timeIntervalSince1970:seconds)
        }
        guard case .string(let stamp)=value else{return nil}
        let fractional=ISO8601DateFormatter()
        fractional.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
        return fractional.date(from:stamp) ?? ISO8601DateFormatter().date(from:stamp)
    }
    static func format(_ date:Date,timeOnly:Bool=false,timeZone:TimeZone = .current)->String {
        let formatter=DateFormatter()
        formatter.locale=Locale(identifier:"en_US_POSIX")
        formatter.calendar=Calendar(identifier:.gregorian)
        formatter.timeZone=timeZone
        formatter.dateFormat=timeOnly ? "HH:mm" : "MM-dd HH:mm"
        return formatter.string(from:date)
    }
    static func label(_ value:JSONValue?) -> String? { parse(value).map{format($0)} }
    private static let months=["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"]
    static func displayTitle(_ title:String?)->String {
        guard let title,!title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return "未命名会话"}
        if title.hasPrefix("@image:/opt/data/cache/documents/native-inputs/") || title.hasPrefix("@image:/opt/data/cache/documents/"){return "图片会话"}
        // Normalize a generated date suffix, without changing stored or arbitrary
        // user-authored English text.
        let pattern=#"(?:\A|(?<= · )|(?<= - ))(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) ([1-9]|[12][0-9]|3[01]) (?:at )?([01][0-9]|2[0-3]):([0-5][0-9])\z"#
        guard let re=try? NSRegularExpression(pattern:pattern),
              let m=re.firstMatch(in:title,range:NSRange(title.startIndex...,in:title)),
              let full=Range(m.range,in:title),let month=Range(m.range(at:1),in:title),
              let day=Range(m.range(at:2),in:title),let hour=Range(m.range(at:3),in:title),
              let minute=Range(m.range(at:4),in:title),
              let index=months.firstIndex(of:String(title[month])),let d=Int(title[day]) else{return title}
        return title.replacingCharacters(in:full,with:String(format:"%02d-%02d",index+1,d)+" "+String(title[hour])+":"+String(title[minute]))
    }
    private static let marker=#"(?m)^@image:/opt/data/cache/documents/native-inputs/[a-f0-9]{64}/(?:img_[a-f0-9]{12,64}|api_[a-f0-9]{32})\.(?:jpg|jpeg|png|webp)[ \t]*\r?$"#
    static func containsLegacyImageMarker(_ text:String)->Bool {
        !text.contains("```") && text.range(of:marker,options:[.regularExpression,.caseInsensitive]) != nil
    }
    static func withoutLegacyImageMarker(_ text:String)->String {
        containsLegacyImageMarker(text) ? text.replacingOccurrences(of:marker,with:"",options:[.regularExpression,.caseInsensitive]).trimmingCharacters(in:.whitespacesAndNewlines):text
    }
}
struct NexusWorkbenchRow: Identifiable {
    let agent:NexusWorkbenchAgent
    let session:NexusWorkbenchSession
    var id:String { "\(agent.id.count):\(agent.id)\(session.id)" }
    var date:Date? { NexusWorkbenchDate.parse(session.updated_at ?? session.created_at) }
}
/// Preserve the upstream order on unknown timestamps instead of guessing a reverse chronology.
enum NexusWorkbenchPresentation {
    static func recent(_ rows:[NexusWorkbenchRow]) -> [NexusWorkbenchRow] {
        rows.enumerated().sorted {
            let lhs=$0.element.date ?? .distantPast, rhs=$1.element.date ?? .distantPast
            return lhs==rhs ? $0.offset<$1.offset : lhs>rhs
        }.map(\.element)
    }
    static func chronological(_ rows:[NexusWorkbenchMessage]) -> [NexusWorkbenchMessage] {
        guard rows.allSatisfy({$0.date != nil}) else{return rows}
        return rows.enumerated().sorted {
            let lhs=$0.element.date ?? .distantPast,rhs=$1.element.date ?? .distantPast
            return lhs==rhs ? $0.offset<$1.offset:lhs<rhs
        }.map(\.element)
    }
    static func timeLabel(_ ms:Int?) -> String? {
        guard let ms,ms>=0 else{return nil}
        let seconds=ms/1000
        return seconds>=60 ? "用时 \(seconds/60) 分 \(seconds%60) 秒" : "用时 \(seconds) 秒"
    }
}
/// An SSE reply can disappear only when a durable source row representing
/// THIS submission appears. No whole-conversation text deduplication.
struct NexusWorkbenchTurnFence {
    let requestID:String
    let submittedText:String
    let baseline:Set<String>
    let anchor:String?
    let baselineKnown:Bool
    var observedAssistantID:String?
    var observedAssistantScopedID:String?
    var terminal:Bool=false
    var streamClosed:Bool=false
    var terminalText:String?
    var reconciled:Bool=false
    init(requestID:String,submittedText:String,history:[NexusWorkbenchMessage],baselineKnown:Bool) {
        self.requestID=requestID;self.submittedText=submittedText
        baseline=Set(history.compactMap(\.stableKey))
        anchor=history.last?.stableKey
        self.baselineKnown=baselineKnown && history.allSatisfy{$0.stableKey != nil}
    }
    private func equal(_ a:String?,_ b:String)->Bool {
        a?.trimmingCharacters(in:.whitespacesAndNewlines)==b.trimmingCharacters(in:.whitespacesAndNewlines)
    }
    private func represents(_ row:NexusWorkbenchMessage,stream:String)->Bool {
        guard let text=row.body,!text.isEmpty else{return false}
        if terminal,let terminalText,!terminalText.isEmpty{return equal(text,terminalText)}
        return !stream.isEmpty && text.hasPrefix(stream)
    }
    private func boundUserAndFollowing(_ history:[NexusWorkbenchMessage])->(NexusWorkbenchMessage,[NexusWorkbenchMessage])? {
        let realUsers=history.filter{$0.role=="user" && $0.request_id?.lowercased()==requestID.lowercased()}
        if realUsers.count==1,let user=realUsers.first,let key=user.stableKey,let idx=history.lastIndex(where:{$0.stableKey==key}) {
            return (user,Array(history.dropFirst(idx+1).prefix(while:{$0.role != "user"})))
        }
        guard baselineKnown else{return nil}
        let suffix:[NexusWorkbenchMessage]
        if let anchor {
            guard let i=history.lastIndex(where:{$0.stableKey==anchor}) else{return nil}
            suffix=Array(history.dropFirst(i+1))
        }else {
            guard baseline.isEmpty else{return nil}
            suffix=history
        }
        guard suffix.allSatisfy({$0.stableKey != nil && !baseline.contains($0.stableKey ?? "")}) else{return nil}
        let users=suffix.indices.filter{suffix[$0].role=="user"}
        let exactUsers=users.filter{suffix[$0].request_id?.lowercased()==requestID.lowercased()}
        let matched=users.filter{equal(suffix[$0].body,submittedText)}
        let position:Int
        if exactUsers.count==1 {position=exactUsers[0]}
        else if matched.count==1,let one=matched.first,
                (users.count==1 || suffix[one].source_turn_id != nil){position=one}
        else{return nil}
        let user=suffix[position],following=suffix.dropFirst(position+1)
        if let turn=user.source_turn_id {
            return (user,following.filter{$0.role=="assistant" && $0.source_turn_id==turn})
        }
        guard users.count==1 else{return nil}
        return (user,Array(following))
    }
    func hasDurableUser(_ history:[NexusWorkbenchMessage])->Bool {boundUserAndFollowing(history) != nil}
    private func boundedCandidates(in history:[NexusWorkbenchMessage])->[NexusWorkbenchMessage] {
        (boundUserAndFollowing(history)?.1 ?? []).filter{$0.role=="assistant"}
    }
    // Resolve only a finished/closed stream to an unambiguous durable assistant row.
    // Observed scoped identity is strongest; request ID and chronological fence
    // are fallbacks. Never match an older identical answer by text alone.
    func canonical(in history:[NexusWorkbenchMessage],stream:String)->NexusWorkbenchMessage? {
        guard terminal || streamClosed else{return nil}
        let assistants=history.filter{$0.role=="assistant" && $0.stableKey != nil}
        if let scoped=observedAssistantScopedID {
            let matches=assistants.filter{$0.scoped_id==scoped && represents($0,stream:stream)}
            return matches.count==1 ? matches.first:nil
        }
        if let observed=observedAssistantID {
            let matches=assistants.filter{$0.id?.stringValue==observed && represents($0,stream:stream)}
            return matches.count==1 ? matches.first:nil
        }
        let exact=assistants.filter{$0.request_id?.lowercased()==requestID.lowercased()}
        let candidates=exact.isEmpty ? boundedCandidates(in:history):exact
        let matching=candidates.filter{represents($0,stream:stream)}
        return matching.count==1 ? matching.first:nil
    }
    func unrenderedStream(in history:[NexusWorkbenchMessage],stream:String)->String {
        if reconciled || canonical(in:history,stream:stream) != nil{return ""}
        if terminal || streamClosed {
            // If concurrent source turns make ownership ambiguous, don't paint
            // a second copy of a newly surfaced candidate. This is only a
            // presentation suppression: the unassociated receipt remains in
            // memory/diagnostics and neither durable message is deleted.
            if baselineKnown,let anchor,let i=history.lastIndex(where:{$0.stableKey==anchor}),
               history.dropFirst(i+1).contains(where:{$0.role=="assistant" && $0.stableKey != nil && !baseline.contains($0.stableKey ?? "") && represents($0,stream:stream)}) {return ""}
            if baselineKnown,anchor==nil,baseline.isEmpty,history.contains(where:{$0.role=="assistant" && $0.stableKey != nil && represents($0,stream:stream)}) {return ""}
            return stream
        }
        let exact=history.filter{$0.role=="assistant" && $0.request_id?.lowercased()==requestID.lowercased()}
        let rows=exact.isEmpty ? boundedCandidates(in:history):exact
        var result=stream
        for row in rows {
            if let body=row.body,!body.isEmpty,result.hasPrefix(body){result=String(result.dropFirst(body.count))}
        }
        return result
    }
    mutating func reconcile(_ history:[NexusWorkbenchMessage],stream:String)->Bool {
        if reconciled{return true}
        // While running, a durable commentary row must never retire the next
        // final answer just because it represents the currently received prefix.
        guard terminal || streamClosed else{return false}
        if canonical(in:history,stream:stream) != nil{reconciled=true}
        return reconciled
    }
}
struct NexusWorkbenchPendingReply:Identifiable {
    var fence:NexusWorkbenchTurnFence
    let text:String
    let receivedAt:Date
    var id:String {fence.requestID}
}
extension NexusWorkbenchPresentation {
    /// Poll responses may arrive out of order. Only stable row IDs deduplicate.
    /// Distinct identical text stays distinct; unidentified rows belong to the
    /// latest snapshot and are never duplicated into a synthetic history.
    static func mergeHistory(_ previous:[NexusWorkbenchMessage],_ incoming:[NexusWorkbenchMessage])->[NexusWorkbenchMessage] {
        guard !incoming.isEmpty else{return previous}
        var seen=Set<String>()
        var fresh=incoming.filter{row in row.stableKey.map{seen.insert($0).inserted} ?? true}
        let missing=previous.filter{row in row.stableKey.map{seen.insert($0).inserted} ?? false}
        for row in missing {
            guard let key=row.stableKey,let old=previous.firstIndex(where:{$0.stableKey==key}) else{continue}
            let following=previous.dropFirst(old+1).compactMap(\.stableKey).first{candidate in fresh.contains{$0.stableKey==candidate}}
            if let following,let i=fresh.firstIndex(where:{$0.stableKey==following}){fresh.insert(row,at:i)}
            else{fresh.append(row)}
        }
        return chronological(fresh)
    }
}
enum NexusWorkbenchContract {
    static let root="api/workbench/v1/agents"
    // Encoded path segments must never be interpreted as separators, traversal, query, or fragment.
    static func segment(_ id:String)throws->String {
        guard !id.isEmpty,id.count<=512,id != ".",id != "..",!id.contains("/"),!id.contains("\\"),!id.contains("%"),
              let path=id.addingPercentEncoding(withAllowedCharacters:CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~")) else{throw APIError.invalidResponse}
        return path
    }
    static func path(agent:String,session:String?=nil)throws->String {
        let base=root+"/"+(try segment(agent))+"/sessions"
        if let session {return base+"/"+(try segment(session))}
        return base
    }
    static func approvalHasExplicitScope(_ request:NexusWorkbenchApproval)->Bool {
        guard let scope=request.scope else{return false}
        switch scope {case .null:return false;case .string(let x):return !x.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty;case .object(let x):return !x.isEmpty;case .array(let x):return !x.isEmpty;default:return false}
    }
    static func approvedCapability(_ operation:String,agent:NexusWorkbenchAgent)->Bool {
        agent.status_known != false && agent.permits(operation)
    }
}
@MainActor final class NexusWorkbenchModel:ObservableObject {
    @Published private(set) var agents=[NexusWorkbenchAgent]()
    @Published private(set) var sessions=[NexusWorkbenchSession]()
    @Published private(set) var sessionInventory:[String:[NexusWorkbenchSession]]=[:]
    @Published private(set) var listErrors:[String:String]=[:]
    @Published private(set) var fetchingInventory=false
    @Published private(set) var pinIDs:[String]=[]
    private var inventoryEpoch=UUID()
    private var pinOwner:String?
    private var pinKey:String? { pinOwner.map {"nexus.workbench.pins.v1."+$0} }
    func rows(_ filter:String?) -> [NexusWorkbenchRow] {
        let rows=agents.filter {filter == nil || $0.id==filter}.flatMap {a in
            (sessionInventory[a.id] ?? []).map {NexusWorkbenchRow(agent:a,session:$0)}
        }
        return NexusWorkbenchPresentation.recent(rows)
    }
    func isPinned(_ row:NexusWorkbenchRow)->Bool {pinIDs.contains(row.id)}
    func pinned(_ rows:[NexusWorkbenchRow])->[NexusWorkbenchRow] {
        pinIDs.compactMap {id in rows.first{$0.id==id}}
    }
    func togglePin(_ row:NexusWorkbenchRow, root:AppModel) {
        guard let saved=scope(root),visible(root,agent:row.agent.id,session:row.session.id) else{return}
        loadPins(saved)
        if let i=pinIDs.firstIndex(of:row.id) {pinIDs.remove(at:i)}
        else {pinIDs.insert(row.id,at:0)}
        if let key=pinKey {UserDefaults.standard.set(pinIDs,forKey:key)}
    }
    private func loadPins(_ owner:String) {
        guard owner != pinOwner else{return}
        pinOwner=owner
        pinIDs=pinKey.flatMap{UserDefaults.standard.stringArray(forKey:$0)} ?? []
    }
    func refreshInventory(_ root:AppModel) async {
        guard let saved=scope(root),!fetchingInventory else{return}
        loadPins(saved)
        let token=UUID();inventoryEpoch=token;fetchingInventory=true
        defer {if inventoryEpoch==token {fetchingInventory=false}}
        for a in agents where a.permits("list_sessions") {
            guard inventoryEpoch==token,scope(root)==saved,!Task.isCancelled else{return}
            do {
                let p=try NexusWorkbenchContract.path(agent:a.id)
                let r=try await root.client.decode(NexusWorkbenchSessionsResponse.self,path:p+"?limit=100")
                guard inventoryEpoch==token,scope(root)==saved,!Task.isCancelled else{return}
                var seen=Set<String>()
                sessionInventory[a.id]=r.sessions.filter{seen.insert($0.id).inserted}
                listErrors[a.id]=nil
            }catch{
                if inventoryEpoch==token,scope(root)==saved,!Task.isCancelled {listErrors[a.id]="暂时不能读取，保留上次记录"}
            }
        }
    }
    @Published private(set) var state:NexusWorkbenchState?
    @Published private(set) var approvals=[NexusWorkbenchApproval]()
    @Published private(set) var messages=[NexusWorkbenchMessage]()
    @Published private(set) var historyNote:String?
    @Published private(set) var events=[NexusWorkbenchEvent]()
    @Published private(set) var eventNote:String?
    private var after=0
    @Published var notice:String?
    @Published var activeAgent:String?
    @Published var activeSession:String?
    @Published private(set) var loading=false
    @Published private(set) var writing=false
    @Published private(set) var stopping=false
    @Published private(set) var streamedText=""
    @Published private(set) var pendingReplies=[NexusWorkbenchPendingReply]()
    @Published private(set) var turnIssue:String?
    private var turnFence:NexusWorkbenchTurnFence?
    @Published private(set) var composerEpoch=UUID()
    var visibleStreamText:String {turnFence?.unrenderedStream(in:messages,stream:streamedText) ?? streamedText}
    var visiblePendingReplies:[NexusWorkbenchPendingReply] {pendingReplies.filter{!$0.fence.unrenderedStream(in:messages,stream:$0.text).isEmpty}}
    var pendingQuestion:String? {
        guard let f=turnFence,!f.hasDurableUser(messages),writing || !streamedText.isEmpty else{return nil}
        return f.submittedText
    }
    private func retireTranscript() {
        turnFence=nil;pendingReplies=[];turnIssue=nil;composerEpoch=UUID();draftPhotos=[];pendingPhotos=[]
    }
    private func reconcileTranscript() {
        if var current=turnFence,!streamedText.isEmpty {
            if current.reconcile(messages,stream:streamedText){streamedText=""}
            turnFence=current
        }
        if turnFence?.hasDurableUser(messages)==true{pendingPhotos=[]}
        pendingReplies=pendingReplies.compactMap{old in
            var next=old
            return next.fence.reconcile(messages,stream:next.text) ? nil:next
        }
    }
    private func acceptHistory(_ rows:[NexusWorkbenchMessage]) {
        messages=NexusWorkbenchPresentation.mergeHistory(messages,rows)
        reconcileTranscript()
    }
    private func beginTurn(_ request:String,text:String,photos:[NexusWorkbenchPhoto],baseline:[NexusWorkbenchMessage]?,known:Bool) {
        if let old=turnFence,!old.reconciled,!streamedText.isEmpty {
            pendingReplies.append(NexusWorkbenchPendingReply(fence:old,text:streamedText,receivedAt:Date()))
        }
        streamedText="";streamStage="";turnIssue=nil;composerEpoch=UUID();pendingPhotos=photos
        turnFence=NexusWorkbenchTurnFence(requestID:request,submittedText:text,history:baseline ?? messages,baselineKnown:known)
    }
    @Published private(set) var streamStage=""
    @Published private(set) var taskID:String?
    @Published private(set) var requestID:String?
    @Published private(set) var listNote:String?
    @Published private(set) var approvalNote:String?
    @Published var draft=""
    @Published var draftPhotos:[NexusWorkbenchPhoto]=[]
    @Published private(set) var pendingPhotos:[NexusWorkbenchPhoto]=[]
    private var epoch=UUID()
    private var busyEpoch:UUID?
    private var stateEpoch:UUID?
    var agent:NexusWorkbenchAgent?{agents.first{$0.id==activeAgent}}
    func reset() {
        retireTranscript();epoch=UUID();busyEpoch=nil;stateEpoch=nil;loading=false;writing=false;stopping=false;streamedText="";streamStage="";taskID=nil;requestID=nil
        inventoryEpoch=UUID();fetchingInventory=false;sessionInventory=[:];listErrors=[:];pinOwner=nil;pinIDs=[]
        agents=[];sessions=[];state=nil;events=[];after=0;eventNote=nil;messages=[];historyNote=nil;approvals=[];notice=nil;activeAgent=nil;activeSession=nil;draft="";listNote=nil;approvalNote=nil
    }
    func selectAgent(_ id:String?) {
        guard activeAgent != id else{return}
        retireTranscript();epoch=UUID();busyEpoch=nil;stateEpoch=nil;loading=false;writing=false;stopping=false;streamedText="";streamStage="";taskID=nil;requestID=nil
        activeAgent=id;activeSession=nil;sessions=id.flatMap{sessionInventory[$0]} ?? [];approvals=[];state=nil;events=[];after=0;eventNote=nil;messages=[];historyNote=nil;draft="";notice=nil;listNote=nil;approvalNote=nil
    }
    func selectSession(_ id:String?) {
        guard activeSession != id else{return}
        retireTranscript();epoch=UUID();busyEpoch=nil;stateEpoch=nil;loading=false;writing=false;stopping=false;streamedText="";streamStage="";taskID=nil;requestID=nil
        activeSession=id;state=nil;events=[];after=0;eventNote=nil;messages=[];historyNote=nil;approvals=[];notice=nil;draft="";approvalNote=nil
    }
    private func scope(_ root:AppModel)->String? {
        guard root.authenticated,!root.locked, let cookie=root.cookie,!cookie.isEmpty else{return nil}
        return NexusTaskEventCursor.scope(server:root.serverURL,cookie:cookie)
    }
    func visible(_ root:AppModel,agent:String,session:String)->Bool {
        let aliases = ["dsh-mac","dshmac"].contains(agent) ? ["dsh-mac","dshmac"] : [agent]
        return aliases.allSatisfy{root.chatPrivacyPermits($0,session)}
    }
    private func valid(_ root:AppModel,_ saved:String,_ e:UUID)->Bool {epoch==e && scope(root)==saved && !Task.isCancelled}
    func refreshAgents(_ root:AppModel) async {
        guard let saved=scope(root) else{return}
        let token=epoch
        do {
            let r=try await root.client.decode(NexusWorkbenchAgentsResponse.self,path:NexusWorkbenchContract.root)
            guard valid(root,saved,token) else{return}
            var seen=Set<String>()
            agents=r.agents.filter{seen.insert($0.id).inserted}
            loadPins(saved)
            if let selected=activeAgent,!agents.contains(where:{$0.id==selected}) {retireTranscript();activeAgent=nil;sessions=[];activeSession=nil;state=nil;events=[];after=0;eventNote=nil;messages=[];historyNote=nil;approvals=[]}
            notice=nil
        }catch {
            guard valid(root,saved,token) else{return}
            retireTranscript();agents=[];sessions=[];activeSession=nil;activeAgent=nil;state=nil;events=[];after=0;eventNote=nil;messages=[];historyNote=nil;approvals=[];notice="暂时无法读取工作台，请刷新。"
        }
    }
    func refreshSessions(_ root:AppModel) async {
        guard let a=agent,a.permits("list_sessions"),let saved=scope(root),!loading else{return}
        let token=epoch;loading=true;busyEpoch=token
        defer{if busyEpoch==token{loading=false;busyEpoch=nil}}
        do {
            let p=try NexusWorkbenchContract.path(agent:a.id)
            let r=try await root.client.decode(NexusWorkbenchSessionsResponse.self,path:p+"?limit=60")
            guard valid(root,saved,token) else{return}
            var seen=Set<String>();sessions=r.sessions.filter{seen.insert($0.id).inserted};sessionInventory[a.id]=sessions;listErrors[a.id]=nil
            listNote=r.complete == true ? nil : (r.reason ?? "这里只显示服务端已提供的会话，不代表完整历史。")
        }catch{
            if valid(root,saved,token){listNote="暂时不能读取会话，保留上次记录";listErrors[a.id]=listNote}
        }
    }
    func refreshState(_ root:AppModel) async {
        guard let a=agent,let sid=activeSession,visible(root,agent:a.id,session:sid),let saved=scope(root),stateEpoch==nil else{return}
        let token=epoch;stateEpoch=token
        defer {if stateEpoch==token {stateEpoch=nil}}
        do {
            let path=try NexusWorkbenchContract.path(agent:a.id,session:sid)
            let suffix = taskID.flatMap{try? NexusWorkbenchContract.segment($0)}.map{"&task_id="+$0} ?? ""
            let r=try await root.client.decode(NexusWorkbenchState.self,path:path+"/state?after="+String(after)+"&limit=200"+suffix)
            guard valid(root,saved,token),visible(root,agent:a.id,session:sid) else{return}
            state=r
            let reset = r.cursor_reset.map { value -> Bool in
                if value == .null || value == .bool(false) {return false}
                return true
            } ?? false
            if reset {
                events=[];after=max(0,(r.available_from ?? 1)-1)
                eventNote="上游历史游标变化；轨迹重新同步。"
            } else {
                var known=Set(events.compactMap(\.seq))
                for item in r.events {
                    if let seq=item.seq,seq>0,known.insert(seq).inserted {events.append(item)}
                }
                events.sort{$0.id<$1.id}
                after=max(after,r.next_after ?? r.events.compactMap(\.seq).max() ?? after)
                if events.count>5000 {events=Array(events.suffix(5000));eventNote="内存仅保留最近 5000 条已读取轨迹。"}
                else if r.has_more==true {eventNote="还有较早批次后的轨迹，正在继续读取。"}
                else {eventNote=nil}
            }
            if let id=r.session?.task_id {taskID=id}
            if a.permits("read_messages") {
                do {
                    let h=try await root.client.decode(NexusWorkbenchMessagesResponse.self,path:path+"/messages")
                    guard valid(root,saved,token),visible(root,agent:a.id,session:sid) else{return}
                    acceptHistory(h.messages);historyNote=h.complete==true ? nil : h.reason ?? "只显示上游提供的历史范围。"
                }catch{if valid(root,saved,token){historyNote="历史暂不可读取；保留本会话上次记录。"}}
            }else{messages=[];historyNote="此连接器未开放原生消息历史。"}
            if a.permits("approval_request") {
                do {
                    let approvalsResult=try await root.client.decode(NexusWorkbenchApprovalsResponse.self,path:path+"/approvals")
                    guard valid(root,saved,token),visible(root,agent:a.id,session:sid) else{return}
                    var ids=Set<String>();approvals=approvalsResult.requests.filter{ids.insert($0.id).inserted}
                    approvalNote=approvalsResult.complete == true ? nil : approvalsResult.reason ?? "审批读取不完整"
                }catch{guard valid(root,saved,token) else{return};approvals=[];approvalNote=error.localizedDescription}
            }else{approvals=[];approvalNote="此智能体未接入原生审批接口。"}
        }catch{if valid(root,saved,token){notice="无法核对当前执行状态，请刷新。"}}
    }
    func startNewTask(_ root:AppModel, agent:String, text:String,photos:[NexusWorkbenchPhoto]=[]) async {
        let trimmed=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (!trimmed.isEmpty || !photos.isEmpty),trimmed.count<=20_000,activeSession==nil,!writing,
              let selected=agents.first(where:{$0.id==agent}),selected.permits("create_session"),selected.permits("continue_session"),
              photos.isEmpty || selected.permits("image_input") else{return}
        selectAgent(agent)
        let before=scope(root)
        let sensitive = #"(?i)(password|密码|密钥|secret|api[_ -]?key|token)\s*[:=]|\b(?:sk-|ghp_|github_pat_)\S+"#
        let title = trimmed.isEmpty && !photos.isEmpty ? "图片会话" : trimmed.range(of:sensitive,options:.regularExpression)==nil ? String(trimmed.split(separator:"\n").first?.prefix(60) ?? "新任务"):"新任务"
        await write(root,operation:"create_session",title:title)
        guard before != nil,before==scope(root),activeAgent==agent,activeSession != nil,!Task.isCancelled else{return}
        draft=trimmed;draftPhotos=photos
        await write(root,operation:"continue_session")
    }
    func write(_ root:AppModel,operation:String,approval:NexusWorkbenchApproval?=nil,decision:String?=nil,title:String?=nil) async {
        guard let a=agent,a.permits(operation),let saved=scope(root),((operation=="stop_session") ? !stopping : !writing),let csrf=root.csrf,!csrf.isEmpty,root.client.baseURL.scheme=="https" else{
            notice="该操作需要已连接的 HTTPS 环境、当前会话与明确后端能力。";return
        }
        let token=epoch,sid=activeSession,client=root.client
        if let sid,!visible(root,agent:a.id,session:sid){return}
        if operation=="stop_session" {stopping=true} else {writing=true}
        defer{if valid(root,saved,token){if operation=="stop_session" {stopping=false}else{writing=false}}}
        var submittedText:String?
        var submittedPhotos:[NexusWorkbenchPhoto]=[]
        do{
            let path:String,payload:[String:Any]
            switch operation{
            case "create_session":
                path=try NexusWorkbenchContract.path(agent:a.id);payload=["title":title ?? "新会话"]
            case "continue_session":
                guard let sid else{return};let text=draft.trimmingCharacters(in:.whitespacesAndNewlines)
                let photos=draftPhotos
                guard (!text.isEmpty || !photos.isEmpty),text.count<=20000,photos.count<=4,photos.isEmpty || a.permits("image_input") else{return}
                path=try NexusWorkbenchContract.path(agent:a.id,session:sid)+"/continue"
                let request=UUID().uuidString;requestID=request
                var outgoing:[String:Any]=["text":text,"request_id":request]
                if !photos.isEmpty{
                    outgoing["images"]=photos.enumerated().map { index,photo in
                        ["data":photo.data.base64EncodedString(),"mediaType":"image/jpeg","name":"image-\(index+1).jpg"]
                    }
                    outgoing["retain_history_images"]=true
                }
                payload=outgoing;submittedText=draft;submittedPhotos=photos
                var baseline:[NexusWorkbenchMessage]?;var baselineKnown=false
                if a.permits("read_messages") {
                    do {
                        let path=try NexusWorkbenchContract.path(agent:a.id,session:sid)+"/messages"
                        let current=try await client.decode(NexusWorkbenchMessagesResponse.self,path:path)
                        guard valid(root,saved,token),visible(root,agent:a.id,session:sid) else{return}
                        baseline=NexusWorkbenchPresentation.chronological(current.messages)
                        baselineKnown=true;acceptHistory(current.messages)
                    }catch{if !valid(root,saved,token){return}}
                }
                beginTurn(request,text:text.isEmpty ? "请查看图片":text,photos:photos,baseline:baseline,known:baselineKnown)
            case "stop_session":
                guard let sid else{return};path=try NexusWorkbenchContract.path(agent:a.id,session:sid)+"/stop"
                if a.id=="dsh-mac" {guard let taskID else{notice="未核到本会话对应的 Mac 任务编号，无法停止。";return};payload=["task_id":taskID]}else{payload=[:]}
            case "approval_submit":
                guard let sid,let approval,let decision,
                      approvals.contains(where:{$0.id==approval.id && $0.permits(decision)}),["approve","reject"].contains(decision),(decision=="reject" || NexusWorkbenchContract.approvalHasExplicitScope(approval)) else{return}
                path=try NexusWorkbenchContract.path(agent:a.id,session:sid)+"/approvals/"+NexusWorkbenchContract.segment(approval.id)
                payload=["decision":decision]
            default:return
            }
            let body=try JSONSerialization.data(withJSONObject:payload)
            if operation=="continue_session",["hermes","dsh","codex"].contains(a.id) {
                streamStage="等待回复"
                var terminal=false,received=false,reportedError=false
                try await root.streamSSE(path:path,body:body,boundClient:client){event in
                    guard self.valid(root,saved,token),sid.map({self.visible(root,agent:a.id,session:$0)}) ?? false else{return}
                    received=true
                    if ["meta","delta","done"].contains(event.type),let text=submittedText{
                        if self.draft==text {self.draft=""}
                        let ids=Set(submittedPhotos.map(\.id));self.draftPhotos.removeAll{ids.contains($0.id)}
                    }
                    switch event.type {
                    case "delta":
                        if event.reasoning != true,self.turnFence?.reconciled != true,self.streamedText.count<100000 {self.streamedText += event.text ?? ""}
                    case "tool","tool_call","tool_result":
                        self.streamStage=event.phase=="started" ? "正在执行工具":"正在整理工具结果"
                    case "status": self.streamStage="正在处理"
                    case "done":
                        terminal=true
                        let final=event.text ?? event.messageText
                        self.turnFence?.terminal=true
                        self.turnFence?.streamClosed=true
                        self.turnFence?.terminalText=final
                        self.turnFence?.observedAssistantScopedID=event.data?["assistant_scoped_id"]?.stringValue
                        self.turnFence?.observedAssistantID=event.data?["assistant_message_id"]?.stringValue
                        if self.turnFence?.reconciled != true,let final,!final.isEmpty {self.streamedText=final}
                        self.streamStage=""
                        self.reconcileTranscript()
                    case "error":
                        reportedError=true
                        self.streamStage="";self.turnIssue="回复失败，可查看会话记录。"
                    default:break
                    }
                }
                guard valid(root,saved,token) else{return}
                if received,let text=submittedText{
                    if draft==text{draft=""}
                    let ids=Set(submittedPhotos.map(\.id));draftPhotos.removeAll{ids.contains($0.id)}
                }
                notice=nil;streamStage="";turnFence?.streamClosed=true;reconcileTranscript()
                if !terminal && !reportedError {turnIssue="回复中断，可刷新记录，请勿直接重复发送。"}
                writing=false;await refreshState(root);return
            }
            let request=client.makeRequest(path,method:"POST",body:body,timeout:60)
            let (data,response)=try await APIClient.plainSession.data(for:request,delegate:NexusWorkbenchNoRedirect())
            guard let resp=response as? HTTPURLResponse,resp.url==request.url else{throw APIError.invalidResponse}
            guard (200..<300).contains(resp.statusCode) else{throw APIError.http(resp.statusCode,APIClient.errorMessage(data,status:resp.statusCode))}
            guard valid(root,saved,token),sid.map({visible(root,agent:a.id,session:$0)}) ?? true else{return}
            if let receipt=try? JSONDecoder().decode(NexusWorkbenchReceipt.self,from:data),receipt.accepted==true || receipt.ok==true {
                notice=receipt.message ?? "服务端已确认接收；请以会话状态与后续记录为准。"
                if let text=submittedText{
                    if draft==text{draft=""}
                    let ids=Set(submittedPhotos.map(\.id));draftPhotos.removeAll{ids.contains($0.id)}
                }
                if let id=receipt.task_id,id != taskID{taskID=id;after=0;events=[];eventNote=nil}
                if operation=="create_session",let new=receipt.session {
                    if !sessions.contains(where:{$0.id==new.id}) {sessions.insert(new,at:0)}
                    sessionInventory[a.id]=sessions
                    selectSession(new.id)
                }
            }else{
                // HTTP response alone does not prove the command took effect.
                notice="服务端返回 \(resp.statusCode)，未收到可确认的操作回执；先刷新状态，不自动重试。"
            }
            if operation != "stop_session"{writing=false}
            if operation=="create_session" {await refreshSessions(root)}
            await refreshState(root)
        }catch{if valid(root,saved,token){if operation=="continue_session" {streamStage="";turnFence?.streamClosed=true;reconcileTranscript();turnIssue="回复未确认，可刷新记录，请勿直接重复发送。"}else{notice="未能确认操作结果。请先刷新，不自动重复提交。"}}}
    }
}

private final class NexusWorkbenchNoRedirect:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void){completionHandler(nil)}
}
