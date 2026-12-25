#if os(iOS)
import Foundation
import Combine
import Security
import WebKit

// MARK: - Connection state

public enum DSHConnectionState: Equatable, Sendable {
    case idle
    case connecting
    /// The WebView content process was terminated and is being reloaded automatically.
    case reconnecting
    case online
    case offline(String)

    public var isOnline: Bool {
        if case .online = self { return true }
        return false
    }

    public var isBusy: Bool {
        switch self {
        case .connecting, .reconnecting: return true
        default: return false
        }
    }

    public var label: String {
        switch self {
        case .idle: return CoreL10n.string("未连接")
        case .connecting: return CoreL10n.string("dsh.connecting.ellipsis")
        case .reconnecting: return CoreL10n.string("重连中")
        case .online: return CoreL10n.string("在线")
        case .offline(let reason): return reason.isEmpty ? CoreL10n.string("离线") : CoreL10n.format("离线 · %@", reason)
        }
    }

    public var shortLabel: String {
        switch self {
        case .idle: return CoreL10n.string("未连接")
        case .connecting: return CoreL10n.string("连接中")
        case .reconnecting: return CoreL10n.string("重连中")
        case .online: return CoreL10n.string("在线")
        case .offline: return CoreL10n.string("离线")
        }
    }
}

// MARK: - Instance model

public struct DSHInstance: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    /// Canonical serialized origin, e.g. `https://host:port`.
    public var origin: String
    /// Identifier of the isolated `WKWebsiteDataStore` for this instance.
    public let storeID: UUID
    public var createdAt: Date
    public var lastUsedAt: Date
    /// True until the gateway page has completed pairing and left the pairing route.
    public var needsPairing: Bool

    private enum CodingKeys: String, CodingKey {
        case id, name, origin, storeID, createdAt, lastUsedAt, needsPairing
    }

    public init(id: UUID = UUID(), name: String, origin: String, storeID: UUID = UUID(),
                createdAt: Date = Date(), lastUsedAt: Date = Date(), needsPairing: Bool = true) {
        self.id = id
        self.name = name
        self.origin = origin
        self.storeID = storeID
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
        self.needsPairing = needsPairing
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        origin = try c.decode(String.self, forKey: .origin)
        storeID = try c.decode(UUID.self, forKey: .storeID)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        lastUsedAt = try c.decodeIfPresent(Date.self, forKey: .lastUsedAt) ?? createdAt
        needsPairing = try c.decodeIfPresent(Bool.self, forKey: .needsPairing) ?? true
    }

    public var parsedOrigin: DSHOrigin? { DSHOrigin(input: origin) ?? DSHOrigin(webURLInput: origin) }
}

// MARK: - Keychain (pairing credential)

/// The one-time pairing link (including its 43-character token) is stored in the
/// Keychain, scoped to this device and this instance. It is deleted as soon as the
/// gateway page leaves the pairing route, after which the session cookie lives in
/// the instance's isolated WebKit website data store.
public enum DSHKeychain {
    private static let service = "com.tianshu.nexus.dsh.pairing"

