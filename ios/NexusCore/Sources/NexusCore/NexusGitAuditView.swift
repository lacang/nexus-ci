import SwiftUI

enum NexusGitAuditPath {
    static let pageSize=30
    static func root(_ fullName:String)->String? {
        let parts=fullName.split(separator:"/",omittingEmptySubsequences:false)
        guard parts.count==2,parts.allSatisfy({ part in
            !part.isEmpty && part != "." && part != ".." && part.utf8.count<=100 &&
            part.utf8.allSatisfy({(48...57).contains($0)||(65...90).contains($0)||(97...122).contains($0)||[45,46,95].contains($0)})
        }) else {return nil}
        return "repos/"+fullName
    }
    static func sha(_ value:String)->Bool {
        [40,64].contains(value.utf8.count) && value.utf8.allSatisfy({(48...57).contains($0)||(65...70).contains($0)||(97...102).contains($0)})
    }
    enum ViewKind:Hashable {case branches;case commits(String);case files(String)}
    static func path(_ name:String,_ kind:ViewKind,_ page:Int)->String?{
        guard let base=root(name), (1...100).contains(page) else{return nil}
        let tail="per_page=\(pageSize)&page=\(page)"
        switch kind {
        case .branches:return base+"/branches?"+tail
        case .commits(let head):guard sha(head) else{return nil};return base+"/commits?sha="+head+"&"+tail
        case .files(let commit):guard sha(commit) else{return nil};return base+"/commits/"+commit+"?"+tail
        }
    }
}

