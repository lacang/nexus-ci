import SwiftUI
import UniformTypeIdentifiers

struct NexusProjectGIFGallery:View {
    @ObservedObject var model:AppModel
    let projectID:String
    @Environment(\.scenePhase) private var phase
    private struct Scope:Hashable {let project:String,origin:String,cookie:String?}
    var body:some View {
        Group {
            if model.authenticated && !model.locked && phase != .background {
                NexusScopedGIFGallery(model:model,project:projectID)
                    .id(Scope(project:projectID,origin:model.serverURL,cookie:model.cookie))
            } else {Text("请解锁后查看工程动画。")}
        }.navigationTitle("工程 GIF")
    }
}

private struct NexusScopedGIFGallery:View {
    @ObservedObject var model:AppModel
    let project:String
    @State private var rows:[NexusProjectGIFRow]=[]
    @State private var selected:NexusProjectGIFRow?
    @State private var loading=false
    @State private var loaded=false
    @State private var message:String?
    @State private var refresh=UUID()
    @State private var query=""
    private var visibleRows:[NexusProjectGIFRow] {
        NexusProjectAssetHistory.ordered(rows,query:query,name:\.name,sha:\.sha256,stored:\.stored_at)
    }
    var body:some View {
        List {
            Text("只读取本工程已保存的动图，不调用生成模型。点某一项后才下载并核对原文件。").font(.footnote)
            if loading {ProgressView("读取工程动画目录…")}
            if let message {Text(message).foregroundStyle(.secondary)}
            if loaded {
                if rows.isEmpty {Text("这个工程还没有保存的 GIF。")}
                else {
                    Text("已确认 GIF 目录：\(rows.count) 项 · 本类最近保存："+NexusProjectAssetHistory.latest(rows,stored:\.stored_at)).font(.caption)
                    if visibleRows.isEmpty {Text("没有符合检索的 GIF 资产。").font(.footnote)}
                }
            }
            ForEach(visibleRows){item in
                Button{selected=item}label:{
                    VStack(alignment:.leading){
                        Text(item.name)
                        Text("\(item.frames) 帧 · \(nexusBytes(Double(item.size_bytes))) · \(item.sha256.prefix(12))").font(.caption)
                        Text(NexusProjectAssetHistory.displayDate(item.stored_at)).font(.caption2).foregroundStyle(.secondary)
                    }.frame(minHeight:44)
                }
            }
            Button("刷新工程动画目录"){refresh=UUID()}.disabled(loading)
        }.searchable(text:$query,prompt:"搜索 GIF 名称或 SHA-256")
            .task(id:refresh){await load()}.sheet(item:$selected){it in
            NexusProjectGIFAssetView(model:model,project:project,item:it)
        }
    }
    @MainActor private func load() async {
        let origin=model.serverURL,cookie=model.cookie
        let client=model.client
        guard model.authenticated && !model.locked, URL(string:origin.trimmingCharacters(in:.whitespacesAndNewlines))==client.baseURL else{message="请确认已配置的服务器地址。";return}
        loading=true;loaded=false;message=nil;rows=[];defer{loading=false}
        do{
            let values=try await NexusProjectGIFReader.list(client,project:project)
            try Task.checkCancellation()
            guard model.authenticated && !model.locked && origin==model.serverURL && cookie==model.cookie else{return}
            rows=values;loaded=true
        }catch{
            guard !Task.isCancelled && origin==model.serverURL && cookie==model.cookie else{return}
            let code=(error as? APIError)?.statusCode
            if code==401{model.handleUnauthorized()}
            message=code==404 ? "此服务器未提供工程 GIF 接口，或该工程不存在。静态图片仍可单独查看。" : "无法确认工程动画目录。请检查连接和权限后重试。"
        }
    }
}

private struct NexusProjectGIFDocument:FileDocument {
    static var readableContentTypes:[UTType]{[.gif]}
    let bytes:Data
    init(_ bytes:Data){self.bytes=bytes}
    init(configuration:ReadConfiguration)throws{guard let b=configuration.file.regularFileContents else{throw CocoaError(.fileReadCorruptFile)};bytes=b}
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:bytes)}
}
private struct NexusProjectGIFAssetView:View {
    @ObservedObject var model:AppModel
    let project:String,item:NexusProjectGIFRow
    @Environment(\.dismiss) private var dismiss
    @State private var bytes:Data?
    @State private var message:String?
    @State private var loading=false
    @State private var preview=false
    @State private var exporting=false
    @State private var refresh=UUID()
    var body:some View{
        NavigationStack{
            List{
                Text(item.name).font(.headline)
                if loading{ProgressView("读取并校验 GIF 原文件…")}
                if let message{Text(message).foregroundStyle(.secondary)}
                if let bytes,model.authenticated && !model.locked {
                    Label("原始 GIF 已校验 · \(item.frames) 帧",systemImage:"checkmark.circle")
                    Text(item.sha256).font(.caption.monospaced()).textSelection(.enabled)
                    ShareLink(item:NexusProjectAssetHistory.receipt(project:project,asset:item.asset_id,
                        name:item.name,sha:item.sha256,bytes:item.size_bytes,format:"GIF",stored:item.stored_at,frames:item.frames)) {
                        Label("分享校验回执（不含图片）",systemImage:"doc.plaintext")
                    }
                    #if canImport(ImageIO)
                    Button("预览动态 GIF"){preview=true}.sheet(isPresented:$preview){
                        NexusProviderGIFPlayer(verifiedBytes:bytes,assetID:item.id)
                    }
                    #endif
                    Button("保存原始 GIF 到文件"){exporting=true}
                }else if !loading{Button("重新领取"){refresh=UUID()}}
            }.navigationTitle("工程动画").toolbar{ToolbarItem(placement:.confirmationAction){Button("关闭"){dismiss()}}}
        }.task(id:refresh){await load()}
        .fileExporter(isPresented:$exporting,document:bytes.map{NexusProjectGIFDocument($0)},contentType:.gif,defaultFilename:item.name){result in
            if case .failure = result {message="没有写入所选文件。"}
        }
    }
    @MainActor private func load() async{
        let origin=model.serverURL,cookie=model.cookie
        let client=model.client
        guard model.authenticated && !model.locked, URL(string:origin.trimmingCharacters(in:.whitespacesAndNewlines))==client.baseURL else{message="请确认已配置的服务器地址。";return}
        bytes=nil;loading=true;message=nil;defer{loading=false}
        do{
            let value=try await NexusProjectGIFReader.content(client,project:project,item:item)
            try Task.checkCancellation()
            guard model.authenticated && !model.locked && origin==model.serverURL && cookie==model.cookie else{return}
            bytes=value
        }catch{
            guard !Task.isCancelled && origin==model.serverURL && cookie==model.cookie else{return}
            if (error as? APIError)?.statusCode==401{model.handleUnauthorized()}
            message="未取得与目录身份、长度、帧数和摘要一致的 GIF，不能预览或保存。"
        }
    }
}
