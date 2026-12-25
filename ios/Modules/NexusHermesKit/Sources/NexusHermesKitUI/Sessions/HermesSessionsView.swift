#if canImport(SwiftUI)
import SwiftUI
import Foundation
import NexusHermesKit

public struct HermesSessionsView: View {
    @ObservedObject var model: HermesWorkspaceModel
    var onAbout: (() -> Void)?

    @State private var searchText = ""
    @State private var newSessionID: String?
    @State private var renameTarget: SessionSummary?
    @State private var deleteTarget: SessionSummary?

    public init(model: HermesWorkspaceModel, onAbout: (() -> Void)? = nil) {
        self.model = model
        self.onAbout = onAbout
    }

    private var filteredSessions: [SessionSummary] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.sessions.filter { session in
            guard !session.archived else { return false }
            guard !query.isEmpty else { return true }
            return session.title.localizedCaseInsensitiveContains(query)
                || (session.preview ?? "").localizedCaseInsensitiveContains(query)
                || (session.model ?? "").localizedCaseInsensitiveContains(query)
        }
    }

    private var pendingApprovals: Int {
        model.pendingBySession.values.flatMap { $0 }.filter { $0.kind == .approval }.count
    }

    private var pendingQuestions: Int {
        model.pendingBySession.values.flatMap { $0 }.filter { $0.kind == .clarify }.count
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: HermesSpace.sm) {
                header
                searchField
                if model.connectionBanner != .none {
                    HermesConnectionBanner(
                        state: model.connectionBanner,
                        onRetry: { Task { await model.retryConnection() } },
                        onSignIn: { model.showConnectionSheet = true },
                        onDiagnostics: { model.showDiagnostics = true }
                    )
                }
                if pendingApprovals + pendingQuestions > 0 {
                    pendingBanner
                }
                if let error = model.errorMessage {
                    HermesErrorBanner(error) {
                        Task { await model.refreshSessions() }
                    }
                }
                if model.isLoadingSessions && model.sessions.isEmpty {
                    HermesLoadingRow(L10n.string("loading.sessions"))
                } else if filteredSessions.isEmpty {
                    emptyState
                } else {
                    ForEach(filteredSessions) { session in
                        NavigationLink {
                            HermesConversationView(model: model, sessionID: session.id)
                        } label: {
                            HermesSessionRow(
                                session: session,
                                isRunning: model.turnStatesBySession[session.id]?.isRunning ?? session.running,
                                needsYou: !(model.pendingBySession[session.id] ?? []).isEmpty,
                                pendingCount: (model.pendingBySession[session.id] ?? []).count,
                                hasBackground: !(model.backgroundBySession[session.id] ?? []).isEmpty,
                                onRename: { renameTarget = session },
                                onArchive: { Task { await model.archiveSession(session.id, archived: true) } },
                                onDelete: { deleteTarget = session }
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                NavigationLink(
                    destination: HermesConversationView(model: model, sessionID: newSessionID ?? "")
                        .id(newSessionID ?? ""),
                    isActive: Binding(
                        get: { newSessionID != nil },
                        set: { if !$0 { newSessionID = nil } }
                    )
                ) {
                    EmptyView()
                }
                .hidden()
                NavigationLink(
                    destination: HermesConversationView(model: model, sessionID: model.pendingOpenSessionID ?? "")
                        .id(model.pendingOpenSessionID ?? ""),
                    isActive: Binding(
                        get: { model.pendingOpenSessionID != nil },
                        set: { if !$0 { model.pendingOpenSessionID = nil } }
                    )
                ) {
                    EmptyView()
                }
                .hidden()
            }
            .padding(.horizontal, HermesSpace.md)
            .padding(.vertical, HermesSpace.sm)
        }
        .background(HermesPalette.background.ignoresSafeArea())
        .refreshable {
            await model.refreshSessions()
        }
        .task {
            await model.refreshSessions()
        }
        .sheet(item: $renameTarget) { session in
            HermesRenameSheet(model: model, session: session)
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
                        await model.deleteSession(target.id)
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

    private var header: some View {
        HStack(spacing: HermesSpace.sm) {
            Button {
                model.showConnectionSheet = true
            } label: {
                HermesServerChip(model: model)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
            HermesNotificationBell(center: model.notifications) {
                model.showNotificationCenter = true
            }
            Button {
                Task {
                    if let summary = await model.createSession() {
                        newSessionID = summary.id
                    }
                }
            } label: {
                if model.isCreatingSession {
                    ProgressView().controlSize(.small).frame(width: 34, height: 34)
                } else {
                    Image(systemName: "square.and.pencil")
                        .font(.title3)
                        .frame(width: 34, height: 34)
                }
            }
            .disabled(!model.hasClient || model.isCreatingSession)
            .accessibilityLabel(Text(L10n.string("a11y.newSession")))
            Menu {
                Button {
                    model.showSettings = true
                } label: {
                    Text(L10n.string("settings.title"))
                }
                Button {
                    model.showDiagnostics = true
                } label: {
                    Text(L10n.string("diagnostics.title"))
                }
                Button {
                    model.showConnectionSheet = true
                } label: {
                    Text(L10n.string("servers.connectionSettings"))
                }
                Button {
                    onAbout?()
                } label: {
                    Text(L10n.string("about.title"))
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .frame(width: 34, height: 34)
            }
            .accessibilityLabel(Text(L10n.string("a11y.more")))
        }
        .padding(.top, HermesSpace.xs)
    }

    private var searchField: some View {
        HStack(spacing: HermesSpace.xs) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(HermesPalette.textTertiary)
            TextField("", text: $searchText)
                .textFieldStyle(.plain)
                .accessibilityLabel(Text(L10n.string("a11y.search")))
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(HermesPalette.textTertiary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(L10n.string("sessions.searchClear")))
            }
        }
        .overlay(alignment: .leading) {
            if searchText.isEmpty {
                Text(L10n.string("sessions.search.placeholder"))
                    .font(HermesFont.footnote)
                    .foregroundStyle(HermesPalette.textTertiary)
                    .padding(.leading, 22)
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, HermesSpace.sm)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
            .fill(HermesPalette.surface))
        .overlay(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
            .stroke(HermesPalette.separator.opacity(0.6), lineWidth: 1))
    }

    private var pendingBanner: some View {
        HStack(spacing: HermesSpace.sm) {
            Image(systemName: "exclamationmark.bubble.fill")
                .foregroundStyle(HermesPalette.warning)
            if pendingApprovals > 0 {
                Text(L10n.format("sessions.pendingApprovals", Int64(pendingApprovals)))
                    .font(HermesFont.footnote)
            }
            if pendingQuestions > 0 {
                Text(L10n.format("sessions.pendingQuestions", Int64(pendingQuestions)))
                    .font(HermesFont.footnote)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(HermesPalette.warning)
        .padding(HermesSpace.sm)
        .background(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
            .fill(HermesPalette.stateTintWarning))
        .overlay(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
            .stroke(HermesPalette.warning, lineWidth: 1))
    }

    @ViewBuilder
    private var emptyState: some View {
        let searching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if searching {
            HermesEmptyState(
                L10n.string("empty.search.title"),
                systemImage: "magnifyingglass",
                description: L10n.string("empty.search.description")
            )
        } else if !model.hasClient {
            HermesEmptyState(
                L10n.string("sessions.empty.title"),
                systemImage: "tray",
                description: L10n.string("sessions.empty.description"),
                actionTitle: L10n.string("servers.connectionSettings"),
                action: { model.showConnectionSheet = true }
            )
        } else {
            HermesEmptyState(
                L10n.string("sessions.empty.title"),
                systemImage: "tray",
                description: L10n.string("sessions.empty.description"),
                actionTitle: L10n.string("sessions.new.title"),
                action: {
                    guard !model.isCreatingSession else { return }
                    Task {
                        if let summary = await model.createSession() {
                            newSessionID = summary.id
                        }
                    }
                }
            )
        }
    }
}

private struct HermesServerChip: View {
    @ObservedObject var model: HermesWorkspaceModel

    var body: some View {
        HStack(spacing: HermesSpace.xs) {
            Circle()
                .fill(tone.color)
                .frame(width: 8, height: 8)
            Text(verbatim: host)
                .font(HermesFont.footnote.weight(.medium))
                .lineLimit(1)
            HermesStatusPill(text, tone: tone)
        }
        .padding(.horizontal, HermesSpace.sm)
        .padding(.vertical, 6)
        .background(Capsule().fill(HermesPalette.surface))
        .overlay(Capsule().stroke(HermesPalette.separator.opacity(0.6), lineWidth: 1))
    }

    private var host: String {
        let value = model.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return L10n.string("sessions.noServer") }
        if let url = URL(string: value), let host = url.host, !host.isEmpty {
            return host
        }
        return value
    }

    private var text: String {
        if !model.hasClient { return L10n.string("sessions.noServer") }
        switch model.status.connection {
        case .connected: return L10n.string("status.connection.connected")
        case .connecting: return L10n.string("status.connection.connecting")
        case .reconnecting: return L10n.string("status.connection.reconnecting")
        case .failed: return L10n.string("status.connection.failed")
        case .disconnected: return L10n.string("status.connection.disconnected")
        }
    }

    private var tone: HermesTone {
        if !model.hasClient { return .neutral }
        switch model.status.connection {
        case .connected: return .success
        case .connecting, .reconnecting: return .warning
        case .failed: return .danger
        case .disconnected: return .neutral
        }
    }
}

private struct HermesSessionRow: View {
    let session: SessionSummary
    let isRunning: Bool
    let needsYou: Bool
    let pendingCount: Int
    let hasBackground: Bool
    let onRename: () -> Void
    let onArchive: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: HermesSpace.xs) {
            HStack(alignment: .firstTextBaseline, spacing: HermesSpace.sm) {
                Text(session.title)
                    .font(HermesFont.headline)
                    .foregroundStyle(HermesPalette.textPrimary)
                    .lineLimit(1)
                if isRunning {
                    HermesStatusPill(L10n.string("sessions.row.running"), tone: .accent)
                }
                if needsYou {
                    HermesStatusPill(
                        pendingCount > 1 ? "\(L10n.string("sessions.row.needsYou")) \(pendingCount)" : L10n.string("sessions.row.needsYou"),
                        tone: .warning
                    )
                }
                if session.pinned {
                    HermesStatusPill(L10n.string("sessions.row.pinned"), tone: .neutral)
                }
                Spacer(minLength: 0)
            }
            if let preview = session.preview, !preview.isEmpty {
                Text(preview)
                    .font(HermesFont.footnote)
                    .foregroundStyle(HermesPalette.textSecondary)
                    .lineLimit(1)
            }
            HStack(spacing: HermesSpace.xs) {
                if let model = session.model, !model.isEmpty {
                    Text(verbatim: model)
                        .font(HermesFont.caption2)
                        .foregroundStyle(HermesPalette.textTertiary)
                        .lineLimit(1)
                }
                if let messageCount = session.messageCount {
                    Text(L10n.format("sessions.row.messageCount", Int64(messageCount)))
                        .font(HermesFont.caption2)
                        .foregroundStyle(HermesPalette.textTertiary)
                }
                Spacer(minLength: 0)
                if hasBackground {
                    HermesStatusPill(L10n.string("chat.background"), tone: .info)
                }
                if let date = session.updatedAt ?? session.lastActiveAt {
                    Text(L10n.format("sessions.row.updatedAt", relativeDate(date)))
                        .font(HermesFont.caption2)
                        .foregroundStyle(HermesPalette.textTertiary)
                }
            }
        }
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous)
            .fill(HermesPalette.surface))
        .overlay(RoundedRectangle(cornerRadius: HermesRadius.lg, style: .continuous)
            .stroke(HermesPalette.separator.opacity(0.5), lineWidth: 1))
        .contentShape(Rectangle())
        .contextMenu {
            Button(action: onRename) {
                Text(L10n.string("sessions.menu.rename"))
            }
            Button(action: onArchive) {
                Text(L10n.string("sessions.menu.archive"))
            }
            Button(role: .destructive, action: onDelete) {
                Text(L10n.string("sessions.menu.delete"))
            }
        }
    }

    private func relativeDate(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

private struct HermesRenameSheet: View {
    @ObservedObject var model: HermesWorkspaceModel
    let session: SessionSummary
    @Environment(\.dismiss) private var dismiss
    @State private var title: String = ""
    @State private var saving = false
    @State private var didLoad = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: HermesSpace.md) {
                TextField("", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(Text(L10n.string("sessions.rename.placeholder")))
                if let error = model.errorMessage {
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
                        Task { @MainActor in
                            let ok = await model.renameSession(session.id, title: title)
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
#endif
