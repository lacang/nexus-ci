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
    var repo:String?=nil
    var level:String?=nil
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
        var hermes_memory_search:MemorySearch?=nil
        struct MemorySearch:Decodable { let state:String; let note:String? }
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

private struct ConnectorHandoffReceipt: Decodable, Identifiable {
    let target:String
    let requested_at:Int
    let status:String
    var id:String { target }
}
private struct ConnectorHandoffDirectory: Decodable { let items:[ConnectorHandoffReceipt] }
private struct ConnectorHandoffResult: Decodable { let ok:Bool; let handoff:ConnectorHandoffReceipt }

private enum ConnectorStoreBucket:CaseIterable,Hashable {
    case installed, available, attention
    var title:String {
        switch self {
        case .installed:return "已启用共享"
        case .available:return "可连接"
        case .attention:return "需授权与接线"
        }
    }
}

private struct ConnectorStoreGroup: Identifiable {
    let id:String
    let title:String
    let purpose:String
    let symbol:String
    let reference:String
    let items:[SharedConnectorItem]
    let readinessState:String?

    static func needsOwner(_ item:SharedConnectorItem)->Bool {
        ["needs_reauth","permission_denied","tool_contract_changed"].contains(item.status)
    }
    static func verified(_ item:SharedConnectorItem)->Bool {
        let expected=item.level=="write" ? "verified_write":item.level=="settings" ? "verified_settings":"verified_read"
        guard item.registered != false,!item.revoked,item.status==expected,
              let checked=item.checked_at,checked>0 else {return false}
        return NexusOperationsPresentation.recent(checked,seconds:24 * 3600) && (item.authorization_changed_at.map {checked >= $0} ?? true)
    }
    var verifiedCount:Int {items.filter(Self.verified).count}
    static func isMemoryReference(_ reference:String)->Bool {
        let key=reference.lowercased().filter{$0.isLetter || $0.isNumber}
        return ["basicmemory","memory","mcpbasicmemory"].contains(key)
    }
    var isMemoryGroup:Bool { Self.isMemoryReference(reference) }
    var summaryVerified:Bool { isMemoryGroup ? readinessState=="verified_search" : verifiedCount>0 }
    var enabledCount:Int {items.filter{$0.registered != false && !$0.revoked}.count}
    var actionable:[SharedConnectorItem] {
        items.filter { !Self.verified($0) && !Self.needsOwner($0) }
    }
    var handoffRequired:Bool {items.isEmpty || items.contains(where:Self.needsOwner) || (isMemoryGroup && !summaryVerified)}
    var bucket:ConnectorStoreBucket {
        if isMemoryGroup && !summaryVerified { return .attention }
        if verifiedCount>0 || items.contains(where:{$0.registered != false && !$0.revoked && !Self.needsOwner($0)}) {return .installed}
        return actionable.isEmpty ? .attention:.available
    }
    var summary:String {
        if isMemoryGroup && !summaryVerified {
            return readinessState=="configured_unverified" ? "动态记忆检索待实测" : "完整记忆尚未接通"
        }
        if verifiedCount>0 {
            return verifiedCount==items.count ? "已启用 · 最近验证通过":"\(verifiedCount) / \(items.count) 项最近验证通过"
        }
        if items.contains(where:{$0.status=="needs_reauth" || $0.status=="permission_denied"}) {return "需重新核对授权"}
        if enabledCount>0 {
            return items.contains(where:{["failed","unavailable","rate_limited"].contains($0.status)}) ? "已启用 · 最近读取失败，按需重试":"已启用 · 按需验证"
        }
        if !actionable.isEmpty {return "已有批准范围，可启用"}
        if !items.isEmpty {return "连接待核对"}
        switch readinessState {
        case "configuration_disabled":return "现有配置已停用"
        case "missing_exact_grant":return "已有配置 · 待批准范围"
        case "grant_filtered":return "已有配置 · 待核对权限"
        default:return "待服务器接线"
        }
    }

