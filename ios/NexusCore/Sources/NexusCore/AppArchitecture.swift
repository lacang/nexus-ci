import Foundation

// MARK: - Connection status (single aggregator for Nexus / Hermes / DSH)

/// Raw connectivity signal contributed by one service.
public enum ConnectionSignal: Equatable, Sendable {
    case online
    case degraded
    case reconnecting
    case unauthorized
    case offline
    case unconfigured

    public var rank: Int {
        switch self {
        case .unconfigured: return 0
        case .online: return 1
        case .degraded: return 2
        case .reconnecting: return 3
        case .unauthorized: return 4
        case .offline: return 5
        }
    }
}

/// Aggregated status. Priority: offline > unauthorized(401) > reconnecting > degraded > online.
public enum ConnectionStatus: Equatable, Sendable {
    case offline
    case unauthorized
    case reconnecting
    case degraded
    case online
    case unconfigured

    public var label: String {
        switch self {
        case .offline: return CoreL10n.string("离线")
        case .unauthorized: return CoreL10n.string("需要重新登录")
        case .reconnecting: return CoreL10n.string("重连中")
        case .degraded: return CoreL10n.string("部分功能降级")
        case .online: return CoreL10n.string("在线")
        case .unconfigured: return CoreL10n.string("未配置")
        }
    }

    public static func from(_ signal: ConnectionSignal) -> ConnectionStatus {
        switch signal {
        case .online: return .online
        case .degraded: return .degraded
        case .reconnecting: return .reconnecting
        case .unauthorized: return .unauthorized
        case .offline: return .offline
        case .unconfigured: return .unconfigured
        }
    }
}

public enum ConnectionStatusAggregator {
    public static func aggregate(_ signals: [ConnectionSignal]) -> ConnectionStatus {
        let useful = signals.filter { $0 != .unconfigured }
        guard let worst = useful.max(by: { $0.rank < $1.rank }) else { return .unconfigured }
        return ConnectionStatus.from(worst)
    }

    public static func aggregate(nexus: ConnectionSignal, hermes: ConnectionSignal, dsh: ConnectionSignal) -> ConnectionStatus {
        aggregate([nexus, hermes, dsh])
    }
}

/// Per-service signals + labels shared by Settings, Devices and the DSH hub.
public struct ConnectionOverview: Equatable, Sendable {
    public let nexus: ConnectionSignal
    public let hermes: ConnectionSignal
    public let dsh: ConnectionSignal

    public init(nexus: ConnectionSignal, hermes: ConnectionSignal, dsh: ConnectionSignal) {
        self.nexus = nexus
        self.hermes = hermes
        self.dsh = dsh
    }

    public var overall: ConnectionStatus {
        ConnectionStatusAggregator.aggregate(nexus: nexus, hermes: hermes, dsh: dsh)
    }

    public var nexusLabel: String { ConnectionStatus.from(nexus).label }
    public var hermesLabel: String { ConnectionStatus.from(hermes).label }
    public var dshLabel: String { ConnectionStatus.from(dsh).label }
}

// MARK: - Error presentation (human message + action, raw detail folded into diagnostics)

public enum ErrorKind: String, Equatable, Sendable {
    case offline
    case unauthorized
    case forbidden
    case server
    case notFound
    case conflict
    case rateLimited
    case unpaired
    case invalidInput
    case unknown
}

public enum ErrorContext: Equatable, Sendable {
    case general
    case login
    case dshPairing
}

public struct ErrorPresentation: Equatable, Sendable {
    public let kind: ErrorKind
    public let title: String
    public let message: String
    public let actionTitle: String?
    public let diagnostic: String?

    public init(kind: ErrorKind, title: String, message: String, actionTitle: String?, diagnostic: String? = nil) {
        self.kind = kind
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.diagnostic = diagnostic
    }
}

/// Maps raw errors (network / HTTP status / server detail) to human copy.
/// Raw status codes and server `detail` never appear in `message`; they only live in `diagnostic`.
public enum ErrorPresenter {
    public static func offline() -> ErrorPresentation {
        ErrorPresentation(
            kind: .offline,
            title: CoreL10n.string("当前网络不可用"),
            message: CoreL10n.string("无法连接到服务器，请检查网络后重试；你的登录状态已保留。"),
            actionTitle: CoreL10n.string("重试")
        )
    }

    public static func unauthorized() -> ErrorPresentation {
        ErrorPresentation(
            kind: .unauthorized,
            title: CoreL10n.string("登录已失效"),
            message: CoreL10n.string("请重新登录后继续。"),
            actionTitle: CoreL10n.string("重新登录")
        )
    }

