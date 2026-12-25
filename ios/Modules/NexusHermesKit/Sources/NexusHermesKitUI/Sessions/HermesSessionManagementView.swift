#if canImport(SwiftUI)
import SwiftUI
import Foundation
import NexusHermesKit
import NexusDesignTokens

public struct HermesSessionManagementView: View {
    @ObservedObject var workspace: HermesWorkspaceModel
    @State private var searchText = ""
    @State private var renameTarget: SessionSummary?
    @State private var deleteTarget: SessionSummary?
    @State private var modelTarget: SessionSummary?
    @State private var actionError: String?

    public init(workspace: HermesWorkspaceModel) {
        self.workspace = workspace
    }

    private var localResults: [SessionSummary] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return workspace.sessions }
        return workspace.sessions.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || ($0.preview ?? "").localizedCaseInsensitiveContains(query)
                || ($0.model ?? "").localizedCaseInsensitiveContains(query)
        }
    }

    public var body: some View {
        List {
            Section {
                HStack(spacing: HermesSpace.xs) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(HermesPalette.textTertiary)
                    TextField("", text: $searchText)
                        .textFieldStyle(.plain)
                        .accessibilityLabel(Text(L10n.string("sessionManage.search.placeholder")))
                    Button {
                        Task { await workspace.searchSessions(query: searchText) }
                    } label: {
                        if workspace.isSearching {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(L10n.string("sessionManage.search.button"))
                                .font(HermesFont.caption)
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(workspace.isSearching || searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !workspace.hasClient)
                }
                .overlay(alignment: .leading) {
                    if searchText.isEmpty {
                        Text(L10n.string("sessionManage.search.placeholder"))
                            .font(HermesFont.footnote)
                            .foregroundStyle(HermesPalette.textTertiary)
                            .padding(.leading, 22)
                            .allowsHitTesting(false)
                    }
                }
                Text(L10n.string("sessionManage.search.note"))
                    .font(HermesFont.caption2)
                    .foregroundStyle(HermesPalette.textTertiary)
            }
            .listRowBackground(Color.clear)

            if let error = actionError ?? workspace.errorMessage {
                Section {
                    HermesErrorBanner(error) {
                        actionError = nil
                        workspace.clearError()
                    }
                }
                .listRowBackground(Color.clear)
            }

            if !workspace.serverSearchResults.isEmpty {
                Section {
                    ForEach(workspace.serverSearchResults) { session in
                        sessionRow(session, showServerSource: true)
                    }
                } header: {
                    Text(L10n.string("sessionManage.serverResults"))
                }
                .listRowBackground(Color.clear)
            }

            Section {
                if localResults.isEmpty {
                    Text(L10n.string("sessionManage.empty"))
                        .font(HermesFont.footnote)
                        .foregroundStyle(HermesPalette.textSecondary)
                } else {
                    ForEach(localResults) { session in
                        sessionRow(session, showServerSource: false)
                    }
                }
            } header: {
                Text(L10n.string("sessionManage.local"))
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(NexusBackdrop())
            .navigationTitle(Text(L10n.string("sessionManage.title")))
        .task {
            await workspace.refreshSessions()
        }
        .refreshable {
            await workspace.refreshSessions()
        }
        .sheet(item: $renameTarget) { session in
            HermesManagedRenameSheet(workspace: workspace, session: session)
        }
        .sheet(item: $modelTarget) { session in
            HermesSessionModelPickerView(workspace: workspace, session: session)
        }
        .alert(
            Text(L10n.string("sessions.delete.title")),
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            )
        ) {
            Button(role: .destructive) {
                if let target = deleteTarget {
                    Task {
                        await workspace.deleteSession(target.id)
                        deleteTarget = nil
                    }
                }
            } label: {
                Text(L10n.string("sessions.delete.confirm"))
            }
            Button(role: .cancel) {
                deleteTarget = nil
            } label: {
                Text(L10n.string("common.cancel"))
            }
        } message: {
            Text(L10n.string("sessions.delete.message"))
        }
    }

    private func sessionRow(_ session: SessionSummary, showServerSource: Bool) -> some View {
        VStack(alignment: .leading, spacing: HermesSpace.xs) {
            HStack(alignment: .firstTextBaseline, spacing: HermesSpace.sm) {
                Text(session.title)
                    .font(HermesFont.headline)
                    .foregroundStyle(HermesPalette.textPrimary)
                    .lineLimit(2)
                if session.pinned {
                    HermesStatusPill(L10n.string("sessions.row.pinned"), tone: .accent)
                }
                if session.archived {
                    HermesStatusPill(L10n.string("sessions.row.archived"), tone: .neutral)
                }
                if session.running {
                    HermesStatusPill(L10n.string("sessions.row.running"), tone: .accent)
                }
                Spacer(minLength: 0)
            }
            if let preview = session.preview, !preview.isEmpty {
                Text(preview)
                    .font(HermesFont.footnote)
                    .foregroundStyle(HermesPalette.textSecondary)
                    .lineLimit(2)
            }
            HStack(spacing: HermesSpace.xs) {
                if let model = session.model, !model.isEmpty {
                    Text(verbatim: model)
                        .font(HermesFont.caption2)
                        .foregroundStyle(HermesPalette.textTertiary)
                }
                if let updated = session.updatedAt ?? session.lastActiveAt {
                    Text(L10n.format("sessions.row.updatedAt", relative(updated)))
                        .font(HermesFont.caption2)
                        .foregroundStyle(HermesPalette.textTertiary)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: HermesSpace.sm) {
                Button {
                    Task {
                        actionError = await workspace.setSessionPinned(session.id, pinned: !session.pinned)
                    }
                } label: {
                    Text(L10n.string(session.pinned ? "sessionManage.unpin" : "sessionManage.pin"))
                        .font(HermesFont.caption)
                }
                .buttonStyle(.bordered)
                .disabled(!workspace.hasClient)

                Button {
                    modelTarget = session
                } label: {
                    Text(L10n.string("sessionManage.model"))
                        .font(HermesFont.caption)
                }
                .buttonStyle(.bordered)
                .disabled(!workspace.hasClient)

                Spacer(minLength: 0)

                Button {
                    renameTarget = session
                } label: {
                    Text(L10n.string("sessions.menu.rename"))
                        .font(HermesFont.caption)
                }
                .buttonStyle(.borderless)

                Button {
                    Task { await workspace.archiveSession(session.id, archived: !session.archived) }
                } label: {
                    Text(L10n.string(session.archived ? "sessions.menu.unarchive" : "sessions.menu.archive"))
                        .font(HermesFont.caption)
                }
                .buttonStyle(.borderless)

                Button(role: .destructive) {
                    deleteTarget = session
                } label: {
                    Text(L10n.string("sessions.menu.delete"))
                        .font(HermesFont.caption)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, HermesSpace.xs)
        .contextMenu {
            Button {
                Task { actionError = await workspace.setSessionPinned(session.id, pinned: !session.pinned) }
            } label: {
                Text(L10n.string(session.pinned ? "sessionManage.unpin" : "sessionManage.pin"))
            }
            Button {
                modelTarget = session
            } label: {
                Text(L10n.string("sessionManage.model"))
            }
        }
    }

    private func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

private struct HermesManagedRenameSheet: View {
    @ObservedObject var workspace: HermesWorkspaceModel
    let session: SessionSummary
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var saving = false
    @State private var didLoad = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: HermesSpace.md) {
                TextField("", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(Text(L10n.string("sessions.rename.placeholder")))
                if let error = workspace.errorMessage {
                    HermesErrorBanner(error)
                }
                Spacer()
            }
            .padding(HermesSpace.lg)
            .navigationTitle(Text(L10n.string("sessions.rename.title")))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text(L10n.string("common.cancel"))
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        saving = true
                        Task {
                            let ok = await workspace.renameSession(session.id, title: title)
                            saving = false
                            if ok { dismiss() }
                        }
                    } label: {
                        if saving {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(L10n.string("sessions.rename.save"))
                        }
                    }
                    .disabled(saving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                guard !didLoad else { return }
                didLoad = true
                title = session.title
            }
        }
    }
}

public struct HermesSessionModelPickerView: View {
    @ObservedObject var workspace: HermesWorkspaceModel
    let session: SessionSummary
    @StateObject private var caps = HermesCapabilitiesModel()
    @Environment(\.dismiss) private var dismiss

    @State private var provider = ""
    @State private var model = ""
    @State private var reasoning = ""
    @State private var saving = false
    @State private var localError: String?
    @State private var didInitialize = false

    public init(workspace: HermesWorkspaceModel, session: SessionSummary) {
        self.workspace = workspace
        self.session = session
    }

    private var providers: [String] {
        Array(Set(caps.modelChoices.map(\.provider))).sorted()
    }

    private var modelsForProvider: [HermesModelChoice] {
        caps.modelChoices.filter { $0.provider == provider }
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    if caps.isLoadingModels && caps.modelChoices.isEmpty {
                        HermesLoadingRow(L10n.string("sessionManage.model.loading"))
                    } else if let error = caps.errorMessage {
                        HermesErrorBanner(error) {
                            Task { await caps.loadModels() }
                        }
                    } else if caps.modelChoices.isEmpty {
                        Text(L10n.string("sessionManage.model.noChoices"))
                            .font(HermesFont.footnote)
                            .foregroundStyle(HermesPalette.textSecondary)
                    } else {
                        Picker(selection: $provider) {
                            ForEach(providers, id: \.self) { value in
                                Text(verbatim: value).tag(value)
                            }
                        } label: {
                            Text(L10n.string("sessionManage.model.provider"))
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
                            Text(L10n.string("sessionManage.model.current"))
                        }
                        Picker(selection: $reasoning) {
                            Text(L10n.string("models.reasoning.default")).tag("")
                            Text(L10n.string("settings.model.reasoning.low")).tag("low")
                            Text(L10n.string("settings.model.reasoning.medium")).tag("medium")
                            Text(L10n.string("settings.model.reasoning.high")).tag("high")
                            Text(L10n.string("settings.model.reasoning.persistent")).tag("persistent")
                        } label: {
                            Text(L10n.string("sessionManage.model.reasoning"))
                        }
                    }
                } footer: {
                    Text(L10n.string("sessionManage.model.note"))
                        .font(HermesFont.caption)
                        .foregroundStyle(HermesPalette.textTertiary)
                }
                .listRowBackground(Color.clear)

                if let error = localError ?? workspace.errorMessage {
                    Section {
                        HermesErrorBanner(error)
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(NexusBackdrop())
            .navigationTitle(Text(L10n.string("sessionManage.model.title")))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text(L10n.string("common.cancel"))
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        saving = true
                        localError = nil
                        Task {
                            let error = await workspace.setSessionModel(
                                sessionID: session.id,
                                model: model,
                                provider: provider.isEmpty ? nil : provider,
                                reasoning: reasoning.isEmpty ? nil : reasoning
                            )
                            saving = false
                            if let error {
                                localError = error
                            } else {
                                dismiss()
                            }
                        }
                    } label: {
                        if saving {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(L10n.string("sessionManage.model.save"))
                        }
                    }
                    .disabled(saving || model.isEmpty)
                }
            }
            .task {
                caps.configure(http: workspace.currentHTTPClient)
                await caps.loadModels()
                initializeSelection()
            }
            .onChange(of: caps.modelChoices) { _ in
                initializeSelection()
            }
        }
    }

    private func initializeSelection() {
        guard !didInitialize, !caps.modelChoices.isEmpty else { return }
        didInitialize = true
        let current = session.model ?? ""
        if let match = caps.modelChoices.first(where: { $0.model == current || $0.model.hasSuffix("/" + current) }) {
            provider = match.provider
            model = match.model
            return
        }
        if let first = caps.modelChoices.first {
            provider = first.provider
            model = first.model
        }
    }
}
#endif
