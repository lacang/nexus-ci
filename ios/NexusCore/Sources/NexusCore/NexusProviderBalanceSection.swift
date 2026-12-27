import SwiftUI
import Foundation

private struct NexusOfficialBalance:Decodable {
    struct Account:Decodable,Identifiable {
        let currency:String, total_balance:String, granted_balance:String, topped_up_balance:String
        var id:String {currency}
    }
    let state:String, accounts:[Account], observed_at:Int?, is_available:Bool?
    let source:String?
}

struct NexusProviderBalanceSection:View {
    @ObservedObject var model:AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmed=false
    @State private var generation=UUID()
    @State private var reading=false
    @State private var response:NexusOfficialBalance?
    @State private var failed=false
    @State private var approvedOrigin:String?
    @State private var responseOrigin:String?
    private var origin:String {
        let auth=SharedScope.fence(model,nonce:"balance-view")
        guard !auth.isEmpty else{return ""}
        let p=model.provider("deepseek")
        return [auth,p?.base_url ?? "",p?.key_source ?? "",p?.key_hint ?? "",String(p?.isConfigured ?? false),String(p?.isEnabled ?? false)].joined(separator:"\u{001f}")
    }
    private func clear(){
        generation=UUID();reading=false;response=nil;failed=false;confirmed=false;approvedOrigin=nil;responseOrigin=nil
    }
    var body:some View {
        Section("供应商账户余额") {
            Button(reading ? "正在向官方查询…" : "查询 DeepSeek 官方账户余额") {approvedOrigin=origin;confirmed=true}
                .disabled(reading || origin.isEmpty)
                .accessibilityIdentifier("wallet.deepseek.read")
            if responseOrigin==origin,!origin.isEmpty,let row=response, row.state=="observed", let timestamp=row.observed_at {
                ForEach(row.accounts) { balance in
                    VStack(alignment:.leading,spacing:4) {
                        Text("可用总额："+balance.total_balance+" "+balance.currency).font(.headline)
                        Text("赠送余额："+balance.granted_balance+" · 充值余额："+balance.topped_up_balance).font(.caption)
                    }
                }
                if let available=row.is_available {Text(available ? "供应商报告：当前余额可用于调用":"供应商报告：余额不足以调用").font(.caption)}
                Text("来源："+(row.source ?? "DeepSeek 官方账户余额接口")+" · "+Date(timeIntervalSince1970:Double(timestamp)).formatted()).font(.caption2).foregroundStyle(.secondary)
                Text("这是账户余额，不是模型调用次数或 Codex 额度。").font(.caption2).foregroundStyle(.secondary)
            } else if responseOrigin==origin,!origin.isEmpty,let row=response {Text(explanation(row.state)).font(.caption).foregroundStyle(.secondary)}
            if failed {Text("未取到余额。未知，不是零。").font(.caption).foregroundStyle(.secondary)}
            Text("其他供应商和剩余调用额度未接入可核实的官方接口，均为未知，不显示成 0。").font(.caption2).foregroundStyle(.secondary)
            Text("只在点选后用当前服务器已配置的 DeepSeek 官方密钥查询。不会发起模型请求，不查询第三方中转、不读取支付方式；离开页面或切到后台后清除显示。").font(.caption2).foregroundStyle(.secondary)
        }
        .confirmationDialog("向 DeepSeek 官方查询余额？",isPresented:$confirmed,titleVisibility:.visible) {
            Button("查询余额（不调用模型）"){Task{await read()}}
            Button("取消",role:.cancel){}
        }
        .onDisappear {clear()}
        .onChange(of:scenePhase){ next in if next != .active {clear()} }
        .onChange(of:origin){ _ in clear() }
    }
    private func explanation(_ value:String)->String {
        switch value {
        case "unsupported_destination": return "当前供应商不是 DeepSeek 官方地址，不会将密钥发送到其他地址。"
        case "unconfigured":return "未配置此供应商密钥，余额未知。"
        case "disabled":return "供应商已停用，未查询。"
        case "configuration_changed":return "查询过程中账户或供应商配置已改变，旧数据未返回。请重新确认查询。"
        case "reauthorize":return "官方未接受当前密钥，请检查供应商配置。"
        case "forbidden":return "当前凭据无查询权限，余额未知。"
        case "rate_limited":return "官方暂时限流，稍后可手动重试。"
        case "invalid_response":return "官方响应缺少可核实的余额字段，不显示估算。"
        default:return "暂时无法核实账户余额。"
        }
    }
    @MainActor private func read() async {
        guard !reading,model.authenticated,!model.locked,scenePhase == .active,
              let approved=approvedOrigin,!origin.isEmpty,approved==origin else{return}
        let ticket=UUID(),client=model.client
        generation=ticket;reading=true;failed=false;response=nil
        defer {if generation==ticket {reading=false}}
        do {
            let bytes=try await NexusQuickSessionWire.request(client,path:"api/providers/deepseek/balance",method:"POST",body:model.jsonBody(["confirmed":true]))
            let value=try JSONDecoder().decode(NexusOfficialBalance.self,from:bytes)
            guard generation==ticket,approved==origin,!origin.isEmpty else{return}
            responseOrigin=approved;response=value
        } catch {if generation==ticket {failed=true}}
    }
}
