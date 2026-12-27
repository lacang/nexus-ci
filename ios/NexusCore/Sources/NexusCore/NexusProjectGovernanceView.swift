import SwiftUI

private struct ProjectGovernanceEvidence:Decodable {
    struct Commit:Decodable {
        struct Detail:Decodable {let message:String?;let message_zh:String?}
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
    }
    struct Builds:Decodable {let workflow_runs:[Run]?}
    struct Meta:Decodable {let default_branch:String?;let pushed_at:String?;let description:String?;let description_zh:String?}
    struct GitHub:Decodable {let state:String;let metadata:Meta?;let commits:[Commit]?;let builds:Builds?;let releases:[Release]?}
    struct ExplicitLink:Decodable,Identifiable {
        let source_agent:String;let source_id:String;let evidence_kind:String
        var id:String{source_agent+":"+source_id+":"+evidence_kind}
    }
    struct Outcome:Decodable {
        let agent:String;let task_id:String;let name:String;let text:String;let url:String;let state:String
    }
    struct Portfolio:Decodable {
        struct Item:Decodable {let counts:[String:Int]?;let running:Bool?;let observed:Bool?}
        let state:String;let snapshot:Item?;let partial:Bool?
    }
    let id:String;let repository:String?;let related_repositories:[String]?;let github:GitHub;let portfolio:Portfolio
    let source_links:[ExplicitLink];let task_results:[Outcome]?;let fetched_at:Int
}

struct NexusGitArtifactDownload:View {
    @ObservedObject var model:AppModel
    let repository:String;let kind:String;let artifactID:Int64;let name:String
    @State private var file:URL?
    @State private var error:String?
    @State private var busy=false
    @State private var nonce=UUID()
    private var scope:String? {
        guard model.authenticated,!model.locked,let cookie=model.cookie else{return nil}
        return model.serverURL+"\u{0}"+cookie
    }
    var body:some View {
        VStack(alignment:.leading,spacing:5){
            if let file,scope != nil {ShareLink(item:file){Label("保存或分享",systemImage:"square.and.arrow.up")}}
            else {Button {Task{await download()}} label:{Label(busy ? "正在核对并下载":"下载真实产物",systemImage:"arrow.down.circle")}.disabled(busy || scope==nil)}
            if let error {Text(error).font(.caption).foregroundStyle(Color.nexusWarning)}
        }.onChange(of:scope){_ in clear()}.onDisappear{clear()}
    }
    private func clear(){nonce=UUID();if let file{try? FileManager.default.removeItem(at:file.deletingLastPathComponent())};file=nil;error=nil;busy=false}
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
        }catch {guard nonce==key,scope==origin else{return};self.error=error.localizedDescription}
    }
}

