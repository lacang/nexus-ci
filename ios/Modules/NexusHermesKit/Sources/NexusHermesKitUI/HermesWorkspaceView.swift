#if canImport(SwiftUI)
import SwiftUI
import Foundation
import NexusHermesKit

/// 独立入口（预览/未来独立 Tab）。嵌入 `ChatRootView` 时使用 `HermesWorkspaceView`，复用外层 NavigationStack。
public struct HermesRootView: View {
    @Environment(\.dismiss) private var dismiss
    private let defaultServerURL: String?

    public init(defaultServerURL: String? = nil) {
        self.defaultServerURL = defaultServerURL
    }

    public var body: some View {
        NavigationStack {
            HermesWorkspaceView(defaultServerURL: defaultServerURL)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L10n.string("common.close")) { dismiss() }
                    }
                }
        }
    }
}

public struct HermesWorkspaceView: View {
    @ObservedObject private var model = HermesWorkspaceModel.shared
    @ObservedObject private var deepLinkRouter = HermesDeepLinkRouter.shared
    private let defaultServerURL: String?
    @State private var showAbout = false

    public init(defaultServerURL: String? = nil) {
        self.defaultServerURL = defaultServerURL
    }

    public var body: some View {
        HermesSessionsView(model: model, onAbout: { showAbout = true })
            .overlay(alignment: .top) {
                HermesNotificationBannerOverlay(center: model.notifications) { record in
                    model.notifications.markRead(id: record.id)
                    if let sessionID = record.sessionID, !sessionID.isEmpty {
                        model.showNotificationCenter = false
                        model.pendingOpenSessionID = sessionID
                    } else {
                        model.showNotificationCenter = true
                    }
                }
            }
            .task {
                await model.configure(defaultServerURL: defaultServerURL)
                await model.consumePendingDeepLink(from: deepLinkRouter)
            }
            .onChange(of: deepLinkRouter.pending) { _ in
                Task { await model.consumePendingDeepLink(from: deepLinkRouter) }
            }
            .sheet(isPresented: $model.showConnectionSheet) {
                HermesConnectionSheet(model: model)
            }
            .sheet(isPresented: $model.showDiagnostics) {
                HermesDiagnosticsView(model: model)
            }
            .sheet(isPresented: $model.showSettings) {
                HermesSettingsView(workspace: model)
            }
            .sheet(isPresented: $model.showNotificationCenter) {
                HermesNotificationCenterView(center: model.notifications) { sessionID in
                    model.showNotificationCenter = false
                    model.pendingOpenSessionID = sessionID
                }
            }
            .sheet(isPresented: $showAbout) {
                HermesAboutView()
            }
    }
}

public struct HermesAboutView: View {
    @Environment(\.dismiss) private var dismiss

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: HermesSpace.lg) {
                    VStack(alignment: .leading, spacing: HermesSpace.xs) {
                        Text(L10n.string("app.title"))
                            .font(HermesFont.largeTitle)
                            .foregroundStyle(HermesPalette.textPrimary)
                        Text(L10n.string("about.version") + " " + version)
                            .font(HermesFont.footnote)
                            .foregroundStyle(HermesPalette.textSecondary)
                    }
                    HermesInlineMessage(L10n.string("about.disclaimer"))
                    VStack(alignment: .leading, spacing: HermesSpace.xs) {
                        Text(L10n.string("about.privacy"))
                            .font(HermesFont.headline)
                            .foregroundStyle(HermesPalette.textPrimary)
                        Text(L10n.string("about.privacy.description"))
                            .font(HermesFont.footnote)
                            .foregroundStyle(HermesPalette.textSecondary)
                    }
                }
                .padding(HermesSpace.lg)
            }
            .background(HermesPalette.background.ignoresSafeArea())
            .navigationTitle(Text(L10n.string("about.title")))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text(L10n.string("common.close"))
                    }
                }
            }
        }
    }

    private var version: String {
        let value = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        if let value, !value.isEmpty { return value }
        return L10n.string("common.unknown")
    }
}
#endif
