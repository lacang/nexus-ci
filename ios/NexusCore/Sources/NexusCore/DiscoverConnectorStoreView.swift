import Foundation
import SwiftUI

/// The registry is a discovery storefront, not a permission or installation result.
private struct ConnectorMarketPage:Decodable {
    let source:String
    let registry_status:String
    let observed_at:Int?
    let items:[ConnectorMarketEntry]
    let next_cursor:String?
    let featured:[ConnectorMarketEntry]
}
private struct ConnectorMarketEntry:Decodable,Identifiable {
    struct VerifiedTool:Decodable,Hashable {
        let name:String
        let access:String
    }
    let name:String
    let version:String
    let title:String
    let description:String
    let registry_url:String
    let status:String
    let target:String?
    let metadata_state:String
    let can_request:Bool
    let verified_read:Int
    let verified_write:Int
    var verified_settings:Int?=nil
    let approved_tools:Int
    let verified_tools:[VerifiedTool]
    var id:String {name}
    var statusText:String {
        switch status {
        case "verified":return "已连接 · 以下仅列真实验证的能力"
        case "needs_setup":return "已有适配器 · 待服务器接线"
        case "needs_authorization":return "已有批准范围 · 待授权或验证"
        case "pending":return "已提交接线申请 · 待核对"
        case "inventory_unavailable":return "服务器连接状态未核实"
        default:return "目录已发布 · 未连接（需适配）"
        }
    }
    var verified:Bool {verified_read>0 || verified_write>0 || (verified_settings ?? 0)>0}
}
private struct ConnectorMarketRequestResult:Decodable {
    let ok:Bool
    let status:String
}

struct DiscoverConnectorStoreView:View {
    @ObservedObject var model:AppModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searchFocused:Bool
    @State private var search=""
    @State private var requestedSearch=""
    @State private var entries:[ConnectorMarketEntry]=[]
    @State private var featured:[ConnectorMarketEntry]=[]
    @State private var cursor:String?
    @State private var registryStatus:String?
    @State private var observedAt:Int?
    @State private var busy=false
    @State private var failure:String?
    @State private var notice:String?
    @State private var pending:ConnectorMarketEntry?
    @State private var confirmation=false
    @State private var generation=UUID()
    @State private var pageOrigin=""
    private var origin:String {SharedScope.fence(model,nonce:"connector-market")}
    private var ready:Bool {!origin.isEmpty && pageOrigin==origin}
    private var suggestions:[String] {["GitHub","Notion","Linear","Slack","Drive","Calendar","Memory","搜索","日历","文件"]}

