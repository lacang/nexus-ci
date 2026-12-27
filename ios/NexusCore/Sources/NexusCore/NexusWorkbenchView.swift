import SwiftUI

/// Native entry. Old DSH web workspace remains an independent route.
struct NexusWorkbenchView:View {
    @ObservedObject var model:AppModel
    @StateObject private var work=NexusWorkbenchModel()
    @ObservedObject private var privacy=NexusChatPrivacy.shared
    @Environment(\.scenePhase) private var phase
    @State private var permissionSheet=false
    @State private var createSheet=false
    @State private var title=""
    @State private var pending: NexusWorkbenchApproval?
    @State private var stagedApproval:NexusWorkbenchApproval?
    @State private var approvalAgent:String?
    @State private var approvalSession:String?
    @State private var choice=""
    @State private var stopConfirm=false
    @State private var pollID=UUID()
    var body:some View {
        VStack(spacing:0) {
            HStack {
                if work.activeSession != nil {Button{work.selectSession(nil)}label:{Image(systemName:"chevron.left")}.accessibilityLabel("返回会话列表")}
                else if work.activeAgent != nil {Button{work.reset();Task{await work.refreshAgents(model)}}label:{Image(systemName:"chevron.left")}.accessibilityLabel("返回智能体")}
                else {Button{model.drawerOpen=true}label:{Image(systemName:"sidebar.left")}.accessibilityLabel("打开侧边栏")}
                VStack(alignment:.leading,spacing:2) {
                    Text(work.activeSession == nil ? (work.agent?.name ?? "工作台") : (work.state?.session?.title ?? work.sessions.first(where:{$0.id==work.activeSession})?.title ?? "会话")).font(.headline).lineLimit(1)
                    if let a=work.agent {Text(a.source ?? "来源未提供").font(.caption2).foregroundStyle(.secondary).lineLimit(1)}
                }
                Spacer()
                Button {Task{await refresh()}}label:{Image(systemName:"arrow.clockwise")}.accessibilityLabel("刷新工作台").disabled(work.loading)
                if work.activeSession != nil {Button{permissionSheet=true}label:{Image(systemName:"lock.shield")}.accessibilityLabel("会话权限")}
                else if work.agent?.permits("create_session")==true {
                    Button{title="";createSheet=true}label:{Image(systemName:"square.and.pencil")}.accessibilityLabel("创建会话").disabled(work.writing)
                }
            }.padding(.horizontal,18).padding(.vertical,12)
            .background(.ultraThinMaterial)
            if let n=work.notice {Text(n).font(.footnote).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,18).padding(.vertical,5)}
            if let a=work.agent {
                if let sid=work.activeSession {
                    if work.visible(model,agent:a.id,session:sid) {detail(a,sid)}
                    else {protectedView(a,sid)}
                }else{sessionList(a)}
            }else{agentList}
        }
        .task(id:pollID){guard phase == .active else{return};await work.refreshAgents(model)}
        .task(id:work.activeAgent){if work.activeAgent != nil,phase == .active {await work.refreshSessions(model)}}
        .task(id:work.activeSession){
            guard work.activeSession != nil else{return}
            while !Task.isCancelled && phase == .active {
                await work.refreshState(model)
                try? await Task.sleep(nanoseconds:2_500_000_000)
            }
        }
        .onChange(of:phase){ p in if p != .active {work.reset();permissionSheet=false;pending=nil;stopConfirm=false} else {pollID=UUID()} }
        .onChange(of:model.serverURL){_ in reset()}
        .onChange(of:model.cookie){_ in reset()}
        .onDisappear {work.reset();permissionSheet=false;pending=nil}
        .sheet(isPresented:$permissionSheet,onDismiss:{
            if approvalAgent==work.activeAgent && approvalSession==work.activeSession {pending=stagedApproval}
            stagedApproval=nil
        }){permissions}
        .onChange(of:work.activeAgent){_ in clearApprovals()}
        .onChange(of:work.activeSession){_ in clearApprovals()}
        .sheet(isPresented:$createSheet){
            NavigationStack{
                Form {
                    Section("新会话"){TextField("会话名称（可选）",text:$title)}
                    Section{Button("创建"){createSheet=false;Task{await work.write(model,operation:"create_session",title:title.isEmpty ? nil:title)}}.disabled(work.writing)}
                    Text("在 \(work.agent?.name ?? "未选智能体") 创建；服务端确认后才显示会话。").font(.footnote).foregroundStyle(.secondary)
                }.navigationTitle("创建会话").toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){createSheet=false}}}
            }.presentationDetents([.medium,.large])
        }
        .alert("确定停止当前会话？",isPresented:$stopConfirm) {
            Button("停止",role:.destructive){Task{await work.write(model,operation:"stop_session")}}
            Button("取消",role:.cancel){}
        }message:{Text("只提交停止请求。是否真正停止以服务端状态为准。")}
        .alert("确认审批决定",isPresented:Binding(get:{pending != nil},set:{if !$0 {pending=nil}})){
            Button(choice=="approve" ? "批准本次请求":"拒绝本次请求",role:choice=="reject" ? .destructive:nil){
                if let item=pending,approvalAgent==work.activeAgent,approvalSession==work.activeSession {let decision=choice;pending=nil;Task{await work.write(model,operation:"approval_submit",approval:item,decision:decision)}}
            }
            Button("取消",role:.cancel){pending=nil}
        }message:{Text(pending.map{"\($0.title ?? $0.kind ?? "审批")\n请求 \($0.id)\n范围：\($0.scope?.displayText ?? "未提供范围，请核实后批准")"} ?? "")}
    }
    private func clearApprovals(){pending=nil;stagedApproval=nil;approvalAgent=nil;approvalSession=nil;permissionSheet=false}
    private func stageApproval(_ request:NexusWorkbenchApproval,_ decision:String){
        choice=decision;approvalAgent=work.activeAgent;approvalSession=work.activeSession;stagedApproval=request;permissionSheet=false
    }
    private func reset(){work.reset();clearApprovals();createSheet=false;pollID=UUID()}
    private func refresh() async {
        await work.refreshAgents(model)
        if work.activeAgent != nil{await work.refreshSessions(model)}
        if work.activeSession != nil{await work.refreshState(model)}
    }
    private var agentList:some View {
        ScrollView{
            VStack(alignment:.leading,spacing:14){
                Text("选择执行位置").font(.title2.bold()).padding(.top,12)
                Text("在同一处查看云端、Mac 和已登记的智能体连接器。状态由各自接口提供。").font(.footnote).foregroundStyle(.secondary)
                if work.agents.isEmpty{empty("暂无可读取的智能体", "如果服务端尚未部署原生接口，请继续使用原版 DSH 工作区。")}
                ForEach(work.agents){ a in
                    Button{work.selectAgent(a.id)}label:{
                        HStack(spacing:12){
                            Image(systemName:icon(a.kind)).font(.title2).frame(width:38)
                            VStack(alignment:.leading,spacing:4){Text(a.name).font(.headline);Text((a.source ?? a.kind)+(a.device_id.map{" · "+$0} ?? "")).font(.caption).foregroundStyle(.secondary);if let reason=a.reason,!reason.isEmpty{Text(reason).font(.caption2).foregroundStyle(.secondary)}}
                            Spacer();Text(a.statusLabel).font(.caption).foregroundStyle(.secondary)
                            Image(systemName:"chevron.right").font(.caption)
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(14).nexusControlGlass(radius:18,interactive:true)
                    }.buttonStyle(.plain)
                }
                Button{model.openDSHWebHub()}label:{
                    Label("DSH 原版网页工作区（独立）",systemImage:"globe").frame(maxWidth:.infinity,alignment:.leading).padding(14).nexusControlGlass(radius:18,interactive:true)
                }.buttonStyle(.plain)
                Text("新连接器及 Super Agent 仅在服务端正式登记并声明实际能力后出现；未接入不视为在线。").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal,18).padding(.bottom,28)
        }.refreshable{await refresh()}
    }
    private func icon(_ kind:String)->String{
        switch kind.lowercased(){case "mac","local","dsh-mac":return "laptopcomputer";case "device","zero":return "cpu";case "cloud","dsh","hermes","codex":return "cloud";default:return "link"}
    }
    private func empty(_ t:String,_ subt:String)->some View{
        VStack(alignment:.leading,spacing:8){Text(t).font(.headline);Text(subt).font(.footnote).foregroundStyle(.secondary)}
            .frame(maxWidth:.infinity,alignment:.leading).padding(14).nexusControlGlass(radius:18,interactive:false)
    }
    private func sessionList(_ a:NexusWorkbenchAgent)->some View{
        ScrollView{
            VStack(alignment:.leading,spacing:12){
                Text(a.name).font(.title2.bold());Text(a.statusLabel).font(.footnote).foregroundStyle(.secondary)
                if let reason=a.reason{Text(reason).font(.footnote).foregroundStyle(.secondary)}
                if work.loading {ProgressView()}
                if let n=work.listNote{Text(n).font(.footnote).foregroundStyle(.secondary)}
                if !a.permits("list_sessions"){empty("尚未接入会话读取","此连接器未声明真实原生会话读取能力。")}
                else if work.sessions.isEmpty && !work.loading {empty("没有可展示的会话","可能暂无历史或上游未返回可见会话。")}
                ForEach(work.sessions){ s in
                    Button{work.selectSession(s.id)}label:{
                        HStack{
                            VStack(alignment:.leading,spacing:4){
                                Text(work.visible(model,agent:a.id,session:s.id) ? (s.title ?? "未命名会话") : "受保护会话").font(.headline).lineLimit(2)
                                Text(s.statusLabel).font(.caption).foregroundStyle(.secondary)
                                if work.visible(model,agent:a.id,session:s.id),let date=s.updated_at {Text(date.displayText).font(.caption2).foregroundStyle(.secondary)}
                            }
                            Spacer();Image(systemName:"chevron.right")
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(14).nexusControlGlass(radius:16,interactive:true)
                    }.buttonStyle(.plain)
                }
            }.padding(18)
        }.refreshable{await refresh()}
    }
    private func protectedView(_ a:NexusWorkbenchAgent,_ sid:String)->some View {
        VStack(spacing:12){
            Image(systemName:"lock").font(.largeTitle)
            Text("会话受到本机隐私锁保护")
            Button("解锁此会话"){
                Task {
                    let aliases=["dsh-mac","dshmac"].contains(a.id) ? ["dsh-mac","dshmac"]:[a.id]
                    for alias in aliases {if let k=model.chatPrivacyKey(alias,sid),!privacy.permits(k){guard await privacy.unlock(k) else{return}}}
                    await work.refreshState(model)
                }
            }.buttonStyle(.borderedProminent)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    private func detail(_ a:NexusWorkbenchAgent,_ sid:String)->some View{
        VStack(spacing:0){
            ScrollView{
                VStack(alignment:.leading,spacing:12){
                    HStack{Text(work.state?.session?.statusLabel ?? "状态待核对").font(.headline);Spacer();if a.permits("stop_session"){Button(role:.destructive){stopConfirm=true}label:{Label("停止",systemImage:"stop.circle")}.disabled(work.stopping || (a.id=="dsh-mac" && work.taskID==nil))}}
                    if work.state?.complete != true{Text(work.state?.reason ?? "仅展示收到的记录，未知部分不能视为已完成。").font(.caption).foregroundStyle(.secondary)}
                    if work.approvals.contains(where:\.pending){
                        Button{permissionSheet=true}label:{Label("有待确认的审批",systemImage:"shield.lefthalf.filled").foregroundStyle(.orange).frame(maxWidth:.infinity,alignment:.leading)}.padding(12).nexusControlGlass(radius:16,interactive:true)
                    }
                    if let n=work.historyNote {Text(n).font(.caption).foregroundStyle(.secondary)}
                    if !work.messages.isEmpty {
                        Text("对话历史").font(.headline)
                        ForEach(Array(work.messages.enumerated()),id:\.offset){item in
                            let message=item.element
                            VStack(alignment:.leading,spacing:5){Text(message.role=="user" ? "我" : message.role=="assistant" ? "智能体" : (message.role ?? "未标明角色")).font(.caption.bold());if let content=message.body {Text(content).textSelection(.enabled)}else{Text("非文本记录或无正文").font(.caption).foregroundStyle(.secondary)}}
                                .frame(maxWidth:.infinity,alignment:.leading).padding(12).nexusControlGlass(radius:16,interactive:false)
                        }
                    }
                    if work.state != nil {
                        Text("执行轨迹").font(.headline)
                        if let note=work.eventNote {Text(note).font(.caption).foregroundStyle(.secondary)}
                        let rows=Array(work.events.enumerated())
                        ForEach(rows,id:\.offset){ item in
                            VStack(alignment:.leading,spacing:6){
                                HStack{Text(item.element.title).font(.caption.bold());Spacer();if let ts=item.element.ts{Text(ts.displayText).font(.caption2).foregroundStyle(.secondary)}}
                                if let line=item.element.preview{Text(line).font(.body).textSelection(.enabled)}
                            }.frame(maxWidth:.infinity,alignment:.leading).padding(12).nexusControlGlass(radius:16,interactive:false)
                        }
                        if rows.isEmpty{empty("没有收到执行记录","可刷新核对状态；没有记录不等于执行完毕。")}
                    }else{empty("等待会话记录","读取状态中或上游无法响应。")}
                    if a.permits("tool_trace") && ["hermes","dsh"].contains(a.id) {
                        NexusTracePanel(model:model,scope:a.id,session:sid,requestID:work.requestID,active:work.writing)
                    }
                    if !work.streamStage.isEmpty || !work.streamedText.isEmpty {
                        VStack(alignment:.leading,spacing:6){Text("实时回执 · "+work.streamStage).font(.caption.bold());if !work.streamedText.isEmpty{Text(work.streamedText).textSelection(.enabled)}}.frame(maxWidth:.infinity,alignment:.leading).padding(12).nexusControlGlass(radius:16,interactive:false)
                    }
                }.padding(18)
            }.refreshable{await work.refreshState(model)}
            if a.permits("continue_session"){
                HStack(alignment:.bottom){
                    TextField("跟进任务或继续对话",text:$work.draft,axis:.vertical).lineLimit(1...5)
                    Button{Task{await work.write(model,operation:"continue_session")}}label:{Image(systemName:"arrow.up.circle.fill").font(.title2)}
                        .accessibilityLabel("发送跟进").disabled(work.writing || work.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }.padding(13).nexusControlGlass(radius:23,interactive:false).padding(.horizontal,12).padding(.vertical,8)
            }else{Text("该会话不支持原生继续发送。").font(.footnote).foregroundStyle(.secondary).padding(12)}
        }
    }
    private var permissions:some View{
        NavigationStack{
            List{
                if let a=work.agent {
                    Section("权限方式 · \(a.name)"){
                        Label("请求批准",systemImage:"hand.raised").foregroundStyle(a.permits("approval_request") ? Color.primary:Color.secondary)
                        Text(a.permits("approval_request") ? "按后端提供的具体请求逐次决定。" : "当前没有经过验证的原生审批接口。").font(.caption).foregroundStyle(.secondary)
                        Label("替我批准",systemImage:"person.badge.key").foregroundStyle(.secondary)
                        Text("未开放：需要独立授权策略、适用范围、有效期、撤销和记录。").font(.caption).foregroundStyle(.secondary)
                        Label("完全访问",systemImage:"exclamationmark.shield").foregroundStyle(.secondary)
                        Text("高风险；可能影响文件、设备或服务。未建立安全授权及撤销接口前不可开启。").font(.caption).foregroundStyle(.secondary)
                        Label("自定义配置",systemImage:"slider.horizontal.3").foregroundStyle(.secondary)
                        Text("仅能在真实配置、校验和回执协议接通后开放。").font(.caption).foregroundStyle(.secondary)
                    }
                    Section("原生审批请求") {
                        if let note=work.approvalNote {Text(note).foregroundStyle(.secondary)}
                        if work.approvals.isEmpty {Text("当前没有可显示的审批请求。").foregroundStyle(.secondary)}
                        ForEach(work.approvals){r in
                            VStack(alignment:.leading,spacing:7){
                                Text(r.title ?? r.kind ?? "审批请求").font(.headline)
                                Text("状态："+(r.status=="observed_pending" ? "历史观察待处理，未核实现状" : (r.status ?? "未知")))
                                Text("来源："+(r.source ?? "未知")+" · 编号 "+r.id).font(.caption)
                                if let detail=r.detail{Text(detail).font(.footnote)}
                                Text("范围："+(r.scope?.displayText ?? "未提供")).font(.caption)
                                Text("有效期："+(r.expires_at?.displayText ?? "未提供")).font(.caption)
                                if a.permits("approval_submit"),r.pending{
                                    HStack {
                                        if r.permits("approve"){Button("批准本次"){stageApproval(r,"approve")}.buttonStyle(.borderedProminent).disabled(work.writing || !NexusWorkbenchContract.approvalHasExplicitScope(r))}
                                        if r.permits("reject"){Button("拒绝",role:.destructive){stageApproval(r,"reject")}.buttonStyle(.bordered).disabled(work.writing)}
                                    }
                                }
                            }
                        }
                    }
                }
            }.navigationTitle("权限与审批").toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){permissionSheet=false}}}
        }.presentationDetents([.medium,.large])
    }
}
