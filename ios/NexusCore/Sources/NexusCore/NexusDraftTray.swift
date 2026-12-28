import SwiftUI
import ImageIO

/// Stable only in memory. Equal duplicates keep distinct occurrences. The
/// images are compared on mutation, never each display frame.
struct NexusDraftImageSlot:Identifiable {
    let id:UUID
    let index:Int
    let data:Data
    static func keys(old:[Data],oldKeys:[UUID],new:[Data])->[UUID]{
        if oldKeys.count==old.count,new.count>=old.count,new.starts(with:old) {
            return oldKeys+new.dropFirst(old.count).map{_ in UUID()}
        }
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
            .background(Color.chatFill,in:RoundedRectangle(cornerRadius:NexusRadius.sm))
        }
        .buttonStyle(NexusPressStyle()).disabled(locked)
        .accessibilityLabel("移除待发附件："+name)
        .transition(reduce || localReduce ? .identity:.opacity.combined(with:.scale(scale:0.96)))
    }
}

/** A lazily mounted, bounded thumbnail. The full original is never decoded
    at display resolution and no uploaded image bytes are modified by preview. */
struct NexusDraftImagePreview:View {
    let data:Data
    let name:String
    let locked:Bool
    let remove:()->Void
    @State private var thumbnail:CGImage?
    var body:some View {
        ZStack(alignment:.topTrailing) {
            ZStack {
                RoundedRectangle(cornerRadius:12).fill(Color.chatFill)
                if let thumbnail {
                    Image(decorative:thumbnail,scale:1,orientation:.up).resizable().scaledToFill()
                }else{Image(systemName:"photo").foregroundStyle(.secondary)}
            }.frame(width:76,height:76).clipShape(RoundedRectangle(cornerRadius:12))
            Button(action:remove) {
                Image(systemName:"xmark.circle.fill").font(.system(size:21,weight:.medium))
                    .symbolRenderingMode(.palette).foregroundStyle(Color.white,Color.black.opacity(0.72))
                    .frame(width:44,height:44).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(locked)
             .accessibilityLabel("移除待发图片："+name)
        }.frame(width:76,height:76)
         .accessibilityElement(children:.contain)
         .task(id:data) {
            thumbnail=nil
            let bytes=data
            let image=await Task.detached(priority:.utility) {
                guard let source=CGImageSourceCreateWithData(bytes as CFData,[kCGImageSourceShouldCache:false] as CFDictionary) else{return nil as CGImage?}
                let options=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:192,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceShouldCacheImmediately:true] as CFDictionary
                return CGImageSourceCreateThumbnailAtIndex(source,0,options)
            }.value
            guard !Task.isCancelled else{return}
            thumbnail=image
        }
    }
}

enum NexusDraftFileRead {
    nonisolated static func read(_ url:URL,limit:Int)->Data? {
        let scoped=url.startAccessingSecurityScopedResource()
        defer{if scoped {url.stopAccessingSecurityScopedResource()}}
        guard let values=try? url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey]),
              values.isRegularFile==true,let size=values.fileSize,(1...limit).contains(size),
              let handle=try? FileHandle(forReadingFrom:url) else{return nil}
        defer{try? handle.close()}
        var data=Data()
        do {
            while data.count<=limit {
                let part=try handle.read(upToCount:min(64*1024,limit+1-data.count)) ?? Data()
                if part.isEmpty{break};data.append(part)
            }
        }catch{return nil}
        return data.count==size && data.count<=limit ? data:nil
    }
}
