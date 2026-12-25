import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// MARK: - DSH Origin
//
// The origin parser follows the same strict rules as the upstream dsh-mobile
// iOS shell (`apps/ios/DSHMobilePreview/GatewayOrigin.swift`, Apache-2.0,
// see THIRD_PARTY_NOTICES.md): HTTPS only, no credentials, no path/query/
// fragment other than a bare "/", ASCII host names or IP literals.

public struct DSHOrigin: Equatable, Hashable, Sendable {
    public let host: String      // lowercased; IPv6 includes brackets
    public let port: Int         // 1...65535
    public let scheme: String    // "https" for pairing origins, "http"/"https" for direct web entries
    public let pathPrefix: String // "" for root origins, e.g. "/dsh" for proxied web entries

    /// Strict pairing-origin parser: HTTPS only, no credentials, no path/query/fragment.
    public init?(input: String) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let raw: String
        if let schemeRange = trimmed.range(of: "://") {
            guard trimmed[..<schemeRange.lowerBound].lowercased() == "https" else { return nil }
            raw = trimmed
        } else {
            raw = "https://\(trimmed)"
        }
        guard raw.prefix(8).lowercased() == "https://" else { return nil }
        let remainder = raw.dropFirst(8)
        guard !remainder.isEmpty else { return nil }
        let end = remainder.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? remainder.endIndex
        let authority = String(remainder[..<end])
        let suffix = remainder[end...]
        // Accept only an empty path or a single trailing slash. A bare "/" plus query/fragment is refused.
        guard suffix.isEmpty || suffix == "/" else { return nil }
        guard let parsed = Self.parseAuthority(authority, defaultPort: 443) else { return nil }
        self.host = parsed.host
        self.port = parsed.port
        self.scheme = "https"
        self.pathPrefix = ""
    }

    /// Direct web-entry parser used for the runtime DSH web URL (http://host/dsh/ or an
    /// HTTPS tunnel origin). Still refuses credentials, query, fragment and control chars.
    public init?(webURLInput rawInput: String) {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let rawHost = components.host, !rawHost.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil else { return nil }
        let authorityHost = rawHost.contains(":") && !rawHost.hasPrefix("[") ? "[\(rawHost)]" : rawHost
        let authority = components.port.map { "\(authorityHost):\($0)" } ?? authorityHost
        guard let parsed = Self.parseAuthority(authority, defaultPort: scheme == "https" ? 443 : 80) else { return nil }
        var path = components.path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        if path == "/" { path = "" }
        if !path.isEmpty && !path.hasPrefix("/") { path = "/" + path }
        self.host = parsed.host
        self.port = parsed.port
        self.scheme = scheme
        self.pathPrefix = path
    }

    /// Serialized authority without scheme, e.g. `dsh.example.com` or `[::1]:3443`.
    public var authority: String {
        port == defaultPort ? host : "\(host):\(port)"
    }

    private var defaultPort: Int { scheme == "https" ? 443 : 80 }

    public var serialized: String { "\(scheme)://\(authority)\(pathPrefix)" }

    public var rootURL: URL? {
        URL(string: "\(scheme)://\(authority)\(pathPrefix)/")
    }

    public var displayHost: String {
        if host.hasPrefix("[") || host.contains(":") { return host }
        if host.split(separator: ".").allSatisfy({ $0.allSatisfy(\.isNumber) }) { return host }
        let first = host.split(separator: ".").first.map(String.init) ?? host
        return first.isEmpty ? host : first
    }

    /// True when the URL is the same origin (and same entry path prefix when configured).
    public func admits(_ url: URL) -> Bool {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              comps.scheme?.lowercased() == scheme,
              comps.user == nil, comps.password == nil,
              let rawHost = comps.host, !rawHost.isEmpty else { return false }
        let candidatePort = comps.port ?? defaultPort
        guard let normalizedHost = Self.normalizeHost(rawHost, allowIPv6: true) else { return false }
        guard normalizedHost == host && candidatePort == port else { return false }
        if pathPrefix.isEmpty { return true }
        let path = comps.path
        return path == pathPrefix || path.hasPrefix(pathPrefix + "/")
    }

    /// Used with WKFrameInfo.securityOrigin / WKUIDelegate capture permissions.
    /// WebKit may report the default port as 0.
    public func admits(scheme candidateScheme: String, host rawHost: String, port: Int) -> Bool {
        guard candidateScheme.lowercased() == scheme, (0...65535).contains(port),
              !rawHost.isEmpty, !rawHost.contains(where: { "/?#@\\".contains($0) }) else { return false }
        guard let normalizedHost = Self.normalizeHost(rawHost, allowIPv6: true) else { return false }
        return normalizedHost == host && (port == 0 ? defaultPort : port) == self.port
    }

    // MARK: Authority parsing

    private struct Authority {
        let host: String
        let port: Int
    }

    private static func parseAuthority(_ rawAuthority: String, defaultPort: Int) -> Authority? {
        guard !rawAuthority.isEmpty, rawAuthority.utf8.count <= 300,
              !rawAuthority.contains(where: { $0 == "@" || $0 == "\\" || $0.isWhitespace || $0.isNewline }),
              !rawAuthority.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) else { return nil }

        if rawAuthority.hasPrefix("[") {
            guard let bracket = rawAuthority.firstIndex(of: "]") else { return nil }
            let inner = rawAuthority[rawAuthority.index(after: rawAuthority.startIndex)..<bracket]
            guard let ipv6 = canonicalIPv6(String(inner)) else { return nil }
            let rest = rawAuthority[rawAuthority.index(after: bracket)...]
            let port = tryParsePort(String(rest), defaultPort: defaultPort)
            guard let port else { return nil }
            return Authority(host: "[\(ipv6)]", port: port)
        }

        if let firstColon = rawAuthority.firstIndex(of: ":") {
            let rest = rawAuthority[firstColon...]
            if rest.dropFirst().contains(":") { return nil }
            let rawHost = String(rawAuthority[..<firstColon])
            guard let host = canonicalDNSOrIPv4(rawHost) else { return nil }
            guard let port = tryParsePort(String(rest), defaultPort: defaultPort) else { return nil }
            return Authority(host: host, port: port)
        }

        guard let host = canonicalDNSOrIPv4(rawAuthority) else { return nil }
        return Authority(host: host, port: defaultPort)
    }

    /// Empty remainder means the default port. A lone ":" or non-numeric port is refused.
    private static func tryParsePort(_ raw: String, defaultPort: Int) -> Int? {
        if raw.isEmpty { return defaultPort }
        guard raw.first == ":" else { return nil }
        let digits = raw.dropFirst()
        guard !digits.isEmpty, digits.utf8.allSatisfy({ (48...57).contains($0) }),
              let value = Int(digits), (1...65535).contains(value) else { return nil }
        return value
    }

    private static func normalizeHost(_ raw: String, allowIPv6: Bool) -> String? {
        var host = raw.lowercased()
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
            guard allowIPv6, let canonical = canonicalIPv6(host) else { return nil }
            return "[\(canonical)]"
        }
        if host.contains(":") {
            guard allowIPv6, let canonical = canonicalIPv6(host) else { return nil }
            return "[\(canonical)]"
        }
        return canonicalDNSOrIPv4(host)
    }

    private static func canonicalDNSOrIPv4(_ input: String) -> String? {
        guard !input.isEmpty, input.utf8.count <= 253,
              input.utf8.allSatisfy({ isAlphanumeric($0) || $0 == 45 || $0 == 46 }) else { return nil }
        let host = input.lowercased()
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard let last = labels.last, labels.allSatisfy({ label in
            guard let first = label.utf8.first, let lastByte = label.utf8.last else { return false }
            return label.utf8.count <= 63 && isAlphanumeric(first) && isAlphanumeric(lastByte)
        }) else { return nil }

        // Only admit dotted-decimal four-octet IPv4 literals, not ambiguous short/hex forms.
        if last.utf8.allSatisfy(isDigit) || (last.hasPrefix("0x") && last.dropFirst(2).utf8.allSatisfy(isHex)) {
            guard labels.count == 4, labels.allSatisfy({ label in
                guard label.utf8.allSatisfy(isDigit), let octet = UInt8(label), String(octet) == String(label) else { return false }
                return true
            }) else { return nil }
        }
        // Admit valid ASCII A-labels as-is; never apply Unicode or trailing-dot aliases.
        if labels.contains(where: { $0.hasPrefix("xn--") }) {
            guard let components = URLComponents(string: "https://\(host)/"), let decoded = components.host,
                  URL(string: "https://\(decoded)/")?.absoluteString == "https://\(host)/" else { return nil }
        }
        return host
    }

    private static func canonicalIPv6(_ input: String) -> String? {
        guard !input.isEmpty, input.utf8.allSatisfy({ isHex($0) || $0 == 58 || $0 == 46 }) else { return nil }
        var address = in6_addr()
        guard inet_pton(AF_INET6, input, &address) == 1 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(AF_INET6, &address, &buffer, socklen_t(buffer.count)) != nil else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func isDigit(_ byte: UInt8) -> Bool { (48...57).contains(byte) }
    private static func isHex(_ byte: UInt8) -> Bool { isDigit(byte) || (65...70).contains(byte) || (97...102).contains(byte) }
    private static func isAlphanumeric(_ byte: UInt8) -> Bool {
        isDigit(byte) || (65...90).contains(byte) || (97...122).contains(byte)
    }
}

