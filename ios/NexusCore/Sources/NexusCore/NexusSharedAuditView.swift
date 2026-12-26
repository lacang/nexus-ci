import SwiftUI
import Foundation
struct NexusSharedAuditView:View {
    @ObservedObject var model:AppModel
    @State private var record:History?
    @State private var error:String?
    struct History:Decodable {let items:[Entry];let scope:String}
    struct Snapshot:Decodable {let id:String?;let kind:String?;let source:String?;let permission:String?}
    struct Entry:Decodable {
        let time:Int
        let provider:String?
        let model:String?
        let event:String?
        let outcome:String?
        let destination:String?
        let ids:[String]
        let snapshot:[Snapshot]
    }
    var body:some View {
        List{
            Section{Text(record?.scope ?? "授权审计尚未读取").font(.caption).foregroundStyle(.secondary)
                if let error{Text(error).foregroundStyle(.red)}
                Button("重新读取"){Task{await refresh()}}
            }
            if let record{
                ForEach(Array(record.items.enumerated()),id:\.offset){_,item in auditRow(item)}
            }
        }.navigationTitle("共享权限审计").task{await refresh()}.refreshable{await refresh()}
    }
    private func auditRow(_ item:Entry)->some View {
        VStack(alignment:.leading,spacing:5){
            Text((item.event ?? "未知")+" · "+(item.outcome ?? "未知")).font(.headline)
            Text(Date(timeIntervalSince1970:Double(item.time)),style:.date).font(.caption)
            Text(Date(timeIntervalSince1970:Double(item.time)),style:.time).font(.caption)
            Text((item.provider ?? "未知")+" · "+(item.model ?? "未知")).font(.caption)
            if let dest=item.destination{Text("接收主机："+dest).font(.caption)}
            if !item.snapshot.isEmpty{
                ForEach(Array(item.snapshot.enumerated()),id:\.offset){_,part in
                    Text((part.kind ?? "未知")+" · "+(part.source ?? "未知")+" · "+(part.permission ?? "未知")).font(.caption2)
                }
            }else{Text("能力标识数："+String(item.ids.count)).font(.caption2).foregroundStyle(.secondary)}
        }
    }
    @MainActor private func refresh() async{
        do{record=try await model.client.decode(History.self,path:"api/nexus/shared-audit");error=nil}
        catch{record=nil;self.error="审计读取失败："+error.localizedDescription}
    }
}
