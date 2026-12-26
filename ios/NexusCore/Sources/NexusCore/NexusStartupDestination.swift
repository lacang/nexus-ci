import Foundation

/// Only local, explicit launch preferences. Invalid stored values fall back
/// to the previous startDot preference instead of silently selecting a model.
enum NexusStartupDestination: Equatable {
    case home, dot, hermes, dsh, dshMac, codex, tasks, projects, devices, features, lastEngine
    case provider(String)

    static let key = "nexus.startupDestination"
    static let fixedOptions: [(key: String, title: String)] = [
        ("home", "首页 · 自由对话"), ("dot", "Dot"), ("hermes", "Hermes 原生对话"),
        ("dsh", "DSH 工作区"), ("dsh-mac", "家中 Mac DSH"), ("codex", "Codex"),
        ("last-engine", "上次聊天对象"), ("tasks", "任务"), ("projects", "工程"),
        ("devices", "设备"), ("features", "功能中心")
    ]

    static func resolve(_ value: String?, legacyDot: Bool) -> Self {
        switch value ?? "" {
        case "home": return .home
        case "dot": return .dot
        case "hermes": return .hermes
        case "dsh": return .dsh
        case "dsh-mac": return .dshMac
        case "codex": return .codex
        case "tasks": return .tasks
        case "projects": return .projects
        case "devices": return .devices
        case "features": return .features
        case "last-engine": return .lastEngine
        case let key where key.hasPrefix("provider:"):
            let id = String(key.dropFirst("provider:".count))
            if !id.isEmpty && id.count <= 128 &&
                !id.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) {
                return .provider(id)
            }
            return legacyDot ? .dot : .home
        default: return legacyDot ? .dot : .home
        }
    }
}

/// Do not repeat a cold-start link against a different configured server.
/// Storage is transient; never persists query contents or credentials.
struct NexusDeferredLaunchLink {
    let url: URL
    let server: String
    func ready(authenticated: Bool, locked: Bool, booting: Bool, currentServer: String) -> Bool {
        authenticated && !locked && !booting && matches(currentServer)
    }
    func matches(_ current: String) -> Bool {
        server.trimmingCharacters(in: .whitespacesAndNewlines) ==
        current.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
