import SwiftUI
import UniformTypeIdentifiers

struct NexusProjectImagesView: View {
    @ObservedObject var model: AppModel
    let projectID: String
    @Environment(\.scenePhase) private var phase
    private struct Scope:Hashable {let project:String,origin:String,cookie:String?}
    var body:some View {
        Group {
            if model.authenticated && !model.locked && phase != .background {
                NexusScopedProjectImagesView(model:model,projectID:projectID)
                    .id(Scope(project:projectID,origin:model.serverURL,cookie:model.cookie))
            } else {
                Text("请解锁后查看工程图片资产。")
            }
        }.navigationTitle("工程图片资产")
    }
}

private struct NexusScopedProjectImagesView:View {
    @ObservedObject var model:AppModel
    let projectID:String
    @State private var refresh=UUID()
    @State private var assets: [NexusProjectImageAsset] = []
    @State private var selected: NexusProjectImageAsset?
    @State private var loaded = false
    @State private var loading = false
    @State private var error: String?
    @State private var query=""
    private var visibleAssets:[NexusProjectImageAsset] {
        NexusProjectAssetHistory.ordered(assets,query:query,name:\.name,sha:\.sha256,stored:\.stored_at)
    }
    var body: some View {
        List {
            Section {
                Text("静态图片与动态 GIF 分开读取。这里只列出当前工程已保存的 PNG 资产。点击单项才领取原图；不会调用图片生成模型、上传或向外部发送。")
                    .font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                if loading { ProgressView("读取工程图片名单…") }
                if let error { ErrorBanner(error) }
                if loaded {
                    if assets.isEmpty { Text("当前工程没有保存的图片资产。").foregroundStyle(Color.nexusTextSecondary) }
                    else {
                        Text("已确认 PNG 目录：\(assets.count) 项 · 本类最近保存："+NexusProjectAssetHistory.latest(assets,stored:\.stored_at))
                            .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                        if visibleAssets.isEmpty { Text("没有符合检索的 PNG 资产。").font(NexusFont.footnote) }
                    }
                }
            }
            Section("动态图片") {
                NavigationLink {NexusProjectGIFGallery(model:model,projectID:projectID)} label:{Label("查看工程 GIF",systemImage:"photo.stack")}
                Text("打开只读取目录，点击单项后才加载原动画。").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
            }
            Section("静态图片（PNG）") {
                ForEach(visibleAssets) { item in
                    Button {
                        selected = item
                    } label: {
                        HStack(spacing: NexusSpace.md) {
                            Image(systemName: "photo").foregroundStyle(Color.nexusAccent).font(.title2)
                            VStack(alignment: .leading, spacing: NexusSpace.xs) {
                                Text(item.name).font(NexusFont.headline).lineLimit(2)
                                Text("\(nexusBytes(Double(item.size_bytes))) · \(item.sha256.prefix(12))")
                                    .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                                Text(NexusProjectAssetHistory.displayDate(item.stored_at))
                                    .font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Color.nexusTextSecondary)
                        }
                        .frame(minHeight: 44)
                    }.buttonStyle(NexusPressStyle())
                }
            }
            Button("刷新图片列表") { refresh=UUID() }.disabled(loading)
        }
        .nexusGroupedList()
        .searchable(text:$query,prompt:"搜索 PNG 名称或 SHA-256")
        .task(id:refresh) { await load() }
        .sheet(item: $selected) { item in
            NexusProjectImagePreview(model: model, projectID: projectID, item: item)
        }
    }
    @MainActor private func load() async {
        let origin=model.serverURL,cookie=model.cookie,client=model.client
        guard model.authenticated,!model.locked,
              URL(string:origin.trimmingCharacters(in:.whitespacesAndNewlines))==client.baseURL else {
            error="请确认已配置的服务器地址。";return
        }
        loading = true; loaded = false; error = nil;assets=[]
        defer { loading = false }
        do {
            let rows=try await NexusProjectPNGReader.list(client,project:projectID)
            try Task.checkCancellation()
            guard model.authenticated,!model.locked,origin==model.serverURL,cookie==model.cookie else{return}
            assets=rows;loaded=true
        } catch {
            guard !Task.isCancelled,model.authenticated,!model.locked,origin==model.serverURL,cookie==model.cookie else{return}
            if let api=error as? APIError,api.statusCode==401 {model.handleUnauthorized()}
            self.error=(error as? APIError)?.statusCode==404 ? "当前服务器未提供该工程的图片资产接口，或工程不存在。" : "无法确认该工程的图片列表，身份或摘要字段可能不符合预期。"
        }
    }
}

