import SwiftUI
import UniformTypeIdentifiers
import NexusDesignTokens

// MARK: - 选中项
struct SelectedAttachment: Identifiable {
    let item: AttachmentItem
    let agent: String
    let sid: String
    var id: String { "\(agent):\(sid):\(item.id)" }
}

struct SelectedDeliverable: Identifiable {
    let id = UUID()
    let name: String
    let type: String
    let text: String
    let url: String?
    init(name: String, type: String = "", text: String = "", url: String? = nil) {
        self.name = name; self.type = type; self.text = text; self.url = url
    }
}

private struct FileContentWrapper: Identifiable {
    let id = UUID()
    let content: FileContent
}

private struct DownloadedFile: Identifiable {
    let id = UUID()
    let url: URL
    let name: String
}

// MARK: - 口令解锁
struct UnlockSheet: View {
    @ObservedObject var model: AppModel
    let onUnlocked: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SecureField(CoreL10n.string("访问口令"), text: $password)
                        .onSubmit { submit() }
                    if let error {
                        Text(error).font(NexusFont.footnote).foregroundStyle(Color.nexusDanger)
                    }
                } header: {
                    Text(CoreL10n.string("敏感操作解锁"))
                } footer: {
                    Text(CoreL10n.string("高风险设备/运维操作需要口令二次确认，解锁 10 分钟内有效，操作写入审计。口令不会保存在客户端。"))
                }
                .listRowBackground(Color.clear)
                Section {
                    Button {
                        submit()
                    } label: {
                        HStack {
                            if busy { ProgressView().controlSize(.small) }
                            Text(CoreL10n.string("确认解锁"))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, NexusSpace.sm)
                        .foregroundStyle(Color.chatPaper)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.nexusAccent))
                    }
                    .buttonStyle(.plain)
                    .disabled(busy || password.isEmpty)
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(NexusBackdrop())
            .navigationTitle(CoreL10n.string("口令确认"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(CoreL10n.string("取消")) { dismiss() } }
            }
        }
    }

    private func submit() {
        guard !busy, !password.isEmpty else { return }
        busy = true
        let pw = password
        Task {
            let err = await model.unlockSensitive(password: pw)
            busy = false
            password = ""
            if let err { error = err } else {
                error = nil
                dismiss()
                onUnlocked()
            }
        }
    }
}

// MARK: - 附件预览
struct AttachmentPreviewSheet: View {
    @ObservedObject var model: AppModel
    let selection: SelectedAttachment
    @Environment(\.dismiss) private var dismiss
    @State private var preview: AttachmentPreview?
    @State private var imageData: Data?
    @State private var error: String?
    @State private var loading = true
    @State private var deleting = false

