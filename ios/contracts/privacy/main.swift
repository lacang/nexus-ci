import Foundation

func check(_ value: @autoclosure () -> Bool, _ label: String) {
    if !value() { fatalError("privacy contract: \(label)") }
}
let a = NexusChatPrivacyKey.make(server: "https://Example.COM/nexus/", scope: "hermes", session: "1")!
let alias = NexusChatPrivacyKey.make(server: "https://example.com:443/nexus", scope: "hermes", session: "1")
let b = NexusChatPrivacyKey.make(server: "https://example.com/nexus", scope: "provider:example", session: "1")!
let other = NexusChatPrivacyKey.make(server: "https://example.com:8082/nexus", scope: "hermes", session: "1")
check(a == alias, "Dot/Hermes and origin aliases")
check(a != b, "provider separation")
check(a != other, "port separation")
check(a.count == 64 && !a.contains("example"), "opaque key")
check(NexusChatPrivacyKey.make(server: "", scope: "", session: "") == nil, "missing identity")
var policy = NexusChatPrivacyPolicy()
check(policy.permits(a), "unprotected chat accessible")
policy.protect(a)
check(!policy.permits(a) && policy.permits(b), "lock only intended conversation")
let old = policy.epoch
check(!policy.authorize(a, epoch: old, verified: false), "failed OS verification")
check(!policy.permits(a), "no grant on failure")
check(policy.authorize(a, epoch: old, verified: true) && policy.permits(a), "verified unlock")
policy.relock()
check(!policy.permits(a), "background / logout revocation")
check(!policy.authorize(a, epoch: old, verified: true), "late callback denied")
check(!policy.removeProtection(a, epoch: old, verified: true), "stale removal denied")
check(!policy.removeProtection(a, epoch: policy.epoch, verified: false), "failed disable denied")
check(policy.removeProtection(a, epoch: policy.epoch, verified: true) && policy.permits(a), "verified disable")
policy.protect(a)
let restored = NexusChatPrivacyPolicy(protected: policy.protected)
check(!restored.permits(a), "restart has no transient grants")
print("16 native chat privacy contracts passed")