    private static func baseQuery(_ instanceID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: instanceID.uuidString,
        ]
    }

    @discardableResult
    public static func savePairURL(_ url: URL, for instanceID: UUID) -> Bool {
        let base = baseQuery(instanceID)
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(url.absoluteString.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    public static func pairURL(for instanceID: UUID) -> URL? {
        var query = baseQuery(instanceID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data,
              let text = String(data: data, encoding: .utf8),
              let url = URL(string: text) else { return nil }
        return url
    }

    public static func delete(for instanceID: UUID) {
        SecItemDelete(baseQuery(instanceID) as CFDictionary)
    }

    public static func deleteAll() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - Website data isolation

@MainActor
public enum DSHWebsiteData {
    public static func store(for instance: DSHInstance) -> WKWebsiteDataStore {
        WKWebsiteDataStore(forIdentifier: instance.storeID)
    }

    public static func clear(_ instance: DSHInstance) async {
        await clear(storeID: instance.storeID)
    }

    public static func clear(storeID: UUID) async {
        let store = WKWebsiteDataStore(forIdentifier: storeID)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
                continuation.resume()
            }
        }
    }

    public static func remove(storeID: UUID) {
        WKWebsiteDataStore.remove(forIdentifier: storeID) { _ in }
    }
}

// MARK: - Store

@MainActor
public final class DSHInstanceStore: ObservableObject {
    public static let shared = DSHInstanceStore()

    @Published public private(set) var instances: [DSHInstance] = []
    @Published public private(set) var activeID: UUID?
    @Published public var consolePresented = false
    @Published public var addPresented = false
    @Published public var manageOnOpen = false
    /// Session the web shell should open after the next present (native -> web deep link).
    @Published public var pendingOpenSessionID: String?
    @Published private(set) var statuses: [UUID: DSHConnectionState] = [:]
    @Published private(set) var issues: [UUID: String] = [:]
    @Published public var lastStoreError: String?
    /// Embedded frontend viewport: desktop 1280 (default) or fit-screen. Persisted.
    @Published public var viewportMode: DSHViewportMode = .desktop

    private let defaults: UserDefaults
    private var metadataCache: [UUID: (metadata: DSHPluginMetadata, at: Date)] = [:]
    private let metadataTTL: TimeInterval = 60
    private let instancesKey = "nexus.dsh.instances.v1"
    private let activeKey = "nexus.dsh.active.v1"
    private let viewportKey = "nexus.dsh.viewportMode.v1"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
        if let raw = defaults.string(forKey: viewportKey), let mode = DSHViewportMode(rawValue: raw) {
            viewportMode = mode
        }
    }

    // MARK: Plugin metadata cache (60s, avoids refetching on every didFinish)

    public func cachedMetadata(for id: UUID, now: Date = Date()) -> DSHPluginMetadata? {
        guard let entry = metadataCache[id] else { return nil }
        guard now.timeIntervalSince(entry.at) <= metadataTTL else {
            metadataCache[id] = nil
            return nil
        }
        return entry.metadata
    }

    public func storeMetadata(_ metadata: DSHPluginMetadata, for id: UUID) {
        metadataCache[id] = (metadata, Date())
    }

    public func invalidateMetadata(for id: UUID? = nil) {
        if let id { metadataCache[id] = nil } else { metadataCache.removeAll() }
    }

    public func setViewportMode(_ mode: DSHViewportMode) {
        guard viewportMode != mode else { return }
        viewportMode = mode
        defaults.set(mode.rawValue, forKey: viewportKey)
    }

    public func toggleViewportMode() {
        setViewportMode(viewportMode.other)
    }

    /// Aggregated DSH connectivity signal for the shared connection overview.
    public var connectionSignal: ConnectionSignal {
        if instances.isEmpty { return .unconfigured }
        let states = instances.map { status(for: $0.id) }
        if states.contains(where: { if case .offline = $0 { return true }; return false }) { return .offline }
        if states.contains(where: { $0.isBusy }) { return .reconnecting }
        if states.contains(where: { $0.isOnline }) {
            return states.allSatisfy { $0.isOnline } ? .online : .degraded
        }
        return .unconfigured
    }

    // MARK: Queries

    public var activeInstance: DSHInstance? {
        guard let activeID else { return instances.first }
        return instances.first { $0.id == activeID }
    }

    public func instance(id: UUID) -> DSHInstance? {
        instances.first { $0.id == id }
    }

    public func status(for id: UUID) -> DSHConnectionState {
        statuses[id] ?? .idle
    }

    public func issue(for id: UUID) -> String? {
        issues[id]
    }

    public func pairURL(for id: UUID) -> URL? {
        DSHKeychain.pairURL(for: id)
    }

    // MARK: Mutations

    @discardableResult
    public func add(name: String?, pairing: DSHPairing) -> DSHInstance {
        let trimmedName = Self.cleanName(name)
        let now = Date()

        // Re-adding the same HTTPS origin refreshes its name/pairing instead of creating a
        // second data store for the same server.
        if let index = instances.firstIndex(where: { $0.origin == pairing.origin.serialized }) {
            if let trimmedName { instances[index].name = trimmedName }
            instances[index].lastUsedAt = now
            if let pairURL = pairing.pairURL {
                DSHKeychain.delete(for: instances[index].id)
                instances[index].needsPairing = true
                if !DSHKeychain.savePairURL(pairURL, for: instances[index].id) {
                    lastStoreError = CoreL10n.string("无法将配对凭据写入钥匙串；请重试或在 DSH 网页内手动输入配对码。")
                }
            }
            let instance = instances[index]
            if activeID != instance.id {
                activeID = instance.id
            }
            persist()
            return instance
        }

        let instance = DSHInstance(
            name: trimmedName ?? Self.defaultName(for: pairing.origin),
            origin: pairing.origin.serialized,
            createdAt: now,
            lastUsedAt: now,
            needsPairing: true
        )
        instances.append(instance)
        if let pairURL = pairing.pairURL {
            if !DSHKeychain.savePairURL(pairURL, for: instance.id) {
                lastStoreError = CoreL10n.string("无法将配对凭据写入钥匙串；请重试或在 DSH 网页内手动输入配对码。")
            }
        }
        activeID = instance.id
        statuses[instance.id] = .idle
        persist()
        return instance
    }

    @discardableResult
    public func update(id: UUID, name: String, originInput: String) throws -> DSHInstance {
        guard let index = instances.firstIndex(where: { $0.id == id }) else { throw DSHPairingError.invalidOrigin }
        let trimmed = originInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let newOrigin: DSHOrigin?
        if trimmed.isEmpty {
            newOrigin = DSHOrigin(input: instances[index].origin) ?? DSHOrigin(webURLInput: instances[index].origin)
        } else {
            newOrigin = DSHOrigin(input: trimmed) ?? DSHOrigin(webURLInput: trimmed)
        }
        guard let newOrigin else { throw DSHPairingError.invalidOrigin }
        let cleanedName = Self.cleanName(name) ?? instances[index].name
        let originChanged = newOrigin.serialized != instances[index].origin

        instances[index].name = cleanedName
        if originChanged {
            instances[index].origin = newOrigin.serialized
            instances[index].needsPairing = true
            // A different origin can never reuse the old session or pending pairing token.
            DSHKeychain.delete(for: id)
            let storeID = instances[index].storeID
            Task { await DSHWebsiteData.clear(storeID: storeID) }
            DSHWebSessionPool.shared.discard(id)
            statuses[id] = .idle
            issues[id] = nil
        }
        instances[index].lastUsedAt = Date()
        persist()
        return instances[index]
    }

    public func delete(id: UUID) {
        guard let index = instances.firstIndex(where: { $0.id == id }) else { return }
        let instance = instances.remove(at: index)
        DSHKeychain.delete(for: id)
        DSHWebSessionPool.shared.discard(id)
        DSHWebsiteData.remove(storeID: instance.storeID)
        statuses[id] = nil
        issues[id] = nil
        if activeID == id {
            activeID = instances.first?.id
        }
        persist()
    }

    /// Logout-all helper: remove all instances, Keychain pair URLs, and isolated website data.
    public func clearAll() {
        for instance in instances { delete(id: instance.id) }
        DSHKeychain.deleteAll()
        DSHWebSessionPool.shared.discardAll()
        instances = []
        activeID = nil
        consolePresented = false
        statuses = [:]
        issues = [:]
        metadataCache.removeAll()
        lastStoreError = nil
        persist()
    }

    public func setActive(_ id: UUID) {
        guard let index = instances.firstIndex(where: { $0.id == id }) else { return }
        activeID = id
        instances[index].lastUsedAt = Date()
        persist()
    }

    /// Clears cookies/cache/local storage for one instance and drops its pending pairing
    /// credential. The server-side pairing should be revoked separately on the desktop.
    public func clearWebsiteData(id: UUID) async {
        guard let index = instances.firstIndex(where: { $0.id == id }) else { return }
        let instance = instances[index]
        DSHKeychain.delete(for: id)
        DSHWebSessionPool.shared.discard(id)
        await DSHWebsiteData.clear(instance)
        if let index = instances.firstIndex(where: { $0.id == id }) {
            instances[index].needsPairing = true
            persist()
        }
        statuses[id] = .idle
        issues[id] = nil
    }

    public func markPairingConsumed(id: UUID) {
        DSHKeychain.delete(for: id)
    }

    public func markPaired(id: UUID) {
        guard let index = instances.firstIndex(where: { $0.id == id }) else { return }
        DSHKeychain.delete(for: id)
        if instances[index].needsPairing {
            instances[index].needsPairing = false
            persist()
        }
    }

    public func report(state: DSHConnectionState, for id: UUID) {
        if statuses[id] != state {
            statuses[id] = state
        }
    }

    public func report(issue: String?, for id: UUID) {
        if issues[id] != issue {
            issues[id] = issue
        }
    }

    // MARK: Console presentation / deep links

    /// The single place that presents the console. All entry points
    /// (hub, settings, devices, deep links, coordinator) go through this method.
    public func openConsole(instanceID: UUID? = nil, manage: Bool = false) {
        if let instanceID, instances.contains(where: { $0.id == instanceID }) {
            setActive(instanceID)
        }
        manageOnOpen = manage
        consolePresented = true
    }

    /// Called from the full-screen cover `onDismiss`: release the active WebView.
    public func consoleDidDismiss() {
        manageOnOpen = false
        if let activeID { DSHWebSessionPool.shared.discard(activeID) }
        DSHWebSessionPool.shared.setActive(nil)
    }

    /// Handles `nexus://dsh...` URLs. Returns true when this app owns the link.
    /// Presentation is routed through `DSHCoordinator` so DSH preflight/add stays in one place.
    @discardableResult
    public func handleDeepLink(_ url: URL) -> Bool {
        guard let link = DSHDeepLink.parse(url) else { return false }
        switch link {
        case let .pair(pairing, name):
            openConsole()
            Task { @MainActor in
                do {
                    let info = try await DSHPreflight.verify(origin: pairing.origin)
                    let finalName = name ?? info.deviceName
                    _ = self.add(name: finalName, pairing: pairing)
                    if let error = self.lastStoreError { self.issues[self.activeID ?? UUID()] = error }
                } catch {
                    let presentation = ErrorPresenter.present(error, context: .dshPairing)
                    self.lastStoreError = presentation.title + "：" + presentation.message
                    self.manageOnOpen = true
                }
            }
        case let .open(identifier):
            if let identifier, !identifier.isEmpty {
                if let match = matchingInstance(identifier: identifier) {
                    openConsole(instanceID: match.id)
                } else {
                    openConsole(manage: true)
                }
            } else {
                openConsole()
            }
        case .console:
            openConsole()
        }
        return true
    }

    /// Resolves a remote-instance deep link target (id/name/origin/uuid); nil when not found.
    public func matchingInstance(identifier: String) -> DSHInstance? {
        let needle = identifier.lowercased()
        return instances.first { instance in
            instance.id.uuidString.lowercased() == needle
                || instance.name.lowercased() == needle
                || instance.origin.lowercased() == needle
                || instance.origin.lowercased().contains(needle)
        }
    }

    // MARK: Persistence

    private func load() {
        if let data = defaults.data(forKey: instancesKey),
           let decoded = try? JSONDecoder().decode([DSHInstance].self, from: data) {
            instances = decoded.filter { DSHOrigin(input: $0.origin) != nil || DSHOrigin(webURLInput: $0.origin) != nil }
        }
        if let raw = defaults.string(forKey: activeKey), let id = UUID(uuidString: raw),
           instances.contains(where: { $0.id == id }) {
            activeID = id
        } else {
            activeID = instances.first?.id
        }
    }

    private func persist() {
        do {
            let data = try JSONEncoder().encode(instances)
            defaults.set(data, forKey: instancesKey)
        } catch {
            lastStoreError = CoreL10n.format("无法保存 DSH 实例列表：%@", error.localizedDescription)
        }
        if let activeID {
            defaults.set(activeID.uuidString, forKey: activeKey)
        } else {
            defaults.removeObject(forKey: activeKey)
        }
    }

    private static func cleanName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let collapsed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        guard !collapsed.isEmpty else { return nil }
        return String(collapsed.prefix(60))
    }

    private static func defaultName(for origin: DSHOrigin) -> String {
        CoreL10n.format("DSH · %@", origin.displayHost)
    }
}
#endif
