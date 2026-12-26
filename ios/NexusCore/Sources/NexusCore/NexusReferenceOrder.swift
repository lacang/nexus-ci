import Foundation

enum NexusReferenceOrder {
    static let limit=4,maxBytes=8*1024*1024
    static func append(_ prior:[Data],_ extra:[Data])->[Data]? {
        let next=prior+extra
        guard !extra.isEmpty,next.count<=limit,next.allSatisfy({!$0.isEmpty && $0.count<=maxBytes}) else{return nil}
        return next
    }
    static func move(_ values:[Data],at i:Int,by delta:Int)->[Data]? {
        guard delta == -1 || delta == 1,values.indices.contains(i),values.indices.contains(i+delta) else{return nil}
        var copy=values;copy.swapAt(i,i+delta);return copy
    }
    static func remove(_ values:[Data],at i:Int)->[Data]? {
        guard values.indices.contains(i) else{return nil}
        var copy=values;copy.remove(at:i);return copy
    }
    static func normalize(_ input:Data)async->Data? {
        await Task.detached(priority:.userInitiated){
            guard let png=NexusImageService.png(input,thumbnailLimit:1536),png.count<=maxBytes else{return nil as Data?}
            return png
        }.value
    }
    static func loadLocal(_ url:URL)async->Data? {
        await Task.detached(priority:.userInitiated){
            guard let v=try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey]),
                  v.isRegularFile==true,v.isSymbolicLink != true,let count=v.fileSize,count>0,count<=24*1024*1024,
                  let src=try? Data(contentsOf:url),
                  let png=NexusImageService.png(src,thumbnailLimit:1536),png.count<=maxBytes else{return nil as Data?}
            return png
        }.value
    }
}