    var body: some View {
        NavigationStack {
            List {
                if loading {
                    LoadingRow(CoreL10n.string("正在加载附件…"))
                }
                if let error { ErrorBanner(error) }
                if let pv = preview {
                    Section {
                        KeyValueRow(CoreL10n.string("类型"), pv.media_type ?? CoreL10n.string("未获取到"))
                        KeyValueRow(CoreL10n.string("大小"), nexusBytes(pv.size.map { Double($0) }))
                        if pv.truncated == true {
                            Text(CoreL10n.string("内容较大，仅预览前 256KB")).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                        }
                    }
                    .listRowBackground(Color.clear)
                    Section(CoreL10n.string("预览")) {
                        previewBody(pv)
                    }
                    .listRowBackground(Color.clear)
                    Section {
                        if let text = pv.text, !text.isEmpty {
                            Button(CoreL10n.string("复制文本")) { NexusPlatform.copy(text) }
                        }
                        Button(CoreL10n.string("删除附件"), role: .destructive) { deleting = true }
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .navigationTitle(preview?.name ?? selection.item.name ?? CoreL10n.string("附件预览"))
            .toolbar {
                ToolbarItem(placement: .primaryAction) { Button(CoreL10n.string("关闭")) { dismiss() } }
            }
            .task { await load() }
            .alert(CoreL10n.string("删除这个附件？"), isPresented: $deleting) {
                Button(CoreL10n.string("取消"), role: .cancel) {}
                Button(CoreL10n.string("删除"), role: .destructive) {
                    Task {
                        let err = await model.deleteAttachment(agent: selection.agent, sid: selection.sid, id: selection.item.id)
                        if let err { self.error = err } else { dismiss() }
                    }
                }
            } message: { Text(CoreL10n.string("删除后不可恢复")) }
        }
    }

    @ViewBuilder
    private func previewBody(_ pv: AttachmentPreview) -> some View {
        switch pv.kind {
        case "image":
            if let data = imageData, let img = nexusImageFromData(data) {
                img.resizable().scaledToFit().frame(maxWidth: .infinity)
            } else {
                Text(CoreL10n.string("图片预览加载失败")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            }
        case "markdown":
            MarkdownText(pv.text ?? "")
        case "json":
            ScrollView(.horizontal, showsIndicators: false) {
                Text(prettyJSON(pv.text ?? ""))
                    .font(NexusFont.monoSmall)
                    .textSelection(.enabled)
                    .padding(NexusSpace.md)
            }
            .background(Color.nexusCodeBackground)
            .clipShape(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous))
        case "text":
            ScrollView(.horizontal, showsIndicators: false) {
                Text(pv.text ?? "")
                    .font(NexusFont.monoSmall)
                    .textSelection(.enabled)
                    .padding(NexusSpace.md)
            }
            .background(Color.nexusCodeBackground)
            .clipShape(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous))
        default:
            Text(pv.note ?? CoreL10n.string("此类型不支持在线预览，请下载查看"))
                .font(NexusFont.footnote)
                .foregroundStyle(Color.nexusTextSecondary)
        }
    }

    private func load() async {
        defer { loading = false }
        do {
            let pv = try await model.attachmentPreview(agent: selection.agent, sid: selection.sid, id: selection.item.id)
            preview = pv
            if pv.kind == "image" {
                imageData = try? await model.attachmentData(agent: selection.agent, sid: selection.sid, id: selection.item.id, inline: true)
            }
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

// MARK: - 交付物预览
struct DeliverablePreviewSheet: View {
    let selection: SelectedDeliverable
    @Environment(\.dismiss) private var dismiss
    private var lowerName: String { selection.name.lowercased() }
    private var lowerType: String { selection.type.lowercased() }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    KeyValueRow(CoreL10n.string("类型"), selection.type.isEmpty ? CoreL10n.string("未获取到") : selection.type, missingIfEmpty: false)
                    if let url = selection.url, !url.isEmpty {
                        Button {
                            if let u = URL(string: url) { NexusPlatform.openExternal(u) }
                        } label: {
                            Label(CoreL10n.string("打开链接"), systemImage: "arrow.up.right.square")
                        }
                        CopyablePathRow(label: CoreL10n.string("链接"), path: url)
                    }
                }
                .listRowBackground(Color.clear)
                Section(CoreL10n.string("内容")) {
                    if selection.text.isEmpty {
                        Text(CoreL10n.string("未获取到文本内容")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                    } else if lowerType == "json" || lowerName.hasSuffix(".json") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(prettyJSON(selection.text))
                                .font(NexusFont.monoSmall)
                                .textSelection(.enabled)
                                .padding(NexusSpace.md)
                        }
                        .background(Color.nexusCodeBackground)
                        .clipShape(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous))
                    } else if lowerType == "text" || lowerName.hasSuffix(".txt") || lowerName.hasSuffix(".log") || lowerName.hasSuffix(".csv") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(selection.text)
                                .font(NexusFont.monoSmall)
                                .textSelection(.enabled)
                                .padding(NexusSpace.md)
                        }
                        .background(Color.nexusCodeBackground)
                        .clipShape(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous))
                    } else {
                        MarkdownText(selection.text)
                    }
                }
                .listRowBackground(Color.clear)
                if !selection.text.isEmpty {
                    Section {
                        Button(CoreL10n.string("复制文本")) { NexusPlatform.copy(selection.text) }
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .navigationTitle(selection.name.isEmpty ? CoreL10n.string("交付物预览") : selection.name)
            .toolbar { ToolbarItem(placement: .primaryAction) { Button(CoreL10n.string("关闭")) { dismiss() } } }
        }
    }
}

func prettyJSON(_ text: String) -> String {
    guard let data = text.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data),
          let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
          let out = String(data: pretty, encoding: .utf8) else { return text }
    return out
}

// MARK: - 目标解析
struct TargetResolverView: View {
    @ObservedObject var model: AppModel
    let target: NexusTarget
    @Environment(\.dismiss) private var dismiss

    private var title: String {
        switch target.type {
        case "device": return deviceTitle(target.id)
        case "project": return CoreL10n.string("工程详情")
        case "task": return CoreL10n.string("任务详情")
        case "message", "notification": return CoreL10n.string("消息")
        default: return CoreL10n.string("目标")
        }
    }

    private var taskDetailBody: some View {
        let resolved = nexusResolveTaskTarget(target)
        return TaskDetailV2View(model: model, agent: resolved.agent, taskId: resolved.id)
    }

