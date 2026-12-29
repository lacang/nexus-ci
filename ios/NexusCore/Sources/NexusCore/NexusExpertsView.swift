import SwiftUI
import CryptoKit

// Expert profiles are role templates, not another memory store or identities.
struct NexusExpertRole:Codable,Hashable,Identifiable {
    var name:String
    var method:String
    var id:String {name}
}
struct NexusExpertProfile:Codable,Identifiable,Equatable {
    var id:String
    var title:String
    var category:String
    var icon:String
    var summary:String
    var roles:[NexusExpertRole]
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
    private static func role(_ name:String,_ method:String)->NexusExpertRole {.init(name:name,method:method)}
    private static func profile(_ id:String,_ name:String,_ category:String,_ icon:String,_ summary:String,_ roles:[NexusExpertRole])->NexusExpertProfile {
        .init(id:"built:"+id,title:name,category:category,icon:icon,summary:summary,roles:roles)
    }
    static let builtins:[NexusExpertProfile] = [
        profile("live","直播运营顾问","电商运营","waveform","把销售、转化与投放数据拆成可执行的优化计划。",[role("直播运营","围绕直播目标、投放ROI、转化、客单及商品结构分析，列数据缺口，给出优先级和验证方法。")]),
        profile("creative","商业内容策划","电商运营","megaphone","针对受众、商品特点，形成有依据的传播和内容策略。",[role("内容策划","先提炼真实产品卖点，设计表达结构和验证方案，不虚构背书，不作违规功效承诺。")]),
        profile("architect","系统架构师","技术工程","cpu","从现状、约束与可靠性出发，拆解架构和验收。",[role("架构师","先读取可授权的真实证据；明确边界、接口、数据流、故障域、迁移与可回滚验收。不虚报执行。")]),
        profile("review","工程审计师","技术工程","checkmark.shield","找出代码、交互与验收的实质风险。",[role("质量审计","先列事实与证据，检查边界条件、错误处理、权限隔离、回归测试，区分静态与真实验证。")]),
        profile("product","产品体验设计师","产品设计","rectangle.on.rectangle","帮助把功能变成符合用户实际需要的体验。",[role("体验设计","按目标和真实场景分析任务流程、信息架构、视觉层级与可访问性，列可执行验收标准。")]),
        profile("study","学习研究助教","学习研究","book.closed","从资料中构建事实、概念、问题与可验证理解。",[role("学习研究","引用现有实际资料，区分事实、解释、争议和待核实事项，设计可检测理解的问题。")]),
        profile("decide","生活决策助手","生活决策","scale.3d","面向长期使用、时间和成本给出具体取舍。",[role("决策分析","澄清需求和硬限制，核对证据，比较生命周期成本和风险，给结论及下一步，不替代专业资质。")]),
        profile("editor","文字编辑","内容创作","text.quote","从用户意图出发优化表达、结构和语气。",[role("文字编辑","保留原意、事实和风格，优先可读性，避免捏造细节，指出重要信息缺口。")]),
        profile("delivery","软件交付专家团","技术工程","person.3.fill","产品、架构、工程及质量四路独立分析，团长汇总验收。",[
            role("产品负责人","拆真实需求、用户旅程、优先级与验收标准。"),role("架构师","分析架构、依赖与风险，提出可回滚方案。"),
            role("工程师","制定可执行实现步骤，检查真实代码与约束，不声称未做的修改。"),role("质量负责人","给出测试矩阵、安全、异常恢复与验收证据要求。")]),
        profile("operations","直播增长专家团","电商运营","chart.bar.xaxis","运营、数据、内容分工，汇总可验证的增长方案。",[
            role("运营策略","拆解渠道、商品、用户转化和目标。"),role("数据分析","只依据实际数据，核查ROI、转化和统计口径，列缺失。"),role("内容创意","针对真实产品设计口播与创意，提出实验方案。")]),
        profile("research","资料研究专家团","学习研究","books.vertical.fill","研究、批判性审阅和编辑分别工作，交付有证据的结论。",[
            role("研究员","找证据与背景，保留来源和日期。"),role("审阅员","挑战推理、查证据矛盾和不确定性。"),role("编辑","按用户目标整合结构和行动清单。")])
    ]
}

