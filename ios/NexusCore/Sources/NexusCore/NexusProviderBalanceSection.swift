import SwiftUI
import Foundation

private struct NexusOfficialBalance:Decodable {
    struct Account:Decodable,Identifiable {
        let currency:String, total_balance:String, granted_balance:String, topped_up_balance:String
        var id:String {currency}
    }
    let state:String, accounts:[Account], observed_at:Int?, is_available:Bool?
}

struct NexusProviderBalanceSection:View {
    @ObservedObject var model:AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var confirmed=false
    @State private var generation=UUID()
    @State private var reading=false
    @State private var response:NexusOfficialBalance?
    @State private var failed=false
    private func clear(){
        generation=UUID();reading=false;response=nil;failed=false;confirmed=false
    }
    var body:some View {
        Section("供应商账户余额") {
            Button(reading ? "正在向官方查询…" : "查询 DeepSeek 官方账户余额") {confirmed=true}
                .disabled(reading || !model.authenticated)
                .accessibilityIdentifier("wallet.deepseek.read")
            if let row=response, row.state=="observed", let timestamp=row.observed_at {
                ForEach(row.accounts) { balance in
                    VStack(alignment:.leading,spacing:4) {
                        Text("可用总额："+balance.total_balance+" "+balance.currency).font(.headline)
                        Text("赠送余额："+balance.granted_balance+" · 充值余额："+balance.topped_up_balance).font(.caption)
                    }
                }
                if let available=row.is_available {Text(available ? "供应商报告：当前余额可用于调用":"供应商报告：余额不足以调用").font(.caption)}
                Text("官方查询时间："+Date(timeIntervalSince1970:Double(timestamp)).formatted()).font(.caption2).foregroundStyle(.secondary)
            } else if let row=response {Text(explanation(row.state)).font(.caption).foregroundStyle(.secondary)}
            if failed {Text("未取到余额。未知，不是零。").font(.caption).foregroundStyle(.secondary)}
            Text("只在点选后用当前服务器已配置的 DeepSeek 官方密钥查询。不会发起模型请求，不查询第三方中转、不读取支付方式；离开页面或切到后台后清除显示。").font(.caption2).foregroundStyle(.secondary)
        }
        .confirmationDialog("向 DeepSeek 官方查询余额？",isPresented:$confirmed,titleVisibility:.visible) {
            Button("查询余额（不调用模型）"){Task{await read()}}
            Button("取消",role:.cancel){}
        }
        .onDisappear {clear()}
        .onChange(of:scenePhase){ next in if next != .active {clear()} }
        .onChange(of:model.authenticated){ signed in if !signed {clear()} }
    }
    private func explanation(_ value:String)->String {
        switch value {
        case "unsupported_destination": return "当前供应商不是 DeepSeek 官方地址，不会将密钥发送到其他地址。"
        case "unconfigured":return "未配置此供应商密钥，余额未知。"
        case "disabled":return "供应商已停用，未查询。"
        case "reauthorize":return "官方未接受当前密钥，请检查供应商配置。"
        case "forbidden":return "当前凭据无查询权限，余额未知。"
        case "rate_limited":return "官方暂时限流，稍后可手动重试。"
        case "invalid_response":return "官方响应缺少可核实的余额字段，不显示估算。"
        default:return "暂时无法核实账户余额。"
        }
    }
    @MainActor private func read() async {
        guard !reading,model.authenticated,scenePhase == .active else{return}
        let ticket=UUID(),server=model.serverURL
        generation=ticket;reading=true;failed=false;response=nil
        defer {if generation==ticket {reading=false}}
        do {
            let value=try await model.decode(NexusOfficialBalance.self,path:"api/providers/deepseek/balance",method:"POST",payload:["confirmed":true])
            guard generation==ticket,model.authenticated,model.serverURL==server else{return}
            response=value
        } catch {if generation==ticket {failed=true}}
    }
}
