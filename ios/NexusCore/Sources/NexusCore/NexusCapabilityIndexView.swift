import SwiftUI
import Foundation

private struct NexusCapabilityIndexPage:Decodable {
    let schema_version:Int
    let revision:String
    let items:[NexusCapabilityIndexItem]
    let total:Int
    let catalog_count:Int
    let next_offset:Int?
    let warnings:[String]
}
private struct NexusCapabilityIndexItem:Decodable,Identifiable {
    struct Metadata:Decodable {
        let context_length:Int?
        let max_output_tokens:Int?
        let supports_tools:Bool?
        let supports_vision:Bool?
        let supports_files:Bool?
    }
    struct ToolEvidence:Decodable {
        let kind:String
        let type:String
        let status:String
    }
    let id:String
    let kind:String
    let name:String
    let source:String
    let status:String
    let provider_name:String?
    let permission:String?
    let metadata:Metadata?
    let tool_evidence:[ToolEvidence]?
    let members:Int?
    let category:String?
    let global_enabled:Bool?
    var statusText:String {
        switch status {
        case "verified_route_response":return "线路实测回复"
        case "observed_model_tool_call":return "实际模型调用"
        case "verified_response_identity_unconfirmed":return "有回复 · 身份待核对"
        case "configured_unverified","unverified":return "已配置 · 未实测"
        case "approved_unverified":return "已授权 · 未实测"
        case "historical_receipt_unbound":return "有旧回执 · 待复验"
        case "local_probe_only":return "仅本机探针"
        case "stale":return "回执已过期"
        case "not_authorized":return "未授权"
        case "not_configured":return "未配置"
        case "disabled":return "已停用"
        case "needs_reauth":return "认证失效"
        case "permission_denied":return "权限不足"
        case "insufficient_credit":return "供应商余额不足"
        case "rate_limited":return "供应商限流"
        case "model_identity_mismatch":return "返回模型身份不符"
        case "dispatch_failed_or_interrupted":return "调用失败或中断"
        case "catalog_template":return "来源已登记 · 模板"
        case "approved_installed_text","globally_enabled":return "技能文本已获授权"
        case "verified_read":return "只读实测通过"
        default:return global_enabled==true ? "已授权技能 · 执行待验" : "状态未确认"
        }
    }
    var color:Color {
        switch status {
        case "verified_route_response","observed_model_tool_call","verified_read":return .green
        case "needs_reauth","permission_denied","insufficient_credit","model_identity_mismatch","dispatch_failed_or_interrupted":return .red
        case "rate_limited","stale","verified_response_identity_unconfirmed":return .orange
        default:return .secondary
        }
    }
}

