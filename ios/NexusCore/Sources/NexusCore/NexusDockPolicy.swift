import Foundation

/// One authoritative dock selection, independent of rendering and hit targets.
enum NexusDockDestination: String, CaseIterable, Identifiable {
    case home = "house"
    case agent = "person.2"
    case dsh = "terminal"
    case features = "circle.grid.2x2.fill"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: return "首页"
        case .agent: return "智能体"
        case .dsh: return "DSH"
        case .features: return "功能中心"
        }
    }

    static func resolve(featureHub: Bool, auxiliaryTab: Bool, quick: Bool, dshChat: Bool) -> Self {
        if featureHub || auxiliaryTab { return .features }
        if dshChat { return .dsh }
        if quick { return .home }
        return .agent
    }
}

struct NexusDockGlassPolicy: Equatable {
    enum Surface: Equatable { case liquid, material, opaque }
    let surface: Surface
    let animated: Bool

    static func resolve(nativeLiquidGlass: Bool, intensity: Int, reduceTransparency: Bool,
                        systemReduceMotion: Bool, appReduceMotion: Bool) -> Self {
        let surface: Surface
        if reduceTransparency || intensity == 0 { surface = .opaque }
        else { surface = nativeLiquidGlass ? .liquid : .material }
        return Self(surface: surface, animated: !systemReduceMotion && !appReduceMotion)
    }
}

/// A floating/split keyboard above the bottom rail shouldn't hide navigation.
/// Use end frame in the active window's own coordinates, not event name alone.
enum NexusDockKeyboardPolicy {
    static func occludesBottom(keyboard:CGRect,bounds:CGRect,bottomInset:CGFloat)->Bool {
        guard keyboard.minX.isFinite,keyboard.minY.isFinite,keyboard.maxX.isFinite,keyboard.maxY.isFinite,
              bounds.width>0,bounds.height>0,bottomInset.isFinite else { return false }
        let overlap=bounds.intersection(keyboard)
        guard !overlap.isNull,!overlap.isEmpty,overlap.height>1,overlap.width>1 else { return false }
        return overlap.maxY >= bounds.maxY - max(0,bottomInset) - 1
    }
}
