#if canImport(SwiftUI)
import SwiftUI
import NexusHermesKit

public struct HermesPluginsView: View {
    @ObservedObject var caps: HermesCapabilitiesModel

    public init(caps: HermesCapabilitiesModel) {
        self.caps = caps
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: HermesSpace.md) {
                HermesInlineMessage(L10n.string("plugins.installNote"))
                if !caps.isConfigured {
                    HermesEmptyState(
                        L10n.string("servers.needConnection"),
                        systemImage: "puzzlepiece.extension",
                        description: L10n.string("servers.connect.description"),
                        actionTitle: L10n.string("servers.connectAction"),
                        action: { HermesWorkspaceModel.shared.showConnectionSheet = true }
                    )
                } else if caps.isLoadingPlugins && caps.dashboardPlugins.isEmpty && caps.agentPlugins.isEmpty {
                    HermesLoadingRow(L10n.string("plugins.loading"))
                } else if let error = caps.errorMessage {
                    HermesErrorBanner(error) {
                        Task { await caps.loadPlugins() }
                    }
                } else {
                    section(title: L10n.string("plugins.dashboard"), items: caps.dashboardPlugins, readOnly: true)
                    section(title: L10n.string("plugins.installed"), items: caps.agentPlugins, readOnly: false)
                    if caps.dashboardPlugins.isEmpty && caps.agentPlugins.isEmpty {
                        HermesEmptyState(
                            L10n.string("plugins.empty"),
                            systemImage: "puzzlepiece.extension",
                            description: L10n.string("plugins.note")
                        )
                    }
                }
            }
            .padding(HermesSpace.md)
        }
        .background(HermesPalette.background.ignoresSafeArea())
        .navigationTitle(Text(L10n.string("settings.plugins")))
        .task { await caps.loadPlugins() }
        .refreshable { await caps.loadPlugins() }
    }

    @ViewBuilder
    private func section(title: String, items: [HermesPluginItem], readOnly: Bool) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: HermesSpace.sm) {
                HermesSectionTitle(title)
                ForEach(items) { plugin in
                    pluginRow(plugin, readOnly: readOnly)
                }
            }
        }
    }

    private func pluginRow(_ plugin: HermesPluginItem, readOnly: Bool) -> some View {
        VStack(alignment: .leading, spacing: HermesSpace.xs) {
            HStack(alignment: .firstTextBaseline, spacing: HermesSpace.sm) {
                Text(verbatim: plugin.label)
                    .font(HermesFont.headline)
                    .foregroundStyle(HermesPalette.textPrimary)
                HermesStatusPill(
                    L10n.string(plugin.enabled ? "plugins.enabled" : "plugins.disabled"),
                    tone: plugin.enabled ? .success : .neutral
                )
                if readOnly {
                    HermesStatusPill(L10n.string("plugins.readOnly"), tone: .neutral)
                }
                Spacer(minLength: 0)
            }
            if plugin.label != plugin.name {
                Text(verbatim: plugin.name)
                    .font(HermesFont.caption2)
                    .foregroundStyle(HermesPalette.textTertiary)
            }
            HStack(spacing: HermesSpace.xs) {
                if let version = plugin.version, !version.isEmpty {
                    Text(verbatim: version)
                        .font(HermesFont.caption2)
                        .foregroundStyle(HermesPalette.textTertiary)
                }
                if let source = plugin.source, !source.isEmpty {
                    Text(source)
                        .font(HermesFont.caption2)
                        .foregroundStyle(HermesPalette.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if !readOnly {
                    Button {
                        Task { await caps.setPluginEnabled(plugin, enabled: !plugin.enabled) }
                    } label: {
                        if caps.busyPlugins.contains(plugin.name) {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(L10n.string(plugin.enabled ? "common.disable" : "common.enable"))
                                .font(HermesFont.caption)
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(caps.busyPlugins.contains(plugin.name))
                }
            }
        }
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous).fill(HermesPalette.surface))
    }
}
#endif
