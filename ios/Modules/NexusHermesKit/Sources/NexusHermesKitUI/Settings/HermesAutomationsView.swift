#if canImport(SwiftUI)
import SwiftUI
import NexusHermesKit

public struct HermesAutomationsView: View {
    @ObservedObject var caps: HermesCapabilitiesModel
    @State private var showEditor = false
    @State private var deleteTarget: CronJob?

    public init(caps: HermesCapabilitiesModel) {
        self.caps = caps
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: HermesSpace.sm) {
                HermesInlineMessage(L10n.string("automations.note"))
                if !caps.isConfigured {
                    HermesEmptyState(
                        L10n.string("servers.needConnection"),
                        systemImage: "clock.arrow.circlepath",
                        description: L10n.string("servers.connect.description"),
                        actionTitle: L10n.string("servers.connectAction"),
                        action: { HermesWorkspaceModel.shared.showConnectionSheet = true }
                    )
                } else if caps.isLoadingJobs && caps.jobs.isEmpty {
                    HermesLoadingRow(L10n.string("automations.loading"))
                } else if let error = caps.errorMessage {
                    HermesErrorBanner(error) {
                        Task { await caps.loadAutomations() }
                    }
                } else if caps.jobs.isEmpty {
                    HermesEmptyState(
                        L10n.string("automations.empty"),
                        systemImage: "clock.arrow.circlepath",
                        description: L10n.string("automations.note"),
                        actionTitle: L10n.string("automations.new"),
                        action: { showEditor = true }
                    )
                } else {
                    ForEach(caps.jobs) { job in
                        jobRow(job)
                    }
                }
            }
            .padding(HermesSpace.md)
        }
        .background(HermesPalette.background.ignoresSafeArea())
        .navigationTitle(Text(L10n.string("settings.automations")))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showEditor = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(Text(L10n.string("automations.new")))
                .disabled(!caps.isConfigured)
            }
        }
        .task { await caps.loadAutomations() }
        .refreshable { await caps.loadAutomations() }
        .sheet(isPresented: $showEditor) {
            HermesAutomationEditorView(caps: caps, defaultDeliver: caps.deliveryTargets.first?.id ?? "local")
        }
        .alert(
            Text(L10n.string("automations.deleteConfirm.title")),
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            )
        ) {
            Button(role: .destructive) {
                if let target = deleteTarget {
                    Task {
                        await caps.deleteJob(target)
                        deleteTarget = nil
                    }
                }
            } label: {
                Text(L10n.string("automations.delete"))
            }
            Button(role: .cancel) {
                deleteTarget = nil
            } label: {
                Text(L10n.string("common.cancel"))
            }
        } message: {
            Text(L10n.string("automations.deleteConfirm.message"))
        }
    }

    private func jobRow(_ job: CronJob) -> some View {
        VStack(alignment: .leading, spacing: HermesSpace.xs) {
            HStack(alignment: .firstTextBaseline, spacing: HermesSpace.sm) {
                Text(verbatim: job.name?.isEmpty == false ? job.name! : job.id)
                    .font(HermesFont.headline)
                    .foregroundStyle(HermesPalette.textPrimary)
                HermesStatusPill(
                    L10n.string(job.enabled ? "automations.enabled" : "automations.paused"),
                    tone: job.enabled ? .success : .neutral
                )
                if let state = job.state, !state.isEmpty {
                    HermesStatusPill(state, tone: state.lowercased().contains("run") ? .accent : .neutral)
                }
                Spacer(minLength: 0)
            }
            Text(verbatim: job.scheduleDisplay ?? job.schedule?.displayText ?? "")
                .font(HermesFont.monoSmall)
                .foregroundStyle(HermesPalette.textSecondary)
            if let prompt = job.prompt, !prompt.isEmpty {
                Text(prompt)
                    .font(HermesFont.footnote)
                    .foregroundStyle(HermesPalette.textSecondary)
                    .lineLimit(2)
            }
            HStack(spacing: HermesSpace.sm) {
                if let deliver = job.deliver, !deliver.isEmpty {
                    Text(L10n.format("automations.deliverValue", deliver))
                        .font(HermesFont.caption2)
                        .foregroundStyle(HermesPalette.textTertiary)
                }
                if let next = job.nextRunAt, !next.isEmpty {
                    Text(L10n.format("automations.nextRun", next))
                        .font(HermesFont.caption2)
                        .foregroundStyle(HermesPalette.textTertiary)
                }
                Spacer(minLength: 0)
            }
            if let last = job.lastRunAt, !last.isEmpty {
                Text(L10n.format("automations.lastRun", last))
                    .font(HermesFont.caption2)
                    .foregroundStyle(HermesPalette.textTertiary)
            }
            if let error = job.lastError, !error.isEmpty {
                Text(L10n.format("automations.lastError", error))
                    .font(HermesFont.caption)
                    .foregroundStyle(HermesPalette.danger)
                    .lineLimit(3)
            }
            HStack(spacing: HermesSpace.sm) {
                Button {
                    Task {
                        if job.enabled { await caps.pauseJob(job) } else { await caps.resumeJob(job) }
                    }
                } label: {
                    Text(L10n.string(job.enabled ? "automations.pause" : "automations.resume"))
                        .font(HermesFont.caption)
                }
                .buttonStyle(.bordered)
                .disabled(caps.busyJobs.contains(job.id))
                Button {
                    Task { await caps.triggerJob(job) }
                } label: {
                    Text(L10n.string("automations.runNow"))
                        .font(HermesFont.caption)
                }
                .buttonStyle(.bordered)
                .disabled(caps.busyJobs.contains(job.id))
                Spacer(minLength: 0)
                Button {
                    Task { await caps.cancelJob(job) }
                } label: {
                    Text(L10n.string("automations.cancel"))
                        .font(HermesFont.caption)
                }
                .buttonStyle(.borderless)
                .disabled(caps.busyJobs.contains(job.id))
                Button(role: .destructive) {
                    deleteTarget = job
                } label: {
                    Text(L10n.string("automations.delete"))
                        .font(HermesFont.caption)
                }
                .buttonStyle(.borderless)
                .disabled(caps.busyJobs.contains(job.id))
            }
            if caps.busyJobs.contains(job.id) {
                HermesLoadingRow(L10n.string("common.loading"))
            }
        }
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous).fill(HermesPalette.surface))
    }
}