// MARK: - Pairing link / manual code

public enum DSHPairingError: Error, Equatable, LocalizedError {
    case empty
    case invalidScheme
    case invalidOrigin
    case invalidLink
    case missingCode
    case invalidCode

    public var errorDescription: String? {
        switch self {
        case .empty:
            return "请输入 DSH 地址或配对链接。"
        case .invalidScheme:
            return "只支持 HTTPS 地址；请使用电脑端 DSH 提供的 HTTPS 配对链接。"
        case .invalidOrigin:
            return "地址格式不正确：请填写 https://主机:端口（不要带路径、参数或账号密码）。"
        case .invalidLink:
            return "这不是有效的 DSH 配对链接或网页版启动链接；配对链接在电脑端 DSH「移动访问」生成，网页版启动链接需包含 ?token=。"
        case .missingCode:
            return "配对链接里没有配对码；请在电脑端 DSH「移动访问」重新生成二维码或链接。"
        case .invalidCode:
            return "配对码格式不正确；请重新扫描或粘贴电脑端 DSH 生成的新配对二维码/链接。"
        }
    }
}

public struct DSHPairing: Equatable, Sendable {
    public let origin: DSHOrigin
    /// Full HTTPS pair-page URL (with the one-time token in the fragment), a direct
    /// DSH web launch URL (with `?token=`), or nil for origin-only.
    public let pairURL: URL?
    public let instanceID: String?
    public let requiresRemoteCA: Bool
    /// True for a direct DSH web launch link/path entry (not the mobile pairing page).
    public let directWebEntry: Bool

