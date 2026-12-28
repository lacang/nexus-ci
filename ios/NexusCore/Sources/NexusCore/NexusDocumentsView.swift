import Foundation
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers

struct NexusSavedDocument:Identifiable,Codable,Equatable {
    let id:UUID
    var title:String
    var text:String
    var source:String
    let createdAt:Date
    var projectID:String? // Optional for archives written before project filing.
    init(title:String,text:String,source:String,projectID:String?=nil) {
        self.id=UUID();self.title=title;self.text=text;self.source=source;self.createdAt=Date();self.projectID=projectID
    }
}
enum NexusDocumentStore {
    static func namespace(_ server:String)->String {
        SHA256.hash(data:Data(server.utf8)).map{String(format:"%02x",$0)}.joined()
    }
    private static func path(_ namespace:String) throws -> URL {
        guard namespace.count==64,namespace.allSatisfy({ "0123456789abcdef".contains($0) }) else {throw URLError(.badURL)}
        let root=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        return root.appendingPathComponent("NexusDocuments-"+namespace+".json")
    }
    static func readChecked(_ server:String) throws -> [NexusSavedDocument] {
        try readNamespace(namespace(server))
    }
    private static func readNamespace(_ ns:String) throws -> [NexusSavedDocument] {
        let url=try path(ns)
        guard FileManager.default.fileExists(atPath:url.path) else {return []}
        let data=try Data(contentsOf:url)
        guard data.count<=20_000_000 else {throw URLError(.dataLengthExceedsMaximum)}
        return try JSONDecoder().decode([NexusSavedDocument].self,from:data)
    }
    static func write(_ values:[NexusSavedDocument],server:String) throws {
        _=try readChecked(server) // never overwrite unreadable older archive
        guard values.count<=250,values.allSatisfy({!$0.title.isEmpty && $0.title.count<=160 && !$0.text.isEmpty && $0.text.utf8.count<=256_000 && $0.source.count<=180 && ($0.projectID?.count ?? 0)<=200}) else {throw URLError(.dataLengthExceedsMaximum)}
        let data=try JSONEncoder().encode(values)
        guard data.count<=20_000_000 else {throw URLError(.dataLengthExceedsMaximum)}
        var url=try path(namespace(server))
        #if os(iOS)
        try data.write(to:url,options:[.atomic,.completeFileProtection])
        #else
        try data.write(to:url,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
        #endif
        var attrs=URLResourceValues();attrs.isExcludedFromBackup=true;try? url.setResourceValues(attrs)
    }
    static func add(_ value:NexusSavedDocument,server:String) throws {
        var docs=try readChecked(server)
        docs.insert(value,at:0)
        try write(docs,server:server)
    }
    static func replace(_ old:NexusSavedDocument,with value:NexusSavedDocument,server:String) throws {
        var docs=try readChecked(server)
        guard old.id==value.id,let index=docs.firstIndex(where:{$0.id==old.id}),docs[index]==old else {throw URLError(.resourceUnavailable)}
        docs[index]=value
        try write(docs,server:server)
    }
    static func remove(_ old:NexusSavedDocument,server:String)throws {
        var docs=try readChecked(server)
        guard let index=docs.firstIndex(where:{$0.id==old.id}),docs[index]==old else {throw URLError(.resourceUnavailable)}
        docs.remove(at:index);try write(docs,server:server)
    }
    static func sharedID(_ doc:NexusSavedDocument,server:String)->String {
        "local.document."+namespace(server)+"."+doc.id.uuidString
    }
    static func selectedStillValid(_ item:SharedItem)->Bool {
        let parts=item.id.split(separator:".")
        guard parts.count==4,parts[0]=="local",parts[1]=="document",let id=UUID(uuidString:String(parts[3])),
              let docs=try? readNamespace(String(parts[2])) else{return false}
        return docs.contains{$0.id==id && $0.title==item.label && String($0.text.prefix(5000))==item.preview}
    }
}
struct NexusLocalDocumentsView:View {
    @ObservedObject var model:AppModel
    var projectScope:String?=nil
    @State private var docs:[NexusSavedDocument]=[]
    @State private var query=""
    @State private var selected:NexusSavedDocument?
    @State private var draft:NexusSavedDocument?
    @State private var draftServer=""
    @State private var editingOriginal:NexusSavedDocument?
    @State private var importing=false
    @State private var removing:NexusSavedDocument?
    @State private var confirmRemove=false
    @State private var error:String?
    var body:some View {
        List {
            Section {
                Text("离线旧资料与尚未上传的草稿。可在服务器资料空间一键迁移；迁移不会删除本机原件。").font(.caption).foregroundStyle(.secondary)
                Button("新建文字资料"){editingOriginal=nil;draftServer=model.serverURL;draft=NexusSavedDocument(title:"",text:"",source:"本机新建",projectID:projectScope)}
                Button("导入 UTF-8 文本"){importing=true}
                if let error {Text(error).foregroundStyle(.red).font(.caption)}
            }
            Section("服务器知识库") {NavigationLink("Basic Memory 知识库"){NexusKnowledgeView(model:model)}}
            Section(projectScope == nil ? "已保存资料":"此工程的本机文字资料") {
                ForEach(docs.filter{(projectScope==nil || $0.projectID==projectScope) && (query.isEmpty || ($0.title+" "+$0.text).localizedCaseInsensitiveContains(query))}) { doc in
                    Button {
                        selected=doc
                    } label:{
                        VStack(alignment:.leading,spacing:4){
                            Text(doc.title).font(.headline)
                            if let id=doc.projectID {Text("工程："+(model.projectsV2.first(where:{$0.id==id})?.displayName ?? "未取得名称")).font(.caption2).foregroundStyle(.secondary)}
                            Text(doc.source+" · "+ByteCountFormatter.string(fromByteCount:Int64(doc.text.utf8.count),countStyle:.file)).font(.caption2).foregroundStyle(.secondary)
                            Text(doc.text).font(.caption).lineLimit(2).foregroundStyle(.secondary)
                        }
                    }.swipeActions {Button("删除",role:.destructive){removing=doc;confirmRemove=true}}
                    .contextMenu {Button("编辑或调整所属工程"){edit(doc)}}
                }
            }
        }.scrollDismissesKeyboard(.interactively).navigationTitle(projectScope == nil ? "本机资料":"工程文字资料").searchable(text:$query,prompt:"搜索标题与正文")
            .task(id:model.serverURL){selected=nil;draft=nil;removing=nil;confirmRemove=false;reload()}
            .sheet(item:$selected){doc in
                NavigationStack{NexusReadableText(title:doc.title,text:doc.text).navigationTitle(doc.title).toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){selected=nil}}}}
            }
            .sheet(item:$draft){ doc in
                NexusDocumentEditor(draft:doc,model:model,onSave:{value in
                    guard model.serverURL==draftServer else {self.error="资料所属服务器已切换，请重新选择。";return false}
                    do{
                        if let original=editingOriginal {try NexusDocumentStore.replace(original,with:value,server:draftServer)}
                        else {try NexusDocumentStore.add(value,server:draftServer)}
                        reload();return true
                    } catch {self.error="保存未完成；可能已被修改。"+error.localizedDescription;return false}
                })
            }
            .fileImporter(isPresented:$importing,allowedContentTypes:[.text,.json,.sourceCode]){result in
                do {
                    let url=try result.get()
                    let accessed=url.startAccessingSecurityScopedResource()
                    defer{if accessed{url.stopAccessingSecurityScopedResource()}}
                    let info=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
                    guard info.isRegularFile==true,info.isSymbolicLink != true, let size=info.fileSize,size<=256_000 else{throw URLError(.dataLengthExceedsMaximum)}
                    let text=try readNexusText(url)
                    editingOriginal=nil;draftServer=model.serverURL;draft=NexusSavedDocument(title:String(url.lastPathComponent.prefix(160)),text:text,source:"本机选择文件",projectID:projectScope)
                } catch {self.error="导入失败："+error.localizedDescription}
            }
            .confirmationDialog("删除本机资料？",isPresented:$confirmRemove,titleVisibility:.visible){
                Button("删除",role:.destructive){if let removing{
                    do{try NexusDocumentStore.remove(removing,server:model.serverURL);reload()}catch{self.error="删除未完成："+error.localizedDescription}
                }}
                Button("取消",role:.cancel){}
            }
    }
    private func edit(_ doc:NexusSavedDocument){draftServer=model.serverURL;editingOriginal=doc;draft=doc}
    private func reload(){
        do {docs=try NexusDocumentStore.readChecked(model.serverURL);error=nil}
        catch {docs=[];self.error="无法读取现有资料："+error.localizedDescription}
    }
}
struct NexusDocumentEditor:View {
    @Environment(\.dismiss) private var dismiss
    @State var draft:NexusSavedDocument
    @ObservedObject var model:AppModel
    @State private var failed=false
    let onSave:(NexusSavedDocument)->Bool
    @ViewBuilder private var projectSection:some View {
        Section("所属工程（仅本机）") {
            Picker("保存位置",selection:$draft.projectID) {
                Text("仅资料空间，不关联工程").tag(String?.none)
                if let id=draft.projectID,!model.projectsV2.contains(where:{$0.id==id}) { Text("已记录 · "+id).tag(Optional(id)) }
                ForEach(model.projectsV2){ item in Text(item.displayName).tag(Optional(item.id)) }
            }
            if model.projectsV2.isEmpty {Button("读取可选工程"){Task{await model.refreshProjectsV2()}}}
            Text("选择后可在该工程的“文件 → 本机文字资料”找到，不写入远程仓库。").font(.caption).foregroundStyle(.secondary)
        }
    }
    var body:some View {
        NavigationStack{
            Form{
                TextField("资料标题",text:$draft.title)
                TextEditor(text:$draft.text).frame(minHeight:180)
                projectSection
                Text("仅保存到本机资料空间，不会自动发送给模型。").font(.caption).foregroundStyle(.secondary)
                if failed{Text("本机保存未成功，保留编辑内容。").foregroundStyle(.red)}
                Button("确认保存到本机"){if onSave(draft){dismiss()}else{failed=true}}
                    .disabled(draft.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || draft.title.count>160 || draft.text.isEmpty || draft.text.utf8.count>256_000)
            }.scrollDismissesKeyboard(.interactively).navigationTitle("编辑资料").toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}}
        }
    }
}

