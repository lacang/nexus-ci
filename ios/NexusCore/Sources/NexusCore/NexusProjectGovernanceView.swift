import SwiftUI
#if canImport(QuickLook)
import QuickLook
#endif

private struct ProjectGovernanceEvidence:Decodable {
    struct Commit:Decodable {
        struct Detail:Decodable {
            struct Stamp:Decodable {let date:String?}
            let message:String?;let message_zh:String?;let committer:Stamp?;let author:Stamp?
        }
        let sha:String;let commit:Detail;let html_url:URL?
    }
    struct ReleaseAsset:Decodable,Identifiable {
        let id:Int64;let name:String;let size:Int64?
    }
    struct Release:Decodable,Identifiable {
        let id:Int64;let tag_name:String?;let name:String?;let published_at:String?
        let draft:Bool?;let prerelease:Bool?;let assets:[ReleaseAsset]?
    }
    struct Run:Decodable,Identifiable {
        let id:Int64;let name:String?;let conclusion:String?;let status:String?;let head_sha:String?
        let head_branch:String?;let created_at:String?;let updated_at:String?;let html_url:String?
        var date:String?{NexusProjectDisplayDate.numeric(updated_at ?? created_at)}
        var observedSuccess:Bool{status=="completed" && conclusion=="success"}
        var statusLabel:String{
            switch conclusion ?? status {
            case "success":return "构建通过"
            case "failure","timed_out","startup_failure":return "构建失败"
            case "cancelled":return "已取消"
            case "skipped","neutral":return "已跳过"
            case "queued","requested","waiting","pending":return "等待构建"
            case "in_progress":return "构建中"
            default:return "状态未确认"
            }
        }
    }
    struct Builds:Decodable {let workflow_runs:[Run]?}
    struct Meta:Decodable {let default_branch:String?;let pushed_at:String?;let description:String?;let description_zh:String?}
    struct Artifact:Decodable,Identifiable {
        let id:Int64;let name:String;let size:Int64?;let expired:Bool?;let created_at:String?;let can_download:Bool?
    }
    struct BuildReceipt:Decodable,Identifiable {
        let repository:String;let role:String;let state:String;let runs:[Run];let artifact_state:String
        let artifact_run_id:Int64?;let artifacts:[Artifact]
        var id:String{repository}
        var roleLabel:String{role=="build_mirror" ? "CI 镜像" : role=="primary" ? "主仓库":"关联工程"}
    }
    struct GitHub:Decodable {
        let state:String;let metadata:Meta?;let commits:[Commit]?;let builds:Builds?;let releases:[Release]?
        let build_receipts:[BuildReceipt]?
        var latestPublished:Release? {
            releases?.filter{$0.draft==false && $0.published_at != nil}.sorted{($0.published_at ?? "")>($1.published_at ?? "")}.first
        }
    }
    struct ExplicitLink:Decodable,Identifiable {
        let source_agent:String;let source_id:String;let evidence_kind:String
        var id:String{source_agent+":"+source_id+":"+evidence_kind}
    }
    struct Outcome:Decodable {
        let agent:String;let task_id:String;let name:String;let text:String;let url:String;let state:String
    }
    struct Portfolio:Decodable {
        struct Item:Decodable {let counts:[String:Int]?;let running:Bool?;let observed:Bool?}
        let state:String;let snapshot:Item?;let partial:Bool?;let sampled_ms:Int?
    }
    let id:String;let repository:String?;let related_repositories:[String]?;let github:GitHub;let portfolio:Portfolio
    let source_links:[ExplicitLink];let task_results:[Outcome]?;let fetched_at:Int
}

