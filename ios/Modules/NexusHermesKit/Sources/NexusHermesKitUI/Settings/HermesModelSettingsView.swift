#if canImport(SwiftUI)
import SwiftUI
import NexusHermesKit

public struct HermesModelSettingsView: View {
    @ObservedObject var workspace: HermesWorkspaceModel
    @ObservedObject var caps: HermesCapabilitiesModel

    @State private var scope = "main"
    @State private var provider = ""
    @State private var model = ""
    @State private var reasoning = ""
    @State private var task = ""
    @State private var didInitialize = false

    public init(workspace: HermesWorkspaceModel, caps: HermesCapabilitiesModel) {
        self.workspace = workspace
        self.caps = caps
    }

    private var providers: [String] {
        Array(Set(caps.modelChoices.map(\.provider))).sorted()
    }

    private var modelsForProvider: [HermesModelChoice] {
        caps.modelChoices.filter { $0.provider == provider }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HermesSpace.lg) {
                if !caps.isConfigured {
                    HermesEmptyState(
                        L10n.string("servers.needConnection"),
                        systemImage: "server.rack",
                        description: L10n.string("servers.connect.description"),
                        actionTitle: L10n.string("servers.connectAction"),
                        action: { HermesWorkspaceModel.shared.showConnectionSheet = true }
                    )
                } else {
                    currentSection
                    if let error = caps.errorMessage {
                        HermesErrorBanner(error) {
                            Task { await caps.loadModels() }
                        }
                    }
                    if let message = caps.modelSaveMessage {
                        HermesInlineMessage(message, tone: .success)
                    }
                    formSection
                    if !caps.modelChoices.isEmpty {
                        choiceSection
                    }
                }
            }
            .padding(HermesSpace.lg)
        }
        .background(HermesPalette.background.ignoresSafeArea())
        .navigationTitle(Text(L10n.string("settings.models")))
        .task {
            await caps.loadModels()
            initializeSelection()
        }
        .onChange(of: workspace.isConnected) { _ in
            caps.configure(http: workspace.currentHTTPClient)
            Task { await caps.loadModels() }
        }
        .alert(
            Text(L10n.string("models.confirmExpensive.title")),
            isPresented: Binding(
                get: { caps.pendingModelAssignment != nil },
                set: { if !$0 { caps.cancelPendingModel() } }
            )
        ) {
            Button {
                Task { await caps.confirmPendingModel() }
            } label: {
                Text(L10n.string("models.confirmExpensive.confirm"))
            }
            Button(role: .cancel) {
                caps.cancelPendingModel()
            } label: {
                Text(L10n.string("models.confirmExpensive.cancel"))
            }
        } message: {
            Text(caps.pendingConfirmMessage ?? L10n.string("models.confirmExpensive.message"))
        }
    }

    private var currentSection: some View {
        VStack(alignment: .leading, spacing: HermesSpace.sm) {
            HermesSectionTitle(L10n.string("models.current"))
            if caps.isLoadingModels && caps.modelInfo == nil {
                HermesLoadingRow(L10n.string("models.loading"))
            } else if let info = caps.modelInfo {
                HStack(spacing: HermesSpace.xs) {
                    Text(L10n.string("models.provider"))
                        .font(HermesFont.caption)
                        .foregroundStyle(HermesPalette.textSecondary)
                    Text(verbatim: info.provider.isEmpty ? L10n.string("common.unknown") : info.provider)
                        .font(HermesFont.footnote.weight(.medium))
                    Spacer()
                }
                HStack(spacing: HermesSpace.xs) {
                    Text(L10n.string("models.current"))
                        .font(HermesFont.caption)
                        .foregroundStyle(HermesPalette.textSecondary)
                    Text(verbatim: info.model)
                        .font(HermesFont.footnote.weight(.medium))
                        .textSelection(.enabled)
                    Spacer()
                }
                if info.effectiveContextLength > 0 {
                    HStack(spacing: HermesSpace.xs) {
                        Text(L10n.string("models.context"))
                            .font(HermesFont.caption)
                            .foregroundStyle(HermesPalette.textSecondary)
                        Text(verbatim: String(info.effectiveContextLength))
                            .font(HermesFont.footnote)
                        Spacer()
                    }
                }
            } else {
                Text(L10n.string("models.empty"))
                    .font(HermesFont.footnote)
                    .foregroundStyle(HermesPalette.textSecondary)
            }
            if let recommended = caps.recommendedModel, !recommended.provider.isEmpty || !recommended.model.isEmpty {
                Text(L10n.format("models.recommended", recommended.provider, recommended.model))
                    .font(HermesFont.caption)
                    .foregroundStyle(HermesPalette.textSecondary)
            }
            HermesInlineMessage(L10n.string("models.newSessionsOnly"))
        }
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous).fill(HermesPalette.surface))
    }

    private var formSection: some View {
        VStack(alignment: .leading, spacing: HermesSpace.md) {
            HermesSectionTitle(L10n.string("models.scope"))
            Picker(selection: $scope) {
                Text(L10n.string("models.scope.main")).tag("main")
                Text(L10n.string("models.scope.auxiliary")).tag("auxiliary")
            } label: {
                Text(L10n.string("models.scope"))
            }
            .pickerStyle(.segmented)

            if scope == "auxiliary" {
                VStack(alignment: .leading, spacing: HermesSpace.xs) {
                    Text(L10n.string("models.task"))
                        .font(HermesFont.caption.weight(.semibold))
                        .foregroundStyle(HermesPalette.textSecondary)
                    TextField("", text: $task)
                        .textFieldStyle(.roundedBorder)
                        .overlay(alignment: .leading) {
                            if task.isEmpty {
                                Text(L10n.string("models.task.placeholder"))
                                    .font(HermesFont.footnote)
                                    .foregroundStyle(HermesPalette.textTertiary)
                                    .padding(.leading, 8)
                                    .allowsHitTesting(false)
                            }
                        }
                        .accessibilityLabel(Text(L10n.string("models.task")))
                }
            }

            if providers.isEmpty {
                Text(L10n.string("models.empty"))
                    .font(HermesFont.footnote)
                    .foregroundStyle(HermesPalette.textSecondary)
            } else {
                Picker(selection: $provider) {
                    ForEach(providers, id: \.self) { value in
                        Text(verbatim: value).tag(value)
                    }
                } label: {
                    Text(L10n.string("models.provider"))
                }
                .onChange(of: provider) { _ in
                    if !modelsForProvider.contains(where: { $0.model == model }), let first = modelsForProvider.first {
                        model = first.model
                    }
                }
                Picker(selection: $model) {
                    ForEach(modelsForProvider) { choice in
                        Text(verbatim: choice.modelName).tag(choice.model)
                    }
                } label: {
                    Text(L10n.string("models.current"))
                }
                Picker(selection: $reasoning) {
                    Text(L10n.string("models.reasoning.default")).tag("")
                    Text(L10n.string("settings.model.reasoning.low")).tag("low")
                    Text(L10n.string("settings.model.reasoning.medium")).tag("medium")
                    Text(L10n.string("settings.model.reasoning.high")).tag("high")
                    Text(L10n.string("settings.model.reasoning.persistent")).tag("persistent")
                } label: {
                    Text(L10n.string("models.reasoning"))
                }
                Button {
                    Task {
                        await caps.setModel(
                            scope: scope,
                            provider: provider,
                            model: model,
                            task: scope == "auxiliary" ? task.trimmingCharacters(in: .whitespacesAndNewlines) : "",
                            reasoningEffort: reasoning.isEmpty ? nil : reasoning
                        )
                    }
                } label: {
                    HStack {
                        if caps.modelSaving { ProgressView().controlSize(.small) }
                        Text(L10n.string("models.save"))
                    }
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(caps.modelSaving || provider.isEmpty || model.isEmpty)
            }
        }
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous).fill(HermesPalette.surface))
    }

    private var choiceSection: some View {
        VStack(alignment: .leading, spacing: HermesSpace.sm) {
            HermesSectionTitle(L10n.string("models.available"))
            ForEach(caps.modelChoices) { choice in
                HStack(alignment: .firstTextBaseline, spacing: HermesSpace.sm) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: choice.modelName)
                            .font(HermesFont.footnote)
                            .foregroundStyle(HermesPalette.textPrimary)
                        Text(choice.providerName + " · " + choice.model)
                            .font(HermesFont.caption2)
                            .foregroundStyle(HermesPalette.textSecondary)
                    }
                    Spacer(minLength: 0)
                    if caps.modelInfo?.model == choice.model, caps.modelInfo?.provider == choice.provider {
                        HermesStatusPill(L10n.string("models.current"), tone: .success)
                    }
                }
                .padding(.vertical, HermesSpace.xs)
            }
        }
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous).fill(HermesPalette.surface))
    }

    private func initializeSelection() {
        guard !didInitialize else { return }
        guard let info = caps.modelInfo, !info.model.isEmpty else { return }
        didInitialize = true
        provider = info.provider
        model = info.model
        if caps.modelChoices.contains(where: { $0.provider == provider && $0.model == model }) {
            return
        }
        if let match = caps.modelChoices.first(where: { $0.model == info.model }) {
            provider = match.provider
            model = match.model
        } else if let first = caps.modelChoices.first {
            provider = first.provider
            model = first.model
        }
    }
}
#endif
