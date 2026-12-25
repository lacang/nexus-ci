#if os(iOS)
import SwiftUI
import UIKit
import WebKit

// MARK: - Helpers

private func dshStatusColor(_ state: DSHConnectionState, _ p: Palette) -> Color {
    switch state {
    case .online: return p.ok
    case .connecting: return p.warn
    case .offline: return p.bad
    case .idle: return p.muted
    }
}

private func dshErrorText(_ error: Error) -> String {
    (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
}

// MARK: - Console (full screen)

/// Full-screen native shell that hosts the complete DSH desktop frontend in a WKWebView.
/// The web page is the same DSH Web UI served by each instance's gateway (stock desktop
/// entry `/?frontend=stock`); the shell only adds multi-instance switching, pairing, and
/// native file/share/security affordances.
struct DSHConsoleView: View {
    @ObservedObject var store: DSHInstanceStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase

    @State private var session: DSHWebSession?
    @State private var showManage = false
    @State private var showAdd = false

    private var sessionKey: String {
        let id = store.activeInstance?.id.uuidString ?? "none"
        let origin = store.activeInstance?.origin ?? ""
        return "\(id)|\(origin)"
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                if let instance = store.activeInstance, let session {
                    DSHConsoleTopBar(store: store, session: session, instance: instance, onClose: { dismiss() }, onAdd: { showAdd = true }, onManage: { showManage = true })
                } else {
                    DSHConsoleEmptyTopBar(onClose: { dismiss() }, onAdd: { showAdd = true })
                }
                Group {
                    if let instance = store.activeInstance, let session {
                        DSHWebSurface(session: session)
                            .id(instance.id)
                    } else {
                        DSHConsoleEmptyState(store: store, onAdd: { showAdd = true })
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if scenePhase != .active {
                // Privacy mask for the app switcher / background snapshot (contract §4.1).
                ZStack {
                    Rectangle().fill(Color.nexusBackground).ignoresSafeArea()
                    VStack(spacing: 8) {
                        Image(systemName: "lock.shield.fill").font(.system(size: 34, weight: .semibold)).foregroundStyle(Color.accentColor)
                        Text(CoreL10n.string("天枢已隐藏 DSH 页面")).font(.subheadline.weight(.semibold))
                        Text(CoreL10n.string("返回前台后继续")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .transition(.opacity)
            }
        }
        .background(NexusBackground())
        .task(id: sessionKey) {
            updateSession()
        }
        .onAppear {
            applyManageOnOpen()
        }
        .onChange(of: store.manageOnOpen) { _ in
            applyManageOnOpen()
        }
        .onChange(of: store.viewportMode) { mode in
            session?.applyViewportMode(mode)
        }
        .sheet(isPresented: $showManage) {
            DSHInstanceManagerView(store: store, onOpen: { id in
                DSHCoordinator.shared.open(instanceID: id)
                showManage = false
            }, onClose: { showManage = false })
        }
        .sheet(isPresented: $showAdd) {
            NavigationStack {
                DSHAddInstanceView(store: store, onSaved: { instance in
                    store.setActive(instance.id)
                    showAdd = false
                })
            }
        }
    }

    private func applyManageOnOpen() {
        if store.manageOnOpen {
            store.manageOnOpen = false
            showManage = true
        }
    }

    private func updateSession() {
        guard let instance = store.activeInstance else {
            session = nil
            return
        }
        if let existing = session, existing.instanceID == instance.id, existing.origin.serialized == instance.origin {
            existing.applyViewportMode(store.viewportMode)
            return
        }
        let created = DSHWebSessionPool.shared.session(for: instance, store: store)
        created?.applyViewportMode(store.viewportMode)
        session = created
    }
}

// MARK: - Top bars

private struct DSHConsoleTopBar: View {
    @ObservedObject var store: DSHInstanceStore
    @ObservedObject var session: DSHWebSession
    let instance: DSHInstance
    let onClose: () -> Void
    let onAdd: () -> Void
    let onManage: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette(scheme)
        HStack(spacing: 8) {
            Button(action: onClose) {
                Image(systemName: "chevron.down")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(CoreL10n.string("关闭 DSH"))

            Menu {
                ForEach(store.instances) { item in
                    Button {
                        store.setActive(item.id)
                    } label: {
                        Label(CoreL10n.format("dsh.console.instance_menu", item.name, store.status(for: item.id).shortLabel),
                              systemImage: store.status(for: item.id).isOnline ? "checkmark.circle.fill" : "circle")
                    }
                }
                Divider()
                Button { onAdd() } label: { Label(CoreL10n.string("添加 DSH 实例…"), systemImage: "plus.circle") }
                Button { onManage() } label: { Label(CoreL10n.string("管理 DSH 实例…"), systemImage: "slider.horizontal.3") }
                Divider()
                Button { store.setViewportMode(.desktop) } label: {
                    Label(CoreL10n.string("桌面 1280（默认）"), systemImage: store.viewportMode == .desktop ? "checkmark" : "rectangle")
                }
                Button { store.setViewportMode(.fit) } label: {
                    Label(CoreL10n.string("适应屏幕"), systemImage: store.viewportMode == .fit ? "checkmark" : "rectangle")
                }
                Divider()
            } label: {
                HStack(spacing: 7) {
                    Circle().fill(dshStatusColor(session.connection, p)).frame(width: 8, height: 8)
                    Text(instance.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(p.text)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption)
                        .foregroundStyle(p.muted)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(p.card))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(p.border, lineWidth: 1))
            }

            Spacer(minLength: 4)

            if session.canGoBack {
                Button { session.goBack() } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }
                .accessibilityLabel(CoreL10n.string("后退"))
            }
            Button { session.reload() } label: {
                Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
            }
            .accessibilityLabel(CoreL10n.string("重新加载"))
            Button { DSHUI.toggleLandscape() } label: {
                Image(systemName: "iphone.landscape").frame(width: 44, height: 44)
            }
            .accessibilityLabel(CoreL10n.string("横屏 / 竖屏"))
        }
        .font(.body)
        .foregroundStyle(p.text)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.nexusBackground)
        .overlay(alignment: .bottom) {
            Rectangle().fill(p.border).frame(height: 0.5)
        }
    }
}

private struct DSHConsoleEmptyTopBar: View {
    let onClose: () -> Void
    let onAdd: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette(scheme)
        HStack(spacing: 8) {
            Button(action: onClose) {
                Image(systemName: "chevron.down").font(.body).frame(width: 44, height: 44)
            }
            .accessibilityLabel(CoreL10n.string("关闭"))
            Text(CoreL10n.string("DSH 控制台")).font(.subheadline.weight(.semibold)).foregroundStyle(p.text)
            Spacer()
            Button(action: onAdd) {
                Label(CoreL10n.string("添加实例"), systemImage: "plus").font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(p.accent)
        }
        .foregroundStyle(p.text)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Color.nexusBackground)
        .overlay(alignment: .bottom) {
            Rectangle().fill(p.border).frame(height: 0.5)
        }
    }
}

// MARK: - Empty state

private struct DSHConsoleEmptyState: View {
    @ObservedObject var store: DSHInstanceStore
    let onAdd: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette(scheme)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(p.accent)
                        .frame(width: 56, height: 56)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(p.accent.opacity(0.12)))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(CoreL10n.string("DSH 控制台")).font(.title3.weight(.bold)).foregroundStyle(p.text)
                        Text(CoreL10n.string("连接云端服务器或家里 Mac，多实例随时切换"))
                            .font(.footnote).foregroundStyle(p.muted)
                    }
                }
                .padding(.top, 20)

                VStack(alignment: .leading, spacing: 10) {
                    Text(CoreL10n.string("远程桌面")).font(.subheadline.weight(.semibold)).foregroundStyle(p.text)
                    Text(CoreL10n.string("在手机上打开电脑端 DSH 界面：会话、工作区、终端、插件市场、设置与面板都在同一套桌面界面里。首次使用请先扫码或粘贴配对链接；横屏阅读更佳，也可在顶部菜单切换“桌面 1280 / 适应屏幕”。"))
                        .font(.footnote).foregroundStyle(p.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }.nexusCard(p)

                VStack(alignment: .leading, spacing: 10) {
                    Text(CoreL10n.string("先配对，再连接")).font(.subheadline.weight(.semibold)).foregroundStyle(p.text)
                    Text(CoreL10n.string("1. 在电脑端打开 DSH 的「移动访问」，生成配对二维码并保持窗口开启。\n2. 点下方按钮扫码，或粘贴配对链接。\n3. 也可以手动填写作用域地址与配对码。"))
                        .font(.footnote).foregroundStyle(p.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }.nexusCard(p)

                Button(action: onAdd) {
                    HStack {
                        Image(systemName: "qrcode.viewfinder")
                        Text(CoreL10n.string("添加 DSH 实例")).fontWeight(.semibold)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }
                    .foregroundStyle(Color.black)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(p.accent))
                }
                .buttonStyle(.plain)

                if let error = store.lastStoreError {
                    ErrorBanner(error)
                }
            }
            .padding(16)
        }
        .background(NexusBackground())
    }
}

