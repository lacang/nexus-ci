#if os(iOS) && canImport(AppIntents) && canImport(SwiftUI)
import Foundation
import AppIntents

struct HermesOpenChatIntent: AppIntent {
    static var title: LocalizedStringResource = "app.intents.openConversation.title"
    static var description: IntentDescription = IntentDescription("app.intents.openConversation.description")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            HermesDeepLinkRouter.shared.handle(.conversation(sessionID: nil))
        }
        return .result()
    }
}

struct HermesNewChatIntent: AppIntent {
    static var title: LocalizedStringResource = "app.intents.newConversation.title"
    static var description: IntentDescription = IntentDescription("app.intents.newConversation.description")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "app.intents.newConversation.prompt", default: "")
    var prompt: String

    func perform() async throws -> some IntentResult {
        let promptValue = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        await MainActor.run {
            HermesDeepLinkRouter.shared.handle(.newConversation(prompt: promptValue.isEmpty ? nil : promptValue))
        }
        return .result()
    }
}

struct HermesAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: HermesOpenChatIntent(),
            phrases: ["打开 \(.applicationName) 对话"],
            shortTitle: "app.intents.shortcut.openChat",
            systemImageName: "bubble.left.and.bubble.right"
        )
        AppShortcut(
            intent: HermesNewChatIntent(),
            phrases: ["新建 \(.applicationName) 会话"],
            shortTitle: "app.intents.shortcut.newChat",
            systemImageName: "square.and.pencil"
        )
    }
}
#endif
