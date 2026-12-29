import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

// MARK: - 选中项
struct SelectedAttachment: Identifiable {
    let item: AttachmentItem
    let agent: String
    let sid: String
    var loginScope: String? = nil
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
            Form {
                Section {
                    SecureField("访问口令", text: $password)
                        .onSubmit { submit() }
                    if let error {
                        Text(error).font(NexusFont.footnote).foregroundStyle(Color.nexusDanger)
                    }
                } header: {
                    Text("敏感操作解锁")
                } footer: {
                    Text("高风险设备/运维操作需要口令二次确认，解锁 10 分钟内有效，操作写入审计。口令不会保存在客户端。")
                }
                Section {
                    Button {
                        submit()
                    } label: {
                        HStack {
                            if busy { ProgressView().controlSize(.small) }
                            Text("确认解锁")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(busy || password.isEmpty)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("口令确认")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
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
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    let selection: SelectedAttachment
    @Environment(\.dismiss) private var dismiss
    @State private var preview: AttachmentPreview?
    @State private var imageData: Data?
    @State private var error: String?
    @State private var loading = true
    @State private var deleting = false
    @State private var showImage = false
    @State private var downloading = false
    @State private var exported: URL?
    @State private var exportDirectory: URL?
    @State private var player: AVAudioPlayer?
    @State private var playingAudio = false
    @State private var checkingAudio = false
    @State private var playbackTask: Task<Void, Never>?
    @State private var audioGeneration = UUID()
    @Environment(\.scenePhase) private var scenePhase

    private var permitted: Bool {
        model.authenticated && !model.locked &&
        (selection.loginScope == nil || selection.loginScope == NexusTaskEventCursor.scope(server:model.serverURL,cookie:model.cookie)) &&
        model.chatPrivacyPermits(selection.agent, selection.sid)
    }
    var body: some View {
        NavigationStack {
            Group {
                if permitted { allowedBody }
                else if let key = model.chatPrivacyKey(selection.agent, selection.sid) {
                    NexusChatPrivacyGate(key: key) { Task { await load() } }
                        .toolbar { ToolbarItem(placement: .primaryAction) { Button("关闭") { dismiss() } } }
                } else { Button("关闭") { dismiss() } }
            }
            .onChange(of: scenePhase) { phase in if phase == .background { stopPlayback() } }
            .onChange(of: permitted) { allowed in
                if !allowed {
                    showImage = false; deleting = false
                    preview = nil; imageData = nil; error = nil
                    if let exportDirectory { try? FileManager.default.removeItem(at: exportDirectory) }
                    exported = nil; exportDirectory = nil
                    stopPlayback()
                }
            }
        }
    }
    private var allowedBody: some View {
            List {
                if loading {
                    LoadingRow("正在加载附件…")
                }
                if let error { ErrorBanner(error) }
                if let pv = preview {
                    Section {
                        KeyValueRow("类型", pv.media_type ?? "未获取到")
                        KeyValueRow("大小", nexusBytes(pv.size.map { Double($0) }))
                        if pv.truncated == true {
                            Text("内容较大，仅预览前 256KB").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                        }
                    }
                    Section("预览") {
                        previewBody(pv)
                    }
                    Section {
                        if let text = pv.text, !text.isEmpty {
                            Button("复制文本") { NexusPlatform.copy(text) }.buttonStyle(NexusPressStyle(hapticOnPress:false))
                        }
                        if let exported {
                            ShareLink(item: exported) { Label("保存或分享文件", systemImage: "square.and.arrow.up") }
                        } else {
                            Button { Task { await prepareDownload() } } label: {
                                if downloading { LoadingRow("正在下载文件…") }
                                else { Label("下载文件", systemImage: "arrow.down.circle") }
                            }.disabled(downloading)
                        }
                        Button("删除附件", role: .destructive) { deleting = true }
                    }
                }
            }
            .navigationTitle(preview?.name ?? selection.item.name ?? "附件预览")
            .toolbar {
                ToolbarItem(placement: .primaryAction) { Button("关闭") { dismiss() } }
            }
            .task { await load() }
            .sheet(isPresented: $showImage) {
                if permitted, let data = imageData, let image = nexusImageFromData(data) { NexusZoomImage(image: image) }
            }
            .onDisappear {
                if let exportDirectory { try? FileManager.default.removeItem(at: exportDirectory) }
                exported = nil; exportDirectory = nil
                stopPlayback()
            }
            .alert("删除这个附件？", isPresented: $deleting) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    Task {
                        let err = await model.deleteAttachment(agent: selection.agent, sid: selection.sid, id: selection.item.id)
                        if let err { self.error = err } else { dismiss() }
                    }
                }
            } message: { Text("删除后不可恢复") }
    }

    @ViewBuilder
    private func previewBody(_ pv: AttachmentPreview) -> some View {
        switch pv.kind {
        case "image":
            if let data = imageData, let img = nexusImageFromData(data) {
                Button { showImage = true } label: {
                    VStack(alignment: .leading, spacing: NexusSpace.sm) {
                        img.resizable().scaledToFit().frame(maxWidth: .infinity)
                        Label("查看原图", systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(NexusPressStyle())
            } else {
                Text("图片预览加载失败").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
            }
        case "audio":
            VStack(alignment: .leading, spacing: NexusSpace.sm) {
                Text("原始录音").font(NexusFont.headline)
                Text("本机试听，不代表模型已理解这段录音。").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                Button {
                    if checkingAudio || playingAudio { stopPlayback() }
                    else { preparePlayback(pv) }
                } label: {
                    Label(checkingAudio ? "取消加载" : playingAudio ? "停止试听" : "播放录音",
                          systemImage: (playingAudio || checkingAudio) ? "stop.circle" : "play.circle")
                        .frame(minHeight: NexusRadius.control).contentShape(Rectangle())
                }.buttonStyle(NexusPressStyle()).accessibilityIdentifier("attachment.audio.play")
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
            Text(pv.note ?? "此类型不支持在线预览，请下载查看")
                .font(NexusFont.footnote)
                .foregroundStyle(Color.nexusTextSecondary)
        }
    }

    private func stopPlayback() {
        let previous = audioGeneration
        audioGeneration = UUID()
        playbackTask?.cancel()
        playbackTask = nil
        player?.stop(); player = nil; checkingAudio = false; playingAudio = false
        #if os(iOS)
        NexusAudioLease.release(previous)
        #endif
    }
    private func preparePlayback(_ pv: AttachmentPreview) {
        guard permitted, let size = pv.size, size > 0, size <= 10_000_000 else {
            error = "无法确认录音大小，或文件超过 10 MB。"; return
        }
        stopPlayback()
        let generation = audioGeneration
        checkingAudio = true; error = nil
        playbackTask = Task {
            defer {
                #if os(iOS)
                NexusAudioLease.release(generation)
                #endif
                if audioGeneration == generation { checkingAudio = false; playingAudio = false; player = nil; playbackTask = nil }
            }
            do {
                let data = try await model.attachmentData(agent: selection.agent, sid: selection.sid, id: selection.item.id, inline: true)
                guard !Task.isCancelled, audioGeneration == generation, permitted else { return }
                guard data.count > 0 && data.count <= 10_000_000 else { self.error = "录音大小超限。"; return }
                #if os(iOS)
                guard NexusAudioLease.claim(generation) else { self.error = "其他录音或通话正在使用音频，请先停止。"; return }
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [])
                try AVAudioSession.sharedInstance().setActive(true)
                #endif
                let audio = try AVAudioPlayer(data: data)
                audio.prepareToPlay()
                guard audio.play() else { self.error = "无法播放录音。"; return }
                player = audio; checkingAudio = false; playingAudio = true
                while !Task.isCancelled && audio.isPlaying && permitted {
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    if audioGeneration != generation { audio.stop(); return }
                }
                audio.stop()
            } catch {
                if !Task.isCancelled && audioGeneration == generation { self.error = error.localizedDescription }
            }
        }
    }

    private func prepareDownload() async {
        guard permitted else { return }
        guard !downloading else { return }
        downloading = true; error = nil
        defer { downloading = false }
        do {
            let data = try await model.attachmentData(agent: selection.agent, sid: selection.sid, id: selection.item.id, inline: false)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            exportDirectory = folder
            let candidate = ((preview?.name ?? selection.item.name ?? "附件") as NSString).lastPathComponent
            let fileName = ["", ".", "..", "/"].contains(candidate) ? "附件" : candidate
            let url = folder.appendingPathComponent(fileName)
            do { try data.write(to: url, options: .atomic) }
            catch { try? FileManager.default.removeItem(at: folder); exportDirectory = nil; throw error }
            exported = url; Haptics.success()
        } catch { self.error = error.localizedDescription }
    }

    private func load() async {
        guard permitted else { return }
        defer { loading = false }
        do {
            let pv = try await model.attachmentPreview(agent: selection.agent, sid: selection.sid, id: selection.item.id)
            guard permitted else { return }
            preview = pv
            if pv.kind == "image" {
                imageData = try? await model.attachmentData(agent: selection.agent, sid: selection.sid, id: selection.item.id, inline: true)
            }
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

struct NexusZoomImage: View {
    let image: Image
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1
    private var scale: CGFloat { min(4, max(1, zoom * pinch)) }
    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView([.horizontal, .vertical], showsIndicators: true) {
                    image.resizable().scaledToFit()
                        .frame(width: geo.size.width * scale, height: geo.size.height * scale)
                        .gesture(MagnificationGesture().updating($pinch) { value, state, _ in state = value }
                            .onEnded { value in zoom = min(4, max(1, zoom * value)) })
                        .onTapGesture(count: 2) { zoom = zoom > 1 ? 1 : 2; Haptics.tick() }
                }
            }.background(Color.nexusBackground)
                .navigationTitle("图片预览")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) {
                        Button { zoom = zoom >= 3 ? 1 : zoom + 1; Haptics.tick() } label: { Label(String(format: "%.0f×", zoom), systemImage: "plus.magnifyingglass") }
                        .accessibilityLabel("放大图片")
                    }
                }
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
                    KeyValueRow("类型", selection.type.isEmpty ? "未获取到" : selection.type, missingIfEmpty: false)
                    if let url = selection.url, !url.isEmpty {
                        NexusEvidenceLink(raw:url)
                        CopyablePathRow(label: "链接", path: url)
                    }
                }
                Section("内容") {
                    if selection.text.isEmpty {
                        Text("未获取到文本内容").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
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
                if !selection.text.isEmpty {
                    Section {
                        Button("复制文本") { NexusPlatform.copy(selection.text) }.buttonStyle(NexusPressStyle(hapticOnPress:false))
                    }
                }
            }
            .navigationTitle(selection.name.isEmpty ? "交付物预览" : selection.name)
            .toolbar { ToolbarItem(placement: .primaryAction) { Button("关闭") { dismiss() } } }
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
        case "project": return "工程详情"
        case "task": return "任务详情"
        case "message", "notification": return "消息"
        default: return "目标"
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
                    VStack(spacing: NexusSpace.lg) {
                        EmptyStateView("会话目标", systemImage: "bubble.left", description: "点击下方按钮切换到对话页并打开该会话。")
                        Button("在对话中打开") {
                            dismiss()
                            Task { await model.openSessionTarget(target) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(NexusSpace.lg)
                default:
                    List {
                        KeyValueRow("类型", target.type)
                        KeyValueRow("标识", target.id)
                    }
                }
            }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .primaryAction) { Button("关闭") { dismiss() } }
            }
        }
    }
}

private func deviceTitle(_ id: String) -> String {
    switch id {
    case "server": return "云服务器"
    case "mac": return "Mac"
    case "zero": return "天枢 Zero"
    case "mitv": return "MiTV"
    case "c152": return "C152"
    case "p4x": return "P4X"
    default: return id
    }
}

struct NotificationDetailView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    let notificationId: String
    @Environment(\.dismiss) private var dismiss

    private var item: NotifItem? { model.notifications.first { $0.id == notificationId } }

    var body: some View {
        List {
            if let n = item {
                Section("消息") {
                    let permitted = model.chatPrivacyTargetPermits(nexusTargetForNotification(n))
                    KeyValueRow("标题", permitted ? n.title : "受保护会话")
                    if permitted { KeyValueRow("内容", n.detail) }
                    KeyValueRow("来源", model.agentName(n.agent ?? ""))
                    KeyValueRow("类型", n.kind)
                    KeyValueRow("时间", nexusTimeAgo(n.time))
                    KeyValueRow("状态", n.unread == true ? "未读" : "已读", missingIfEmpty: false)
                }
                Section {
                    if n.unread == true {
                        Button("标记已读") { Task { await model.markRead(n.id) } }
                    }
                    if let target = nexusTargetForNotification(n), target.type != "message" {
                        Button("打开关联目标") {
                            dismiss()
                            model.openTarget(target)
                        }
                    } else {
                        Text("此消息没有可跳转目标").font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                    }
                }
            } else {
                EmptyStateView("未找到消息", systemImage: "bell.slash", description: "消息可能已被清理或尚未刷新。")
            }
        }
        .navigationTitle("消息")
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
        case .dshServer: return "DSH Server 文件"
        case .macAgent: return "DSH Mac 文件"
        case .macDevice: return "Mac 文件"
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
                    TextField("路径", text: $pathInput)
                        .font(NexusFont.monoSmall)
                        .autocorrectionDisabled()
                        .onSubmit { navigate(pathInput) }
                    Button("前往") { navigate(pathInput) }
                        .font(NexusFont.caption)
                }
                if let parent = listing?.parent, !parent.isEmpty {
                    Button {
                        navigate(parent)
                    } label: {
                        Label("上一级", systemImage: "arrow.up")
                    }
                }
                if let error { ErrorBanner(error) { Task { await load() } } }
                if let uploadMessage {
                    Text(uploadMessage).font(NexusFont.footnote).foregroundStyle(Color.nexusSuccess)
                }
                if let uploadError { ErrorBanner(uploadError) }
            } header: {
                Text("当前目录")
            } footer: {
                Text(path).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
            }
            if loading && listing == nil {
                Section { LoadingRow("正在读取目录…") }
            }
            if let listing {
                let dirs = listing.dirs ?? []
                let files = listing.files ?? []
                if dirs.isEmpty && files.isEmpty {
                    Section {
                        EmptyStateView("空目录", systemImage: "folder", description: "当前目录没有可展示的文件。")
                    }
                }
                if !dirs.isEmpty {
                    Section("目录") {
                        ForEach(dirs) { d in
                            Button {
                                if let p = d.path { navigate(p) }
                            } label: {
                                HStack {
                                    Image(systemName: "folder.fill").foregroundStyle(Color.nexusAccent)
                                    Text(d.name ?? d.path ?? "目录").font(NexusFont.body).foregroundStyle(Color.nexusTextPrimary)
                                    Spacer()
                                    RowChevron()
                                }
                            }
                        }
                    }
                }
                if !files.isEmpty {
                    Section("文件") {
                        ForEach(files) { f in
                            HStack(spacing: NexusSpace.sm) {
                                Button {
                                    Task { await openFile(f) }
                                } label: {
                                    HStack {
                                        Image(systemName: "doc.text").foregroundStyle(Color.nexusTextSecondary)
                                        VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                                            Text(f.name ?? f.path ?? "文件").font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary).lineLimit(1)
                                            Text("\(nexusBytes(f.size.map { Double($0) })) · \(nexusTimeAgo(f.mtime_ms))").font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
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
                                    .accessibilityLabel("下载")
                                }
                            }
                        }
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(mode.title)
        .toolbar {
            if mode.uploadPath != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button { showUploadPicker = true } label: { Label("上传", systemImage: "square.and.arrow.up") }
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
                    .toolbar { ToolbarItem(placement: .primaryAction) { Button("关闭") { selectedFile = nil } } }
            }
        }
        .sheet(item: $downloaded) { file in
            NavigationStack {
                List {
                    Section("已下载到本机临时目录") {
                        KeyValueRow("文件名", file.name)
                        CopyablePathRow(label: "本机路径", path: file.url.path)
                    }
                    Section {
                        ShareLink(item: file.url)
                    }
                }
                .navigationTitle("下载完成")
                .toolbar { ToolbarItem(placement: .primaryAction) { Button("关闭") { downloaded = nil } } }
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
            guard let data = try? Data(contentsOf: url) else { uploadError = "文件读取失败"; return }
            let payload: [String: Any] = ["name": url.lastPathComponent, "content_base64": data.base64EncodedString()]
            do {
                guard let body = model.jsonBody(payload) else { uploadError = "请求构造失败"; return }
                let (respData, _) = try await model.client.raw(endpoint, method: "POST", body: body)
                let r = try JSONDecoder().decode(UploadResponse.self, from: respData)
                uploadMessage = "已上传：\(r.path ?? url.lastPathComponent)（\(nexusBytes(Double(r.size ?? data.count)))）"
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
                KeyValueRow("路径", content.path)
                KeyValueRow("大小", nexusBytes(content.size.map { Double($0) }))
                KeyValueRow("类型", content.mime)
                if content.truncated == true {
                    Text("文件较大，仅展示截断内容").font(NexusFont.caption2).foregroundStyle(Color.nexusWarning)
                }
            }
            Section("内容") {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(content.content ?? "")
                        .font(NexusFont.monoSmall)
                        .textSelection(.enabled)
                        .padding(NexusSpace.md)
                }
                .background(Color.nexusCodeBackground)
                .clipShape(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous))
            }
            Section {
                Button("复制全文") { NexusPlatform.copy(content.content ?? "") }.buttonStyle(NexusPressStyle(hapticOnPress:false))
            }
        }
        .navigationTitle(content.name ?? "文件")
    }
}