struct NexusProjectGovernanceView:View {
    @ObservedObject var model:AppModel
    let projectID:String
    let filesPane:Bool
    @State private var data:ProjectGovernanceEvidence?
    @State private var error:String?
    @State private var loading=false
    @State private var requestID=UUID()
    @State private var selected:SelectedDeliverable?
    private struct Scope:Hashable {let server:String;let login:String;let id:String}
    private var scope:Scope? {
        guard model.authenticated,!model.locked,let login=model.cookie,!login.isEmpty else{return nil}
        return .init(server:model.serverURL,login:login,id:projectID)
    }
    @State private var displayed:Scope?
    private var value:ProjectGovernanceEvidence?{displayed==scope ? data : nil}
    var body:some View {
        Group {
            if let v=value {
                if filesPane {
                    Section("GitHub 发布与真实交付物"){
                        if v.github.releases?.isEmpty != false {Text("尚无已核对的发布产物")}
                        ForEach(v.github.releases ?? []){release in
                            VStack(alignment:.leading,spacing:6) {
                                Text(release.name ?? release.tag_name ?? "GitHub 发布").font(.headline)
                                Text([release.tag_name,release.draft==true ? "草稿":release.prerelease==true ? "预发布":"正式发布",release.published_at].compactMap{$0}.joined(separator:" · ")).font(.caption)
                                ForEach(release.assets ?? []){a in
                                    Text(a.name).font(.callout)
                                    if let repo=v.repository {NexusGitArtifactDownload(model:model,repository:repo,kind:"release",artifactID:a.id,name:a.name)}
                                }
                            }
                        }
                    }
                    Section("真实任务交付记录"){
                        if v.task_results?.isEmpty != false{Text("暂未获得可归属的任务交付记录")}
                        ForEach(Array((v.task_results ?? []).enumerated()),id:\.offset){_,item in
                            Button {
                                selected=SelectedDeliverable(name:item.name,type:"text",text:item.text,url:item.url.isEmpty ? nil:item.url)
                            } label: {
                                VStack(alignment:.leading){Text(item.name);Text("任务已报告；文件尚未核实").font(.caption).foregroundStyle(.secondary)}
                            }
                        }
                    }
                }else {
                    Section("工程运行与版本"){
                        Text(v.repository ?? "尚未映射 GitHub 工程").font(.headline)
                        if let repos=v.related_repositories,!repos.isEmpty{
                            DisclosureGroup("关联仓库") {ForEach(repos,id:\.self){Text($0).font(.caption)}}
                        }
                        if let meta=v.github.metadata {
                            if let desc=meta.description_zh ?? meta.description {Text(desc)}
                            if let branch=meta.default_branch {LabeledContent("默认分支",value:branch)}
                            if let pushed=meta.pushed_at {LabeledContent("最近推送",value:pushed)}
                        }
                        if let counts=v.portfolio.snapshot?.counts,v.portfolio.snapshot?.observed==true {
                            HStack{Text("运行中 \(counts["running"] ?? 0)");Spacer();Text("阻塞 \(counts["blocked"] ?? 0)")}
                            Text("来自真实任务观测"+(v.portfolio.partial==true ? "（覆盖未完整）":"")).font(.caption)
                        }else{Text("任务运行观测尚未确认").font(.caption)}
                        if v.github.state != "observed"{Text("GitHub 部分信息未接线或未返回").font(.caption)}
                        ForEach(Array((v.github.commits ?? []).enumerated()),id:\.offset){_,c in
                            DisclosureGroup {
                                Text(c.commit.message ?? "").textSelection(.enabled)
                                if let url=c.html_url, url.scheme=="https",url.host=="github.com" {Link("原始提交",destination:url)}
                            } label:{Text(c.commit.message_zh ?? c.commit.message ?? "提交说明未返回").lineLimit(3)}
                        }
                        ForEach(v.github.builds?.workflow_runs ?? []){run in
                            HStack{Text(run.name ?? "工作流");Spacer();Text(run.conclusion ?? run.status ?? "未确认").font(.caption)}
                        }
                        Text("源码提交、工作流成功、实际发布和真机验收分别核对。").font(.caption)
                    }
                    Section("已确认关联"){
                        if v.source_links.isEmpty {Text("未返回显式关联")}
                        ForEach(v.source_links){link in
                            if link.evidence_kind=="task" {
                                NavigationLink {TaskDetailV2View(model:model,agent:link.source_agent,taskId:link.source_id)}label:{Label(model.agentName(link.source_agent)+"工作任务",systemImage:"checklist")}
                            }else if link.source_agent != "short" && link.source_agent != "dsh-mac" {
                                Button {model.openTarget(NexusTarget(type:"session",id:link.source_id,agent:link.source_agent))}label:{Label(model.agentName(link.source_agent)+"对话",systemImage:"bubble.left")}
                            }else{Label(link.source_agent=="short" ? "原始短会话已关联":"Mac 会话已关联",systemImage:"link")}
                        }
                    }
                }
            }else if loading {Section{ProgressView("正在读取真实工程证据…")}}
            if let error,scope != nil {Section{Text(error).font(.caption);Button("重试"){Task{await read()}}}}
        }
        .task(id:scope){requestID=UUID();loading=false;data=nil;displayed=nil;selected=nil;await read()}
        .sheet(item:$selected){DeliverablePreviewSheet(selection:$0)}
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
