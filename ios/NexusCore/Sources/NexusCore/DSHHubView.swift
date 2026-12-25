#if os(iOS)
import SwiftUI
import NexusDesignTokens

/// DSH 中心页：一级入口「DSH」。
/// 完整功能通过 WKWebView 套壳（DSH 网页版）；原生保留简单的会话/对话/定时/模型基础页。
struct DSHHubView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store = DSHInstanceStore.shared
    @State private var showManage = false
    @State private var nativeServerRequested = false
    @State private var nativeMacRequested = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: NexusSpace.md) {
                    NexusGlassSectionHeader(CoreL10n.string("DSH"), subtitle: CoreL10n.string("基础功能原生，完整功能网页版"))
                        .padding(.top, NexusSpace.sm)

                    ConnectionOverviewBar(model: model)

                    if let notice = model.dshDeepLinkNotice {
                        HStack(spacing: NexusSpace.sm) {
                            Image(systemName: "link").foregroundStyle(Color.nexusAccent)
                            Text(notice).font(NexusFont.caption).foregroundStyle(Color.nexusTextPrimary)
                            Spacer(minLength: 0)
                            Button(CoreL10n.string("知道了")) { model.dshDeepLinkNotice = nil }
                                .font(NexusFont.caption)
                        }
                        .padding(NexusSpace.md)
                        .nexusGlass(radius: 18)
                    }

                    VStack(alignment: .leading, spacing: NexusSpace.sm) {
                        NexusGlassSectionHeader(CoreL10n.string("完整功能（网页版）"), style: .compact)
                        NexusGlassEntryCard(
                            systemImage: "globe",
                            title: CoreL10n.string("完整功能（网页版）"),
                            subtitle: CoreL10n.string("会话、终端、插件、定时、团队、设置与面板（WKWebView，免二次登录）"),
                            action: openFullWeb
                        )
                        if !store.instances.isEmpty {
                            ForEach(store.instances) { instance in
                                Button {
                                    DSHCoordinator.shared.open(instanceID: instance.id)
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(instance.name)
                                                .font(NexusFont.body)
                                                .foregroundStyle(Color.nexusTextPrimary)
                                            Text(instance.origin)
                                                .font(NexusFont.caption2)
                                                .foregroundStyle(Color.nexusTextSecondary)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "chevron.right")
                                            .font(.caption)
                                            .foregroundStyle(Color.nexusTextTertiary)
                                    }
                                    .padding(NexusSpace.md)
                                    .nexusGlass(radius: 18)
                                }
                                .buttonStyle(.plain)
                            }
                            HStack(spacing: NexusSpace.md) {
                                Button {
                                    store.addPresented = true
                                } label: {
                                    Label(CoreL10n.string("添加实例"), systemImage: "plus.circle")
                                        .font(NexusFont.footnote.weight(.semibold))
                                }
                                Button {
                                    showManage = true
                                } label: {
                                    Label(CoreL10n.string("管理 DSH 实例"), systemImage: "slider.horizontal.3")
                                        .font(NexusFont.footnote.weight(.semibold))
                                }
                            }
                        } else {
                            Text(CoreL10n.string("首次使用请扫码配对，或粘贴 DSH 网页版启动链接（含 ?token=）完成登录态注入；之后重启 App 保持登录。"))
                                .font(NexusFont.caption2)
                                .foregroundStyle(Color.nexusTextSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, NexusSpace.xs)
                        }
                    }

                    VStack(alignment: .leading, spacing: NexusSpace.sm) {
                        NexusGlassSectionHeader(CoreL10n.string("基础功能（原生）"), style: .compact)
                        NexusGlassEntryCard(
                            systemImage: "server.rack",
                            title: CoreL10n.string("本机 DSH"),
                            subtitle: CoreL10n.string("会话、流式对话、模型选择、定时与用量（原生）"),
                            action: { nativeServerRequested = true }
                        )
                        NexusGlassEntryCard(
                            systemImage: "laptopcomputer",
                            title: CoreL10n.string("Mac 工作台"),
                            subtitle: CoreL10n.string("Mac 任务、文件、会话与模型（原生）"),
                            action: { nativeMacRequested = true }
                        )
                    }
                }
                .padding(.horizontal, NexusSpace.md)
                .padding(.bottom, NexusSpace.xl)
            }
            .background(NexusBackdrop())
            .navigationTitle(CoreL10n.string("DSH"))
            .nexusGlobalToolbar(model)
            .sheet(isPresented: $store.addPresented) {
                NavigationStack {
                    DSHAddInstanceView(store: store, onSaved: { instance in
                        store.addPresented = false
                        DispatchQueue.main.async { DSHCoordinator.shared.open(instanceID: instance.id) }
                    })
                }
            }
            .sheet(isPresented: $showManage) {
                DSHInstanceManagerView(store: store)
            }
            .task(id: store.activeID) {
                prewarmActiveInstanceIfNeeded()
            }
            .navigationDestination(isPresented: $nativeServerRequested) {
                DSHServerView(model: model)
            }
            .navigationDestination(isPresented: $nativeMacRequested) {
                DSHMacView(model: model)
            }
            .onChange(of: model.pendingNativeSessionID) { _ in consumeNativeRoute() }
            .onChange(of: model.pendingNativeTaskID) { _ in consumeNativeRoute() }
            .onAppear { consumeNativeRoute() }
        }
    }

    private func openFullWeb() {
        if store.instances.isEmpty {
            store.addPresented = true
        } else {
            DSHCoordinator.shared.open()
        }
    }

    private func prewarmActiveInstanceIfNeeded() {
        guard !store.consolePresented, let active = store.activeInstance else { return }
        DSHWebSessionPool.shared.prewarm(instance: active, store: store)
    }

    private func consumeNativeRoute() {
        guard model.pendingNativeSessionID != nil || model.pendingNativeTaskID != nil else { return }
        nativeServerRequested = true
    }
}

/// 仅 iOS 17+ 呈现 DSH 控制台；最低部署目标 17.0，无旧系统分支。
struct DSHConsolePresenter: ViewModifier {
    @ObservedObject var store: DSHInstanceStore
    @ObservedObject var model: AppModel

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: $store.consolePresented, onDismiss: {
            store.consoleDidDismiss()
        }) {
            DSHConsoleView(store: store, onReturnNative: { sessionID in
                if let sessionID, !sessionID.isEmpty {
                    model.pendingNativeSessionID = sessionID
                }
                model.selectedTab = .dsh
            })
        }
    }
}
#endif
