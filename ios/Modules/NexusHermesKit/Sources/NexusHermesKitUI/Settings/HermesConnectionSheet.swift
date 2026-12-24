#if canImport(SwiftUI)
import SwiftUI
import NexusHermesKit

public struct HermesConnectionSheet: View {
    @ObservedObject var model: HermesWorkspaceModel
    @Environment(\.dismiss) private var dismiss

    @State private var serverURL: String = ""
    @State private var token: String = ""
    @State private var didLoad = false

    public init(model: HermesWorkspaceModel) {
        self.model = model
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(L10n.string("servers.connect.description"))
                        .font(HermesFont.footnote)
                        .foregroundStyle(HermesPalette.textSecondary)
                }

                Section {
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
                    }
                } header: {
                    Text(L10n.string("servers.connectionSettings"))
                } footer: {
                    Text(L10n.string("servers.agent.note"))
                        .font(HermesFont.caption)
                        .foregroundStyle(HermesPalette.textTertiary)
                }

                if let error = model.connectionError {
                    Section {
                        HermesInlineMessage(error, tone: .danger)
                    }
                }

                Section {
                    Button {
                        Task {
                            await model.connect(serverURL: serverURL, token: token)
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
                            Task {
                                await model.forgetConnection()
                                token = ""
                                dismiss()
                            }
                        } label: {
                            Text(L10n.string("servers.forget"))
                        }
                    }
                }
            }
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
            .onAppear {
                guard !didLoad else { return }
                didLoad = true
                if model.serverURL.isEmpty {
                    serverURL = model.defaultServerURL
                } else {
                    serverURL = model.serverURL
                }
            }
        }
    }
}
#endif
