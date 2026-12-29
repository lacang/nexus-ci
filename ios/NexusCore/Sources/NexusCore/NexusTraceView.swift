import Foundation
import SwiftUI

struct NexusTraceOperation: Codable, Identifiable, Equatable {
    let id:String
    let name:String
    let kind:String
    let status:String
    let started_at:Int?
    let finished_at:Int?
    let request_id:String?
    let duration_ms:Int?
    let raw_available:Bool?
    let arguments:String?
    let command:String?
    let output:String?
    let exit_code:Int?
    var kindName:String {
        switch kind {case "command":return "终端命令";case "search":return "检索";default:return "工具"}
    }
    var displayName:String {
        let key=name.lowercased().replacingOccurrences(of:"-",with:"_")
        switch key {
        case "search_files","file_search","find","rg","grep":return "搜索文件"
        case "read_file","read","cat":return "读取文件"
        case "web_search","search_web","search_query","browser_search":return "搜索网页"
        case "list_files","list_directory","ls":return "列出文件"
        case "terminal","exec_command","run_command","shell","bash","command","execute":return "运行终端命令"
        case "write_file","apply_patch","edit_file":return "修改文件"
        default:return name
        }
    }
    var statusName:String {
        switch status {case "started":return "已发起 · 结果未确认";case "result_received":return "已收到结果";case "failed":return "执行失败";default:return "状态未确认"}
    }
    var durationLabel:String? {
        guard let duration_ms,duration_ms>=0 else{return nil}
        return (Double(duration_ms)/1000).formatted(.number.precision(.fractionLength(0...2)))+" 秒"
    }
}
enum NexusTracePresentation {
    static func summary(_ rows:[NexusTraceOperation])->String {
        let search=rows.filter{$0.kind=="search"}.count
        let command=rows.filter{$0.kind=="command"}.count
        let list=rows.filter{$0.kind=="list"}.count
        let other=rows.count-search-command-list
        let failed=rows.filter{$0.status=="failed"}.count
        let pending=rows.filter{!["failed","result_received"].contains($0.status)}.count
        let allReturned=pending==0 && failed==0
        let parts:[String?]=[
            search>0 ? (allReturned ? "已执行 \(search) 次搜索":"搜索 \(search) 次"):nil,
            command>0 ? (allReturned ? "执行了 \(command) 条命令":"命令 \(command) 条"):nil,
            list>0 ? (allReturned ? "执行了 \(list) 次列表命令":"列表命令 \(list) 次"):nil,
            other>0 ? "调用 \(other) 次工具":nil,
            failed>0 ? "\(failed) 次失败":nil,
            pending>0 ? "\(pending) 次结果未确认":nil
        ]
        return parts.compactMap{$0}.joined(separator:" · ")
    }
}
struct NexusTraceSummaryResponse: Decodable {
    let agent:String
    let session_id:String
    let request_id:String?
    var turn_id:String?=nil
    let complete:Bool
    let reason:String?
    let unidentified:Int?
    let unassociated:Int?
    let operations:[NexusTraceOperation]
}
struct NexusTraceDetailResponse: Decodable {
    let agent:String
    let session_id:String
    let request_id:String?
    var turn_id:String?=nil
    let operation:NexusTraceOperation
}