    private struct Seed {
        let reference:String
        var items:[SharedConnectorItem]=[]
        var readiness:String?
    }
    private static func validName(_ name:String)->Bool {
        name.range(of:"^[A-Za-z0-9_.-]{1,64}$",options:.regularExpression) != nil
    }
    // Map only identities that actually appear in the server directory.
    // Symbols are truthful system category icons, not fabricated brand logos.
    private static func appearance(_ key:String,_ reference:String,_ fallback:Int)->(String,String,String) {
        if key=="github" {
            return ("GitHub","管理已批准仓库的独立读取、写入与设置范围；写入和设置必须核对具体操作后执行。","chevron.left.forwardslash.chevron.right")
        }
        let normalized=reference.lowercased().filter{$0.isLetter || $0.isNumber}
        switch normalized {
        case "github","mcpgithub":return ("GitHub 服务器工具","从服务器已批准的 GitHub 工具读取指定工程信息。","chevron.left.forwardslash.chevron.right")
        case "gmail","mcpgmail":return ("Gmail 邮件","在已批准范围内读取邮件相关资料。","envelope")
        case "outlook","microsoftoutlook":return ("Outlook 邮件","在已批准范围内查看邮件相关信息。","envelope")
        case "googledrive","gdrive","mcpgoogledrive":return ("Google 云端硬盘","按已批准范围读取指定云端文件与资料。","externaldrive")
        case "googlecalendar","gcal","applecalendar","calendar":return ("日历","查看已批准的日程与时间信息。","calendar")
        case "notion","mcpnotion":return ("Notion","读取已批准的笔记与工作资料。","doc.text")
        case "slack","mcpslack":return ("Slack","在已批准范围内获取团队协作资料。","bubble.left.and.bubble.right")
        case "teams","microsoftteams":return ("Microsoft Teams","在已批准范围内读取团队协作信息。","person.2")
        case "linear":return ("Linear","查看已批准的任务与项目资料。","list.bullet.rectangle")
        case "dropbox":return ("Dropbox","查看已批准的文件与资料。","folder")
        case "onedrive","microsoftonedrive":return ("OneDrive","查看已批准的云端文件与资料。","externaldrive")
        case "icloud","icloudmail":return ("iCloud","在已批准范围内读取指定资料。","icloud")
        case "basicmemory","memory","mcpbasicmemory":return ("知识与记忆","复用 Hermes 已批准的记忆检索。手册工具验证不代表记忆搜索已接通。","books.vertical")
        case "filesystem","files":return ("文件资料","读取服务器批准的指定文件范围。","folder")
        case "tavily","bravesearch","search":return ("搜索服务","通过服务器批准的搜索能力获取信息。","magnifyingglass")
        case "playwright","browser":return ("网页资料","使用服务器已有批准的只读网页工具。","safari")
        default:return ("服务器连接器 · "+reference,"按服务器批准的具体只读范围获取资料，不会写入第三方数据。","link")
        }
    }
    static func groups(_ directory:SharedConnectorDirectory)->[Self] {
        var seeds:[String:Seed]=[:]
        func add(_ key:String,_ reference:String,_ state:String?=nil,_ item:SharedConnectorItem?=nil) {
            var seed=seeds[key] ?? Seed(reference:reference)
            if let state {seed.readiness=state}
            if let item {seed.items.append(item)}
            seeds[key]=seed
        }
        if directory.readiness?.github_credential_present==true {add("github","GitHub")}
        for config in directory.readiness?.configured_mcp ?? [] where validName(config.name) {
            add("mcp:"+config.name,config.name,config.state)
        }
        for name in directory.discovered where validName(name) {
            add("mcp:"+name,name)
        }
        for item in directory.items {
            if item.source=="github" || item.source=="github_file" || item.source=="github_access" {
                add("github","GitHub",nil,item)
            } else if item.source=="mcp" || item.source=="mcp_stdio" {
                let name=item.label.components(separatedBy:" · ").first ?? ""
                if validName(name) {add("mcp:"+name,name,nil,item)}
                else {add("scope:"+item.id,"服务器批准能力",nil,item)}
            } else {
                add("scope:"+item.id,"服务器批准能力",nil,item)
            }
        }
        return seeds.keys.sorted().enumerated().compactMap { index,key in
            guard let seed=seeds[key] else {return nil}
            let style=appearance(key,seed.reference,index+1)
            let state:String? = Self.isMemoryReference(seed.reference) ? (directory.readiness?.hermes_memory_search?.state ?? "unconfigured") : seed.readiness
            return Self(id:key,title:style.0,purpose:style.1,symbol:style.2,reference:seed.reference,
                        items:seed.items.sorted{$0.label<$1.label},readinessState:state)
        }
    }
    func matches(_ query:String)->Bool {
        query.isEmpty || title.localizedCaseInsensitiveContains(query) ||
        purpose.localizedCaseInsensitiveContains(query) || reference.localizedCaseInsensitiveContains(query) ||
        items.contains{$0.label.localizedCaseInsensitiveContains(query)}
    }
}

