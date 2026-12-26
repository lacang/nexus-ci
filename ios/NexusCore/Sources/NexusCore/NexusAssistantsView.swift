import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct NexusLocalAssistant: Identifiable,Codable,Equatable {
    var id=UUID()
    var name:String
    var instructions:String
    var description:String
    var enabled:Bool=true
}
enum NexusAssistantStore {
    private static let lock=NSLock()
    private static func path() throws -> URL {
        let base=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        return base.appendingPathComponent("NexusLocalAssistantConfigs.json")
    }
    private static func decode(_ path:URL)throws->[NexusLocalAssistant] {
        guard FileManager.default.fileExists(atPath:path.path) else{return []}
        let info=try path.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey])
        guard info.isRegularFile==true,info.isSymbolicLink != true,(info.fileSize ?? Int.max)<=1_000_000 else{throw URLError(.cannotDecodeContentData)}
        let data=try Data(contentsOf:path);guard data.count<=1_000_000 else{throw URLError(.dataLengthExceedsMaximum)}
        let rows=try JSONDecoder().decode([NexusLocalAssistant].self,from:data)
        guard rows.count<=100,rows.allSatisfy(checked),Set(rows.map(\.id)).count==rows.count else{throw URLError(.cannotDecodeContentData)}
        return rows
    }
    static func readChecked()throws->[NexusLocalAssistant] {
        lock.lock();defer{lock.unlock()}
        return try decode(path())
    }
    static func read() -> [NexusLocalAssistant] {(try? readChecked()) ?? []}
    static func checked(_ a:NexusLocalAssistant)->Bool {
        !a.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && a.name.count<=80 &&
        !a.instructions.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && a.instructions.count<=5000 && a.description.count<=500
    }
    static func save(_ configs:[NexusLocalAssistant],expecting:[NexusLocalAssistant]?=nil) throws {
        lock.lock();defer{lock.unlock()}
        guard configs.count<=100,configs.allSatisfy(checked) else {throw URLError(.dataLengthExceedsMaximum)}
        let data=try JSONEncoder().encode(configs)
        guard data.count<=1_000_000 else {throw URLError(.dataLengthExceedsMaximum)}
        var url=try path()
        let previous=try decode(url)
        if let expecting,previous != expecting {throw CocoaError(.fileWriteFileExists)}
        #if os(iOS)
        try data.write(to:url,options:[.atomic,.completeFileProtection])
        #else
        try data.write(to:url,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
        #endif
        var values=URLResourceValues();values.isExcludedFromBackup=true;try? url.setResourceValues(values)
    }
    static func importJSON(_ url:URL) throws -> NexusLocalAssistant {
        let access=url.startAccessingSecurityScopedResource()
        defer {if access{url.stopAccessingSecurityScopedResource()}}
        let attr=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard attr.isRegularFile==true,attr.isSymbolicLink != true,let size=attr.fileSize,size<=64_000 else {throw URLError(.dataLengthExceedsMaximum)}
        let data=try Data(contentsOf:url);guard data.count<=64_000 else{throw URLError(.dataLengthExceedsMaximum)}
        struct Import:Decodable {let name:String;let instructions:String;let description:String?}
        let value=try JSONDecoder().decode(Import.self,from:data)
        let config=NexusLocalAssistant(name:value.name,instructions:value.instructions,description:value.description ?? "",enabled:false)
        guard checked(config) else {throw URLError(.cannotDecodeContentData)}
        return config
    }
}
struct NexusAssistantsView:View {
    @State private var items=NexusAssistantStore.read()
    @State private var query=""
    @State private var editing:NexusLocalAssistant?
    @State private var importing=false
    @State private var problem:String?
    @State private var removing:NexusLocalAssistant?
    @State private var confirmRemove=false
    var body:some View {
        List {
            Section {
                Text("自定义助手配置仅保存在本机。不是外部平台 GPT，不自动建立代理、工具权限或联网；普通模型对话的共享权限中可明确选择此配置。").font(.caption).foregroundStyle(.secondary)
                Button("新建本机助手") {editing=NexusLocalAssistant(name:"",instructions:"",description:"",enabled:false)}
                Button("导入 JSON 配置") {importing=true}
                if let problem {Text(problem).foregroundStyle(.red).font(.caption)}
            }
            Section("外部平台 · 不在天枢运行") {
                NavigationLink {NexusPlatformGPTDirectory()} label:{Label("已保存的 ChatGPT 平台 GPT",systemImage:"arrow.up.forward.app")}
            }
            Section("天枢自建助手 · 可在本轮授权中选择") {
                ForEach(items.filter{query.isEmpty || ($0.name+" "+$0.description).localizedCaseInsensitiveContains(query)}) { item in
                    VStack(alignment:.leading,spacing:4) {
                        Button(item.name) {editing=item}.font(.headline)
                        Text(item.description).font(.caption).foregroundStyle(.secondary)
                        Toggle("供本轮选择",isOn:Binding(get:{items.first{$0.id==item.id}?.enabled ?? false},set:{flag in
                            var updated=item;updated.enabled=flag;save(updated)
                        }))
                    }.swipeActions {Button("删除",role:.destructive){removing=item;confirmRemove=true}}
                }
            }
        }.navigationTitle("助手目录").searchable(text:$query,prompt:"搜索本机助手")
            .onAppear{do{items=try NexusAssistantStore.readChecked();problem=nil}catch{problem="本机助手配置无法读取，不会清空或覆盖。"}}
            .fileImporter(isPresented:$importing,allowedContentTypes:[.json]) { result in
                do {editing=try NexusAssistantStore.importJSON(result.get())} catch {problem="配置导入失败："+error.localizedDescription}
            }
            .sheet(item:$editing) { item in AssistantConfigEditor(item:item,onSave:save) }
            .confirmationDialog("删除本机助手配置？",isPresented:$confirmRemove,titleVisibility:.visible) {
                Button("删除",role:.destructive){if let removing {persist(items.filter{$0.id != removing.id})}}
                Button("取消",role:.cancel){}
            }
    }
    @discardableResult private func save(_ item:NexusLocalAssistant)->Bool {
        var next=items
        if let i=next.firstIndex(where:{$0.id==item.id}) {next[i]=item}else{next.append(item)}
        return persist(next)
    }
    @discardableResult private func persist(_ next:[NexusLocalAssistant])->Bool {
        do{try NexusAssistantStore.save(next,expecting:items);items=next;problem=nil;return true}catch{problem="未保存："+error.localizedDescription;return false}
    }
}
private struct AssistantConfigEditor:View {
    @Environment(\.dismiss) private var dismiss
    @State var item:NexusLocalAssistant
    let onSave:(NexusLocalAssistant)->Bool
    @State private var saveError:String?
    var body:some View {
        NavigationStack {
            Form {
                TextField("助手名称",text:$item.name)
                TextField("简介",text:$item.description)
                TextEditor(text:$item.instructions).frame(minHeight:180)
                Toggle("供显式选择",isOn:$item.enabled)
                Text("先审核配置内容。保存不会自动发送、调用模型或申请权限。").font(.caption).foregroundStyle(.secondary)
                if let saveError {Text(saveError).font(.caption).foregroundStyle(.red)}
                Button("保存配置") {if onSave(item){dismiss()}else{saveError="没有写入；请保留此编辑并检查存储或重新打开最新版本。"}}.disabled(!NexusAssistantStore.checked(item))
            }.navigationTitle("助手配置").toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}}
        }
    }
}
