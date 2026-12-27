import SwiftUI
@main enum NexusVisualThemeCheck {
    static func main(){
        precondition(NexusThemePalette.presets.count==31)
        precondition(Set(NexusThemePalette.presets.map(\.id)).count==31)
        let colors=NexusThemePalette.presets.compactMap(\.hex)+NexusThemePalette.dotPigments
        for c in colors{
            for dark in [false,true]{
                let background:UInt32=dark ? 0x2C2C2E:0xF1F1F1
                precondition(NexusThemePalette.contrast(NexusThemePalette.control(c,dark:dark),background)>=4.5)
                let bubble=NexusThemePalette.bubble(c,dark:dark)
                precondition(NexusThemePalette.contrast(bubble.fill,bubble.text)>=4.5)
            }
        }
        let m=NexusChatGeometry(width:393)
        precondition(m.controlDiameter>=44)
        precondition(abs(m.contentInset-393*39/707)<0.05)
        precondition(abs(m.bubbleMaximum(assistant:false)-393*512/707)<0.05)
        precondition(m.headerClearance>m.avatarDiameter+m.nameHeight)
        for width in [CGFloat(320),393,430,768]{
            let g=NexusChatGeometry(width:width,accessibility:true)
            precondition(g.controlDiameter>=44 && g.bubbleMaximum(assistant:true)<=width-2*g.contentInset+0.1)
        }
        print("theme contrast and chat geometry contracts passed")
    }
}
