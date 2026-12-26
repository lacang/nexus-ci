import Foundation
import Security

/// Scope this to image settings; updating an existing credential must never start
/// by deleting it (the app's legacy helper does, and a failed insert loses it).
enum NexusImageCredentialStore {
    private static func query(_ account:String)->[String:Any]? {
        let prefix="nexus_image_key."
        guard account=="nexus_image_key" || (account.hasPrefix(prefix) && UUID(uuidString:String(account.dropFirst(prefix.count))) != nil) else{return nil}
        return [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:KeychainStore.service,kSecAttrAccount as String:account]
    }
    static func save(_ value:String,account:String)->Bool {
        guard let q=query(account),!value.isEmpty,let bytes=value.data(using:.utf8),bytes.count<=8192 else{return false}
        let updates=[kSecValueData as String:bytes]
        let status=SecItemUpdate(q as CFDictionary,updates as CFDictionary)
        if status==errSecSuccess{return true}
        guard status==errSecItemNotFound else{return false}
        var add=q;add[kSecValueData as String]=bytes;add[kSecAttrAccessible as String]=kSecAttrAccessibleAfterFirstUnlock
        let result=SecItemAdd(add as CFDictionary,nil)
        if result==errSecDuplicateItem {return SecItemUpdate(q as CFDictionary,updates as CFDictionary)==errSecSuccess}
        return result==errSecSuccess
    }
    static func remove(_ account:String)->Bool {
        guard let q=query(account) else{return false}
        let status=SecItemDelete(q as CFDictionary)
        return status==errSecSuccess || status==errSecItemNotFound
    }
}