    public static func unpaired() -> ErrorPresentation {
        ErrorPresentation(
            kind: .unpaired,
            title: CoreL10n.string("需要重新配对"),
            message: CoreL10n.string("DSH 配对已失效或尚未完成，请在电脑端 DSH「移动访问」重新生成配对二维码。"),
            actionTitle: CoreL10n.string("重新配对")
        )
    }

    public static func present(statusCode: Int, detail: String? = nil, context: ErrorContext = .general) -> ErrorPresentation {
        let trimmedDetail = detail?.trimmingCharacters(in: .whitespacesAndNewlines)
        let diagnostic = trimmedDetail.map { "HTTP \(statusCode): \($0)" }
        switch statusCode {
        case 401:
            if context == .dshPairing { return unpaired() }
            var p = unauthorized()
            if context == .login {
                p = ErrorPresentation(kind: .unauthorized, title: CoreL10n.string("口令不正确"),
                                      message: CoreL10n.string("请检查访问口令后重试。"), actionTitle: CoreL10n.string("重试"),
                                      diagnostic: diagnostic)
            }
            return ErrorPresentation(kind: p.kind, title: p.title, message: p.message, actionTitle: p.actionTitle, diagnostic: diagnostic)
        case 403:
            return ErrorPresentation(
                kind: .forbidden,
                title: CoreL10n.string("没有权限"),
                message: CoreL10n.string("当前账号没有执行此操作的权限；如为敏感操作，请先完成口令解锁后重试。"),
                actionTitle: CoreL10n.string("重试"),
                diagnostic: diagnostic
            )
        case 404:
            return ErrorPresentation(
                kind: .notFound,
                title: CoreL10n.string("内容不存在"),
                message: CoreL10n.string("请求的内容不存在或已被删除。"),
                actionTitle: CoreL10n.string("重试"),
                diagnostic: diagnostic
            )
        case 409:
            return ErrorPresentation(
                kind: .conflict,
                title: CoreL10n.string("操作冲突"),
                message: CoreL10n.string("当前状态已变化，请刷新后重试。"),
                actionTitle: CoreL10n.string("重试"),
                diagnostic: diagnostic
            )
        case 429:
            return ErrorPresentation(
                kind: .rateLimited,
                title: CoreL10n.string("操作过于频繁"),
                message: CoreL10n.string("请稍候片刻再试。"),
                actionTitle: CoreL10n.string("重试"),
                diagnostic: diagnostic
            )
        case 500...599:
            return ErrorPresentation(
                kind: .server,
                title: CoreL10n.string("服务暂时不可用"),
                message: CoreL10n.string("服务器暂时没有响应，请稍后重试；你的登录状态已保留。"),
                actionTitle: CoreL10n.string("重试"),
                diagnostic: diagnostic
            )
        case 400...499:
            return ErrorPresentation(
                kind: .invalidInput,
                title: CoreL10n.string("请求未完成"),
                message: CoreL10n.string("提交的内容有误，请检查后重试。"),
                actionTitle: CoreL10n.string("重试"),
                diagnostic: diagnostic
            )
        default:
            return ErrorPresentation(
                kind: .unknown,
                title: CoreL10n.string("操作未完成"),
                message: CoreL10n.string("请稍后重试。"),
                actionTitle: CoreL10n.string("重试"),
                diagnostic: diagnostic
            )
        }
    }

    public static func present(apiError: APIError, context: ErrorContext = .general) -> ErrorPresentation {
        switch apiError {
        case .http(let code, let message):
            return present(statusCode: code, detail: message, context: context)
        case .noCredential:
            return unauthorized()
        case .invalidResponse:
            return ErrorPresentation(
                kind: .server,
                title: CoreL10n.string("服务暂时不可用"),
                message: CoreL10n.string("服务器返回了无法识别的内容，请稍后重试。"),
                actionTitle: CoreL10n.string("重试"),
                diagnostic: "invalid response"
            )
        case .decoding(let detail):
            return ErrorPresentation(
                kind: .server,
                title: CoreL10n.string("服务暂时不可用"),
                message: CoreL10n.string("数据解析失败，请稍后重试。"),
                actionTitle: CoreL10n.string("重试"),
                diagnostic: detail
            )
        }
    }

