import Foundation

/// `nexus-hermes://` 深链。纯逻辑，可 Linux 单测。
public enum HermesDeepLink: Equatable, Sendable {
    case conversation(sessionID: String?)
    case newConversation(prompt: String?)
    case notifications
    case settings

    public static let scheme = "nexus-hermes"

    public static func parse(_ url: URL) -> HermesDeepLink? {
        guard url.scheme?.lowercased() == scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let host = (components.host ?? "").lowercased()
        let path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let route = host.isEmpty ? path : host
        let items = components.queryItems ?? []
        func value(_ names: String...) -> String? {
            for item in items where names.contains(item.name) {
                if let value = item.value, !value.isEmpty { return value }
            }
            return nil
        }
        switch route {
        case "conversation", "chat":
            return .conversation(sessionID: value("session_id", "session", "id"))
        case "new", "new-conversation":
            return .newConversation(prompt: value("prompt", "text"))
        case "notifications":
            return .notifications
        case "settings":
            return .settings
        default:
            return nil
        }
    }

    public var url: URL? {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = "conversation"
        switch self {
        case .conversation(let sessionID):
            components.host = "conversation"
            if let sessionID, !sessionID.isEmpty {
                components.queryItems = [URLQueryItem(name: "session_id", value: sessionID)]
            }
        case .newConversation(let prompt):
            components.host = "new"
            if let prompt, !prompt.isEmpty {
                components.queryItems = [URLQueryItem(name: "prompt", value: prompt)]
            }
        case .notifications:
            components.host = "notifications"
        case .settings:
            components.host = "settings"
        }
        return components.url
    }
}
