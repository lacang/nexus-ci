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
require(NexusDockDestination.allCases == [.agent,.home,.dsh,.features],"Dot, short chat, native Agent workspace, More order")
for bits in 0..<32 {
    let feature = bits & 1 != 0, aux = bits & 2 != 0, quick = bits & 4 != 0, dsh = bits & 8 != 0, workbench = bits & 16 != 0
    let route = NexusDockDestination.resolve(featureHub: feature, auxiliaryTab: aux, quick: quick, dshChat: dsh, workbench:workbench)
    let expected: NexusDockDestination = feature || aux ? .features : (workbench ? .dsh : (dsh ? .dsh : (quick ? .home : .agent)))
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
require(NexusDockKeyboardPolicy.visibility(previous:false,occludesBottom:true,settled:false),"opening keyboard hides dock immediately")
require(NexusDockKeyboardPolicy.visibility(previous:true,occludesBottom:false,settled:false),"prospective hide leaves dock hidden until completion")
require(NexusDockKeyboardPolicy.visibility(previous:true,occludesBottom:true,settled:true),"cancelled gesture keeps dock hidden")
require(!NexusDockKeyboardPolicy.visibility(previous:true,occludesBottom:false,settled:true),"confirmed hide restores dock")
require(!NexusDockKeyboardPolicy.visibility(previous:false,occludesBottom:false,settled:false),"floating keyboard never hides dock by itself")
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
// Drag tests exercise the exact policy invoked by the SwiftUI recognizer.
let rail=CGSize(width:340,height:50)
let spacing=NexusDockDragPolicy.spacing
let slotWidth=NexusDockRailGeometry.slotWidth(rail.width,count:4,spacing:spacing)
let stride=slotWidth+spacing
func center(_ index:Int)->CGPoint {CGPoint(x:CGFloat(index)*stride+slotWidth/2,y:25)}
for index in 0..<4 {
    require(NexusDockDragPolicy.destination(at:center(index),size:rail)==NexusDockDestination.allCases[index],"real touch slot")
}
for index in 0..<3 {
    require(NexusDockDragPolicy.destination(at:CGPoint(x:CGFloat(index)*stride+slotWidth+spacing/2,y:25),size:rail)==nil,"no route in inter-button gap")
}
require(NexusDockDragPolicy.destination(at:CGPoint(x:-1,y:25),size:rail)==nil,"no route in left padding")
require(NexusDockDragPolicy.destination(at:CGPoint(x:340,y:25),size:rail)==nil,"no route in right padding")
require(NexusDockDragPolicy.destination(at:CGPoint(x:20,y:51),size:rail)==nil,"no route outside bottom")
for origin in 0..<4 {
    for destination in 0..<4 where origin != destination {
        let selected=NexusDockDestination.allCases[origin]
        let down=center(origin)
        let delta=destination>origin ? CGFloat(10):CGFloat(-10)
        guard var drag=NexusDockDragPolicy.begin(selection:selected,start:down,current:CGPoint(x:down.x+delta,y:down.y),size:rail) else{fatalError("drag should grab actual selected glass")}
        for frame in 1...20 {
            let fraction=CGFloat(frame)/20
            let point=CGPoint(x:down.x+CGFloat(destination-origin)*stride*fraction,y:25)
            let observed=drag.update(point,railSize:rail)
            require(observed != nil && abs(observed!-(CGFloat(origin)+CGFloat(destination-origin)*fraction))<0.001,"finger movement produces exact fractional position")
            let pose=NexusDockMotionPose.resolve(selection:selected,pressed:nil,animated:true,dragSlot:observed)
            require(abs(pose.slot-observed!)<0.001 && pose.scaleY<1,"same lens follows finger with press deformation")
            let reduced=NexusDockMotionPose.resolve(selection:selected,pressed:nil,animated:false,dragSlot:observed)
            require(abs(reduced.slot-observed!)<0.001 && reduced.scaleX==1 && reduced.scaleY==1,"reduce motion permits direct manipulation but no squash")
        }
        require(drag.release(center(destination),railSize:rail,selection:selected)==NexusDockDestination.allCases[destination],"release commits exact target once")
        require(drag.release(center(destination),railSize:rail,selection:selected)==nil,"repeat release rejected")
    }
}
let start=center(0),move=CGPoint(x:start.x+12,y:25)
require(NexusDockDragPolicy.begin(selection:.home,start:start,current:move,size:rail)==nil,"non-selected start does not grab glass")
require(NexusDockDragPolicy.begin(selection:.agent,start:start,current:CGPoint(x:start.x+3,y:45),size:rail)==nil,"vertical or diagonal drag rejected")
require(NexusDockDragPolicy.begin(selection:.agent,start:CGPoint(x:slotWidth+2,y:25),current:CGPoint(x:stride+14,y:25),size:rail)==nil,"start in gap does not grab glass")
if var drag=NexusDockDragPolicy.begin(selection:.agent,start:start,current:move,size:rail) {
    require(drag.update(CGPoint(x:start.x+stride*1.4,y:25),railSize:rail)!>1.39,"forward follows")
    require(drag.update(CGPoint(x:start.x+stride*0.3,y:25),railSize:rail)!<0.31,"reverse follows without snapping")
    require(drag.release(start,railSize:rail,selection:.agent)==nil,"return to origin cancels")
    require(drag.release(center(2),railSize:rail,selection:.agent)==nil,"cancelled release cannot later commit")
} else {fatalError("expected drag")}
for invalid in [CGPoint(x:slotWidth+2,y:25),CGPoint(x:341,y:25),CGPoint(x:20,y:54)] {
    var drag=NexusDockDragPolicy.begin(selection:.agent,start:start,current:move,size:rail)!
    require(drag.release(invalid,railSize:rail,selection:.agent)==nil,"release in gap/outside cancels")
    require(drag.release(center(2),railSize:rail,selection:.agent)==nil,"invalid release cannot later commit")
}
var left=NexusDockDragPolicy.begin(selection:.agent,start:start,current:move,size:rail)!
require(left.update(CGPoint(x:100,y:100),railSize:rail)==nil,"vertical departure cancels immediately")
require(left.update(center(2),railSize:rail)==nil,"re-entry after vertical cancellation not armed")
require(left.release(center(2),railSize:rail,selection:.agent)==nil,"no route after vertical departure")
var resized=NexusDockDragPolicy.begin(selection:.agent,start:start,current:move,size:rail)!
require(resized.release(center(2),railSize:CGSize(width:400,height:50),selection:.agent)==nil,"rail resize cancels")
var changed=NexusDockDragPolicy.begin(selection:.agent,start:start,current:move,size:rail)!
require(changed.release(center(2),railSize:rail,selection:.home)==nil,"external selected route change cancels")
print("Dock glass contracts: \(checked)/\(checked)")

// Reference 943x2048 screenshot: four centres at 168,370,570,773 and a 138x85 capsule.
let referenceWidth:CGFloat=430
let pixelRatio:CGFloat=943/referenceWidth
let refRail=referenceWidth-60
let refSlot=NexusDockRailGeometry.slotWidth(refRail,count:4,spacing:5)
for (i,target) in [168,370,570,773].enumerated() {
    let center=(30+NexusDockRailGeometry.offset(CGFloat(i),width:refRail,count:4,spacing:5)+refSlot/2)*pixelRatio
    require(abs(center-CGFloat(target))<8,"reference hit centre "+String(i))
}
require(abs(NexusDockRailGeometry.selectionWidth(refSlot,showsLabels:false,accessibility:false)*pixelRatio-138)<4,"reference selection width")
require(abs(NexusDockRailGeometry.selectionHeight(46,showsLabels:false)*pixelRatio-85)<2,"reference selection height")
require(NexusDockRailGeometry.selectionWidth(42,showsLabels:false,accessibility:false)==42,"small rail clamps selection")
require(NexusDockRailGeometry.selectionWidth(88,showsLabels:true,accessibility:true)==88,"accessible labels fit")
print("Dock reference geometries verified")