// MARK: - Web surface

private struct DSHWebSurface: View {
    @ObservedObject var session: DSHWebSession
    @Environment(\.colorScheme) private var scheme
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        let p = Palette(scheme)
        ZStack(alignment: .top) {
            DSHWebHost(session: session)
                .background(Color(uiColor: .systemBackground))
            if let issue = session.loadIssue {
                DSHLoadIssueOverlay(issue: issue, session: session, p: p)
            } else if session.connection.isBusy || session.connection == .idle {
                DSHLoadingOverlay(p: p)
            } else if verticalSizeClass != .compact {
                HStack(spacing: 8) {
                    Image(systemName: "iphone.landscape")
                    Text(CoreL10n.string("横屏阅读更完整"))
                        .font(.caption)
                    Spacer(minLength: 0)
                    Button(CoreL10n.string("旋转")) { DSHUI.rotate(.landscapeRight) }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderless)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.nexusSurface))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.nexusSeparator.opacity(0.6), lineWidth: 1))
                .padding(.horizontal, 12)
                .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct DSHWebHost: UIViewRepresentable {
    let session: DSHWebSession

    func makeUIView(context: Context) -> WKWebView {
        session.webView.removeFromSuperview()
        return session.webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

private struct DSHLoadingOverlay: View {
    let p: Palette
    var body: some View {
        ZStack {
            p.bg.opacity(0.96)
            VStack(spacing: 12) {
                ProgressView().tint(p.accent)
                Text(CoreL10n.string("正在连接 DSH 控制台…")).font(.footnote).foregroundStyle(p.muted)
                Text(CoreL10n.string("首次加载桌面前端可能需要几秒")).font(.caption2).foregroundStyle(p.muted)
            }
        }
    }
}

private struct DSHLoadIssueOverlay: View {
    let issue: DSHLoadIssue
    let session: DSHWebSession
    let p: Palette

    var body: some View {
        ZStack {
            p.bg.opacity(0.97)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: iconName)
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(p.bad)
                        Text(issue.title).font(.headline).foregroundStyle(p.text)
                    }
                    Text(issue.message).font(.footnote).foregroundStyle(p.text)
                    Text(issue.guidance)
                        .font(.caption)
                        .foregroundStyle(p.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button {
                            session.retry()
                        } label: {
                            Label(CoreL10n.string("重试"), systemImage: "arrow.clockwise").font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(p.accent)
                        Button {
                            session.clearPendingPairingAndOpenPairPage()
                        } label: {
                            Label(CoreL10n.string("重新配对"), systemImage: "qrcode").font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                    }
                    .font(.footnote)
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(p.card))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(p.border, lineWidth: 1))
                .padding(16)
            }
        }
    }

    private var iconName: String {
        switch issue.kind {
        case .tls: return "lock.slash"
        case .network: return "wifi.exclamationmark"
        case .webContent: return "exclamationmark.triangle"
        default: return "exclamationmark.triangle"
        }
    }
}

