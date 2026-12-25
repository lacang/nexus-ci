#if os(iOS)
import SwiftUI

/// DSH 中心页：一级入口「DSH」，包含三类入口：
/// 本机 DSH（原生）、Mac 工作台（原生）、远程桌面（DSH 控制台 / WKWebView）。
struct DSHHubView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store = DSHInstanceStore.shared
    @State private var showAdd = false
    @State private var showManage = false
    @State private var nativeServerRequested = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: NexusSpace.md) {
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        Text(CoreL10n.string("DSH"))
                            .font(NexusFont.largeTitle)
                            .foregroundStyle(Color.nexusTextPrimary)
                        Text(CoreL10n.string("本机 DSH、Mac 工作台与远程桌面"))
                            .font(NexusFont.footnote)
                            .foregroundStyle(Color.nexusTextSecondary)
                    }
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
                        .padding(.horizontal, NexusSpace.md)
                        .padding(.vertical, NexusSpace.sm)
                        .background(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous).fill(Color.nexusSurface))
                    }

                    VStack(alignment: .leading, spacing: NexusSpace.sm) {
                        Text(CoreL10n.string("本机与 Mac 工作台"))
                            .font(NexusFont.headline)
                            .foregroundStyle(Color.nexusTextPrimary)
                        NavigationLink {
                            DSHServerView(model: model)
                        } label: {
                            nativeCardLabel(
                                title: CoreL10n.string("本机 DSH"),
                                subtitle: CoreL10n.string("会话、任务、文件、定时与用量（原生）"),
                                systemImage: "server.rack"
                            )
                        }
                        .buttonStyle(.plain)
                        NavigationLink {
                            DSHMacView(model: model)
                        } label: {
                            nativeCardLabel(
                                title: CoreL10n.string("Mac 工作台"),
                                subtitle: CoreL10n.string("Mac 任务、文件、会话与模型（原生）"),
                                systemImage: "laptopcomputer"
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    VStack(alignment: .leading, spacing: NexusSpace.sm) {
                        Text(CoreL10n.string("远程桌面"))
                            .font(NexusFont.headline)
                            .foregroundStyle(Color.nexusTextPrimary)
                        Text(CoreL10n.string("通过 DSH 控制台打开电脑端界面，支持配对、多实例、扫码、文件保存与网站数据隔离。"))
                            .font(NexusFont.footnote)
                            .foregroundStyle(Color.nexusTextSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        DSHHomeCard(store: store, open: {
                            if store.instances.isEmpty { showAdd = true } else { DSHCoordinator.shared.open() }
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
                                    .background(RoundedRectangle(cornerRadius: NexusRadius.lg, style: .continuous).fill(Color.nexusSurface))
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
            .background(Color.nexusBackground.ignoresSafeArea())
            .navigationTitle(CoreL10n.string("DSH"))
            .nexusGlobalToolbar(model)
            .sheet(isPresented: $showAdd) {
                NavigationStack {
                    DSHAddInstanceView(store: store, onSaved: { instance in
                        showAdd = false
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

    private func nativeCardLabel(title: String, subtitle: String, systemImage: String) -> some View {
        HStack(alignment: .top, spacing: NexusSpace.md) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(Color.nexusAgentDsh)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(NexusFont.body.weight(.semibold))
                    .foregroundStyle(Color.nexusTextPrimary)
                Text(subtitle)
                    .font(NexusFont.caption)
                    .foregroundStyle(Color.nexusTextSecondary)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(Color.nexusTextTertiary)
        }
        .padding(NexusSpace.lg)
        .background(RoundedRectangle(cornerRadius: NexusRadius.lg, style: .continuous).fill(Color.nexusSurface))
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
