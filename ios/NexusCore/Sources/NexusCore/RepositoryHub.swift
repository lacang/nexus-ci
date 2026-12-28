import SwiftUI

struct SourceRepo: Decodable, Identifiable {
    let id:Int
    let full_name:String
    let name:String
    let description:String?
    let description_zh:String?
    let pushed_at:String?
    let default_branch:String
    let html_url:URL
    let open_issues_count:Int
    let governance_class:String?
    let can_read:Bool?
    let project_ids:[String]?
    var governanceLabel:String {
        switch governance_class {
        case "engineering_unmapped":return "工程归属待确认"
        case "metadata_only":return "仅仓库元数据"
        case "data_only":return "私人数据仓 · 仅元数据"
        case "archive_only":return "归档与备份 · 仅元数据"
        case "mirror":return "镜像 · 非源码权威"
        case "fork":return "上游分叉 · 非生产源"
        case "placeholder":return "保留编号的占位仓"
        case "unknown":return "性质待核对"
        default:return project_ids?.isEmpty == false ? "已关联工程" : "工程仓库"
        }
    }
}
struct RepoUpdate:Decodable,Identifiable {
    struct Details:Decodable { let message:String; let message_zh:String? }
    let sha:String
    let commit:Details
    let html_url:URL
    var id:String { sha }
}
enum GitSource {
    // Project reads always travel through the owner-authenticated Nexus server.
    // Keep legacy read for source-reviewed skill import until the skill lane migrates it.
    @MainActor static func serverRead<T:Decodable>(_ model:AppModel,_ path:String,as type:T.Type,maxBytes:Int?=nil) async throws -> T {
        guard model.authenticated,!model.locked,model.cookie != nil else {throw URLError(.userAuthenticationRequired)}
        var allowed=CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn:"&=+#?")
        guard let encoded=path.addingPercentEncoding(withAllowedCharacters:allowed) else{throw URLError(.badURL)}
        let origin=model.cookie;let server=model.serverURL
        let (data,_)=try await model.client.raw("/api/nexus/github/read?path="+encoded)
        guard !Task.isCancelled,model.cookie==origin,model.serverURL==server,model.authenticated,!model.locked else{throw URLError(.cancelled)}
        if let maxBytes,data.count>maxBytes{throw URLError(.dataLengthExceedsMaximum)}
        return try JSONDecoder().decode(type,from:data)
    }
    static let key = "github.read.v1"
    static func read<T:Decodable>(_ path:String,as type:T.Type,maxBytes:Int?=nil) async throws -> T {
        guard let token = KeychainStore.load(key:key), !token.isEmpty else { throw URLError(.userAuthenticationRequired) }
        guard let url = URL(string:"https://api.github.com/"+path),url.host=="api.github.com" else { throw URLError(.badURL) }
        var request = URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:18)
        request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
        request.setValue("application/vnd.github+json",forHTTPHeaderField:"Accept")
        let session = URLSession(configuration:.ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let data:Data, response:URLResponse
        if let cap=maxBytes {
            let (bytes,reply)=try await session.bytes(for:request)
            guard reply.expectedContentLength<=Int64(cap) else {throw URLError(.dataLengthExceedsMaximum)}
            if (reply as? HTTPURLResponse)?.statusCode != 200 {data=Data()} else {
                var buffer=Data()
                for try await byte in bytes {
                    guard buffer.count<cap else{throw URLError(.dataLengthExceedsMaximum)}
                    buffer.append(byte)
                }
                data=buffer
            }
            response=reply
        } else { (data,response)=try await session.data(for:request) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw NSError(domain:"GitHub",code:1,userInfo:[NSLocalizedDescriptionKey:"GitHub 请求失败（HTTP "+String((response as? HTTPURLResponse)?.statusCode ?? 0)+"），请检查授权及仓库读取范围。"])
        }
        return try JSONDecoder().decode(type,from:data)
    }
}
struct WorkEntry:Identifiable {
    let id:String, origin:String, title:String, detail:String
    func belongs(_ repo:SourceRepo) -> Bool {
        let text = (title+" "+detail).lowercased()
        let pattern = "(?<![a-z0-9_.-])"+NSRegularExpression.escapedPattern(for:repo.name.lowercased())+"(?![a-z0-9_-])"
        return text.contains(repo.full_name.lowercased()) || (repo.name.count >= 4 && text.range(of:pattern,options:.regularExpression) != nil)
    }
}
@MainActor extension AppModel {
    var gathered:[WorkEntry] {
        var all = [WorkEntry]()
        func add(_ source:String,_ key:String,_ title:String?,_ detail:String?) {
            let id = source+"/"+key
            guard !all.contains(where:{$0.id == id}) else { return }
            all.append(WorkEntry(id:id,origin:source,title:title ?? "未命名",detail:detail ?? ""))
        }
        for task in (tasksV2?.tasks ?? []) + (tasksV2?.history ?? []) + (tasksV2?.scheduled ?? []) {
            add(task.agent ?? "任务",task.id,task.title,[task.goal,task.stage,task.source,task.status].compactMap{$0}.joined(separator:" · "))
        }
        for (key,list) in chatSessions {
            for item in list where !chatPrivacyProtected(key, item.id) { add(key == "hermes" ? "Dot":"DSH 服务器",item.id,item.title,item.preview) }
        }
        for item in macSessions { add("DSH Mac",item.id,item.title,item.cwd) }
        for item in macTasks { add("Mac 任务",item.id,item.title,[item.cwd,item.prompt,item.status].compactMap{$0}.joined(separator:" · ")) }
        for item in codexSessions { add("Codex",item.id,item.title,nil) }
        for (key,list) in providerSessions { for item in list where !chatPrivacyProtected("provider:" + key,item.id) { add(key,item.id,item.title,item.model) } }
        for item in [quickStore.current]+quickStore.history where !item.temporary && !item.rows.isEmpty && !chatPrivacyProtected("quick",item.id.uuidString) {
            add("短对话",item.id.uuidString,item.name,String(item.rows.map{$0.text}.joined(separator:" ").prefix(1800)))
        }
        return all
    }
}
struct RepositoryHub:View {
    @ObservedObject var model:AppModel
    @State var query = ""
    @State var problem = ""
    @State var loading = false
    @AppStorage("work.bindings") var bindings = Data()
    var links:[String:Int] { (try? JSONDecoder().decode([String:Int].self,from:bindings)) ?? [:] }
    var body:some View {
        List {
            Section {
                Label("服务器统一授权",systemImage:"checkmark.shield")
                Text("自动读取服务器已授权的工程仓库，不需要在手机输入 GitHub 令牌。").font(.caption).foregroundStyle(.secondary)
                if loading { ProgressView("正在读取仓库") }
                if !problem.isEmpty { Text(problem).font(.callout).foregroundStyle(.red) }
            }
            Section("GitHub 仓库") {
                ForEach(model.repos.filter{query.isEmpty || $0.full_name.localizedCaseInsensitiveContains(query)}) { repo in
                    NavigationLink { RepoPage(model:model,repo:repo) } label: {
                        VStack(alignment:.leading,spacing:6) {
                            Text(repo.name).font(.headline)
                            Text(repo.full_name+"  ·  "+repo.default_branch).font(.caption).foregroundStyle(.secondary)
                            Text(repo.governanceLabel).font(.caption2).foregroundStyle(.secondary)
                            if let desc = repo.description_zh ?? repo.description { Text(desc).font(.subheadline).lineLimit(2) }
                        }.padding(.vertical,7)
                    }
                }
            }
            NavigationLink("高级：待核查的跨端关联候选") { WorkList(model:model,repo:nil) }
        }.listStyle(.plain).scrollContentBackground(.hidden).background(Color.nexusBackground)
        .scrollDismissesKeyboard(.interactively).navigationTitle("GitHub 工程").searchable(text:$query,prompt:"搜索仓库")
        .task { await reload() }.refreshable { await reload() }
    }
    func reload() async {
        guard !loading else { return }
        loading = true; problem = ""
        defer { loading = false }
        let login=model.cookie,server=model.serverURL
        do {
            let result = try await GitSource.serverRead(model,"user/repos",as:[SourceRepo].self)
            guard !Task.isCancelled,model.cookie==login,model.serverURL==server,model.authenticated,!model.locked else{return}
            var seen = Set<Int>()
            model.repos = result.filter { seen.insert($0.id).inserted }
            if result.isEmpty {problem="服务器尚未返回已授权工程"}
        } catch {
            guard model.cookie==login,model.serverURL==server else{return}
            model.repos=[];model.repoContext="";problem=error.localizedDescription
        }
    }
}
struct WorkList:View {
    @ObservedObject var model:AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    let repo:SourceRepo?
    @AppStorage("work.bindings") var bindings = Data()
    @State var query = ""
    var body:some View {
        let links = (try? JSONDecoder().decode([String:Int].self,from:bindings)) ?? [:]
        let records = model.gathered.filter { row in
            guard query.isEmpty || (row.title+row.detail).localizedCaseInsensitiveContains(query) else {return false}
            guard let repo else {return true}
            if let id = links[row.id] {return id == repo.id}
            return row.belongs(repo)
        }
        return List {
            Text("仅候选：按当前标题、摘要和路径查找；不能作为正式工程归属。显式工程档案及真实交付由服务器统一维护。受保护对话不列入。").font(.footnote).foregroundStyle(.secondary)
            if records.isEmpty { Text("暂无匹配记录") }
            ForEach(records) { row in
                HStack {
                    VStack(alignment:.leading,spacing:6) {
                        Text(row.origin+" · "+(model.repos.first{$0.id == links[row.id]}?.name ?? (repo == nil ? "待归类":"自动匹配"))).font(.caption).foregroundStyle(.secondary)
                        Text(row.title).font(.headline).lineLimit(2)
                        if !row.detail.isEmpty { Text(row.detail).font(.callout).foregroundStyle(.secondary).lineLimit(3) }
                    }
                    Spacer()
                    Menu {
                        ForEach(model.repos) { r in Button(r.full_name) { bind(row,r.id) } }
                        Button("取消指定") { bind(row,nil) }
                    } label: { Image(systemName:"folder.badge.plus").frame(width:44,height:44) }
                }.padding(.vertical,5)
            }
        }.listStyle(.plain).scrollContentBackground(.hidden).background(Color.nexusBackground)
            .scrollDismissesKeyboard(.interactively).searchable(text:$query).navigationTitle(repo?.name ?? "跨端关联候选")
            .task {
                await model.refreshTasksV2()
                await model.loadSessions("hermes")
                await model.loadSessions("dsh")
                await model.refreshDshMac()
                await model.loadCodexSessions()
            }
    }
    func bind(_ row:WorkEntry,_ id:Int?) {
        var map = (try? JSONDecoder().decode([String:Int].self,from:bindings)) ?? [:]
        map[row.id] = id; bindings = (try? JSONEncoder().encode(map)) ?? bindings
    }
}
struct RepoPage:View {
    @ObservedObject var model:AppModel
    let repo:SourceRepo
    @State var updates = [RepoUpdate]()
    @State var error = ""
    @State var attached = false
    var body:some View {
        List {
            Section(repo.full_name) {
                Text(repo.description_zh ?? repo.description ?? repo.default_branch)
                Link("在 GitHub 打开",destination:repo.html_url)
                Text(repo.governanceLabel).font(.caption)
                if let ids=repo.project_ids,!ids.isEmpty{
                    ForEach(ids,id:\.self){pid in NavigationLink("对应工程 "+pid){ProjectDetailV2View(model:model,projectId:pid)}}
                }
                if repo.can_read==true {
                NavigationLink("关联任务与对话") { WorkList(model:model,repo:repo) }
                NavigationLink("工作流状态与构建产物") { NexusGitBuildsView(model:model,repo:repo) }
                NavigationLink("分支与源码变更") { NexusGitAuditView(model:model,repo:repo,kind:.branches,heading:"分支与提交") }
                Button(attached ? "已备选，返回首页选择共享":"将仓库简介和下列提交摘要加入共享备选") {
                    model.repoContext = repo.full_name+"\n"+(repo.description ?? "")+"\n"+updates.map{String($0.sha.prefix(8))+" "+String($0.commit.message.prefix(256))}.joined(separator:"\n")
                    attached = true
                }
                Text("不会自动发送。返回普通对话，在“共享权限”中核对并明确选择接收模型后才发送。").font(.footnote).foregroundStyle(.secondary)
                }else{Text("此仓库仅用于识别和归类，未读取内容或原始个人资料。").font(.caption)}
            }
            if repo.can_read==true { Section("最近提交") {
                if !error.isEmpty { Text(error).foregroundStyle(.secondary) }
                ForEach(updates) { u in
                    DisclosureGroup {
                        Text(u.commit.message).textSelection(.enabled)
                        Link("查看原始提交",destination:u.html_url)
                    } label:{Text(u.commit.message_zh ?? u.commit.message).lineLimit(3).font(.body)}
                }
            }}
        }.navigationTitle(repo.name)
        .task {
            guard repo.can_read == true else{return}
            do { updates = try await GitSource.serverRead(model,"repos/"+repo.full_name+"/commits?per_page=10",as:[RepoUpdate].self) }
            catch { self.error = error.localizedDescription }
        }
    }
}
