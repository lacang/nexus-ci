#if canImport(SwiftUI)
import SwiftUI
import NexusHermesKit

public struct HermesDiagnosticsView: View {
    @ObservedObject var model: HermesWorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @State private var didLoad = false
    @State private var busy = false

    public init(model: HermesWorkspaceModel) {
        self.model = model
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: HermesSpace.lg) {
                    if let diagnostics = model.diagnostics {
                        HermesInlineMessage(L10n.string("diagnostics.sensitiveNote"))
                        sixStates(diagnostics.status)
                        metadata(diagnostics)
                    } else {
                        HermesEmptyState(
                            L10n.string("diagnostics.noData"),
                            systemImage: "stethoscope",
                            description: L10n.string("diagnostics.sensitiveNote")
                        )
                    }
                    if let error = model.errorMessage {
                        HermesErrorBanner(error) {
                            Task { await model.refreshDiagnostics() }
                        }
                    }
                }
                .padding(HermesSpace.lg)
            }
            .background(HermesPalette.background.ignoresSafeArea())
            .navigationTitle(Text(L10n.string("diagnostics.title")))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text(L10n.string("common.close"))
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if busy {
                        ProgressView().controlSize(.small)
                    }
                    Button {
                        guard !busy else { return }
                        busy = true
                        Task {
                            await model.refreshDiagnostics()
                            busy = false
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(busy)
                    .accessibilityLabel(Text(L10n.string("diagnostics.refresh")))
                    Button {
                        guard !busy else { return }
                        busy = true
                        Task {
                            await model.refreshDiagnostics()
                            await model.reconnect()
                            busy = false
                        }
                    } label: {
                        Image(systemName: "wifi")
                    }
                    .disabled(busy)
                    .accessibilityLabel(Text(L10n.string("diagnostics.reconnect")))
                    if let diagnostics = model.diagnostics {
                        HermesCopyButton(copyText(diagnostics), label: L10n.string("diagnostics.copy"))
                    }
                }
            }
            .task {
                guard !didLoad else { return }
                didLoad = true
                await model.refreshDiagnostics()
            }
        }
    }

    private func sixStates(_ status: HermesStatusSnapshot) -> some View {
        VStack(alignment: .leading, spacing: HermesSpace.sm) {
            HermesSectionTitle(L10n.string("diagnostics.title"))
            row(L10n.string("diagnostics.connectionState"), text: connectionText(status.connection), tone: connectionTone(status.connection))
            row(L10n.string("diagnostics.network"), text: networkText(status.network), tone: networkTone(status.network))
            row(L10n.string("diagnostics.server"), text: serverText(status.server), tone: serverTone(status.server))
            row(L10n.string("diagnostics.inFlight"), text: L10n.format("status.inFlight.count", Int64(status.inFlightRequests)), tone: status.inFlightRequests > 0 ? .accent : .neutral)
            row(L10n.string("diagnostics.generation"), text: generationText(status.modelGeneration), tone: generationTone(status.modelGeneration))
            row(L10n.string("diagnostics.tools"), text: toolText(status.toolExecution), tone: toolTone(status.toolExecution))
            row(L10n.string("diagnostics.background"), text: backgroundText(status.backgroundTasks), tone: status.backgroundTasks == .running ? .info : .neutral)
        }
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous).fill(HermesPalette.surface))
    }

    private func metadata(_ diagnostics: HermesDiagnostics) -> some View {
        VStack(alignment: .leading, spacing: HermesSpace.sm) {
            HermesSectionTitle(L10n.string("diagnostics.title"))
            row(L10n.string("diagnostics.route"), text: diagnostics.routeMode == .canonical ? L10n.string("diagnostics.route.canonical") : L10n.string("diagnostics.route.legacy"), tone: .info)
            row(L10n.string("diagnostics.ready"), text: diagnostics.readyPayload == nil ? L10n.string("diagnostics.unknown") : L10n.string("common.done"), tone: diagnostics.readyPayload == nil ? .neutral : .success)
            row(L10n.string("diagnostics.capabilities"), text: capabilitiesSummary(diagnostics.capabilities), tone: diagnostics.capabilities == nil ? .neutral : .info)
            row(L10n.string("diagnostics.replayEpoch"), text: diagnostics.replayEpoch ?? L10n.string("diagnostics.unknown"), tone: .neutral)
            row(L10n.string("diagnostics.watermarks"), text: String(diagnostics.watermarks.count), tone: .neutral)
            row(L10n.string("diagnostics.pendingInteractions"), text: String(diagnostics.pendingInteractions.count), tone: diagnostics.pendingInteractions.isEmpty ? .neutral : .warning)
            row(L10n.string("diagnostics.attachedSessions"), text: String(diagnostics.attachedSessionIDs.count), tone: .neutral)
            row(L10n.string("diagnostics.lastError"), text: diagnostics.lastError ?? L10n.string("diagnostics.unknown"), tone: diagnostics.lastError == nil ? .neutral : .danger)
        }
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous).fill(HermesPalette.surface))
    }

    private func row(_ label: String, text: String, tone: HermesTone) -> some View {
        HStack(alignment: .top, spacing: HermesSpace.sm) {
            Text(label)
                .font(HermesFont.footnote)
                .foregroundStyle(HermesPalette.textSecondary)
                .frame(width: 110, alignment: .leading)
            HermesStatusPill(text, tone: tone)
            Spacer(minLength: 0)
        }
    }

    private func capabilitiesSummary(_ value: JSONValue?) -> String {
        guard let value else { return L10n.string("diagnostics.unknown") }
        if let object = value.objectValue, !object.isEmpty {
            let keys = object.keys.sorted().prefix(8).joined(separator: ", ")
            let suffix = object.count > 8 ? " +" + String(object.count - 8) : ""
            return keys + suffix
        }
        return String(value.displayText.prefix(120))
    }

    private func copyText(_ diagnostics: HermesDiagnostics) -> String {
        var lines: [String] = []
        func add(_ key: String, _ value: String) { lines.append("\(L10n.string(key)): \(value)") }
        let status = diagnostics.status
        add("diagnostics.connectionState", connectionText(status.connection))
        add("diagnostics.network", networkText(status.network))
        add("diagnostics.server", serverText(status.server))
        add("diagnostics.inFlight", L10n.format("status.inFlight.count", Int64(status.inFlightRequests)))
        add("diagnostics.generation", generationText(status.modelGeneration))
        add("diagnostics.tools", toolText(status.toolExecution))
        add("diagnostics.background", backgroundText(status.backgroundTasks))
        add("diagnostics.route", diagnostics.routeMode == .canonical ? L10n.string("diagnostics.route.canonical") : L10n.string("diagnostics.route.legacy"))
        add("diagnostics.ready", diagnostics.readyPayload == nil ? L10n.string("diagnostics.unknown") : L10n.string("common.done"))
        add("diagnostics.capabilities", capabilitiesSummary(diagnostics.capabilities))
        add("diagnostics.replayEpoch", diagnostics.replayEpoch ?? L10n.string("diagnostics.unknown"))
        add("diagnostics.watermarks", String(diagnostics.watermarks.count))
        add("diagnostics.pendingInteractions", String(diagnostics.pendingInteractions.count))
        add("diagnostics.attachedSessions", String(diagnostics.attachedSessionIDs.count))
        add("diagnostics.lastError", String((diagnostics.lastError ?? L10n.string("diagnostics.unknown")).prefix(300)))
        return lines.joined(separator: "\n")
    }

    private func connectionText(_ state: HermesConnectionState) -> String {
        switch state {
        case .disconnected: return L10n.string("status.connection.disconnected")
        case .connecting: return L10n.string("status.connection.connecting")
        case .connected: return L10n.string("status.connection.connected")
        case .reconnecting(let attempt, let delayMs):
            return L10n.format("status.connection.reconnectingAttempt", Int64(attempt), Int64(max(0, delayMs) / 1000))
        case .failed(let message):
            return message.isEmpty ? L10n.string("status.connection.failed") : message
        }
    }

    private func connectionTone(_ state: HermesConnectionState) -> HermesTone {
        switch state {
        case .connected: return .success
        case .connecting, .reconnecting: return .warning
        case .disconnected, .failed: return .danger
        }
    }

    private func networkText(_ value: NetworkStatus) -> String {
        switch value {
        case .unknown: return L10n.string("status.network.unknown")
        case .online: return L10n.string("status.network.online")
        case .offline: return L10n.string("status.network.offline")
        }
    }

    private func networkTone(_ value: NetworkStatus) -> HermesTone {
        switch value {
        case .online: return .success
        case .offline: return .danger
        case .unknown: return .neutral
        }
    }

    private func serverText(_ value: ServerStatus) -> String {
        switch value {
        case .unknown: return L10n.string("status.server.unknown")
        case .available: return L10n.string("status.server.available")
        case .degraded: return L10n.string("status.server.degraded")
        case .unavailable: return L10n.string("status.server.unavailable")
        }
    }

    private func serverTone(_ value: ServerStatus) -> HermesTone {
        switch value {
        case .available: return .success
        case .degraded: return .warning
        case .unavailable: return .danger
        case .unknown: return .neutral
        }
    }

    private func generationText(_ value: GenerationStatus) -> String {
        switch value {
        case .idle: return L10n.string("status.generation.idle")
        case .generating: return L10n.string("status.generation.generating")
        case .waitingForInput: return L10n.string("status.generation.waitingForInput")
        case .failed: return L10n.string("status.generation.failed")
        }
    }

    private func generationTone(_ value: GenerationStatus) -> HermesTone {
        switch value {
        case .idle: return .neutral
        case .generating: return .accent
        case .waitingForInput: return .warning
        case .failed: return .danger
        }
    }

    private func toolText(_ value: ToolExecutionStatus) -> String {
        switch value {
        case .idle: return L10n.string("status.tools.idle")
        case .running: return L10n.string("status.tools.running")
        case .failed: return L10n.string("status.tools.failed")
        }
    }

    private func toolTone(_ value: ToolExecutionStatus) -> HermesTone {
        switch value {
        case .idle: return .neutral
        case .running: return .accent
        case .failed: return .danger
        }
    }

    private func backgroundText(_ value: BackgroundTaskStatus) -> String {
        value == .running ? L10n.string("status.background.running") : L10n.string("status.background.idle")
    }
}
#endif
