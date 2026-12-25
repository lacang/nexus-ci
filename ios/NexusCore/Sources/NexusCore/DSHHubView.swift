#if os(iOS)
import SwiftUI

/// DSH 中心页：原生 DSH Server / DSH Mac 入口 + 明确标注的 DSH 桌面版（WKWebView）。
struct DSHHubView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store = DSHInstanceStore.shared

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
                        Text(CoreL10n.string("原生 DSH 能力"))
                            .font(NexusFont.headline)
                            .foregroundStyle(Color.nexusTextPrimary)
                        nativeCard(
                            title: CoreL10n.string("DSH Server（原生）"),
                            subtitle: CoreL10n.string("在对话页打开 DSH Server 会话、任务与文件能力"),
                            systemImage: "server.rack"
                        ) {
                            model.selectedTab = .chat
                            Task { await model.selectEngine(.dsh) }
                        }
                        nativeCard(
                            title: CoreL10n.string("DSH Mac（原生）"),
                            subtitle: CoreL10n.string("在对话页打开 DSH Mac 任务与文件能力"),
                            systemImage: "desktopcomputer"
                        ) {
                            model.selectedTab = .chat
                            Task { await model.selectEngine(.dshmac) }
                        }
                    }

                    VStack(alignment: .leading, spacing: NexusSpace.sm) {
                        Text(CoreL10n.string("DSH 桌面版（内嵌完整桌面前端，WebView）"))
                            .font(NexusFont.headline)
                            .foregroundStyle(Color.nexusTextPrimary)
                        Text(CoreL10n.string("DSH 桌面版使用 WKWebView 承载远程完整桌面 DSH 前端（/?frontend=stock），不是整 App 的网页套壳；支持配对、多实例、扫码、深链、原生文件保存与网站数据隔离。"))
                            .font(NexusFont.footnote)
                            .foregroundStyle(Color.nexusTextSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        DSHHomeCard(store: store, open: { store.consolePresented = true })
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
                                    .background(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous).fill(Color.nexusSurface))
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
            .navigationTitle(CoreL10n.string("DSH"))
        }
    }

    private func nativeCard(title: String, subtitle: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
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
            .padding(NexusSpace.md)
            .background(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous).fill(Color.nexusSurface))
        }
        .buttonStyle(.plain)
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