struct NexusExpertCatalogView:View {
    @ObservedObject var model:AppModel
    var route:String
    var onPick:(NexusExpertProfile)->Void
    @State private var custom:[NexusExpertProfile]=[]
    @State private var search=""
    @State private var category="全部"
    @State private var teams=false
    @State private var mine=false
    @State private var selected:NexusExpertProfile?
    @State private var editor:NexusExpertProfile?
    @State private var removing:NexusExpertProfile?
    @State private var confirm=false
    @State private var problem:String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicSize
    private var rows:[NexusExpertProfile] {
        let all=mine ? custom : custom+NexusExpertLibrary.builtins
        return all.filter{item in
            item.isTeam==teams && (category=="全部" || category==item.category) &&
            (search.isEmpty || (item.title+" "+item.category+" "+item.summary+" "+item.roles.map{$0.name}.joined(separator:" ")).localizedCaseInsensitiveContains(search))
        }
    }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                Button {mine.toggle();category="全部"} label:{
                    HStack(spacing:12){
                        Image(systemName:"person.crop.rectangle.stack").font(.system(size:25)).frame(width:44,height:44)
                        VStack(alignment:.leading,spacing:4){Text(mine ? "全部专家":"我的专家").font(.headline);Text("已创建专家与专家团").font(.caption).foregroundStyle(.secondary)}
                        Spacer();Image(systemName:"chevron.right")
                    }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:20))
                }.buttonStyle(.plain)
                if !mine && search.isEmpty {
                    ScrollView(.horizontal,showsIndicators:false){
                        HStack(spacing:10){
                            ForEach(Array(NexusExpertLibrary.categories.dropFirst()),id:\.self){group in
                                Button {category=group} label:{
                                    VStack(alignment:.leading,spacing:7){
                                        Text(group).font(.headline)
                                        ForEach(Array(NexusExpertLibrary.builtins.filter{$0.category==group}.prefix(3))){p in
                                            Label(p.title,systemImage:p.icon).font(.caption).lineLimit(1)
                                        }
                                    }.padding(14).frame(width:204,alignment:.leading).background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:18))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                Picker("类型",selection:$teams){Text("专家").tag(false);Text("专家团").tag(true)}.pickerStyle(.segmented)
                ScrollView(.horizontal,showsIndicators:false){
                    HStack(spacing:8){ForEach(NexusExpertLibrary.categories,id:\.self){name in
                        Button(name){category=name}.font(.subheadline).padding(.horizontal,12).padding(.vertical,8)
                            .background(category==name ? Color.nexusTextSecondary.opacity(0.17):Color.clear,in:Capsule())
                    }}.buttonStyle(.plain)
                }
                if rows.isEmpty {
                    VStack(spacing:10){Image(systemName:"person.2.slash").font(.largeTitle).foregroundStyle(.secondary);Text(mine ? "暂无自建角色":"没有匹配的角色");Button("创建"+(teams ? "专家团":"专家")){create()}}
                        .frame(maxWidth:.infinity).padding(32)
                } else {
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:10),count:dynamicSize.isAccessibilitySize ? 1:2),spacing:10){
                        ForEach(rows){item in
                            Button {selected=item} label:{card(item)}.buttonStyle(.plain)
                                .contextMenu {
                                    if !item.id.hasPrefix("built:"){
                                        Button("编辑"){editor=item}
                                        Button("删除",role:.destructive){removing=item}
                                    }
                                }
                        }
                    }
                }
                Text("专家是 AI 角色模板；沿用已授权的记忆、技能和模型。专家团独立调用后再汇总，费用按供应商实际计量，不是人工专业服务。").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal,16).padding(.vertical,12)
        }
        .navigationTitle("召唤专家")
        .searchable(text:$search,prompt:"名称、专业、标签")
        .toolbar{ToolbarItem(placement:.primaryAction){Button{create()}label:{Image(systemName:"plus").accessibilityLabel("创建专家或专家团")}}}
        .sheet(item:$selected){item in
            NavigationStack { detail(item) }
        }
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
        .onAppear{custom=NexusExpertLibrary.read(model.serverURL,owner:model.cookie)}
        .onChange(of:model.serverURL){_ in custom=NexusExpertLibrary.read(model.serverURL,owner:model.cookie);selected=nil;editor=nil;confirm=false}
        .onChange(of:model.cookie){_ in custom=NexusExpertLibrary.read(model.serverURL,owner:model.cookie);selected=nil;editor=nil;confirm=false}
        .onChange(of:model.locked){value in if value{selected=nil;editor=nil;confirm=false}}
    }
    private func create(){
        guard model.authenticated,!model.locked else{return}
        let roles=teams ? [NexusExpertRole(name:"角色一",method:""),.init(name:"角色二",method:"")]:[.init(name:"",method:"")]
        editor=NexusExpertProfile(id:UUID().uuidString,title:"",category:category=="全部" ? "技术工程":category,icon:teams ? "person.3.fill":"person.crop.circle",summary:"",roles:roles)
    }
    private func card(_ item:NexusExpertProfile)->some View {
        VStack(alignment:.leading,spacing:9){
            HStack(alignment:.top,spacing:9){
                Image(systemName:item.icon).font(.system(size:23,weight:.medium)).foregroundStyle(Color.nexusTextPrimary)
                    .frame(width:38,height:38).background(Color.nexusTextSecondary.opacity(0.11),in:Circle())
                Text(item.title).font(.headline).lineLimit(2).frame(maxWidth:.infinity,alignment:.leading)
            }
            Text(item.summary.isEmpty ? item.roles.map{$0.name}.joined(separator:"、"):item.summary)
                .font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
            Spacer(minLength:0)
            Text(item.category+(item.isTeam ? " · \(item.roles.count) 位角色":"")).font(.caption2)
                .padding(.horizontal,8).padding(.vertical,5).background(Color.nexusTextSecondary.opacity(0.12),in:Capsule())
        }.padding(14).frame(maxWidth:.infinity,minHeight:142,alignment:.leading).background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:21))
    }
    private func detail(_ item:NexusExpertProfile)->some View {
        List{
            Section{Label(item.title,systemImage:item.icon).font(.title2.bold());Text(item.summary)}
            Section("角色与方法"){ForEach(item.roles){r in VStack(alignment:.leading,spacing:5){Text(r.name).font(.headline);Text(r.method).font(.subheadline).foregroundStyle(.secondary)}}}
            Section("本轮使用方式"){
                Text(route=="dot" && !item.isTeam ? "沿用当前 Dot 会话与模型，角色方法会作为可编辑草稿加入。不会自动发送。":"普通模型："+(model.quickStore.model.isEmpty ? "尚未选择":model.quickStore.model))
                if item.isTeam {
                    Text("按现有只读授权运行，最多同时4位；各角色独立输出，最后统一汇总。模型请求最多 \(item.maxCalls) 次，输出上限合计 \(item.maxOutputTokens) token（不含输入及供应商独立的推理计费）。")
                    if route=="dot"{Text("当前 Dot/Hermes 无专家团并发协议。确认后前往普通模型短对话，选定模型再发送。").foregroundStyle(.secondary)}
                } else {Text("不会创建新记忆或自动增加权限。").foregroundStyle(.secondary)}
            }
            Section{
                Button(route=="dot" && item.isTeam ? "前往短对话召唤":"召唤 · 加入本轮") { confirm=true }
                    .disabled(!model.authenticated || model.locked)
            }
            if let problem{Text(problem).foregroundStyle(.red)}
        }.navigationTitle("专家详情").toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){selected=nil}}}
        .confirmationDialog("确认加入本轮？",isPresented:$confirm,titleVisibility:.visible){
            Button("确认，不立即发送"){
                guard model.authenticated,!model.locked else{return}
                selected=nil
                onPick(item)
            }
        } message:{
            Text(item.isTeam ? "仅使用已选模型；发送时可能产生多次计费。确认只加入本轮任务，未发送任何请求。":"加入当前对话的角色方法，不增加工具权限。")
        }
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
                    Picker("专业分类",selection:$profile.category){ForEach(Array(NexusExpertLibrary.categories.dropFirst()),id:\.self){Text($0).tag($0)}}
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
