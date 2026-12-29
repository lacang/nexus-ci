import SwiftUI
import CryptoKit

// Expert profiles are role templates, not another memory store or identities.
struct NexusExpertRole:Codable,Hashable,Identifiable {
    var name:String
    var method:String
    var id:String {name}
}
struct NexusExpertSource:Codable,Equatable,Hashable {
    let repo:String
    let path:String
    let revision:String
    let license:String
    let url:String
    let kind:String
    let note:String
}
private struct NexusExpertCatalogPage:Decodable {
    let schema_version:Int
    let revision:String
    let experts:Int
    let teams:Int
    let rejected:Int
    let categories:[String]
    let total:Int
    let items:[NexusExpertProfile]
    let next_offset:Int?
}
struct NexusExpertProfile:Codable,Identifiable,Equatable {
    var id:String
    var title:String
    var category:String
    var icon:String
    var summary:String
    var roles:[NexusExpertRole]
    var tags:[String]? = nil
    var source:NexusExpertSource? = nil
    var sources:[NexusExpertSource]? = nil
    var isTeam:Bool {roles.count>1}
    var maxCalls:Int {isTeam ? roles.count*3+1 : 3}
    var maxOutputTokens:Int {isTeam ? roles.count*3*1200+1800 : 3*4096}
    var budget:String {isTeam ? "\(roles.count) 位角色 · 最多 \(maxCalls) 次模型请求": "1 位角色 · 通常一次模型请求"}
    var payload:[String:Any] {[
        "version":1,"mode":isTeam ? "team":"single","title":title,"confirmed":true,
        "max_calls":maxCalls,"max_output_tokens":maxOutputTokens,
        "roles":roles.map{["name":$0.name,"method":$0.method]}
    ]}
    var singlePrefill:String {
        guard let role=roles.first else{return ""}
        return "本轮召唤 AI 专家：\(role.name)\n工作方法：\(role.method)\n说明：专家仅提供专业视角，沿用本会话及既有权限，不新增权限。\n任务："
    }
    var valid:Bool {
        !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && title.count<=80 &&
        (1...8).contains(roles.count) && Set(roles.map{$0.name.lowercased()}).count==roles.count &&
        roles.allSatisfy{!$0.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.name.count<=60 &&
            !$0.name.contains("\n") && !$0.method.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.method.count<=1800}
    }
}
struct NexusExpertAdvertisement:Decodable {
    let version:Int
    let max_members:Int
    let max_parallel:Int
    let tool_round_max:Int
    let member_output_tokens:Int
    let summary_output_tokens:Int
    let single_output_tokens:Int
    let team_text_only:Bool
    let same_provider:Bool
    let team_read_only:Bool
    func allows(_ profile:NexusExpertProfile)->Bool {
        version==1 && profile.roles.count<=max_members && tool_round_max==3 && member_output_tokens==1200 &&
        summary_output_tokens==1800 && single_output_tokens==4096 && same_provider && team_read_only && team_text_only
    }
}
struct NexusExpertActivation:Equatable {
    let profile:NexusExpertProfile
    let server:String
    let login:String?
    let thread:UUID
    let provider:String
    let model:String
    let endpoint:String
    @MainActor static func make(_ profile:NexusExpertProfile,app:AppModel,q:QuickStore)->Self? {
        guard profile.valid,app.authenticated,!app.locked,!q.busy,q.hasHistory(for:app.serverURL),app.chatPrivacyPermits("quick",q.current.id.uuidString),
              !q.provider.isEmpty,!q.model.isEmpty,let endpoint=app.provider(q.provider)?.base_url,!endpoint.isEmpty else{return nil}
        return Self(profile:profile,server:app.serverURL,login:app.cookie,thread:q.current.id,provider:q.provider,model:q.model,endpoint:endpoint)
    }
    @MainActor func matches(_ app:AppModel,_ q:QuickStore)->Bool {
        app.authenticated && !app.locked && server==app.serverURL && login==app.cookie && thread==q.current.id &&
        provider==q.provider && model==q.model && endpoint==(app.provider(q.provider)?.base_url ?? "") &&
        app.chatPrivacyPermits("quick",q.current.id.uuidString)
    }
}
private enum NexusExpertLibrary {
    static let categories=["全部","电商运营","技术工程","产品设计","学习研究","生活决策","内容创作"]
    static func key(_ server:String,_ owner:String)->String {
        "nexus.expertTemplates."+SHA256.hash(data:Data((server+"\u{0}"+owner).utf8)).prefix(16).map{String(format:"%02x",$0)}.joined()
    }
    static func read(_ server:String,owner:String?)->[NexusExpertProfile] {
        guard let owner,!owner.isEmpty,let data=UserDefaults.standard.data(forKey:key(server,owner)),let rows=try? JSONDecoder().decode([NexusExpertProfile].self,from:data) else{return []}
        return Array(rows.filter{$0.valid}.prefix(100))
    }
    static func save(_ rows:[NexusExpertProfile],server:String,owner:String?) {
        guard let owner,!owner.isEmpty else{return}
        if let data=try? JSONEncoder().encode(rows.filter{$0.valid}.prefix(100).map{$0}) {UserDefaults.standard.set(data,forKey:key(server,owner))}
    }
    static func favorites(_ server:String,owner:String?)->[NexusExpertProfile] {
        guard let owner,!owner.isEmpty,let data=UserDefaults.standard.data(forKey:key(server,owner)+".favorites"),let rows=try? JSONDecoder().decode([NexusExpertProfile].self,from:data) else{return []}
        return Array(rows.filter{$0.valid && $0.source != nil}.prefix(500))
    }
    static func saveFavorites(_ rows:[NexusExpertProfile],server:String,owner:String?) {
        guard let owner,!owner.isEmpty else{return}
        if let data=try? JSONEncoder().encode(Array(rows.prefix(500))) {UserDefaults.standard.set(data,forKey:key(server,owner)+".favorites")}
    }

}

