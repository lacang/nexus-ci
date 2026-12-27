import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

var checked = 0
func require(_ condition: @autoclosure () -> Bool, _ name: String) {
    guard condition() else { fatalError("dock contract: " + name) }
    checked += 1
}

require(NexusDockDestination.allCases.count == 4, "four fixed routes")
require(Set(NexusDockDestination.allCases.map(\.rawValue)).count == 4, "unique stable IDs")
for bits in 0..<16 {
    let feature = bits & 1 != 0, aux = bits & 2 != 0, quick = bits & 4 != 0, dsh = bits & 8 != 0
    let route = NexusDockDestination.resolve(featureHub: feature, auxiliaryTab: aux, quick: quick, dshChat: dsh)
    let expected: NexusDockDestination = feature || aux ? .features : (dsh ? .dsh : (quick ? .home : .agent))
    require(route == expected, "authoritative selection \(bits)")
    require(NexusDockDestination.allCases.filter { $0 == route }.count == 1, "one glass shape \(bits)")
}
for native in [false, true] {
    for intensity in 0...2 {
        for transparency in [false, true] {
            for systemMotion in [false, true] {
                for appMotion in [false, true] {
                    let policy = NexusDockGlassPolicy.resolve(nativeLiquidGlass: native, intensity: intensity,
                        reduceTransparency: transparency, systemReduceMotion: systemMotion, appReduceMotion: appMotion)
                    let want: NexusDockGlassPolicy.Surface = transparency || intensity == 0 ? .opaque : (native ? .liquid : .material)
                    require(policy.surface == want, "correct glass/fallback")
                    require(policy.animated == (!systemMotion && !appMotion), "reduced-motion priority")
                }
            }
        }
    }
}
let window=CGRect(x:0,y:0,width:390,height:844)
require(NexusDockKeyboardPolicy.occludesBottom(keyboard:CGRect(x:0,y:530,width:390,height:314),bounds:window,bottomInset:34),"attached keyboard hides dock")
require(!NexusDockKeyboardPolicy.occludesBottom(keyboard:CGRect(x:60,y:250,width:250,height:220),bounds:window,bottomInset:34),"floating keyboard leaves dock")
require(!NexusDockKeyboardPolicy.occludesBottom(keyboard:CGRect(x:0,y:844,width:390,height:314),bounds:window,bottomInset:34),"offscreen keyboard restores dock")
require(!NexusDockKeyboardPolicy.occludesBottom(keyboard:.zero,bounds:window,bottomInset:34),"empty frame leaves dock")
require(!NexusDockKeyboardPolicy.occludesBottom(keyboard:CGRect(x:400,y:500,width:200,height:344),bounds:window,bottomInset:34),"other window clipped")
// Test the exact coordinates used by the animatable SwiftUI modifier.
// Inputs between whole slots must be actual intermediate positions, not a
// nearest-tab lookup. A cancelled press resolves to the prior selected tab.
for width in [CGFloat(280),CGFloat(340),CGFloat(580)] {
    let count=4,spacing:CGFloat=5
    let w=NexusDockRailGeometry.slotWidth(width,count:count,spacing:spacing)
    require(abs((4*w+3*spacing)-width)<0.001,"rail exactly fills measured width")
    for from in 0..<4 {
        let start=NexusDockRailGeometry.offset(CGFloat(from),width:width,count:count,spacing:spacing)
        require(abs(start-CGFloat(from)*(w+spacing))<0.001,"glass aligns with hit rectangle")
        for to in 0..<4 where to != from {
            let end=NexusDockRailGeometry.offset(CGFloat(to),width:width,count:count,spacing:spacing)
            var previous=start
            for frame in 1...20 {
                let fraction=CGFloat(frame)/20
                let slot=CGFloat(from)+CGFloat(to-from)*fraction
                let sampled=NexusDockRailGeometry.offset(slot,width:width,count:count,spacing:spacing)
                require(abs(sampled-(start+(end-start)*fraction))<0.001,"fractional in-flight position")
                require(to>from ? sampled>previous:sampled<previous,"continuous directional movement")
                previous=sampled
            }
            require(abs(previous-end)<0.001,"settled on destination")
        }
    }
    require(NexusDockRailGeometry.offset(-0.2,width:width,count:count,spacing:spacing)==0,"leading overshoot stays on rail")
    require(abs(NexusDockRailGeometry.offset(3.2,width:width,count:count,spacing:spacing)-(width-w))<0.001,"trailing overshoot stays on rail")
}
for from in NexusDockDestination.allCases {
    for pressed in NexusDockDestination.allCases {
        let rest=NexusDockMotionPose.resolve(selection:from,pressed:nil,animated:true)
        let down=NexusDockMotionPose.resolve(selection:from,pressed:pressed,animated:true)
        let reduced=NexusDockMotionPose.resolve(selection:from,pressed:pressed,animated:false)
        let accepted=NexusDockMotionPose.resolve(selection:pressed,pressed:nil,animated:true)
        require(down.scaleX>1 && down.scaleY<1,"one lens deforms on actual Button press")
        require(down.slot==accepted.slot && accepted.scaleX==1 && accepted.scaleY==1,"release keeps same location and restores shape")
        require(reduced==rest,"reduce motion ignores preview position and deformation")
        require(NexusDockMotionPose.resolve(selection:from,pressed:nil,animated:true)==rest,"cancel returns to original selected route")
    }
}
print("Dock glass contracts: \(checked)/\(checked)")
