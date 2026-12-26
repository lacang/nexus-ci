import Foundation
import CryptoKit

/// 本机访问策略；不代表服务器鉴权，也不修改远端会话访问权。
struct NexusChatPrivacyPolicy {
    private(set) var protected: Set<String>
    private(set) var grants: Set<String> = []
    private(set) var epoch: UInt64 = 0

    init(protected: Set<String> = []) { self.protected = protected }

    func isProtected(_ key: String) -> Bool { protected.contains(key) }
    func permits(_ key: String) -> Bool { !protected.contains(key) || grants.contains(key) }

    /// 保护动作立即撤销已有许可；只存不可逆会话索引，不存标题、摘要或聊天正文。
    mutating func protect(_ key: String) {
        protected.insert(key); grants.remove(key); epoch &+= 1
    }

    @discardableResult mutating func authorize(_ key: String, epoch expected: UInt64, verified: Bool) -> Bool {
        guard verified, epoch == expected, protected.contains(key) else { return false }
        grants.insert(key)
        return true
    }

    @discardableResult mutating func removeProtection(_ key: String, epoch expected: UInt64, verified: Bool) -> Bool {
        guard verified, epoch == expected, protected.contains(key) else { return false }
        protected.remove(key); grants.remove(key); epoch &+= 1
        return true
    }

    mutating func relock() {
        grants.removeAll()
        epoch &+= 1 // makes in-flight biometric callbacks invalid
    }
}

enum NexusChatPrivacyKey {
    /// Server namespace + backend identity + session identity. Dot and Hermes
    /// share scope "hermes" for the same actual session, avoiding an alias bypass.
    static func make(server: String, scope: String, session: String) -> String? {
        guard !scope.isEmpty, !session.isEmpty,
              let url = URLComponents(string: server),
              let scheme = url.scheme?.lowercased(),
              ["https", "http"].contains(scheme),
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        let port = url.port ?? (scheme == "https" ? 443 : 80)
        var path = url.percentEncodedPath
        while path.last == "/" { path.removeLast() }
        let fields = [scheme, host, String(port), path, scope, session]
        var bytes = Data()
        for field in fields {
            let chunk = Data(field.utf8)
            bytes.append(Data("\(chunk.count):".utf8)); bytes.append(chunk)
        }
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}