struct NexusGitArtifactDownload:View {
    @ObservedObject var model:AppModel
    let repository:String;let kind:String;let artifactID:Int64;let name:String
    @State private var file:URL?
    @State private var previewFile:URL?
    @State private var error:String?
    @State private var busy=false
    @State private var nonce=UUID()
    private var scope:String? {
        guard model.authenticated,!model.locked,let cookie=model.cookie else{return nil}
        return model.serverURL+"\u{0}"+cookie
    }
    var body:some View {
        VStack(alignment:.leading,spacing:5){
            if let file,scope != nil {
                Label("已下载到本机",systemImage:"checkmark.circle").font(.caption).foregroundStyle(Color.nexusSuccess)
                #if canImport(QuickLook) && os(iOS)
                if ["pdf","txt","md","json","png","jpg","jpeg","gif","heic","docx","xlsx","pptx"].contains(file.pathExtension.lowercased()) {
                    Button{previewFile=file}label:{Label("打开预览",systemImage:"eye")}
                }
                #endif
                ShareLink(item:file){Label("保存或分享",systemImage:"square.and.arrow.up")}
            }
            else {Button {Task{await download()}} label:{Label(busy ? "正在下载…":"下载文件",systemImage:"arrow.down.circle")}.disabled(busy || scope==nil)}
            if let error {Text(error).font(.caption).foregroundStyle(Color.nexusWarning)}
        }
        #if canImport(QuickLook) && os(iOS)
        .quickLookPreview($previewFile)
        #endif
        .onChange(of:scope){_ in clear()}.onDisappear{if previewFile==nil{clear()}}
    }
    private func clear(){nonce=UUID();previewFile=nil;if let file{try? FileManager.default.removeItem(at:file.deletingLastPathComponent())};file=nil;error=nil;busy=false}
    private func download() async {
        guard let origin=scope,!busy else{return}
        busy=true;let key=UUID();nonce=key;error=nil
        defer{if key==nonce{busy=false}}
        var query=URLComponents()
        query.queryItems=[.init(name:"repo",value:repository),.init(name:"kind",value:kind),.init(name:"artifact_id",value:String(artifactID))]
        guard let tail=query.percentEncodedQuery else{return}
        do {
            let (data,_)=try await model.client.raw("/api/nexus/github/artifact?"+tail,timeout:120)
            guard !Task.isCancelled,nonce==key,scope==origin else{return}
            guard !data.isEmpty,data.count<=50*1024*1024 else{throw URLError(.dataLengthExceedsMaximum)}
            if kind=="workflow",!data.starts(with:[0x50,0x4b,0x03,0x04]) && !data.starts(with:[0x50,0x4b,0x05,0x06]) {throw URLError(.cannotDecodeContentData)}
            let dir=FileManager.default.temporaryDirectory.appendingPathComponent("nexus-evidence-"+UUID().uuidString,isDirectory:true)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
            let clean=name.replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"\\",with:"_")
            var basename=String(clean.prefix(180))
            if basename.isEmpty || basename=="." || basename==".."{basename="artifact"}
            if kind=="workflow",!basename.lowercased().hasSuffix(".zip"){basename+=".zip"}
            let url=dir.appendingPathComponent(basename)
            do {try data.write(to:url,options:.atomic)}catch {try? FileManager.default.removeItem(at:dir);throw error}
            #if os(iOS)
            try? FileManager.default.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:url.path)
            #endif
            file=url
        }catch {guard nonce==key,scope==origin else{return};self.error="文件未能下载。可能已过期、无权限或超过 50 MB；请重试或查看来源。"}
    }
}

