import SwiftUI
import CryptoKit

/// Quote input intentionally cannot represent text prompts, reference contents, keys, or URLs.
/// Same host can carry multiple accounts/models and routes; origin-only matching is not sufficient.
struct NexusImageQuoteDimensions: Codable, Equatable {
    let route_id:String, model:String, size:String, quality:String, mode:String
    let references:Int, mask:Bool, count:Int
    init?(managedRouteID:String,model:String,options:NexusImageOptions,references:Int,mask:Bool) {
        guard managedRouteID.utf8.count==64,managedRouteID.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}),!model.isEmpty,model.count<=120,(0...4).contains(references),!mask || references==1 else{return nil}
        route_id=managedRouteID;self.model=model;let q=options.normalized
        size=q.size;quality=q.quality;mode=references>0 ? "edit":"generate";self.references=references;self.mask=mask;count=q.count
    }
    init?(endpoint:String,profileID:String,model:String,options:NexusImageOptions,references:Int,mask:Bool) {
        guard let route=NexusImageRequest.endpoint(endpoint),!profileID.isEmpty,
              !model.isEmpty,model.count<=120,model==model.trimmingCharacters(in:.whitespacesAndNewlines),
              (0...4).contains(references),!mask || references==1 else{return nil}
        // The profile identifier is a local record name only; never read a Keychain value for quote lookup.
        let key=Data(("nexus-image-quote-v1\n"+profileID+"\n"+route.absoluteString).utf8)
        route_id=SHA256.hash(data:key).map{String(format:"%02x",$0)}.joined()
        self.model=model;let q=options.normalized
        self.size=q.size;self.quality=q.quality;self.mode=references>0 ? "edit":"generate"
        self.references=references;self.mask=mask;self.count=q.count
    }
}
struct NexusImageQuoteReceipt:Decodable {
    let status:String,request:NexusImageQuoteDimensions
    let basis:String?,source:String?,currency:String?,unit_micros:Int64?,total_micros:Int64?
    let quoted_at:Int64?,expires_at:Int64?,rate_valid_from:Int64?,rate_valid_until:Int64?
    func display(for target:NexusImageQuoteDimensions,at date:Date)->String? {
        let now=Int64(date.timeIntervalSince1970)
        guard status=="estimated",request==target,basis=="configured_unit_rate",
              let unit=unit_micros,(0...1_000_000_000_000).contains(unit),
              let total=total_micros,total==unit*Int64(target.count),let code=currency,
              code.utf8.count==3,code.utf8.allSatisfy({(65...90).contains($0)}),
              let source,!source.isEmpty,source.count<=80,let checked=quoted_at,let end=expires_at,
              let begin=rate_valid_from,let until=rate_valid_until,begin>=0,begin<=checked,checked<=now+60,until<=9_007_199_254_740_992,
              checked<end,end<=until,end-checked<=600,now<end else{return nil}
        let amount=NSDecimalNumber(decimal:Decimal(total)/Decimal(1_000_000)).stringValue
        let endTime=Date(timeIntervalSince1970:TimeInterval(end)).formatted(date:.omitted,time:.standard)
        return "服务器价目表估算：\(amount) \(code) / \(target.count) 张。来源：\(source)；报价至 \(endTime) 有效。非实际扣款。"
    }
}

struct NexusImageQuoteView:View {
    @ObservedObject var model:AppModel
    let dimensions:NexusImageQuoteDimensions?
    @State private var receipt:NexusImageQuoteReceipt?
    @State private var note:String?
    @State private var pending=false
    @State private var requestID=UUID()
    @State private var details=false
    private var ready:Bool {dimensions != nil && model.authenticated && !model.locked && model.cookie != nil && model.client.baseURL.scheme?.lowercased()=="https"}
    var body:some View {
        VStack(alignment:.leading,spacing:5){
            Button(pending ? "正在查询估价…" : "向自己的 Nexus 查询估价"){Task{await check()}}
                .disabled(!ready || pending)
            Text("只发送线路标识、模型、尺寸、质量与张数等计价选项。不发提示词、图片、服务地址或 API Key；不发起生成。")
                .font(.caption2).foregroundStyle(.secondary)
            if ready,let r=receipt,let d=dimensions {
                TimelineView(.explicit([Date(),Date(timeIntervalSince1970:Double(r.expires_at ?? 0)+0.1)])){tick in
                    Text(r.display(for:d,at:tick.date) ?? "该估价已失效或与当前选项不匹配，请重新查询。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }else if ready,let note {Text(note).font(.caption2).foregroundStyle(.secondary)}
            if !model.authenticated {Text("先登录 Nexus 才能查询服务器价目表。").font(.caption2)}
            if let d=dimensions {
                DisclosureGroup("一次性配置所用的计价标识",isExpanded:$details) {
                    Text(d.route_id).font(.caption2.monospaced()).textSelection(.enabled)
                }.font(.caption2)
            }
        }
        .onChange(of:dimensions){_ in reset()}
        .onChange(of:model.serverURL){_ in reset()}
        .onChange(of:model.authenticated){_ in reset()}
        .onChange(of:model.cookie){_ in reset()}
        .onChange(of:model.locked){_ in reset()}
    }
    private func reset(){requestID=UUID();pending=false;receipt=nil;note=nil}
    @MainActor private func check() async {
        guard ready,!pending,let dims=dimensions else{return}
        reset();pending=true;let token=requestID,origin=model.serverURL,cookie=model.cookie
        defer{if requestID==token{pending=false}}
        do {
            let body=try JSONEncoder().encode(dims)
            let r=try await model.client.decode(NexusImageQuoteReceipt.self,path:"api/images/quote",method:"POST",body:body)
            guard requestID==token,model.serverURL==origin,model.cookie==cookie,ready,dimensions==dims else{return}
            if r.status=="unavailable",r.request==dims {note="服务器没有这一组参数的有效单价，不能估价。";return}
            guard r.display(for:dims,at:Date()) != nil else {note="服务器返回的估价已过期或格式不符，没有采用。";return}
            receipt=r
        } catch {
            if requestID==token,model.serverURL==origin,model.cookie==cookie,ready,dimensions==dims {note="查询未成功，没有发起生成，也没有把费用记为零。"}
        }
    }
}
