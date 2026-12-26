import SwiftUI

/// Stable only in memory. Equal duplicates keep distinct occurrences. The
/// at-most-four images are compared on mutation, never each display frame.
struct NexusDraftImageSlot:Identifiable {
    let id:UUID
    let index:Int
    let data:Data
    static func keys(old:[Data],oldKeys:[UUID],new:[Data])->[UUID]{
        var available=Array(old.indices)
        return new.map{image in
            guard let position=available.firstIndex(where:{oldKeys.indices.contains($0) && old[$0]==image}) else{return UUID()}
            return oldKeys[available.remove(at:position)]
        }
    }
}
struct NexusDraftTray<Content:View>:View {
    let count:Int
    let content:()->Content
    init(count:Int,@ViewBuilder content:@escaping ()->Content){self.count=count;self.content=content}
    @Environment(\.accessibilityReduceMotion) private var reduce
    @AppStorage("nexus.reduceMotion") private var localReduce=false
    var body:some View {
        VStack(spacing:0) {
            if count>0 {content().transition(reduce || localReduce ? .identity:.opacity)}
        }
        .animation(reduce || localReduce ? nil:.easeOut(duration:0.17),value:count)
    }
}
struct NexusDraftChip:View {
    let name:String
    let icon:String
    let locked:Bool
    let remove:()->Void
    init(name:String,icon:String,locked:Bool,remove:@escaping ()->Void){self.name=name;self.icon=icon;self.locked=locked;self.remove=remove}
    @Environment(\.accessibilityReduceMotion) private var reduce
    @AppStorage("nexus.reduceMotion") private var localReduce=false
    var body:some View {
        Button(action:remove) {
            HStack(spacing:NexusSpace.xxs){
                Image(systemName:icon).accessibilityHidden(true)
                Text(name).lineLimit(1)
                Image(systemName:"xmark.circle.fill").accessibilityHidden(true)
            }
            .font(NexusFont.caption).padding(.horizontal,NexusSpace.sm)
            .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            .nexusControlGlass(radius:NexusRadius.sm,interactive:false)
        }
        .buttonStyle(NexusPressStyle()).disabled(locked)
        .accessibilityLabel("移除待发附件："+name)
        .transition(reduce || localReduce ? .identity:.opacity.combined(with:.scale(scale:0.96)))
    }
}
