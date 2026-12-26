import Foundation

var checked = 0
func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    guard condition() else { fatalError("drawer motion contract: " + label) }
    checked += 1
}
check(NexusDrawerMotion.openingDistance(startX: 12, dx: 40, dy: 3) == 40, "partial follows finger")
check(!NexusDrawerMotion.commitsOpening(startX: 12, dx: 40, dy: 3), "short cancel")
check(!NexusDrawerMotion.commitsOpening(startX: 12, dx: 70, dy: 3), "open threshold exclusive")
check(NexusDrawerMotion.commitsOpening(startX: 12, dx: 71, dy: 3), "edge commit")
check(!NexusDrawerMotion.commitsOpening(startX: 24, dx: 160, dy: 3), "outside edge")
check(!NexusDrawerMotion.commitsOpening(startX: -1, dx: 160, dy: 3), "outside screen")
check(!NexusDrawerMotion.commitsOpening(startX: 12, dx: 100, dy: 45), "vertical threshold")
check(NexusDrawerMotion.openingDistance(startX: 12, dx: 35, dy: 40) == 0, "vertical scroll")
check(NexusDrawerMotion.openingDistance(startX: 12, dx: -100, dy: 1) == 0, "wrong direction")
check(NexusDrawerMotion.closingDistance(dx: -45, dy: 3) == -45, "partial closing")
check(!NexusDrawerMotion.commitsClosing(dx: -60, dy: 2), "close threshold exclusive")
check(NexusDrawerMotion.commitsClosing(dx: -61, dy: 2), "close left")
check(!NexusDrawerMotion.commitsClosing(dx: -70, dy: 100), "vertical drag stays open")
check(NexusDrawerMotion.closingDistance(dx: 65, dy: 1) == 0, "wrong close direction")
check(NexusDrawerMotion.progress(open: false, width: 320, opening: 0, closing: 0) == 0, "closed")
check(NexusDrawerMotion.progress(open: false, width: 320, opening: 160, closing: 0) == 0.5, "half open")
check(NexusDrawerMotion.progress(open: false, width: 320, opening: 500, closing: 0) == 1, "clamp open")
check(NexusDrawerMotion.progress(open: true, width: 320, opening: 0, closing: -80) == 0.75, "follow close")
check(NexusDrawerMotion.progress(open: true, width: 320, opening: 0, closing: -500) == 0, "clamp closed")
check(NexusDrawerMotion.progress(open: true, width: 320, opening: 0, closing: 100) == 1, "no overshoot")
check(NexusDrawerMotion.progress(open: false, width: 0, opening: 100, closing: 0) == 0, "bad width")
check(NexusDrawerMotion.progress(open: true, width: .nan, opening: 0, closing: 0) == 1, "invalid width")
print("Drawer motion contracts: \(checked)/\(checked)")
