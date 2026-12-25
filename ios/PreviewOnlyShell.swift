#if os(iOS)
import SwiftUI
import Foundation
import NexusHermesKit
import NexusHermesKitUI
import NexusDesignTokens

public struct PreviewShellRoot: View {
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
            case "native-hermes-root":
                ChatRootView(model: model)
            case "native-hermes-sessions":
                NavigationStack { HermesSessionsView(model: HermesWorkspaceModel.shared) }
            case "native-hermes-chat":
                NavigationStack { HermesConversationView(model: HermesWorkspaceModel.shared, sessionID: "preview-fitness") }
            case "native-hermes-models":
                NavigationStack { HermesModelSettingsView(workspace: HermesWorkspaceModel.shared, caps: caps) }
            case "native-hermes-automations":
                NavigationStack { HermesAutomationsView(caps: caps) }
            case "native-hermes-settings":
                NavigationStack { HermesSettingsView(workspace: HermesWorkspaceModel.shared) }
            case "native-dsh-hub":
                DSHHubView(model: model)
            case "native-dsh-chat":
                NavigationStack { DSHServerView(model: model) }
            case "shell-hermes-chat", "shell-hermes-chat-restart":
                HermesWebShellView(initialSessionID: "preview-fitness", nexusServerURL: "http://127.0.0.1:18765/hermes/") { _ in }
            case "shell-hermes-e2e":
                HermesWebShellView(initialSessionID: "preview-fitness", nexusServerURL: "http://127.0.0.1:18765/hermes-auto/") { _ in }
            case "shell-dsh", "shell-dsh-restart":
                DSHConsoleView(store: DSHInstanceStore.shared)
            case "shell-dsh-e2e":
                DSHConsoleView(store: DSHInstanceStore.shared)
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
        model.serverURL = "https://120.53.91.20:8082/nexus"
        model.selectedEngine = .hermes
        model.selectedTab = scene.hasPrefix("native-dsh") || scene.hasPrefix("shell-dsh") ? .dsh : .chat

        // Hermes preview state
        HermesWorkspaceModel.shared.previewForceClient = true
        let hermes = HermesWorkspaceModel.shared
        hermes.isLoadingSessions = false
        hermes.errorMessage = nil
        hermes.connectionBanner = .none
        hermes.serverURL = "http://120.53.91.20/hermes/"
        hermes.defaultServerURL = "http://120.53.91.20/hermes/"
        let now = Date()
        hermes.sessions = [
            SessionSummary(id: "preview-fitness", title: "Fitness plan", source: "hermes", model: "deepseek-chat", updatedAt: now.addingTimeInterval(-300), preview: "Plan next week's routine"),
            SessionSummary(id: "preview-brief", title: "Morning brief", source: "hermes", model: "deepseek-chat", updatedAt: now.addingTimeInterval(-3600), preview: "Weekday morning brief"),
            SessionSummary(id: "preview-s3", title: "Weekend coffee plan", source: "hermes", model: "deepseek-chat", updatedAt: now.addingTimeInterval(-86400), preview: "Pour-over ratio and gear"),
            SessionSummary(id: "preview-s4", title: "Home lab check", source: "hermes", model: "deepseek-chat", updatedAt: now.addingTimeInterval(-172800), preview: "Check containers and disk"),
        ]
        hermes.activeSessionID = "preview-fitness"
        hermes.draftsBySession = ["preview-fitness": "", "preview-brief": ""]
        hermes.turnStatesBySession = [:]
        hermes.pendingBySession = [:]
        hermes.loadingBySession = [:]
        hermes.messagesBySession["preview-fitness"] = [
            NexusHermesKit.ChatMessage(id: "fit-user", role: .user, text: "Plan next week's workouts around my calendar.", createdAt: now.addingTimeInterval(-120), updatedAt: now.addingTimeInterval(-120), status: .completed),
            NexusHermesKit.ChatMessage(id: "fit-asst", role: .assistant, text: "Here's next week's plan:\n\n| Day | Time | Workout |\n| --- | --- | --- |\n| Mon | 7:00 AM | Easy run · 5 km |\n| Tue | 12:30 PM | Strength · upper body |\n| Thu | 6:30 AM | Intervals · 6 × 400 m |\n| Sat | 9:00 AM | Long run · 12 km |\n\nAll four sessions were added to your training calendar.", createdAt: now.addingTimeInterval(-90), updatedAt: now.addingTimeInterval(-90), status: .completed),
        ]
        hermes.messagesBySession["preview-brief"] = [
            NexusHermesKit.ChatMessage(id: "br-user", role: .user, text: "Every weekday at 7am, send me my calendar, priority emails and weather.", createdAt: now.addingTimeInterval(-3600), updatedAt: now.addingTimeInterval(-3600), status: .completed),
            NexusHermesKit.ChatMessage(id: "br-asst", role: .assistant, text: "All set — Weekday morning brief is active.\n• Calendar and travel buffers\n• Priority inbox\n• Local weather", createdAt: now.addingTimeInterval(-3590), updatedAt: now.addingTimeInterval(-3590), status: .completed),
        ]

