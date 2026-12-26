import Foundation
import CryptoKit
func check(_ condition: @autoclosure () -> Bool, _ name: String) {
    if !condition() { fatalError("interface contract: \(name)") }
}
func node(_ url: String, id: String = "node_one") -> NexusDSHNode {
    NexusDSHNode(id: id, name: "test", web_url: url, enabled: true)
}
check(node("https://example.com:8082/dsh/").home != nil, "HTTPS with explicit port")
for url in ["http://example.com/dsh", "https://user:pass@example.com/dsh",
            "https://example.com/dsh?token=private", "https://example.com/#token",
            "https://example.com/m/api", "https://example.com/mobile-access/pair",
            "https://example.com/%2e%2e/foo", "https://example.com/x/../admin",
            "https://example.com:65536/dsh", "https://example.com/with space"] {
    check(node(url).home == nil, "reject URL \(url)")
}
check(node("https://example.com", id: "mac").home == nil, "reserved Mac node")
check(node("https://example.com", id: "../node").home == nil, "invalid route ID")
let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl2HO0AAAAASUVORK5CYII=")!
func digest(_ data:Data) -> String { SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined() }
func asset(_ data:Data, project:String = "A/+汉", name:String = "asset.png",
           hash:String? = nil, size:Int? = nil) -> NexusProjectImageAsset {
    let sha = hash ?? digest(data)
    return NexusProjectImageAsset(project_id:project, asset_id:sha, sha256:sha,
                                  name:name, size_bytes:size ?? data.count, stored_at:0)
}
let receipt = asset(png)
check(receipt.valid(for:"A/+汉"), "exact project")
check(!receipt.valid(for:"A"), "no cross-project alias")
check(receipt.matches(png), "PNG receipt length and SHA")
check(!asset(png, name:"../asset.png").valid(for:"A/+汉"), "unsafe name")
check(!asset(png, hash:"not-sha").valid(for:"A/+汉"), "invalid digest")
check(!asset(png, size:png.count+1).matches(png), "wrong length")
check(!asset(png, hash:String(repeating:"0",count:64)).matches(png), "wrong SHA")
var oversized=png; oversized[16]=1
check(!asset(oversized).matches(oversized), "reject oversized dimension even with correct digest")
var fake=png; fake[0]=0
check(!asset(fake).matches(fake), "reject invalid PNG signature")
check(projectImageQuery("A/+汉") == "A%2F%2B%E6%B1%89", "exact query encoding")
print("23 DSH/project image interface contracts passed")
