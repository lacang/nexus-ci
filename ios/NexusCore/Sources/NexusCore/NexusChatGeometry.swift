import SwiftUI
import Foundation

/// Proportions measured from the user's 707×1536 screenshot. Layout is
/// width-relative, with accessibly sized controls and bounded tablet scaling.
struct NexusChatGeometry:Equatable {
    let width:CGFloat
    let accessibility:Bool
    init(width:CGFloat,accessibility:Bool=false){self.width=max(220,width.isFinite ? width:393);self.accessibility=accessibility}
    private var scale:CGFloat {min(0.71,max(0.46,width/707))}
     var contentInset:CGFloat{max(16,min(40,width*39/707))}
    var messageGap:CGFloat{(accessibility ? 20:25)*scale}
    var headerInset:CGFloat{max(12,min(28,width*31/707))}
    var controlDiameter:CGFloat{max(44,72*scale)}
    var avatarDiameter:CGFloat{max(43,78*scale)}
    var nameMinimumWidth:CGFloat{max(56,96*scale)}
    var nameHeight:CGFloat{max(33,58*scale)}
    var headerClearance:CGFloat{avatarDiameter+nameHeight+max(12,19*scale)+(accessibility ? 14:0)}
    var bubbleRadius:CGFloat{max(18,38*scale)}
    var bubblePaddingX:CGFloat{max(13,26*scale)}
    var bubblePaddingY:CGFloat{max(11,20*scale)}
    var bodyLineSpacing:CGFloat{accessibility ? 6:max(2,4*scale)}
    func bubbleMaximum(assistant:Bool)->CGFloat {
        let total=width-2*contentInset
        if accessibility{return max(120,total)}
        let measured=assistant ? 527.0:512.0
        return max(120,min(total,min(600,width*measured/707)))
    }
    func composerInset(keyboard:Bool)->CGFloat{max(9,min(26,width*(keyboard ? 18:38)/707))}
}
private struct NexusChatGeometryKey:EnvironmentKey {static let defaultValue:NexusChatGeometry?=nil}
extension EnvironmentValues {
    var nexusChatGeometry:NexusChatGeometry?{
        get{self[NexusChatGeometryKey.self]}
        set{self[NexusChatGeometryKey.self]=newValue}
    }
}
extension View {
    /// Live content below is sampled by system material. The alpha mask only
    /// controls how the optical blur fades; it never paints a theme-color image.
    func nexusDotMessageSurface(user:Bool,geometry:NexusChatGeometry)->some View{
        self.padding(.horizontal,geometry.bubblePaddingX).padding(.vertical,geometry.bubblePaddingY)
            .background(user ? Color.nexusUserBubble:Color.nexusAssistantBubble,
                        in:RoundedRectangle(cornerRadius:geometry.bubbleRadius,style:.continuous))
            .frame(maxWidth:geometry.bubbleMaximum(assistant:!user),alignment:user ? .trailing:.leading)
    }
}
struct NexusChatTopMaterial:View {
    let height:CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduced
    @AppStorage("nexus.glassIntensity") private var intensity=1
    var body:some View{
        Group{
            if reduced || intensity==0{
                Rectangle().fill(Color.chatPaper)
            }else{
                Group{
                    if intensity==2 {Rectangle().fill(.ultraThinMaterial)}
                    else{Rectangle().fill(.thinMaterial)}
                }.mask(LinearGradient(stops:[.init(color:.black,location:0),.init(color:.black,location:0.62),.init(color:.black.opacity(0.55),location:0.84),.init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom))
            }
        }
        .frame(height:height)
        .ignoresSafeArea(edges:.top)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Independent controls and centered fixed geometry; header does not own scrolling.
struct NexusDotFloatingHeader<Leading:View,Avatar:View,Name:View,Trailing:View>:View {
    let geometry:NexusChatGeometry
    let leading:Leading
    let avatar:Avatar
    let name:Name
    let trailing:Trailing
    init(geometry:NexusChatGeometry,@ViewBuilder leading:()->Leading,@ViewBuilder avatar:()->Avatar,
         @ViewBuilder name:()->Name,@ViewBuilder trailing:()->Trailing){
        self.geometry=geometry;self.leading=leading();self.avatar=avatar();self.name=name();self.trailing=trailing()
    }
    var body:some View{
        ZStack(alignment:.top){
            NexusChatTopMaterial(height:geometry.headerClearance)
            HStack(alignment:.top){
                leading.frame(width:geometry.controlDiameter,height:geometry.controlDiameter)
                    .nexusControlGlass(radius:geometry.controlDiameter/2)
                Spacer(minLength:0)
                trailing.frame(width:geometry.controlDiameter,height:geometry.controlDiameter)
                    .nexusControlGlass(radius:geometry.controlDiameter/2)
            }.padding(.horizontal,geometry.headerInset).padding(.top,4)
            VStack(spacing:1){
                avatar.frame(width:geometry.avatarDiameter,height:geometry.avatarDiameter)
                name.padding(.horizontal,9).frame(minWidth:geometry.nameMinimumWidth,minHeight:geometry.nameHeight).nexusControlGlass(radius:geometry.nameHeight/2)
            }.padding(.top,5)
        }.frame(height:geometry.headerClearance,alignment:.top)
            .buttonStyle(NexusPressStyle())
    }
}
