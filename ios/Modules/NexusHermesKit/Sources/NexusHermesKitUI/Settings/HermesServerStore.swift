import Foundation
import NexusHermesKit

/// 多服务器配置（非敏感信息）；凭据只存 Keychain，按 `profile.id` 分账号。
public struct HermesServerProfile: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var serverURL: String
    public var createdAt: Date

    public init(id: String = UUID().uuidString, name: String, serverURL: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.serverURL = serverURL
        self.createdAt = createdAt
    }
}

public enum HermesServerCredentialAccount {
    public static let service = "com.tianshu.nexus.hermeskit"

    public static func account(for profileID: String) -> String {
        "server-\(profileID)"
    }

    public static func legacyAccount() -> String {
        "credentials"
    }
}

public enum HermesServerURL {
    public static func normalize(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else {
            return nil
        }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        while components?.path.hasSuffix("/") == true && components?.path != "/" {
            components?.path.removeLast()
        }
        if components?.path == "/" { components?.path = "" }
        return components?.url?.absoluteString ?? trimmed
    }

    public static func defaultName(for raw: String) -> String {
        if let url = URL(string: raw), let host = url.host, !host.isEmpty {
            return host
        }
        return raw
    }
}

/// 服务器列表持久化：UserDefaults 只保存名称/URL/ID；token 不写入这里。
public struct HermesServerStore {
    public static let profilesKey = "nexus.hermes.servers.v1"
    public static let activeKey = "nexus.hermes.activeServerID"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> [HermesServerProfile] {
        guard let data = defaults.data(forKey: Self.profilesKey) else { return [] }
        return (try? JSONDecoder().decode([HermesServerProfile].self, from: data)) ?? []
    }

    public func save(_ profiles: [HermesServerProfile]) {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        defaults.set(data, forKey: Self.profilesKey)
    }

    public func activeID() -> String? {
        defaults.string(forKey: Self.activeKey)
    }

    public func setActiveID(_ id: String?) {
        if let id {
            defaults.set(id, forKey: Self.activeKey)
        } else {
            defaults.removeObject(forKey: Self.activeKey)
        }
    }
}

/// 配置/环境页面只读脱敏：任何敏感键（key/token/secret/password 等）的值都只显示掩码。
public enum HermesConfigRedactor {
    private static let sensitiveFragments = ["key", "token", "secret", "password", "credential", "authorization", "cookie", "session"]

    public static func isSensitive(key: String) -> Bool {
        let lowered = key.lowercased()
        return sensitiveFragments.contains { lowered.contains($0) }
    }

    public static func redacted(_ value: JSONValue, key: String? = nil) -> JSONValue {
        if let key, isSensitive(key: key) { return .string("••••••") }
        switch value {
        case .object(let object):
            var result: [String: JSONValue] = [:]
            for (childKey, childValue) in object {
                result[childKey] = redacted(childValue, key: childKey)
            }
            return .object(result)
        case .array(let array):
            return .array(array.map { redacted($0) })
        default:
            return value
        }
    }

    public static func redactedText(_ value: JSONValue) -> String {
        let redacted = redacted(value)
        return (try? redacted.encodedString(prettyPrinted: true)) ?? redacted.displayText
    }
}

public struct HermesAutomationDraft: Equatable {
    public var name: String
    public var schedule: String
    public var prompt: String
    public var deliver: String

    public init(name: String = "", schedule: String = "", prompt: String = "", deliver: String = "local") {
        self.name = name
        self.schedule = schedule
        self.prompt = prompt
        self.deliver = deliver
    }
}

public enum HermesAutomationValidator {
    public static func scheduleError(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return L10n.string("automations.validation.scheduleRequired") }
        if trimmed.hasPrefix("@") { return nil }
        let fields = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).count
        if fields != 5 && fields != 6 { return L10n.string("automations.validation.scheduleFormat") }
        return nil
    }

    public static func promptError(_ value: String) -> String? {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L10n.string("automations.validation.promptRequired") : nil
    }

    public static func nameError(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return L10n.string("automations.validation.nameRequired") }
        if trimmed.count > 120 { return L10n.string("automations.validation.nameTooLong") }
        return nil
    }

    public static func validate(_ draft: HermesAutomationDraft) -> [String] {
        var errors: [String] = []
        if let error = nameError(draft.name) { errors.append(error) }
        if let error = scheduleError(draft.schedule) { errors.append(error) }
        if let error = promptError(draft.prompt) { errors.append(error) }
        if draft.deliver.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append(L10n.string("automations.validation.deliverRequired"))
        }
        return errors
    }
}