private struct ProjectImageDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.png] }
    var bytes: Data
    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        bytes = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: bytes) }
}

private struct NexusProjectImagePreview: View {
    @ObservedObject var model: AppModel
    let projectID: String
    let item: NexusProjectImageAsset
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var refresh=UUID()
    @State private var bytes: Data?
    @State private var loading = false
    @State private var error: String?
    @State private var exporting = false
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: NexusSpace.md) {
                    if loading { ProgressView("领取原图并校验…") }
                    if let error { ErrorBanner(error) }
                    if let bytes, let image = nexusImageFromData(bytes), model.authenticated, !model.locked {
                        image.resizable().scaledToFit().frame(maxWidth: .infinity)
                            .accessibilityLabel("已校验工程图像")
                        Text("原始 PNG · SHA-256 校验通过").font(NexusFont.caption).foregroundStyle(Color.nexusSuccess)
                        Text(item.sha256).font(NexusFont.monoSmall).textSelection(.enabled)
                        ShareLink(item:NexusProjectAssetHistory.receipt(project:projectID,asset:item.asset_id,
                            name:item.name,sha:item.sha256,bytes:item.size_bytes,format:"PNG",stored:item.stored_at)) {
                            Label("分享校验回执（不含图片）",systemImage:"doc.plaintext")
                        }
                        Button { exporting = true } label: {
                            Label("下载原图到文件", systemImage: "arrow.down.circle")
                                .frame(minHeight: 44)
                        }.buttonStyle(.borderedProminent)
                    } else if !loading {
                        Button("重新读取原图") { refresh=UUID() }
                    }
                }.padding(NexusSpace.md)
            }
            .navigationTitle(item.name)
            .toolbar { ToolbarItem(placement: .primaryAction) { Button("关闭") { dismiss() } } }
            .task(id:refresh) { await load() }
            .fileExporter(isPresented: $exporting, document: model.authenticated && !model.locked ? bytes.map(ProjectImageDocument.init(bytes:)) : nil,
                          contentType: .png, defaultFilename: exportName) { result in
                if case .failure(let err) = result { error = err.localizedDescription }
            }
            .onDisappear { bytes = nil }
            .onChange(of:model.locked) { if $0 { invalidatePreview() } }
            .onChange(of:model.authenticated) { if !$0 { invalidatePreview() } }
            .onChange(of:model.serverURL) { _ in invalidatePreview() }
            .onChange(of:model.cookie) { _ in invalidatePreview() }
            .onChange(of:phase) { if $0 == .background { invalidatePreview() } }
        }
    }
    private func invalidatePreview() {
        bytes=nil;exporting=false;dismiss()
    }
    private var exportName: String {
        let safe = [".", ".."].contains(item.name) ? "project-image-" + String(item.sha256.prefix(12)) : item.name
        return safe.lowercased().hasSuffix(".png") ? safe : safe + ".png"
    }
    @MainActor private func load() async {
        let origin=model.serverURL,cookie=model.cookie,client=model.client
        guard model.authenticated,!model.locked,
              URL(string:origin.trimmingCharacters(in:.whitespacesAndNewlines))==client.baseURL else {
            error="请确认已配置的服务器地址。";return
        }
        loading=true;error=nil;bytes=nil
        defer { loading=false }
        do {
            let data=try await NexusProjectPNGReader.content(client,project:projectID,item:item)
            try Task.checkCancellation()
            guard model.authenticated,!model.locked,origin==model.serverURL,cookie==model.cookie else{return}
            guard nexusImageFromData(data) != nil else {
                error="PNG 解码未通过，未显示或下载。";return
            }
            bytes=data
        } catch {
            guard !Task.isCancelled,model.authenticated,!model.locked,origin==model.serverURL,cookie==model.cookie else{return}
            if let api=error as? APIError,api.statusCode==401 {model.handleUnauthorized()}
            self.error="未取得类型、长度、尺寸和 SHA-256 一致的完整原图；请重新读取，不会使用占位图片冒充。"
        }
    }
}