struct ConnectorManagementView: View {
    @ObservedObject var model:AppModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searchFocused:Bool
    @State private var directory:SharedConnectorDirectory?
    @State private var handoffs:[ConnectorHandoffReceipt]=[]
    @State private var handoffSupported=false
    @State private var error:String?
    @State private var notice:String?
    @State private var busy=false
    @State private var directoryOrigin=""
    @State private var generation=UUID()
    @State private var lastReceipt:SharedConnectorResult.Authorization?
    @State private var query=""
    @State private var showSearch=false
    @State private var selectedGroupID:String?
    @State private var pending:ConnectorAction?
    @State private var confirmation=false

    private enum Operation {
        case connect, verify, disable, registration(Bool), handoff
    }
    private struct ConnectorAction {
        let operation:Operation
        let groupID:String
        let item:SharedConnectorItem?
    }
    private var origin:String {SharedScope.fence(model,nonce:"connector-management")}
    private var groups:[ConnectorStoreGroup] {
        guard let directory,!origin.isEmpty,directoryOrigin==origin else {return []}
        return ConnectorStoreGroup.groups(directory)
    }
    private var selectedGroup:ConnectorStoreGroup? {
        groups.first{$0.id==selectedGroupID}
    }
    private func clear() {
        generation=UUID();directory=nil;directoryOrigin="";handoffs=[];handoffSupported=false
        busy=false;pending=nil;confirmation=false;lastReceipt=nil;error=nil;notice=nil
        selectedGroupID=nil;query="";showSearch=false;searchFocused=false
    }

