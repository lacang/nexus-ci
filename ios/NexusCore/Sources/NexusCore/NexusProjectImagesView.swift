import SwiftUI
import CryptoKit
import UniformTypeIdentifiers

struct NexusProjectImageAsset: Decodable, Identifiable {
    let project_id: String
    let asset_id: String
    let sha256: String
    let name: String
    let size_bytes: Int
    let stored_at: Int64
    var id: String { asset_id }

    func valid(for projectID: String) -> Bool {
        project_id == projectID && asset_id == sha256 &&
        sha256.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil &&
        (1...(12*1024*1024)).contains(size_bytes) &&
        !name.isEmpty && name.count <= 120 &&
        !name.contains("/") && !name.contains("\\") &&
        !name.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 })
    }

    func matches(_ data: Data) -> Bool {
        guard data.count == size_bytes, data.count <= 12 * 1024 * 1024, data.count >= 33 else { return false }
        let prefix = [UInt8](data.prefix(24))
        guard prefix.prefix(8).elementsEqual([137,80,78,71,13,10,26,10]),
              prefix[12..<16].elementsEqual([73,72,68,82]) else { return false }
        func dimension(_ offset: Int) -> Int { prefix[offset..<offset+4].reduce(0) { ($0 << 8) + Int($1) } }
        guard (1...4096).contains(dimension(16)), (1...4096).contains(dimension(20)) else { return false }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == sha256
    }
}
private struct ProjectImageListReply: Decodable { let assets: [NexusProjectImageAsset] }

private func projectImageQuery(_ raw: String) -> String? {
    raw.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"))
}

struct NexusProjectImagesView: View {
    @ObservedObject var model: AppModel
    let projectID: String
    @State private var assets: [NexusProjectImageAsset] = []
    @State private var selected: NexusProjectImageAsset?
    @State private var loaded = false
    @State private var loading = false
    @State private var error: String?
    var body: some View {
        List {
            Section {
                Text("这里只读取当前工程已保存的 PNG 资产。点击单项才领取原图；不会调用图片生成模型、上传或向外部发送。")
                    .font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                if loading { ProgressView("读取工程图片名单…") }
                if let error { ErrorBanner(error) }
                if loaded && assets.isEmpty { Text("当前工程没有保存的图片资产。").foregroundStyle(Color.nexusTextSecondary) }
            }
            Section("图片资产") {
                ForEach(assets) { item in
                    Button {
                        selected = item
                    } label: {
                        HStack(spacing: NexusSpace.md) {
                            Image(systemName: "photo").foregroundStyle(Color.nexusAccent).font(.title2)
                            VStack(alignment: .leading, spacing: NexusSpace.xs) {
                                Text(item.name).font(NexusFont.headline).lineLimit(2)
                                Text("\(nexusBytes(Double(item.size_bytes))) · \(item.sha256.prefix(12))")
                                    .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                                Text(Date(timeIntervalSince1970: Double(item.stored_at)/1000), style: .date)
                                    .font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Color.nexusTextSecondary)
                        }
                        .frame(minHeight: 44)
                    }.buttonStyle(NexusPressStyle())
                }
            }
            Button("刷新图片列表") { Task { await load() } }.disabled(loading)
        }
        .nexusGroupedList()
        .navigationTitle("工程图片资产")
        .task { await load() }
        .sheet(item: $selected) { item in
            NexusProjectImagePreview(model: model, projectID: projectID, item: item)
        }
        .onChange(of: model.authenticated) { signedIn in
            if !signedIn { assets = []; selected = nil; loaded = false }
        }
        .onChange(of: model.locked) { locked in
            if locked { assets = []; selected = nil; loaded = false }
            else { Task { await load() } }
        }
    }
    @MainActor private func load() async {
        guard !loading, model.authenticated, !model.locked,
              !projectID.isEmpty, let encoded = projectImageQuery(projectID) else { return }
        loading = true; loaded = false; error = nil
        defer { loading = false }
        do {
            let value = try await model.client.decode(ProjectImageListReply.self, path: "api/project-images/v1?project_id=" + encoded)
            guard !Task.isCancelled, model.authenticated, !model.locked else { return }
            guard value.assets.count <= 512,
                  value.assets.allSatisfy({ $0.valid(for: projectID) }),
                  Set(value.assets.map(\.id)).count == value.assets.count else {
                assets = []; error = "服务器返回的工程图片身份或摘要字段不符合预期，未显示。"; return
            }
            assets = value.assets; loaded = true
        } catch {
            assets = []
            if let api = error as? APIError, api.statusCode == 401 { model.handleUnauthorized() }
            self.error = (error as? APIError)?.statusCode == 404 ? "当前服务器未提供该工程的图片资产接口，或工程不存在。" : "无法确认该工程的图片列表。"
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
                        Button { exporting = true } label: {
                            Label("下载原图到文件", systemImage: "arrow.down.circle")
                                .frame(minHeight: 44)
                        }.buttonStyle(.borderedProminent)
                    } else if !loading {
                        Button("重新读取原图") { Task { await load() } }
                    }
                }.padding(NexusSpace.md)
            }
            .navigationTitle(item.name)
            .toolbar { ToolbarItem(placement: .primaryAction) { Button("关闭") { dismiss() } } }
            .task { await load() }
            .fileExporter(isPresented: $exporting, document: bytes.map(ProjectImageDocument.init(bytes:)),
                          contentType: .png, defaultFilename: item.name) { result in
                if case .failure(let err) = result { error = err.localizedDescription }
            }
            .onDisappear { bytes = nil }
            .onChange(of: model.locked) { locked in if locked { bytes = nil; exporting = false; dismiss() } }
            .onChange(of: model.authenticated) { signedIn in if !signedIn { bytes = nil; exporting = false; dismiss() } }
        }
    }
    @MainActor private func load() async {
        guard !loading, item.valid(for: projectID), model.authenticated, !model.locked,
              let project = projectImageQuery(projectID), let asset = projectImageQuery(item.asset_id) else { return }
        loading = true; error = nil; bytes = nil
        defer { loading = false }
        do {
            let (data, response) = try await model.client.raw("api/project-images/v1/content?project_id=" + project + "&asset_id=" + asset)
            guard response.mimeType?.lowercased() == "image/png", item.matches(data),
                  nexusImageFromData(data) != nil else {
                error = "原图类型、长度、尺寸或 SHA-256 未通过校验，未显示或下载。"; return
            }
            guard !Task.isCancelled, model.authenticated, !model.locked else { return }
            bytes = data
        } catch {
            if let api = error as? APIError, api.statusCode == 401 { model.handleUnauthorized() }
            self.error = "未取得完整原图；请重新读取，不会使用占位图片冒充。"
        }
    }
}
