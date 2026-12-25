import Foundation
import SwiftUI
import NexusHermesKit
import NexusHermesKitUI

enum HermesCopyPreviewData {
    static var machines: [HermesCopyMachine] = []
    static var cloudAgents: [String] = []
    static var portalPlan: String = ""
    static var portalCredits: String = ""
    static var portalMember: String = ""
    static var portalRenews: String = ""

    @MainActor
    static func configureHermes(_ hermes: HermesWorkspaceModel, scene: String) {
        hermes.isLoadingSessions = false
        hermes.errorMessage = nil
        hermes.connectionBanner = .none
        hermes.serverURL = "https://hermes.preview.invalid"
        hermes.defaultServerURL = "https://hermes.preview.invalid"
        hermes.sessions = [
            SessionSummary(id: "preview-fitness", title: "Fitness plan", source: "hermes", model: "deepseek-chat", updatedAt: Date(timeIntervalSince1970: 1796000000), preview: "Plan next week's routine"),
            SessionSummary(id: "preview-brief", title: "Morning brief", source: "hermes", model: "deepseek-chat", updatedAt: Date(timeIntervalSince1970: 1795990000), preview: "Weekday morning brief"),
            SessionSummary(id: "preview-s3", title: "Weekend coffee plan", source: "hermes", model: "deepseek-chat", updatedAt: Date(timeIntervalSince1970: 1795900000), preview: "Pour-over ratio and gear")
        ]
        hermes.servers = [
            HermesServerProfile(id: "srv-home", name: "Home Server", serverURL: "https://home.preview.invalid"),
            HermesServerProfile(id: "srv-pc", name: "PC", serverURL: "https://pc.preview.invalid"),
            HermesServerProfile(id: "srv-laptop", name: "Laptop", serverURL: "https://laptop.preview.invalid")
        ]
        hermes.activeServerID = "srv-home"
        hermes.activeSessionID = "preview-fitness"
        hermes.draftsBySession = ["preview-fitness": "", "preview-brief": ""]
        hermes.turnStatesBySession = [:]
        hermes.pendingBySession = [:]
        hermes.loadingBySession = [:]
        hermes.hasOlderBySession = [:]

        let fixed = utcDate(2026, 12, 1, 1, 56)
        let fixedBrief = utcDate(2026, 12, 1, 1, 55)

        let fitnessTools = [
            ToolCallState(toolID: "fit-read", name: "Read file", phase: .completed, preview: "training/november-workouts.csv", summary: "Read a file and made 2 tool calls", durationS: 6),
            ToolCallState(toolID: "fit-gcal", name: "Google calendar", phase: .completed, preview: "next week • open morning slots", durationS: 6),
            ToolCallState(toolID: "fit-cal", name: "Calendar", phase: .completed, preview: "schedule 4 sessions • Training calendar", durationS: 6)
        ]
        let fitnessText = """
        Nice — plan next week's routine around my calendar and block the sessions.
        """
        let fitnessAssistant = """
        Here's next week's block, placed around your meetings with recovery between hard efforts:

        | Day | Time | Workout |
        | --- | --- | --- |
        | Mon | 7:00 AM | Easy run • 5 km |
        | Tue | 12:30 PM | Strength • upper body |
        | Thu | 6:30 AM | Intervals • 6 x 400 m |
        | Sat | 9:00 AM | Long run • 12 km |

        Added all four sessions to your Training calendar.
        """
        hermes.messagesBySession["preview-fitness"] = [
            NexusHermesKit.ChatMessage(id: "fit-user", role: .user, text: fitnessText, createdAt: fixed, updatedAt: fixed, status: .completed),
            NexusHermesKit.ChatMessage(id: "fit-assistant", role: .assistant, text: fitnessAssistant, createdAt: fixed.addingTimeInterval(20), updatedAt: fixed.addingTimeInterval(20), status: .completed, toolCalls: fitnessTools)
        ]

        let briefTools = [
            ToolCallState(toolID: "br-gcal", name: "Google calendar", phase: .completed, preview: "today's events & travel buffers", summary: "Searched the web and made 3 tool calls", durationS: 5),
            ToolCallState(toolID: "br-gmail", name: "Gmail", phase: .completed, preview: "search unread • needs reply", durationS: 5),
            ToolCallState(toolID: "br-web", name: "Searched the web", phase: .completed, preview: "local forecast today", durationS: 5),
            ToolCallState(toolID: "br-cron", name: "Schedule cronjob", phase: .completed, preview: "Weekday morning brief…", durationS: 4)
        ]
        let briefText = """
        Every weekday at 7am, send me my calendar, the emails that need me, and the weather.
        """
        let briefAssistant = """
        All set! I created Weekday morning brief. Every weekday at 7:00 AM I'll send you:
        • Today's calendar - meetings, rooms, and travel buffers
        • Priority inbox — emails that need your reply
        • Local weather - highs, lows, and rain alerts
        Weekday morning brief • Active • Mon-Fri
          7:00 AM
        Your first brief arrives tomorrow morning at 7:00 AM.
        """
        hermes.messagesBySession["preview-brief"] = [
            NexusHermesKit.ChatMessage(id: "br-user", role: .user, text: briefText, createdAt: fixedBrief, updatedAt: fixedBrief, status: .completed),
            NexusHermesKit.ChatMessage(id: "br-assistant", role: .assistant, text: briefAssistant, createdAt: fixedBrief.addingTimeInterval(20), updatedAt: fixedBrief.addingTimeInterval(20), status: .completed, toolCalls: briefTools)
        ]

        machines = [
            HermesCopyMachine(id: "m-home", name: "Home Server", status: "Signed in", isOn: true),
            HermesCopyMachine(id: "m-pc", name: "PC", status: "Signed in", isOn: true),
            HermesCopyMachine(id: "m-laptop", name: "Laptop", status: "Off", isOn: false)
        ]
        cloudAgents = ["Hermes Cloud Agent"]
        portalPlan = "Plus"
        portalCredits = "$25.00"
        portalMember = "STUDIO RIVERA"
        portalRenews = "20 DEC"
    }