    var body:some View {
        VStack(spacing:0) {
            header
            searchField
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    introduction
                    if ready {
                        if let failure {Label(failure,systemImage:"exclamationmark.circle")
                            .font(.footnote).foregroundStyle(.red)}
                        if let notice {Label(notice,systemImage:"clock").font(.footnote).foregroundStyle(.secondary)}
                        if !featured.isEmpty && requestedSearch.isEmpty {
                            sectionTitle("精选入口")
                            ForEach(featured){entry in card(entry)}
                        }
                        sectionTitle(requestedSearch.isEmpty ? "发现连接器":"搜索结果")
                        if entries.isEmpty && busy {
                            ProgressView("正在读取真实目录…").frame(maxWidth:.infinity,minHeight:110)
                        } else if entries.isEmpty {
                            emptyNotice
                        }
                        ForEach(entries){entry in card(entry)}
                        if let cursor {
                            Button("加载更多连接器"){
                                Task {await load(reset:false,pageCursor:cursor)}
                            }.buttonStyle(.bordered).frame(maxWidth:.infinity).disabled(busy)
                        }
                    }
                }.padding(.horizontal,20).padding(.vertical,14)
                    .frame(maxWidth:560).frame(maxWidth:.infinity)
            }.scrollDismissesKeyboard(.interactively)
                .refreshable{await load(reset:true)}
        }.background(Color.nexusBackground.ignoresSafeArea())
            #if os(iOS)
            .toolbar(.hidden,for:.navigationBar)
            .navigationBarBackButtonHidden(true)
            #endif
            .task(id:origin){
                clear()
                if !origin.isEmpty {await load(reset:true)}
            }
            .confirmationDialog("确认申请服务器核对接线",isPresented:$confirmation,titleVisibility:.visible) {
                if let pending {
                    Button("提交接线申请"){Task {await request(pending)}}
                }
                Button("取消",role:.cancel){pending=nil}
            } message:{
                if let pending {
                    Text("为 \(pending.title) · \(pending.version) 登记一次本地服务器接线申请。不会自动安装程序、写入第三方数据或扩大权限。")
                }
            }
    }
    private var header:some View {
        ZStack {
            Text("连接器商店").font(.headline)
            HStack {
                Button {dismiss()} label: {
                    Image(systemName:"chevron.left").font(.system(size:19,weight:.semibold))
                        .frame(width:46,height:46).nexusControlGlass(radius:23)
                }.buttonStyle(.plain).accessibilityLabel("返回连接器管理")
                Spacer()
                Button {Task {await load(reset:true)}} label: {
                    Image(systemName:"arrow.clockwise").font(.system(size:19,weight:.medium))
                        .frame(width:46,height:46).nexusControlGlass(radius:23)
                }.buttonStyle(.plain).accessibilityLabel("刷新商店").disabled(busy)
            }
        }.padding(.horizontal,20).padding(.vertical,9)
    }
    private var searchField:some View {
        HStack(spacing:10) {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索公开连接器名称",text:$search).focused($searchFocused)
                .textFieldStyle(.plain).onSubmit{searchFocused=false;Task{await load(reset:true)}}
                .accessibilityIdentifier("connector.market.search").disabled(busy)
            if !search.isEmpty {
                Button {search="";searchFocused=false;Task{await load(reset:true)}} label:{
                    Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(.plain).accessibilityLabel("清空搜索").disabled(busy)
            }
            Button("搜索"){searchFocused=false;Task{await load(reset:true)}}.disabled(busy)
        }.padding(13).background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:18,style:.continuous))
            .padding(.horizontal,20)
    }
    private var introduction:some View {
        VStack(alignment:.leading,spacing:9) {
            Text("公开连接器目录").font(.title3.bold())
            Text("来自官方 MCP Registry。发布记录不表示已安装或安全认证；只有服务器真实核实的授权范围才能被普通模型调用。")
                .font(.subheadline).foregroundStyle(.secondary)
            Text("仅发送公开连接器名称用于搜索，请勿输入账户或私有资料。").font(.caption).foregroundStyle(.secondary)
            if ready,let registryStatus {
                Text(registryStatus=="stale" ? "当前目录连接失败 · 显示缓存" :
                        registryStatus=="unavailable" ? "当前目录不可用" :
                        registryStatus=="cached" ? "目录缓存（有效期一小时）":"已读取官方目录")
                    .font(.caption).foregroundStyle(.secondary)
                if let observedAt {
                    Text("目录时间 "+Date(timeIntervalSince1970:Double(observedAt)).formatted(date:.abbreviated,time:.shortened))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:8) {
                    ForEach(suggestions,id:\.self){term in
                        Button(term){search=term;searchFocused=false;Task{await load(reset:true)}}
                            .font(.caption).buttonStyle(.bordered).disabled(busy)
                    }
                }
            }
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:20,style:.continuous))
    }
    private func sectionTitle(_ text:String)->some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.leading,4)
    }
    private var emptyNotice:some View {
        VStack(alignment:.leading,spacing:8) {
            Text(registryStatus=="unavailable" ? "无法读取官方目录":"没有匹配结果").font(.headline)
            Text(registryStatus=="unavailable" ? "服务器现有连接器不受影响，稍后重新读取。" :
                    "尝试英文服务名称、换个关键词，或加载下一页目录。").font(.footnote).foregroundStyle(.secondary)
        }.padding(15).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:20,style:.continuous))
    }
    private func card(_ entry:ConnectorMarketEntry)->some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(alignment:.top,spacing:12) {
                Image(systemName:"link.circle.fill").font(.system(size:34)).foregroundStyle(.secondary)
                    .frame(width:46,height:46).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:4) {
                    Text(entry.title).font(.headline).foregroundStyle(Color.nexusTextPrimary).lineLimit(2)
                    Text(entry.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text("版本 \(entry.version)").font(.caption2).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,alignment:.leading)
                if entry.can_request {
                    Button{
                        guard ready,!busy else{return}
                        pending=entry;confirmation=true
                    }label:{
                        Image(systemName:"plus").font(.system(size:18,weight:.semibold))
                            .frame(width:44,height:44)
                            .background(Color.nexusSeparator.opacity(0.14),in:RoundedRectangle(cornerRadius:13,style:.continuous))
                    }.buttonStyle(.plain).accessibilityLabel("申请接线 "+entry.title).disabled(busy)
                }
            }
            if !entry.description.isEmpty {Text(entry.description).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)}
            Text(entry.statusText).font(.caption).foregroundStyle(entry.verified ? Color.green:Color.secondary)
            if entry.metadata_state=="stale" {Text("此发布记录来自过期缓存，不能申请接线。").font(.caption2).foregroundStyle(.secondary)}
            if entry.target != nil {
                Text("已批准 \(entry.approved_tools) 项 · 实测只读 \(entry.verified_read) · 实测写入 \(entry.verified_write) · 实测设置 \(entry.verified_settings ?? 0)")
                    .font(.caption).foregroundStyle(.secondary)
                if !entry.verified_tools.isEmpty {
                    DisclosureGroup("真实验证的具体工具") {
                        ForEach(entry.verified_tools,id:\.self){tool in
                            Text((tool.access=="settings" ? "设置 · " : tool.access=="write" ? "写入 · ":"只读 · ")+tool.name)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.font(.caption)
                }
                if !entry.can_request && entry.status != "pending" {
                    Text("返回连接器管理以核对详细权限或启用现有范围。")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            if let url=URL(string:entry.registry_url),url.scheme=="https",url.host=="registry.modelcontextprotocol.io" {
                Link("查看目录原始发布记录",destination:url).font(.caption)
            }
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color.nexusSurface,in:RoundedRectangle(cornerRadius:20,style:.continuous))
    }
    private func clear() {
        generation=UUID();pageOrigin="";entries=[];featured=[];cursor=nil;registryStatus=nil;observedAt=nil
        busy=false;pending=nil;confirmation=false;failure=nil;notice=nil;search="";requestedSearch=""
    }
    private func path(q:String,cursor:String?)->String {
        var parts=URLComponents()
        var values=[URLQueryItem(name:"q",value:q)]
        if let cursor {values.append(URLQueryItem(name:"cursor",value:cursor))}
        parts.queryItems=values
        // Form-urlencoded parsers treat '+' as a space; preserve the opaque cursor.
        return "api/nexus/connector-market?"+(parts.percentEncodedQuery ?? "").replacingOccurrences(of:"+",with:"%2B")
    }
    @MainActor private func load(reset:Bool,pageCursor:String?=nil) async {
        let start=origin
        guard !start.isEmpty,!busy else{return}
        let ticket=UUID(),client=model.client
        generation=ticket;busy=true;failure=nil;notice=nil;pageOrigin=start
        if reset {requestedSearch=search.trimmingCharacters(in:.whitespacesAndNewlines);entries=[];featured=[];cursor=nil;registryStatus=nil;observedAt=nil}
        defer {if generation==ticket{busy=false}}
        do {
            let data=try await NexusQuickSessionWire.request(client,path:path(q:requestedSearch,cursor:pageCursor),method:"GET",body:nil)
            let result=try JSONDecoder().decode(ConnectorMarketPage.self,from:data)
            guard generation==ticket,origin==start,!Task.isCancelled else{return}
            registryStatus=result.registry_status;observedAt=result.observed_at
            if reset {featured=result.featured}
            var known=Set(entries.map(\.id)+featured.map(\.id))
            entries += result.items.filter{known.insert($0.id).inserted}
            cursor=result.next_cursor
            if cursor==pageCursor {cursor=nil}
        } catch {
            guard generation==ticket,origin==start else{return}
            failure="无法读取连接器目录。搜索公开服务名，或稍后重试。"
            registryStatus="unavailable"
        }
    }
    @MainActor private func request(_ entry:ConnectorMarketEntry) async {
        let start=origin
        guard ready,!busy,entry.can_request else{return}
        let ticket=UUID(),client=model.client
        generation=ticket;busy=true;pending=nil;failure=nil;notice=nil
        defer {if generation==ticket {busy=false}}
        do {
            let body=model.jsonBody(["name":entry.name,"version":entry.version,"confirmed":true])
            let data=try await NexusQuickSessionWire.request(client,path:"api/nexus/connector-market/request",method:"POST",body:body)
            let result=try JSONDecoder().decode(ConnectorMarketRequestResult.self,from:data)
            guard generation==ticket,origin==start,!Task.isCancelled else{return}
            guard result.ok,result.status=="pending" else{throw URLError(.cannotParseResponse)}
            Haptics.success()
            busy=false
            await load(reset:true)
            if origin==start {notice="已登记服务器接线申请，等待核对。"}
        } catch {
            guard generation==ticket,origin==start else{return}
            busy=false;failure="接线申请未保存：请刷新目录并检查适配器授权状态。"
        }
    }
}