    var body: some View {
        VStack(spacing:0) {
            header
            if showSearch && selectedGroup==nil {searchBar}
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    if let error {Label(error,systemImage:"exclamationmark.circle").font(.footnote).foregroundStyle(.red)}
                    if let notice {Label(notice,systemImage:"checkmark.circle").font(.footnote).foregroundStyle(.secondary)}
                    if let group=selectedGroup {
                        detail(group)
                    } else {
                        NavigationLink {
                            DiscoverConnectorStoreView(model:model)
                        } label:{
                            HStack(spacing:12) {
                                icon("square.grid.2x2")
                                VStack(alignment:.leading,spacing:4) {
                                    Text("连接器商店").font(.headline).foregroundStyle(Color.nexusTextPrimary)
                                    Text("发现、搜索官方 MCP 目录").font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName:"chevron.right").foregroundStyle(.secondary)
                            }.padding(14).background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:20,style:.continuous))
                        }.buttonStyle(.plain).accessibilityIdentifier("connector.market.open")
                        storeContent
                    }
                }.padding(.horizontal,20).padding(.vertical,16)
                    .frame(maxWidth:560)
                    .frame(maxWidth:.infinity)
            }.scrollDismissesKeyboard(.interactively)
                .refreshable {await refresh()}
        }.background(Color.nexusBackground.ignoresSafeArea())
            #if os(iOS)
            .toolbar(.hidden,for:.navigationBar)
            .navigationBarBackButtonHidden(true)
            #endif
            .task(id:origin) {clear();await refresh()}
            .confirmationDialog("确认连接器操作",isPresented:$confirmation,titleVisibility:.visible) {
                if let pending {
                    Button(actionLabel(pending)) {Task {await perform(pending)}}
                }
                Button("取消",role:.cancel){pending=nil}
            } message:{
                if let pending {Text(actionMessage(pending))}
            }
    }

    private var header:some View {
        ZStack {
            Text(selectedGroup?.title ?? "连接器").font(.headline).lineLimit(1)
                .padding(.horizontal,64)
            HStack {
                Button {
                    if selectedGroupID != nil {
                        selectedGroupID=nil;notice=nil;error=nil
                    } else {dismiss()}
                } label:{
                    Image(systemName:"chevron.left").font(.system(size:19,weight:.semibold))
                        .frame(width:46,height:46).nexusControlGlass(radius:23)
                }.buttonStyle(.plain).accessibilityLabel("返回")
                Spacer()
                Button {
                    if selectedGroupID != nil {
                        Task {await refresh()}
                    } else {
                        showSearch.toggle()
                        if !showSearch {query="";searchFocused=false}
                    }
                } label:{
                    Image(systemName:selectedGroupID != nil ? "arrow.clockwise" : showSearch ? "xmark":"magnifyingglass")
                        .font(.system(size:19,weight:.medium))
                        .frame(width:46,height:46).nexusControlGlass(radius:23)
                }.buttonStyle(.plain)
                    .accessibilityLabel(selectedGroupID != nil ? "刷新连接状态" : showSearch ? "关闭搜索":"搜索连接器")
            }
        }.padding(.horizontal,20).padding(.vertical,9)
    }
    private var searchBar:some View {
        HStack(spacing:10) {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索连接器",text:$query).focused($searchFocused)
                .textFieldStyle(.plain).onSubmit{searchFocused=false}
                .onAppear{searchFocused=true}
            if !query.isEmpty {
                Button {query=""} label:{Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)}
                    .buttonStyle(.plain).accessibilityLabel("清空搜索")
            }
        }.padding(13)
            .background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:18,style:.continuous))
            .padding(.horizontal,20)
    }
    @ViewBuilder private var storeContent:some View {
        if directory==nil && busy {
            ProgressView("正在读取服务器连接器…").frame(maxWidth:.infinity,minHeight:120)
        } else if directory==nil {
            VStack(spacing:14) {
                Image(systemName:"link").font(.system(size:34)).foregroundStyle(.secondary)
                Text("连接器目录暂不可用").font(.headline)
                Text("当前未核实服务器配置，不展示虚构连接器。").font(.subheadline).foregroundStyle(.secondary)
                Button("重新读取"){Task {await refresh()}}.buttonStyle(.bordered)
            }.frame(maxWidth:.infinity,minHeight:160)
        } else {
            let visible=groups.filter{$0.matches(query)}
            if visible.isEmpty {
                VStack(alignment:.leading,spacing:10) {
                    Text(query.isEmpty ? "暂无服务器连接器":"未找到匹配连接器").font(.headline)
                    Text(query.isEmpty ? "服务器尚未返回已有配置或批准范围；待一次性接线后在这里使用。":"试试其他名称或清空搜索。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }.padding(18).frame(maxWidth:.infinity,alignment:.leading)
                    .background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:20,style:.continuous))
            }
            ForEach(ConnectorStoreBucket.allCases,id:\.self) {bucket in
                let rows=visible.filter{$0.bucket==bucket}
                if !rows.isEmpty {
                    VStack(alignment:.leading,spacing:10) {
                        Text(bucket.title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.leading,4)
                        ForEach(rows) {group in card(group)}
                    }
                }
            }
            Text("已核实并启用的能力可由所有模型按需调用，无需逐次配置。写操作按已批准范围执行，需确认的操作会单独提示。")
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal,4)
            DisclosureGroup("高级诊断") {
                NavigationLink("授权及调用记录"){NexusSharedAuditView(model:model)}.font(.footnote)
            }.font(.footnote).foregroundStyle(.secondary)
        }
    }
    private func card(_ group:ConnectorStoreGroup)->some View {
        HStack(alignment:.center,spacing:13) {
            icon(group.symbol)
            VStack(alignment:.leading,spacing:5) {
                Text(group.title).font(.headline).foregroundStyle(Color.nexusTextPrimary).lineLimit(2)
                Text(group.purpose).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                HStack(spacing:4) {
                    if group.summaryVerified {Image(systemName:"checkmark.circle.fill")}
                    Text(group.summary)
                }.font(.caption).foregroundStyle(group.summaryVerified ? Color.green:Color.secondary)
            }.frame(maxWidth:.infinity,alignment:.leading)
            if group.bucket == .available {
                Button {openConnect(group)} label:{
                    Image(systemName:"plus").font(.system(size:18,weight:.semibold))
                        .frame(width:44,height:44)
                        .background(Color.nexusSeparator.opacity(0.14),in:RoundedRectangle(cornerRadius:13,style:.continuous))
                }.buttonStyle(.plain).foregroundStyle(Color.nexusTextPrimary)
                    .accessibilityLabel("连接 "+group.title).disabled(busy)
            } else {
                Button {
                    selectedGroupID=group.id;notice=nil;error=nil;searchFocused=false
                } label:{
                    Text(group.bucket == .installed ? "管理":"查看")
                        .font(.subheadline.weight(.medium)).frame(minWidth:44,minHeight:44)
                }.buttonStyle(.plain).foregroundStyle(Color.nexusTextPrimary)
                    .accessibilityLabel("查看或管理 "+group.title)
            }
        }.padding(14)
            .background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:20,style:.continuous))
            .contentShape(RoundedRectangle(cornerRadius:20,style:.continuous))
    }
    private func icon(_ name:String)->some View {
        Image(systemName:name).font(.system(size:25,weight:.medium))
            .foregroundStyle(Color.nexusTextPrimary)
            .frame(width:53,height:53)
            .background(Color.nexusSeparator.opacity(0.12),in:RoundedRectangle(cornerRadius:15,style:.continuous))
            .accessibilityHidden(true)
    }
    private func openConnect(_ group:ConnectorStoreGroup) {
        searchFocused=false
        // A service may contain several independently approved tools.
        // Never treat the service-level + as a blanket grant.
        if group.actionable.count==1,let item=group.actionable.first {
            beginConnect(group,item)
        } else {
            selectedGroupID=group.id;notice=nil;error=nil
        }
    }
    private func beginConnect(_ group:ConnectorStoreGroup,_ item:SharedConnectorItem) {
        let op:Operation=item.registered==false ? .registration(true):.connect
        confirm(.init(operation:op,groupID:group.id,item:item))
    }
    private func confirm(_ action:ConnectorAction) {
        guard !busy,!origin.isEmpty,directoryOrigin==origin else{return}
        pending=action;confirmation=true
    }
    @ViewBuilder private func detail(_ group:ConnectorStoreGroup)->some View {
        VStack(alignment:.leading,spacing:15) {
            HStack(alignment:.center,spacing:14) {
                icon(group.symbol)
                VStack(alignment:.leading,spacing:6) {
                    Text(group.title).font(.title3.bold())
                    Text(group.summary).font(.caption)
                        .foregroundStyle(group.summaryVerified ? Color.green:Color.secondary)
                }
            }
            Text(group.purpose).foregroundStyle(.secondary).font(.subheadline)
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:20,style:.continuous))
        if group.id=="github" {
            NavigationLink("待确认的 GitHub 写入与仓库设置"){NexusGitHubPendingView(model:model)}
                .font(.subheadline.weight(.semibold)).padding(15).frame(maxWidth:.infinity,alignment:.leading)
                .background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:18,style:.continuous))
            Text("仓库访问范围以既有服务器凭据及本机明确授权为上限；只读探针从不证明写入或管理员权限。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        if !group.items.isEmpty {
            Text("服务器已批准的范围").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(group.items){item in scopeRow(group,item)}
        }
        if group.handoffRequired {
            VStack(alignment:.leading,spacing:8) {
                Text("服务器接线").font(.headline)
                Text("待服务器统一核对现有配置或授权，日常聊天不需要逐项设置。此处不会请求账号密码或自动扩大第三方权限。")
                    .font(.subheadline).foregroundStyle(.secondary)
                if let _=handoffs.first(where:{$0.target==group.id && $0.status=="pending"}) {
                    Label("已提交服务器接线申请 · 等待核对",systemImage:"clock")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if handoffSupported {
                    Button("申请服务器一次性接线") {
                        confirm(.init(operation:.handoff,groupID:group.id,item:nil))
                    }.buttonStyle(.borderedProminent).disabled(busy)
                } else {
                    Text("当前服务器尚未提供接线申请入口，需由现有服务器管理员核对。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button("刷新连接状态"){Task {await refresh()}}.font(.footnote).disabled(busy)
            }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
                .background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:20,style:.continuous))
        }
        DisclosureGroup("授权详情与调用记录") {
            if group.id.hasPrefix("mcp:") {Text("服务器配置名称：\(group.reference)").font(.caption).textSelection(.enabled)}
            if let lastReceipt {
                Text("已保存授权版本 \(lastReceipt.authorization_revision)").font(.caption)
            }
            NavigationLink("查看授权及调用记录"){NexusSharedAuditView(model:model)}
        }.font(.footnote).foregroundStyle(.secondary)
    }
    private func scopeRow(_ group:ConnectorStoreGroup,_ item:SharedConnectorItem)->some View {
        VStack(alignment:.leading,spacing:10) {
            Text(item.label).font(.subheadline.weight(.semibold)).textSelection(.enabled)
            Label(statusText(item),systemImage:ConnectorStoreGroup.verified(item) ? "checkmark.circle.fill":"circle")
                .font(.caption).foregroundStyle(ConnectorStoreGroup.verified(item) ? Color.green:Color.secondary)
            DisclosureGroup("具体批准范围") { Text(item.preview).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled) }
                .font(.caption)
            if let checked=item.checked_at,checked>0 {
                Text("最近验证 "+Date(timeIntervalSince1970:Double(checked)).formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute())).font(.caption2).foregroundStyle(.secondary)
            }
            HStack(spacing:12) {
                if item.registered==false {
                    Button("重新注册"){confirm(.init(operation:.registration(true),groupID:group.id,item:item))}
                        .buttonStyle(.bordered)
                } else {
                    Button(item.revoked ? "启用并验证":"重新验证"){beginConnect(group,item)}
                        .buttonStyle(.borderedProminent)
                    if !item.revoked {
                        Button("停用共享"){confirm(.init(operation:.disable,groupID:group.id,item:item))}
                            .buttonStyle(.bordered)
                    }
                    Menu {
                        Button("移除天枢注册"){confirm(.init(operation:.registration(false),groupID:group.id,item:item))}
                    } label:{Image(systemName:"ellipsis.circle").frame(minWidth:44,minHeight:44)}
                }
            }.font(.footnote).disabled(busy)
        }.padding(15).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:18,style:.continuous))
    }
    private func statusText(_ item:SharedConnectorItem)->String {
        if item.registered==false {return "未注册"}
        if item.revoked {return "已停用共享"}
        switch item.status {
        case "verified_write":return ConnectorStoreGroup.verified(item) ? "最近真实写入已成功":"上次写入成功 · 当前待复验"
        case "verified_settings":return ConnectorStoreGroup.verified(item) ? "最近真实仓库设置已成功":"上次设置成功 · 当前待复验"
        case "verified_read":
            if item.level=="write" || item.level=="settings" {return "仅读取验证通过 · 写入/设置待实际确认"}
            return ConnectorStoreGroup.verified(item) ? "最近真实只读验证通过":"上次验证通过 · 当前待复验"
        case "needs_reauth":return "需重新授权"
        case "permission_denied":return "服务权限不足"
        case "tool_contract_changed":return "服务器工具范围已变化，需核对"
        case "rate_limited":return "服务限流"
        case "unavailable","failed":return "最近验证未通过"
        default:return "已启用 · 等待首次调用"
        }
    }
    private func actionLabel(_ action:ConnectorAction)->String {
        switch action.operation {
        case .connect:return "连接并验证此范围"
        case .verify:return "执行已批准的只读验证"
        case .disable:return "停用此范围"
        case .registration(let val):return val ? "重新注册":"移除注册"
        case .handoff:return "提交一次接线申请"
        }
    }
    private func actionMessage(_ action:ConnectorAction)->String {
        guard let item=action.item else {
            return "仅向天枢服务器登记一次现有连接器接线申请；不会安装外部软件、写入第三方数据、请求账号密码或自动授予权限。"
        }
        let scope=item.label+"\n"+item.preview
        switch action.operation {
        case .connect,.verify:
            return scope+"\n仅在已有批准范围内先执行一次真实读取验证，成功后才启用共享。读取可按需直接调用；写入及仓库设置需核对具体待确认操作，读取验证从不证明写入权限。"
        case .disable:return scope+"\n停用天枢普通模型共享，不会变更第三方账号授权。"
        case .registration:return scope+"\n只改变天枢注册状态；重新注册仍需单独启用。"
        case .handoff:return "仅登记服务器接线申请。"
        }
    }

    @MainActor private func refresh() async {
        guard !busy,!origin.isEmpty else{return}
        let start=origin,ticket=UUID(),client=model.client
        generation=ticket;busy=true;error=nil
        defer {if generation==ticket{busy=false}}
        do {
            let data=try await NexusQuickSessionWire.request(client,path:"api/nexus/shared-connectors",method:"GET",body:nil)
            let current=try JSONDecoder().decode(SharedConnectorDirectory.self,from:data)
            guard generation==ticket,origin==start,!Task.isCancelled else{return}
            directory=current;directoryOrigin=start
            if let selectedGroupID,!groups.contains(where:{$0.id==selectedGroupID}) {self.selectedGroupID=nil}
            // Optional route: an old backend may still provide the approved
            // catalogue but not the one-time handoff endpoint.
            let pendingDirectory:ConnectorHandoffDirectory?
            do {
                let pendingData=try await NexusQuickSessionWire.request(client,path:"api/nexus/shared-connectors/handoffs",method:"GET",body:nil)
                pendingDirectory=try JSONDecoder().decode(ConnectorHandoffDirectory.self,from:pendingData)
            } catch {pendingDirectory=nil}
            guard generation==ticket,origin==start,!Task.isCancelled else{return}
            handoffs=pendingDirectory?.items ?? [];handoffSupported=pendingDirectory != nil
        } catch {
            if generation==ticket,origin==start {
                self.error="无法核实服务器连接器状态。";directory=nil;directoryOrigin=""
                handoffs=[];handoffSupported=false
            }
        }
    }

    @MainActor private func perform(_ action:ConnectorAction) async {
        let start=origin
        guard !busy,!start.isEmpty,start==directoryOrigin else{return}
        let ticket=UUID(),client=model.client
        generation=ticket;busy=true;error=nil;notice=nil;lastReceipt=nil;pending=nil
        defer {if generation==ticket{busy=false}}

        func current()->Bool {generation==ticket && origin==start && !Task.isCancelled}
        func call(_ path:String,_ payload:[String:Any]) async throws -> SharedConnectorResult {
            let data=try await NexusQuickSessionWire.request(client,path:path,method:"POST",body:model.jsonBody(payload))
            return try JSONDecoder().decode(SharedConnectorResult.self,from:data)
        }
        func scoped(_ item:SharedConnectorItem,_ revision:Int)->[String:Any] {
            ["id":item.id,"confirmed":true,"expected_revision":revision]
        }
        func enable(_ item:SharedConnectorItem,_ value:Bool,_ revision:Int) async throws -> SharedConnectorResult.Authorization {
            var payload=scoped(item,revision);payload["enabled"]=value
            let result=try await call("api/nexus/shared-connectors/enable",payload)
            guard current(),result.ok,let receipt=result.authorization,
                  receipt.id==item.id,receipt.registered,receipt.revoked == !value,
                  receipt.authorization_revision==revision+1 else {throw URLError(.cannotParseResponse)}
            return receipt
        }
        do {
            if case .handoff=action.operation {
                guard handoffSupported,groups.contains(where:{$0.id==action.groupID && $0.handoffRequired}) else {throw URLError(.cannotParseResponse)}
                let data=try await NexusQuickSessionWire.request(client,path:"api/nexus/shared-connectors/handoffs",method:"POST",body:model.jsonBody(["target":action.groupID,"confirmed":true]))
                let result=try JSONDecoder().decode(ConnectorHandoffResult.self,from:data)
                guard current(),result.ok,result.handoff.target==action.groupID,result.handoff.status=="pending" else {throw URLError(.cannotParseResponse)}
                notice="已登记一次服务器接线申请，等待核对。"
                Haptics.success()
            } else if let item=action.item {
                // Every mutation retains the exact authorization revision.
                let revision=item.authorization_revision ?? 0
                switch action.operation {
                case .connect,.verify:
                    guard item.registered != false else {throw URLError(.cannotParseResponse)}
                    // The backend probes a disabled approved scope without
                    // granting model access. Only successful verification commits enable.
                    var payload=scoped(item,revision)
                    payload["activate"]=item.revoked
                    let result=try await call("api/nexus/shared-connectors/test",payload)
                    guard current() else{return}
                    if result.ok && result.status=="verified_read" {
                        if item.revoked {
                            guard let receipt=result.authorization,receipt.id==item.id,
                                  receipt.registered,!receipt.revoked,
                                  receipt.authorization_revision==revision+1 else{
                                throw URLError(.cannotParseResponse)
                            }
                            lastReceipt=receipt
                        }
                        notice="真实只读验证通过。";Haptics.success()
                    } else {
                        error=item.revoked ? "验证未通过，未启用共享。":"验证未通过，当前连接待核实。"
                    }
                case .disable:
                    let receipt=try await enable(item,false,revision)
                    guard current() else{return}
                    lastReceipt=receipt;notice="已停用此范围。";Haptics.success()
                case .registration(let value):
                    var payload=scoped(item,revision);payload["registered"]=value
                    let result=try await call("api/nexus/shared-connectors/registration",payload)
                    guard current(),result.ok,let receipt=result.authorization,
                          receipt.id==item.id,receipt.registered==value,receipt.revoked,
                          receipt.authorization_revision==revision+1 else {throw URLError(.cannotParseResponse)}
                    lastReceipt=receipt;notice=value ? "已注册，请单独连接并验证。":"已移除天枢注册。"
                    Haptics.success()
                case .handoff:break
                }
            }
        } catch {
            if current() {self.error="服务器未确认操作或授权已变化，请重新核对。"}
        }
        guard current() else{return}
        busy=false
        let message=error
        await refresh()
        guard origin==start else{return}
        if error==nil {error=message}
    }
}


