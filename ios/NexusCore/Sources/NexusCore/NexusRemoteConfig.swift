import Foundation
import Combine

/// Only data for already-bundled UI. Never enables capabilities or changes permissions.
struct NexusRemoteConfig: Decodable, Equatable, Sendable {
    struct Values: Decodable, Equatable, Sendable {
        let short_welcome: String
        let chat_placeholder: String
        let dashboard_refresh_seconds: Int
        let diagnostics_label: String
        static let defaults = Self(short_welcome: "今天，有什么值得弄明白的事？",
                                   chat_placeholder: "有问题，随便问",
                                   dashboard_refresh_seconds: 15,
                                   diagnostics_label: "远程诊断")
        var isValid: Bool {
            func text(_ s: String, limit: Int) -> Bool {
                !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                s.count <= limit && !s.unicodeScalars.contains { $0.value < 32 } &&
                !["http://", "https://", "<script", "javascript:"].contains { s.lowercased().contains($0) }
            }
            return text(short_welcome, limit: 80) && text(chat_placeholder, limit: 24) &&
                text(diagnostics_label, limit: 24) && (5...120).contains(dashboard_refresh_seconds)
        }
    }
    let schema_version: Int
    let revision: Int
    let values: Values
    let updated_at: Int
    var isValid: Bool { schema_version == 1 && revision > 0 && updated_at > 0 && values.isValid }
}

@MainActor final class NexusRemoteConfigStore: ObservableObject {
    static let shared = NexusRemoteConfigStore()
    @Published private(set) var values = NexusRemoteConfig.Values.defaults
    @Published private(set) var configRevision: Int? = nil
    private var polling: Task<Void, Never>?
    private var generation = UUID()
    // This is an in-memory identity; no credential or server response is persisted.
    private var scope: String?
    var shortWelcome: String {
        guard values.short_welcome == NexusRemoteConfig.Values.defaults.short_welcome else { return values.short_welcome }
        let choices = [
            "今天，有什么值得弄明白的事？",
            "把好奇变成一个问题。",
            "想了很久的那件事，不妨从这里开始。",
            "今天有什么想学会的东西？",
            "一个好问题，值得认真想一想。",
            "不必想清楚再开口，我们可以一起梳理。"
        ]
        let day = Calendar.current.ordinality(of: .day, in: .era, for: Date()) ?? 0
        return choices[day % choices.count]
    }
    var chatPlaceholder: String { values.chat_placeholder }
    var dashboardRefreshSeconds: Int { values.dashboard_refresh_seconds }
    var diagnosticsLabel: String { values.diagnostics_label }

    /// Repeated global refreshes do not grow polling tasks. Changing auth/origin
    /// cancels old results before the next response can update the UI.
    func start(client: APIClient) {
        guard let cookie = client.cookie, client.baseURL.scheme?.lowercased() == "https" else { reset(); return }
        let identity = client.baseURL.absoluteString + "\n" + cookie
        if scope == identity && polling != nil { return }
        reset()
        scope = identity
        let stamp = generation
        polling = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let snapshot: NexusRemoteConfig = try await client.decode(NexusRemoteConfig.self, path: "api/nexus/remote-config")
                    guard let self, self.generation == stamp, !Task.isCancelled else { return }
                    self.apply(snapshot)
                } catch {
                    // Existing good config or defaults remain, never block chat.
                }
                do { try await Task.sleep(nanoseconds: 30_000_000_000) }
                catch { return }
            }
        }
    }
    func apply(_ snapshot: NexusRemoteConfig) {
        guard snapshot.isValid, snapshot.revision >= (configRevision ?? 0) else { return }
        if values != snapshot.values { values = snapshot.values }
        if configRevision != snapshot.revision { configRevision = snapshot.revision }
    }
    func reset() {
        polling?.cancel(); polling = nil; generation = UUID(); scope = nil
        if values != .defaults { values = .defaults }
        if configRevision != nil { configRevision = nil }
    }
}
