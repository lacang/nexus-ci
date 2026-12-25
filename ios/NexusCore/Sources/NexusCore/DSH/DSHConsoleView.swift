#if os(iOS)
import SwiftUI
import UIKit
import WebKit
import NexusDesignTokens

// MARK: - Helpers

private func dshStatusColor(_ state: DSHConnectionState) -> Color {
    switch state {
    case .online: return .nexusSuccess
    case .connecting, .reconnecting: return .nexusWarning
    case .offline: return .nexusDanger
    case .idle: return .nexusTextSecondary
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
    var onReturnNative: ((String?) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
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
                    DSHConsoleBar(store: store, session: session, instance: instance, onClose: { returnToNative() }, onAdd: { showAdd = true }, onManage: { showManage = true })
                } else {
                    DSHConsoleBar(store: store, session: nil, instance: store.activeInstance, onClose: { returnToNative() }, onAdd: { showAdd = true }, onManage: { showManage = true })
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
                    Rectangle().fill(Color.chatPaper).ignoresSafeArea()
                    VStack(spacing: NexusSpace.sm) {
                        Image(systemName: "lock.shield.fill").font(.system(size: 34, weight: .semibold)).foregroundStyle(Color.accentColor)
                        Text(CoreL10n.string("天枢已隐藏 DSH 页面")).font(.subheadline.weight(.semibold))
                        Text(CoreL10n.string("返回前台后继续")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .transition(.opacity)
            }
        }
        .background(NexusBackdrop())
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
            consumePendingSession(existing)
            return
        }
        let created = DSHWebSessionPool.shared.session(for: instance, store: store)
        created?.applyViewportMode(store.viewportMode)
        session = created
        if let created { consumePendingSession(created) }
    }

    private func consumePendingSession(_ session: DSHWebSession) {
        guard let pending = store.pendingOpenSessionID, !pending.isEmpty else { return }
        store.pendingOpenSessionID = nil
        session.openSession(pending)
    }

    private func returnToNative() {
        guard let session else {
            onReturnNative?(nil)
            dismiss()
            return
        }
        session.resolveCurrentSessionID { sessionID in
            onReturnNative?(sessionID)
            dismiss()
        }
    }
}

// MARK: - Shared top bar

/// 唯一顶栏实现（R2-F-25）：有实例/无实例共用同一组件、关闭按钮统一 `.body` 权重；
/// 间距走 NexusSpace 8/12/16，按钮随 Dynamic Type 缩放（R2-F-15/16）。
private struct DSHConsoleBar: View {
    @ObservedObject var store: DSHInstanceStore
    let session: DSHWebSession?
    let instance: DSHInstance?
    let onClose: () -> Void
    let onAdd: () -> Void
    let onManage: () -> Void
    @ScaledMetric(relativeTo: .body) private var barButtonSize: CGFloat = 44
    @ScaledMetric(relativeTo: .body) private var barVPadding: CGFloat = 4
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: NexusSpace.sm) {
            Button(action: onClose) {
                HStack(spacing: NexusSpace.xxs) {
                    Image(systemName: "chevron.left")
                    Text(CoreL10n.string("切回原生"))
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                }
                .padding(.horizontal, NexusSpace.xs)
                .frame(minWidth: barButtonSize, minHeight: barButtonSize)
            }
            .accessibilityLabel(CoreL10n.string("切回原生"))

            if let instance, let session {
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
                    Button { onAdd() } label: { Label(CoreL10n.string("dsh.addInstance.menu"), systemImage: "plus.circle") }
                    Button { onManage() } label: { Label(CoreL10n.string("dsh.manageInstances.menu"), systemImage: "slider.horizontal.3") }
                    Divider()
                    Button { store.setViewportMode(.desktop) } label: {
                        Label(CoreL10n.string("桌面 1280（默认）"), systemImage: store.viewportMode == .desktop ? "checkmark" : "rectangle")
                    }
                    Button { store.setViewportMode(.fit) } label: {
                        Label(CoreL10n.string("适应屏幕"), systemImage: store.viewportMode == .fit ? "checkmark" : "rectangle")
                    }
                    Divider()
                } label: {
                    HStack(spacing: NexusSpace.sm) {
                        Circle().fill(dshStatusColor(session.connection)).frame(width: 8, height: 8)
                        if !dynamicTypeSize.isAccessibilitySize {
                            Text(instance.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.nexusTextPrimary)
                                .lineLimit(1)
                        }
                        Image(systemName: "chevron.down")
                            .font(.caption)
                            .foregroundStyle(Color.nexusTextSecondary)
                    }
                    .padding(.horizontal, NexusSpace.md)
                    .padding(.vertical, NexusSpace.sm)
                    .frame(minHeight: barButtonSize)
                    .background(Capsule().fill(Color.chatFill))
                }

                Spacer(minLength: NexusSpace.xs)

                if session.canGoBack {
                    Button { session.goBack() } label: {
                        Image(systemName: "chevron.left").frame(width: barButtonSize, height: barButtonSize)
                    }
                    .accessibilityLabel(CoreL10n.string("后退"))
                }
                Button { session.reload() } label: {
                    Image(systemName: "arrow.clockwise").frame(width: barButtonSize, height: barButtonSize)
                }
                .accessibilityLabel(CoreL10n.string("重新加载"))
                if !dynamicTypeSize.isAccessibilitySize {
                    Button { DSHUI.toggleLandscape() } label: {
                        Image(systemName: "iphone.landscape").frame(width: barButtonSize, height: barButtonSize)
                    }
                    .accessibilityLabel(CoreL10n.string("横屏 / 竖屏"))
                }
            } else {
                Text(CoreL10n.string("DSH 控制台"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.nexusTextPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Spacer(minLength: NexusSpace.sm)
                Button(action: onAdd) {
                    Label(CoreL10n.string("添加实例"), systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: barButtonSize * 0.75)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.nexusAccent)
            }
        }
        .font(.body)
        .foregroundStyle(Color.nexusTextPrimary)
        .padding(.horizontal, NexusSpace.sm)
        .padding(.vertical, barVPadding)
        .frame(minHeight: 54)
        // 0.6.1 ChatShell:208-209 — one self-drawn glass capsule bar, no solid strip/hairline.
        .nexusGlass(radius: 29)
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
    }
}