// The owner reviews the exact immutable server-staged mutation. A model cannot
// reach the approval endpoint or provide the approval flag to a tool.
private struct NexusGitHubPendingAction:Decodable,Identifiable {
    let id:String
    let repository:String
    let level:String
    let arguments_json:String
    let digest:String
    let revision:Int
    let created:Int
}
private struct NexusGitHubPendingList:Decodable {let items:[NexusGitHubPendingAction]}
private struct NexusGitHubMutationResult:Decodable {let ok:Bool;let status:String}
private struct NexusGitHubPendingView:View {
    @ObservedObject var model:AppModel
    @State private var items:[NexusGitHubPendingAction]=[]
    @State private var picked:NexusGitHubPendingAction?
    @State private var confirm=false
    @State private var busy=false
    @State private var receipt:String?
    @State private var error:String?
    private var origin:String {SharedScope.fence(model,nonce:"github-pending")}
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                Text("只有你确认后，服务器才会执行以下 GitHub 写入或仓库设置。请逐项阅读完整参数。操作过期、授权变更或结果不确定均不会自动重试。")
                    .font(.footnote).foregroundStyle(.secondary)
                if let receipt {Text(receipt).font(.footnote)}
                if let error {Text(error).font(.footnote).foregroundStyle(.red)}
                if busy {ProgressView()}
                if items.isEmpty && !busy && error==nil {Text("没有待确认的操作").foregroundStyle(.secondary)}
                ForEach(items){row in
                    VStack(alignment:.leading,spacing:10) {
                        Text(row.repository).font(.headline)
                        Text(row.level=="settings" ? "仓库设置修改":"仓库写入操作").font(.subheadline)
                        Text(row.arguments_json).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                            .frame(maxWidth:.infinity,alignment:.leading)
                        Text("待执行编号："+row.id).font(.caption2).foregroundStyle(.secondary)
                        HStack {
                            Button("核对并执行"){picked=row;confirm=true}.buttonStyle(.borderedProminent)
                            Button("拒绝",role:.destructive){Task{await resolve(row,false)}}.buttonStyle(.bordered)
                        }.disabled(busy || origin.isEmpty)
                    }.padding(16).background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:16))
                }
            }.padding(20).frame(maxWidth:560).frame(maxWidth:.infinity)
        }
        .navigationTitle("GitHub 待确认操作")
        .toolbar {ToolbarItem(placement:.primaryAction){Button("刷新"){Task{await reload()}}.disabled(busy)}}
        .task(id:origin){items=[];picked=nil;confirm=false;receipt=nil;error=nil;busy=false;await reload()}
        .confirmationDialog("确认执行 GitHub 操作",isPresented:$confirm,titleVisibility:.visible){
            if let picked {Button("确认执行",role:.destructive){Task{await resolve(picked,true)}}}
            Button("取消",role:.cancel){picked=nil}
        } message:{
            if let picked {Text("确认修改 "+picked.repository+"。将严格执行刚刚完整展示的参数，不能自动撤销。")}
        }
    }
    @MainActor private func reload() async {
        guard !origin.isEmpty,!busy else{return}
        let fence=origin,client=model.client
        busy=true;error=nil
        defer {if origin==fence{busy=false}}
        do {
            let data=try await NexusQuickSessionWire.request(client,path:"api/nexus/github/pending",method:"GET",body:nil)
            guard fence==origin,!Task.isCancelled else{return}
            items=try JSONDecoder().decode(NexusGitHubPendingList.self,from:data).items
        } catch {
            if fence==origin {self.error="待确认操作不可读取；当前服务器可能尚未接线。"}
        }
    }
    @MainActor private func resolve(_ row:NexusGitHubPendingAction,_ approve:Bool) async {
        guard !busy,!origin.isEmpty,items.contains(where:{$0.id==row.id && $0.digest==row.digest}) else{return}
        let fence=origin,client=model.client
        busy=true;error=nil;receipt=nil
        defer {if origin==fence{busy=false;picked=nil}}
        do {
            let body=model.jsonBody(["id":row.id,"digest":row.digest,"revision":row.revision,"approve":approve,"confirmed":true])
            let data=try await NexusQuickSessionWire.request(client,path:"api/nexus/github/resolve",method:"POST",body:body)
            guard fence==origin,!Task.isCancelled else{return}
            let result=try JSONDecoder().decode(NexusGitHubMutationResult.self,from:data)
            if result.ok && result.status=="completed"{receipt="GitHub 已确认执行成功"}
            else if result.ok && result.status=="denied"{receipt="已拒绝，本次不会执行"}
            else{receipt="执行未成功或未能确认结果，请查看仓库实际状态。"}
            items.removeAll{$0.id==row.id}
        } catch {
            if fence==origin {self.error="未取得执行回执，请先刷新并核实仓库实际状态；不要重复执行。"}
        }
    }
}
