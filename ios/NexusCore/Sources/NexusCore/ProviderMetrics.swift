import SwiftUI
import Foundation

struct ProviderModelDetail: Decodable {
    let source: String?
    let observed_at: Int?
    let context_length: Int?
    let max_output_tokens: Int?
    let input_modalities: [String]?
    let output_modalities: [String]?
    let supports_tools: Bool?
    let supports_files: Bool?
    let supports_vision: Bool?
    let reasoning_source: String?
    let id_kind:String?
    let pinned_in_catalog:Bool?
    let listed_last_sync:Bool?
    let reasoning_efforts: [String]?
    let pricing: [String:String]?
    var priceText: String {
        guard let pricing,let currency=pricing["currency"],let unit=pricing["unit"] else { return "价格未知" }
        let input=pricing["input"] ?? pricing["prompt"] ?? "未知"
        let output=pricing["output"] ?? pricing["completion"] ?? "未知"
        return "输入 \(input) / 输出 \(output) \(currency)/\(unit)"
    }
    var capabilityText: String {
        let tools=supports_tools.map{$0 ? "支持":"不支持"} ?? "未知"
        let files=supports_files.map{$0 ? "支持":"不支持"} ?? "未知"
        let vision=supports_vision.map{$0 ? "支持":"不支持"} ?? (input_modalities?.contains("image")==true ? "支持":"未知")
        return "工具 \(tools) · 文件 \(files) · 图片 \(vision)"
    }
}
struct ModelMetadataLine: View {
    let detail: ProviderModelDetail?
    var body: some View {
        let context = detail?.context_length
        let label = context.map { String($0) } ?? "未知"
        return VStack(alignment:.leading,spacing:2) {
            Text("上下文 "+label+" · "+(detail?.priceText ?? "价格未知"))
                .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            if detail?.id_kind=="ark_endpoint_id" {Text("火山方舟推理接入点 ID · 不是模型版本证明").font(.caption2).foregroundStyle(.secondary)}
            if detail?.listed_last_sync==false {
                Text("最近上游目录未列出；可能是私有入口或已失效，不自动换模型。").font(.caption2).foregroundStyle(.secondary)
            }
            Text(detail?.capabilityText ?? "图片／工具／文件能力未知")
                .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
        }
    }
}
struct ProviderUsageRow: Decodable, Identifiable {
    let provider: String
    let model: String
    let calls: Int
    let upstream_attempts: Int?
    let attempts_recorded_count: Int?
    let completed: Int
    let cancelled: Int
    let failed: Int
    let disconnected: Int
    let average_ms: Double?
    let first_text_ms: Double?
    let reported_count: Int
    let estimated_count: Int
    let reported_total: Int?
    let estimated_total: Int?
    struct Cost:Decodable {let currency:String;let amount:String;let count:Int;let max_request:String}
    let quoted_costs:[Cost]?
    let cost_unknown_count:Int?
    var id: String { provider+"/"+model }
}
struct ProviderUsageStats: Decodable {
    let window_hours: Int
    let period:String?
    let timezone:String?
    let start_ms:Int64?
    let end_ms:Int64?
    let items:[ProviderUsageRow]
    let source:String
    let telemetry_errors:Int
}
struct ProviderMetricsView: View {
    @ObservedObject var model:AppModel
    @State private var hours=24
    @State private var calendarMode=false
    @State private var receiptOrigin=""
    @State private var requestID=UUID()
    private var origin:String {SharedScope.fence(model,nonce:"usage-metrics")}
    private var calendarPeriod:String {hours==24 ? "day" : hours==168 ? "week" : "month"}
    private var refreshKey:String {origin+"/"+String(hours)+"/"+(calendarMode ? TimeZone.current.identifier : "rolling")}
    @State private var stats:ProviderUsageStats?
    @State private var loading=false
    @State private var error:String?
    @AppStorage("nexus.quotedBudgetCurrency") private var budgetCurrency = "CNY"
    @AppStorage("nexus.quotedBudgetWindow") private var budgetWindow = ""
    @AppStorage("nexus.quotedBudgetSingle") private var budgetSingle = ""
    var body:some View {
        List {
            Section("数据范围") {
                Picker("时间口径",selection:$calendarMode) {
                    Text("滚动窗口").tag(false)
                    Text("自然日历").tag(true)
                }.pickerStyle(.segmented)
                Picker("统计窗口",selection:$hours) {
                    Text(calendarMode ? "今天":"近24小时").tag(24)
                    Text(calendarMode ? "本周":"近7天").tag(168)
                    Text(calendarMode ? "本月":"近30天").tag(720)
                }.pickerStyle(.segmented)
                Text("只统计天枢此服务实际尝试的普通模型请求轮次和实际尝试的上游请求数；工具循环可能产生多次上游请求。缺失用量显示未知，估算与上游回执独立，非供应商账单。").font(.caption).foregroundStyle(.secondary)
                Text("用量和报价记录不等于账户余额或实际账单。未接入的供应商和节省包余额不作估算。").font(.caption).foregroundStyle(.secondary)
                TextField("预算币种 ISO（如 CNY）",text:$budgetCurrency)
                TextField("当前时间窗口费用提醒",text:$budgetWindow)
                TextField("单次费用提醒（非硬限额）",text:$budgetSingle)
                if calendarMode {Text("按本机时区 "+TimeZone.current.identifier+" 统计，本周从周一开始，以调用记录写入时间归属。").font(.caption).foregroundStyle(.secondary)}
                if receiptOrigin==refreshKey,let stats {
                    budgetNotice(stats)
                    if let start=stats.start_ms,let end=stats.end_ms {
                        Text(Date(timeIntervalSince1970:Double(start)/1000).formatted()+" 至 "+Date(timeIntervalSince1970:Double(end)/1000).formatted()).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if loading { ProgressView("读取真实调用记录") }
                if let error { Text(error).foregroundStyle(.red) }
            }
            NexusProviderBalanceSection(model:model).id(model.serverURL)
            if receiptOrigin==refreshKey,let stats {
                if stats.telemetry_errors>0 {
                    Section { Text("本次进程有 \(stats.telemetry_errors) 次记录写入失败，统计可能不完整。").foregroundStyle(.orange).font(.caption) }
                }
                if stats.items.isEmpty {
                    Section { Text("此窗口尚无本服务实测调用记录；不代表整个供应商账户用量为零。").foregroundStyle(.secondary) }
                }
                ForEach(stats.items) { row in metricRow(row) }
            }
        }.navigationTitle("实际调用记录")
        .task(id:refreshKey) { await refresh() }
        .refreshable { await refresh() }
    }
    private func value(_ raw:Int?) -> String { raw.map { String($0) } ?? "未知" }
    private func millis(_ raw:Double?) -> String { raw.map { "\(Int($0.rounded())) ms" } ?? "未知" }
    @ViewBuilder private func budgetNotice(_ value:ProviderUsageStats)->some View {
        let costs=value.items.flatMap{$0.quoted_costs ?? []}.filter{$0.currency==budgetCurrency.uppercased()}
        let partial=value.items.contains{($0.cost_unknown_count ?? $0.calls)>0}
        let total=costs.compactMap{Decimal(string:$0.amount)}.reduce(Decimal.zero,+)
        let maxRequest=costs.compactMap{Decimal(string:$0.max_request)}.max() ?? .zero
        if costs.isEmpty {Text("当前币种没有可核实的报价计算结果。").font(.caption).foregroundStyle(.secondary)}
        else {
            Text("已知报价小计 "+NSDecimalNumber(decimal:total).stringValue+" "+budgetCurrency.uppercased()+(partial ? "（仍有未知费用）":"")).font(.caption)
            if let cap=Decimal(string:budgetWindow),cap>0,total>=cap {Text("已知报价小计达到窗口提醒阈值。").font(.caption).foregroundStyle(.orange)}
            if let cap=Decimal(string:budgetSingle),cap>0,maxRequest>=cap {Text("有单次已知报价达到提醒阈值。").font(.caption).foregroundStyle(.orange)}
        }
    }
    private func metricRow(_ row:ProviderUsageRow) -> some View {
        Section(model.providerName(row.provider)+" · "+row.model) {
            KeyValueRow("请求轮次",String(row.calls),missingIfEmpty:false)
            ForEach(row.quoted_costs ?? [],id:\.currency) { value in
                KeyValueRow("报价计算（"+value.currency+" · "+String(value.count)+"次）",value.amount,missingIfEmpty:false)
            }
            KeyValueRow("费用未知轮次",String(row.cost_unknown_count ?? row.calls),missingIfEmpty:false)
            KeyValueRow("上游请求尝试",value(row.upstream_attempts),missingIfEmpty:false)
            if (row.attempts_recorded_count ?? 0)<row.calls { Text("部分旧轮次没有上游尝试次数记录。").font(.caption).foregroundStyle(.secondary) }
            KeyValueRow("完成 / 取消", "\(row.completed) / \(row.cancelled)",missingIfEmpty:false)
            KeyValueRow("失败 / 断开","\(row.failed) / \(row.disconnected)",missingIfEmpty:false)
            KeyValueRow("平均耗时",millis(row.average_ms),missingIfEmpty:false)
            KeyValueRow("首个可见文本",millis(row.first_text_ms),missingIfEmpty:false)
            KeyValueRow("上游完整 Token 回执","\(value(row.reported_total)) · \(row.reported_count) 轮",missingIfEmpty:false)
            KeyValueRow("本地估算 Token","\(value(row.estimated_total)) · \(row.estimated_count) 轮",missingIfEmpty:false)
            let unknown=max(0,row.calls-row.reported_count-row.estimated_count)
            if unknown>0 { Text("\(unknown) 轮用量未知，不计作零。").font(.caption).foregroundStyle(.secondary) }
        }
    }
    @MainActor private func refresh() async {
        let token=UUID(),key=refreshKey,calendar=calendarMode,period=calendarMode ? calendarPeriod : "rolling",zone=TimeZone.current.identifier
        requestID=token;stats=nil;receiptOrigin="";error=nil
        guard !origin.isEmpty else {loading=false;return}
        loading=true
        defer {if token==requestID {loading=false}}
        var path=URLComponents();path.path="api/providers/usage"
        path.queryItems=[URLQueryItem(name:"hours",value:String(hours)),URLQueryItem(name:"period",value:period),URLQueryItem(name:"tz",value:zone)]
        do {
            guard let route=path.string?.replacingOccurrences(of:"+",with:"%2B") else{throw URLError(.badURL)}
            let result=try await model.client.decode(ProviderUsageStats.self,path:route)
            guard key==refreshKey,token==requestID,!Task.isCancelled else{return}
            if calendar && (result.period != period || result.timezone != zone || result.start_ms==nil || result.end_ms==nil) {
                error="此服务未返回相符的自然日历区间，未将旧滚动统计冒充本期结果。";return
            }
            stats=result;receiptOrigin=key
        } catch {
            if token==requestID,key==refreshKey,!Task.isCancelled {self.error="无法读取调用统计；不推断为零。"}
        }
    }
}
