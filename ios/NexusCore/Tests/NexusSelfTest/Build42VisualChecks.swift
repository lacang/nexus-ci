import SwiftUI
@testable import NexusCore

func runBuild42VisualChecks(_ check:(Bool,String)->Void) {
        check(NexusThemePalette.presets.count==31,"theme 31 presets")
        check(Set(NexusThemePalette.presets.map(\.id)).count==31,"theme unique preset identifiers")
        let colors=NexusThemePalette.presets.compactMap(\.hex)+NexusThemePalette.dotPigments
        for c in colors{
            for dark in [false,true]{
                let background:UInt32=dark ? 0x2C2C2E:0xF1F1F1
                let buttonColor=NexusThemePalette.control(c,dark:dark)
                let controlContrast=NexusThemePalette.contrast(buttonColor,background)
                check(controlContrast>=4.5,"theme control contrast \(c) dark=\(dark)")
                let bubble=NexusThemePalette.bubble(c,dark:dark)
                let bubbleContrast=NexusThemePalette.contrast(bubble.fill,bubble.text)
                check(bubbleContrast>=4.5,"theme bubble contrast \(c) dark=\(dark)")
            }
        }
        let m=NexusChatGeometry(width:393)
        check(m.controlDiameter>=44,"chat header controls hittable")
        let expectedInset:CGFloat=393*39/707
        check(abs(m.contentInset-expectedInset)<0.05,"chat measured content inset")
        let expectedWidth:CGFloat=393*512/707
        check(abs(m.bubbleMaximum(assistant:false)-expectedWidth)<0.05,"chat measured user bubble width")
        check(m.headerClearance>m.avatarDiameter+m.nameHeight,"chat floating header clearance")
        for width in [CGFloat(320),393,430,768]{
            let g=NexusChatGeometry(width:width,accessibility:true)
            let maxWidth:CGFloat=width-2*g.contentInset+0.1
            let allowed:Bool=g.bubbleMaximum(assistant:true)<=maxWidth
            check(g.controlDiameter>=44 && allowed,"chat accessible bubble geometry \(width)")
        }
}
