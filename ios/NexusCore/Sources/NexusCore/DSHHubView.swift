#if os(iOS)
import SwiftUI
import NexusDesignTokens
import NexusDesignTokens

/// DSH 中心页：一级入口「DSH」，包含三类入口：
/// 本机 DSH（原生）、Mac 工作台（原生）、远程桌面（DSH 控制台 / WKWebView）。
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
                    // 0.6.1 language: one short title + one subdued line, no grey paragraphs.
                    NexusGlassSectionHeader(CoreL10n.string("DSH"), subtitle: CoreL10n.string("本机 DSH、Mac 工作台与远程桌面"))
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
                        NexusGlassSectionHeader(CoreL10n.string("本机与 Mac 工作台"), style: .compact)
                        // 0.6.1 feature tile → entry card: glass radius 18, accent icon, chevron.
                        NexusGlassEntryCard(
                            systemImage: "server.rack",
                            title: CoreL10n.string("本机 DSH"),
                            subtitle: CoreL10n.string("会话、任务、文件、定时与用量（原生）"),
                            action: { nativeServerRequested = true }
                        )
                        NexusGlassEntryCard(
                            systemImage: "laptopcomputer",
                            title: CoreL10n.string("Mac 工作台"),
                            subtitle: CoreL10n.string("Mac 任务、文件、会话与模型（原生）"),
                            action: { nativeMacRequested = true }
                        )
                    }

                    VStack(alignment: .leading, spacing: NexusSpace.sm) {
                        NexusGlassSectionHeader(CoreL10n.string("远程桌面"), style: .compact)
                        // Long explanation folded into a detail disclosure, not on the first screen.
                        DisclosureGroup(CoreL10n.string("详情")) {
                            Text(CoreL10n.string("通过 DSH 控制台打开电脑端界面，支持配对、多实例、扫码、文件保存与网站数据隔离。"))
                                .font(NexusFont.footnote)
                                .foregroundStyle(Color.nexusTextSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(NexusFont.footnote)
                        .foregroundStyle(Color.nexusTextSecondary)
                        .padding(.horizontal, NexusSpace.xs)
                        DSHHomeCard(store: store, open: {
                            if store.instances.isEmpty { store.addPresented = true } else { DSHCoordinator.shared.open() }
                        })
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
                            Button {
                                showManage = true
                            } label: {
                                Label(CoreL10n.string("管理 DSH 实例"), systemImage: "slider.horizontal.3")
                                    .font(NexusFont.footnote.weight(.semibold))
                            }
                        }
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

    /// Keep the active instance warm while the DSH hub is visible (reuses F-17's 1-session pool).
    private func prewarmActiveInstanceIfNeeded() {
        guard !store.consolePresented, let active = store.activeInstance else { return }
        DSHWebSessionPool.shared.prewarm(instance: active, store: store)
    }

    /// Native session/task deep links open the native DSH server view (session/task target).
    private func consumeNativeRoute() {
        guard model.pendingNativeSessionID != nil || model.pendingNativeTaskID != nil else { return }
        // The native DSH server view consumes and clears the pending session/task route.
        nativeServerRequested = true
    }

}

/// 仅 iOS 17+ 呈现 DSH 控制台；最低部署目标 17.0，无旧系统分支。
struct DSHConsolePresenter: ViewModifier {
    @ObservedObject var store: DSHInstanceStore

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: $store.consolePresented, onDismiss: {
            store.consoleDidDismiss()
        }) {
            DSHConsoleView(store: store)
        }
    }
}
#endif
