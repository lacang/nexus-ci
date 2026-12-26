import Foundation
import SwiftUI
import ImageIO
import CoreGraphics

private final class NexusFullImage:NSObject,@unchecked Sendable {
    let cg:CGImage
    init(_ image:CGImage){self.cg=image}
}
private enum NexusFullImageReader {
    static func read(_ url:URL)async->NexusFullImage? {
        await Task.detached(priority:.userInitiated){
            guard let v=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
                  v.isRegularFile==true,v.isSymbolicLink != true,let n=v.fileSize,(1...24*1024*1024).contains(n),
                  let bytes=try? Data(contentsOf:url),bytes.count==n,
                  let source=NexusImageService.safeImageSource(bytes),
                  let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any],
                  let w=props[kCGImagePropertyPixelWidth as String] as? NSNumber,let h=props[kCGImagePropertyPixelHeight as String] as? NSNumber,
                  let cg=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceShouldCacheImmediately:true,
                    kCGImageSourceThumbnailMaxPixelSize:max(w.intValue,h.intValue)] as CFDictionary) else{return nil}
            return NexusFullImage(cg)
        }.value
    }
}
struct NexusFullImageInspector:View {
    let record:NexusGeneratedImage,url:URL
    @Environment(\.dismiss) private var dismiss
    @State private var bitmap:NexusFullImage?
    @State private var finished=false
    @State private var zoom:CGFloat=1
    @GestureState private var magnification:CGFloat=1
    private var scale:CGFloat{min(4,max(1,zoom*magnification))}
    var body:some View {
        NavigationStack {
            VStack(spacing:10){
                GeometryReader {geo in
                    if let bitmap{
                        let w=CGFloat(bitmap.cg.width),h=CGFloat(bitmap.cg.height),fit=min(geo.size.width/w,geo.size.height/h)
                        ScrollView([.horizontal,.vertical]) {
                            Image(decorative:bitmap.cg,scale:1,orientation:.up).resizable()
                                .frame(width:w*fit*scale,height:h*fit*scale)
                                .frame(minWidth:geo.size.width,minHeight:geo.size.height)
                                .gesture(MagnificationGesture().updating($magnification){v,s,_ in s=v}
                                    .onEnded{v in zoom=min(4,max(1,zoom*v))})
                        }.accessibilityLabel("作品大图，双指缩放或拖动")
                    }else if finished{VStack {Image(systemName:"photo").font(.title);Text("无法安全读取作品");Text("本机文件缺失或超过图像尺寸限制。").font(.caption)}.frame(maxWidth:.infinity,maxHeight:.infinity)}
                    else{ProgressView("在本机读取全分辨率").frame(maxWidth:.infinity,maxHeight:.infinity)}
                }.background(Color.black.opacity(0.09))
                if let bitmap {
                    HStack {
                        Button("适合屏幕"){zoom=1}
                        Slider(value:$zoom,in:1...4).accessibilityLabel("图像缩放比例")
                        Text(String(format:"%.1f×",Double(scale))).font(.caption.monospacedDigit())
                    }.font(.footnote).padding(.horizontal)
                    Text("\(bitmap.cg.width) × \(bitmap.cg.height) 像素"+(record.providerGIFFrames != nil ? " · 动画首帧":" · 本机工作图"))
                        .font(.caption2).foregroundStyle(.secondary)
                    ShareLink(item:url){Label(record.providerGIFFrames != nil ? "分享首帧":"分享工作图",systemImage:"square.and.arrow.up")}
                        .font(.footnote)
                }
            }.navigationTitle(record.templateName)
             .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}}}
             .task(id:url){
                 let image=await NexusFullImageReader.read(url);guard !Task.isCancelled else{return}
                 bitmap=image;finished=true
             }
        }
    }
}
