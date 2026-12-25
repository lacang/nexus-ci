#if canImport(SwiftUI)
import SwiftUI
import NexusHermesKit

public struct HermesMCPView: View {
    @ObservedObject var caps: HermesCapabilitiesModel
    @State private var deleteTarget: MCPServer?

    public init(caps: HermesCapabilitiesModel) {
        self.caps = caps
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: HermesSpace.sm) {
                HermesInlineMessage(L10n.string("mcp.addNote"))
                if !caps.isConfigured {
                    HermesEmptyState(
                        L10n.string("servers.needConnection"),
                        systemImage: "wrench.and.screwdriver",
                        description: L10n.string("servers.connect.description"),
                        actionTitle: L10n.string("servers.connectAction"),
                        action: { HermesWorkspaceModel.shared.showConnectionSheet = true }
                    )
                } else if caps.isLoadingMCP && caps.mcpServers.isEmpty {
                    HermesLoadingRow(L10n.string("mcp.loading"))
                } else if let error = caps.errorMessage {
                    HermesErrorBanner(error) {
                        Task { await caps.loadMCP() }
                    }
                } else if caps.mcpServers.isEmpty {
                    HermesEmptyState(
                        L10n.string("mcp.empty"),
                        systemImage: "wrench.and.screwdriver",
                        description: L10n.string("mcp.note")
                    )
                } else {
                    ForEach(caps.mcpServers) { server in
                        serverRow(server)
                    }
                }
            }
            .padding(HermesSpace.md)
        }
        .background(HermesPalette.background.ignoresSafeArea())
        .navigationTitle(Text(L10n.string("settings.mcp")))
        .task { await caps.loadMCP() }
        .refreshable { await caps.loadMCP() }
        .alert(
            Text(L10n.string("mcp.deleteConfirm.title")),
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            )
        ) {
            Button(role: .destructive) {
                if let target = deleteTarget {
                    Task {
                        await caps.deleteMCP(target)
                        deleteTarget = nil
                    }
                }
            } label: {
                Text(L10n.string("mcp.delete"))
            }
            Button(role: .cancel) {
                deleteTarget = nil
            } label: {
                Text(L10n.string("common.cancel"))
            }
        } message: {
            Text(L10n.string("mcp.deleteConfirm.message"))
        }
    }

    private func serverRow(_ server: MCPServer) -> some View {
        VStack(alignment: .leading, spacing: HermesSpace.xs) {
            HStack(alignment: .firstTextBaseline, spacing: HermesSpace.sm) {
                Text(verbatim: server.name)
                    .font(HermesFont.headline)
                    .foregroundStyle(HermesPalette.textPrimary)
                HermesStatusPill(
                    L10n.string(server.enabled ? "mcp.enabled" : "mcp.disabled"),
                    tone: server.enabled ? .success : .neutral
                )
                Spacer(minLength: 0)
            }
            if let transport = server.transport, !transport.isEmpty {
                Text(transport)
                    .font(HermesFont.caption2)
                    .foregroundStyle(HermesPalette.textTertiary)
            }
            if let url = server.url, !url.isEmpty {
                Text(verbatim: url)
                    .font(HermesFont.monoSmall)
                    .foregroundStyle(HermesPalette.textSecondary)
                    .lineLimit(2)
            }
            if let command = server.command, !command.isEmpty {
                Text(verbatim: ([command] + server.args).joined(separator: " "))
                    .font(HermesFont.monoSmall)
                    .foregroundStyle(HermesPalette.textSecondary)
                    .lineLimit(2)
            }
            if let source = server.source ?? server.plugin, !source.isEmpty {
                Text(L10n.format("mcp.source", source))
                    .font(HermesFont.caption2)
                    .foregroundStyle(HermesPalette.textTertiary)
            }
            if let result = caps.mcpTestResults[server.name] {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.string("mcp.testResult"))
                        .font(HermesFont.caption.weight(.semibold))
                        .foregroundStyle(HermesPalette.textSecondary)
                    if result.ok == true {
                        HermesStatusPill(L10n.string("mcp.testSuccess"), tone: .success)
                        if let tools = result.tools?.arrayValue, !tools.isEmpty {
                            Text(L10n.format("mcp.toolsCount", Int64(tools.count)))
                                .font(HermesFont.caption2)
                                .foregroundStyle(HermesPalette.textSecondary)
                        }
                    } else {
                        Text(L10n.format("mcp.testFailed", result.error ?? ""))
                            .font(HermesFont.caption)
                            .foregroundStyle(HermesPalette.danger)
                    }
                }
            }
            HStack(spacing: HermesSpace.sm) {
                Button {
                    Task { await caps.setMCPEnabled(server, enabled: !server.enabled) }
                } label: {
                    Text(L10n.string(server.enabled ? "common.disable" : "common.enable"))
                        .font(HermesFont.caption)
                }
                .buttonStyle(.bordered)
                .disabled(caps.busyMCP.contains(server.name))
                Button {
                    Task { await caps.testMCP(server) }
                } label: {
                    if caps.busyMCP.contains(server.name) {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(L10n.string("mcp.test"))
                            .font(HermesFont.caption)
                    }
                }
                .buttonStyle(.bordered)
                .disabled(caps.busyMCP.contains(server.name))
                Spacer(minLength: 0)
                Button(role: .destructive) {
                    deleteTarget = server
                } label: {
                    Text(L10n.string("mcp.delete"))
                        .font(HermesFont.caption)
                }
                .buttonStyle(.borderless)
                .disabled(caps.busyMCP.contains(server.name))
            }
        }
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous).fill(HermesPalette.surface))
    }
}
#endif