    public var hasCode: Bool { pairURL != nil }

    public init(origin: DSHOrigin, pairURL: URL?, instanceID: String? = nil, requiresRemoteCA: Bool = false, directWebEntry: Bool = false) {
        self.origin = origin
        self.pairURL = pairURL
        self.instanceID = instanceID
        self.requiresRemoteCA = requiresRemoteCA
        self.directWebEntry = directWebEntry
    }

    private static let pairingCodePattern = try! NSRegularExpression(pattern: "^[A-Za-z0-9_-]{43}$")

    public static func isPairingCode(_ value: String) -> Bool {
        let range = NSRange(value.startIndex..., in: value)
        return pairingCodePattern.firstMatch(in: value, range: range) != nil
    }

    /// Parse the desktop-generated mobile pairing link.
    /// Supported shapes:
    ///   https://origin/mobile-access/pair#instance=<id>&token=<43 chars>
    ///   https://origin/mobile-access/pair#key=dsh1.<instance>.<token>
    ///   https://origin/mobile-access/pair#key=dsh2.<instance>.<token>   (private-CA remote key)
    public static func parsePairLink(_ raw: String) throws -> DSHPairing {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DSHPairingError.empty }
        guard let components = URLComponents(string: trimmed) else { throw DSHPairingError.invalidLink }
        guard components.scheme?.lowercased() == "https" else { throw DSHPairingError.invalidScheme }
        guard let host = components.host, !host.isEmpty else { throw DSHPairingError.invalidLink }
        let authorityHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        let authority = components.port.map { "\(authorityHost):\($0)" } ?? authorityHost
        guard let origin = DSHOrigin(input: "https://\(authority)") else { throw DSHPairingError.invalidOrigin }
        let path = components.percentEncodedPath
        guard path == "/mobile-access/pair" || path == "/mobile-access/pair/" else { throw DSHPairingError.invalidLink }

