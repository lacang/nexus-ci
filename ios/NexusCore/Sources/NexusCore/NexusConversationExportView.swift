import SwiftUI
import UniformTypeIdentifiers

struct NexusConversationFile: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let bytes: Data
    init(_ bytes:Data) { self.bytes = bytes }
    init(configuration:ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, data.count <= NexusConversationExport.limit
        else { throw CocoaError(.fileReadCorruptFile) }
        bytes = data
    }
    func fileWrapper(configuration:WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents:bytes)
    }
}

struct NexusConversationExportView: View {
    let messages: [ChatMessage]
    let permitted: Bool
    let authorization: () -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var includeImages = false
    @State private var exporting = false
    @State private var working = false
    @State private var generation = UUID()
    @State private var file: NexusConversationFile?
    @State private var notice: String?

    private var localCount:Int { messages.reduce(0) { $0 + $1.localImages.count } }
    private var remoteCount:Int { messages.reduce(0) { $0 + $1.attachments.count } }
    var body: some View {
        NavigationStack {
            Form {
                if permitted {
                    Section("导出范围") {
                        Text("已读取消息：\(messages.count)")
                        Text("本机图片：\(localCount)")
                        Text("服务器附件：\(remoteCount)（仅含文件信息）")
                        if localCount > 0 { Toggle("附上本机已保留的图片数据",isOn:$includeImages).disabled(working) }
                    }
                    Section {
                        Button(working ? "正在准备…" : "选择保存位置") { prepare() }
                            .disabled(working || messages.isEmpty)
                        if let notice { Text(notice).font(.caption).foregroundStyle(.secondary) }
                    } footer: {
                        Text("JSON 文件含消息正文、角色、时间及已有模型字段。不会导出草稿、服务器路径、下载链接或未读取内容。文件不加密，请选可信位置。")
                    }
                } else { Text("当前会话已切换或不允许导出。") }
            }
            .nexusNavigationSurface().navigationTitle("导出本机会话")
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("关闭") { dismiss() } } }
            .fileExporter(isPresented:$exporting, document:file, contentType:.json, defaultFilename:"天枢会话") { result in
                file = nil
                guard permitted else { return }
                switch result {
                case .success: notice = "文件已保存。"
                case .failure(let error):
                    let nserror = error as NSError
                    notice = nserror.domain == NSCocoaErrorDomain && nserror.code == NSUserCancelledError ? nil : "未保存文件，请重试。"
                }
            }
            .onChange(of:permitted) { allowed in if !allowed { invalidate(); dismiss() } }
            .onDisappear { if !exporting { invalidate() } }
        }
    }
    private func invalidate() { generation = UUID(); exporting = false; working = false; file = nil; notice = nil }
    private func prepare() {
        guard permitted, authorization(), !working else { return }
        let token = UUID(); generation = token; notice = nil; working = true
        do {
            let snapshot = try NexusConversationExport.snapshot(messages, images:includeImages)
            Task { @MainActor in
                do {
                    let bytes = try await Task.detached(priority:.utility) { try snapshot.encoded() }.value
                    guard generation == token, permitted, authorization() else { return }
                    file = NexusConversationFile(bytes); working = false; exporting = true
                } catch {
                    guard generation == token, permitted, authorization() else { return }
                    working = false; notice = "文件过大或无法编码。请先关闭图片导出。"
                }
            }
        } catch { working = false; notice = "内容超出本机导出上限（16 MB）；可关闭图片或选择较短会话。" }
    }
}
