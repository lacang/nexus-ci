#if canImport(SwiftUI)
import SwiftUI
import NexusHermesKit

public struct HermesConfigEnvView: View {
    @ObservedObject var caps: HermesCapabilitiesModel

    public init(caps: HermesCapabilitiesModel) {
        self.caps = caps
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HermesSpace.lg) {
                HermesInlineMessage(L10n.string("config.readonlyNote"))
                if !caps.isConfigured {
                    HermesEmptyState(
                        L10n.string("servers.needConnection"),
                        systemImage: "slider.horizontal.3",
                        description: L10n.string("servers.connect.description"),
                        actionTitle: L10n.string("servers.connectAction"),
                        action: { HermesWorkspaceModel.shared.showConnectionSheet = true }
                    )
                } else if caps.isLoadingConfigEnv && caps.config == nil && caps.env.isEmpty {
                    HermesLoadingRow(L10n.string("config.loading"))
                } else if let error = caps.errorMessage {
                    HermesErrorBanner(error) {
                        Task { await caps.loadConfigEnv() }
                    }
                } else {
                    modelSummary
                    configSection
                    envSection
                }
            }
            .padding(HermesSpace.md)
        }
        .background(HermesPalette.background.ignoresSafeArea())
        .navigationTitle(Text(L10n.string("config.title")))
        .task { await caps.loadConfigEnv() }
        .refreshable { await caps.loadConfigEnv() }
    }

    private var modelSummary: some View {
        VStack(alignment: .leading, spacing: HermesSpace.sm) {
            HermesSectionTitle(L10n.string("config.modelSummary"))
            if let info = caps.modelInfo {
                HStack {
                    Text(L10n.string("config.provider"))
                        .font(HermesFont.caption)
                        .foregroundStyle(HermesPalette.textSecondary)
                    Text(verbatim: info.provider.isEmpty ? L10n.string("common.unknown") : info.provider)
                        .font(HermesFont.footnote)
                    Spacer()
                }
                HStack {
                    Text(L10n.string("config.model"))
                        .font(HermesFont.caption)
                        .foregroundStyle(HermesPalette.textSecondary)
                    Text(verbatim: info.model)
                        .font(HermesFont.footnote)
                        .textSelection(.enabled)
                    Spacer()
                }
            } else {
                Text(L10n.string("diagnostics.unknown"))
                    .font(HermesFont.footnote)
                    .foregroundStyle(HermesPalette.textSecondary)
            }
        }
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous).fill(HermesPalette.surface))
    }

    private var configSection: some View {
        VStack(alignment: .leading, spacing: HermesSpace.sm) {
            HermesSectionTitle(L10n.string("config.raw"))
            if caps.config == nil {
                Text(L10n.string("config.noConfig"))
                    .font(HermesFont.footnote)
                    .foregroundStyle(HermesPalette.textSecondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(verbatim: caps.redactedConfigText)
                        .font(HermesFont.monoSmall)
                        .foregroundStyle(HermesPalette.textPrimary)
                        .textSelection(.enabled)
                        .padding(HermesSpace.sm)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous).fill(HermesPalette.codeBackground))
            }
        }
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous).fill(HermesPalette.surface))
    }

    private var envSection: some View {
        VStack(alignment: .leading, spacing: HermesSpace.sm) {
            HermesSectionTitle(L10n.string("config.env"))
            if caps.envRows.isEmpty {
                Text(L10n.string("config.noEnv"))
                    .font(HermesFont.footnote)
                    .foregroundStyle(HermesPalette.textSecondary)
            } else {
                ForEach(Array(caps.envRows.enumerated()), id: \.offset) { _, row in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: HermesSpace.xs) {
                            Text(verbatim: row.key)
                                .font(HermesFont.monoSmall)
                                .foregroundStyle(HermesPalette.textPrimary)
                            if row.info.isSet {
                                HermesStatusPill(L10n.string("config.env.set"), tone: .success)
                            } else {
                                HermesStatusPill(L10n.string("config.env.unset"), tone: .neutral)
                            }
                            Spacer(minLength: 0)
                            HermesStatusPill(L10n.string("config.env.redacted"), tone: .neutral)
                        }
                        if let provider = row.info.providerLabel ?? row.info.provider, !provider.isEmpty {
                            Text(provider)
                                .font(HermesFont.caption2)
                                .foregroundStyle(HermesPalette.textSecondary)
                        }
                        if let value = row.info.redactedValue, !value.isEmpty {
                            Text(verbatim: value)
                                .font(HermesFont.monoSmall)
                                .foregroundStyle(HermesPalette.textSecondary)
                                .textSelection(.enabled)
                        }
                        if let description = row.info.description, !description.isEmpty {
                            Text(description)
                                .font(HermesFont.caption2)
                                .foregroundStyle(HermesPalette.textTertiary)
                        }
                    }
                    .padding(.vertical, HermesSpace.xs)
                }
                Text(L10n.string("config.env.revealUnsupported"))
                    .font(HermesFont.caption2)
                    .foregroundStyle(HermesPalette.textTertiary)
            }
        }
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous).fill(HermesPalette.surface))
    }
}
#endif
