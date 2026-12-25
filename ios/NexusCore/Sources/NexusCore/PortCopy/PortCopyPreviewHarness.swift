#if os(iOS)
import SwiftUI
import NexusHermesKit
import NexusHermesKitUI

public struct PortCopyPreviewRoot: View {
    @ObservedObject var model: AppModel
    @ObservedObject var caps: HermesCapabilitiesModel
    let scene: String

    public init(model: AppModel, caps: HermesCapabilitiesModel, scene: String) {
        self.model = model
        self.caps = caps
        self.scene = scene
    }

    public var body: some View {
        Group {
            switch scene {
            case "port-hermes-chat-fitness":
                NavigationStack {
                    HermesCopyConversationView(model: HermesWorkspaceModel.shared, sessionID: "preview-fitness")
                }
            case "port-hermes-chat-brief":
                NavigationStack {
                    HermesCopyConversationView(model: HermesWorkspaceModel.shared, sessionID: "preview-brief")
                }
            case "port-hermes-sessions":
                NavigationStack {
                    HermesCopySessionsView(model: HermesWorkspaceModel.shared)
                }
            case "port-hermes-settings":
                NavigationStack {
                    HermesCopySettingsView(workspace: HermesWorkspaceModel.shared)
                }
            case "port-hermes-connections":
                NavigationStack {
                    HermesCopyConnectionsView(workspace: HermesWorkspaceModel.shared, initialConnected: Set(["seed-1", "seed-2", "seed-3", "seed-4"]))
                }
            case "port-hermes-providers":
                NavigationStack {
                    HermesCopyProvidersView(workspace: HermesWorkspaceModel.shared, initialConnected: Set(HermesCopyProviderCatalog.connected.map { $0.id }))
                }
            case "port-hermes-machines":
                NavigationStack {
                    HermesCopyMachinesView(workspace: HermesWorkspaceModel.shared)
                }
            case "port-hermes-portal":
                NavigationStack {
                    HermesCopyPortalView(workspace: HermesWorkspaceModel.shared)
                }
            case "port-hermes-models":
                NavigationStack {
                    HermesCopyModelsView(workspace: HermesWorkspaceModel.shared, caps: caps, sessionID: "preview-fitness")
                }
            case "port-hermes-automations":
                NavigationStack {
                    HermesCopyAutomationsView(workspace: HermesWorkspaceModel.shared, caps: caps)
                }
            case "port-dsh-home":
                DSHCopyWorkspaceView(model: model, previewRoute: "home", previewMode: true)
            case "port-dsh-sidebar":
                DSHCopyWorkspaceView(model: model, previewRoute: "sidebar", previewMode: true)
            case "port-dsh-chat":
                DSHCopyWorkspaceView(model: model, previewRoute: "chat", previewMode: true)
            case "port-dsh-plugins":
                DSHCopyWorkspaceView(model: model, previewRoute: "plugins", previewMode: true)
            case "port-dsh-schedule":
                DSHCopyWorkspaceView(model: model, previewRoute: "schedule", previewMode: true)
            case "port-dsh-settings":
                DSHCopyWorkspaceView(model: model, previewRoute: "settings", previewMode: true)
            case "port-dsh-models":
                DSHCopyWorkspaceView(model: model, previewRoute: "models", previewMode: true)
            case "port-dsh-model-menu":
                DSHCopyWorkspaceView(model: model, previewRoute: "modelMenu", previewMode: true)
            case "port-dsh-superagent":
                DSHCopyWorkspaceView(model: model, previewRoute: "superagent", previewMode: true)
            case "port-dsh-teams":
                DSHCopyWorkspaceView(model: model, previewRoute: "teams", previewMode: true)
            case "port-dsh-more":
                DSHCopyWorkspaceView(model: model, previewRoute: "more", previewMode: true)
            default:
                Text("Unknown scene: \(scene)")
            }
        }
    }

    @MainActor
    public static func configure(model: AppModel, caps: HermesCapabilitiesModel, scene: String) {
        model.booting = false
        model.authenticated = true
        model.locked = false
        model.dotLoaded = true
        model.selectedEngine = .hermes
        model.selectedTab = .chat
        HermesCopyPreviewData.configureHermes(HermesWorkspaceModel.shared, scene: scene)
        HermesCopyPreviewData.configureCaps(caps, scene: scene)
        if scene.hasPrefix("port-dsh") {
            HermesCopyPreviewData.configureDSH(model, scene: scene)
            UserDefaults.standard.set(scene == "port-dsh-models" ? 1 : 0, forKey: "dsh.copy.settingsTab")
            UserDefaults.standard.set("deepseek-v4-1-flash-261214", forKey: "dsh.copy.model")
            UserDefaults.standard.set("中文", forKey: "dsh.copy.language")
            UserDefaults.standard.set("浅色", forKey: "dsh.copy.appearance")
            UserDefaults.standard.set("完全权限", forKey: "dsh.copy.permission")
            UserDefaults.standard.set(false, forKey: "dsh.copy.agentTeams")
        }
    }
}
#endif
