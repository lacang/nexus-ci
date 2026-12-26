import Foundation
func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    if !condition() { fatalError("navigation contract: \(label)") }
}
check(NexusStartupDestination.resolve(nil, legacyDot: false) == .home, "legacy home")
check(NexusStartupDestination.resolve("", legacyDot: true) == .dot, "legacy Dot")
check(NexusStartupDestination.resolve("not-known", legacyDot: true) == .dot, "invalid fallback")
check(NexusStartupDestination.resolve("provider:deepseek", legacyDot: true) == .provider("deepseek"), "chosen provider")
check(NexusStartupDestination.resolve("provider:", legacyDot: false) == .home, "empty provider fallback")
check(NexusStartupDestination.resolve("provider:\u{0000}", legacyDot: true) == .dot, "malformed provider fallback")
check(NexusStartupDestination.resolve("projects", legacyDot: true) == .projects, "project selection")
check(NexusStartupDestination.resolve("features", legacyDot: false) == .features, "feature hub selection")
check(NexusStartupDestination.resolve("dsh-mac", legacyDot: false) == .dshMac, "Mac selection")
check(NexusStartupDestination.resolve("last-engine", legacyDot: true) == .lastEngine, "last engine explicit")
let link = NexusDeferredLaunchLink(url: URL(string:"nexus://target?type=session&id=fixture&agent=hermes")!,
                                   server:"https://example.org/nexus")
check(link.matches(" https://example.org/nexus "), "trim server only")
check(!link.matches("https://other.example/nexus"), "no replay to switched server")
check(!link.ready(authenticated:false, locked:false, booting:false, currentServer:"https://example.org/nexus"), "auth required")
check(!link.ready(authenticated:true, locked:true, booting:false, currentServer:"https://example.org/nexus"), "app lock first")
check(!link.ready(authenticated:true, locked:false, booting:true, currentServer:"https://example.org/nexus"), "bootstrap first")
check(link.ready(authenticated:true, locked:false, booting:false, currentServer:"https://example.org/nexus"), "authorized route")
check(!link.ready(authenticated:true, locked:false, booting:false, currentServer:"https://other.example/nexus"), "wrong server")
check(NexusDisplayDensity.resolve(0, accessibility:true) == .comfortable, "dynamic type wins")
check(NexusDisplayDensity.resolve(0, accessibility:false) == .compact, "compact explicit")
check(NexusDisplayDensity.resolve(666, accessibility:false) == .standard, "invalid density fallback")
for value in [NexusDisplayDensity.compact, .standard, .comfortable] {
    check(value.rowHeight >= 44, "hit height")
}
check(NexusDisplayDensity.compact.conversationSpacing < NexusDisplayDensity.comfortable.conversationSpacing, "visible density")
print("24 navigation and density contracts passed")