struct NexusGitBranch:Decodable,Identifiable {
    struct Commit:Decodable{let sha:String}
    let name:String;let commit:Commit;var id:String{name}
}
struct NexusGitFile:Decodable,Identifiable {
    let filename:String;let previous_filename:String?;let status:String?
    let additions:Int?;let deletions:Int?;let patch:String?
    var id:String{filename}
    func bounded()->Self {
        .init(filename:filename,previous_filename:previous_filename,status:status,
              additions:additions,deletions:deletions,patch:patch.map{String($0.prefix(12001))})
    }
}
private struct NexusGitChangeSet:Decodable {
    let sha:String;let files:[NexusGitFile]?
}
struct NexusGitAuditView:View {
    @ObservedObject var model:AppModel
    let repo:SourceRepo
    let kind:NexusGitAuditPath.ViewKind
    let heading:String
    private struct Scope:Hashable {let server:String;let login:String;let repo:Int;let kind:NexusGitAuditPath.ViewKind}
    @State private var shown:Scope?
    @State private var pinned:Scope?
    @State private var branches:[NexusGitBranch]=[]
    @State private var commits:[RepoUpdate]=[]
    @State private var files:[NexusGitFile]=[]
    @State private var page=0
    @State private var more=true
    @State private var busy=false
    @State private var issue:String?
    @State private var key=UUID()
    private var origin:Scope?{
        guard model.authenticated,!model.locked,let login=model.cookie,
              !login.isEmpty,model.repos.contains(where:{$0.id==repo.id && $0.full_name==repo.full_name}) else{return nil}
        return Scope(server:model.serverURL,login:login,repo:repo.id,kind:kind)
    }
    var body:some View {
        List {
            if origin==nil || (pinned != nil && pinned != origin) {
                Text("仓库或登录来源已经改变，请返回重新打开。")
            } else {
                if let issue { Section{Text(issue).foregroundStyle(Color.nexusWarning);Button("重试当前页"){Task{await readNext()}}.disabled(busy)} }
                if busy { Section{ProgressView("正在读取 GitHub…")} }
                if let origin,shown==origin { entries }
                if page>=100 {Text("已达本机 100 页上限；更早记录请在 GitHub 查看。").font(.caption)}
                if page>0 && more && !busy && issue==nil {
                    Button("读取下一页"){Task{await readNext()}}
                }
            }
        }
        .nexusNavigationSurface().navigationTitle(heading)
        .task(id:origin) {
            let old=pinned;clear()
            guard let origin,old==nil || old==origin else{return}
            pinned=origin;await readNext()
        }
    }
    @ViewBuilder private var entries:some View {
        switch kind {
        case .branches:
            if branches.isEmpty { Text("GitHub 未返回分支。") }
            ForEach(branches){ item in
                NavigationLink{ NexusGitAuditView(model:model,repo:repo,kind:.commits(item.commit.sha),heading:item.name) }
                label:{ VStack(alignment:.leading){Text(item.name);Text("读取时的提交 "+String(item.commit.sha.prefix(12))).font(.caption)} }
            }
        case .commits:
            if commits.isEmpty {Text("该分支快照未返回提交。")}
            ForEach(commits){ item in
                NavigationLink{NexusGitAuditView(model:model,repo:repo,kind:.files(item.sha),heading:"源码变更")}
                label:{VStack(alignment:.leading){Text(item.commit.message_zh ?? item.commit.message).lineLimit(3);Text(String(item.sha.prefix(12))).font(.caption.monospaced())}}
            }
        case .files(let sha):
            Section("提交"){Text(sha).font(.caption.monospaced()).textSelection(.enabled)}
            if files.isEmpty {Text("GitHub 未返回变更文件。")}
            ForEach(files){ file in
                DisclosureGroup {
                    if let previous=file.previous_filename {Text("原名："+previous)}
                    if let a=file.additions,let d=file.deletions {Text("+\(a) / −\(d)").font(.caption.monospaced())}
                    if let patch=file.patch,!patch.isEmpty {
                        ScrollView(.horizontal){Text(String(patch.prefix(12000))).font(.caption.monospaced()).textSelection(.enabled)}
                        if patch.count>12000 {Text("本机只展示前 12000 字符，不是完整差异。").font(.caption)}
                    } else {Text("GitHub 未提供文本差异，可能是二进制文件或内容过大。").font(.caption)}
                } label:{VStack(alignment:.leading){Text(file.filename);Text(file.status ?? "状态未知").font(.caption)}}
            }
            Text("只展示 GitHub 返回的文件和差异片段。").font(.caption)
        }
    }
    private func clear(){key=UUID();shown=nil;branches=[];commits=[];files=[];page=0;more=true;busy=false;issue=nil}
    private func readNext() async {
        guard let expected=origin,expected==pinned,!busy,more else{return}
        let next=page+1
        guard let path=NexusGitAuditPath.path(repo.full_name,kind,next) else{issue="来源标识或页码不受支持。";more=false;return}
        let request=UUID();key=request;busy=true;issue=nil
        defer{if key==request {busy=false}}
        func valid()->Bool{!Task.isCancelled && key==request && origin==expected && pinned==expected}
        do {
            let count:Int
            switch kind {
            case .branches:
                let batch=try await GitSource.serverRead(model,path,as:[NexusGitBranch].self,maxBytes:3_000_000)
                guard valid() else{return}
                guard batch.allSatisfy({!$0.name.isEmpty && NexusGitAuditPath.sha($0.commit.sha)}) else{throw URLError(.cannotParseResponse)}
                var seen=Set(branches.map(\.id));branches+=batch.filter{seen.insert($0.id).inserted};count=batch.count
            case .commits:
                let batch=try await GitSource.serverRead(model,path,as:[RepoUpdate].self,maxBytes:3_000_000)
                guard valid() else{return}
                guard batch.allSatisfy({NexusGitAuditPath.sha($0.sha)}) else{throw URLError(.cannotParseResponse)}
                var seen=Set(commits.map(\.id));commits+=batch.filter{seen.insert($0.id).inserted};count=batch.count
            case .files(let commit):
                let checked=try await GitSource.serverRead(model,path,as:NexusGitChangeSet.self,maxBytes:3_000_000)
                guard valid() else{return}
                guard checked.sha.caseInsensitiveCompare(commit) == .orderedSame, let batch=checked.files else{throw URLError(.cannotParseResponse)}
                var seen=Set(files.map(\.id));files+=batch.filter{seen.insert($0.id).inserted}.map{$0.bounded()};count=batch.count
            }
            shown=expected;page=next;more=count==NexusGitAuditPath.pageSize && page<100
        } catch {
            guard valid() else{return}
            issue=error.localizedDescription
        }
    }
}