struct NexusProjectGovernanceView:View {
    @ObservedObject var model:AppModel
    let projectID:String
    let filesPane:Bool
    var refreshToken:UUID=UUID()
    @State private var data:ProjectGovernanceEvidence?
    @State private var error:String?
    @State private var loading=false
    @State private var requestID=UUID()
    @State private var selected:SelectedDeliverable?
    private struct ReadKey:Hashable {let scope:Scope?;let revision:UUID}
    private var readKey:ReadKey{ .init(scope:scope,revision:refreshToken) }
    private struct Scope:Hashable {let server:String;let login:String;let id:String}
    private var scope:Scope? {
        guard model.authenticated,!model.locked,let login=model.cookie,!login.isEmpty else{return nil}
        return .init(server:model.serverURL,login:login,id:projectID)
    }
    @State private var displayed:Scope?
    private var value:ProjectGovernanceEvidence?{displayed==scope ? data : nil}
    var body:some View {
        Group {
            if !filesPane,projectID.lowercased()=="nexus",scope != nil { installedVersion }
            if let v=value {
                if filesPane {
                    releaseFiles(v)
                    buildFiles(v)
                    taskDeliverables(v)
                } else {
                    releaseOverview(v)
                    observedWork(v)
                    buildOverview(v)
                    recentCommits(v)
                    taskDeliverables(v,limit:3)
                    explicitLinks(v)
                }
            } else if loading {
                Section{ProgressView("正在读取工程进展")}
            }
            if let error,scope != nil {
                Section {
                    Text("实时工程信息暂不可用").font(.subheadline)
                    DisclosureGroup("查看原因"){Text(error).font(.caption).foregroundStyle(.secondary)}
                    Button("重试"){Task{await read()}}
                }
            }
        }
        .task(id:readKey){
            requestID=UUID();loading=false;data=nil;displayed=nil;selected=nil
            await read()
        }
        .sheet(item:$selected){DeliverablePreviewSheet(selection:$0)}
    }
    @ViewBuilder private var installedVersion:some View {
        if Bundle.main.bundleIdentifier=="com.tianshu.nexus",
           let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String,
           let build=Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String {
            Section("当前手机"){
                LabeledContent("本机安装版本",value:version+" · Build "+build)
                Text("来自本机应用信息；不是服务器部署版本。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func releaseTitle(_ release:ProjectGovernanceEvidence.Release)->String {
        [release.tag_name,release.name].compactMap{$0}.filter{!$0.isEmpty}.first ?? "发布记录"
    }
    private func approvedLink(_ raw:String?)->URL? {
        guard let raw,let url=URL(string:raw),url.scheme=="https",url.host=="github.com" else{return nil}
        return url
    }
    private func releaseOverview(_ v:ProjectGovernanceEvidence)->some View {
        Section("版本与发布") {
            if let release=v.github.latestPublished {
                DisclosureGroup {
                    if let name=release.name,name != release.tag_name {Text(name).font(.subheadline)}
                    Text(release.prerelease==true ? "GitHub 预发布" : "GitHub 正式发布").font(.caption).foregroundStyle(.secondary)
                    if let date=NexusProjectDisplayDate.numeric(release.published_at){Text("发布 "+date).font(.caption)}
                    ForEach(release.assets ?? []){a in
                        Text(a.name).font(.subheadline)
                        if let repo=v.repository{NexusGitArtifactDownload(model:model,repository:repo,kind:"release",artifactID:a.id,name:a.name)}
                    }
                } label:{
                    VStack(alignment:.leading,spacing:3){
                        Text(releaseTitle(release)).font(.headline)
                        Text([release.prerelease==true ? "预发布":"已发布",NexusProjectDisplayDate.numeric(release.published_at)].compactMap{$0}.joined(separator:" · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }else{
                Text(v.github.releases==nil ? "尚未取得 GitHub 发布记录":"近期 GitHub 未返回可核实的已发布版本")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Text("发布、构建、手机安装和服务器部署分别计算；部署版本须由实际部署回执确认。")
                .font(.caption).foregroundStyle(.secondary)
            if v.github.state != "observed"{
                Text("GitHub 工程读取未完全确认").font(.caption).foregroundStyle(Color.nexusWarning)
            }
        }
    }
    private func observedWork(_ v:ProjectGovernanceEvidence)->some View {
        Section("实际工作状态") {
            if let counts=v.portfolio.snapshot?.counts,v.portfolio.snapshot?.observed==true {
                HStack {
                    if let n=counts["running"]{Label("运行中 \(n)",systemImage:"play.circle")}
                    else{Text("运行中：未返回")}
                    Spacer(minLength:4)
                    if let n=counts["blocked"]{Label("阻塞 \(n)",systemImage:"exclamationmark.circle")}
                    else{Text("阻塞：未返回")}
                }.font(.subheadline)
                if let date=v.portfolio.sampled_ms.flatMap({NexusProjectDisplayDate.numeric(Double($0))}){
                    Text("观测 "+date).font(.caption).foregroundStyle(.secondary)
                }
                if v.portfolio.partial==true{Text("部分任务来源尚未覆盖").font(.caption).foregroundStyle(.secondary)}
            }else{Text("暂未取得实际任务观测").font(.subheadline).foregroundStyle(.secondary)}
        }
    }
    @ViewBuilder private func buildOverview(_ v:ProjectGovernanceEvidence)->some View {
        Section("最近构建") {
            if let receipts=v.github.build_receipts,!receipts.isEmpty{
                ForEach(receipts){receipt in
                    if let run=receipt.runs.first {
                        DisclosureGroup {
                            buildDetail(run,source:receipt.roleLabel)
                            if let success=receipt.runs.first(where:{$0.observedSuccess}),success.id != run.id {
                                Text("最近通过："+(success.date ?? "时间未返回"))
                                    .font(.subheadline)
                                buildDetail(success,source:receipt.roleLabel)
                            }
                            if receipt.artifact_state=="observed" {
                                ForEach(receipt.artifacts){a in
                                    artifactRow(a,receipt:receipt)
                                }
                            }else if receipt.artifact_state=="unavailable"{
                                Text("产物清单尚未取得").font(.caption).foregroundStyle(.secondary)
                            }
                        } label:{
                            VStack(alignment:.leading,spacing:4){
                                Text(run.name ?? "工作流").font(.body.weight(.medium))
                                Text([receipt.roleLabel,run.statusLabel,run.date].compactMap{$0}.joined(separator:" · "))
                                    .font(.caption).foregroundStyle(.secondary)
                                if receipt.artifact_state=="observed",
                                   let artifact=receipt.artifacts.first(where:{$0.expired==false}){
                                    Text((receipt.artifact_run_id==run.id ? "产物：":"最近通过的产物：")+artifact.name).font(.caption).foregroundStyle(.primary).lineLimit(2)
                                }
                            }
                        }
                    }else{
                        Text(receipt.roleLabel+(receipt.state=="observed" ? "：本次无构建记录":"：构建信息尚未取得"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("仅显示各已授权来源近期记录；工作流通过不等于已发布或已部署。")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let runs=v.github.builds?.workflow_runs,!runs.isEmpty {
                ForEach(runs){run in
                    DisclosureGroup {
                        buildDetail(run,source:"主仓库")
                    } label:{VStack(alignment:.leading){Text(run.name ?? "工作流");Text([run.statusLabel,run.date].compactMap{$0}.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)}}
                }
                Text("关联 CI 来源尚未返回；这里只显示主仓库已观察的工作流。").font(.caption).foregroundStyle(.secondary)
            }else{Text("尚未取得近期构建回执").font(.subheadline).foregroundStyle(.secondary)}
        }
    }
    private func buildDetail(_ run:ProjectGovernanceEvidence.Run,source:String)->some View {
        VStack(alignment:.leading,spacing:5){
            Text(source+" · "+run.statusLabel).font(.subheadline)
            if let date=run.date{Text(date).font(.caption).foregroundStyle(.secondary)}
            if let branch=run.head_branch{Text("构建分支 "+branch).font(.caption).textSelection(.enabled)}
            if let sha=run.head_sha{
                HStack{Text("构建提交 "+String(sha.prefix(12))).font(.caption);CopyButton(sha,label:"复制")}
            }
            Text("工作流编号 \(run.id)").font(.caption)
            if let url=approvedLink(run.html_url){Link("GitHub 原始构建记录",destination:url)}
        }
    }
    @ViewBuilder private func artifactRow(_ a:ProjectGovernanceEvidence.Artifact,receipt:ProjectGovernanceEvidence.BuildReceipt)->some View {
        VStack(alignment:.leading,spacing:4){
            Label(a.name,systemImage:"doc.zipper").font(.subheadline)
            if let date=NexusProjectDisplayDate.numeric(a.created_at){Text(date).font(.caption).foregroundStyle(.secondary)}
            if a.expired==true {Text("GitHub 产物已过期").font(.caption).foregroundStyle(.secondary)}
            else if a.can_download==true{
                NexusGitArtifactDownload(model:model,repository:receipt.repository,kind:"workflow",artifactID:a.id,name:a.name)
            }else{Text("产物清单已返回；下载权限或可用性尚未确认").font(.caption).foregroundStyle(.secondary)}
        }
    }
    private func releaseFiles(_ v:ProjectGovernanceEvidence)->some View {
        Section("GitHub 发布产物") {
            if v.github.releases?.isEmpty != false{Text("尚未取得 GitHub 发布产物").font(.subheadline).foregroundStyle(.secondary)}
            ForEach(v.github.releases ?? []){release in
                DisclosureGroup {
                    ForEach(release.assets ?? []){a in
                        Text(a.name).font(.subheadline)
                        if let repo=v.repository{NexusGitArtifactDownload(model:model,repository:repo,kind:"release",artifactID:a.id,name:a.name)}
                    }
                    if release.assets?.isEmpty != false{Text("没有返回发布附件").font(.caption).foregroundStyle(.secondary)}
                } label:{
                    VStack(alignment:.leading){
                        Text(releaseTitle(release)).font(.body.weight(.medium))
                        let status=release.draft==true ? "草稿":release.prerelease==true ? "预发布":release.published_at != nil && release.draft==false ? "已发布":"发布状态未确认"
                        Text([status,NexusProjectDisplayDate.numeric(release.published_at)].compactMap{$0}.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
    private func buildFiles(_ v:ProjectGovernanceEvidence)->some View {
        Section("已观察构建产物"){
            if let receipts=v.github.build_receipts,!receipts.isEmpty {
                ForEach(receipts){receipt in
                    if receipt.artifact_state=="observed",!receipt.artifacts.isEmpty {
                        ForEach(receipt.artifacts){a in artifactRow(a,receipt:receipt)}
                    }else{Text(receipt.roleLabel+"：暂无已观察的产物").font(.caption).foregroundStyle(.secondary)}
                }
            }else{Text("构建产物清单尚未取得").font(.caption).foregroundStyle(.secondary)}
        }
    }
    private func recentCommits(_ v:ProjectGovernanceEvidence)->some View {
        Section("近期源码变化") {
            if let commits=v.github.commits,!commits.isEmpty {
                ForEach(Array(commits.enumerated()),id:\.offset){_,c in
                    DisclosureGroup {
                        Text(c.commit.message ?? "").textSelection(.enabled)
                        if let url=c.html_url,url.scheme=="https",url.host=="github.com" {Link("原始提交",destination:url)}
                        CopyButton(c.sha,label:"复制提交")
                    } label:{
                        VStack(alignment:.leading,spacing:3){
                            Text((c.commit.message_zh ?? c.commit.message ?? "提交说明未返回").components(separatedBy:.newlines).first ?? "提交").lineLimit(2)
                            if let date=NexusProjectDisplayDate.numeric(c.commit.committer?.date ?? c.commit.author?.date){
                                Text(date).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if let branch=v.github.metadata?.default_branch{Text("主仓库默认分支："+branch).font(.caption).foregroundStyle(.secondary)}
            }else{Text("近期源码提交尚未取得").font(.subheadline).foregroundStyle(.secondary)}
            if let repo=v.repository{
                DisclosureGroup("工程来源"){
                    Text(repo).font(.subheadline).textSelection(.enabled)
                    ForEach(v.related_repositories ?? [],id:\.self){Text($0).font(.caption).foregroundStyle(.secondary)}
                    if let date=NexusProjectDisplayDate.numeric(v.github.metadata?.pushed_at){Text("仓库推送时间 "+date).font(.caption)}
                    if let date=NexusProjectDisplayDate.numeric(Double(v.fetched_at)){Text("读取时间 "+date).font(.caption)}
                }
            }
        }
    }
    private func taskDeliverables(_ v:ProjectGovernanceEvidence,limit:Int=30)->some View {
        Section("任务交付记录"){
            if v.task_results?.isEmpty != false{Text("暂未取得已关联任务交付记录").font(.subheadline).foregroundStyle(.secondary)}
            ForEach(Array((v.task_results ?? []).prefix(limit).enumerated()),id:\.offset){_,item in
                Button {
                    guard scope != nil,displayed==scope else{return}
                    selected=SelectedDeliverable(name:item.name,type:"text",text:item.text,url:item.url.isEmpty ? nil:item.url)
                } label: {
                    HStack{
                        VStack(alignment:.leading,spacing:3){Text(item.name).foregroundStyle(.primary);Text("任务已报告 · 产物尚未核实").font(.caption).foregroundStyle(.secondary)}
                        Spacer();Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                }.buttonStyle(.plain)
            }
            if (v.task_results?.count ?? 0)>limit{Text("完整交付记录见文件页").font(.caption).foregroundStyle(.secondary)}
        }
    }
    private func explicitLinks(_ v:ProjectGovernanceEvidence)->some View {
        Section("已确认关联"){
            if v.source_links.isEmpty{Text("本次没有返回明确关联").font(.caption).foregroundStyle(.secondary)}
            ForEach(v.source_links){link in
                if link.evidence_kind=="task"{
                    NavigationLink {TaskDetailV2View(model:model,agent:link.source_agent,taskId:link.source_id)}label:{Label(model.agentName(link.source_agent)+"工作任务",systemImage:"checklist")}
                }else if link.source_agent != "short" && link.source_agent != "dsh-mac"{
                    let target=NexusTarget(type:"session",id:link.source_id,agent:link.source_agent)
                    Button {
                        guard scope != nil,displayed==scope,model.chatPrivacyTargetPermits(target) else{return}
                        model.openTarget(target)
                    }label:{Label(model.agentName(link.source_agent)+"对话",systemImage:"bubble.left")}
                    .disabled(!model.chatPrivacyTargetPermits(target))
                }else{Label(link.source_agent=="short" ? "原始短会话已关联":"Mac 会话已关联",systemImage:"link")}
            }
        }
    }
    private func read() async {
        guard let expected=scope,!loading else{return}
        loading=true;error=nil;let key=UUID();requestID=key
        defer{if requestID==key{loading=false}}
        guard let id=projectID.addingPercentEncoding(withAllowedCharacters:.urlPathAllowed),!id.contains("/") else{return}
        do{
            let response=try await model.decode(ProjectGovernanceEvidence.self,path:"/api/nexus/projects/"+id+"/evidence")
            guard !Task.isCancelled,scope==expected,requestID==key,response.id==projectID else{return}
            data=response;displayed=expected
        }catch{guard scope==expected,requestID==key else{return};self.error=error.localizedDescription}
    }
}