struct NexusExpertCatalogView:View {
    @ObservedObject var model:AppModel
    var route:String
    var onPick:(NexusExpertProfile)->Void
    @State private var custom:[NexusExpertProfile]=[]
    @State private var favorites:[NexusExpertProfile]=[]
    @State private var remote:[NexusExpertProfile]=[]
    @State private var categories:[String]=[]
    @State private var revision:String?
    @State private var nextOffset:Int?
    @State private var expertCount:Int?
    @State private var teamCount:Int?
    @State private var total=0
    @State private var rejected=0
    @State private var generation=UUID()
    @State private var loading=false
    @State private var search=""
    @State private var category="全部"
    @State private var teams=false
    @State private var mine=false
    @State private var selected:NexusExpertProfile?
    @State private var editor:NexusExpertProfile?
    @State private var removing:NexusExpertProfile?
    @State private var confirm=false
    @State private var problem:String?
    @Environment(\.dynamicTypeSize) private var dynamicSize
    private var queryKey:String { [model.serverURL,model.cookie ?? "",String(model.authenticated),String(model.locked),String(teams),category,search].joined(separator:"\u{0}") }
    private var rows:[NexusExpertProfile] {
        if !mine{return remote}
        let local=custom+favorites
        return local.filter{item in item.isTeam==teams && (category=="全部" || category==item.category) &&
            (search.isEmpty || (item.title+" "+item.category+" "+item.summary+" "+item.roles.map{$0.name}.joined(separator:" ")).localizedCaseInsensitiveContains(search))}
    }
    private var categoryChoices:[String] { ["全部"] + (mine ? Array(Set((custom+favorites).map{$0.category})).sorted() : categories) }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                Button {mine.toggle();category="全部"} label:{
                    HStack(spacing:12){
                        Image(systemName:"person.crop.rectangle.stack").font(.system(size:25)).frame(width:44,height:44)
                        VStack(alignment:.leading,spacing:4){Text(mine ? "返回专家目录":"我的专家").font(.headline);Text("收藏 \(favorites.count) · 自建 \(custom.count)").font(.caption).foregroundStyle(.secondary)}
                        Spacer();Image(systemName:"chevron.right")
                    }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:20))
                }.buttonStyle(.plain)
                if !mine {
                    HStack(alignment:.firstTextBaseline){
                        if let expertCount,let teamCount {Text("\(expertCount) 位专家 · \(teamCount) 个专家团").font(.headline)} else {Text("GitHub 来源目录").font(.headline)}
                        Spacer();Button {Task{await load(reset:true)}} label:{Image(systemName:"arrow.clockwise").accessibilityLabel("刷新专家目录")}.disabled(loading)
                    }
                    if search.isEmpty && !categories.isEmpty {
                        ScrollView(.horizontal,showsIndicators:false){
                            HStack(spacing:10){
                                ForEach(categories,id:\.self){group in
                                    Button {category=group} label:{
                                        VStack(alignment:.leading,spacing:8){
                                            Image(systemName:"square.stack.3d.up").font(.system(size:23))
                                            Text(group).font(.headline)
                                            Text("查看专业角色").font(.caption).foregroundStyle(.secondary)
                                        }.padding(14).frame(width:160,alignment:.leading).background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:18))
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                Picker("类型",selection:$teams){Text("专家").tag(false);Text("专家团").tag(true)}.pickerStyle(.segmented)
                ScrollView(.horizontal,showsIndicators:false){
                    HStack(spacing:8){ForEach(categoryChoices,id:\.self){name in
                        Button(name){category=name}.font(.subheadline).padding(.horizontal,12).padding(.vertical,8)
                            .background(category==name ? Color.nexusTextSecondary.opacity(0.17):Color.clear,in:Capsule())
                    }}.buttonStyle(.plain)
                }
                if !mine && loading && remote.isEmpty {ProgressView("加载来源目录…").frame(maxWidth:.infinity).padding(30)}
                if !mine,let problem {VStack(alignment:.leading,spacing:8){Text(problem).foregroundStyle(.secondary);Button("重新加载"){Task{await load(reset:true)}}}.padding()}
                if rows.isEmpty && (!loading || mine) {
                    VStack(spacing:10){Image(systemName:"person.2.slash").font(.largeTitle).foregroundStyle(.secondary);Text(mine ? "暂无收藏或自建角色":"没有匹配的角色");Button("创建"+(teams ? "专家团":"专家")){create()}}
                        .frame(maxWidth:.infinity).padding(32)
                } else {
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:10),count:dynamicSize.isAccessibilitySize ? 1:2),spacing:10){
                        ForEach(rows){item in
                            Button {selected=item} label:{card(item)}.buttonStyle(.plain).accessibilityIdentifier("expert.card."+item.id)
                                .contextMenu {
                                    if item.source != nil {Button(favorites.contains(where:{$0.id==item.id}) ? "取消收藏":"收藏"){toggleFavorite(item)}}
                                    else {Button("编辑"){editor=item};Button("删除",role:.destructive){removing=item}}
                                }
                        }
                    }
                }
                if !mine && nextOffset != nil {
                    Button(loading ? "加载中…":"加载更多 · 已展示 \(remote.count) / \(total)") {Task {await load(reset:false)}}.disabled(loading).frame(maxWidth:.infinity).padding().accessibilityIdentifier("expert.loadMore")
                }
                if !mine && rejected>0 {Text("\(rejected) 条不符合来源要求的记录已排除。").font(.caption).foregroundStyle(.secondary)}
                Text("来源只证明模板出处，不代表已接通第三方软件。召唤沿用当前已授权的记忆、技能和模型；专家团真实独立请求，按供应商实际计费。").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal,16).padding(.vertical,12)
        }
        .navigationTitle("召唤专家")
        .searchable(text:$search,prompt:"搜索名称、专业、标签或项目")
        .toolbar{ToolbarItem(placement:.primaryAction){Button{create()}label:{Image(systemName:"plus").accessibilityLabel("创建专家或专家团")}}}
        .sheet(item:$selected){item in NavigationStack { detail(item) }}
        .sheet(item:$editor){item in NexusExpertEditView(profile:item){saved in
            if model.authenticated && !model.locked {
                if let index=custom.firstIndex(where:{$0.id==saved.id}){custom[index]=saved}else if custom.count<100{custom.append(saved)}
                NexusExpertLibrary.save(custom,server:model.serverURL,owner:model.cookie)
            }
            editor=nil
        }}
        .confirmationDialog("删除自建专家？",isPresented:Binding(get:{removing != nil},set:{if !$0{removing=nil}}),titleVisibility:.visible){
            Button("删除",role:.destructive){
                if let removing,model.authenticated,!model.locked {custom.removeAll{$0.id==removing.id};NexusExpertLibrary.save(custom,server:model.serverURL,owner:model.cookie)}
                removing=nil
            }
        }
        .onAppear{restoreLocal()}
        .onChange(of:model.serverURL){_ in invalidate()}
        .onChange(of:model.cookie){_ in invalidate()}
        .onChange(of:model.locked){value in if value{invalidate()}else{restoreLocal()}}
        .onChange(of:teams){_ in category="全部"}
        .task(id:queryKey){try? await Task.sleep(nanoseconds:220_000_000);if !Task.isCancelled{await load(reset:true)}}
    }
    private func restoreLocal(){
        guard model.authenticated,!model.locked else{return}
        custom=NexusExpertLibrary.read(model.serverURL,owner:model.cookie)
        favorites=NexusExpertLibrary.favorites(model.serverURL,owner:model.cookie)
    }
    private func invalidate(){
        generation=UUID();custom=[];favorites=[];remote=[];categories=[];revision=nil;nextOffset=nil;selected=nil;editor=nil;confirm=false;loading=false;expertCount=nil;teamCount=nil;problem=nil
        restoreLocal()
    }
    @MainActor private func load(reset:Bool) async {
        guard model.authenticated,!model.locked else{return}
        if !reset && (loading || nextOffset==nil){return}
        let token=UUID();generation=token;let identity=queryKey
        let offset=reset ? 0 : (nextOffset ?? 0)
        if reset {remote=[];nextOffset=nil;problem=nil;revision=nil}
        loading=true
        defer{if token==generation{loading=false}}
        var parts=URLComponents()
        parts.queryItems=[URLQueryItem(name:"kind",value:teams ? "team":"single"),URLQueryItem(name:"q",value:search),
                         URLQueryItem(name:"category",value:category=="全部" ? "":category),URLQueryItem(name:"offset",value:String(offset)),URLQueryItem(name:"limit",value:"40")]
        if !reset,let revision {parts.queryItems?.append(URLQueryItem(name:"revision",value:revision))}
        do {
            let data=try await model.client.decode(NexusExpertCatalogPage.self,path:"api/nexus/experts/catalog?"+(parts.percentEncodedQuery ?? ""))
            guard token==generation,identity==queryKey,model.authenticated,!model.locked,!Task.isCancelled else{return}
            guard data.schema_version==1,data.items.allSatisfy({$0.source != nil && $0.valid}) else{problem="服务器目录版本或来源不匹配。";return}
            var seen=Set(remote.map{$0.id});remote += data.items.filter{seen.insert($0.id).inserted}
            categories=data.categories;revision=data.revision;nextOffset=data.next_offset;total=data.total;expertCount=data.experts;teamCount=data.teams;rejected=data.rejected
            problem=nil
        } catch {
            if token==generation,identity==queryKey,!Task.isCancelled {problem="专家目录暂不可用。请刷新或查看已收藏模板。"}
        }
    }
    private func toggleFavorite(_ item:NexusExpertProfile){
        guard model.authenticated,!model.locked,item.source != nil else{return}
        if favorites.contains(where:{$0.id==item.id}){favorites.removeAll{$0.id==item.id}}
        else if favorites.count<500{favorites.append(item)}
        NexusExpertLibrary.saveFavorites(favorites,server:model.serverURL,owner:model.cookie)
    }
    private func create(){
        guard model.authenticated,!model.locked else{return}
        let roles=teams ? [NexusExpertRole(name:"角色一",method:""),.init(name:"角色二",method:"")]:[.init(name:"",method:"")]
        editor=NexusExpertProfile(id:UUID().uuidString,title:"",category:category=="全部" ? "技术工程":category,icon:teams ? "person.3.fill":"person.crop.circle",summary:"",roles:roles)
    }
    private func accent(_ category:String)->Color {
        let palette:[Color]=[.blue,.teal,.indigo,.orange,.purple,.green,.cyan,.mint]
        let index=category.unicodeScalars.reduce(0){($0+Int($1.value)) % palette.count}
        return palette[index]
    }
    private func card(_ item:NexusExpertProfile)->some View {
        VStack(alignment:.leading,spacing:9){
            HStack(alignment:.top,spacing:9){
                Image(systemName:item.icon).font(.system(size:23,weight:.medium)).foregroundStyle(accent(item.category))
                    .frame(width:38,height:38).background(accent(item.category).opacity(0.12),in:Circle())
                Text(item.title).font(.headline).lineLimit(2).frame(maxWidth:.infinity,alignment:.leading)
                if favorites.contains(where:{$0.id==item.id}){Image(systemName:"star.fill").font(.caption).foregroundStyle(.orange)}
            }
            Text(item.summary.isEmpty ? item.roles.map{$0.name}.joined(separator:"、"):item.summary)
                .font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
            Spacer(minLength:0)
            Text(item.category+(item.isTeam ? " · \(item.roles.count) 位角色":"")).font(.caption2)
                .padding(.horizontal,8).padding(.vertical,5).background(Color.nexusTextSecondary.opacity(0.12),in:Capsule())
            Text(item.source?.repo ?? "自建模板").lineLimit(1).font(.caption2).foregroundStyle(.secondary)
        }.padding(14).frame(maxWidth:.infinity,minHeight:166,alignment:.leading).background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:21))
    }
    private func flow(_ item:NexusExpertProfile)->some View {
        VStack(spacing:10){
            Label("你的任务",systemImage:"text.bubble").font(.headline).frame(maxWidth:.infinity).padding(10).background(Color.nexusTextSecondary.opacity(0.10),in:RoundedRectangle(cornerRadius:12))
            Image(systemName:"arrow.down").foregroundStyle(.secondary)
            Text("独立分工 · 最多同时4路").font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:dynamicSize.isAccessibilitySize ? 1:2),spacing:8){
                ForEach(item.roles){role in VStack(alignment:.leading,spacing:5){Label(role.name,systemImage:"person.fill").font(.subheadline.weight(.medium));Text(role.method).font(.caption).foregroundStyle(.secondary).lineLimit(3)}.frame(maxWidth:.infinity,alignment:.leading).padding(10).background(Color.nexusTextSecondary.opacity(0.10),in:RoundedRectangle(cornerRadius:12))}
            }
            Image(systemName:"arrow.down").foregroundStyle(.secondary)
            Label("团长汇总真实成员结果",systemImage:"rectangle.3.group.bubble.left").font(.headline).frame(maxWidth:.infinity).padding(10).background(Color.nexusTextSecondary.opacity(0.10),in:RoundedRectangle(cornerRadius:12))
        }.accessibilityElement(children:.contain).accessibilityIdentifier("expert.team.flow")
    }
    private func sourceRow(_ source:NexusExpertSource)->some View {
        VStack(alignment:.leading,spacing:6){
            Text(source.repo).font(.headline)
            Text(source.note).font(.subheadline)
            Text("版本：\(source.revision.prefix(12)) · 许可证：\(source.license)").font(.caption).foregroundStyle(.secondary)
            Text(source.path).font(.caption).foregroundStyle(.secondary)
            if let url=URL(string:source.url),url.scheme=="https",url.host=="github.com"{Link("查看固定版本源码",destination:url)}
        }
    }
    private func detail(_ item:NexusExpertProfile)->some View {
        List{
            Section{Label(item.title,systemImage:item.icon).font(.title2.bold());Text(item.summary)}
            if let source=item.source {
                Section("GitHub 来源与许可"){sourceRow(source);ForEach(item.sources ?? [],id:\.self){sourceRow($0)}
                    Text("该模板为 Nexus 角色配置，不表示第三方项目已部署。").font(.caption).foregroundStyle(.secondary)
                    Button(favorites.contains(where:{$0.id==item.id}) ? "取消收藏":"收藏专家"){toggleFavorite(item)}
                }
            }
            if item.isTeam {Section("协作流程"){flow(item)}}
            Section("角色与方法"){ForEach(item.roles){r in VStack(alignment:.leading,spacing:5){Text(r.name).font(.headline);Text(r.method).font(.subheadline).foregroundStyle(.secondary)}}}
            Section("本轮使用方式"){
                Text(route=="dot" && !item.isTeam ? "沿用当前 Dot 会话与模型，角色方法会作为可编辑草稿加入。不会自动发送。":"普通模型："+(model.quickStore.model.isEmpty ? "尚未选择":model.quickStore.model))
                if item.isTeam {
                    Text("按现有只读授权运行，最多同时4位；各角色独立输出，最后统一汇总。模型请求最多 \(item.maxCalls) 次，输出上限合计 \(item.maxOutputTokens) token（不含输入及供应商独立的推理计费）。")
                    if route=="dot"{Text("当前 Dot/Hermes 无专家团并发协议。确认后前往普通模型短对话，选定模型再发送。").foregroundStyle(.secondary)}
                } else {Text("不会创建新记忆或自动增加权限。").foregroundStyle(.secondary)}
            }
            Section{
                Button(route=="dot" && item.isTeam ? "前往短对话召唤":"召唤 · 加入本轮") {confirm=true}.disabled(!model.authenticated || model.locked)
            }
        }.navigationTitle("专家详情").toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){selected=nil}}}
        .confirmationDialog("确认加入本轮？",isPresented:$confirm,titleVisibility:.visible){
            Button("确认，不立即发送"){
                guard model.authenticated,!model.locked else{return}
                selected=nil;onPick(item)
            }
        } message:{Text(item.isTeam ? "仅使用已选模型；发送时可能产生多次计费。确认只加入本轮任务，未发送任何请求。":"加入当前对话的角色方法，不增加工具权限。")}
    }
}
private struct NexusExpertEditView:View {
    @State var profile:NexusExpertProfile
    var save:(NexusExpertProfile)->Void
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        NavigationStack{
            Form{
                Section("基本信息"){
                    TextField("名称",text:$profile.title)
                    Picker("专业分类",selection:$profile.category){ForEach(Array(Set(NexusExpertLibrary.categories.dropFirst()).union([profile.category])).sorted(),id:\.self){Text($0).tag($0)}}
                    TextField("简介",text:$profile.summary,axis:.vertical).lineLimit(2...4)
                }
                Section("角色与工作方法"){
                    ForEach(profile.roles.indices,id:\.self){index in
                        VStack(alignment:.leading,spacing:8){
                            TextField("角色名称",text:$profile.roles[index].name)
                            TextField("职责、方法和输出要求",text:$profile.roles[index].method,axis:.vertical).lineLimit(3...6)
                            if profile.roles.count>1 {Button("移除此角色",role:.destructive){profile.roles.remove(at:index)}}
                        }
                    }
                    if profile.roles.count<8 {Button("添加角色（最多8位）"){profile.roles.append(.init(name:"",method:""))}}
                }
                Text(profile.valid ? "保存仅存角色配置。不会调用模型或改变权限。":"名称和方法必填，角色名称不能重复。").font(.caption).foregroundStyle(.secondary)
            }.navigationTitle("编辑专家").toolbar{
                ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}
                ToolbarItem(placement:.confirmationAction){Button("保存"){save(profile);dismiss()}.disabled(!profile.valid)}
            }
        }
    }
}

@MainActor extension AppModel {
    func activateExpertInQuick(_ profile:NexusExpertProfile) {
        guard authenticated,!locked else{return}
        let host=serverURL,owner=cookie
        openShortConversation()
        Task { @MainActor in
            await quickStore.activateHistory(host)
            guard authenticated,!locked,quick,serverURL==host,cookie==owner else{return}
            _ = quickStore.selectExpert(profile,app:self)
        }
    }
}
