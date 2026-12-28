import SwiftUI
import Foundation

struct SharedConnectorItem: Decodable, Identifiable {
    let id: String
    let label: String
    let preview: String
    let source: String
    let revoked: Bool
    let registered:Bool?
    let status: String
    let checked_at: Int?
    let latency_ms: Int?
    let model_success_count:Int?
    let last_used_at:Int?
    let authorization_revision:Int?
    let authorization_changed_at:Int?
}
struct SharedConnectorDirectory: Decodable {
    let items: [SharedConnectorItem]
    let discovered: [String]
    let scope: String
    var readiness: Readiness? = nil
    struct Readiness: Decodable {
        let grant_state: String
        let configured_mcp: [Configuration]
        let github_credential_present: Bool
        struct Configuration: Decodable {
            let name: String
            let state: String
            let accepted: Int
            let active: Int
        }
    }
}
struct SharedConnectorResult: Decodable {
    let ok: Bool
    let status: String?
    let latency_ms: Int?
    struct Authorization:Decodable {
        let id:String; let registered:Bool; let revoked:Bool
        let authorization_revision:Int; let authorization_changed_at:Int
    }
    let authorization:Authorization?
}
struct ConnectorManagementView: View {
    @ObservedObject var model: AppModel
    @State private var directory: SharedConnectorDirectory?
    @State private var error: String?
    @State private var busy = false
    @State private var directoryOrigin = ""
    @State private var generation=UUID()
    @State private var lastReceipt:SharedConnectorResult.Authorization?
    private var origin:String{SharedScope.fence(model,nonce:"connector-management")}
    private func clear(){generation=UUID();directory=nil;directoryOrigin="";busy=false;pending=nil;confirmation=false;lastReceipt=nil;error=nil}
    @State private var query = ""
    @State private var category = "全部"
    #if os(iOS)
    @State private var dictating = false
    #endif
    @State private var pending: ConnectorAction?
    @State private var confirmation = false
    struct ConnectorAction {
        let item: SharedConnectorItem
        let test: Bool
        var registration:Bool? = nil
    }
    func matches(_ name: String) -> Bool { query.isEmpty || name.localizedCaseInsensitiveContains(query) }
    var body: some View {
        List {
            introSection
            if category=="全部" || category=="已授权" {approvedSection}
            if category=="需重授权" {problemStatusSection("needs_reauth")}
            if category=="暂不可用" {problemStatusSection("unavailable")}
            if category=="全部" || category=="待接线" {discoveredSection}
            if category=="推荐" {recommendationSection}
            if category=="热门" {popularitySection}
        }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("连接器与权限")
            .searchable(text:$query,prompt:"搜索连接器")
            #if os(iOS)
            .toolbar {Button {dictating=true} label:{Image(systemName:"mic")}.accessibilityLabel("语音搜索连接器")}
            .sheet(isPresented:$dictating) {NexusDictationSheet { query=$0 }}
            #endif
            .task(id:origin) { clear();await refresh() }
            .refreshable { await refresh() }
            .confirmationDialog("确认操作",isPresented:$confirmation,titleVisibility:.visible) {
                if let pending {
                    Button(actionLabel(pending)) {
                        Task { await perform(pending) }
                    }
                }
                Button("取消",role:.cancel) {}
            } message: {
                if let pending {
                    Text(pending.registration != nil ? "仅改变天枢本身的注册状态；不安装、卸载或执行外部软件，不变更账号权限。重新注册仍需单独启用。" : (pending.test ? "将使用服务器已有授权执行一次只读操作；不将结果发送给模型、不写入第三方数据。":"仅影响天枢普通模型共享，包括未结束请求的后续传播；已发出的请求不可回收，不会变更第三方账号授权。"))
                }
            }
    }
    private var introSection: some View {
        Section {
            Picker("目录",selection:$category) {
                ForEach(["全部","已授权","待接线","推荐","热门","需重授权","暂不可用"],id:\.self) {Text($0).tag($0)}
            }.pickerStyle(.menu)
            Text("服务器批准具体只读工具后，启用共享，并在会话内选择其授权范围；不会自动把全部连接器发给模型。").font(.caption).foregroundStyle(.secondary)
            if busy { ProgressView("正在读取或测试真实服务…") }
            if let error { Text(error).foregroundStyle(.red).font(.footnote) }
            if let lastReceipt,directoryOrigin==origin,!origin.isEmpty {
                Text("本次操作保存的授权版本 \(lastReceipt.authorization_revision) · "+(lastReceipt.registered && !lastReceipt.revoked ? "已启用共享" : "未启用共享")).font(.footnote).foregroundStyle(.secondary)
                Text(Date(timeIntervalSince1970:Double(lastReceipt.authorization_changed_at)),style:.time).font(.caption2).foregroundStyle(.secondary)
            }
            DisclosureGroup("高级诊断"){NavigationLink("授权及调用记录"){NexusSharedAuditView(model:model)}}
            Button("刷新真实授权目录") { Task { await refresh() } }.disabled(busy)
        }
    }
    @ViewBuilder private var approvedSection: some View {
        if let directory {
            Section("已批准的只读工具") {
                if directory.items.isEmpty {
                    Text("目前没有可选择的只读工具。服务器须核对现有配置和具体只读授权；此处无需重新填写账号或密钥。").foregroundStyle(.secondary)
                    if let state=directory.readiness?.grant_state {
                        switch state {
                        case "missing": Text("服务器尚未提供具体只读授权清单。").font(.caption)
                        case "unsafe_permissions": Text("服务器授权清单的保护状态不符合要求。").font(.caption)
                        case "empty_or_invalid","unreadable": Text("服务器授权清单为空或暂不可读取。").font(.caption)
                        default: EmptyView()
                        }
                    }
                }
                ForEach(directory.items.filter{matches($0.label)}) { item in connectorRow(item) }
            }
        }
    }
    private func connectorRow(_ item:SharedConnectorItem) -> some View {
        VStack(alignment:.leading,spacing:8) {
            Label(item.label,systemImage:item.source.hasPrefix("github") ? "chevron.left.forwardslash.chevron.right":"cable.connector").font(.headline)
            Text(statusText(item)).font(.subheadline)
                .foregroundStyle(item.revoked || item.status != "verified_read" ? Color.secondary:Color.green)
            Text(item.preview).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            DisclosureGroup("权限与详情") {
                Text(item.preview).textSelection(.enabled).font(.footnote)
                if let time=item.checked_at {Text(Date(timeIntervalSince1970:TimeInterval(time)),style:.date).font(.caption)}
                if let delay=item.latency_ms {Text("最近调用 \(delay) ms").font(.caption)}
            }
            rowActions(item)
        }.padding(.vertical,5)
    }
    private func actionLabel(_ action:ConnectorAction)->String {
        if let register=action.registration {return register ? "重新注册已批准能力":"移除天枢注册"}
        return action.test ? "测试已批准的实际只读范围" : (action.item.revoked ? "启用普通模型共享":"停用普通模型共享")
    }
    private func statusText(_ item:SharedConnectorItem) -> String {
        if item.registered==false {return "已移除天枢注册（服务器原配置未删除）"}
        if item.revoked { return "已停用共享" }
        if item.status=="verified_read" { return "上次真实只读调用通过" }
        if item.status=="failed" { return "上次只读操作失败" }
        if item.status=="tool_contract_changed" {return "工具输入规则或只读声明待重新核实；未执行"}
        if item.status=="needs_reauth" {return "上次真实请求 HTTP 401：需核对授权"}
        if item.status=="permission_denied" {return "上次真实请求 HTTP 403：权限不足或受限"}
        if item.status=="rate_limited" {return "上次真实请求 HTTP 429：限流"}
        if item.status=="unavailable" {return "上次真实请求失败：不可用"}
        return "未验证"
    }
    private func rowActions(_ item:SharedConnectorItem) -> some View {
        HStack {
            Button("执行只读测试") { pending=ConnectorAction(item:item,test:true);confirmation=true }
                .disabled(item.revoked || item.registered==false || busy)
            Spacer()
            Button(item.revoked ? "重新启用共享":"停用共享") { pending=ConnectorAction(item:item,test:false);confirmation=true }
                .disabled(busy || item.registered==false)
            Menu {
                Button(item.registered==false ? "重新注册":"移除天枢注册") {pending=ConnectorAction(item:item,test:false,registration:item.registered==false);confirmation=true}
            } label:{Image(systemName:"ellipsis.circle")}.disabled(busy)
        }.buttonStyle(.borderless).font(.subheadline)
    }
    @ViewBuilder private var discoveredSection: some View {
        if let directory {
            Section("已发现 · 待服务器核对") {
                let names=Array(Set(directory.discovered + (directory.readiness?.configured_mcp.map(\.name) ?? []))).sorted()
                if names.isEmpty { Text("服务器没有返回已发现配置").foregroundStyle(.secondary) }
                ForEach(names.filter{matches($0)},id:\.self) { name in
                    VStack(alignment:.leading,spacing:4) {
                        Label(name,systemImage:"cable.connector").font(.headline)
                        Text(readinessText(directory.readiness?.configured_mcp.first(where:{$0.name==name})?.state))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
    private func readinessText(_ state:String?)->String {
        switch state {
        case "configuration_disabled":return "服务器现有配置已停用"
        case "missing_exact_grant":return "已有配置；缺少具体只读工具授权"
        case "grant_filtered":return "已有授权条目；不符合当前安全规则，待核对"
        case "sharing_disabled":return "只读范围已批准；共享已停用"
        case "approved_scope":return "已有批准范围；在上方选择并测试"
        default:return "配置已发现；未验证，暂不可直接使用"
        }
    }
    @ViewBuilder private func problemStatusSection(_ status:String)->some View {
        if let directory{
            Section(status=="needs_reauth" ? "实际 HTTP 401" : "实际异常或停止共享"){
                let values=directory.items.filter{item in
                    matches(item.label) && (status=="needs_reauth" ? item.status=="needs_reauth" : (item.revoked || ["failed","permission_denied","rate_limited","unavailable","tool_contract_changed"].contains(item.status)))
                }
                if values.isEmpty {Text("没有相应已观测异常；未测试或缺配置的状态仍未知。").foregroundStyle(.secondary)}
                ForEach(values){item in connectorRow(item)}
            }
        }else{Text("未读取到真实状态").foregroundStyle(.secondary)}
    }
    @ViewBuilder private var popularitySection:some View {
        Section("本服务已观察使用量（不是全网热度）"){
            if let directory {
                let ranked=directory.items.filter{($0.model_success_count ?? 0)>0 && matches($0.label)}.sorted{($0.model_success_count ?? 0)>($1.model_success_count ?? 0)}
                if ranked.isEmpty {Text("尚无真实成功调用记录，热度未知。").foregroundStyle(.secondary)}
                ForEach(ranked){item in connectorRow(item)}
            }else{Text("未核实目录，热度未知。").foregroundStyle(.secondary)}
            Text("仅从新增计数功能上线后成功执行的实际普通模型工具调用统计，手动测试不计；未观测不代表零。").font(.caption2).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private var recommendationSection:some View {
        if let directory {
            Section("基于当前授权状态的操作建议（不是市场热度）") {
                let needTest=directory.items.filter{!$0.revoked && $0.status != "verified_read" && matches($0.label)}
                if needTest.isEmpty { Text("当前没有需要复验的已授权工具。").foregroundStyle(.secondary) }
                ForEach(needTest) {connectorRow($0)}
                if !directory.discovered.isEmpty {Text("已发现的配置可去待接线列表核对；发现不等于可直接连接，须服务器管理员批准。").font(.caption)}
            }
        } else {Text("目录未核实，不生成推荐。").foregroundStyle(.secondary)}
    }
    @MainActor private func refresh() async {
        guard !busy,!origin.isEmpty else { return }
        let start=origin,ticket=UUID(),client=model.client
        generation=ticket;busy=true;error=nil
        defer {if generation==ticket{busy=false}}
        do {
            let data=try await NexusQuickSessionWire.request(client,path:"api/nexus/shared-connectors",method:"GET",body:nil)
            let current=try JSONDecoder().decode(SharedConnectorDirectory.self,from:data)
            guard generation==ticket,origin==start,!Task.isCancelled else{return}
            directory=current;directoryOrigin=start
        }
        catch {if generation==ticket,origin==start {self.error="无法核实连接器状态，未显示未验证的授权。";directory=nil;directoryOrigin=""}}
    }
    @MainActor private func perform(_ action:ConnectorAction) async {
        let start=origin
        guard !busy,!start.isEmpty,start==directoryOrigin else { return }
        let ticket=UUID(),client=model.client
        generation=ticket;busy=true;error=nil;lastReceipt=nil
        do {
            let path=action.registration != nil ? "api/nexus/shared-connectors/registration" : (action.test ? "api/nexus/shared-connectors/test":"api/nexus/shared-connectors/enable")
            var payload:[String:Any]=["id":action.item.id,"confirmed":true]
            if let revision=action.item.authorization_revision {payload["expected_revision"]=revision}
            if let registered=action.registration {payload["registered"]=registered}
            else if !action.test {payload["enabled"]=action.item.revoked}
            let data=try await NexusQuickSessionWire.request(client,path:path,method:"POST",body:model.jsonBody(payload))
            let result=try JSONDecoder().decode(SharedConnectorResult.self,from:data)
            guard generation==ticket,origin==start else{return}
            if action.test {
                if result.ok {Haptics.success()} else {error="真实只读测试未通过，未标记为已连接。"}
            } else if result.ok,let receipt=result.authorization,receipt.id==action.item.id,
                      receipt.authorization_revision > (action.item.authorization_revision ?? -1),
                      (action.registration.map{receipt.registered==$0 && receipt.revoked} ?? (receipt.revoked != action.item.revoked)) {
                lastReceipt=receipt;Haptics.success()
            } else {
                error="尚未获得匹配的持久化授权回执；重新读取服务器状态。"
            }
        } catch {if generation==ticket,origin==start {self.error="服务器尚未确认操作或授权已更新，请重新核对目录。"}}
        guard generation==ticket,origin==start else{return}
        busy=false
        let message=error
        await refresh()
        guard origin==start else{return}
        if error==nil {error=message}
    }
}