    @MainActor
    static func configureCaps(_ caps: HermesCapabilitiesModel, scene: String) {
        if scene.contains("models") {
            caps.modelInfo = ModelInfo(model: "deepseek-chat", provider: "deepseek", autoContextLength: 128000, configContextLength: 128000, effectiveContextLength: 128000)
            caps.modelChoices = [
                HermesModelChoice(provider: "deepseek", providerName: "DeepSeek", model: "deepseek-chat", modelName: "DeepSeek Chat"),
                HermesModelChoice(provider: "deepseek", providerName: "DeepSeek", model: "deepseek-reasoner", modelName: "DeepSeek Reasoner"),
                HermesModelChoice(provider: "openai", providerName: "OpenAI", model: "gpt-4.1", modelName: "GPT-4.1")
            ]
        }
        if scene.contains("automations") || scene.contains("routines") {
            var job = CronJob(id: "job-morning", name: "Weekday morning brief", prompt: "Every weekday at 7am, send me my calendar, the emails that need me, and the weather.", schedule: nil, enabled: true, state: "active", deliver: "local")
            job.scheduleDisplay = "Weekday morning brief • Active • Mon-Fri 7:00 AM"
            caps.jobs = [job]
        }
    }

#if os(iOS)
    @MainActor
    static func configureDSH(_ model: AppModel, scene: String) {
        let nowMillis = Int(Date().timeIntervalSince1970 * 1000)
        model.dshStatus = DshStatus(online: true, version: "0.2.2-rc.5", plugin_version: nil, workspaces_count: 3, sessions_count: 12, capabilities: nil, fetched_at: nowMillis, error: nil)
        model.dshWorkspaces = [
            WorkspaceItem(id: "ws-super", path: "/workspace/super-agent", title: "Super-agent Workspace", session_ids: ["preview-dsh-s1"]),
            WorkspaceItem(id: "ws-root", path: "/", title: "/", session_ids: nil),
            WorkspaceItem(id: "ws-data", path: "/data", title: "data", session_ids: nil)
        ]
        model.dshModels = DshModelsResponse(default: DshModelDefault(provider: "tokenhub", model: "deepseek-v4-1-flash-261214", reasoning_effort: nil), groups: [DshModelGroup(provider: "tokenhub", models: [DshModelItem(id: "deepseek-v4-1-flash-261214", name: "deepseek-v4-1-flash-261214", context_window: 128000, reasoning: nil)])], reasoning_efforts: nil, count: 1)
        model.dshSchedules = [
            DshScheduleItem(id: "sch-cloud", title: "云端资产每日同步（DSH）", status: "enabled", enabled: true, running: false, schedule: "每天 05:40", next_run_at: .string("12月26日 05:40（6小时后）"), last_run_at: nil),
            DshScheduleItem(id: "sch-nexus", title: "Nexus-HermesKit 三天上游巡检与进度检查", status: "enabled", enabled: true, running: false, schedule: "每 3 天", next_run_at: .string("12月28日 03:29（3天后）"), last_run_at: nil)
        ]
        DSHCopyPreviewData.schedules = model.dshSchedules
        model.chatSessions["dsh"] = [
            SessionItem(id: "preview-dsh-s1", title: "Super-agent Workspace", agent: "dsh", live: nil, archived: false, created_at: nowMillis - 7_200_000, updated_at: nowMillis - 7_200_000, preview: nil, message_count: 12, tool_count: 34, cwd: "/workspace/super-agent", tokens: nil)
        ]
        model.currentSessionId["dsh"] = "preview-dsh-s1"
        let dshText = """
        • 逐页清单：APP-PAGES.md、HERMES-PAGES.md、FIX-REPORT-GLASS.md、SCREENSHOT-COMPARE.md、COMPARE.md、VERIFY-083.md、DELIVERY.md（均已入仓 docs/audit/glass-0.8.3/）
        • 发布说明：docs/RELEASE-NOTES-0.8.3.md；候选目录：/opt/data/nexus-release-candidates/0.8.3-hermes-dsh/
        • 真机清单：/opt/data/nexus-hermeskit-research/go-live/USER-DECISION-0.8.3.md（600）
        真机重点看：①对照 0.6.1 看浅/深色玻璃（对话未连接、DSH 页、顶栏/输入栏/卡片/空态/主题 7 色与外观）；②任务页三类数据是否正常加载、时间显示正确；③全双工语音/DSH 控制台/深链回归。候选仍 deviceVerified=false；已知有意偏离：5 Tab 用系统 TabBar（未换 0.6.1 玻璃 Dock）、composer 工具条合并为 radius16、caption2 12pt/对比度提高、系统 sheet 不覆盖材质。
        """
        model.messages["dsh"] = [
            ChatMessage(role: "assistant", text: dshText, ts: nowMillis - 60_000)
        ]
        model.dshSessionConfigs["preview-dsh-s1"] = DshSessionConfig(provider: "tokenhub", model: "deepseek-v4-1-flash-261214", reasoning_effort: nil)
        model.streaming["dsh"] = false
        model.pendingText["dsh"] = ""
        model.pendingStatus["dsh"] = ""
        model.drafts["dsh"] = ""
        DSHCopyPreviewData.workspaceName = "Super-agent Workspace"
        DSHCopyPreviewData.modelName = "deepseek-v4-1-flash-261214"
        DSHCopyPreviewData.footerLeft = "121 轮 354 步 · 173M tok · …"
        DSHCopyPreviewData.footerRight = "27%"
        DSHCopyPreviewData.providers = [
            (name: "DeepSeek", sub: "tokenhub", custom: false),
            (name: "tokenhub", sub: "自定义", custom: true),
            (name: "ark", sub: "自定义", custom: true)
        ]
        DSHCopyPreviewData.superAgentLines = [
            "• 逐页清单：APP-PAGES.md、HERMES-PAGES.md、FIX-REPORT-GLASS.md、SCREENSHOT-COMPARE.md、COMPARE.md、VERIFY-083.md、DELIVERY.md（均已入仓 docs/audit/glass-0.8.3/）",
            "• 发布说明：docs/RELEASE-NOTES-0.8.3.md；候选目录：/opt/data/nexus-release-candidates/0.8.3-hermes-dsh/",
            "• 真机清单：/opt/data/nexus-hermeskit-research/go-live/USER-DECISION-0.8.3.md（600）",
            "真机重点看：①对照 0.6.1 看浅/深色玻璃；②任务页三类数据；③全双工语音/DSH 控制台/深链回归。"
        ]
    }

#endif

    private static func utcDate(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        var comps = DateComponents()
        comps.year = y; comps.month = m; comps.day = d; comps.hour = h; comps.minute = min
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal.date(from: comps) ?? Date()
    }
}
