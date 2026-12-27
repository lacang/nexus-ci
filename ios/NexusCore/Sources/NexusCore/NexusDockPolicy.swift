import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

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

/// Continuous rail coordinates are shared by layout, glass animation and the
/// executable geometry contract. Fractional indices are real in-flight positions.
struct NexusDockMotionPose:Equatable {
    var slot:CGFloat
    var scaleX:CGFloat
    var scaleY:CGFloat

    static func resolve(selection:NexusDockDestination,pressed:NexusDockDestination?,animated:Bool)->Self {
        let destination=animated ? (pressed ?? selection):selection
        let slot=CGFloat(NexusDockDestination.allCases.firstIndex(of:destination) ?? 0)
        let compress=animated && pressed != nil
        return Self(slot:slot,scaleX:compress ? 1.08:1,scaleY:compress ? 0.82:1)
    }
}
enum NexusDockRailGeometry {
    static func slotWidth(_ width:CGFloat,count:Int,spacing:CGFloat)->CGFloat {
        guard count>0,width.isFinite,spacing.isFinite else{return 0}
        return max(0,(width-CGFloat(count-1)*spacing)/CGFloat(count))
    }
    static func offset(_ fractionalSlot:CGFloat,width:CGFloat,count:Int,spacing:CGFloat)->CGFloat {
        guard fractionalSlot.isFinite,count>0 else{return 0}
        // Bound spring overshoot to the extent of the single glass rail.
        let slot=min(CGFloat(count-1),max(0,fractionalSlot))
        return slot*(slotWidth(width,count:count,spacing:spacing)+spacing)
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