private struct HermesAutomationEditorView: View {
    @ObservedObject var caps: HermesCapabilitiesModel
    let defaultDeliver: String
    @Environment(\.dismiss) private var dismiss

    @State private var draft: HermesAutomationDraft
    @State private var errors: [String] = []
    @State private var didLoad = false

    init(caps: HermesCapabilitiesModel, defaultDeliver: String) {
        self.caps = caps
        self.defaultDeliver = defaultDeliver
        _draft = State(initialValue: HermesAutomationDraft(deliver: defaultDeliver))
    }

    private var deliverOptions: [(id: String, label: String)] {
        var options: [(id: String, label: String)] = [("local", L10n.string("automations.delivery.local"))]
        for target in caps.deliveryTargets where !options.contains(where: { $0.id == target.id }) {
            options.append((target.id, target.name))
        }
        return options
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: HermesSpace.xs) {
                        Text(L10n.string("automations.name"))
                            .font(HermesFont.caption.weight(.semibold))
                            .foregroundStyle(HermesPalette.textSecondary)
                        TextField("", text: $draft.name)
                            .textFieldStyle(.roundedBorder)
                            .overlay(alignment: .leading) {
                                if draft.name.isEmpty {
                                    Text(L10n.string("automations.name.placeholder"))
                                        .font(HermesFont.footnote)
                                        .foregroundStyle(HermesPalette.textTertiary)
                                        .padding(.leading, 8)
                                        .allowsHitTesting(false)
                                }
                            }
                            .accessibilityLabel(Text(L10n.string("automations.name")))
                    }
                    VStack(alignment: .leading, spacing: HermesSpace.xs) {
                        Text(L10n.string("automations.schedule"))
                            .font(HermesFont.caption.weight(.semibold))
                            .foregroundStyle(HermesPalette.textSecondary)
                        TextField("", text: $draft.schedule)
                            .textFieldStyle(.roundedBorder)
                            .overlay(alignment: .leading) {
                                if draft.schedule.isEmpty {
                                    Text(L10n.string("automations.schedule.placeholder"))
                                        .font(HermesFont.footnote)
                                        .foregroundStyle(HermesPalette.textTertiary)
                                        .padding(.leading, 8)
                                        .allowsHitTesting(false)
                                }
                            }
                            .accessibilityLabel(Text(L10n.string("automations.schedule")))
                    }
                    VStack(alignment: .leading, spacing: HermesSpace.xs) {
                        Text(L10n.string("automations.prompt"))
                            .font(HermesFont.caption.weight(.semibold))
                            .foregroundStyle(HermesPalette.textSecondary)
                        ZStack(alignment: .topLeading) {
                            TextEditor(text: $draft.prompt)
                                .font(HermesFont.body)
                                .frame(minHeight: 110)
                                .scrollContentBackground(.hidden)
                            if draft.prompt.isEmpty {
                                Text(L10n.string("automations.prompt.placeholder"))
                                    .font(HermesFont.footnote)
                                    .foregroundStyle(HermesPalette.textTertiary)
                                    .padding(.top, 8)
                                    .padding(.leading, 5)
                                    .allowsHitTesting(false)
                            }
                        }
                        .padding(HermesSpace.xs)
                        .background(RoundedRectangle(cornerRadius: HermesRadius.sm, style: .continuous).fill(HermesPalette.surface))
                        .overlay(RoundedRectangle(cornerRadius: HermesRadius.sm, style: .continuous).stroke(HermesPalette.separator.opacity(0.6), lineWidth: 1))
                    }
                    Picker(selection: $draft.deliver) {
                        ForEach(deliverOptions.indices, id: \.self) { index in
                            Text(verbatim: deliverOptions[index].label).tag(deliverOptions[index].id)
                        }
                    } label: {
                        Text(L10n.string("automations.deliver"))
                    }
                } footer: {
                    Text(L10n.string("automations.note"))
                        .font(HermesFont.caption)
                        .foregroundStyle(HermesPalette.textTertiary)
                }
                if !errors.isEmpty || caps.errorMessage != nil {
                    Section {
                        if let message = caps.errorMessage {
                            HermesErrorBanner(message)
                        }
                        ForEach(errors, id: \.self) { error in
                            Text(error)
                                .font(HermesFont.footnote)
                                .foregroundStyle(HermesPalette.danger)
                        }
                    }
                }
            }
            .navigationTitle(Text(L10n.string("automations.new")))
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
                        errors = HermesAutomationValidator.validate(draft)
                        guard errors.isEmpty else { return }
                        Task {
                            if await caps.createJob(draft) { dismiss() }
                        }
                    } label: {
                        if caps.isCreatingJob {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(L10n.string("automations.create"))
                        }
                    }
                    .disabled(caps.isCreatingJob)
                }
            }
            .onAppear {
                guard !didLoad else { return }
                didLoad = true
                if draft.deliver.isEmpty { draft.deliver = defaultDeliver }
            }
        }
    }
}
#endif