    public static func present(_ error: Error, context: ErrorContext = .general) -> ErrorPresentation {
        if let api = error as? APIError { return present(apiError: api, context: context) }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorNotConnectedToInternet, NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost,
                 NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost, NSURLErrorDNSLookupFailed,
                 NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff:
                return offline()
            default:
                break
            }
        }
        if let localized = error as? LocalizedError, let description = localized.errorDescription, !description.isEmpty {
            return ErrorPresentation(
                kind: .unknown,
                title: CoreL10n.string("操作未完成"),
                message: description,
                actionTitle: CoreL10n.string("重试"),
                diagnostic: String(describing: error)
            )
        }
        return ErrorPresentation(
            kind: .unknown,
            title: CoreL10n.string("操作未完成"),
            message: CoreL10n.string("请稍后重试。"),
            actionTitle: CoreL10n.string("重试"),
            diagnostic: error.localizedDescription
        )
    }

    public static func humanMessage(_ error: Error, context: ErrorContext = .general) -> String {
        let p = present(error, context: context)
        return p.title + "：" + p.message
    }
}

// MARK: - Notification unread aggregation (dedupe by key/id)

public struct BadgeNotification: Equatable, Sendable {
    public let id: String
    public let key: String
    public let source: String
    public var isRead: Bool

    public init(id: String, key: String, source: String, isRead: Bool = false) {
        self.id = id
        self.key = key
        self.source = source
        self.isRead = isRead
    }
}

/// Deduplicates notifications by key (falling back to id) and computes unread counts.
public struct NotificationBadgeAggregator: Equatable, Sendable {
    public private(set) var items: [BadgeNotification] = []

    public init(items: [BadgeNotification] = []) {
        for item in items { _ = upsert(item) }
    }

    private static func dedupeKey(_ item: BadgeNotification) -> String {
        item.key.isEmpty ? item.id : item.key
    }

    /// Returns true if a new item was inserted, false when an existing key was updated.
    @discardableResult
    public mutating func upsert(_ item: BadgeNotification) -> Bool {
        let key = Self.dedupeKey(item)
        if let index = items.firstIndex(where: { Self.dedupeKey($0) == key }) {
            var updated = item
            updated.isRead = items[index].isRead || item.isRead
            items[index] = updated
            return false
        }
        items.insert(item, at: 0)
        return true
    }

    public mutating func markRead(key: String) {
        for index in items.indices where Self.dedupeKey(items[index]) == key {
            items[index].isRead = true
        }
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

    public func unreadCount(source: String) -> Int {
        items.filter { $0.source == source && !$0.isRead }.count
    }

    public var uniqueIDs: [String] {
        var seen = Set<String>()
        return items.compactMap { seen.insert($0.id).inserted ? $0.id : nil }
    }
}

// MARK: - Timed cache (TTL + stale-while-revalidate)

public struct TimedCache<Value> {
    public struct Lookup {
        public let value: Value
        public let isFresh: Bool
    }

    private struct Entry {
        let value: Value
        let storedAt: Date
    }

    public let ttl: TimeInterval
    private var storage: [String: Entry] = [:]

    public init(ttl: TimeInterval = 45) {
        self.ttl = max(0, ttl)
    }

    public mutating func store(_ value: Value, for key: String, now: Date = Date()) {
        storage[key] = Entry(value: value, storedAt: now)
    }

    /// Returns value even when stale, plus whether it is still within TTL.
    public func lookup(_ key: String, now: Date = Date()) -> Lookup? {
        guard let entry = storage[key] else { return nil }
        let age = now.timeIntervalSince(entry.storedAt)
        return Lookup(value: entry.value, isFresh: age >= 0 && age <= ttl)
    }

    public mutating func invalidate(_ key: String) {
        storage[key] = nil
    }

    public mutating func removeAll() {
        storage.removeAll()
    }

    public var count: Int { storage.count }
}

// MARK: - Hermes Gateway URL derivation

public enum HermesGatewayURL {
    /// Derives the Hermes Gateway default from the configured Nexus service URL.
    /// Nexus is served under `/nexus`, the Hermes Gateway under the sibling `/hermes`
    /// mount on the same origin. Never returns the Nexus URL itself.
    public static func derive(fromNexus serverURL: String) -> String? {
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = components.host, !host.isEmpty else { return nil }
        var path = components.path
        while path.hasSuffix("/") && path.count > 1 { path.removeLast() }
        let lowered = path.lowercased()
        if lowered.hasSuffix("/nexus") {
            path = String(path.dropLast("/nexus".count))
        } else if lowered.hasSuffix("/hermes") {
            path = String(path.dropLast("/hermes".count))
        }
        let gatewayPath = path + "/hermes"
        components.path = gatewayPath
        components.query = nil
        components.fragment = nil
        return components.url?.absoluteString
    }
}