struct NexusCapabilityIndexView:View {
    @ObservedObject var model:AppModel
    @State private var kind="model"
    @State private var query=""
    @State private var rows:[NexusCapabilityIndexItem]=[]
    @State private var revision:String?
    @State private var next:Int?
    @State private var catalogCount:Int?
    @State private var matches=0
    @State private var warnings:[String]=[]
    @State private var busy=false
    @State private var issue:String?
    @State private var generation=UUID()
    private var origin:String {SharedScope.fence(model,nonce:"capability-index")}
    private var taskKey:String {[origin,kind,query].joined(separator:"|")}
    private let kinds:[String]=["model","tool","skill","connector","expert","team"]
    private func title(_ key:String)->String {
        switch key {case "model":return "模型线路";case "tool":return "底座工具";case "skill":return "技能";case "connector":return "连接器";case "expert":return "专家";case "team":return "专家团";default:return "能力"}
    }
    var body:some View {
        List {
            Section {
                Picker("能力类别",selection:$kind){ForEach(kinds,id:\.self){key in Text(title(key)).tag(key)}}
                    .accessibilityIdentifier("capability.index.kind")
                if let catalogCount {Text("共 \\(catalogCount) 项 · 匹配 \\(matches) 项").font(.subheadline)}
                Text("仅展示当前授权目录与真实回执。浏览不会调用模型或产生模型费用。")
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(warnings,id:\.self){warning in Text(warning).font(.caption).foregroundStyle(.orange)}
                if let issue {Text(issue).font(.footnote).foregroundStyle(.secondary)}
            }
            Section(title(kind)) {
                if busy && rows.isEmpty {ProgressView("读取索引…")}
                if !busy && rows.isEmpty && issue==nil {Text("没有匹配的能力").foregroundStyle(.secondary)}
                ForEach(rows){item in
                    NavigationLink {detail(item)} label:{row(item)}
                        .accessibilityIdentifier("capability.index.row."+item.id)
                }
                if next != nil {
                    Button(busy ? "读取中…" : "加载更多"){Task{await load(reset:false)}}.disabled(busy)
                }
            }
        }
        .nexusNavigationSurface()
        .navigationTitle("能力索引")
        .searchable(text:$query,prompt:"搜索模型、工具或技能")
        .task(id:taskKey){
            generation=UUID();rows=[];revision=nil;next=nil;busy=false;issue=nil;catalogCount=nil;matches=0;warnings=[]
            if !origin.isEmpty {try? await Task.sleep(nanoseconds:180_000_000);if !Task.isCancelled{await load(reset:true)}}
        }
        .refreshable{await load(reset:true)}
    }
    private func row(_ item:NexusCapabilityIndexItem)->some View {
        VStack(alignment:.leading,spacing:5){
            Text(item.name).font(.headline)
            Text(item.provider_name ?? item.source).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Label(item.statusText,systemImage:"circle.fill").font(.caption2).foregroundStyle(item.color)
        }.padding(.vertical,3)
    }
    private func detail(_ item:NexusCapabilityIndexItem)->some View {
        List {
            Section{Text(item.name).font(.title3.bold());Label(item.statusText,systemImage:"circle.fill").foregroundStyle(item.color)}
            Section("来源与声明"){
                LabeledContent("来源",value:item.source)
                if let category=item.category {LabeledContent("分类",value:category)}
                if let members=item.members {LabeledContent("角色数",value:String(members))}
                if let meta=item.metadata {
                    if let window=meta.context_length {LabeledContent("声明上下文",value:"\\(window) token")}
                    if let output=meta.max_output_tokens {LabeledContent("声明最大输出",value:"\\(output) token")}
                    if let support=meta.supports_tools {LabeledContent("原生工具声明",value:support ? "支持":"未声明支持")}
                    if let support=meta.supports_vision {LabeledContent("图片声明",value:support ? "支持":"不支持")}
                    if let support=meta.supports_files {LabeledContent("附件声明",value:support ? "支持":"不支持")}
                }
                if let permission=item.permission {
                    Text(permission=="typed_operator_owner_grants" ? "按服务器所有者批准范围执行":permission=="separate_owner_confirmation" ? "操作需所有者单独确认":"按当前已批准范围使用")
                }
            }
            if let evidence=item.tool_evidence,!evidence.isEmpty {
                Section("本线路实际工具回执"){
                    ForEach(Array(evidence.enumerated()),id:\.offset){entry in
                        let value=entry.element
                        LabeledContent(value.kind=="memory" ? "记忆":value.kind=="skill" ? "技能":value.kind=="server_operator" ? "服务器":value.kind=="connector" ? "连接器":"工具",
                            value: value.status=="model_tool_completed" ? "实际完成":value.status=="failed" ? "调用失败":"未通过验证")
                    }
                    Text("单项完成不代表全量能力验收。").font(.caption).foregroundStyle(.secondary)
                }
            }
        }.nexusNavigationSurface().navigationTitle("能力详情")
    }
    @MainActor private func load(reset:Bool) async {
        guard !origin.isEmpty,!busy else{return}
        let token=UUID();generation=token;let snapshot=taskKey
        let offset=reset ? 0 : (next ?? 0)
        if reset {rows=[];revision=nil;next=nil;issue=nil}
        busy=true
        defer{if generation==token{busy=false}}
        var c=URLComponents()
        c.queryItems=[.init(name:"kind",value:kind),.init(name:"q",value:query),.init(name:"offset",value:String(offset)),.init(name:"limit",value:"50")]
        if !reset,let revision{c.queryItems?.append(.init(name:"revision",value:revision))}
        do{
            let data=try await model.client.decode(NexusCapabilityIndexPage.self,path:"api/nexus/capability-index?"+(c.percentEncodedQuery ?? ""))
            guard token==generation,snapshot==taskKey,!Task.isCancelled else{return}
            guard data.schema_version==1 else{issue="服务器目录版本未确认";return}
            var ids=Set(rows.map{ $0.id });rows+=data.items.filter{ids.insert($0.id).inserted}
            revision=data.revision;next=data.next_offset;matches=data.total;catalogCount=data.catalog_count;warnings=data.warnings
        }catch{
            if token==generation,snapshot==taskKey,!Task.isCancelled{issue="暂时无法核实能力索引，请刷新。"}
        }
    }
}