struct NexusReadableText:View {
    let title:String
    let text:String
    @State private var exporting=false
    @State private var exportMessage:String?
    var body:some View {
        ScrollView{
            VStack(alignment:.leading,spacing:12){
                Text(text).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
            }.padding()
        }.scrollDismissesKeyboard(.interactively)
        .toolbar{
            ToolbarItem(placement:.primaryAction){
                Menu {
                    ShareLink(item:text){Label("分享正文",systemImage:"square.and.arrow.up")}
                    Button{exporting=true}label:{Label("存为文本文件",systemImage:"arrow.down.doc")}
                } label:{Image(systemName:"ellipsis.circle").accessibilityLabel("资料操作")}
            }
        }
        .fileExporter(isPresented:$exporting,document:NexusTextExport(text:text),contentType:.plainText,defaultFilename:safeName){result in
            switch result{case .success:exportMessage="已保存文本文件";case .failure:exportMessage="未能保存文件，请重试。"}
        }
        .alert(exportMessage ?? "",isPresented:Binding(get:{exportMessage != nil},set:{if !$0{exportMessage=nil}})){Button("好的"){exportMessage=nil}}
    }
    private var safeName:String {
        let clean=String(title.unicodeScalars.filter{!CharacterSet.controlCharacters.contains($0)}.map{String($0)}.joined()).replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"\\",with:"_")
        return clean.isEmpty || clean=="." || clean==".." ? "资料":String(clean.prefix(100))
    }
}
private struct NexusTextExport:FileDocument {
    static var readableContentTypes:[UTType]{[.plainText]}
    let text:String
    init(text:String){self.text=text}
    init(configuration:ReadConfiguration)throws {
        guard let data=configuration.file.regularFileContents,let decoded=String(data:data,encoding:.utf8) else{throw URLError(.cannotDecodeContentData)}
        text=decoded
    }
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:Data(text.utf8))}
}
