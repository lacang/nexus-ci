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
    @State private var filterAgent:String?
    @State private var launchAgent:String?
    @State private var newTask=""
    @State private var initialScroll=false
    @State private var wantedMessage:String?
    @State private var pinnedOpen=true
    @ObservedObject private var searchNavigation=NexusGlobalSearchNavigation.shared
    var body:some View {
        VStack(spacing:0) {
            HStack {
                if work.activeSession != nil {Button{work.selectSession(nil)}label:{Image(systemName:"chevron.left")}.accessibilityLabel("返回会话列表")}
                else {Button{model.drawerOpen=true}label:{Image(systemName:"sidebar.left")}.accessibilityLabel("打开侧边栏")}
                VStack(alignment:.leading,spacing:2) {
                    Text(work.activeSession == nil ? "Agent" : (work.state?.session?.title ?? work.sessions.first(where:{$0.id==work.activeSession})?.title ?? "会话")).font(.headline).lineLimit(1)
                    if work.activeSession != nil,let a=work.agent {Text(a.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)}
                }
                Spacer()
                Button {Task{await refresh()}}label:{Image(systemName:"arrow.clockwise")}.accessibilityLabel("刷新工作台").disabled(work.loading)
                if work.activeSession != nil {Button{permissionSheet=true}label:{Image(systemName:"lock.shield")}.accessibilityLabel("会话权限")}
                else if work.agent?.permits("create_session")==true {
                    Button{title="";createSheet=true}label:{Image(systemName:"square.and.pencil")}.accessibilityLabel("创建会话").disabled(work.writing)
                }
            }.padding(.horizontal,18).padding(.vertical,12)
            .background(.ultraThinMaterial)
            if let n=work.notice,work.activeSession != nil || work.agents.isEmpty {Text(n).font(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,18).padding(.vertical,5)}
            if let a=work.agent,let sid=work.activeSession {
                if work.visible(model,agent:a.id,session:sid) {detail(a,sid)}
                else {protectedView(a,sid)}
            } else {workbenchList}
        }
        .task(id:pollID){guard phase == .active else{return};await work.refreshAgents(model);await work.refreshInventory(model);applySearchTarget()}
        .onChange(of:searchNavigation.target?.session){_ in applySearchTarget()}
        .onChange(of:searchNavigation.target?.messageID){_ in applySearchTarget()}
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
        .onChange(of:work.activeSession){_ in clearApprovals();initialScroll=false}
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
        await work.refreshInventory(model)
        if work.activeAgent != nil{await work.refreshSessions(model)}
        if work.activeSession != nil{await work.refreshState(model)}
    }
    private var availableLaunch:[NexusWorkbenchAgent] {
        work.agents.filter{$0.permits("create_session") && $0.permits("continue_session")}
    }
    // Keep the list's independent sections outside a single result-builder
    // expression. This lets the Swift compiler check each composition alone.
    private struct WorkbenchInventory {
        let rows:[NexusWorkbenchRow]
        let pinned:[NexusWorkbenchRow]
        let recent:[NexusWorkbenchRow]
        let workers:[NexusWorkbenchRow]
        let grouped:[String:[NexusWorkbenchRow]]
        let ungrouped:[NexusWorkbenchRow]
    }
    private var inventory:WorkbenchInventory {
        let source:[NexusWorkbenchRow]=work.rows(filterAgent)
        let rows:[NexusWorkbenchRow]=source.filter{$0.session.internal_session != true}
        let workers:[NexusWorkbenchRow]=source.filter{$0.session.internal_session==true}
        let pinned:[NexusWorkbenchRow]=work.pinned(rows)
        let recent:[NexusWorkbenchRow]=rows.filter{!work.isPinned($0)}
        let projectRows:[NexusWorkbenchRow]=recent.filter { row in
            row.session.project_id != nil && !(row.session.project_title ?? "").isEmpty
        }
        let grouped:[String:[NexusWorkbenchRow]]=Dictionary(grouping:projectRows,by:{$0.session.project_id ?? ""})
        let ungrouped:[NexusWorkbenchRow]=recent.filter { row in
            row.session.project_id==nil || (row.session.project_title ?? "").isEmpty
        }
        return WorkbenchInventory(rows:rows,pinned:pinned,recent:recent,workers:workers,grouped:grouped,ungrouped:ungrouped)
    }
    private var workbenchList:some View {
        let snapshot=inventory
        return VStack(spacing:0) {
            filterStrip
            Divider()
            inventoryScroll(snapshot)
            newComposer
        }
    }
    private var filterStrip:some View {
        let agents:[NexusWorkbenchAgent]=work.agents.filter{$0.id != "super-agent" || $0.status_known==true}
        return ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:8) {
                filterChip(nil)
                ForEach(agents){a in filterChip(a)}
            }.padding(.horizontal,16).padding(.vertical,10)
        }
    }
    private func inventoryScroll(_ snapshot:WorkbenchInventory)->some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:4) {
                inventoryLoading(snapshot)
                pinnedSection(snapshot.pinned)
                recentSection(snapshot)
                emptyInventorySection(snapshot)
                listErrorSection
                workersSection(snapshot.workers)
                connectionSection(snapshot)
            }.padding(.horizontal,20).padding(.bottom,14)
        }.refreshable{await refresh()}
    }
    @ViewBuilder private func inventoryLoading(_ snapshot:WorkbenchInventory)->some View {
        if work.fetchingInventory && snapshot.rows.isEmpty {
            ProgressView().frame(maxWidth:.infinity).padding(16)
        }
    }
    @ViewBuilder private func pinnedSection(_ pins:[NexusWorkbenchRow])->some View {
        if !pins.isEmpty {
            Button {withAnimation(.easeOut(duration:0.15)){pinnedOpen.toggle()}} label:{
                Label("置顶",systemImage:pinnedOpen ? "chevron.down":"chevron.right").font(.headline)
            }.buttonStyle(.plain).padding(.top,14).padding(.bottom,8)
            if pinnedOpen {ForEach(pins){item in row(item)}}
        }
    }
    @ViewBuilder private func recentSection(_ snapshot:WorkbenchInventory)->some View {
        if !snapshot.recent.isEmpty {
            projectSection(snapshot.grouped)
            Text("最近").font(.headline).padding(.top,14).padding(.bottom,8)
            ForEach(snapshot.ungrouped){item in row(item)}
        }
    }
    @ViewBuilder private func projectSection(_ groups:[String:[NexusWorkbenchRow]])->some View {
        if !groups.isEmpty {
            Text("项目").font(.headline).padding(.top,14).padding(.bottom,8)
            ForEach(groups.keys.sorted(),id:\.self){key in
                projectGroup(groups[key] ?? [])
            }
        }
    }
    private func projectGroup(_ items:[NexusWorkbenchRow])->some View {
        let title:String=items.first?.session.project_title ?? "工程"
        return DisclosureGroup {
            ForEach(items){item in row(item)}
        } label:{
            Label(title,systemImage:"folder").font(.body)
        }.padding(.vertical,10)
    }
    @ViewBuilder private func emptyInventorySection(_ snapshot:WorkbenchInventory)->some View {
        if snapshot.rows.isEmpty && !work.fetchingInventory {
            if let agent=work.agents.first(where:{$0.id==filterAgent}),!agent.permits("list_sessions") {
                empty("会话暂不可读取","可以使用原工作区，或等待连接恢复。")
            } else {
                empty("暂无可见会话","创建新工作，或下拉刷新。")
            }
        }
    }
    @ViewBuilder private var listErrorSection:some View {
        if work.listErrors[filterAgent ?? ""] != nil || (filterAgent==nil && !work.listErrors.isEmpty) {
            Text("部分来源暂不可读取").font(.caption).foregroundStyle(.secondary).padding(.vertical,8)
        }
    }
    @ViewBuilder private func workersSection(_ workers:[NexusWorkbenchRow])->some View {
        if !workers.isEmpty {
            DisclosureGroup("关联的内部工作会话") {
                ForEach(workers){item in row(item)}
            }.font(.caption).foregroundStyle(.secondary).padding(.vertical,10)
        }
    }
    @ViewBuilder private func connectionSection(_ snapshot:WorkbenchInventory)->some View {
        if !snapshot.rows.isEmpty || !snapshot.workers.isEmpty {
            DisclosureGroup("历史范围与连接详情") {
                Text("显示各原代理当前提供的最近会话。置顶保存在当前登录的设备，各来源独立。").font(.caption)
                connectionRows
            }.font(.caption).foregroundStyle(.secondary).padding(.vertical,16)
        }
    }
    private var connectionRows:some View {
        let agents:[NexusWorkbenchAgent]=work.agents.filter{filterAgent==nil || $0.id==filterAgent}
        return ForEach(agents){agent in connectionRow(agent)}
    }
    private func connectionRow(_ agent:NexusWorkbenchAgent)->some View {
        let detail:String=agent.reason.map{" · "+$0} ?? ""
        return Text(agent.name+" · "+agent.statusLabel+detail).font(.caption)
    }
    private func filterChip(_ a:NexusWorkbenchAgent?)->some View {
        let active=filterAgent==a?.id
        return Button {
            filterAgent=a?.id
            work.selectAgent(a?.id)
            launchAgent=a?.id
        }label:{
            HStack(spacing:6) {
                if let a {Circle().fill(statusColor(a.status_known==true ? a.status:nil)).frame(width:7,height:7);Image(systemName:icon(a.device_id ?? a.kind))}
                Text(a?.name ?? "全部").font(.subheadline.weight(active ? .semibold:.regular))
            }.padding(.horizontal,13).padding(.vertical,9)
            .background(active ? Color.primary.opacity(0.08):Color.clear,in:Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected:[])
    }
    private func statusColor(_ status:String?)->Color{
        switch status?.lowercased() {
        case "running","active","streaming","working","online","connected":return .green
        case "queued","pending","blocked","awaiting_approval":return .orange
        case "offline","failed","error":return .red
        default:return .secondary
        }
    }
    private func icon(_ kind:String)->String{
        switch kind.lowercased(){case "mac","local","dsh-mac":return "laptopcomputer";case "device","zero":return "cpu";case "server","cloud","dsh","hermes","codex":return "cloud";default:return "link"}
    }
    private func empty(_ t:String,_ subt:String)->some View{
        VStack(alignment:.leading,spacing:8){Text(t).font(.headline);Text(subt).font(.footnote).foregroundStyle(.secondary)}
            .frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,18)
    }
    private func row(_ r:NexusWorkbenchRow)->some View{
        let permitted=work.visible(model,agent:r.agent.id,session:r.session.id)
        return Button{
            wantedMessage=nil;work.selectAgent(r.agent.id);work.selectSession(r.session.id)
        }label:{
            HStack(alignment:.center,spacing:10) {
                VStack(alignment:.leading,spacing:6) {
                    Text(permitted ? (r.session.title ?? "未命名会话"):"受保护会话").font(.body).lineLimit(2).foregroundStyle(.primary)
                    HStack(spacing:8) {
                        if filterAgent==nil {Text(r.agent.name)}
                        if r.session.status_known==true {Circle().fill(statusColor(r.session.status)).frame(width:6,height:6);Text(r.session.statusLabel)}
                        if permitted,let time=NexusWorkbenchDate.label(r.session.updated_at ?? r.session.created_at){Text(time)}
                    }.font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if work.isPinned(r){Image(systemName:"pin.fill").font(.caption).foregroundStyle(.secondary)}
            }.frame(maxWidth:.infinity,minHeight:60,alignment:.leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .contextMenu{
            if permitted {Button{work.togglePin(r,root:model)}label:{Label(work.isPinned(r) ? "取消置顶":"置顶",systemImage:work.isPinned(r) ? "pin.slash":"pin")}}
        }
        .accessibilityAddTraits(work.isPinned(r) ? .isSelected:[])
    }
    private var targetForLaunch:NexusWorkbenchAgent?{
        if let filterAgent{return availableLaunch.first{$0.id==filterAgent}}
        if let launchAgent{return availableLaunch.first{$0.id==launchAgent}}
        return availableLaunch.first
    }
    private var newComposer:some View{
        VStack(alignment:.leading,spacing:6){
            if filterAgent==nil && !availableLaunch.isEmpty {
                Menu {
                    ForEach(availableLaunch){a in Button(a.name){launchAgent=a.id}}
                }label:{Label(targetForLaunch?.name ?? "选择智能体",systemImage:"chevron.down").font(.caption)}
            }
            HStack(alignment:.bottom,spacing:10){
                TextField(targetForLaunch.map{"在 "+$0.name+" 上工作"} ?? "等待可创建会话的智能体",text:$newTask,axis:.vertical).lineLimit(1...5)
                Button {
                    guard let a=targetForLaunch else{return}
                    let original=newTask
                    Task {await work.startNewTask(model,agent:a.id,text:original);if work.activeSession != nil && newTask==original{newTask=""}}
                }label:{Image(systemName:"arrow.up.circle.fill").font(.title2)}
                .disabled(work.writing || targetForLaunch==nil || newTask.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("创建并执行任务")
            }
        }.padding(14).nexusControlGlass(radius:23,interactive:false).padding(.horizontal,14).padding(.vertical,8)
    }
    private func applySearchTarget() {
        guard let target=searchNavigation.target,target.server==model.serverURL,target.owner==model.cookie,
              let a=work.agents.first(where:{$0.id==target.agent}),work.visible(model,agent:a.id,session:target.session) else{return}
        filterAgent=a.id;work.selectAgent(a.id);wantedMessage=target.messageID;initialScroll=false;work.selectSession(target.session)
        searchNavigation.target=nil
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
            ScrollViewReader {proxy in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:18){
                        if work.approvals.contains(where:\.pending){
                            Button{permissionSheet=true}label:{Label("有待确认的审批",systemImage:"shield.lefthalf.filled").foregroundStyle(.orange).frame(maxWidth:.infinity,alignment:.leading)}
                                .padding(.vertical,10)
                        }
                        if work.messages.isEmpty && work.state==nil {ProgressView().frame(maxWidth:.infinity).padding(24)}
                        ForEach(Array(work.messages.enumerated()),id:\.offset){item in
                            let message=item.element
                            if let body=message.body {
                                messageRow(message,body:body,a:a,sid:sid)
                                    .id(message.identity ?? "message-offset-"+String(item.offset))
                            }
                        }
                        let unresolvedStream=(!work.streamedText.isEmpty && !work.messages.contains{$0.role=="assistant" && $0.request_id != nil && $0.request_id==work.requestID})
                        if work.writing || unresolvedStream {
                            VStack(alignment:.leading,spacing:8){
                                if work.writing {Label(work.streamStage,systemImage:"ellipsis").font(.caption).foregroundStyle(.secondary)}
                                if let request=work.requestID,work.writing,a.permits("tool_trace"),["hermes","dsh"].contains(a.id) {
                                    NexusTracePanel(model:model,scope:a.id,session:sid,requestID:request,active:true,compact:true)
                                }
                                if unresolvedStream {MarkdownText(work.streamedText)}
                            }
                        }
                        if work.state != nil {
                            DisclosureGroup("会话级执行历史（不计入单轮统计）") {
                                if a.permits("tool_trace"),["hermes","dsh"].contains(a.id) {NexusTracePanel(model:model,scope:a.id,session:sid,requestID:nil,compact:true)}
                                if let note=work.eventNote {Text(note).font(.caption).foregroundStyle(.secondary)}
                                ForEach(work.events){event in
                                    VStack(alignment:.leading,spacing:4){
                                        HStack{Text(event.title).font(.caption.weight(.semibold));Spacer();if let ts=NexusWorkbenchDate.label(event.ts){Text(ts).font(.caption2).foregroundStyle(.secondary)}}
                                        if let line=event.preview{Text(line).font(.caption).textSelection(.enabled)}
                                    }.padding(.vertical,5)
                                }
                            }.font(.caption).foregroundStyle(.secondary)
                            DisclosureGroup("历史范围与状态") {
                                Text(work.state?.session?.statusLabel ?? "状态未知")
                                if let n=work.historyNote {Text(n)}
                                if let n=work.state?.reason {Text(n)}
                            }.font(.caption).foregroundStyle(.secondary)
                        }
                        Color.clear.frame(height:1).id("workbench-end")
                    }.padding(.horizontal,18).padding(.vertical,12)
                }.refreshable{await work.refreshState(model)}
                .scrollDismissesKeyboard(.interactively)
                .onChange(of:work.messages.count){_ in position(proxy)}
                .onChange(of:wantedMessage){_ in position(proxy)}
                .onAppear{position(proxy)}
                .overlay(alignment:.bottomTrailing){
                    Button {withAnimation{proxy.scrollTo("workbench-end",anchor:.bottom)}}label:{
                        Image(systemName:"arrow.down").font(.body.weight(.semibold)).frame(width:40,height:40).nexusControlGlass(radius:20,interactive:true)
                    }.buttonStyle(.plain).accessibilityLabel("跳到最新回复").padding(10)
                }
            }
            if a.permits("continue_session"){
                HStack(alignment:.bottom){
                    TextField("在 "+a.name+" 上工作",text:$work.draft,axis:.vertical).lineLimit(1...5)
                    if work.writing && a.permits("stop_session"){
                        Button{stopConfirm=true}label:{Image(systemName:"stop.circle.fill").font(.title2)}
                            .disabled(work.stopping || (a.id=="dsh-mac" && work.taskID==nil))
                            .accessibilityLabel("停止当前执行")
                    } else {
                        Button{Task{await work.write(model,operation:"continue_session")}}label:{Image(systemName:"arrow.up.circle.fill").font(.title2)}
                            .accessibilityLabel("发送跟进").disabled(work.writing || work.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    }
                }.padding(13).nexusControlGlass(radius:23,interactive:false).padding(.horizontal,12).padding(.vertical,8)
            }else{Text("暂不支持在这里继续发送").font(.footnote).foregroundStyle(.secondary).padding(12)}
        }
    }
    private func position(_ proxy:ScrollViewProxy){
        if let wantedMessage {
            if let match=work.messages.first(where:{$0.identity==wantedMessage || $0.id?.stringValue==wantedMessage}),let id=match.identity {
                proxy.scrollTo(id,anchor:.center);initialScroll=true;self.wantedMessage=nil
            }
            return
        }
        guard !initialScroll,!work.messages.isEmpty else{return}
        initialScroll=true;proxy.scrollTo("workbench-end",anchor:.bottom)
    }
    private func messageRow(_ m:NexusWorkbenchMessage,body:String,a:NexusWorkbenchAgent,sid:String)->some View {
        VStack(alignment:m.role=="user" ? .trailing:.leading,spacing:8){
            if m.role=="user" {
                Text(body).textSelection(.enabled).padding(12)
                    .background(Color.accentColor.opacity(0.09),in:RoundedRectangle(cornerRadius:20))
                    .frame(maxWidth:.infinity,alignment:.trailing)
            }else{
                if let duration=NexusWorkbenchPresentation.timeLabel(m.duration_ms) {
                    Text(duration).font(.caption).foregroundStyle(.secondary)
                }
                if m.role=="assistant",let request=m.request_id,!request.isEmpty,a.permits("tool_trace"),["hermes","dsh"].contains(a.id) {
                    NexusTracePanel(model:model,scope:a.id,session:sid,requestID:request,active:false,compact:true)
                }
                MarkdownText(body).frame(maxWidth:.infinity,alignment:.leading)
            }
            HStack(spacing:14){
                Button{NexusPlatform.copy(body)}label:{Image(systemName:"doc.on.doc")}.buttonStyle(.plain).accessibilityLabel("复制消息")
                if let date=m.date {Text(date.formatted(.dateTime.hour().minute()))}
            }.font(.caption).foregroundStyle(.secondary)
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