    var body: some View {
        NavigationStack {
            Group {
                switch target.type {
                case "device":
                    DevicePanelView(model: model, deviceId: target.id)
                case "project":
                    ProjectDetailV2View(model: model, projectId: target.id)
                case "task":
                    taskDetailBody
                case "message", "notification":
                    NotificationDetailView(model: model, notificationId: target.id)
                case "session", "chat":
                    NexusGlassEmptyState(
                        systemImage: "bubble.left",
                        title: CoreL10n.string("会话目标"),
                        message: CoreL10n.string("点击下方按钮切换到对话页并打开该会话。"),
                        actionTitle: CoreL10n.string("在对话中打开"),
                        action: {
                            dismiss()
                            Task { await model.openSessionTarget(target) }
                        }
                    )
                    .padding(NexusSpace.lg)
                default:
                    List {
                        KeyValueRow(CoreL10n.string("类型"), target.type)
                        KeyValueRow(CoreL10n.string("标识"), target.id)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(NexusBackdrop())
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .primaryAction) { Button(CoreL10n.string("关闭")) { dismiss() } }
            }
        }
    }
}

private func deviceTitle(_ id: String) -> String {
    switch id {
    case "server": return CoreL10n.string("云服务器")
    case "mac": return "Mac"
    case "zero": return CoreL10n.string("天枢 Zero")
    case "mitv": return "MiTV"
    case "c152": return "C152"
    case "p4x": return "P4X"
    default: return id
    }
}

struct NotificationDetailView: View {
    @ObservedObject var model: AppModel
    let notificationId: String
    @Environment(\.dismiss) private var dismiss

    private var item: NotifItem? { model.notifications.first { $0.id == notificationId } }

    var body: some View {
        List {
            if let n = item {
                Section(CoreL10n.string("消息")) {
                    KeyValueRow(CoreL10n.string("标题"), n.title)
                    KeyValueRow(CoreL10n.string("内容"), n.detail)
                    KeyValueRow(CoreL10n.string("来源"), model.agentName(n.agent ?? ""))
                    KeyValueRow(CoreL10n.string("类型"), n.kind)
                    KeyValueRow(CoreL10n.string("时间"), nexusTimeAgo(n.time))
                    KeyValueRow(CoreL10n.string("状态"), n.unread == true ? CoreL10n.string("未读") : CoreL10n.string("已读"), missingIfEmpty: false)
                }
                .listRowBackground(Color.clear)
                Section {
                    if n.unread == true {
                        Button(CoreL10n.string("标记已读")) { Task { await model.markRead(n.id) } }
                    }
                    if let target = nexusTargetForNotification(n), target.type != "message" {
                        Button(CoreL10n.string("打开关联目标")) {
                            dismiss()
                            model.openTarget(target)
                        }
                    } else {
                        Text(CoreL10n.string("此消息没有可跳转目标")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                    }
                }
                .listRowBackground(Color.clear)
            } else {
                EmptyStateView(CoreL10n.string("未找到消息"), systemImage: "bell.slash", description: CoreL10n.string("消息可能已被清理或尚未刷新。"))
            }
        }
        .navigationTitle(CoreL10n.string("消息"))
        .task {
            if item == nil { await model.refreshNotifications() }
        }
    }
}

// MARK: - 文件浏览
enum FileBrowserMode {
    case dshServer
    case macAgent
    case macDevice

    var title: String {
        switch self {
        case .dshServer: return CoreL10n.string("本机 DSH 文件")
        case .macAgent: return CoreL10n.string("Mac 工作台文件")
        case .macDevice: return CoreL10n.string("Mac 文件")
        }
    }
    func dirPath(_ encoded: String) -> String {
        switch self {
        case .dshServer: return "api/dsh-server/directories?path=\(encoded)"
        case .macAgent: return "api/dsh-mac/directories?path=\(encoded)"
        case .macDevice: return "api/devices/mac/directories?path=\(encoded)"
        }
    }
    func filePath(_ encoded: String) -> String {
        switch self {
        case .dshServer: return "api/dsh-server/files?path=\(encoded)"
        case .macAgent: return "api/dsh-mac/files?path=\(encoded)"
        case .macDevice: return "api/devices/mac/files?path=\(encoded)"
        }
    }
    var uploadPath: String? {
        switch self {
        case .dshServer: return nil
        case .macAgent: return "api/dsh-mac/files/upload"
        case .macDevice: return "api/devices/mac/files/upload"
        }
    }
    func downloadPath(_ encoded: String) -> String? {
        switch self {
        case .dshServer: return nil
        case .macAgent: return "api/dsh-mac/files/download?path=\(encoded)"
        case .macDevice: return "api/devices/mac/files/download?path=\(encoded)"
        }
    }
}

struct FileBrowserView: View {
    @ObservedObject var model: AppModel
    let mode: FileBrowserMode
    @State private var path: String
    @State private var listing: DirectoryListing?
    @State private var error: String?
    @State private var loading = false
    @State private var selectedFile: FileContentWrapper?
    @State private var showUploadPicker = false
    @State private var uploadMessage: String?
    @State private var uploadError: String?
    @State private var downloaded: DownloadedFile?
    @State private var pathInput = ""

