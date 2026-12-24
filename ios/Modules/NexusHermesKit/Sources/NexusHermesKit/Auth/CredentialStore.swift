import Foundation

/// 凭据持久化抽象。iOS 生产实现用 Keychain；测试/临时场景用内存实现。
/// 实现不得把凭据写入日志。
public protocol CredentialStore: Sendable {
    func loadCredentials() async throws -> Credentials?
    func saveCredentials(_ credentials: Credentials) async throws
    func deleteCredentials() async throws
}

/// 内存实现（测试用；进程退出即丢失）。
public actor InMemoryCredentialStore: CredentialStore {
    private var credentials: Credentials?

    public init(initial: Credentials? = nil) {
        self.credentials = initial
    }

    public func loadCredentials() async throws -> Credentials? {
        credentials
    }

    public func saveCredentials(_ credentials: Credentials) async throws {
        self.credentials = credentials
    }

    public func deleteCredentials() async throws {
        credentials = nil
    }
}

#if canImport(Security)
import Security

/// iOS/macOS Keychain 实现（Linux 不编译）。凭据以 JSON 保存到 generic password，
/// `kSecAttrAccessibleAfterFirstUnlock`；不写明文文件、不打印值。
public final class KeychainCredentialStore: CredentialStore, @unchecked Sendable {
    public let service: String
    public let account: String

    public init(service: String = "com.tianshu.nexus.hermeskit", account: String = "credentials") {
        self.service = service
        self.account = account
    }

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public func loadCredentials() async throws -> Credentials? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw NexusHermesError.auth("读取 Keychain 凭据失败（\(status)）")
        }
        do {
            return try JSONDecoder().decode(Credentials.self, from: data)
        } catch {
            throw NexusHermesError.decoding("解码 Keychain 凭据失败")
        }
    }

    public func saveCredentials(_ credentials: Credentials) async throws {
        let data: Data
        do {
            data = try JSONEncoder().encode(credentials)
        } catch {
            throw NexusHermesError.decoding("编码 Keychain 凭据失败")
        }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw NexusHermesError.auth("写入 Keychain 凭据失败（\(addStatus)）")
        }
    }

    public func deleteCredentials() async throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw NexusHermesError.auth("删除 Keychain 凭据失败（\(status)）")
        }
    }
}
#endif
