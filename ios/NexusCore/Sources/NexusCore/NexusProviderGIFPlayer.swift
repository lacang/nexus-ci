#if canImport(ImageIO)
import SwiftUI
import ImageIO

/// Explicit, offline playback. Opening a history grid does not decode every animation.
struct NexusProviderGIFPreviewButton:View {
    let url:URL
    @State private var showing=false
    var body:some View {
        Button("查看动态 GIF"){showing=true}
            .sheet(isPresented:$showing){NexusProviderGIFPlayer(url:url)}
    }
}

struct NexusProviderGIFPlayer:View {
    struct Clip: @unchecked Sendable {
        // CGImage is immutable, array is created off-main then handed to SwiftUI once.
        let frames:[CGImage], ends:[Double],duration:Double
        static func read(_ url:URL) throws -> Clip {
            guard url.isFileURL,let props=try? url.resourceValues(forKeys:[.fileSizeKey,.isSymbolicLinkKey,.isRegularFileKey]),
                  props.isRegularFile==true,props.isSymbolicLink != true,let n=props.fileSize,n<=8*1024*1024 else{throw NexusImageRequestError.invalidImage}
            return try read(try Data(contentsOf:url,options:.mappedIfSafe))
        }
        static func read(_ data:Data) throws -> Clip {
            guard let asset=NexusProviderGIF.validated(data),
                  let src=CGImageSourceCreateWithData(asset.bytes as CFData,[kCGImageSourceShouldCache:false] as CFDictionary),
                  CGImageSourceGetCount(src)==asset.frameCount else{throw NexusImageRequestError.invalidImage}
            var frames=[CGImage](),ends=[Double](),elapsed=0.0
            for i in 0..<asset.frameCount {
                try Task.checkCancellation()
                // At most 48 thumbnails, not full-size RGBA video frames.
                guard let frame=CGImageSourceCreateThumbnailAtIndex(src,i,[
                    kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceThumbnailMaxPixelSize:320,kCGImageSourceShouldCacheImmediately:true
                ] as CFDictionary) else{throw NexusImageRequestError.invalidImage}
                let d=CGImageSourceCopyPropertiesAtIndex(src,i,nil) as? [String:Any]
                let gif=d?[kCGImagePropertyGIFDictionary as String] as? [String:Any]
                let delay=(gif?[kCGImagePropertyGIFUnclampedDelayTime as String] as? NSNumber)?.doubleValue ??
                    (gif?[kCGImagePropertyGIFDelayTime as String] as? NSNumber)?.doubleValue ?? 0.1
                // Clamp preview refresh only; the saved GIF retains the supplier's actual delays.
                elapsed += delay.isFinite ? min(10,max(0.04,delay)):0.1
                ends.append(elapsed);frames.append(frame)
            }
            return Clip(frames:frames,ends:ends,duration:elapsed)
        }
        func index(_ seconds:Double)->Int {
            let t=max(0,seconds).truncatingRemainder(dividingBy:duration)
            return ends.firstIndex(where:{t<$0}) ?? frames.count-1
        }
    }
    private let url:URL?
    private let memory:Data?
    private let sourceID:String
    init(url:URL){self.url=url;self.memory=nil;self.sourceID=url.absoluteString}
    init(verifiedBytes:Data,assetID:String){self.url=nil;self.memory=verifiedBytes;self.sourceID=assetID}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var clip:Clip?
    @State private var anchor:TimeInterval?
    @State private var offset=0.0
    @State private var error=false
    var body:some View {
        NavigationStack {
            VStack(spacing:16) {
                if let clip {
                    TimelineView(.animation(minimumInterval:1/25,paused:anchor==nil || phase != .active)){_ in
                        let now=ProcessInfo.processInfo.systemUptime
                        let i=clip.index(offset+(anchor.map{max(0,now-$0)} ?? 0))
                        Image(decorative:clip.frames[i],scale:1)
                            .resizable().interpolation(.high).scaledToFit()
                            .accessibilityHidden(true)
                    }
                    HStack {
                        Button(anchor==nil ? "播放":"暂停"){
                            if anchor==nil {anchor=ProcessInfo.processInfo.systemUptime}else{pause()}
                        }
                        Button("上一帧"){step(-1,clip)};Button("下一帧"){step(1,clip)}
                    }.buttonStyle(.bordered)
                    Text("共 \(clip.frames.count) 帧 · 循环预览").font(.footnote)
                } else if error {Text("此动态文件无法安全预览，原文件仍保留。")}
                else {ProgressView("读取本机动画…")}
            }
            .padding().navigationTitle(memory == nil ? "供应商 GIF" : "工程 GIF")
            .toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
        }
        .task(id:sourceID){
            error=false;clip=nil;offset=0;anchor=nil
            let file=url, buffer=memory
            let worker=Task.detached(priority:.userInitiated){
                if let buffer {return try Clip.read(buffer)}
                if let file {return try Clip.read(file)}
                throw NexusImageRequestError.invalidImage
            }
            do {
                let value=try await withTaskCancellationHandler(operation:{try await worker.value},onCancel:{worker.cancel()})
                try Task.checkCancellation();clip=value
                if memory == nil && !reduced && phase == .active {anchor=ProcessInfo.processInfo.systemUptime}
            } catch {if !Task.isCancelled {self.error=true}}
        }
        .onChange(of:phase){v in if v != .active {pause()}}
        .onChange(of:reduced){v in if v {pause()}}
        .onDisappear{pause()}
    }
    private func pause() {
        if let anchor {offset+=max(0,ProcessInfo.processInfo.systemUptime-anchor)}
        anchor=nil
    }
    private func step(_ direction:Int,_ clip:Clip) {
        pause()
        let next=(clip.index(offset)+direction+clip.frames.count)%clip.frames.count
        offset=next==0 ? 0:clip.ends[next-1]
    }
}
#endif