    private var trimmedPathInput: String {
        pathInput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    init(model: AppModel, mode: FileBrowserMode, initialPath: String) {
        self.model = model
        self.mode = mode
        _path = State(initialValue: initialPath.isEmpty ? "/" : initialPath)
        _pathInput = State(initialValue: initialPath.isEmpty ? "/" : initialPath)
    }

    var body: some View {
        List {
            Section {
                HStack {
                    TextField(CoreL10n.string("路径"), text: $pathInput)
                        .font(NexusFont.monoSmall)
                        .autocorrectionDisabled()
                        .onSubmit {
                            if !trimmedPathInput.isEmpty { navigate(pathInput) }
                        }
                        .help(CoreL10n.string("请输入路径"))
                    Button(CoreL10n.string("前往")) { navigate(pathInput) }
                        .font(NexusFont.caption)
                        .disabled(trimmedPathInput.isEmpty)
                        .help(CoreL10n.string("请输入路径"))
                }
                if let parent = listing?.parent, !parent.isEmpty {
                    Button {
                        navigate(parent)
                    } label: {
                        Label(CoreL10n.string("上一级"), systemImage: "arrow.up")
                    }
                }
                if let error { ErrorBanner(error) { Task { await load() } } }
                if let uploadMessage {
                    Text(uploadMessage).font(NexusFont.footnote).foregroundStyle(Color.nexusSuccess)
                }
                if let uploadError { ErrorBanner(uploadError) }
            } header: {
                Text(CoreL10n.string("当前目录"))
            } footer: {
                Text(path).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
            }
            .listRowBackground(Color.clear)
            if loading && listing == nil {
                Section { LoadingRow(CoreL10n.string("正在读取目录…")) }
                .listRowBackground(Color.clear)
            }
            if let listing {
                let dirs = listing.dirs ?? []
                let files = listing.files ?? []
                if dirs.isEmpty && files.isEmpty {
                    Section {
                        EmptyStateView(CoreL10n.string("空目录"), systemImage: "folder", description: CoreL10n.string("当前目录没有可展示的文件。"))
                    }
                    .listRowBackground(Color.clear)
                }
                if !dirs.isEmpty {
                    Section(CoreL10n.string("目录")) {
                        ForEach(dirs) { d in
                            Button {
                                if let p = d.path { navigate(p) }
                            } label: {
                                HStack {
                                    Image(systemName: "folder.fill").foregroundStyle(Color.nexusAccent)
                                    Text(d.name ?? d.path ?? CoreL10n.string("目录")).font(NexusFont.body).foregroundStyle(Color.nexusTextPrimary)
                                    Spacer()
                                    RowChevron()
                                }
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }
                if !files.isEmpty {
                    Section(CoreL10n.string("文件")) {
                        ForEach(files) { f in
                            HStack(spacing: NexusSpace.sm) {
                                Button {
                                    Task { await openFile(f) }
                                } label: {
                                    HStack {
                                        Image(systemName: "doc.text").foregroundStyle(Color.nexusTextSecondary)
                                        VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                            Text(f.name ?? f.path ?? CoreL10n.string("文件")).font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                            Text(CoreL10n.format("fmt.middleDotPair", String(describing: nexusBytes(f.size.map { Double($0) })), String(describing: nexusTimeAgo(f.mtime_ms)))).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                                        }
                                        Spacer()
                                    }
                                }
                                if mode.downloadPath("") != nil {
                                    Button {
                                        Task { await downloadFile(f) }
                                    } label: {
                                        Image(systemName: "arrow.down.circle")
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel(CoreL10n.string("下载"))
                                }
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
        }
        .navigationTitle(mode.title)
        .toolbar {
            if mode.uploadPath != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button { showUploadPicker = true } label: { Label(CoreL10n.string("上传"), systemImage: "square.and.arrow.up") }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
            }
        }
        .task(id: path) { await load() }
        .refreshable { await load() }
        .fileImporter(isPresented: $showUploadPicker, allowedContentTypes: [.item]) { result in
            Task { await handleUpload(result) }
        }
        .sheet(item: $selectedFile) { wrapper in
            NavigationStack {
                FileContentView(content: wrapper.content)
                    .toolbar { ToolbarItem(placement: .primaryAction) { Button(CoreL10n.string("关闭")) { selectedFile = nil } } }
            }
        }
        .sheet(item: $downloaded) { file in
            NavigationStack {
                List {
                    Section(CoreL10n.string("已下载到本机临时目录")) {
                        KeyValueRow(CoreL10n.string("文件名"), file.name)
                        CopyablePathRow(label: CoreL10n.string("本机路径"), path: file.url.path)
                    }
                    .listRowBackground(Color.clear)
                    Section {
                        ShareLink(item: file.url)
                    }
                    .listRowBackground(Color.clear)
                }
                .navigationTitle(CoreL10n.string("下载完成"))
                .toolbar { ToolbarItem(placement: .primaryAction) { Button(CoreL10n.string("关闭")) { downloaded = nil } } }
            }
        }
        .onAppear { pathInput = path }
    }

    private func navigate(_ newPath: String) {
        let t = newPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        pathInput = t
        if t == path { Task { await load() } } else { path = t }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        error = nil
        do {
            let (data, _) = try await model.client.raw(mode.dirPath(nexusQueryEncode(path)))
            listing = try JSONDecoder().decode(DirectoryListing.self, from: data)
            if let p = listing?.path, !p.isEmpty { pathInput = p }
        } catch let err {
            self.error = (err as? LocalizedError)?.errorDescription ?? err.localizedDescription
            listing = nil
        }
    }

    private func openFile(_ f: DirEntry) async {
        guard let p = f.path, !p.isEmpty else { return }
        do {
            let (data, _) = try await model.client.raw(mode.filePath(nexusQueryEncode(p)))
            let content = try JSONDecoder().decode(FileContent.self, from: data)
            selectedFile = FileContentWrapper(content: content)
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func downloadFile(_ f: DirEntry) async {
        guard let p = f.path, let endpoint = mode.downloadPath(nexusQueryEncode(p)) else { return }
        do {
            let (bytes, _) = try await model.client.raw(endpoint)
            let safeName = (f.name ?? "file").replacingOccurrences(of: "/", with: "_")
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-download-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(safeName)
            try bytes.write(to: url)
            downloaded = DownloadedFile(url: url, name: safeName)
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func handleUpload(_ result: Result<URL, Error>) async {
        uploadMessage = nil
        uploadError = nil
        guard let endpoint = mode.uploadPath else { return }
        switch result {
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value else { uploadError = CoreL10n.string("文件读取失败"); return }
            let payload: [String: Any] = ["name": url.lastPathComponent, "content_base64": data.base64EncodedString()]
            do {
                guard let body = model.jsonBody(payload) else { uploadError = CoreL10n.string("请求构造失败"); return }
                let (respData, _) = try await model.client.raw(endpoint, method: "POST", body: body)
                let r = try JSONDecoder().decode(UploadResponse.self, from: respData)
                uploadMessage = CoreL10n.format("已上传：%@（%@）", String(describing: r.path ?? url.lastPathComponent), String(describing: nexusBytes(Double(r.size ?? data.count))))
                await load()
            } catch {
                uploadError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        case .failure(let err):
            uploadError = err.localizedDescription
        }
    }
}

struct FileContentView: View {
    let content: FileContent
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                KeyValueRow(CoreL10n.string("路径"), content.path)
                KeyValueRow(CoreL10n.string("大小"), nexusBytes(content.size.map { Double($0) }))
                KeyValueRow(CoreL10n.string("类型"), content.mime)
                if content.truncated == true {
                    Text(CoreL10n.string("文件较大，仅展示截断内容")).font(NexusFont.caption2).foregroundStyle(Color.nexusWarning)
                }
            }
            .listRowBackground(Color.clear)
            Section(CoreL10n.string("内容")) {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(content.content ?? "")
                        .font(NexusFont.monoSmall)
                        .textSelection(.enabled)
                        .padding(NexusSpace.md)
                }
                .background(Color.nexusCodeBackground)
                .clipShape(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous))
            }
            .listRowBackground(Color.clear)
            Section {
                Button(CoreL10n.string("复制全文")) { NexusPlatform.copy(content.content ?? "") }
            }
            .listRowBackground(Color.clear)
        }
        .navigationTitle(content.name ?? CoreL10n.string("文件"))
    }
}
