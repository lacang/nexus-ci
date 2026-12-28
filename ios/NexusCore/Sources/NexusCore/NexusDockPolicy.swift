import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// One authoritative dock selection, independent of rendering and hit targets.
enum NexusDockDestination: String, CaseIterable, Identifiable {
    case agent = "sparkles"
    case home = "house"
    case dsh = "terminal"
    case features = "circle.grid.2x2.fill"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: return "短会话"
        case .agent: return "Dot"
        case .dsh: return "智能体工作台"
        case .features: return "功能中心"
        }
    }

    static func resolve(featureHub: Bool, auxiliaryTab: Bool, quick: Bool, dshChat: Bool, workbench: Bool = false) -> Self {
        if featureHub || auxiliaryTab { return .features }
        // The native Agent workspace owns the third dock slot; original
        // websites are an explicit contextual destination within it.
        if workbench { return .dsh }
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

    static func resolve(selection:NexusDockDestination,pressed:NexusDockDestination?,animated:Bool,dragSlot:CGFloat?=nil,dragStretch:CGFloat=0)->Self {
        if let dragSlot,dragSlot.isFinite {
            return Self(slot:min(CGFloat(NexusDockDestination.allCases.count-1),max(0,dragSlot)),scaleX:animated ? 1.06 + min(0.20,max(0,dragStretch)):1,scaleY:animated ? 0.88 - min(0.08,max(0,dragStretch)/3):1)
        }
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
    /// The selected capsule is narrower than its hit target, like the visual reference.
    static func selectionWidth(_ slot:CGFloat,showsLabels:Bool,accessibility:Bool)->CGFloat {
        guard slot.isFinite,slot>0 else{return 0}
        return min(slot,accessibility || showsLabels ? slot : 64)
    }
    static func selectionHeight(_ rail:CGFloat,showsLabels:Bool)->CGFloat {
        guard rail.isFinite,rail>0 else{return 0}
        return min(rail,showsLabels ? rail : 39)
    }
    static func offset(_ fractionalSlot:CGFloat,width:CGFloat,count:Int,spacing:CGFloat)->CGFloat {
        guard fractionalSlot.isFinite,count>0 else{return 0}
        // Bound spring overshoot to the extent of the single glass rail.
        let slot=min(CGFloat(count-1),max(0,fractionalSlot))
        return slot*(slotWidth(width,count:count,spacing:spacing)+spacing)
    }
}

/// Actual hit geometry, not nearest-centre guessing. The inter-button spaces
/// and outer padding have no route, including at the release edge.
enum NexusDockDragPolicy {
    static let spacing:CGFloat=5
    static let verticalTolerance:CGFloat=14
    static func destination(at point:CGPoint,size:CGSize)->NexusDockDestination? {
        let routes=NexusDockDestination.allCases
        guard point.x.isFinite,point.y.isFinite,size.width.isFinite,size.height.isFinite,
              point.x>=0,point.x<size.width,point.y>=0,point.y<size.height else{return nil}
        let width=NexusDockRailGeometry.slotWidth(size.width,count:routes.count,spacing:spacing)
        guard width>0 else{return nil}
        let stride=width+spacing
        let index=Int(point.x/stride)
        guard routes.indices.contains(index),point.x-CGFloat(index)*stride<width else{return nil}
        return routes[index]
    }
    static func begin(selection:NexusDockDestination,start:CGPoint,current:CGPoint,size:CGSize)->NexusDockDragSession? {
        guard destination(at:start,size:size)==selection,current.x.isFinite,current.y.isFinite else{return nil}
        let dx=current.x-start.x,dy=current.y-start.y
        // A vertical or diagonal movement is not a dock drag.
        guard abs(dx)>=8,abs(dx)>abs(dy)*1.15 else{return nil}
        return NexusDockDragSession(origin:selection,start:start,size:size)
    }
}

struct NexusDockDragSession:Equatable {
    let origin:NexusDockDestination
    let start:CGPoint
    let size:CGSize
    private(set) var cancelled=false
    init(origin:NexusDockDestination,start:CGPoint,size:CGSize){self.origin=origin;self.start=start;self.size=size}

    mutating func update(_ point:CGPoint,railSize:CGSize)->CGFloat? {
        guard !cancelled,railSize==size,point.x.isFinite,point.y.isFinite,
              point.y >= -NexusDockDragPolicy.verticalTolerance,
              point.y <= size.height+NexusDockDragPolicy.verticalTolerance else {
            cancelled=true;return nil
        }
        let count=NexusDockDestination.allCases.count
        let width=NexusDockRailGeometry.slotWidth(size.width,count:count,spacing:NexusDockDragPolicy.spacing)
        guard width>0 else{cancelled=true;return nil}
        let startingSlot=CGFloat(NexusDockDestination.allCases.firstIndex(of:origin) ?? 0)
        // Preserve the grip offset from the initial touch: sliding the finger
        // by one point translates the same physical capsule by one point.
        let fractional=startingSlot+(point.x-start.x)/(width+NexusDockDragPolicy.spacing)
        return min(CGFloat(count-1),max(0,fractional))
    }

    mutating func release(_ point:CGPoint,railSize:CGSize,selection:NexusDockDestination)->NexusDockDestination? {
        defer {cancelled=true}
        guard selection==origin,update(point,railSize:railSize) != nil,
              let target=NexusDockDragPolicy.destination(at:point,size:railSize),
              target != origin else{return nil}
        // Repeated release of this session can never send another route.
        return target
    }

    mutating func cancel(){cancelled=true}
}

/// A floating/split keyboard above the bottom rail shouldn't hide navigation.
/// Use end frame in the active window's own coordinates, not event name alone.
enum NexusDockKeyboardPolicy {
    /// The prospective hidden frame must not resurrect the dock while a
    /// keyboard drag is under the finger and might be cancelled.
    static func visibility(previous:Bool,occludesBottom:Bool,settled:Bool)->Bool {
        occludesBottom || (!settled && previous)
    }
    static func occludesBottom(keyboard:CGRect,bounds:CGRect,bottomInset:CGFloat)->Bool {
        guard keyboard.minX.isFinite,keyboard.minY.isFinite,keyboard.maxX.isFinite,keyboard.maxY.isFinite,
              bounds.width>0,bounds.height>0,bottomInset.isFinite else { return false }
        let overlap=bounds.intersection(keyboard)
        guard !overlap.isNull,!overlap.isEmpty,overlap.height>1,overlap.width>1 else { return false }
        return overlap.maxY >= bounds.maxY - max(0,bottomInset) - 1
    }
}