        let fragment = components.percentEncodedFragment ?? ""
        var items: [String: String] = [:]
        for piece in fragment.split(separator: "&", omittingEmptySubsequences: true) {
            let parts = piece.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let key = String(parts.first ?? "").removingPercentEncoding ?? String(parts.first ?? "")
            let value = parts.count > 1 ? (String(parts[1]).removingPercentEncoding ?? String(parts[1])) : ""
            if items[key] == nil { items[key] = value }
        }

        let token = items["token"] ?? ""
        let key = items["key"] ?? ""
        if isPairingCode(token) {
            let pairURL = origin.rootURL.flatMap { URL(string: "\($0.absoluteString)mobile-access/pair#token=\(token)") }
            return DSHPairing(origin: origin, pairURL: pairURL, instanceID: items["instance"], requiresRemoteCA: false)
        }
        if key.hasPrefix("dsh1.") || key.hasPrefix("dsh2.") {
            let requiresRemoteCA = key.hasPrefix("dsh2.")
            let rest = String(key.dropFirst(5)) // drop "dsh1." / "dsh2."
            guard let dot = rest.lastIndex(of: ".") else { throw DSHPairingError.invalidCode }
            let instance = String(rest[..<dot])
            let keyToken = String(rest[rest.index(after: dot)...])
            guard isPairingCode(keyToken), !instance.isEmpty else { throw DSHPairingError.invalidCode }
            let pairURL = origin.rootURL.flatMap { URL(string: "\($0.absoluteString)mobile-access/pair#token=\(keyToken)") }
            return DSHPairing(origin: origin, pairURL: pairURL, instanceID: instance, requiresRemoteCA: requiresRemoteCA)
        }
        throw token.isEmpty && key.isEmpty ? DSHPairingError.missingCode : DSHPairingError.invalidCode
    }

    /// Parse a direct DSH web launch link, e.g. `http://host/dsh/?token=<launch-token>`
    /// or `https://host/?token=<launch-token>`. The token is exchanged for the
    /// persistent `dsh-auth-*` cookie by the web session's first load.
    public static func parseWebLink(_ raw: String) throws -> DSHPairing {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DSHPairingError.empty }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil else {
            throw DSHPairingError.invalidLink
        }
        let isPairPath = components.path == "/mobile-access/pair" || components.path == "/mobile-access/pair/"
        guard !isPairPath else { throw DSHPairingError.invalidLink }
        let token = components.queryItems?.first(where: { $0.name == "token" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !token.isEmpty else { throw DSHPairingError.invalidLink }
        let authorityHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        let authority = components.port.map { "\(authorityHost):\($0)" } ?? authorityHost
        var path = components.path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        if path == "/" { path = "" }
        guard let origin = DSHOrigin(webURLInput: "\(scheme)://\(authority)\(path)") else {
            throw DSHPairingError.invalidOrigin
        }
        var clean = components
        clean.fragment = nil
        guard let url = clean.url else { throw DSHPairingError.invalidLink }
        return DSHPairing(origin: origin, pairURL: url, instanceID: nil, requiresRemoteCA: false, directWebEntry: true)
    }

    /// Build a pairing from a manually entered origin and optional pairing code.
    public static func parseManual(originInput: String, code rawCode: String?) throws -> DSHPairing {
        let trimmed = originInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DSHPairingError.empty }
        if let schemeRange = trimmed.range(of: "://"), trimmed[..<schemeRange.lowerBound].lowercased() != "https" {
            throw DSHPairingError.invalidScheme
        }
        guard let origin = DSHOrigin(input: trimmed) else { throw DSHPairingError.invalidOrigin }

        let code = (rawCode ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if code.isEmpty {
            return DSHPairing(origin: origin, pairURL: nil, instanceID: nil, requiresRemoteCA: false)
        }
        if isPairingCode(code) {
            let pairURL = origin.rootURL.flatMap { URL(string: "\($0.absoluteString)mobile-access/pair#token=\(code)") }
            return DSHPairing(origin: origin, pairURL: pairURL, instanceID: nil, requiresRemoteCA: false)
        }
        if code.hasPrefix("dsh1.") || code.hasPrefix("dsh2.") {
            let requiresRemoteCA = code.hasPrefix("dsh2.")
            let rest = String(code.dropFirst(5))
            guard let dot = rest.lastIndex(of: ".") else { throw DSHPairingError.invalidCode }
            let instance = String(rest[..<dot])
            let token = String(rest[rest.index(after: dot)...])
            guard isPairingCode(token), !instance.isEmpty else { throw DSHPairingError.invalidCode }
            let pairURL = origin.rootURL.flatMap { URL(string: "\($0.absoluteString)mobile-access/pair#token=\(token)") }
            return DSHPairing(origin: origin, pairURL: pairURL, instanceID: instance, requiresRemoteCA: requiresRemoteCA)
        }
        throw DSHPairingError.invalidCode
    }
}

