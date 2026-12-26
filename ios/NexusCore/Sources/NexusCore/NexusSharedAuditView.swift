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
                ForEach(record.items.indices,id:\.self){index in auditRow(record.items[index])}
            }
        }.navigationTitle("共享权限审计").task{await refresh()}.refreshable{await refresh()}
    }
    private func auditRow(_ item:Entry)->some View {
        AuditReceiptRow(item:item)
    }
    @MainActor private func refresh() async{
        do{record=try await model.client.decode(History.self,path:"api/nexus/shared-audit");error=nil}
        catch{record=nil;self.error="审计读取失败："+error.localizedDescription}
    }
}

private struct AuditReceiptRow:View {
    let item:NexusSharedAuditView.Entry
    var body:some View {
        VStack(alignment:.leading,spacing:5) {
            Text(eventLabel).font(.headline)
            Text(date,style:.date).font(.caption)
            Text(date,style:.time).font(.caption)
            Text(modelLabel).font(.caption)
            destinationLabel
            snapshots
        }
    }
    private var eventLabel:String {
        let event=item.event ?? "未知"
        let outcome=item.outcome ?? "未知"
        return event+" · "+outcome
    }
    private var date:Date {
        Date(timeIntervalSince1970:Double(item.time))
    }
    private var modelLabel:String {
        let provider=item.provider ?? "未知"
        let model=item.model ?? "未知"
        return provider+" · "+model
    }
    @ViewBuilder private var destinationLabel:some View {
        if let destination=item.destination {Text("接收主机："+destination).font(.caption)}
    }
    @ViewBuilder private var snapshots:some View {
        if item.snapshot.isEmpty {
            Text("能力标识数："+String(item.ids.count)).font(.caption2).foregroundStyle(.secondary)
        } else {
            ForEach(item.snapshot.indices,id:\.self) {index in
                Text(snapshotLabel(item.snapshot[index])).font(.caption2)
            }
        }
    }
    private func snapshotLabel(_ part:NexusSharedAuditView.Snapshot)->String {
        let kind=part.kind ?? "未知"
        let source=part.source ?? "未知"
        let permission=part.permission ?? "未知"
        return kind+" · "+source+" · "+permission
    }
}
