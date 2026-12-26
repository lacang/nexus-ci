import Foundation

/// Distances preserve the existing leading-edge rightward open and leftward
/// close thresholds. Ignore vertical scrolling; previews do not commit routes.
enum NexusDrawerMotion {
    static func openingDistance(startX: Double, dx: Double, dy: Double) -> Double {
        guard startX >= 0, startX < 24, dx > 0, abs(dy) < 45, dx > abs(dy) else { return 0 }
        return dx
    }

    static func commitsOpening(startX: Double, dx: Double, dy: Double) -> Bool {
        openingDistance(startX: startX, dx: dx, dy: dy) > 70
    }

    static func closingDistance(dx: Double, dy: Double) -> Double {
        guard dx < 0, abs(dx) > abs(dy) else { return 0 }
        return dx
    }

    static func commitsClosing(dx: Double, dy: Double) -> Bool {
        closingDistance(dx: dx, dy: dy) < -60
    }

    static func progress(open: Bool, width: Double, opening: Double, closing: Double) -> Double {
        guard width.isFinite, width > 0, opening.isFinite, closing.isFinite else { return open ? 1 : 0 }
        let value = open ? (width + min(0, closing)) / width : max(0, opening) / width
        return min(1, max(0, value))
    }
}

/// Shared reference gate: SwiftUI may deliver a simultaneous Button release
/// before or after the drag's onEnded. Hold suppression until the release
/// has settled; no gate for vertical scrolling or normal taps. A reopened
/// drawer resets the previous gesture.
final class NexusDrawerActionGate {
    private var horizontal = false
    private var blockedUntil: TimeInterval = 0

    func observe(dx: Double, dy: Double, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard dx.isFinite, dy.isFinite, abs(dx) >= 24, abs(dx) > abs(dy) else { return }
        horizontal = true
        blockedUntil = max(blockedUntil, now + 0.20)
    }

    func end(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if horizontal { blockedUntil = max(blockedUntil, now + 0.20) }
        horizontal = false
    }

    func permits(drawerOpen: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        drawerOpen && !horizontal && now >= blockedUntil
    }

    func reset() {
        horizontal = false
        blockedUntil = 0
    }
}
