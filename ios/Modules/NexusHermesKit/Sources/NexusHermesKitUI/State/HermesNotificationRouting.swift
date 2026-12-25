import Foundation
import NexusHermesKit

public enum HermesNotificationKind: String, Sendable, Equatable {
    case gateway
    case approval
    case clarify
    case error
    case background
}

public enum HermesNotificationAuthorization: String, Sendable, Equatable {
    case notDetermined
    case denied
    case authorized
    case provisional
    case ephemeral
    case unknown
}

public struct HermesInAppNotification: Identifiable, Equatable, Sendable {
    public let id: String
    public let key: String
    public var title: String
    public var body: String
    public let kind: HermesNotificationKind
    public let sessionID: String?
    public let createdAt: Date
    public var isRead: Bool

    public init(id: String, key: String, title: String, body: String, kind: HermesNotificationKind,
                sessionID: String?, createdAt: Date, isRead: Bool) {
        self.id = id
        self.key = key
        self.title = title
        self.body = body
        self.kind = kind
        self.sessionID = sessionID
        self.createdAt = createdAt
        self.isRead = isRead
    }
}

public struct HermesNotificationDraft: Equatable, Sendable {
    public let key: String
    public let titleKey: String
    public let bodyKey: String?
    public let body: String
    public let kind: HermesNotificationKind
    public let sessionID: String?

    public init(key: String, titleKey: String, bodyKey: String? = nil, body: String = "", kind: HermesNotificationKind, sessionID: String? = nil) {
        self.key = key
        self.titleKey = titleKey
        self.bodyKey = bodyKey
        self.body = body
        self.kind = kind
        self.sessionID = sessionID
    }
}

/// 事件 → 通知路由；不依赖 UIKit/UserNotifications，可在 Linux 单测。
public enum HermesNotificationRouter {
    public static func clearKey(for event: GatewayEvent) -> String? {
        guard case .notificationClear(let payload) = event.kind else { return nil }
        if payload.scope?.lowercased() == "all" { return "*" }
        if let key = payload.key, !key.isEmpty { return key }
        return nil
    }

    public static func showDraft(for event: GatewayEvent) -> HermesNotificationDraft? {
        switch event.kind {
        case .notificationShow(let payload):
            let body = payload.text ?? payload.detail ?? ""
            guard !body.isEmpty else { return nil }
            let key = payload.key ?? payload.id ?? "gateway-\(payload.kind ?? "notification")-\(body)"
            return HermesNotificationDraft(
                key: key,
                titleKey: "notifications.inApp.title",
                body: body,
                kind: .gateway,
                sessionID: event.sessionID
            )
        case .backgroundComplete(let payload), .btwComplete(let payload):
            let text = payload.text ?? payload.question ?? ""
            let key = "background-\(payload.taskID ?? text)"
            return HermesNotificationDraft(
                key: key,
                titleKey: "notifications.kind.background",
                bodyKey: text.isEmpty ? "notifications.body.background" : nil,
                body: text,
                kind: .background,
                sessionID: event.sessionID
            )
        case .error(let payload):
            let message = payload.message ?? ""
            let key = "error-\(event.sessionID ?? "-")-\(message)"
            return HermesNotificationDraft(
                key: key,
                titleKey: "notifications.kind.error",
                bodyKey: message.isEmpty ? "notifications.body.error" : nil,
                body: message,
                kind: .error,
                sessionID: event.sessionID
            )
        default:
            break
        }
        switch event.type {
        case "approval.request":
            let identifier = event.payload["prompt_id"]?.stringValue
                ?? event.payload["request_id"]?.stringValue
                ?? event.payload["id"]?.stringValue
                ?? "pending"
            return HermesNotificationDraft(
                key: "approval-\(event.sessionID ?? "-")-\(identifier)",
                titleKey: "notifications.kind.approval",
                bodyKey: "notifications.body.approval",
                kind: .approval,
                sessionID: event.sessionID
            )
        case "clarify.request":
            let identifier = event.payload["prompt_id"]?.stringValue
                ?? event.payload["request_id"]?.stringValue
                ?? event.payload["id"]?.stringValue
                ?? "pending"
            return HermesNotificationDraft(
                key: "clarify-\(event.sessionID ?? "-")-\(identifier)",
                titleKey: "notifications.kind.clarify",
                bodyKey: "notifications.body.clarify",
                kind: .clarify,
                sessionID: event.sessionID
            )
        default:
            return nil
        }
    }
}

/// 应用内通知列表：按 key 去重，clear 支持单 key 与 scope=all。
public struct HermesNotificationFeed: Sendable, Equatable {
    public private(set) var items: [HermesInAppNotification] = []

    public init(items: [HermesInAppNotification] = []) {
        self.items = items
    }

    /// 返回是否为新插入（false 表示同 key 更新）。
    @discardableResult
    public mutating func upsert(_ item: HermesInAppNotification) -> Bool {
        if let index = items.firstIndex(where: { $0.key == item.key }) {
            var updated = item
            updated.isRead = items[index].isRead
            items[index] = updated
            return false
        }
        items.insert(item, at: 0)
        return true
    }

    public mutating func clear(key: String, scope: String? = nil) {
        if key == "*" || scope?.lowercased() == "all" {
            items.removeAll()
            return
        }
        items.removeAll { $0.key == key }
    }

    public mutating func markRead(id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].isRead = true
    }

    public mutating func markAllRead() {
        for index in items.indices { items[index].isRead = true }
    }

    public mutating func clearAll() {
        items.removeAll()
    }

    public var unreadCount: Int {
        items.filter { !$0.isRead }.count
    }
}
