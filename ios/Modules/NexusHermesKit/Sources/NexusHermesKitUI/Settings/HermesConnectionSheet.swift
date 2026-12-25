#if canImport(SwiftUI)
import SwiftUI
import NexusHermesKit
import NexusDesignTokens

public struct HermesConnectionSheet: View {
    @ObservedObject var model: HermesWorkspaceModel
    @Environment(\.dismiss) private var dismiss

    @State private var serverName: String = ""
    @State private var serverURL: String = ""
    @State private var token: String = ""
    @State private var didLoad = false
    @State private var showForgetConfirm = false
    @State private var forgetting = false

    public init(model: HermesWorkspaceModel) {
        self.model = model
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(L10n.string("servers.connect.description"))
                        .font(HermesFont.footnote)
                        .foregroundStyle(HermesPalette.textSecondary)
                }
                .listRowBackground(Color.clear)

                Section {
                    VStack(alignment: .leading, spacing: HermesSpace.xs) {
                        Text(L10n.string("servers.name"))
                            .font(HermesFont.caption.weight(.semibold))
                            .foregroundStyle(HermesPalette.textSecondary)
                        TextField("", text: $serverName)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel(Text(L10n.string("servers.name")))
                    }
                    VStack(alignment: .leading, spacing: HermesSpace.xs) {
                        Text(L10n.string("settings.server.url"))
                            .font(HermesFont.caption.weight(.semibold))
                            .foregroundStyle(HermesPalette.textSecondary)
                        TextField("", text: $serverURL)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel(Text(L10n.string("settings.server.url")))
                    }
                    VStack(alignment: .leading, spacing: HermesSpace.xs) {
                        Text(L10n.string("servers.token"))
                            .font(HermesFont.caption.weight(.semibold))
                            .foregroundStyle(HermesPalette.textSecondary)
                        SecureField("", text: $token)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel(Text(L10n.string("servers.token")))
                        Text(L10n.string("servers.tokenHelp"))
                            .font(HermesFont.caption2)
                            .foregroundStyle(HermesPalette.textSecondary)
                        Text(L10n.string("servers.tokenHelpSteps"))
                            .font(HermesFont.caption2)
                            .foregroundStyle(HermesPalette.textSecondary)
                    }
                } header: {
                    Text(L10n.string("servers.connectionSettings"))
                }
                .listRowBackground(Color.clear)

                if let error = model.connectionError {
                    Section {
                        HermesInlineMessage(error, tone: .danger)
                    }
                    .listRowBackground(Color.clear)
                }

                Section {
                    Button {
                        Task {
                            await model.connect(serverURL: serverURL, token: token, name: serverName)
                            if model.isConnected { dismiss() }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if model.isConnecting {
                                ProgressView().controlSize(.small)
                            }
                            Text(L10n.string("servers.connect"))
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(model.isConnecting || serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    if model.hasClient {
                        Button(role: .destructive) {
                            showForgetConfirm = true
                        } label: {
                            HStack {
                                if forgetting { ProgressView().controlSize(.small) }
                                Text(L10n.string("servers.forget"))
                            }
                        }
                        .disabled(forgetting)
                    }
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(NexusBackdrop())
            .navigationTitle(Text(L10n.string("servers.connectionSettings")))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text(L10n.string("common.cancel"))
                    }
                }
            }
            .alert(L10n.string("servers.forget.confirm"), isPresented: $showForgetConfirm) {
                Button(L10n.string("servers.forget"), role: .destructive) {
                    forgetting = true
                    Task {
                        _ = await model.forgetConnection()
                        forgetting = false
                        token = ""
                        dismiss()
                    }
                }
                Button(L10n.string("common.cancel"), role: .cancel) {}
            } message: {
                Text(L10n.string("servers.forget.confirmMessage"))
            }
            .onAppear {
                guard !didLoad else { return }
                didLoad = true
                if model.serverURL.isEmpty {
                    serverURL = model.defaultServerURL
                } else {
                    serverURL = model.serverURL
                }
                if serverName.isEmpty {
                    if let active = model.activeServerID, let profile = model.servers.first(where: { $0.id == active }) {
                        serverName = profile.name
                    } else {
                        serverName = HermesServerURL.defaultName(for: serverURL)
                    }
                }
            }
        }
    }
}
#endif
