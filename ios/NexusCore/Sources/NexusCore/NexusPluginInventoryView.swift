import Foundation
import SwiftUI
struct NexusPluginInventoryView:View {
    @ObservedObject var model:AppModel
    @State private var data:Inventory?
    @State private var error:String?
    struct Installed:Decodable,Identifiable {
        let name:String;let version:String?;let enabled:Bool?
        var id:String{name+"|"+(version ?? "")}
    }
    struct Configured:Decodable,Identifiable {
        let name:String;let transport:String;let enabled:Bool?
        var id:String{name}
    }
    struct Inventory:Decodable {let status:String;let installed:[Installed];let configured_mcp:[Configured]}
    var body:some View{
        List{
            Section("Hermes 实际已安装插件"){
                if let data{
                    Text(data.status=="available" ? "真实已安装插件状态已返回":"已安装插件库存未接线/不可用").font(.caption).foregroundStyle(.secondary)
                    ForEach(data.installed){item in
                        KeyValueRow(item.name,(item.version ?? "版本未知")+" · "+state(item.enabled),missingIfEmpty:false)
                    }
                }else{Text("尚未核实真实安装状态").foregroundStyle(.secondary)}
            }
            Section("现有 MCP 配置（不等同插件安装或在线证明）"){
                if let data{ForEach(data.configured_mcp){item in
                    KeyValueRow(item.name,item.transport+" · "+state(item.enabled),missingIfEmpty:false)
                }}
            }
            if let error{Text(error).foregroundStyle(.red)}
            Button("重新读取"){Task{await refresh()}}
        }.navigationTitle("Hermes 插件盘点").task{await refresh()}.refreshable{await refresh()}
    }
    private func state(_ enabled:Bool?)->String {
        enabled.map{$0 ? "启用":"停用"} ?? "状态未知"
    }
    @MainActor private func refresh() async {
        do{data=try await model.client.decode(Inventory.self,path:"api/nexus/hermes-plugins");error=nil}
        catch{data=nil;self.error="无法读取实际盘点状态"}
    }
}
