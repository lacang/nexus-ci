import SwiftUI

struct SourceRepo: Decodable, Identifiable {
    let id:Int
    let full_name:String
    let name:String
    let description:String?
    let pushed_at:String?
    let default_branch:String
    let html_url:URL
    let open_issues_count:Int
}
struct RepoUpdate:Decodable,Identifiable {
    struct Details:Decodable { let message:String }
    let sha:String
    let commit:Details
    let html_url:URL
    var id:String { sha }
}
enum GitSource {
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
    @State var token = ""
    @State var query = ""
    @State var problem = ""
    @State var loading = false
    @State var configured = KeychainStore.load(key:GitSource.key) != nil
    @AppStorage("work.bindings") var bindings = Data()
    var links:[String:Int] { (try? JSONDecoder().decode([String:Int].self,from:bindings)) ?? [:] }
    var body:some View {
        List {
            Section {
                if !configured {
                    SecureField("GitHub 只读令牌",text:$token).autocorrectionDisabled()
                    Button("连接 GitHub") {
                        KeychainStore.save(token.trimmingCharacters(in:.whitespacesAndNewlines),key:GitSource.key)
                        token = ""; configured = true
                        Task { await reload() }
                    }.disabled(token.isEmpty)
                    Text("仅选需要的仓库，授予元数据与内容读取权限。令牌保存在本机钥匙串。").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("断开 GitHub",role:.destructive) {
                        KeychainStore.delete(key:GitSource.key); configured = false; model.repos = []; model.repoContext = ""
                    }.disabled(loading)
                }
                if loading { ProgressView("正在读取仓库") }
                if !problem.isEmpty { Text(problem).font(.callout).foregroundStyle(.red) }
            }
            Section("GitHub 仓库") {
                ForEach(model.repos.filter{query.isEmpty || $0.full_name.localizedCaseInsensitiveContains(query)}) { repo in
                    NavigationLink { RepoPage(model:model,repo:repo) } label: {
                        VStack(alignment:.leading,spacing:6) {
                            Text(repo.name).font(.headline)
                            Text(repo.full_name+"  ·  "+repo.default_branch).font(.caption).foregroundStyle(.secondary)
                            if let desc = repo.description { Text(desc).font(.subheadline).lineLimit(2) }
                        }.padding(.vertical,7)
                    }
                }
            }
            NavigationLink("跨端记录与手动归类") { WorkList(model:model,repo:nil) }
        }.navigationTitle("GitHub 工程").searchable(text:$query,prompt:"搜索仓库")
        .task { await reload() }.refreshable { await reload() }
    }
    func reload() async {
        guard !loading else { return }
        loading = true; problem = ""
        defer { loading = false }
        if configured {
            do {
                var result = [SourceRepo]()
                for i in 1...100 {
                    let batch = try await GitSource.read("user/repos?sort=pushed&per_page=100&page="+String(i),as:[SourceRepo].self)
                    result += batch
                    if batch.count < 100 { break }
                }
                var seen = Set<Int>()
                model.repos = result.filter { seen.insert($0.id).inserted }
                if result.isEmpty { problem = "当前令牌未返回任何可访问仓库" }
            } catch { problem = error.localizedDescription }
        }
        await model.refreshTasksV2()
        await model.loadSessions("hermes")
        await model.loadSessions("dsh")
        await model.refreshDshMac()
        await model.loadCodexSessions()
        for p in model.providers where p.isEnabled && p.isConfigured { await model.loadProviderSessions(p.id) }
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
            Text("按已加载的标题、摘要和路径匹配；受保护会话不列入跨端工程记录。点右侧文件夹可指定归属。").font(.footnote).foregroundStyle(.secondary)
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
        }.searchable(text:$query).navigationTitle(repo?.name ?? "跨端记录")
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
                Text(repo.description ?? repo.default_branch)
                Link("在 GitHub 打开",destination:repo.html_url)
                NavigationLink("关联任务与对话") { WorkList(model:model,repo:repo) }
                NavigationLink("工作流状态与构建产物") { NexusGitBuildsView(model:model,repo:repo) }
                NavigationLink("分支与源码变更") { NexusGitAuditView(model:model,repo:repo,kind:.branches,heading:"分支与提交") }
                Button(attached ? "已备选，返回首页选择共享":"将仓库简介和下列提交摘要加入共享备选") {
                    model.repoContext = repo.full_name+"\n"+(repo.description ?? "")+"\n"+updates.map{String($0.sha.prefix(8))+" "+String($0.commit.message.prefix(256))}.joined(separator:"\n")
                    attached = true
                }
                Text("不会自动发送。返回普通对话，在“共享权限”中核对并明确选择接收模型后才发送。").font(.footnote).foregroundStyle(.secondary)
            }
            Section("最近提交") {
                if !error.isEmpty { Text(error).foregroundStyle(.secondary) }
                ForEach(updates) { u in Link(destination:u.html_url) { Text(u.commit.message).lineLimit(3).font(.body) } }
            }
        }.navigationTitle(repo.name)
        .task {
            do { updates = try await GitSource.read("repos/"+repo.full_name+"/commits?per_page=10",as:[RepoUpdate].self) }
            catch { self.error = error.localizedDescription }
        }
    }
}
