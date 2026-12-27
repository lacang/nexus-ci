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


/// The project asset routes expose storage receipts, not project versions.
/// Search/sort only verified catalogue metadata; never infer a build number.
enum NexusProjectAssetHistory {
    static func date(_ milliseconds:Int64)->Date? {
        guard (1...253_402_300_799_999).contains(milliseconds) else{return nil}
        return Date(timeIntervalSince1970:Double(milliseconds)/1000)
    }
    static func displayDate(_ milliseconds:Int64)->String {
        date(milliseconds)?.formatted(date:.abbreviated,time:.shortened) ?? "保存时间未知"
    }
    static func ordered<Row>(_ rows:[Row],query:String,name:KeyPath<Row,String>,
                             sha:KeyPath<Row,String>,stored:KeyPath<Row,Int64>)->[Row] {
        let text=query.trimmingCharacters(in:.whitespacesAndNewlines)
        return rows.filter { row in
            text.isEmpty || row[keyPath:name].localizedCaseInsensitiveContains(text) ||
                row[keyPath:sha].localizedCaseInsensitiveContains(text)
        }.sorted { a,b in
            let left=date(a[keyPath:stored]) != nil ? a[keyPath:stored]:Int64.min
            let right=date(b[keyPath:stored]) != nil ? b[keyPath:stored]:Int64.min
            return left==right ? a[keyPath:sha]<b[keyPath:sha] : left>right
        }
    }
    static func latest<Row>(_ rows:[Row],stored:KeyPath<Row,Int64>)->String {
        guard let milliseconds=rows.map({$0[keyPath:stored]}).filter({date($0) != nil}).max() else{return "未知"}
        return displayDate(milliseconds)
    }
    static func receipt(project:String,asset:String,name:String,sha:String,bytes:Int,
                        format:String,stored:Int64,frames:Int?=nil)->String {
        let iso=ISO8601DateFormatter()
        iso.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
        if let utc=TimeZone(secondsFromGMT:0) {iso.timeZone=utc}
        let stamp=date(stored).map{iso.string(from:$0)} ?? "未知"
        var lines=["Nexus 工程资产 · 本次原文件已校验","工程 ID："+project,"资产 ID："+asset,
                   "名称："+name,"格式："+format,"字节："+String(bytes),"SHA-256："+sha,
                   "服务器保存时间（UTC）："+stamp]
        if let frames {lines.append("帧数："+String(frames))}
        return lines.joined(separator:"\n")
    }
}
