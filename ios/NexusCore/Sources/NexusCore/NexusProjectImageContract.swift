import Foundation
import CryptoKit

struct NexusProjectImageAsset: Decodable, Identifiable {
    let project_id: String
    let asset_id: String
    let sha256: String
    let name: String
    let size_bytes: Int
    let stored_at: Int64
    var id: String { asset_id }

    func valid(for projectID: String) -> Bool {
        project_id == projectID && asset_id == sha256 &&
        sha256.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil &&
        (1...(12*1024*1024)).contains(size_bytes) &&
        !name.isEmpty && name.count <= 120 &&
        !name.contains("/") && !name.contains("\\") &&
        !name.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 })
    }

    func matches(_ data: Data) -> Bool {
        guard data.count == size_bytes, data.count <= 12 * 1024 * 1024, data.count >= 33 else { return false }
        let prefix = [UInt8](data.prefix(24))
        guard prefix.prefix(8).elementsEqual([137,80,78,71,13,10,26,10]),
              prefix[12..<16].elementsEqual([73,72,68,82]) else { return false }
        func dimension(_ offset: Int) -> Int { prefix[offset..<offset+4].reduce(0) { ($0 << 8) + Int($1) } }
        guard (1...4096).contains(dimension(16)), (1...4096).contains(dimension(20)) else { return false }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == sha256
    }
}
func projectImageQuery(_ raw: String) -> String? {
    raw.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"))
}