        // Capabilities preview state
        caps.isConfigured = true
        caps.isLoadingModels = false
        caps.isLoadingJobs = false
        caps.errorMessage = nil
        caps.modelInfo = ModelInfo(model: "deepseek-chat", provider: "deepseek", autoContextLength: 128000, configContextLength: 128000, effectiveContextLength: 128000)
        caps.modelChoices = [
            HermesModelChoice(provider: "deepseek", providerName: "DeepSeek", model: "deepseek-chat", modelName: "DeepSeek Chat"),
            HermesModelChoice(provider: "deepseek", providerName: "DeepSeek", model: "deepseek-reasoner", modelName: "DeepSeek Reasoner"),
            HermesModelChoice(provider: "openai", providerName: "OpenAI", model: "gpt-4.1", modelName: "GPT-4.1"),
        ]
        var job = CronJob(id: "job-morning", name: "Weekday morning brief", prompt: "Every weekday at 7am, send me my calendar, priority emails and weather.", schedule: nil, enabled: true, state: "active", deliver: "local")
        job.scheduleDisplay = "Weekday morning brief • Active • Mon-Fri 7:00 AM"
        caps.jobs = [job]

        // DSH native preview state
        let millis = Int(Date().timeIntervalSince1970 * 1000)
        model.dshStatus = DshStatus(online: true, version: "0.2.2-rc.5", plugin_version: nil, workspaces_count: 3, sessions_count: 12, capabilities: nil, fetched_at: millis, error: nil)
        model.dshWorkspaces = [
            WorkspaceItem(id: "ws-super", path: "/workspace/super-agent", title: "Super-agent Workspace", session_ids: ["preview-dsh-s1"]),
            WorkspaceItem(id: "ws-root", path: "/", title: "/", session_ids: nil),
        ]
        model.dshModels = DshModelsResponse(default: DshModelDefault(provider: "tokenhub", model: "deepseek-v4-1-flash-261214", reasoning_effort: nil), groups: [DshModelGroup(provider: "tokenhub", models: [DshModelItem(id: "deepseek-v4-1-flash-261214", name: "deepseek-v4-1-flash-261214", context_window: 128000, reasoning: nil)])], reasoning_efforts: nil, count: 1)
        model.dshSchedules = [
            DshScheduleItem(id: "sch-cloud", title: "云端资产每日同步（DSH）", status: "enabled", enabled: true, running: false, schedule: "每天 05:40", next_run_at: .string("12月26日 05:40（6小时后）"), last_run_at: nil),
            DshScheduleItem(id: "sch-nexus", title: "Nexus-HermesKit 三天上游巡检", status: "enabled", enabled: true, running: false, schedule: "每 3 天", next_run_at: .string("12月28日 03:29（3天后）"), last_run_at: nil),
        ]
        model.chatSessions["dsh"] = [
            SessionItem(id: "preview-dsh-s1", title: "Super-agent Workspace", agent: "dsh", live: nil, archived: false, created_at: millis - 7_200_000, updated_at: millis - 7_200_000, preview: nil, message_count: 12, tool_count: 34, cwd: "/workspace/super-agent", tokens: nil)
        ]
        model.currentSessionId["dsh"] = "preview-dsh-s1"
        model.messages["dsh"] = [
            ChatMessage(role: "assistant", text: "这是原生 DSH 基础对话页：会话列表、流式回复、输入框与模型选择都保留原生实现；完整能力请点「完整功能（网页版）」。", ts: millis - 60_000)
        ]
        model.dshSessionConfigs["preview-dsh-s1"] = DshSessionConfig(provider: "tokenhub", model: "deepseek-v4-1-flash-261214", reasoning_effort: nil)
        model.streaming["dsh"] = false
        model.pendingText["dsh"] = ""
        model.pendingStatus["dsh"] = ""
        model.drafts["dsh"] = ""

        // DSH store preview state
        let store = DSHInstanceStore.shared
        if scene == "native-dsh-hub" {
            if store.instances.isEmpty {
                if let origin = DSHOrigin(input: "https://mac.example.test") {
                    _ = store.add(name: "家里 Mac", pairing: DSHPairing(origin: origin, pairURL: nil))
                }
            }
        } else if scene.hasPrefix("shell-dsh") {
            if scene != "shell-dsh-restart" {
                store.clearAll()
                let link = scene == "shell-dsh-e2e"
                    ? "http://127.0.0.1:18765/dsh-auto/?token=fixturetoken"
                    : "http://127.0.0.1:18765/dsh/?token=fixturetoken"
                if let pairing = try? DSHPairing.parseWebLink(link) {
                    _ = store.add(name: "DSH 测试实例", pairing: pairing)
                }
                if scene == "shell-dsh-e2e" {
                    store.pendingOpenSessionID = "preview-dsh-s2"
                }
            }
            store.setViewportMode(.fit)
        }

        // Shell credentials for fixture (test-only values)
        let base = scene == "shell-hermes-e2e" ? "http://127.0.0.1:18765/hermes-auto/" : "http://127.0.0.1:18765/hermes/"
        HermesWebCredentialStore.save(HermesWebCredentials(baseURL: base, basicUsername: "wb", basicPassword: "fixture", username: "admin", password: "fixture"))
        UserDefaults.standard.set(base, forKey: HermesWebEndpoint.baseURLDefaultsKey)
    }
}
#endif
