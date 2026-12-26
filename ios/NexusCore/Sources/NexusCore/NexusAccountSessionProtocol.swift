import Foundation

/// The server's word "session" here means a Nexus account login, never a chat, SSH login or paired device.
struct NexusAccountLogin: Decodable, Identifiable, Equatable {
    let id:String
    let created_at:Int
    let expires_at:Int
    let current:Bool
    var shortCode:String { String(id.suffix(6)) }
    /// Only this non-secret, 128-bit public revocation handle is accepted as a single path component.
    var validHandle:Bool {
        id.utf8.count == 32 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}
struct NexusAccountLoginList: Decodable {
    let scope:String
    let sessions:[NexusAccountLogin]
    let includes_legacy:Bool
    var valid:Bool {
        scope == "nexus_app_logins" && sessions.allSatisfy(\.validHandle) &&
        Set(sessions.map(\.id)).count == sessions.count && sessions.filter(\.current).count <= 1
    }
}
struct NexusAccountElevation: Decodable {
    let ok:Bool
    let elevated_remaining:Int?
    var confirmed:Bool { ok && (elevated_remaining ?? 0) > 0 }
}
struct NexusAccountRevokeReceipt: Decodable {
    let ok:Bool
    let scope:String
    var confirmed:Bool { ok && scope == "nexus_app_login" }
}
