#if os(iOS)
import SwiftUI

/// DSH 中心页：原生 DSH Server / DSH Mac 入口 + 明确标注的 DSH 桌面版（WKWebView）。
struct DSHHubView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store = DSHInstanceStore.shared
    @State private var showAdd = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: NexusSpace.md) {
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        Text(CoreL10n.string("DSH"))
                            .font(NexusFont.largeTitle)
                            .foregroundStyle(Color.nexusTextPrimary)
                        Text(CoreL10n.string("原生 DSH 能力与内嵌桌面前端控制台"))
                            .font(NexusFont.footnote)
                            .foregroundStyle(Color.nexusTextSecondary)
                    }
                    .padding(.top, NexusSpace.sm)

                    VStack(alignment: .leading, spacing: NexusSpace.sm) {
                        Text(CoreL10n.string("DSH 工作台"))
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
                        Text(CoreL10n.string("远程桌面工作台"))
                            .font(NexusFont.headline)
                            .foregroundStyle(Color.nexusTextPrimary)
                        Text(CoreL10n.string("通过远程桌面打开电脑端完整的 DSH 工作台，支持配对、多实例、扫码、文件保存与网站数据隔离。"))
                            .font(NexusFont.footnote)
                            .foregroundStyle(Color.nexusTextSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        DSHHomeCard(store: store, open: {
                            if store.instances.isEmpty { showAdd = true } else { store.consolePresented = true }
                        })
                        if !store.instances.isEmpty {
                            ForEach(store.instances) { instance in
                                Button {
                                    store.setActive(instance.id)
                                    store.consolePresented = true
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
                        }
                    }
                }
                .padding(.horizontal, NexusSpace.md)
                .padding(.bottom, NexusSpace.xl)
            }
            .background(Color.nexusBackground.ignoresSafeArea())
            .navigationTitle(CoreL10n.string("DSH 工作台"))
            .nexusGlobalToolbar(model)
            .sheet(isPresented: $showAdd) {
                NavigationStack {
                    DSHAddInstanceView(store: store, onSaved: { instance in
                        store.setActive(instance.id)
                        showAdd = false
                        store.consolePresented = true
                    })
                }
            }
        }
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

/// 仅 iOS 17+ 呈现 DSH 控制台；iOS 16 保留 App 但 DSH 桌面版不可用。
struct DSHConsolePresenter: ViewModifier {
    @ObservedObject var store: DSHInstanceStore

    func body(content: Content) -> some View {
        Group {
            if #available(iOS 17.0, *) {
                content.fullScreenCover(isPresented: $store.consolePresented) {
                    DSHConsoleView(store: store)
                }
            } else {
                content
            }
        }
    }
}
#endif
