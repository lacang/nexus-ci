#if canImport(SwiftUI)
import SwiftUI
import NexusHermesKit
import NexusDesignTokens

struct HermesSettingsRow: View {
    let title: String
    let subtitle: String?
    let systemImage: String

    init(title: String, subtitle: String? = nil, systemImage: String) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: HermesSpace.sm) {
            Image(systemName: systemImage)
                .font(.body)
                .foregroundStyle(HermesPalette.accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(HermesFont.body)
                    .foregroundStyle(HermesPalette.textPrimary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(HermesFont.caption)
                        .foregroundStyle(HermesPalette.textSecondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

public struct HermesSettingsView: View {
    @ObservedObject var workspace: HermesWorkspaceModel
    @StateObject private var caps = HermesCapabilitiesModel()
    @Environment(\.dismiss) private var dismiss
    @State private var showDiagnostics = false
    @State private var showAbout = false

    public init(workspace: HermesWorkspaceModel) {
        self.workspace = workspace
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        HermesServersView(workspace: workspace)
                    } label: {
                        HermesSettingsRow(
                            title: L10n.string("settings.servers"),
                            subtitle: workspace.currentServerName,
                            systemImage: "server.rack"
                        )
                    }
                    Button {
                        showDiagnostics = true
                    } label: {
                        HermesSettingsRow(
                            title: L10n.string("diagnostics.title"),
                            subtitle: nil,
                            systemImage: "stethoscope"
                        )
                    }
                    .buttonStyle(.plain)
                } header: {
                    Text(L10n.string("settings.section.connection"))
                }
                .listRowBackground(Color.clear)

                Section {
                    NavigationLink {
                        HermesSessionManagementView(workspace: workspace)
                    } label: {
                        HermesSettingsRow(
                            title: L10n.string("settings.sessionManagement"),
                            subtitle: nil,
                            systemImage: "list.bullet.rectangle"
                        )
                    }
                } header: {
                    Text(L10n.string("settings.section.sessions"))
                }
                .listRowBackground(Color.clear)

                Section {
                    NavigationLink {
                        HermesModelSettingsView(workspace: workspace, caps: caps)
                    } label: {
                        HermesSettingsRow(title: L10n.string("settings.models"), subtitle: nil, systemImage: "cpu")
                    }
                    NavigationLink {
                        HermesSkillsView(caps: caps)
                    } label: {
                        HermesSettingsRow(title: L10n.string("settings.skills"), subtitle: nil, systemImage: "sparkles.rectangle.stack")
                    }
                    NavigationLink {
                        HermesMCPView(caps: caps)
                    } label: {
                        HermesSettingsRow(title: L10n.string("settings.mcp"), subtitle: nil, systemImage: "wrench.and.screwdriver")
                    }
                    NavigationLink {
                        HermesPluginsView(caps: caps)
                    } label: {
                        HermesSettingsRow(title: L10n.string("settings.plugins"), subtitle: nil, systemImage: "puzzlepiece.extension")
                    }
                    NavigationLink {
                        HermesAutomationsView(caps: caps)
                    } label: {
                        HermesSettingsRow(title: L10n.string("settings.automations"), subtitle: nil, systemImage: "clock.arrow.circlepath")
                    }
                    NavigationLink {
                        HermesConfigEnvView(caps: caps)
                    } label: {
                        HermesSettingsRow(title: L10n.string("settings.configEnv"), subtitle: nil, systemImage: "slider.horizontal.3")
                    }
                } header: {
                    Text(L10n.string("settings.section.capabilities"))
                } footer: {
                    if !caps.isConfigured {
                        Text(L10n.string("servers.tokenMissing"))
                            .font(HermesFont.caption)
                            .foregroundStyle(HermesPalette.textTertiary)
                    }
                }
                .listRowBackground(Color.clear)

                Section {
                    Button {
                        showAbout = true
                    } label: {
                        HermesSettingsRow(title: L10n.string("settings.about"), subtitle: nil, systemImage: "info.circle")
                    }
                    .buttonStyle(.plain)
                } header: {
                    Text(L10n.string("settings.section.about"))
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(NexusBackdrop())
            .navigationTitle(Text(L10n.string("settings.title")))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text(L10n.string("common.close"))
                    }
                }
            }
            .task {
                caps.configure(http: workspace.currentHTTPClient)
            }
            .onChange(of: workspace.isConnected) { _ in
                caps.configure(http: workspace.currentHTTPClient)
            }
            .onChange(of: workspace.activeServerID) { _ in
                caps.configure(http: workspace.currentHTTPClient)
            }
            .sheet(isPresented: $workspace.showConnectionSheet) {
                HermesConnectionSheet(model: workspace)
            }
            .sheet(isPresented: $showDiagnostics) {
                HermesDiagnosticsView(model: workspace)
            }
            .sheet(isPresented: $showAbout) {
                HermesAboutView()
            }
        }
    }
}
#endif
