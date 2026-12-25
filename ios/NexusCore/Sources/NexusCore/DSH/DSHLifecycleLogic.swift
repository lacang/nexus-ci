import Foundation

// Pure lifecycle policies for the DSH WebView shell. Kept free of UIKit/WebKit so
// the same logic can be exercised by NexusSelfTest on macOS.

/// Viewport for the embedded DSH desktop frontend.
public enum DSHViewportMode: String, Equatable, Sendable, CaseIterable {
    /// Keep the stock desktop layout width (1280px) and let the phone scale/zoom it.
    case desktop
    /// Fit the page to the phone width without forcing a 1280px layout viewport.
    case fit

    public var other: DSHViewportMode {
        self == .desktop ? .fit : .desktop
    }
}

/// Page-load deadline: a black-holed connection must surface an actionable error.
public enum DSHLoadTimeoutPolicy {
    public static let timeout: TimeInterval = 12

    public static func timedOut(startedAt: Date?, finishedAt: Date?, now: Date) -> Bool {
        guard let startedAt else { return false }
        if let finishedAt, finishedAt >= startedAt { return false }
        return now.timeIntervalSince(startedAt) >= timeout
    }
}

/// Auto-recovery budget after the WebKit content process is terminated.
public struct DSHContentProcessRecovery: Equatable, Sendable {
    public static let maxAutoRetries = 1
    public static let retryDelay: TimeInterval = 0.8

    public private(set) var autoRetriesSinceSuccess = 0

    public init() {}

    public mutating func recordSuccess() {
        autoRetriesSinceSuccess = 0
    }

    /// Returns true when the caller should schedule one automatic reload.
    public mutating func recordTermination() -> Bool {
        guard autoRetriesSinceSuccess < Self.maxAutoRetries else { return false }
        autoRetriesSinceSuccess += 1
        return true
    }
}

/// Login / auth-gate route detection for the embedded gateway.
public enum DSHLoginRoute {
    private static let loginSegments: Set<String> = [
        "login", "signin", "sign-in", "sign_in", "auth", "authorize", "reauth",
    ]

    public static func isPairRoute(path: String) -> Bool {
        path.lowercased().hasPrefix("/mobile-access/pair")
    }

    public static func isMobileAccessRoute(path: String) -> Bool {
        path.lowercased().hasPrefix("/mobile-access/")
    }

    /// True for explicit login/authorization pages (not the pairing form).
    public static func isLogin(path: String) -> Bool {
        let lowered = path.lowercased()
        if lowered.hasPrefix("/mobile-access/") {
            let rest = lowered.dropFirst("/mobile-access/".count)
            let first = rest.split(separator: "/").first.map(String.init) ?? ""
            return loginSegments.contains(first) || first == "renew" || first == "login"
        }
        let first = lowered.split(separator: "/").first.map(String.init) ?? ""
        return loginSegments.contains(first)
    }
}

/// Minimal cookie projection used by the pure session-cookie policy.
public struct DSHSessionCookie: Equatable, Sendable {
    public let name: String
    public let domain: String
    public let expired: Bool

    public init(name: String, domain: String, expired: Bool = false) {
        self.name = name
        self.domain = domain
        self.expired = expired
    }
}

public enum DSHSessionCookiePolicy {
    private static func normalizedHost(_ raw: String) -> String {
        raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    }

    private static func normalizedDomain(_ raw: String) -> String {
        raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    public static func hasSessionCookie(host: String, cookies: [DSHSessionCookie]) -> Bool {
        let target = normalizedHost(host)
        guard !target.isEmpty else { return false }
        return cookies.contains { cookie in
            guard !cookie.expired else { return false }
            let domain = normalizedDomain(cookie.domain)
            guard !domain.isEmpty else { return false }
            return target == domain || target.hasSuffix("." + domain)
        }
    }
}

/// Result of the post-`didFinish` DOM/auth inspection.
public enum DSHDidFinishDecision: Equatable, Sendable {
    /// Still on the pairing form: neither paired nor an error.
    case pairingPage
    /// Pairing/login expired: never mark paired; offer re-pairing.
    case needsRepair
    /// The document loaded but rendered no usable content.
    case blank
    /// Authenticated frontend with usable DOM.
    case ready
}

public struct DSHDidFinishInput: Equatable, Sendable {
    public var path: String
    public var readyState: String
    public var hasRootNode: Bool
    public var keyNodeCount: Int
    public var bodyTextLength: Int
    public var hasSessionCookie: Bool
    public var sawUnauthorized: Bool

    public init(path: String, readyState: String, hasRootNode: Bool, keyNodeCount: Int,
                bodyTextLength: Int, hasSessionCookie: Bool, sawUnauthorized: Bool = false) {
        self.path = path
        self.readyState = readyState
        self.hasRootNode = hasRootNode
        self.keyNodeCount = keyNodeCount
        self.bodyTextLength = bodyTextLength
        self.hasSessionCookie = hasSessionCookie
        self.sawUnauthorized = sawUnauthorized
    }
}

public enum DSHDidFinishPolicy {
    public static func decide(_ input: DSHDidFinishInput) -> DSHDidFinishDecision {
        let path = input.path.lowercased()
        if DSHLoginRoute.isPairRoute(path: path) { return .pairingPage }
        if DSHLoginRoute.isLogin(path: path) || input.sawUnauthorized { return .needsRepair }
        // A document that never finished parsing or has neither a root container nor
        // any key DOM node is a blank page even though WebKit reported didFinish.
        if input.readyState.lowercased() == "loading" { return .blank }
        let hasContent = input.hasRootNode || input.keyNodeCount > 0 || input.bodyTextLength >= 20
        if !hasContent { return .blank }
        if !input.hasSessionCookie { return .needsRepair }
        return .ready
    }
}

/// Session-pool eviction policy: one warm 1280px WebView at most; memory pressure
/// drops every session except the active one (or all when none is active).
public enum DSHMemoryPressurePolicy {
    public static let maxWarmSessions = 1

    public static func victims(order: [UUID], active: UUID?) -> [UUID] {
        if let active, order.contains(active) {
            return order.filter { $0 != active }
        }
        return order
    }
}
