#if canImport(SwiftUI)
import SwiftUI
import NexusHermesKit
import NexusDesignTokens

public struct HermesServersView: View {
    @ObservedObject var workspace: HermesWorkspaceModel
    @State private var showEditor = false
    @State private var deleteTarget: HermesServerProfile?
    @State private var busyServerID: String?
    @State private var actionBusy = false
    @State private var showDisconnectConfirm = false
    @State private var showForgetConfirm = false

    public init(workspace: HermesWorkspaceModel) {
        self.workspace = workspace
    }

    public var body: some View {
        List {
            if workspace.servers.isEmpty {
                Section {
                    HermesEmptyState(
                        L10n.string("servers.empty"),
                        systemImage: "server.rack",
                        description: L10n.string("servers.empty.description"),
                        actionTitle: L10n.string("servers.add"),
                        action: { showEditor = true }
                    )
                }
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(workspace.servers) { profile in
                        serverRow(profile)
                    }
                } header: {
                    Text(L10n.string("servers.section.servers"))
                } footer: {
                    Text(L10n.string("servers.delete.confirm"))
                        .font(HermesFont.caption)
                        .foregroundStyle(HermesPalette.textTertiary)
                }
                .listRowBackground(Color.clear)

                Section {
                    if workspace.hasClient {
                        Button {
                            guard !actionBusy else { return }
                            actionBusy = true
                            Task {
                                await workspace.reconnect()
                                actionBusy = false
                            }
                        } label: {
                            HStack {
                                if actionBusy { ProgressView().controlSize(.small) }
                                Text(L10n.string("diagnostics.reconnect"))
                            }
                        }
                        .disabled(actionBusy)
                        Button(role: .destructive) {
                            showDisconnectConfirm = true
                        } label: {
                            Text(L10n.string("servers.disconnect"))
                        }
                        .disabled(actionBusy)
                        Button(role: .destructive) {
                            showForgetConfirm = true
                        } label: {
                            Text(L10n.string("servers.forget"))
                        }
                        .disabled(actionBusy)
                    } else if let activeID = workspace.activeServerID {
                        Button {
                            Task { _ = await workspace.switchServer(activeID) }
                        } label: {
                            Text(L10n.string("servers.connect"))
                        }
                    }
                    if let error = workspace.connectionError {
                        HermesInlineMessage(error, tone: .danger)
                    }
                } header: {
                    Text(L10n.string("settings.connectionStatus"))
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(NexusBackdrop())
            .navigationTitle(Text(L10n.string("servers.title")))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showEditor = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(Text(L10n.string("servers.add")))
            }
        }
        .sheet(isPresented: $showEditor) {
            HermesConnectionSheet(model: workspace)
        }
        .alert(L10n.string("servers.disconnect.confirm"), isPresented: $showDisconnectConfirm) {
            Button(L10n.string("servers.disconnect"), role: .destructive) {
                actionBusy = true
                Task {
                    await workspace.disconnect()
                    actionBusy = false
                }
            }
            Button(L10n.string("common.cancel"), role: .cancel) {}
        }
        .alert(L10n.string("servers.forget.confirm"), isPresented: $showForgetConfirm) {
            Button(L10n.string("servers.forget"), role: .destructive) {
                actionBusy = true
                Task {
                    _ = await workspace.forgetActiveCredentials()
                    actionBusy = false
                }
            }
            Button(L10n.string("common.cancel"), role: .cancel) {}
        }
        .alert(
            Text(L10n.string("servers.delete")),
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            )
        ) {
            Button(role: .destructive) {
                if let target = deleteTarget {
                    Task {
                        busyServerID = target.id
                        await workspace.deleteServer(target.id)
                        busyServerID = nil
                        deleteTarget = nil
                    }
                }
            } label: {
                Text(L10n.string("servers.delete"))
            }
            Button(role: .cancel) {
                deleteTarget = nil
            } label: {
                Text(L10n.string("common.cancel"))
            }
        } message: {
            Text(L10n.string("servers.delete.confirm"))
        }
    }

    @ViewBuilder
    private func serverRow(_ profile: HermesServerProfile) -> some View {
        let isActive = workspace.activeServerID == profile.id
        VStack(alignment: .leading, spacing: HermesSpace.xs) {
            HStack(alignment: .firstTextBaseline, spacing: HermesSpace.sm) {
                Text(profile.name)
                    .font(HermesFont.headline)
                    .foregroundStyle(HermesPalette.textPrimary)
                if isActive {
                    HermesStatusPill(
                        connectionText,
                        tone: connectionTone
                    )
                }
                Spacer(minLength: 0)
            }
            Text(verbatim: profile.serverURL)
                .font(HermesFont.caption2)
                .foregroundStyle(HermesPalette.textSecondary)
                .lineLimit(2)
            HStack(spacing: HermesSpace.sm) {
                if isActive {
                    Button {
                        Task { await workspace.retryConnection() }
                    } label: {
                        Text(L10n.string("servers.connect"))
                            .font(HermesFont.caption)
                    }
                    .buttonStyle(.bordered)
                    .disabled(workspace.isConnecting)
                } else {
                    Button {
                        busyServerID = profile.id
                        Task {
                            _ = await workspace.switchServer(profile.id)
                            busyServerID = nil
                        }
                    } label: {
                        if busyServerID == profile.id {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(L10n.string("servers.switch"))
                                .font(HermesFont.caption)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(busyServerID != nil)
                }
                Spacer(minLength: 0)
                Button(role: .destructive) {
                    deleteTarget = profile
                } label: {
                    Text(L10n.string("servers.delete"))
                        .font(HermesFont.caption)
                }
                .buttonStyle(.borderless)
                .disabled(busyServerID != nil)
            }
        }
        .padding(.vertical, HermesSpace.xs)
    }

    private var connectionText: String {
        if !workspace.hasClient { return L10n.string("status.connection.disconnected") }
        switch workspace.status.connection {
        case .connected: return L10n.string("status.connection.connected")
        case .connecting: return L10n.string("status.connection.connecting")
        case .reconnecting: return L10n.string("status.connection.reconnecting")
        case .failed: return L10n.string("status.connection.failed")
        case .disconnected: return L10n.string("status.connection.disconnected")
        }
    }

    private var connectionTone: HermesTone {
        if !workspace.hasClient { return .neutral }
        switch workspace.status.connection {
        case .connected: return .success
        case .connecting, .reconnecting: return .warning
        case .failed: return .danger
        case .disconnected: return .neutral
        }
    }
}
#endif
