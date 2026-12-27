import SwiftUI

private struct NexusGitBuild:Decodable,Identifiable {
    let id:Int64;let run_number:Int?;let run_attempt:Int?;let name:String?;let display_title:String?
    let head_sha:String;let head_branch:String?;let event:String?;let status:String?;let conclusion:String?
    let created_at:String?;let updated_at:String?
    var title:String { if let title=display_title,!title.isEmpty{return title};return name ?? "未命名工作流" }
    var result:String { [status,conclusion].compactMap{$0}.filter{!$0.isEmpty}.joined(separator:" · ") }
}
private struct NexusGitBuilds:Decodable{let workflow_runs:[NexusGitBuild]}
private struct NexusGitArtifact:Decodable,Identifiable {
    let id:Int64;let name:String;let size_in_bytes:Int64?;let expired:Bool?;let expires_at:String?;let digest:String?
    struct Run:Decodable{let id:Int64}
    let workflow_run:Run?
}
private struct NexusGitArtifacts:Decodable {let artifacts:[NexusGitArtifact]}
struct NexusGitBuildsView:View {
    @ObservedObject var model:AppModel
    let repo:SourceRepo
    private let run:NexusGitBuild?
    init(model:AppModel,repo:SourceRepo){self.model=model;self.repo=repo;self.run=nil}
    private init(model:AppModel,repo:SourceRepo,run:NexusGitBuild){self.model=model;self.repo=repo;self.run=run}
    private struct Origin:Hashable{let server:String;let login:String;let repo:Int;let run:Int64?}
    private var origin:Origin? {
        guard model.authenticated,!model.locked,let login=model.cookie,!login.isEmpty,
              model.repos.contains(where:{$0.id==repo.id && $0.full_name==repo.full_name}),
              NexusGitAuditPath.root(repo.full_name) != nil else{return nil}
        return Origin(server:model.serverURL,login:login,repo:repo.id,run:run?.id)
    }
    @State private var bound:Origin?
    @State private var rows:[NexusGitBuild]=[]
    @State private var artifacts:[NexusGitArtifact]=[]
    @State private var freshRun:NexusGitBuild?
    @State private var busy=false
    @State private var issue:String?
    @State private var more=true
    @State private var page=0
    @State private var revision=UUID()
    var body:some View {
        List {
            if let origin,bound==origin {
                if let snapshot=run {
                    let run=freshRun ?? snapshot
                    Section(freshRun==nil ? "选中时的工作流快照" : "已核对的工作流记录") {
                        LabeledContent("编号",value:String(run.id))
                        if let number=run.run_number {LabeledContent("运行序号",value:String(number))}
                        if let attempt=run.run_attempt {LabeledContent("尝试",value:String(attempt))}
                        Text(run.title)
                        LabeledContent("返回状态",value:run.result.isEmpty ? "未返回" : run.result)
                        if let branch=run.head_branch {LabeledContent("分支",value:branch)}
                        Text(run.head_sha).font(.caption.monospaced()).textSelection(.enabled)
                        if let time=run.updated_at {LabeledContent("记录更新时间",value:time)}
                        if let url=URL(string:"https://github.com/"+repo.full_name+"/actions/runs/"+String(run.id)){
                            Link("在 GitHub 查看本次运行和下载项",destination:url)
                        }
                    }
                    Section("本次运行的产物") {
                        if artifacts.isEmpty && !busy && issue==nil && page>0 {Text("未返回可列出的产物。")}
                        ForEach(artifacts){ item in
                            VStack(alignment:.leading,spacing:4){
                                Text(item.name)
                                Text("ID "+String(item.id)).font(.caption.monospaced()).textSelection(.enabled)
                                if let n=item.size_in_bytes,n>=0 {Text(ByteCountFormatter.string(fromByteCount:n,countStyle:.file)).font(.caption)}
                                Text(item.expired.map{$0 ? "已过期" : "清单标记为未过期"} ?? "过期状态未返回").font(.caption)
                                if let expiry=item.expires_at {Text(expiry).font(.caption)}
                                if let digest=item.digest {Text(digest).font(.caption.monospaced()).textSelection(.enabled)}
                                if item.expired == false {NexusGitArtifactDownload(model:model,repository:repo.full_name,kind:"workflow",artifactID:item.id,name:item.name)}
                            }
                        }
                    }
                    Text("工作流成功不等于已签名、已安装或真机通过。产物按 GitHub 原名列出。").font(.caption)
                } else {
                    Section("GitHub Actions 实际运行"){
                        if rows.isEmpty && !busy && issue==nil && page>0 {Text("该仓库未返回运行记录。")}
                        ForEach(rows){item in
                            NavigationLink {NexusGitBuildsView(model:model,repo:repo,run:item)}
                            label:{VStack(alignment:.leading){Text(item.title).lineLimit(2);Text((item.result.isEmpty ? "状态未知" : item.result)+" · "+String(item.head_sha.prefix(12))).font(.caption)}}
                        }
                    }
                }
                if busy {ProgressView("正在读取 GitHub…")}
                if let issue {Section{Text(issue).foregroundStyle(Color.nexusWarning);Button("重试当前页"){Task{await readPage()}}.disabled(busy)}}
                if page>0 && more && !busy && issue==nil {Button("下一页"){Task{await readPage()}}}
                if page>=50{Text("本机列表上限 50 页；更早记录请在 GitHub 查看。").font(.caption)}
            } else {
                Text(origin==nil || bound != nil ? "仓库或登录来源已改变。" : "正在确认仓库…")
            }
        }
        .nexusNavigationSurface().navigationTitle(run==nil ? "工作流记录" : "运行与产物")
        .task(id:origin){let old=bound;reset();guard let origin,old==nil || old==origin else{return};bound=origin;await readPage()}
        .refreshable{guard let origin,bound==origin else{return}; reset();await readPage()}
    }
    private func reset(){revision=UUID();rows=[];artifacts=[];freshRun=nil;page=0;more=true;issue=nil;busy=false}
    private func readPage() async {
        guard let expected=origin,bound==expected,!busy,more,let base=NexusGitAuditPath.root(repo.full_name) else{return}
        let request=UUID(),next=page+1
        revision=request;issue=nil;busy=true
        defer{if revision==request{busy=false}}
        func current()->Bool{!Task.isCancelled && revision==request && origin==expected}
        let suffix="?per_page=30&page="+String(next)
        do{
            let n:Int
            if let run {
                guard run.id>0 else{throw URLError(.badURL)}
                if next==1 {
                    let live=try await GitSource.serverRead(model,base+"/actions/runs/"+String(run.id),as:NexusGitBuild.self,maxBytes:2_000_000)
                    guard current() else{return}
                    guard live.id==run.id,live.head_sha.caseInsensitiveCompare(run.head_sha) == .orderedSame else {throw URLError(.cannotParseResponse)}
                    freshRun=live
                }
                let response=try await GitSource.serverRead(model,base+"/actions/runs/"+String(run.id)+"/artifacts"+suffix,as:NexusGitArtifacts.self,maxBytes:2_000_000)
                guard current() else{return}
                guard response.artifacts.allSatisfy({$0.id>0 && ($0.workflow_run==nil || $0.workflow_run?.id==run.id)}) else{throw URLError(.cannotParseResponse)}
                var seen=Set(artifacts.map(\.id));artifacts+=response.artifacts.filter{seen.insert($0.id).inserted};n=response.artifacts.count
            }else{
                let response=try await GitSource.serverRead(model,base+"/actions/runs"+suffix,as:NexusGitBuilds.self,maxBytes:2_000_000)
                guard current() else{return}
                guard response.workflow_runs.allSatisfy({$0.id>0 && NexusGitAuditPath.sha($0.head_sha)}) else{throw URLError(.cannotParseResponse)}
                var seen=Set(rows.map(\.id));rows+=response.workflow_runs.filter{seen.insert($0.id).inserted};n=response.workflow_runs.count
            }
            page=next;more=n==30 && page<50
        }catch{
            guard current() else{return}
            issue=error.localizedDescription+"（私有仓库需 GitHub Actions 读取权限。）"
        }
    }
}
