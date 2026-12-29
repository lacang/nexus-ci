import SwiftUI
import UniformTypeIdentifiers
import CoreGraphics
#if os(iOS)
import PhotosUI
#endif

/// One native Agent workspace. The original sites are contextual web covers.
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
    @State private var stopTarget:NexusWorkbenchRouteProof?
    @State private var releaseRetryConfirm=false
    @State private var releaseRetryTarget:NexusWorkbenchRouteProof?
    @State private var releaseCreationConfirm=false
    @State private var releaseCreationTarget:NexusComposerScope?
    @State private var createTarget:NexusComposerScope?
    @State private var pollID=UUID()
    @State private var filterAgent:String?
    @State private var launchAgent:String?
    @State private var newTask=""
    @State private var newDraftAgent:String?
    @State private var initialScroll=false
    @State private var wantedMessage:String?
    @State private var pinnedOpen=true
    @ObservedObject private var searchNavigation=NexusGlobalSearchNavigation.shared
    @State private var diagnosticsSheet=false
    @State private var tailVisible=true
    @State private var followAfterSend=false
    @State private var filePicker=false
    @State private var fileTarget:NexusComposerScope?
    @State private var fileKind="text"
    @State private var newPhotos:[NexusWorkbenchPhoto]=[]
    @State private var newEpoch=UUID()
    @State private var selectedPicture:NexusWorkbenchPicture?
    #if os(iOS)
    @State private var showPhotos=false
    @State private var photoItems:[PhotosPickerItem]=[]
    #endif
    @State private var composerProblem:String?
    @FocusState private var detailFocused:Bool
    #if os(iOS)
    @StateObject private var dictation=NexusInlineDictation()
    #endif
    var body:some View {modalContent.preference(key:NexusNativeChatDepthKey.self,value:work.activeSession != nil)}
    private var mainContent:some View {
        VStack(spacing:0) {
            header
            if let a=work.agent,let sid=work.activeSession {
                if work.visible(model,agent:a.id,session:sid) {detail(a,sid)}
                else {protectedView(a,sid)}
            } else {workbenchList}
        }.background(Color.chatPaper)
    }
    private var observedContent:some View {
        mainContent
        .task(id:pollID){guard phase == .active else{return};await work.refreshAgents(model);applyInitialAgent();applySearchTarget();await work.refreshInventory(model)}
        .onChange(of:model.nativeWorkbenchInitialAgent){_ in applyInitialAgent()}
        .onChange(of:work.agents.map(\.id)){ids in
            if let filterAgent,!ids.contains(filterAgent),work.agentsPhase == .ready {self.filterAgent=nil;launchAgent=nil}
            applyInitialAgent();applySearchTarget()
        }
        .onChange(of:searchNavigation.target?.session){_ in applySearchTarget()}
        .onChange(of:searchNavigation.target?.messageID){_ in applySearchTarget()}
        .task(id:work.activeAgent){if work.activeAgent != nil,phase == .active {await work.refreshSessions(model)}}
        .task(id:phase == .active ? work.activeSession:nil){
            guard phase == .active,work.activeSession != nil else{return}
            while !Task.isCancelled && phase == .active {
                await work.refreshState(model)
                try? await Task.sleep(nanoseconds:2_500_000_000)
            }
        }
        .onChange(of:phase){ p in
            if p == .background {saveNewDraft();work.reset(preserveDrafts:model.authenticated && !model.locked);permissionSheet=false;pending=nil;stopConfirm=false;invalidateComposer();invalidateNewComposer();newDraftAgent=nil;newTask=""}
            else if p == .active {pollID=UUID()}
        }
        .onChange(of:model.serverURL){_ in reset();invalidateNewComposer()}
        .onChange(of:model.cookie){_ in reset();invalidateNewComposer()}
        .onDisappear {
            #if os(iOS)
            if model.showNativeWorkbench && model.webSite != nil {return}
            #endif
            saveNewDraft();newDraftAgent=nil;newTask="";work.reset(preserveDrafts:model.authenticated && !model.locked);permissionSheet=false;pending=nil;invalidateComposer();invalidateNewComposer()
        }

    }
    private var modalContent:some View {
        observedContent
        .sheet(isPresented:$permissionSheet,onDismiss:{
            if approvalAgent==work.activeAgent && approvalSession==work.activeSession {pending=stagedApproval}
            stagedApproval=nil
        }){permissions}
        .onChange(of:work.activeAgent){_ in clearApprovals();clearRunDialogs()}
        .onChange(of:work.activeSession){_ in clearApprovals();clearRunDialogs();initialScroll=false;tailVisible=true;followAfterSend=false;invalidateComposer()}
        .onChange(of:work.activeAgent){_ in invalidateComposer()}
        .onChange(of:model.serverURL){_ in invalidateComposer()}
        .onChange(of:model.cookie){_ in invalidateComposer()}
        .onChange(of:privacy.policy.epoch){_ in NexusNativeWorkbenchDraftStore.shared.clear();invalidateComposer();invalidateNewComposer();work.draftPhotos=[];newDraftAgent=nil}
        .sheet(isPresented:$diagnosticsSheet){diagnostics}
        .fileImporter(isPresented:$filePicker,allowedContentTypes:fileKind=="image" ? [.image]:[.plainText,.sourceCode,.json],allowsMultipleSelection:fileKind=="image"){result in attachFiles(result)}
        #if os(iOS)
        .photosPicker(isPresented:$showPhotos,selection:$photoItems,maxSelectionCount:nil,matching:.images)
        .onChange(of:photoItems){items in importPhotos(items)}
        #endif
        .sheet(item:$selectedPicture){selection in pictureSheet(selection)}
        .onChange(of:targetForLaunch?.id){agent in syncNewDraft(agent)}
        .onChange(of:model.locked){locked in if locked{reset();invalidateComposer();invalidateNewComposer()}}
        .sheet(isPresented:$createSheet){
            NavigationStack{
                Form {
                    Section("新会话"){TextField("会话名称（可选）",text:$title)}
                    Section{Button("创建"){
                        guard let origin=createTarget,origin==creationUIContext() else{return}
                        let name=title.isEmpty ? nil:title;createSheet=false
                        Task{guard origin==creationUIContext() else{return};await work.write(model,operation:"create_session",title:name)}
                    }.disabled(work.writing || work.unconfirmedCreationAgent != nil)}
                    Text(work.agent?.name ?? "未选智能体").font(.footnote).foregroundStyle(.secondary)
                }.scrollDismissesKeyboard(.interactively).navigationTitle("创建会话").toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){createSheet=false}}}
            }.presentationDetents([.medium,.large])
        }
        .alert("确定停止当前会话？",isPresented:$stopConfirm) {
            Button("停止",role:.destructive){
                guard let expected=stopTarget,expected==work.routeProof(model) else{return};stopTarget=nil
                Task{await work.write(model,operation:"stop_session",expectedRoute:expected)}
            }
            Button("取消",role:.cancel){stopTarget=nil}
        }message:{Text("只提交停止请求。是否真正停止以服务端状态为准。")}
        .alert("不再重试原请求？",isPresented:$releaseRetryConfirm){
            Button("仅恢复编辑",role:.destructive){if let expected=releaseRetryTarget{work.releaseUnconfirmedDraft(model,expected:expected)};releaseRetryTarget=nil}
            Button("取消",role:.cancel){releaseRetryTarget=nil}
        }message:{Text("此操作不会取消原代理任务，也不会发送消息。上一次可能已经执行，请先核对历史。")}
        .alert("新会话创建结果未确认",isPresented:$releaseCreationConfirm){
            Button("已核对，允许新建",role:.destructive){
                guard let target=releaseCreationTarget,target==creationUIContext(ignoreSelected:true),let a=work.unconfirmedCreationAgent else{return}
                work.releaseUnconfirmedCreation(model,agent:a);releaseCreationTarget=nil
            }
            Button("取消",role:.cancel){releaseCreationTarget=nil}
        }message:{Text("上次创建可能已经成功。建议先刷新列表并打开对应会话，避免创建两个相同会话。")}
        .alert("确认审批决定",isPresented:Binding(get:{pending != nil},set:{if !$0 {pending=nil}})){
            Button(choice=="approve" ? "批准本次请求":"拒绝本次请求",role:choice=="reject" ? .destructive:nil){
                if let item=pending,approvalAgent==work.activeAgent,approvalSession==work.activeSession,let expected=work.routeProof(model) {let decision=choice;pending=nil;Task{await work.write(model,operation:"approval_submit",approval:item,decision:decision,expectedRoute:expected)}}
            }
            Button("取消",role:.cancel){pending=nil}
        }message:{Text(pending.map{"\($0.title ?? $0.kind ?? "审批")\n请求 \($0.id)\n范围：\($0.scope?.displayText ?? "未提供范围，请核实后批准")"} ?? "")}

    }
    private var header:some View {
        ZStack(alignment:.top){
            NexusChatTopMaterial(height:68).allowsHitTesting(false).accessibilityHidden(true)
            if work.activeSession != nil {
                HStack(spacing:10){
                    Button{detailFocused=false;work.selectSession(nil)}label:{
                        Image(systemName:"chevron.left").font(.body.weight(.semibold)).frame(width:44,height:44)
                            .nexusControlGlass(radius:22)
                            .contentShape(Rectangle())
                    }.accessibilityLabel("返回会话列表").accessibilityIdentifier("workbench.return")
                    VStack(alignment:.leading,spacing:3){
                        Text(activeTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                        if let a=work.agent{Text(a.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                    }
                    Spacer(minLength:0)
                    HStack(spacing:0){
                        #if os(iOS)
                        if composerScope() != nil {
                            Button{startDictation()}label:{Image(systemName:"waveform").frame(width:44,height:44)}
                                .accessibilityLabel("语音听写").disabled(dictation.engaged)
                        }
                        #endif
                        headerMenu
                    }.nexusControlGlass(radius:22)
                }.padding(.horizontal,16).padding(.top,5).padding(.bottom,8)
            }else{
                ZStack {
                    Text("Agent").font(.headline)
                    HStack{
                        Button{model.drawerOpen=true}label:{
                            Image(systemName:"line.3.horizontal.decrease").font(.body.weight(.semibold))
                                .frame(width:44,height:44).nexusControlGlass(radius:22)
                        }.accessibilityLabel("打开侧边栏")
                        Spacer()
                        HStack(spacing:0){
                            #if os(iOS)
                            originalWebControl
                            #endif
                            headerMenu
                        }.nexusControlGlass(radius:22)
                    }
                }.padding(.horizontal,16).padding(.top,5).padding(.bottom,8)
            }
        }.frame(height:64,alignment:.top).foregroundStyle(.primary).buttonStyle(.plain)
    }
    #if os(iOS)
    private var originalWebControl:some View {
        Button { model.openDSHWebHub(agent:filterAgent) } label:{
            Image(systemName:"globe").font(.body.weight(.semibold)).frame(width:44,height:44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(MobileSite.workbenchSite(agent:filterAgent).map{$0.tabTitle+" 原版网页"} ?? "原版网页工作区")
        .accessibilityHint("原站独立登录，关闭后回到智能体工作台")
        .accessibilityIdentifier("workbench.web")
        .disabled(!model.authenticated || model.locked)
    }
    #endif
    private var activeTitle:String {
        (work.state?.session ?? work.sessions.first(where:{$0.id==work.activeSession}))?.displayTitle ?? "会话"
    }
    private var headerMenu:some View {
        Menu {
            Button{Task{await refresh()}}label:{Label("刷新",systemImage:"arrow.clockwise")}
            if work.activeSession != nil{
                Button{permissionSheet=true}label:{Label("权限与审批",systemImage:"lock.shield")}
                if work.agent?.permits("stop_session")==true && work.runInProgress {
                    Button(role:.destructive){requestStop()}label:{Label("停止当前执行",systemImage:"stop.circle")}.disabled(!work.canRequestStop)
                }
                Button{diagnosticsSheet=true}label:{Label("会话详情",systemImage:"info.circle")}
                #if os(iOS)
                if let a=work.agent,let sid=work.activeSession,work.visible(model,agent:a.id,session:sid),let site=MobileSite.workbenchSite(agent:a.id) {
                    Button{model.openDSHWebHub(agent:a.id)}label:{Label(site.tabTitle+" 原版网页",systemImage:"globe")}
                }
                #endif
            }else{
                if work.agent?.permits("create_session")==true {
                    Button{guard let target=creationUIContext() else{return};createTarget=target;title="";createSheet=true}label:{Label("创建会话",systemImage:"square.and.pencil")}
                        .disabled(work.unconfirmedCreationAgent != nil || work.writing)
                }
                Button{diagnosticsSheet=true}label:{Label("连接详情",systemImage:"info.circle")}
            }
        }label:{Image(systemName:"ellipsis").font(.body.weight(.semibold)).frame(width:44,height:44).contentShape(Rectangle())}
        .accessibilityLabel("更多")
    }
    private var diagnostics:some View {
        NavigationStack {
            List {
                Section("状态") {
                    if work.activeSession==nil {connectionRows}
                    else{Text(work.state?.session?.statusLabel ?? "状态未知")}
                    if let n=work.notice{Text(n).font(.caption)}
                    if let n=work.historyNote{Text(n).font(.caption)}
                    if let n=work.state?.reason{Text(n).font(.caption)}
                }
                if work.activeSession==nil,!inventory.workers.isEmpty {
                    Section("内部工作会话") {
                        ForEach(inventory.workers){r in
                            Button{
                                diagnosticsSheet=false;work.selectAgent(r.agent.id);work.selectSession(r.session.id)
                            }label:{Text(work.visible(model,agent:r.agent.id,session:r.session.id) ? r.session.displayTitle:"受保护会话")}
                        }
                    }
                }
                if let a=work.agent,let sid=work.activeSession,work.visible(model,agent:a.id,session:sid) {
                    if !work.pendingReplies.isEmpty || (!work.streamedText.isEmpty && work.visibleStreamText.isEmpty){
                        Section("未关联的临时回复") {
                            ForEach(work.pendingReplies){reply in Text(reply.text).textSelection(.enabled)}
                            if !work.streamedText.isEmpty && work.visibleStreamText.isEmpty {Text(work.streamedText).textSelection(.enabled)}
                        }
                    }
                    Section("会话工具历史") {
                        if a.permits("tool_trace"),["hermes","dsh"].contains(a.id) {
                            NexusTracePanel(model:model,scope:a.id,session:sid)
                        }
                    }
                    Section("执行记录") {
                        if let n=work.eventNote{Text(n).font(.caption)}
                        ForEach(work.events){event in
                            VStack(alignment:.leading,spacing:5) {
                                Text(event.title).font(.caption.weight(.semibold))
                                if let time=NexusWorkbenchDate.label(event.ts){Text(time).font(.caption2).foregroundStyle(.secondary)}
                                if let line=event.preview{Text(line).font(.caption).textSelection(.enabled)}
                            }
                        }
                    }
                }
            }.scrollDismissesKeyboard(.interactively).navigationTitle("会话详情").toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){diagnosticsSheet=false}}}
        }
    }
    private func composerScope()->NexusComposerScope? {
        guard phase == .active,model.authenticated,!model.locked,!work.writing,!work.runInProgress,!work.retryBlocked,
              let a=work.agent,let sid=work.activeSession,work.visible(model,agent:a.id,session:sid),
              a.permits("continue_session") else{return nil}
        return NexusComposerScope(server:model.serverURL,login:model.cookie,session:a.id+":"+sid,turn:work.composerEpoch.uuidString,privacyEpoch:privacy.policy.epoch)
    }
    private func invalidateComposer() {
        fileTarget=nil;composerProblem=nil;selectedPicture=nil
        #if os(iOS)
        photoItems=[];showPhotos=false
        #endif
        #if os(iOS)
        dictation.invalidate()
        #endif
    }
    #if os(iOS)
    private func startDictation() {
        guard let scope=composerScope(),!dictation.engaged else{return}
        dictation.start(scope:scope,base:work.draft,current:{composerScope()},read:{work.draft},commit:{work.draft=$0},send:{sendDraft()})
    }
    #endif
    private func sendDraft(){
        guard let origin=composerScope(),let expected=work.routeProof(model),(!work.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !work.draftPhotos.isEmpty) else{return}
        let text=work.draft,photos=work.draftPhotos
        composerProblem=nil;followAfterSend=true;tailVisible=true
        Task{guard origin==composerScope(),work.draft==text,work.draftPhotos==photos else{return};await work.write(model,operation:"continue_session",expectedRoute:expected)}
    }
    private func newComposerScope()->NexusComposerScope? {
        guard phase == .active,model.authenticated,!model.locked,!work.writing,work.activeSession==nil,work.unconfirmedCreationAgent==nil,
              let a=targetForLaunch else{return nil}
        return NexusComposerScope(server:model.serverURL,login:model.cookie,session:"new:"+a.id,turn:newEpoch.uuidString,privacyEpoch:privacy.policy.epoch)
    }
    private func currentMediaScope()->NexusComposerScope? {work.activeSession==nil ? newComposerScope():composerScope()}
    private func draftScopeOwner()->String? {
        guard model.authenticated,!model.locked else{return nil}
        return NexusTaskEventCursor.scope(server:model.serverURL,cookie:model.cookie)
    }
    private func saveNewDraft() {
        guard let owner=draftScopeOwner(),let agent=newDraftAgent else{return}
        NexusNativeWorkbenchDraftStore.shared.save(owner:owner,key:NexusNativeWorkbenchDraftStore.newKey(agent),value:.init(text:newTask,photos:newPhotos))
    }
    private func syncNewDraft(_ agent:String?) {
        guard newDraftAgent != agent else{return}
        let previouslyAssigned=newDraftAgent != nil
        saveNewDraft();invalidateNewComposer();newDraftAgent=agent
        if previouslyAssigned {newTask=""}
        if let owner=draftScopeOwner(),let agent,let saved=NexusNativeWorkbenchDraftStore.shared.read(owner:owner,key:NexusNativeWorkbenchDraftStore.newKey(agent)),newTask.isEmpty {
            newTask=saved.text;newPhotos=saved.photos
        }
    }
    private func invalidateNewComposer(){
        newEpoch=UUID();newPhotos=[];fileTarget=nil
        #if os(iOS)
        photoItems=[];showPhotos=false;dictation.invalidate()
        #endif
    }
    private var permitsImageInput:Bool {
        (work.activeSession==nil ? targetForLaunch:work.agent)?.permits("image_input")==true
    }
    private func selectFile(kind:String){
        guard let scope=currentMediaScope(),kind != "image" || permitsImageInput else{return}
        fileTarget=scope;fileKind=kind;filePicker=true
    }
    private func attachFiles(_ result:Result<[URL],Error>){
        guard let scope=fileTarget,scope==currentMediaScope() else{fileTarget=nil;return}
        if fileKind=="image" {
            do {
                let urls=try result.get()
                Task {
                    var photos=[NexusWorkbenchPhoto]()
                    for url in urls {
                        guard fileTarget==scope,currentMediaScope()==scope else{return}
                        let access=url.startAccessingSecurityScopedResource()
                        defer{if access{url.stopAccessingSecurityScopedResource()}}
                        let photo=await Task.detached(priority:.userInitiated){()->NexusWorkbenchPhoto? in
                            guard let n=(try? url.resourceValues(forKeys:[.fileSizeKey]))?.fileSize,(1...20_000_000).contains(n),
                                  let data=try? Data(contentsOf:url) else{return nil}
                            return NexusWorkbenchPhoto.normalize(data)
                        }.value
                        guard let photo else{continue}
                        photos.append(photo)
                    }
                    acceptPhotos(photos,scope:scope,attempted:urls.count)
                }
            }catch{fileTarget=nil;composerProblem="未能读取所选图片。"}
            return
        }
        defer{fileTarget=nil}
        do{
            guard let url=try result.get().first else{return}
            let access=url.startAccessingSecurityScopedResource()
            defer{if access{url.stopAccessingSecurityScopedResource()}}
            let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
            guard size>0,size<=65536,let text=String(data:try Data(contentsOf:url),encoding:.utf8) else{
                composerProblem="请选择可读取的小型 UTF-8 文字文件。";return
            }
            let extra="\n\n文件："+url.lastPathComponent+"\n"+text
            if work.activeSession==nil {
                guard newTask.count+extra.count<=20000 else{composerProblem="加入文件后超过消息长度。";return}
                newTask+=extra
            }else{
                guard work.draft.count+extra.count<=20000 else{composerProblem="加入文件后超过消息长度。";return}
                work.draft+=extra
            }
            composerProblem=nil
        }catch{composerProblem="未能读取所选文件。"}
    }
    private func acceptPhotos(_ photos:[NexusWorkbenchPhoto],scope:NexusComposerScope,attempted:Int){
        guard fileTarget==scope,currentMediaScope()==scope,permitsImageInput else{return}
        fileTarget=nil
        if photos.isEmpty{composerProblem="未能添加图片；请选择有效的图片文件。";return}
        if work.activeSession==nil {newPhotos+=photos}
        else {work.draftPhotos+=photos}
        composerProblem=photos.count<attempted ? "已添加 \(photos.count)/\(attempted) 张；其余图片无法读取，未悄悄丢弃。":nil
    }
    #if os(iOS)
    private func selectPhotos(){
        guard permitsImageInput,let scope=currentMediaScope() else{return}
        fileTarget=scope;photoItems=[];showPhotos=true
    }
    private func importPhotos(_ items:[PhotosPickerItem]){
        guard !items.isEmpty,let scope=fileTarget,scope==currentMediaScope(),permitsImageInput else{return}
        Task{
            var photos=[NexusWorkbenchPhoto]()
            for item in items {
                guard fileTarget==scope,currentMediaScope()==scope else{return}
                guard let data=try? await item.loadTransferable(type:Data.self),
                      let photo=await Task.detached(priority:.userInitiated,operation:{NexusWorkbenchPhoto.normalize(data)}).value else{continue}
                photos.append(photo)
            }
            acceptPhotos(photos,scope:scope,attempted:items.count)
            photoItems=[]
        }
    }
    #endif
    private var addMenu:some View {
        Menu {
            #if os(iOS)
            if permitsImageInput{Button{selectPhotos()}label:{Label("照片",systemImage:"photo.on.rectangle")}}
            #endif
            if permitsImageInput {Button{selectFile(kind:"image")}label:{Label("图片文件",systemImage:"photo")}}
            Button{selectFile(kind:"text")}label:{Label("导入文字文件",systemImage:"doc")}
        }label:{Image(systemName:"plus").font(.title3.weight(.medium)).frame(width:36,height:36)}
        .disabled(currentMediaScope()==nil).accessibilityLabel("添加附件")
    }
    private func photoTray(_ photos:[NexusWorkbenchPhoto],remove:@escaping (UUID)->Void)->some View {
        ScrollView(.horizontal,showsIndicators:false){
            LazyHStack(spacing:8){
                ForEach(photos){photo in
                    ZStack(alignment:.topTrailing){
                        if let image=photo.thumbnail {
                            Image(decorative:image,scale:1).resizable().scaledToFill().frame(width:64,height:64).clipped()
                                .clipShape(RoundedRectangle(cornerRadius:10))
                        }
                        Button{remove(photo.id)}label:{
                            Image(systemName:"xmark.circle.fill").font(.body).symbolRenderingMode(.palette)
                                .foregroundStyle(Color.white,Color.black.opacity(0.65)).padding(3)
                        }.buttonStyle(.plain).disabled(work.writing).accessibilityLabel("移除图片")
                    }
                }
            }.padding(.top,4)
        }
    }
    private func requestStop() {
        guard work.canRequestStop,let proof=work.routeProof(model) else{return}
        stopTarget=proof;stopConfirm=true
    }
    private func clearRunDialogs() {
        stopConfirm=false;stopTarget=nil;releaseRetryConfirm=false;releaseRetryTarget=nil
        releaseCreationConfirm=false;releaseCreationTarget=nil
    }
    private func creationUIContext(ignoreSelected:Bool=false)->NexusComposerScope? {
        guard phase == .active,model.authenticated,!model.locked,work.activeSession==nil else{return nil}
        let agent=ignoreSelected ? work.unconfirmedCreationAgent:work.agent?.id
        guard let agent else{return nil}
        return NexusComposerScope(server:model.serverURL,login:model.cookie,session:"create:"+agent,turn:newEpoch.uuidString,privacyEpoch:privacy.policy.epoch)
    }
    private func clearApprovals(){pending=nil;stagedApproval=nil;approvalAgent=nil;approvalSession=nil;permissionSheet=false}
    private func stageApproval(_ request:NexusWorkbenchApproval,_ decision:String){
        choice=decision;approvalAgent=work.activeAgent;approvalSession=work.activeSession;stagedApproval=request;permissionSheet=false
    }
    private func reset(){work.reset();clearApprovals();clearRunDialogs();createSheet=false;createTarget=nil;newTask="";newDraftAgent=nil;filterAgent=nil;launchAgent=nil;wantedMessage=nil;pollID=UUID()}
    private func refresh() async {
        await work.refreshAgents(model)
        applyInitialAgent();applySearchTarget()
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
            row.session.project_id != nil && !(row.session.project_title ?? "").isEmpty && work.visible(model,agent:row.agent.id,session:row.session.id)
        }
        let grouped:[String:[NexusWorkbenchRow]]=Dictionary(grouping:projectRows,by:{$0.session.project_id ?? ""})
        let projectIDs=Set(projectRows.map(\.id))
        let ungrouped:[NexusWorkbenchRow]=recent.filter{!projectIDs.contains($0.id)}
        return WorkbenchInventory(rows:rows,pinned:pinned,recent:recent,workers:workers,grouped:grouped,ungrouped:ungrouped)
    }
    private var workbenchList:some View {
        let snapshot=inventory
        return VStack(spacing:0) {
            filterStrip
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
            }.padding(.horizontal,18).padding(.vertical,10)
        }
    }
    private func inventoryScroll(_ snapshot:WorkbenchInventory)->some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:6) {
                inventoryLoading(snapshot)
                inventoryNotice(snapshot)
                pendingSearchNotice
                pinnedSection(snapshot.pinned)
                recentSection(snapshot)
                emptyInventorySection(snapshot)
                listErrorSection
                // Internal workers and protocol/source notes live in the more-menu details.
            }.padding(.horizontal,20).padding(.bottom,14)
        }.refreshable{await refresh()}.scrollDismissesKeyboard(.interactively)
    }
    @ViewBuilder private func inventoryLoading(_ snapshot:WorkbenchInventory)->some View {
        if snapshot.rows.isEmpty && (work.agentsPhase.awaitingFirstResult || work.fetchingInventory) {
            HStack(spacing:8){ProgressView().controlSize(.small);Text("正在读取工作会话").font(.callout).foregroundStyle(.secondary)}
                .frame(maxWidth:.infinity).padding(20)
        }
    }
    @ViewBuilder private func inventoryNotice(_ snapshot:WorkbenchInventory)->some View {
        if let agent=work.unconfirmedCreationAgent {
            if work.creationInFlight {Text("正在创建会话…").font(.caption).foregroundStyle(.secondary)}
            else {
                VStack(alignment:.leading,spacing:8){
                    Text("新会话创建结果未确认").font(.callout).foregroundStyle(.secondary)
                    HStack {
                        Button("刷新列表"){Task{await refresh()}}
                        Button("核对后允许新建"){guard let target=creationUIContext(ignoreSelected:true),work.unconfirmedCreationAgent==agent else{return};releaseCreationTarget=target;releaseCreationConfirm=true}
                    }.font(.caption)
                }.padding(.vertical,8)
            }
        } else if work.agentsPhase == .failed {
            let title=snapshot.rows.isEmpty ? "暂时无法连接工作台":"暂时无法刷新，显示上次会话"
            retryRow(title){await refresh()}
        } else if let notice=work.notice,!notice.isEmpty {Text(notice).font(.caption).foregroundStyle(.secondary)}
    }
    @ViewBuilder private var pendingSearchNotice:some View {
        if let target=searchNavigation.target,target.server==model.serverURL,target.owner==model.cookie,
           work.agentsPhase == .ready,!work.agents.contains(where:{$0.id==target.agent}) {
            VStack(alignment:.leading,spacing:6){
                Text("目标智能体暂不可用").font(.callout)
                HStack{Button("重新连接"){Task{await refresh();applySearchTarget()}};Button("返回列表"){searchNavigation.target=nil}}
                    .font(.caption).buttonStyle(.borderless)
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,8)
        }
    }
    private func retryRow(_ title:String,action:@escaping @MainActor () async->Void)->some View {
        HStack(spacing:8){Text(title).font(.caption).foregroundStyle(.secondary);Spacer(minLength:8)
            Button("重试"){Task{await action()}}.font(.caption.weight(.semibold)).buttonStyle(.plain)
        }.padding(.vertical,8)
    }
    @ViewBuilder private func pinnedSection(_ pins:[NexusWorkbenchRow])->some View {
        if !pins.isEmpty {
            Button {withAnimation(.easeOut(duration:0.15)){pinnedOpen.toggle()}} label:{
                HStack(spacing:6){Text("置顶").font(.headline);Image(systemName:pinnedOpen ? "chevron.down":"chevron.right").font(.caption).foregroundStyle(.secondary)}
            }.buttonStyle(.plain).padding(.top,14).padding(.bottom,8)
            if pinnedOpen {ForEach(pins){item in row(item)}}
        }
    }
    @ViewBuilder private func recentSection(_ snapshot:WorkbenchInventory)->some View {
        if !snapshot.recent.isEmpty {
            projectSection(snapshot.grouped)
            if !snapshot.ungrouped.isEmpty {
                Text("最近").font(.headline).padding(.top,14).padding(.bottom,8)
                ForEach(snapshot.ungrouped){item in row(item)}
            }
        }
    }
    @ViewBuilder private func projectSection(_ groups:[String:[NexusWorkbenchRow]])->some View {
        if !groups.isEmpty {
            Text("项目").font(.headline).padding(.top,14).padding(.bottom,8)
            ForEach(NexusWorkbenchPresentation.projectOrder(groups),id:\.self){key in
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
        if snapshot.rows.isEmpty && !work.fetchingInventory && work.agentsPhase == .ready && work.listErrors[filterAgent ?? ""] == nil && (filterAgent != nil || work.listErrors.isEmpty) {
            if work.incompleteInventory.contains(filterAgent ?? "") || (filterAgent==nil && !work.incompleteInventory.isEmpty) {
                empty("暂未收到完整会话记录","可以下拉刷新，或通过原版网页入口查看支持的来源。")
            } else if let agent=work.agents.first(where:{$0.id==filterAgent}),!agent.permits("list_sessions") {
                empty("会话暂不可读取","当前来源未开放会话历史；可通过上方原版网页入口访问支持的来源。")
            } else {
                empty("暂无可见会话","创建新工作，或下拉刷新。")
            }
        }
    }
    @ViewBuilder private var listErrorSection:some View {
        if work.listErrors[filterAgent ?? ""] != nil || (filterAgent==nil && !work.listErrors.isEmpty) {
            retryRow(filterAgent == nil ? "部分来源暂不可读取":"该来源暂不可读取"){await refresh()}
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
                if let a {Circle().fill(statusColor(a.status_known==true ? a.status:nil)).frame(width:7,height:7);Image(systemName:icon(a.device_id ?? a.kind)).foregroundStyle(active ? Color.primary:Color.secondary)}
                Text(a?.name ?? "全部").font(.subheadline.weight(active ? .semibold:.regular)).foregroundStyle(active ? Color.primary:Color.secondary)
            }.padding(.horizontal,13).padding(.vertical,9)
            .background(active ? Color.primary.opacity(0.08):Color.clear,in:Capsule())
            .frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected:[])
        .accessibilityIdentifier("workbench.filter."+(a?.id ?? "all"))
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
                    Text(permitted ? r.session.displayTitle:"受保护会话").font(.body).lineLimit(2).foregroundStyle(.primary)
                    HStack(spacing:8) {
                        if filterAgent==nil {Text(r.agent.name)}
                        if r.session.status_known==true {Circle().fill(statusColor(r.session.status)).frame(width:6,height:6);Text(r.session.statusLabel)}
                        if permitted,let time=NexusWorkbenchDate.label(r.session.updated_at ?? r.session.created_at){Text(time)}
                    }.font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if work.isPinned(r){Image(systemName:"pin.fill").font(.caption).foregroundStyle(.secondary)}
            }.frame(maxWidth:.infinity,minHeight:52,alignment:.leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .contextMenu{
            if permitted {Button{work.togglePin(r,root:model)}label:{Label(work.isPinned(r) ? "取消置顶":"置顶",systemImage:work.isPinned(r) ? "pin.slash":"pin")}}
        }
        .accessibilityAddTraits(work.isPinned(r) ? .isSelected:[])
        .accessibilityIdentifier("workbench.row."+r.agent.id+"."+r.session.id)
    }
    private var targetForLaunch:NexusWorkbenchAgent?{
        if let filterAgent{return availableLaunch.first{$0.id==filterAgent}}
        if let launchAgent{return availableLaunch.first{$0.id==launchAgent}}
        return availableLaunch.first
    }
    private func sendNewTask(){
        guard let a=targetForLaunch,let origin=newComposerScope(),(!newTask.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !newPhotos.isEmpty) else{return}
        let original=newTask,photos=newPhotos
        fileTarget=nil
        Task {
            guard origin==newComposerScope() else{return}
            await work.startNewTask(model,agent:a.id,text:original,photos:photos,onTransferred:{
                guard model.serverURL==origin.server,model.cookie==origin.login,privacy.policy.epoch==origin.privacyEpoch,newEpoch.uuidString==origin.turn else{return}
                if newTask==original{newTask=""}
                let sent=Set(photos.map(\.id));newPhotos.removeAll{sent.contains($0.id)}
                saveNewDraft()
            })
        }
    }
    #if os(iOS)
    private func startNewDictation(){
        guard let scope=newComposerScope(),!dictation.engaged else{return}
        dictation.start(scope:scope,base:newTask,current:{newComposerScope()},read:{newTask},commit:{newTask=$0},send:{sendNewTask()})
    }
    #endif
    private var newComposer:some View{
        VStack(alignment:.leading,spacing:6){
            if let problem=composerProblem{Text(problem).font(.caption).foregroundStyle(.secondary)}
            if !newPhotos.isEmpty{photoTray(newPhotos){id in newPhotos.removeAll{$0.id==id}}}
            #if os(iOS)
            if dictation.engaged {
                NexusInlineDictationPreview(state:dictation,font:.body)
                NexusInlineDictationControls(state:dictation)
            }
            #endif
            HStack(alignment:.bottom,spacing:6){
                addMenu
                newTaskField
                #if os(iOS)
                if dictation.engaged{
                    Button{dictation.finish(send:true)}label:{Image(systemName:"arrow.up.circle.fill").font(.title2)}
                        .accessibilityLabel("完成听写并发送")
                }else if newTask.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && newPhotos.isEmpty {
                    Button{startNewDictation()}label:{Image(systemName:"mic").font(.title3).frame(width:36,height:36)}
                        .disabled(newComposerScope()==nil).accessibilityLabel("听写")
                }else {newSendButton}
                #else
                newSendButton
                #endif
            }
            if filterAgent==nil && (availableLaunch.count>1 || (targetForLaunch==nil && !availableLaunch.isEmpty)) {
                Menu {
                    ForEach(availableLaunch){a in Button(a.name){launchAgent=a.id}}
                }label:{Label(targetForLaunch?.name ?? "选择智能体",systemImage:"chevron.down").font(.caption)}
                    .padding(.leading,8)
            }
        }.padding(10).nexusControlGlass(radius:25,interactive:false).padding(.horizontal,18).padding(.vertical,8)
        .foregroundStyle(.primary)
    }
    @ViewBuilder private var newTaskField:some View {
        #if os(iOS)
        if !dictation.engaged{newTextField}
        #else
        newTextField
        #endif
    }
    private var newTextField:some View {
        TextField(targetForLaunch.map{"在 "+$0.name+" 上工作"} ?? (filterAgent == nil ? "请选择可用智能体":"当前来源暂不能发送"),text:$newTask,axis:.vertical)
            .font(.body).multilineTextAlignment(newTask.isEmpty ? .center:.leading).lineLimit(1...5)
            .accessibilityIdentifier("workbench.new.text")
            .padding(.vertical,6)
    }
    private var newSendButton:some View {
        Button{sendNewTask()}label:{Image(systemName:"arrow.up.circle.fill").font(.title2).frame(width:36,height:36)}
            .disabled(newComposerScope()==nil || (newTask.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && newPhotos.isEmpty))
            .accessibilityLabel("创建并执行任务").accessibilityIdentifier("workbench.new.send")
    }
    private func applyInitialAgent() {
        guard let requested=model.nativeWorkbenchInitialAgent,
              let agent=work.agents.first(where:{$0.id==requested || (requested=="dsh-mac" && $0.id=="dshmac")}) else{return}
        model.nativeWorkbenchInitialAgent=nil
        filterAgent=agent.id
        work.selectAgent(agent.id)
        work.selectSession(nil)
    }
    private func applySearchTarget() {
        guard let target=searchNavigation.target,target.server==model.serverURL,target.owner==model.cookie,
              let a=work.agents.first(where:{$0.id==target.agent}) else{return}
        // Protected sessions open their existing privacy gate rather than silently dropping the search target.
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
    private struct TranscriptGroup:Identifiable {
        let id:String
        let messages:[NexusWorkbenchMessage]
        var assistant:Bool {messages.first?.role=="assistant"}
        var sourceTurn:String?{messages.first?.source_turn_id}
        var request:String?{messages.first?.request_id}
        var duration:Int?{messages.compactMap(\.duration_ms).last}
    }
    private var transcript:[TranscriptGroup] {
        var groups=[TranscriptGroup]()
        for (index,row) in work.messages.enumerated() {
            guard row.visibleBody != nil || !row.pictures.isEmpty || row.imageUnavailable else{continue}
            guard ["user","assistant"].contains(row.role ?? "") else{continue}
            let key=row.source_turn_id.map{"turn:"+$0} ?? row.request_id.map{"request:"+$0}
            if row.role=="assistant",let key,let previous=groups.last,previous.assistant {
                let prior=previous.sourceTurn.map{"turn:"+$0} ?? previous.request.map{"request:"+$0}
                if prior==key {
                    groups.removeLast()
                    groups.append(TranscriptGroup(id:previous.id,messages:previous.messages+[row]))
                    continue
                }
            }
            groups.append(TranscriptGroup(id:row.stableKey ?? "source-row-\(index)",messages:[row]))
        }
        return groups
    }
    private func detail(_ a:NexusWorkbenchAgent,_ sid:String)->some View{
        VStack(spacing:0) {
            transcriptScroll(a,sid)
            if a.permits("continue_session"){detailComposer(a)}
            else{Text("暂不支持在这里继续发送").font(.footnote).foregroundStyle(.secondary).padding(12)}
        }
    }
    private func transcriptScroll(_ a:NexusWorkbenchAgent,_ sid:String)->some View {
        ScrollViewReader {proxy in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:18) {
                    approvalNotice
                    transcriptReadState(a,sid)
                    missingSearchMessage
                    ForEach(transcript){group in transcriptRow(group,agent:a,session:sid)}
                    liveTail(a,sid)
                    runRecovery
                    Color.clear.frame(height:1).id("workbench-end")
                        .onAppear{tailVisible=true}.onDisappear{tailVisible=false}
                }.padding(.horizontal,20).padding(.vertical,16)
            }.refreshable{await work.refreshState(model)}
            .accessibilityIdentifier("workbench.transcript")
            .scrollDismissesKeyboard(.interactively)
            .simultaneousGesture(DragGesture(minimumDistance:20).onEnded{ value in
                // A short transcript may have no scrollable content; a downward
                // swipe must still dismiss a focused composer without sending it.
                if detailFocused && value.translation.height > 24 && abs(value.translation.height) > abs(value.translation.width) { detailFocused=false }
            })
            #if os(iOS)
            .scrollBounceBehavior(.always,axes:.vertical)
            #endif
            .onChange(of:work.messages.count){_ in position(proxy)}
            .onChange(of:work.messages.last?.identity){_ in position(proxy)}
            .onChange(of:work.visibleStreamText){_ in position(proxy)}
            .onChange(of:work.pendingQuestion){_ in position(proxy)}
            .onChange(of:work.stopStatus){_ in position(proxy)}
            .onChange(of:work.uncertainSubmission){_ in position(proxy)}
            .onChange(of:wantedMessage){_ in position(proxy)}
            .onAppear{position(proxy)}
            .overlay(alignment:.bottomTrailing){
                if !tailVisible {
                    Button {withAnimation{proxy.scrollTo("workbench-end",anchor:.bottom)}}label:{
                        Image(systemName:"arrow.down").font(.body.weight(.semibold)).frame(width:40,height:40).nexusControlGlass(radius:20,interactive:true)
                    }.buttonStyle(.plain).accessibilityLabel("跳到最新回复").padding(10)
                }
            }
        }
    }
    @ViewBuilder private func transcriptReadState(_ a:NexusWorkbenchAgent,_ sid:String)->some View {
        if transcript.isEmpty && !work.writing && work.pendingQuestion==nil && work.visibleStreamText.isEmpty && work.visiblePendingReplies.isEmpty {
            switch work.historyPhase {
            case .idle,.loading:
                HStack(spacing:8){ProgressView().controlSize(.small);Text("正在读取对话").font(.caption).foregroundStyle(.secondary)}.frame(maxWidth:.infinity).padding(24)
            case .failed:
                VStack(alignment:.leading,spacing:6){Text("暂时无法读取对话").font(.headline);retryRow("连接恢复后可继续"){await work.refreshState(model)}}.padding(.vertical,16)
            case .unavailable:
                VStack(alignment:.leading,spacing:8){
                    Text("当前来源未提供原生对话记录").font(.callout).foregroundStyle(.secondary)
                    #if os(iOS)
                    if let site=MobileSite.workbenchSite(agent:a.id){Button{model.openDSHWebHub(agent:a.id)}label:{Label("打开 "+site.tabTitle+" 原版网页",systemImage:"globe")}.font(.caption)}
                    #endif
                }.padding(.vertical,16)
            case .partial:
                retryRow("暂未收到完整对话记录"){await work.refreshState(model)}
            case .ready:
                Text("暂无消息，可以从一句话开始。").font(.callout).foregroundStyle(.secondary).frame(maxWidth:.infinity).padding(.vertical,24)
            }
        } else if work.historyPhase == .failed {
            retryRow("对话暂未更新，保留已读取内容"){await work.refreshState(model)}
        }
        if work.executionPhase == .failed && !work.writing && (work.historyPhase == .ready || work.historyPhase == .partial) {
            retryRow("暂时无法确认当前执行状态"){await work.refreshState(model)}
        }
    }
    @ViewBuilder private var missingSearchMessage:some View {
        if let target=wantedMessage,(work.historyPhase == .ready || work.historyPhase == .partial),
           !work.messages.contains(where:{$0.identity==target || $0.id?.stringValue==target}) {
            VStack(alignment:.leading,spacing:8){
                Text("命中消息尚未同步到当前历史").font(.callout).foregroundStyle(.secondary)
                HStack{Button("刷新"){Task{await work.refreshState(model)}};Button("查看最近消息"){wantedMessage=nil;initialScroll=false;followAfterSend=true}}.font(.caption)
            }.padding(.vertical,8)
        }
    }
    @ViewBuilder private var approvalNotice:some View {
        if work.approvals.contains(where:\.pending){
            Button{permissionSheet=true}label:{Label("有待确认的审批",systemImage:"shield.lefthalf.filled").foregroundStyle(.orange)}
        }
    }
    private func transcriptRow(_ group:TranscriptGroup,agent:NexusWorkbenchAgent,session:String)->some View {
        VStack(alignment:.leading,spacing:8){
            if group.assistant {
                historicalTrace(group,agent:agent,session:session)
                ForEach(Array(group.messages.enumerated()),id:\.offset){index,message in
                    VStack(alignment:.leading,spacing:8){
                        if let body=message.visibleBody {workbenchMarkdown(body)}
                        messagePictures(message,agent:agent.id,session:session)
                        if index==group.messages.count-1 {messageFooter(message)}
                    }.id(message.identity ?? group.id+"-\(index)")
                }
            }else if let row=group.messages.first {
                userMessage(row,agent:agent.id,session:session).id(row.identity ?? group.id)
            }
        }.id(group.id)
    }
    private func workbenchMarkdown(_ body:String)->some View {
        MarkdownText(body,workbenchCompact:true)
            .fixedSize(horizontal:false,vertical:true)
            .frame(maxWidth:.infinity,alignment:.leading)
    }
    @ViewBuilder private func historicalTrace(_ group:TranscriptGroup,agent:NexusWorkbenchAgent,session:String)->some View {
        let elapsed=NexusWorkbenchPresentation.timeLabel(group.duration)
        if agent.permits("tool_trace"),["hermes","dsh"].contains(agent.id) {
            if let turn=group.sourceTurn,agent.id=="dsh" {
                NexusTracePanel(model:model,scope:agent.id,session:session,compact:true,turnID:turn,elapsed:elapsed)
            }else if let rid=group.request,!rid.isEmpty {
                NexusTracePanel(model:model,scope:agent.id,session:session,requestID:rid,compact:true,elapsed:elapsed)
            }else if let elapsed {Text(elapsed).font(.caption).foregroundStyle(.secondary)}
        }else if let elapsed {Text(elapsed).font(.caption).foregroundStyle(.secondary)}
    }
    private func userBubble<Content:View>(@ViewBuilder content:()->Content)->some View {
        HStack {
            Spacer(minLength:34)
            VStack(alignment:.leading,spacing:7,content:content).padding(.horizontal,14).padding(.vertical,11)
                .background(Color.nexusAccent.opacity(0.10),in:RoundedRectangle(cornerRadius:21,style:.continuous))
                .foregroundStyle(.primary)
        }
    }
    private func userMessage(_ row:NexusWorkbenchMessage,agent:String,session:String)->some View {
        VStack(alignment:.trailing,spacing:5){
            userBubble{
                if let body=row.visibleBody {
                    Text(body).font(.callout).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                        .contextMenu{Button("复制"){NexusPlatform.copy(body)}}
                }
                messagePictures(row,agent:agent,session:session)
            }
            if let date=row.date{Text(NexusWorkbenchDate.format(date,timeOnly:true)).font(.caption2).foregroundStyle(.secondary)}
        }.frame(maxWidth:.infinity,alignment:.trailing)
    }
    @ViewBuilder private func messagePictures(_ row:NexusWorkbenchMessage,agent:String,session:String)->some View {
                ForEach(row.pictures){item in
                    if let owner=pictureOwner(agent,session),NexusWorkbenchPicturePolicy.path(item,agent:agent,session:session) != nil {
                        let selection=NexusWorkbenchPicture(item:item,agent:agent,session:session,owner:owner)
                        Button{selectedPicture=selection}label:{
                            NexusWorkbenchPictureView(item:item,pixels:360,load:{file,pixels in await readPicture(file,selection:selection,pixels:pixels)})
                                .id(selection.id)
                        }.buttonStyle(.plain).accessibilityLabel("打开图片附件")
                    }else {unavailableImage}
                }
                if row.imageUnavailable {unavailableImage}
    }
    private var unavailableImage:some View {
        Label("图片暂不可查看",systemImage:"photo").font(.caption).foregroundStyle(.secondary).padding(.vertical,6)
    }
    private func pictureOwner(_ agent:String,_ session:String)->String?{
        guard phase == .active,model.authenticated,!model.locked,work.activeAgent==agent,work.activeSession==session,
              work.visible(model,agent:agent,session:session),let owner=NexusTaskEventCursor.scope(server:model.serverURL,cookie:model.cookie) else{return nil}
        return owner+":"+String(privacy.policy.epoch)
    }
    private func readPicture(_ item:AttachmentItem,selection:NexusWorkbenchPicture,pixels:Int) async->CGImage?{
        guard pictureOwner(selection.agent,selection.session)==selection.owner,item.id==selection.item.id,
              let path=NexusWorkbenchPicturePolicy.path(item,agent:selection.agent,session:selection.session),
              model.client.baseURL.scheme=="https" else{return nil}
        let client=model.client
        let request=client.makeRequest(path,timeout:15)
        guard let image=await NexusWorkbenchPictureWire.read(request,item:item,pixels:pixels),
              pictureOwner(selection.agent,selection.session)==selection.owner,!Task.isCancelled else{return nil}
        return image
    }
    private func pictureSheet(_ selection:NexusWorkbenchPicture)->some View{
        NavigationStack{
            Group{
                if pictureOwner(selection.agent,selection.session)==selection.owner {
                    NexusWorkbenchPictureView(item:selection.item,pixels:2048,load:{file,pixels in await readPicture(file,selection:selection,pixels:pixels)})
                        .padding(14).id(selection.id)
                }else{Text("当前会话无法读取此图片")}
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                .background(Color.chatPaper)
                .navigationTitle("图片").toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){selectedPicture=nil}}}
        }
    }
    private func messageFooter(_ row:NexusWorkbenchMessage)->some View {
        HStack(spacing:12){
            if let body=row.visibleBody {
                Button{NexusPlatform.copy(body)}label:{Image(systemName:"doc.on.doc").frame(minWidth:28,minHeight:30)}.buttonStyle(NexusPressStyle(hapticOnPress:false)).accessibilityLabel("复制消息")
            }
            if let date=row.date{Text(NexusWorkbenchDate.format(date,timeOnly:true))}
        }.font(.caption2).foregroundStyle(.secondary)
    }
    @ViewBuilder private var runRecovery:some View {
        if let status=work.stopStatus {
            HStack{Text(status).font(.caption).foregroundStyle(.secondary);Spacer();Button("刷新状态"){Task{await work.refreshState(model)}}.font(.caption)}
        }
        if let held=work.uncertainSubmission,!work.writing {
            VStack(alignment:.leading,spacing:8){
                Text("原请求尚未确认；保留草稿，不会重复发送。").font(.callout).foregroundStyle(.secondary)
                HStack(spacing:12){
                    Button("核对回执"){Task{await work.refreshState(model)}}
                    if work.canRetryOriginal,let expected=work.routeProof(model) {
                        Button("原请求重试"){Task{
                            await work.refreshState(model)
                            guard work.uncertainSubmission?.request==held.request,work.canRetryOriginal,expected==work.routeProof(model) else{return}
                            await work.write(model,operation:"continue_session",expectedRoute:expected,retryRequest:held.request)
                        }}
                    }
                    Button("恢复编辑"){guard let expected=work.routeProof(model) else{return};releaseRetryTarget=expected;releaseRetryConfirm=true}
                        .disabled(work.runInProgress)
                }.font(.caption)
            }.padding(.vertical,8)
        }
    }
    @ViewBuilder private func liveTail(_ a:NexusWorkbenchAgent,_ sid:String)->some View {
        ForEach(work.visiblePendingReplies){reply in
            workbenchMarkdown(reply.text)
        }
        if let question=work.pendingQuestion {
            userBubble{
                if question != "请查看图片" || work.pendingPhotos.isEmpty{Text(question).font(.callout).fixedSize(horizontal:false,vertical:true)}
                ForEach(work.pendingPhotos){photo in
                    if let image=photo.thumbnail{
                        Image(decorative:image,scale:1).resizable().scaledToFit().frame(maxWidth:210,maxHeight:180)
                            .clipShape(RoundedRectangle(cornerRadius:12)).accessibilityLabel("刚选择的图片")
                    }
                }
            }
        }
        if work.writing {
            HStack(spacing:7){
                ProgressView().controlSize(.small)
                Text(work.streamStage.isEmpty ? "正在等待回复":work.streamStage).font(.caption).foregroundStyle(.secondary)
            }
            if let request=work.requestID,a.permits("tool_trace"),["hermes","dsh"].contains(a.id){
                NexusTracePanel(model:model,scope:a.id,session:sid,requestID:request,active:true,compact:true)
            }
        }
        if !work.visibleStreamText.isEmpty {workbenchMarkdown(work.visibleStreamText)}
        if a.id=="dsh-mac",work.taskID != nil,!work.writing {
            Text(macTaskStatus).font(.caption).foregroundStyle(.secondary)
        }
        if let issue=work.turnIssue {
            HStack(spacing:8){
                Text(issue).font(.caption).foregroundStyle(.secondary)
                Button("刷新"){Task{await work.refreshState(model)}}.font(.caption)
            }
        }
    }
    private var macTaskStatus:String {
        guard let latest=work.events.last(where:{["task.created","task.status","task.stage","task.completed","task.failed","task.cancelled"].contains($0.type)}) else{return "任务已接收，等待进展"}
        switch latest.type {
        case "task.completed":return "任务已完成"
        case "task.failed":return "任务执行失败"
        case "task.cancelled":return "任务已停止"
        case "task.status":return NexusWorkbenchStatus.label(latest.data?["status"]?.stringValue)
        default:return "任务正在处理"
        }
    }
    private func detailComposer(_ a:NexusWorkbenchAgent)->some View {
        VStack(alignment:.leading,spacing:7){
            if let problem=composerProblem{Text(problem).font(.caption).foregroundStyle(.secondary)}
            if !work.draftPhotos.isEmpty{photoTray(work.draftPhotos){id in work.draftPhotos.removeAll{$0.id==id}}}
            #if os(iOS)
            if let problem=dictation.problem{Text(problem).font(.caption).foregroundStyle(.secondary)}
            if dictation.engaged {
                NexusInlineDictationPreview(state:dictation,font:.body)
                NexusInlineDictationControls(state:dictation)
            }
            #endif
            HStack(alignment:.bottom,spacing:6){
                addMenu
                composerField(a)
                composerSendButton(a)
            }
        }.padding(10).nexusControlGlass(radius:25,interactive:false).padding(.horizontal,18).padding(.vertical,8)
            .foregroundStyle(.primary)
    }
    @ViewBuilder private func composerField(_ a:NexusWorkbenchAgent)->some View {
        #if os(iOS)
        if !dictation.engaged {detailTextField(a)}
        #else
        detailTextField(a)
        #endif
    }
    private func detailTextField(_ a:NexusWorkbenchAgent)->some View {
        TextField("在 "+a.name+" 上工作",text:$work.draft,axis:.vertical).font(.body)
            .multilineTextAlignment(work.draft.isEmpty ? .center:.leading).lineLimit(1...5).padding(.vertical,6)
            .focused($detailFocused)
            .accessibilityIdentifier("workbench.detail.text")
    }
    @ViewBuilder private func composerSendButton(_ a:NexusWorkbenchAgent)->some View {
        if work.runInProgress && a.permits("stop_session"){
            Button{requestStop()}label:{Image(systemName:"stop.circle.fill").font(.title2).frame(width:36,height:36)}
                .disabled(!work.canRequestStop || (["dsh-mac","dshmac"].contains(a.id) && work.taskID==nil)).accessibilityLabel("停止当前执行")
        }else{
            #if os(iOS)
            if dictation.engaged {
                Button{dictation.finish(send:true)}label:{Image(systemName:"arrow.up.circle.fill").font(.title2).frame(width:36,height:36)}
                    .accessibilityLabel("完成听写并发送")
            }else if work.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && work.draftPhotos.isEmpty {
                Button{startDictation()}label:{Image(systemName:"mic").font(.title3).frame(width:36,height:36)}
                    .disabled(composerScope()==nil).accessibilityLabel("听写")
            }else{sendButton}
            #else
            sendButton
            #endif
        }
    }
    private var sendButton:some View {
        Button{sendDraft()}label:{Image(systemName:"arrow.up.circle.fill").font(.title2).frame(width:36,height:36)}
            .disabled(composerScope()==nil || (work.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && work.draftPhotos.isEmpty)).accessibilityLabel("发送").accessibilityIdentifier("workbench.send")
    }
    private func position(_ proxy:ScrollViewProxy){
        if let wantedMessage {
            if let match=work.messages.first(where:{$0.identity==wantedMessage || $0.id?.stringValue==wantedMessage}),let id=match.identity{
                proxy.scrollTo(id,anchor:.center);initialScroll=true;self.wantedMessage=nil
            }
            return
        }
        if !initialScroll,!work.messages.isEmpty{
            initialScroll=true;proxy.scrollTo("workbench-end",anchor:.bottom);return
        }
        if followAfterSend || tailVisible{proxy.scrollTo("workbench-end",anchor:.bottom);followAfterSend=false}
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
            }.scrollDismissesKeyboard(.interactively).navigationTitle("权限与审批").toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){permissionSheet=false}}}
        }.presentationDetents([.medium,.large])
    }
}