/// Reusable in the chat feed and in a real workbench session. Scope identity
/// is fixed; exact request association is used only when the source provided it.
/// The first two levels never contain raw commands/arguments/output.
@MainActor struct NexusTracePanel: View {
    @ObservedObject var model: AppModel
    let scope:String
    let session:String
    var requestID:String?=nil
    var active:Bool=false
    var compact:Bool=false
    var turnID:String?=nil
    var elapsed:String?=nil
    @State private var snapshot:NexusTraceSummaryResponse?
    @State private var snapshotOwner:String?
    @State private var state="等待读取真实工具记录"
    @State private var expanded=false
    @State private var reload=0
    @Environment(\.scenePhase) private var scene
    @ObservedObject private var privacy=NexusChatPrivacy.shared
    private var permitted:Bool {
        scene == .active && model.authenticated && !model.locked &&
        model.chatPrivacyPermits(scope,session)
    }
    private var key:String {
        let owner=NexusTaskEventCursor.scope(server:model.serverURL,cookie:model.cookie) ?? ""
        let fields:[String]=[owner,scope,session,requestID ?? "",turnID ?? "",String(privacy.policy.epoch),String(permitted),String(active),String(reload)]
        return fields.joined(separator:"|")
    }
    private var base:String { "api/trace/v1/agents/"+pathSegment(scope)+"/sessions/"+pathSegment(session) }
    private var query:String {if let turnID{return "?turn_id="+pathSegment(turnID)};return requestID.map{"?request_id="+pathSegment($0)} ?? ""}
    private var scopeIdentity:String {[keyOwner(),scope,session,requestID ?? "",turnID ?? ""].joined(separator:"|")}
    private var visibleSnapshot:NexusTraceSummaryResponse? {snapshotOwner==scopeIdentity && permitted ? snapshot:nil}
    private func category(_ name:String)->String {
        let key=name.lowercased().replacingOccurrences(of:"-",with:"_")
        if ["shell","terminal","bash","exec","execute","exec_command","run_command","command","run_shell","shell_command"].contains(key){return "command"}
        if ["search","web_search","search_web","search_query","grep","rg","find","browser_search","file_search","search_files"].contains(key){return "search"}
        if ["list_files","list_directory","ls"].contains(key){return "list"}
        return "tool"
    }
    private var visibleOperations:[NexusTraceOperation] {
        guard permitted else{return []}
        var rows=visibleSnapshot?.operations ?? []
        // A source turn is not a client request ID; never mix live whole-session events.
        if turnID != nil{return rows}
        var indices=[String:Int]()
        for (i,op) in rows.enumerated(){indices[op.id]=i}
        let events=model.events.filter{$0.agent==scope && $0.task_id==session && $0.type=="task.tool"}.sorted{$0.seq<$1.seq}
        for event in events {
            guard let d=event.data,let id=d["scoped_call_id"]?.stringValue,
                  id.hasPrefix("m_"),id.utf8.count==66 else{continue}
            if let requestID,d["request_id"]?.stringValue != requestID{continue}
            if let sid=d["session_id"]?.stringValue,sid != session{continue}
            let old=indices[id].map{rows[$0]}
            let name=d["name"]?.stringValue ?? old?.name ?? "工具"
            let phase=d["phase"]?.stringValue ?? ""
            let stamp=event.ts
            let start=phase=="started" ? (old?.started_at ?? stamp):old?.started_at
            let end=phase=="completed" || phase=="failed" ? (stamp ?? old?.finished_at):old?.finished_at
            let status:String
            if phase=="failed"{status="failed"}
            else if old?.status=="failed"{status="failed"}
            else if phase=="completed"{status="result_received"}
            else if let prior=old?.status,prior=="result_received"{status=prior}
            else {status=phase=="started" ? "started":(old?.status ?? "unknown")}
            let duration:Int?
            if let a=start,let b=end,b>=a {duration=b-a}
            else if let seconds=d["duration_sec"]?.doubleValue,seconds.isFinite,seconds>=0,seconds<=864000 {duration=Int(seconds*1000)}
            else {duration=old?.duration_ms}
            let next=NexusTraceOperation(id:id,name:name,kind:old?.kind ?? category(name),status:status,
                started_at:start,finished_at:end,request_id:old?.request_id ?? d["request_id"]?.stringValue,
                duration_ms:duration,raw_available:old?.raw_available,arguments:nil,command:nil,output:nil,exit_code:nil)
            if let i=indices[id]{rows[i]=next}
            else {indices[id]=rows.count;rows.append(next)}
        }
        return rows
    }
    private var summary:String {
        let rows=visibleOperations
        if visibleSnapshot==nil && rows.isEmpty{return state}
        if rows.isEmpty {return "当前可见范围未返回已标识的工具记录"}
        return NexusTracePresentation.summary(rows)
    }
    var body:some View {
        Group {
            if permitted {
                if compact && visibleOperations.isEmpty {
                    // Silence zero/unknown tools on a normal chat. Keep the
                    // asynchronous lookup alive without rendering diagnostics.
                    if let elapsed {Text(elapsed).font(.caption).foregroundStyle(.secondary)}
                    else{Color.clear.frame(height:0).accessibilityHidden(true)}
                }else{disclosure}
            }else{Color.clear.frame(height:0).accessibilityHidden(true)}
        }
        .task(id:key){await load()}
        .onChange(of:key){_ in if !permitted{clear()}}
        .onChange(of:scopeIdentity){_ in clear()}
    }
    private var completedLabel:String {
        let hasUnresolved=visibleOperations.contains{$0.status != "result_received"}
        let title=hasUnresolved ? "已结束 · 有未完成或未确认操作":"已完成"
        return title+" · "+String(visibleOperations.count)+" 条工具记录"+(elapsed.map{" · "+$0} ?? "")
    }
    private var disclosure:some View {
        DisclosureGroup(isExpanded:$expanded) {
            details
        }label:{
            VStack(alignment:.leading,spacing:4) {
                Label(compact && !active && !visibleOperations.isEmpty ? completedLabel : (compact ? (elapsed ?? summary):((requestID==nil && turnID==nil) ? "本会话工具记录":"本轮工具记录")),systemImage:compact && elapsed != nil && visibleOperations.isEmpty ? "clock":"list.bullet.rectangle")
                    .font(compact ? .caption:.subheadline.weight(.semibold))
                    .foregroundStyle(compact ? Color.secondary:Color.primary)
                if !compact {Text(summary).font(.caption).foregroundStyle(.secondary)}
                if !compact && expanded,let reason=visibleSnapshot?.reason{Text(reason).font(.caption2).foregroundStyle(.secondary)}
            }.frame(maxWidth:.infinity,minHeight:compact ? 30:44,alignment:.leading)
        }
        .padding(compact ? 4:12)
        .background(compact ? Color.clear:Color.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:20))
        .accessibilityIdentifier("chat.toolTrace")
    }
    @ViewBuilder private var details:some View {
        if !compact,let snapshot=visibleSnapshot {
            if let missing=snapshot.unidentified,missing>0 {
                Text("另有 \(missing) 条无调用身份的事件；未计入独立工具次数。").font(.caption2)
            }
            if requestID != nil,let n=snapshot.unassociated,n>0 {
                Text("\(n) 个调用未携带本轮关联，未计入。").font(.caption2)
            }
        }
        if compact {Text(summary).font(.caption).foregroundStyle(.secondary)}
        ForEach(visibleOperations) { op in
            NexusTraceOperationView(model:model,scope:scope,session:session,requestID:requestID,turnID:turnID,summary:op,compact:compact)
                .id(op.id+":"+keyOwner())
        }
        if !compact {
            if !state.isEmpty {Text(state).font(.caption).foregroundStyle(.secondary)}
            Button {reload += 1} label:{Label("重新读取记录",systemImage:"arrow.clockwise").font(.caption)}.buttonStyle(.bordered)
        }
    }
    private func keyOwner()->String {
        NexusTaskEventCursor.scope(server:model.serverURL,cookie:model.cookie) ?? ""
    }
    private func clear(){snapshot=nil;snapshotOwner=nil;expanded=false;state="等待读取真实工具记录"}
    private func load() async {
        guard permitted else {clear();return}
        let bound=model.client, server=model.serverURL, owner=model.cookie
        func stillAllowed()->Bool {
            !Task.isCancelled && permitted && model.serverURL==server && model.cookie==owner && model.chatPrivacyPermits(scope,session)
        }
        repeat {
            guard stillAllowed() else{return}
            do {
                let (data,_)=try await bound.raw(base+"/summary"+query,timeout:5)
                let response=try JSONDecoder().decode(NexusTraceSummaryResponse.self,from:data)
                guard stillAllowed(),response.agent==scope,response.session_id==session,response.request_id==requestID,response.turn_id==turnID else{return}
                snapshot=response;snapshotOwner=scopeIdentity;state=""
            } catch let error as APIError {
                guard stillAllowed() else{return}
                snapshot=nil
                if error.statusCode==401 || error.statusCode==403 {state="当前无权读取工具记录"}
                else if error.statusCode==404 {state="当前来源或服务器版本未提供此工具历史接口"}
                else {state="原站工具记录暂不可读取；没有生成模拟轨迹"}
            } catch {
                guard stillAllowed() else{return}
                snapshot=nil;state="原站工具记录暂不可读取；没有生成模拟轨迹"
            }
            if active {try? await Task.sleep(nanoseconds:3_000_000_000)}
        } while active && stillAllowed()
    }
}
@MainActor private struct NexusTraceOperationView:View {
    @ObservedObject var model:AppModel
    let scope:String
    let session:String
    let requestID:String?
    let turnID:String?
    let summary:NexusTraceOperation
    let compact:Bool
    @State private var expanded=false
    @State private var rawShown=false
    @State private var raw:NexusTraceOperation?
    @State private var rawOwner:String?
    @State private var state=""
    @Environment(\.scenePhase) private var scene
    @ObservedObject private var privacy=NexusChatPrivacy.shared
    private var allowed:Bool {scene == .active && model.authenticated && !model.locked && model.chatPrivacyPermits(scope,session)}
    private var rawIdentity:String {
        let owner=NexusTaskEventCursor.scope(server:model.serverURL,cookie:model.cookie) ?? ""
        return [owner,scope,session,requestID ?? "",turnID ?? "",summary.id].joined(separator:"|")
    }
    private var key:String {
        [rawIdentity,String(privacy.policy.epoch),String(allowed),String(rawShown),summary.id].joined(separator:"|")
    }
    var body:some View {
        if allowed {
            DisclosureGroup(isExpanded:$expanded) {
                VStack(alignment:.leading,spacing:8) {
                    if let started=summary.started_at {Text("开始 · "+nexusClock(started)).font(.caption)}
                    if let ended=summary.finished_at {Text("结果 · "+nexusClock(ended)).font(.caption)}
                    Text(summary.durationLabel.map{"耗时 · "+$0} ?? "耗时未确认").font(.caption)
                    if summary.raw_available==true {
                        DisclosureGroup("原始命令／输入／输出",isExpanded:$rawShown) {
                            rawContent
                        }.padding(10).nexusGlass(radius:13)
                    } else {Text("原站未返回原始输入或输出").font(.caption).foregroundStyle(.secondary)}
                }
            } label:{
                VStack(alignment:.leading,spacing:3) {
                    Label(NexusToolTimeline.presentation(summary.displayName).label,systemImage:summary.kind=="command" ? "terminal":summary.kind=="search" ? "magnifyingglass":summary.kind=="list" ? "list.bullet":NexusToolTimeline.presentation(summary.displayName).icon).font(compact ? NexusFont.callout:.subheadline.weight(.medium)).foregroundStyle(compact ? Color.nexusTextSecondary:Color.primary)
                    Text(summary.statusName+(summary.durationLabel.map{" · "+$0} ?? "")).font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,minHeight:compact ? 30:44,alignment:.leading)
            }
            .padding(compact ? 3:9).background(compact ? Color.clear:Color.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:15))
            .task(id:key){await fetchRaw()}
            .onChange(of:expanded) { value in if !value {rawShown=false;raw=nil;rawOwner=nil} }
            .onChange(of:rawIdentity) { _ in raw=nil;rawOwner=nil;rawShown=false;expanded=false }
            .onChange(of:allowed) { value in if !value {raw=nil;rawShown=false;expanded=false} }
            .onDisappear{raw=nil;rawShown=false}
        } else {EmptyView().onAppear{raw=nil;rawShown=false;expanded=false}}
    }
    @ViewBuilder private var rawContent:some View {
        if let raw,allowed,rawOwner==rawIdentity {
            rawField("原始工具名称",raw.name)
            if let value=raw.command {rawField("Shell 命令",value)}
            if let value=raw.arguments {rawField("原始输入",value)}
            if let value=raw.output {rawField("完整可得输出",value)}
            else {Text("原站未返回输出").font(.caption)}
            if let code=raw.exit_code {rawField("退出码",String(code))}
            else {Text("退出码未返回").font(.caption)}
        } else if !state.isEmpty {Text(state).font(.caption).foregroundStyle(.secondary)}
    }
    private func rawField(_ label:String,_ value:String)->some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {Text(label).font(.caption.weight(.semibold));Spacer()
                Button {if allowed,rawShown,rawOwner==rawIdentity {NexusPlatform.copy(value)}} label:{Label("复制",systemImage:"doc.on.doc").font(.caption)}
                    .buttonStyle(NexusPressStyle(hapticOnPress:false))
            }
            // No truncation, masking, translation, or assistant inference.
            Text(verbatim:value).font(.system(.caption,design:.monospaced))
                .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private func fetchRaw() async {
        raw=nil;rawOwner=nil
        guard allowed,expanded,rawShown else{state="";return}
        let bound=model.client,server=model.serverURL,owner=model.cookie
        state="正在读取当前授权的原始记录…"
        let base="api/trace/v1/agents/"+pathSegment(scope)+"/sessions/"+pathSegment(session)
        let query=turnID.map{"?turn_id="+pathSegment($0)} ?? requestID.map{"?request_id="+pathSegment($0)} ?? ""
        let path=base+"/operations/"+pathSegment(summary.id)+query
        do{
            let (bytes,_)=try await bound.raw(path,timeout:8)
            let response=try JSONDecoder().decode(NexusTraceDetailResponse.self,from:bytes)
            guard !Task.isCancelled,allowed,rawShown,expanded,model.cookie==owner,model.serverURL==server,
                  response.agent==scope,response.session_id==session,response.request_id==requestID,response.turn_id==turnID,response.operation.id==summary.id else{return}
            raw=response.operation;rawOwner=rawIdentity;state=""
        }catch{
            guard !Task.isCancelled,allowed,rawShown,model.cookie==owner,model.serverURL==server else{return}
            state="当前原始记录不可读取、已不在近期范围或未获授权；没有替代内容。"
        }
    }
}
