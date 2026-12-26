import Foundation
import SwiftUI
import ImageIO
import CoreGraphics

enum NexusPreviewRequest:Hashable,Sendable {
    case template(String)
    case file(URL)
}

/// Stable IDs address a cell, independent of the current ordering/filtering of templates.
struct NexusAtlasCell:Equatable {
    let sheet:Int,index:Int
    init?(_ id:String){
        let u=Array(id.utf8)
        guard u.count==5,u[2]==45,[0,1,3,4].allSatisfy({(48...57).contains(u[$0])}) else{return nil}
        let group=Int(u[0]-48)*10+Int(u[1]-48),slot=Int(u[3]-48)*10+Int(u[4]-48)
        guard group<=12,slot<10,group != 12 || slot<8 else{return nil}
        let absolute=group*10+slot
        sheet=absolute/20;index=absolute%20
    }
    var crop:CGRect{CGRect(x:index%4*240+7,y:index/4*240+8,width:226,height:224)}
}

/// Immutable CoreGraphics image crossing from the decoder actor into a view.
private final class NexusThumbBox:NSObject,@unchecked Sendable {
    let image:CGImage
    init(_ image:CGImage){self.image=image}
}
private actor NexusThumbDecoder {
    static let shared=NexusThumbDecoder()
    private let thumbs=NSCache<NSString,NexusThumbBox>()
    private let atlases=NSCache<NSString,NexusThumbBox>()
    init(){
        thumbs.countLimit=128;thumbs.totalCostLimit=24*1024*1024
        atlases.countLimit=2;atlases.totalCostLimit=10*1024*1024
    }
    private func keep(_ cg:CGImage,_ key:NSString,_ cache:NSCache<NSString,NexusThumbBox>)->NexusThumbBox {
        let box=NexusThumbBox(cg);cache.setObject(box,forKey:key,cost:cg.bytesPerRow*cg.height);return box
    }
    func load(_ request:NexusPreviewRequest)->NexusThumbBox? {
        guard !Task.isCancelled else{return nil}
        switch request {
        case .template(let id):
            guard let cell=NexusAtlasCell(id) else{return nil}
            let key=("t:"+id) as NSString
            if let hit=thumbs.object(forKey:key){return hit}
            let name="atlas"+String(cell.sheet),akey=name as NSString
            let master:CGImage
            if let old=atlases.object(forKey:akey){master=old.image}
            else{
                guard let url=Bundle.main.url(forResource:name,withExtension:"jpg"),
                      let source=CGImageSourceCreateWithURL(url as CFURL,nil),
                      let cg=CGImageSourceCreateImageAtIndex(source,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary),
                      cg.width==960,cg.height==1200 else{return nil}
                master=keep(cg,akey,atlases).image
            }
            guard !Task.isCancelled,let tile=master.cropping(to:cell.crop),
                  let ctx=CGContext(data:nil,width:tile.width,height:tile.height,bitsPerComponent:8,bytesPerRow:tile.width*4,
                     space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return nil}
            // A raw crop can retain the entire source provider; copy pixels into a bounded independent tile.
            ctx.draw(tile,in:CGRect(x:0,y:0,width:tile.width,height:tile.height))
            guard let copy=ctx.makeImage(),!Task.isCancelled else{return nil}
            return keep(copy,key,thumbs)
        case .file(let url):
            guard url.isFileURL,let v=try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.contentModificationDateKey]),
                  v.isRegularFile==true,let size=v.fileSize,size>0 else{return nil}
            let modified: TimeInterval = v.contentModificationDate?.timeIntervalSince1970 ?? 0
            let key = "f:\(url.path)#\(size)#\(modified)" as NSString
            if let hit=thumbs.object(forKey:key){return hit}
            guard let src=CGImageSourceCreateWithURL(url as CFURL,[kCGImageSourceShouldCache:false] as CFDictionary),
                  let cg=CGImageSourceCreateThumbnailAtIndex(src,0,[
                     kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,
                     kCGImageSourceShouldCacheImmediately:true,kCGImageSourceThumbnailMaxPixelSize:540] as CFDictionary),!Task.isCancelled else{return nil}
            return keep(cg,key,thumbs)
        }
    }
}
struct NexusPreviewImage:View {
    let request:NexusPreviewRequest
    let fit:Bool
    let empty:String
    @State private var box:NexusThumbBox?
    @State private var resolved:NexusPreviewRequest?
    var body:some View {
        Color.chatFill.overlay {
            if resolved==request,let box {
                let image=Image(decorative:box.image,scale:1,orientation:.up).resizable()
                if fit {image.scaledToFit()}else{image.scaledToFill()}
            }else if resolved==request {Text(empty).font(.caption).foregroundStyle(.secondary)}
        }.clipped().task(id:request) {
            let target=request
            let loaded=await NexusThumbDecoder.shared.load(target)
            guard !Task.isCancelled else{return}
            box=loaded;resolved=target
        }
    }
}