// MARK: - Empty state

private struct DSHConsoleEmptyState: View {
    @ObservedObject var store: DSHInstanceStore
    let onAdd: () -> Void
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NexusSpace.lg) {
                EmptyStateView(
                    CoreL10n.string("DSH 控制台"),
                    systemImage: "desktopcomputer",
                    description: CoreL10n.string("连接云端服务器或家里 Mac，多实例随时切换")
                )
                .padding(.top, NexusSpace.lg)

                VStack(alignment: .leading, spacing: NexusSpace.md) {
                    Text(CoreL10n.string("远程桌面")).font(.subheadline.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
                    Text(CoreL10n.string("在手机上打开电脑端 DSH 界面：会话、工作区、终端、插件市场、设置与面板都在同一套桌面界面里。首次使用请先扫码或粘贴配对链接；横屏阅读更佳，也可在顶部菜单切换“桌面 1280 / 适应屏幕”。"))
                        .font(.footnote).foregroundStyle(Color.nexusTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(NexusSpace.md)
                .nexusGlass(radius: 18)

                VStack(alignment: .leading, spacing: NexusSpace.md) {
                    Text(CoreL10n.string("先配对，再连接")).font(.subheadline.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
                    Text(CoreL10n.string("1. 在电脑端打开 DSH 的「移动访问」，生成配对二维码并保持窗口开启。\n2. 点下方按钮扫码，或粘贴配对链接。\n3. 也可以手动填写作用域地址与配对码。"))
                        .font(.footnote).foregroundStyle(Color.nexusTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(NexusSpace.md)
                .nexusGlass(radius: 18)

                Button(action: onAdd) {
                    HStack(spacing: NexusSpace.sm) {
                        Image(systemName: "qrcode.viewfinder")
                        Text(CoreL10n.string("添加 DSH 实例")).fontWeight(.semibold)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption)
                    }
                    .foregroundStyle(Color.black)
                    .padding(NexusSpace.md)
                    .background(RoundedRectangle(cornerRadius: NexusRadius.lg, style: .continuous).fill(Color.nexusAccent))
                }
                .buttonStyle(.plain)

                if let error = store.lastStoreError {
                    ErrorBanner(error)
                }
            }
            .padding(NexusSpace.lg)
            .frame(maxWidth: horizontalSizeClass == .regular ? 720 : .infinity)
            .frame(maxWidth: .infinity)
        }
        .background(NexusBackdrop())
    }
}

// MARK: - Web surface

private struct DSHWebSurface: View {
    @ObservedObject var session: DSHWebSession
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        ZStack(alignment: .top) {
            DSHWebHost(session: session)
                .background(Color(uiColor: .systemBackground))
            if let issue = session.loadIssue {
                DSHLoadIssueOverlay(issue: issue, session: session)
            } else if session.connection.isBusy || session.connection == .idle {
                DSHLoadingOverlay()
            } else if verticalSizeClass != .compact {
                HStack(spacing: NexusSpace.sm) {
                    Image(systemName: "iphone.landscape")
                    Text(CoreL10n.string("横屏阅读更完整"))
                        .font(.caption)
                    Spacer(minLength: 0)
                    Button(CoreL10n.string("旋转")) { DSHUI.rotate(.landscapeRight) }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderless)
                }
                .padding(.horizontal, NexusSpace.md)
                .padding(.vertical, NexusSpace.sm)
                .background(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous).fill(Color.nexusSurface))
                .overlay(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous).stroke(Color.nexusSeparator, lineWidth: 1))
                .padding(.horizontal, NexusSpace.md)
                .padding(.top, NexusSpace.sm)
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
    var body: some View {
        ZStack {
            Color.nexusBackground
            VStack(spacing: NexusSpace.md) {
                ProgressView().tint(Color.nexusAccent)
                Text(CoreL10n.string("正在连接 DSH 控制台…")).font(.footnote).foregroundStyle(Color.nexusTextSecondary)
                Text(CoreL10n.string("首次加载桌面前端可能需要几秒")).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
            }
        }
    }
}

private struct DSHLoadIssueOverlay: View {
    let issue: DSHLoadIssue
    let session: DSHWebSession

    var body: some View {
        ZStack {
            Color.nexusBackground
            ScrollView {
                VStack(alignment: .leading, spacing: NexusSpace.md) {
                    HStack(spacing: NexusSpace.md) {
                        Image(systemName: iconName)
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(Color.nexusDanger)
                        Text(issue.title).font(.headline).foregroundStyle(Color.nexusTextPrimary)
                    }
                    Text(issue.message).font(.footnote).foregroundStyle(Color.nexusTextPrimary)
                    Text(issue.guidance)
                        .font(.caption)
                        .foregroundStyle(Color.nexusTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: NexusSpace.md) {
                        Button {
                            session.retry()
                        } label: {
                            Label(CoreL10n.string("重试"), systemImage: "arrow.clockwise").font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.nexusAccent)
                        if !session.isDirectWebEntry {
                            Button {
                                session.clearPendingPairingAndOpenPairPage()
                            } label: {
                                Label(CoreL10n.string("重新配对"), systemImage: "qrcode").font(.footnote.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .font(.footnote)
                }
                .padding(NexusSpace.lg)
                .nexusGlass(radius: 18)
                .padding(NexusSpace.lg)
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
    @State private var editing: DSHInstance?
    @State private var deleteTarget: DSHInstance?
    @State private var clearTarget: DSHInstance?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: NexusSpace.md) {
                    Text(CoreL10n.string("每个实例使用独立的本机存储与配对凭据；配对码一次性使用，配对成功后自动删除。加载的是电脑端 DSH 界面。"))
                        .font(.caption)
                        .foregroundStyle(Color.nexusTextSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    ForEach(store.instances) { instance in
                        instanceCard(instance)
                    }

                    NavigationLink {
                        DSHAddInstanceView(store: store, onSaved: { instance in
                            dismiss()
                            onOpen(instance.id)
                        })
                    } label: {
                        Label(CoreL10n.string("添加 DSH 实例"), systemImage: "plus.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.nexusAccent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(NexusSpace.md)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(NexusStateTint.accent))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.nexusAccent, lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    if let error = store.lastStoreError {
                        ErrorBanner(error)
                    }

                    VStack(alignment: .leading, spacing: NexusSpace.sm) {
                        Text(CoreL10n.string("说明")).font(.subheadline.weight(.semibold)).foregroundStyle(Color.nexusTextPrimary)
                        Text(CoreL10n.string("· 删除实例只清除本机的网站数据、Keychain 配对凭据与缓存，不会撤销电脑端设备配对。\n· 如需彻底断开，请在电脑端 DSH「移动访问」的设备列表中撤销。\n· 修改实例地址会清除该实例本地数据并要求重新配对。\n· 不会在原生界面索要 DSH 密码；不会跳过或绕过 HTTPS 证书校验。"))
                            .font(NexusFont.caption2)
                            .foregroundStyle(Color.nexusTextSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(NexusSpace.md)
            .nexusGlass(radius: 18)
                }
                .padding(NexusSpace.lg)
            }
            .background(NexusBackdrop())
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

    private func instanceCard(_ instance: DSHInstance) -> some View {
        let status = store.status(for: instance.id)
        let isActive = store.activeID == instance.id
        return HStack(alignment: .top, spacing: NexusSpace.sm) {
            Button {
                dismiss()
                onOpen(instance.id)
            } label: {
                HStack(alignment: .top, spacing: NexusSpace.md) {
                    Circle()
                        .fill(dshStatusColor(status))
                        .frame(width: 10, height: 10)
                        .padding(.top, NexusSpace.xs)
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        HStack(spacing: NexusSpace.sm) {
                            Text(instance.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.nexusTextPrimary)
                                .lineLimit(1)
                            if isActive {
                                Text(CoreL10n.string("当前"))
                                    .font(NexusFont.caption2.weight(.semibold))
                                    .foregroundStyle(Color.nexusAccent)
                                    .padding(.horizontal, NexusSpace.sm)
                                    .padding(.vertical, NexusSpace.xxs)
                                    .background(Capsule().fill(NexusStateTint.accent))
                            }
                        }
                        Text(instance.origin)
                            .font(.caption)
                            .foregroundStyle(Color.nexusTextSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(CoreL10n.format("dsh.console.instance_status", status.label) + (instance.needsPairing ? " · " + CoreL10n.string("待配对") : ""))
                            .font(NexusFont.caption2)
                            .foregroundStyle(Color.nexusTextSecondary)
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
                    .foregroundStyle(Color.nexusTextSecondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
        }
        .padding(NexusSpace.md)
        .nexusGlass(radius: 18)
    }
}

// MARK: - Add instance

struct DSHAddInstanceView: View {
    @ObservedObject var store: DSHInstanceStore
    var onSaved: (DSHInstance) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss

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
    @FocusState private var focusedField: Field?

    enum Field: Hashable { case name, link, origin, code }

    var body: some View {
        ScrollViewReader { proxy in
        List {
            Section {
                TextField(CoreL10n.string("例如：家里 Mac / 云端服务器"), text: $name)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: .name)
            } header: {
                Text(CoreL10n.string("实例名称（可选）"))
            } footer: {
                Text(CoreL10n.string("仅用于在 Nexus 中区分不同实例，不会发送给服务器。"))
            }
            .listRowBackground(Color.clear)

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
            .listRowBackground(Color.clear)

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
                        pairingSummary(pairing)
                    }
                    if let scanError {
                        ErrorBanner(scanError)
                    }
                } header: {
                    Text(CoreL10n.string("扫码配对"))
                } footer: {
                    Text(CoreL10n.string("在电脑端 DSH「移动访问」中选择当前 HTTPS 通道，点“生成配对二维码”并保持窗口打开，然后用上方按钮扫码。配对链接含一次性配对码，请勿截图或分享。"))
                }
                .listRowBackground(Color.clear)
            case .link:
                Section {
                    TextField("https://…/mobile-access/pair#…", text: $linkText, axis: .vertical)
                        .lineLimit(2...4)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.system(.footnote, design: .monospaced))
                        .focused($focusedField, equals: .link)
                    if let pairing = preview {
                        pairingSummary(pairing)
                    }
                    if let liveError {
                        ErrorBanner(liveError)
                    }
                } header: {
                    Text(CoreL10n.string("粘贴配对链接"))
                } footer: {
                    Text(CoreL10n.string("粘贴电脑端生成的配对链接、DSH 网页版启动链接（含 ?token=，如 http://120.53.91.20/dsh/?token=…），或 Nexus 深链。"))
                }
                .listRowBackground(Color.clear)
            case .manual:
                Section {
                    TextField(CoreL10n.string("https://主机:端口"), text: $originText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.system(.footnote, design: .monospaced))
                        .focused($focusedField, equals: .origin)
                    TextField(CoreL10n.string("配对码（可留空）"), text: $codeText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.footnote, design: .monospaced))
                        .privacySensitive()
                        .focused($focusedField, equals: .code)
                    if let pairing = preview {
                        pairingSummary(pairing)
                    }
                    if let liveError {
                        ErrorBanner(liveError)
                    }
                } header: {
                    Text(CoreL10n.string("地址 + 配对码"))
                } footer: {
                    Text(CoreL10n.string("只接受 https:// 地址（不带路径、参数或账号密码）。8 位登录码不是配对码；留空配对码时，会打开配对页面在网页内输入。"))
                }
                .listRowBackground(Color.clear)
            }

            Section {
                Text(CoreL10n.string("Nexus 只通过系统 WebKit 校验 HTTPS 证书，不会跳过或绕过证书错误；不会在原生界面索要 DSH 密码。配对码仅保存在 Keychain，配对成功后自动删除；每个实例使用独立的网站数据存储。"))
                    .font(NexusFont.caption2)
                    .foregroundStyle(Color.nexusTextSecondary)
            }
            .listRowBackground(Color.clear)

            if isSaving {
                Section {
                    HStack(spacing: NexusSpace.md) {
                        ProgressView()
                        Text(CoreL10n.string("正在验证 DSH 网关…")).font(.caption).foregroundStyle(Color.nexusTextSecondary)
                    }
                }
                .listRowBackground(Color.clear)
            }
            if let saveError {
                Section {
                    ErrorBanner(saveError)
                }
                .listRowBackground(Color.clear)
                .id("dsh-save-error")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NexusBackdrop())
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
        .onChange(of: saveError) { _, newValue in
            guard newValue != nil else { return }
            focusErrorField()
            withAnimation { proxy.scrollTo("dsh-save-error", anchor: .bottom) }
        }
        }
    }

    private func focusErrorField() {
        switch mode {
        case .scan:
            focusedField = nil
        case .link:
            focusedField = .link
        case .manual:
            focusedField = originText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .origin : .code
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
    private func pairingSummary(_ pairing: DSHPairing) -> some View {
        VStack(alignment: .leading, spacing: NexusSpace.xs) {
            Text(CoreL10n.format("dsh.console.pair_instance", pairing.origin.serialized))
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.nexusTextPrimary)
            Text(CoreL10n.string(pairing.directWebEntry ? "网页版启动链接已就绪（一次性 token，只保存到 Keychain；首次打开后 Cookie 持久化）" : (pairing.hasCode ? "配对码已就绪（一次性，只保存到 Keychain）" : "未提供配对码（将在 DSH 页面内配对）")))
                .font(NexusFont.caption2)
                .foregroundStyle(Color.nexusTextSecondary)
            if pairing.requiresRemoteCA {
                Text(CoreL10n.string("该配对码来自自建证书通道。请先安装并完全信任对应证书，否则无法加载远程桌面。"))
                    .font(NexusFont.caption2)
                    .foregroundStyle(Color.nexusWarning)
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
        do {
            return try DSHPairing.parsePairLink(trimmed)
        } catch {
            return try DSHPairing.parseWebLink(trimmed)
        }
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
                let fallbackName: String?
                if pairing.directWebEntry {
                    fallbackName = suggested ?? pairing.origin.displayHost
                } else {
                    let info = try await DSHPreflight.verify(origin: pairing.origin)
                    fallbackName = suggested ?? info.deviceName
                }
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
        List {
            Section(CoreL10n.string("实例名称")) {
                TextField(CoreL10n.string("实例名称"), text: $name)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .listRowBackground(Color.clear)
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
            .listRowBackground(Color.clear)
            Section {
                Button(role: .destructive) {
                    showResetConfirm = true
                } label: {
                    Label(CoreL10n.string("清除登录与缓存并重新配对"), systemImage: "trash.slash")
                }
            } footer: {
                Text(CoreL10n.string("只清除本机数据，不会撤销电脑端的设备配对。"))
            }
            .listRowBackground(Color.clear)
            if let errorText {
                Section {
                    ErrorBanner(errorText)
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(NexusBackdrop())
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

    var body: some View {
        Button(action: open) {
            HStack(spacing: NexusSpace.md) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.nexusAccent)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(NexusStateTint.accent))
                VStack(alignment: .leading, spacing: NexusSpace.xs) {
                    Text(CoreL10n.string("DSH 控制台"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.nexusTextPrimary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(Color.nexusTextSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.nexusTextSecondary)
            }
            .padding(NexusSpace.md)
            .nexusGlass(radius: 18)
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
