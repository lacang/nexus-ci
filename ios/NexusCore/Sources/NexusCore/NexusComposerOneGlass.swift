import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Exactly three stable children: attachment control, text/input preview, right actions.
/// The Layout changes placement, never switches the TextField into a different
/// view hierarchy when its text wraps, preserving focus, selection and IME composition.
struct NexusComposerLayout:Layout {
    let expanded:Bool
    var spacing:CGFloat=6
    struct Cache {}
    func makeCache(subviews:Subviews)->Cache{Cache()}
    private struct Measure {let width, height,leftWidth,leftHeight,rightWidth,rightHeight,textWidth,textHeight,rowHeight:CGFloat}
    private func measure(_ proposal:ProposedViewSize,_ views:Subviews)->Measure{
        guard views.count==3 else{return Measure(width:0,height:0,leftWidth:0,leftHeight:0,rightWidth:0,rightHeight:0,textWidth:0,textHeight:0,rowHeight:0)}
        let left=views[0].sizeThatFits(.unspecified),right=views[2].sizeThatFits(.unspecified)
        let fallback=left.width+right.width+240+spacing*2
        let proposed=proposal.width ?? fallback
        let width=max(100,proposed.isFinite ? proposed:fallback)
        let rightWidth=max(0,min(right.width,width-44)),leftWidth=max(0,min(left.width,width-44))
        if expanded {
            let text=views[1].sizeThatFits(ProposedViewSize(width:width,height:nil))
            let textHeight=max(46,text.height),row=max(44,left.height,right.height)
            return Measure(width:width,height:textHeight+spacing+row,leftWidth:leftWidth,leftHeight:left.height,rightWidth:rightWidth,rightHeight:right.height,textWidth:width,textHeight:textHeight,rowHeight:row)
        }
        let available=max(40,width-leftWidth-rightWidth-spacing*2)
        let text=views[1].sizeThatFits(ProposedViewSize(width:available,height:nil))
        let row=max(48,left.height,right.height,text.height)
        return Measure(width:width,height:row,leftWidth:leftWidth,leftHeight:left.height,rightWidth:rightWidth,rightHeight:right.height,textWidth:available,textHeight:text.height,rowHeight:row)
    }
    func sizeThatFits(proposal:ProposedViewSize,subviews:Subviews,cache:inout Cache)->CGSize{
        let m=measure(proposal,subviews);return CGSize(width:m.width,height:m.height)
    }
    func placeSubviews(in bounds:CGRect,proposal:ProposedViewSize,subviews:Subviews,cache:inout Cache){
        guard subviews.count==3 else{return}
        let m=measure(ProposedViewSize(width:bounds.width,height:bounds.height),subviews)
        if expanded{
            subviews[1].place(at:CGPoint(x:bounds.minX,y:bounds.minY),anchor:.topLeading,
                             proposal:ProposedViewSize(width:m.textWidth,height:m.textHeight))
            let y=bounds.minY+m.textHeight+spacing
            subviews[0].place(at:CGPoint(x:bounds.minX,y:y+(m.rowHeight-m.leftHeight)/2),anchor:.topLeading,
                             proposal:ProposedViewSize(width:m.leftWidth,height:m.leftHeight))
            subviews[2].place(at:CGPoint(x:bounds.maxX-m.rightWidth,y:y+(m.rowHeight-m.rightHeight)/2),anchor:.topLeading,
                             proposal:ProposedViewSize(width:m.rightWidth,height:m.rightHeight))
        }else{
            subviews[0].place(at:CGPoint(x:bounds.minX,y:bounds.minY+(m.rowHeight-m.leftHeight)/2),anchor:.topLeading,
                             proposal:ProposedViewSize(width:m.leftWidth,height:m.leftHeight))
            subviews[1].place(at:CGPoint(x:bounds.minX+m.leftWidth+spacing,y:bounds.minY+(m.rowHeight-m.textHeight)/2),anchor:.topLeading,
                             proposal:ProposedViewSize(width:m.textWidth,height:m.textHeight))
            subviews[2].place(at:CGPoint(x:bounds.maxX-m.rightWidth,y:bounds.minY+(m.rowHeight-m.rightHeight)/2),anchor:.topLeading,
                             proposal:ProposedViewSize(width:m.rightWidth,height:m.rightHeight))
        }
    }
}
/// Only one real optical material behind the composer. The system safe-area
/// inset still owns keyboard height; this notification flag adjusts horizontal
/// margins, never manually moves the composer or ignores keyboard safe area.
struct NexusComposerOneGlass<Content:View>:View {
    let expanded:Bool
    let fallbackInset:CGFloat
    let content:Content
    @Environment(\.nexusChatGeometry) private var geometry
    @State private var keyboardShown=false
    init(expanded:Bool,fallbackInset:CGFloat,@ViewBuilder content:()->Content){
        self.expanded=expanded;self.fallbackInset=fallbackInset;self.content=content()
    }
    var body:some View {
        content.padding(.horizontal,6).padding(.vertical,expanded ? 7:2)
            .nexusControlGlass(radius:expanded ? 22:29,interactive:false)
            .padding(.horizontal,geometry?.composerInset(keyboard:keyboardShown) ?? fallbackInset)
            .padding(.vertical,6)
            #if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for:UIResponder.keyboardWillShowNotification)){_ in keyboardShown=true}
            .onReceive(NotificationCenter.default.publisher(for:UIResponder.keyboardWillHideNotification)){_ in keyboardShown=false}
            #endif
    }
}
