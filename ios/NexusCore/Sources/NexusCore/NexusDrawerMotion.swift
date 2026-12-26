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
