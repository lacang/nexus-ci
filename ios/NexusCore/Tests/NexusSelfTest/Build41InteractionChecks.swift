import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import NexusCore

/// Executes the same pure Swift models called by both live UI paths.
/// Geometry/analytic motion contracts, not device rendering or touch delivery.
func runBuild41InteractionChecks(_ check:(Bool,String)->Void) {
    let rail=CGSize(width:340,height:50)
    let count=NexusDockDestination.allCases.count
    let spacing=NexusDockDragPolicy.spacing
    let width=NexusDockRailGeometry.slotWidth(rail.width,count:count,spacing:spacing)
    let stride=width+spacing
    func center(_ index:Int)->CGPoint{CGPoint(x:CGFloat(index)*stride+width/2,y:25)}
    var trackingOK=true, releasesOK=true
    for origin in 0..<count {
        let selected=NexusDockDestination.allCases[origin]
        for target in 0..<count where target != origin {
            let finger=center(origin)
            let direction=target>origin ? CGFloat(10):CGFloat(-10)
            guard var drag=NexusDockDragPolicy.begin(selection:selected,start:finger,current:CGPoint(x:finger.x+direction,y:finger.y),size:rail) else {
                trackingOK=false;releasesOK=false;continue
            }
            for frame in 1...20 {
                let progress=CGFloat(frame)/20
                let position=CGFloat(origin)+CGFloat(target-origin)*progress
                let point=CGPoint(x:finger.x+CGFloat(target-origin)*stride*progress,y:25)
                let value=drag.update(point,railSize:rail)
                guard let value else{trackingOK=false;continue}
                let pose=NexusDockMotionPose.resolve(selection:selected,pressed:nil,animated:true,dragSlot:value)
                let reduced=NexusDockMotionPose.resolve(selection:selected,pressed:nil,animated:false,dragSlot:value)
                trackingOK=trackingOK && abs(value-position)<0.001 && abs(pose.slot-position)<0.001 &&
                    pose.scaleY<1 && reduced.slot==pose.slot && reduced.scaleX==1 && reduced.scaleY==1
            }
            let first=drag.release(center(target),railSize:rail,selection:selected)
            let repeatRelease=drag.release(center(target),railSize:rail,selection:selected)
            releasesOK=releasesOK && first==NexusDockDestination.allCases[target] && repeatRelease==nil
        }
    }
    check(trackingOK,"Dock all directed transitions and intermediate fractional positions; Reduce Motion")
    check(releasesOK,"Dock exact destination and one release only")
    let start=center(0),move=CGPoint(x:start.x+12,y:25)
    check(NexusDockDragPolicy.begin(selection:.home,start:start,current:move,size:rail)==nil,"Dock cannot grab unselected glass")
    check(NexusDockDragPolicy.begin(selection:.agent,start:start,current:CGPoint(x:start.x+2,y:45),size:rail)==nil,"Dock vertical gesture not armed")
    for invalid in [CGPoint(x:width+2,y:25),CGPoint(x:341,y:25),CGPoint(x:20,y:54),start] {
        var drag=NexusDockDragPolicy.begin(selection:.agent,start:start,current:move,size:rail)
        let first=drag?.release(invalid,railSize:rail,selection:.agent)
        let second=drag?.release(center(2),railSize:rail,selection:.agent)
        check(first==nil && second==nil,"Dock gap/outside/origin release cancels permanently")
    }
    if var drag=NexusDockDragPolicy.begin(selection:.agent,start:start,current:move,size:rail) {
        let forward=drag.update(CGPoint(x:start.x+stride*1.4,y:25),railSize:rail)
        let reversed=drag.update(CGPoint(x:start.x+stride*0.3,y:25),railSize:rail)
        check((forward ?? 0)>1.39 && (reversed ?? 2)<0.31,"Dock reverse move follows finger continuously")
        let left=drag.update(CGPoint(x:100,y:100),railSize:rail)
        let reentered=drag.update(center(2),railSize:rail)
        let released=drag.release(center(2),railSize:rail,selection:.agent)
        check(left==nil && reentered==nil && released==nil,"Dock vertical departure never re-arms")
    } else {check(false,"Dock drag fixture")}
    var resized=NexusDockDragPolicy.begin(selection:.agent,start:start,current:move,size:rail)
    check(resized?.release(center(2),railSize:CGSize(width:400,height:50),selection:.agent)==nil,"Dock changed layout cancels")
    var changed=NexusDockDragPolicy.begin(selection:.agent,start:start,current:move,size:rail)
    check(changed?.release(center(2),railSize:rail,selection:.home)==nil,"Dock changed selected route cancels")

    check(NexusDockDestination.allCases == [.agent,.home,.dsh,.features],"Dot, short chat, native Agent workspace, More fixed order")
    check(NexusDockDestination.resolve(featureHub:false,auxiliaryTab:false,quick:false,dshChat:false,workbench:true) == .dsh,"Sidebar and dock select the same native Agent workspace")
    check(NexusDockMotionPose.resolve(selection:.agent,pressed:nil,animated:true,dragSlot:0.5,dragStretch:0.2).scaleX > NexusDockMotionPose.resolve(selection:.agent,pressed:nil,animated:true,dragSlot:0.5,dragStretch:0).scaleX,"Fast drag stretches glass")
    check(NexusDictationTranscript.join(["第一段","第二段","你懂吧"])=="第一段第二段你懂吧","Dictation retains earlier completed phrases")
    check(NexusDictationTranscript.join(["speech","recognition"])=="speech recognition","Dictation preserves English word boundaries")
    check(NexusQuickTitle.make("请帮我确认 AppleCare 真伪。另一个问题")=="确认 AppleCare 真伪","Short chat title uses initial meaningful topic")
    var flow=NexusFluidDrive()
    flow.update(target:1,running:true,at:100)
    let initial=flow.sample(at:100),soon=flow.sample(at:100.016)
    check(abs(initial.energy)<1e-9 && soon.energy>0 && soon.energy<0.12 && soon.phase>initial.phase,"Fluid envelope rises without step")
    flow.update(target:0,running:true,at:100.016)
    let changedTarget=flow.sample(at:100.016)
    check(abs(changedTarget.energy-soon.energy)<1e-9 && abs(changedTarget.phase-soon.phase)<1e-9,"Fluid new meter does not jump phase or envelope")
    let decayed=flow.sample(at:103.016)
    check(decayed.energy<0.005 && decayed.phase>soon.phase,"Fluid quiet energy decays while phase continues")
    flow.update(target:0,running:false,at:104)
    let paused=flow.sample(at:104),future=flow.sample(at:110)
    check(abs(paused.phase-future.phase)<1e-9 && abs(paused.energy-future.energy)<1e-9,"Fluid pause freezes field")
    flow.update(target:1,running:true,at:103)
    check(abs(flow.sample(at:120).phase-paused.phase)<1e-9,"Fluid stale clock cannot resume motion")
    var safeGrid=true,validTriangles=true
    func area(_ a:NexusFluidField.Vertex,_ b:NexusFluidField.Vertex,_ c:NexusFluidField.Vertex)->Double{
        (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x)
    }
    for frame in 0..<120 { for energy in [0.0,0.5,1.0] {
        let grid=NexusFluidField.mesh(.init(phase:Double(frame)*0.173,energy:energy))
        let n=NexusFluidField.side
        guard grid.count==n*n else{safeGrid=false;continue}
        for index in grid.indices {
            let vertex=grid[index]
            safeGrid=safeGrid && vertex.x.isFinite && vertex.y.isFinite && vertex.pigment.isFinite &&
                (-1e-10...1.0000000001).contains(vertex.x) && (-1e-10...1.0000000001).contains(vertex.y) && (0.10...0.93).contains(vertex.pigment)
            if index%n==0 || index%n==n-1 || index/n==0 || index/n==n-1 {
                safeGrid=safeGrid && abs(vertex.x-Double(index%n)/Double(n-1))<1e-9 && abs(vertex.y-Double(index/n)/Double(n-1))<1e-9
            }
        }
        for y in 0..<(n-1) {for x in 0..<(n-1) {
            let i=y*n+x
            validTriangles=validTriangles && area(grid[i],grid[i+1],grid[i+n])>0.005 &&
                area(grid[i+1],grid[i+n+1],grid[i+n])>0.005
        }}
    }}
    check(safeGrid,"Fluid actual mesh geometry and pigment remain bounded, with fixed edges")
    check(validTriangles,"Fluid actual mesh cells do not cross at sampled phases")
    check(VoiceTaskIntent.draft("请交给后台：整理合成材料")=="整理合成材料","Voice explicit task proposes text only")
    check(VoiceTaskIntent.draft("帮我查一下资料") != nil,"Voice direct task has a proposal")
    check(VoiceTaskIntent.draft("不要帮我查一下资料")==nil && VoiceTaskIntent.draft("如果帮我查一下资料")==nil && VoiceTaskIntent.draft("你会不会查资料")==nil,"Voice negatives, conditions and capability questions not tasks")
    check(VoiceTaskIntent.confirmation("确认后台任务。") == .confirm && VoiceTaskIntent.confirmation("取消后台任务") == .cancel && VoiceTaskIntent.draft("确认后台任务")==nil,"Voice exact confirmation/cancel distinct from a draft")
}
