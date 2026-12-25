#if canImport(os) && (os(iOS) || os(macOS))
import Foundation
import os

/// Lightweight signposts for the reply pipeline. Names are stable so Instruments
/// timelines can be compared across builds; no user text/tokens are emitted.
public enum HermesSignposts {
    private static let signposter = OSSignposter(subsystem: "com.tianshu.nexus", category: "HermesLatency")

    public static func emit(_ name: StaticString) {
        signposter.emitEvent(name)
    }
}
#endif