// MARK: - Instance list

struct DSHInstanceListView: View {
    @ObservedObject var store: DSHInstanceStore
    let onOpen: (UUID) -> Void
    let onClose: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var editing: DSHInstance?
    @State private var deleteTarget: DSHInstance?
    @State private var clearTarget: DSHInstance?

    var body: some View {
        let p = Palette(scheme)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(CoreL10n.string("每个实例使用独立的本机存储与配对凭据；配对码一次性使用，配对成功后自动删除。加载的是电脑端 DSH 界面。"))
                        .font(.caption)
                        .foregroundStyle(p.muted)
                        .fixedSize(horizontal: false, vertical: true)

                    ForEach(store.instances) { instance in
                        instanceCard(instance, p)
                    }

                    NavigationLink {
                        DSHAddInstanceView(store: store, onSaved: { instance in
                            dismiss()
                            onOpen(instance.id)
                        })
                    } label: {
                        Label(CoreL10n.string("添加 DSH 实例"), systemImage: "plus.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(p.accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(p.accent.opacity(0.10)))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(p.accent.opacity(0.35), lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    if let error = store.lastStoreError {
                        ErrorBanner(error)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(CoreL10n.string("说明")).font(.subheadline.weight(.semibold)).foregroundStyle(p.text)
                        Text(CoreL10n.string("· 删除实例只清除本机的网站数据、Keychain 配对凭据与缓存，不会撤销电脑端设备配对。\n· 如需彻底断开，请在电脑端 DSH「移动访问」的设备列表中撤销。\n· 修改实例地址会清除该实例本地数据并要求重新配对。\n· 不会在原生界面索要 DSH 密码；不会跳过或绕过 HTTPS 证书校验。"))
                            .font(.caption2)
                            .foregroundStyle(p.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .nexusCard(p)
                }
                .padding(16)
            }
            .background(NexusBackground())
            .navigationTitle(CoreL10n.string("管理 DSH 实例"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CoreL10n.string("完成")) {
                        onClose()
                        dismiss()
                    }
                }
            }
            .sheet(item: $editing) { instance in
                NavigationStack {
                    DSHEditInstanceView(store: store, instance: instance, onSaved: { _ in editing = nil })
                }
            }
            .alert(CoreL10n.string("删除 DSH 实例？"), isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), presenting: deleteTarget) { instance in
                Button(CoreL10n.string("删除"), role: .destructive) {
                    store.delete(id: instance.id)
                    deleteTarget = nil
                }
                Button(CoreL10n.string("取消"), role: .cancel) { deleteTarget = nil }
            } message: { instance in
                Text(CoreL10n.format("dsh.console.delete_message", instance.name))
            }
            .alert(CoreL10n.string("清除登录与缓存？"), isPresented: Binding(get: { clearTarget != nil }, set: { if !$0 { clearTarget = nil } }), presenting: clearTarget) { instance in
                Button(CoreL10n.string("清除"), role: .destructive) {
                    clearTarget = nil
                    Task { await store.clearWebsiteData(id: instance.id) }
                }
                Button(CoreL10n.string("取消"), role: .cancel) { clearTarget = nil }
            } message: { instance in
                Text(CoreL10n.format("dsh.console.clear_message", instance.name))
            }
        }
    }

    private func instanceCard(_ instance: DSHInstance, _ p: Palette) -> some View {
        let status = store.status(for: instance.id)
        let isActive = store.activeID == instance.id
        return HStack(alignment: .top, spacing: 8) {
            Button {
                dismiss()
                onOpen(instance.id)
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Circle()
                        .fill(dshStatusColor(status, p))
                        .frame(width: 10, height: 10)
                        .padding(.top, 5)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(instance.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(p.text)
                                .lineLimit(1)
                            if isActive {
                                Text(CoreL10n.string("当前"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(p.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(p.accent.opacity(0.14)))
                            }
                        }
                        Text(instance.origin)
                            .font(.caption)
                            .foregroundStyle(p.muted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(CoreL10n.format("dsh.console.instance_status", status.label) + (instance.needsPairing ? " · " + CoreL10n.string("待配对") : ""))
                            .font(.caption2)
                            .foregroundStyle(p.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button {
                    editing = instance
                } label: {
                    Label(CoreL10n.string("编辑…"), systemImage: "pencil")
                }
                Button(role: .destructive) {
                    clearTarget = instance
                } label: {
                    Label(CoreL10n.string("清除登录与缓存"), systemImage: "trash.slash")
                }
                Button(role: .destructive) {
                    deleteTarget = instance
                } label: {
                    Label(CoreL10n.string("删除实例"), systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body)
                    .foregroundStyle(p.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(p.card))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(isActive ? p.accent.opacity(0.45) : p.border, lineWidth: 1))
    }
}

// MARK: - Add instance

struct DSHAddInstanceView: View {
    @ObservedObject var store: DSHInstanceStore
    var onSaved: (DSHInstance) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    enum Mode: String, CaseIterable, Identifiable {
        case scan, link, manual
        var id: String { rawValue }
        var title: String {
            switch self {
            case .scan: return CoreL10n.string("扫码")
            case .link: return CoreL10n.string("配对链接")
            case .manual: return CoreL10n.string("手动")
            }
        }
    }

    @State private var mode: Mode = .scan
    @State private var name = ""
    @State private var linkText = ""
    @State private var originText = ""
    @State private var codeText = ""
    @State private var scannedPairing: DSHPairing?
    @State private var scannedName: String?
    @State private var scanError: String?
    @State private var saveError: String?
    @State private var showScanner = false
    @State private var isSaving = false

    var body: some View {
        let p = Palette(scheme)
        List {
            Section {
                TextField(CoreL10n.string("例如：家里 Mac / 云端服务器"), text: $name)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text(CoreL10n.string("实例名称（可选）"))
            } footer: {
                Text(CoreL10n.string("仅用于在 Nexus 中区分不同实例，不会发送给服务器。"))
            }

            Section {
                Picker(CoreL10n.string("配对方式"), selection: $mode) {
                    ForEach(Mode.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            switch mode {
            case .scan:
                Section {
                    Button {
                        showScanner = true
                    } label: {
                        Label(CoreL10n.string("扫描配对二维码"), systemImage: "qrcode.viewfinder")
                            .font(.subheadline.weight(.semibold))
                    }
                    if let pairing = scannedPairing {
                        pairingSummary(pairing, p)
                    }
                    if let scanError {
                        ErrorBanner(scanError)
                    }
                } header: {
                    Text(CoreL10n.string("扫码配对"))
                } footer: {
                    Text(CoreL10n.string("在电脑端 DSH「移动访问」中选择当前 HTTPS 通道，点“生成配对二维码”并保持窗口打开，然后用上方按钮扫码。配对链接含一次性配对码，请勿截图或分享。"))
                }
            case .link:
                Section {
                    TextField("https://…/mobile-access/pair#…", text: $linkText, axis: .vertical)
                        .lineLimit(2...4)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.system(.footnote, design: .monospaced))
                    if let pairing = preview {
                        pairingSummary(pairing, p)
                    }
                    if let liveError {
                        ErrorBanner(liveError)
                    }
                } header: {
                    Text(CoreL10n.string("粘贴配对链接"))
                } footer: {
                    Text(CoreL10n.string("粘贴电脑端生成的配对链接；也可以使用 Nexus 深链。"))
                }
            case .manual:
                Section {
                    TextField(CoreL10n.string("https://主机:端口"), text: $originText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.system(.footnote, design: .monospaced))
                    TextField(CoreL10n.string("配对码（可留空）"), text: $codeText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.footnote, design: .monospaced))
                        .privacySensitive()
                    if let pairing = preview {
                        pairingSummary(pairing, p)
                    }
                    if let liveError {
                        ErrorBanner(liveError)
                    }
                } header: {
                    Text(CoreL10n.string("地址 + 配对码"))
                } footer: {
                    Text(CoreL10n.string("只接受 https:// 地址（不带路径、参数或账号密码）。8 位登录码不是配对码；留空配对码时，会打开配对页面在网页内输入。"))
                }
            }

            Section {
                Text(CoreL10n.string("Nexus 只通过系统 WebKit 校验 HTTPS 证书，不会跳过或绕过证书错误；不会在原生界面索要 DSH 密码。配对码仅保存在 Keychain，配对成功后自动删除；每个实例使用独立的网站数据存储。"))
                    .font(.caption2)
                    .foregroundStyle(p.muted)
            }

            if isSaving {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(CoreL10n.string("正在验证 DSH 网关…")).font(.caption).foregroundStyle(p.muted)
                    }
                }
            }
            if let saveError {
                Section {
                    Text(saveError).font(.caption).foregroundStyle(p.bad)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NexusBackground())
        .navigationTitle(CoreL10n.string("添加 DSH 实例"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(CoreL10n.string("取消")) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(CoreL10n.string(isSaving ? "验证中…" : "保存")) { save() }
                    .fontWeight(.semibold)
                    .disabled(!canSave)
                    .disabled(isSaving)
            }
        }
        .sheet(isPresented: $showScanner) {
            DSHQRScannerSheet(onCode: { code in handleScan(code) }, onManualEntry: {
                mode = .link
            })
        }
    }

    // MARK: Preview / validation

    private var preview: DSHPairing? {
        switch mode {
        case .scan:
            return scannedPairing
        case .link:
            return try? parseLink(linkText)
        case .manual:
            return try? DSHPairing.parseManual(originInput: originText, code: codeText)
        }
    }

    private var canSave: Bool {
        !isSaving && preview != nil
    }

    private var liveError: String? {
        switch mode {
        case .scan:
            return scanError
        case .link:
            let trimmed = linkText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            do {
                _ = try parseLink(trimmed)
                return nil
            } catch {
                return dshErrorText(error)
            }
        case .manual:
            let trimmed = originText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            do {
                _ = try DSHPairing.parseManual(originInput: trimmed, code: codeText)
                return nil
            } catch {
                return dshErrorText(error)
            }
        }
    }

    @ViewBuilder
    private func pairingSummary(_ pairing: DSHPairing, _ p: Palette) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(CoreL10n.format("dsh.console.pair_instance", pairing.origin.serialized))
                .font(.caption.weight(.medium))
                .foregroundStyle(p.text)
            Text(CoreL10n.string(pairing.hasCode ? "配对码已就绪（一次性，只保存到 Keychain）" : "未提供配对码（将在 DSH 页面内配对）"))
                .font(.caption2)
                .foregroundStyle(p.muted)
            if pairing.requiresRemoteCA {
                Text(CoreL10n.string("该配对码来自自建证书通道。请先安装并完全信任对应证书，否则无法加载远程桌面。"))
                    .font(.caption2)
                    .foregroundStyle(p.warn)
            }
        }
    }

    private func parseLink(_ raw: String) throws -> DSHPairing {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), url.scheme?.lowercased() == "nexus", let link = DSHDeepLink.parse(url) {
            if case let .pair(pairing, _) = link {
                return pairing
            }
            throw DSHPairingError.invalidLink
        }
        return try DSHPairing.parsePairLink(trimmed)
    }

    private func linkSuggestedName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme?.lowercased() == "nexus",
              let link = DSHDeepLink.parse(url), case let .pair(_, suggested) = link else { return nil }
        return suggested
    }

    private func handleScan(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), url.scheme?.lowercased() == "nexus" {
            guard let link = DSHDeepLink.parse(url) else {
                scanError = CoreL10n.string("二维码不是有效的 DSH 配对链接。")
                scannedPairing = nil
                return
            }
            switch link {
            case let .pair(pairing, suggested):
                scannedPairing = pairing
                scannedName = suggested
                if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let suggested, !suggested.isEmpty {
                    name = suggested
                }
                scanError = nil
            default:
                scanError = CoreL10n.string("二维码是 Nexus 深链但不是配对链接。请在电脑端 DSH「移动访问」重新生成配对二维码。")
                scannedPairing = nil
            }
            return
        }
        do {
            scannedPairing = try DSHPairing.parsePairLink(trimmed)
            scanError = nil
        } catch {
            scannedPairing = nil
            scanError = CoreL10n.string("二维码不是有效的 DSH 配对链接。请确认扫描的是电脑端 DSH「移动访问」当前生成的配对二维码。")
        }
    }

    private func save() {
        guard !isSaving else { return }
        let pairing: DSHPairing
        do {
            switch mode {
            case .scan:
                guard let scanned = scannedPairing else { throw DSHPairingError.missingCode }
                pairing = scanned
            case .link:
                pairing = try parseLink(linkText)
            case .manual:
                pairing = try DSHPairing.parseManual(originInput: originText, code: codeText)
            }
        } catch {
            saveError = dshErrorText(error)
            return
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let suggested: String?
        switch mode {
        case .scan: suggested = scannedName
        case .link: suggested = linkSuggestedName(linkText)
        case .manual: suggested = nil
        }
        saveError = nil
        isSaving = true
        Task { @MainActor in
            do {
                let info = try await DSHPreflight.verify(origin: pairing.origin)
                let fallbackName = suggested ?? info.deviceName
                let finalName: String? = trimmedName.isEmpty ? fallbackName : trimmedName
                let instance = store.add(name: finalName, pairing: pairing)
                if let error = store.lastStoreError {
                    saveError = error
                }
                isSaving = false
                onSaved(instance)
                dismiss()
            } catch {
                isSaving = false
                saveError = dshErrorText(error)
            }
        }
    }
}

// MARK: - Edit instance

private struct DSHEditInstanceView: View {
    @ObservedObject var store: DSHInstanceStore
    let instance: DSHInstance
    var onSaved: (DSHInstance) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var name: String
    @State private var originText: String
    @State private var errorText: String?
    @State private var showResetConfirm = false

    init(store: DSHInstanceStore, instance: DSHInstance, onSaved: @escaping (DSHInstance) -> Void = { _ in }) {
        self.store = store
        self.instance = instance
        self.onSaved = onSaved
        _name = State(initialValue: instance.name)
        _originText = State(initialValue: instance.origin)
    }

    var body: some View {
        let p = Palette(scheme)
        List {
            Section(CoreL10n.string("实例名称")) {
                TextField(CoreL10n.string("实例名称"), text: $name)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Section {
                TextField(CoreL10n.string("https://主机:端口"), text: $originText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.system(.footnote, design: .monospaced))
            } header: {
                Text(CoreL10n.string("实例地址"))
            } footer: {
                Text(CoreL10n.string("只接受 https:// 地址（不带路径、参数或账号密码）。修改地址会清除该实例的本地网站数据与配对凭据，并需要重新配对。"))
            }
            Section {
                Button(role: .destructive) {
                    showResetConfirm = true
                } label: {
                    Label(CoreL10n.string("清除登录与缓存并重新配对"), systemImage: "trash.slash")
                }
            } footer: {
                Text(CoreL10n.string("只清除本机数据，不会撤销电脑端的设备配对。"))
            }
            if let errorText {
                Section {
                    ErrorBanner(errorText)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NexusBackground())
        .navigationTitle(CoreL10n.string("编辑实例"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(CoreL10n.string("取消")) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(CoreL10n.string("保存")) { save() }.fontWeight(.semibold)
            }
        }
        .alert(CoreL10n.string("清除登录与缓存？"), isPresented: $showResetConfirm) {
            Button(CoreL10n.string("清除"), role: .destructive) {
                Task {
                    await store.clearWebsiteData(id: instance.id)
                    dismiss()
                    onSaved(instance)
                }
            }
            Button(CoreL10n.string("取消"), role: .cancel) {}
        } message: {
            Text(CoreL10n.format("dsh.console.clear_reset_message", instance.name))
        }
    }

    private func save() {
        do {
            let updated = try store.update(id: instance.id, name: name, originInput: originText)
            onSaved(updated)
            dismiss()
        } catch {
            errorText = dshErrorText(error)
        }
    }
}

// MARK: - Unique instance manager (Hub / Settings / Devices / Console)

/// Single instance-manager entry shared by the hub, settings, devices and console.
struct DSHInstanceManagerView: View {
    @ObservedObject var store: DSHInstanceStore
    var onOpen: ((UUID) -> Void)? = nil
    var onClose: () -> Void = {}

    var body: some View {
        DSHInstanceListView(store: store, onOpen: { id in
            if let onOpen { onOpen(id) } else { DSHCoordinator.shared.open(instanceID: id) }
        }, onClose: onClose)
    }
}

// MARK: - Home / Settings entry cards

struct DSHHomeCard: View {
    @ObservedObject var store: DSHInstanceStore
    let open: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette(scheme)
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(p.accent)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(p.accent.opacity(0.12)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(CoreL10n.string("DSH 控制台"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(p.text)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(p.muted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(p.muted)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(p.card))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(p.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(CoreL10n.string("打开 DSH 控制台"))
    }

    private var subtitle: String {
        if store.instances.isEmpty {
            return CoreL10n.string("未添加实例 · 扫码 / 配对链接 / 手动配对，打开远程桌面")
        }
        if let active = store.activeInstance {
            return CoreL10n.format("%@ 个实例 · 当前 %@（%@） · 横屏更易读", String(describing: store.instances.count), active.name, store.status(for: active.id).shortLabel)
        }
        return CoreL10n.format("%@ 个实例 · 横屏更易读", String(describing: store.instances.count))
    }
}

#endif