// MARK: - nexus:// deep links

public enum DSHDeepLink: Equatable, Sendable {
    case pair(DSHPairing, name: String?)
    case open(id: String?)
    case console

    /// Supported:
    ///   nexus://dsh/pair?url=<percent-encoded https pair URL>&name=<optional>
    ///   nexus://dsh/pair?origin=https%3A%2F%2Fhost%3Aport&token=<43 chars>&name=<optional>
    ///   nexus://dsh/open?id=<uuid|name|origin>
    ///   nexus://dsh
    public static func parse(_ url: URL) -> DSHDeepLink? {
        guard url.scheme?.lowercased() == "nexus" else { return nil }
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let host = (comps?.host ?? "").lowercased()
        guard ["dsh", "dsh-pair", "pair"].contains(host) else { return nil }
        let path = (comps?.path ?? "").lowercased()
        var query: [String: String] = [:]
        for item in comps?.queryItems ?? [] {
            if query[item.name] == nil, let value = item.value, !value.isEmpty { query[item.name] = value }
        }
        let name = query["name"]?.trimmingCharacters(in: .whitespacesAndNewlines)

        let isPairHost = host == "dsh-pair" || host == "pair"
        let isPairPath = path.contains("pair")
        if isPairHost || isPairPath {
            let rawLink = query["url"] ?? query["pair"] ?? query["pairUrl"] ?? query["link"] ?? query["pairLink"]
            if let rawLink, let parsed = try? DSHPairing.parsePairLink(rawLink) {
                return .pair(parsed, name: (name?.isEmpty ?? true) ? nil : name)
            }
            if let originInput = query["origin"] ?? query["host"] ?? query["address"] {
                let code = query["token"] ?? query["code"] ?? query["key"] ?? query["pairingCode"]
                if let parsed = try? DSHPairing.parseManual(originInput: originInput, code: code) {
                    return .pair(parsed, name: (name?.isEmpty ?? true) ? nil : name)
                }
            }
            if host == "dsh" && path.isEmpty {
                return .console
            }
            return nil
        }
        if path.contains("open") {
            let id = query["id"] ?? query["instance"] ?? query["name"] ?? query["origin"]
            return .open(id: id)
        }
        return .console
    }
}

// MARK: - Sanitizers shared with the web session

public enum DSHSanitize {
    public static func filename(_ raw: String?, fallback: String = "download") -> String {
        let value = raw ?? ""
        let cleaned = value
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/")
            .map { part -> String in
                String(part.unicodeScalars.filter { scalar in
                    let v = scalar.value
                    return !(v < 0x20 || v == 0x7f || (0x80...0x9f).contains(v))
                })
            }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
            .last ?? ""
        var candidate = cleaned.isEmpty ? fallback : cleaned
        if candidate.count > 200 {
            let ext = (candidate as NSString).pathExtension
            if !ext.isEmpty, ext.count <= 32 {
                candidate = String(candidate.prefix(200 - ext.count - 1)) + "." + ext
            } else {
                candidate = String(candidate.prefix(200))
            }
        }
        return candidate.isEmpty ? fallback : candidate
    }

    public static func mime(_ raw: String?) -> String {
        let base = (raw ?? "").split(separator: ";", maxSplits: 1).first.map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let valid = base.utf8.allSatisfy { (0x21...0x7e).contains($0) }
        return valid && base.contains("/") && base.count <= 96 ? base : "application/octet-stream"
    }
}
