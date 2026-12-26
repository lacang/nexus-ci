import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(ImageIO)
import ImageIO
#endif
#if os(iOS)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

struct NexusImageOptions: Codable, Equatable {
    var size="auto", quality="auto", count=1
    static let sizes=["auto","1024x1024","1536x1024","1024x1536"]
    static let qualities=["auto","low","medium","high"]
    var normalized: Self {
        var v=self
        if !Self.sizes.contains(size) { v.size="auto" }
        if !Self.qualities.contains(quality) { v.quality="auto" }
        v.count=min(max(count,1),3)
        return v
    }
}

enum NexusImageRequestError: LocalizedError {
    case configuration, prompt, references, tooLarge, http(Int), malformed, empty, invalidImage
    var errorDescription:String? {
        switch self {
        case .configuration:return "请确认所选图像服务的 HTTPS 地址、模型及 API Key。"
        case .prompt:return "请填写非空提示词。"
        case .references:return "参考图或遮罩不符合接口限制，最多 4 张参考图。"
        case .tooLarge:return "服务响应超出本机安全大小限制。"
        case .http(let code):return "图像服务请求失败（HTTP \(code)）。"
        case .malformed:return "图像服务未返回兼容的响应格式。"
        case .empty:return "未收到图像，请核实服务支持的选项。"
        case .invalidImage:return "收到的图像无法安全解码，当前接口仅支持单帧静态图。"
        }
    }
}

enum NexusImageRequest {
    static func endpoint(_ value:String) -> URL? {
        guard let url=URL(string:value.trimmingCharacters(in:.whitespacesAndNewlines)),
              url.scheme?.lowercased()=="https",let host=url.host,!host.isEmpty,
              url.user==nil,url.password==nil,url.fragment==nil,url.query==nil else { return nil }
        return url
    }

    static func sameOrigin(_ first:String,_ second:String) -> Bool {
        guard let a=endpoint(first),let b=endpoint(second) else {return false}
        return a.host?.lowercased()==b.host?.lowercased() && (a.port ?? 443)==(b.port ?? 443)
    }

    // Explicit OpenAI-compatible generation / editing contract. Only include
    // optional size/quality when chosen; leave the provider default untouched.
    static func make(generations:String, edits:String, model:String, key:String, prompt:String,
                     options:NexusImageOptions,references:[Data]=[],mask:Data?=nil) throws -> URLRequest {
        let isEdit = !references.isEmpty
        guard let url=endpoint(isEdit ? edits : generations),!model.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,!key.isEmpty,key.utf8.count<=8192,key.rangeOfCharacter(from:.newlines)==nil,
              !isEdit || sameOrigin(generations,edits) else {
            throw NexusImageRequestError.configuration
        }
        guard !prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,prompt.utf8.count <= 48_000 else { throw NexusImageRequestError.prompt }
        guard references.count<=4,references.allSatisfy({ !$0.isEmpty && $0.count <= 8*1024*1024 }),
              mask == nil || (isEdit && references.count==1 && mask!.count>0 && mask!.count<=8*1024*1024) else { throw NexusImageRequestError.references }
        var request=URLRequest(url:url,timeoutInterval:180)
        request.httpMethod="POST"; request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        let opt=options.normalized
        if isEdit {
            let boundary="NexusImage-"+UUID().uuidString
            request.setValue("multipart/form-data; boundary="+boundary,forHTTPHeaderField:"Content-Type")
            var data=Data()
            func part(_ name:String,_ value:String) {
                data.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
            }
            part("model",model);part("prompt",prompt);part("n",String(opt.count))
            if opt.size != "auto" { part("size",opt.size) }
            if opt.quality != "auto" { part("quality",opt.quality) }
            func file(_ name:String,_ basename:String,_ payload:Data) {
                data.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(basename)\"\r\nContent-Type: image/png\r\n\r\n".utf8))
                data.append(payload);data.append(Data("\r\n".utf8))
            }
            for (i,ref) in references.enumerated() { file(references.count==1 ? "image":"image[]","reference-\(i+1).png",ref) }
            if let mask { file("mask","mask.png",mask) }
            data.append(Data("--\(boundary)--\r\n".utf8)); request.httpBody=data
        } else {
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            var fields:[String:Any]=["model":model,"prompt":prompt,"n":opt.count]
            if opt.size != "auto" { fields["size"]=opt.size }
            if opt.quality != "auto" { fields["quality"]=opt.quality }
            request.httpBody=try JSONSerialization.data(withJSONObject:fields)
        }
        return request
    }
}


/// Explicit optional asynchronous image protocol. This is never enabled by
/// default; configure only a provider or Nexus adapter implementing this shape.
struct NexusImageJobSettings:Codable,Equatable {
    let statusEndpoint:String
    let cancelEndpoint:String?
    func valid(for submit:String)->Bool {
        NexusImageRequest.sameOrigin(submit,statusEndpoint) &&
        (cancelEndpoint.map{NexusImageRequest.sameOrigin(submit,$0)} ?? true)
    }
    static func validID(_ id:String)->Bool {
        (1...128).contains(id.utf8.count) && id.utf8.allSatisfy{ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0==45 || $0==95 }
    }
    func request(submit:String,key:String,jobID:String,cancel:Bool)throws->URLRequest {
        guard valid(for:submit),Self.validID(jobID),!key.isEmpty,key.utf8.count<=8192,key.rangeOfCharacter(from:.newlines)==nil,
              let endpoint=NexusImageRequest.endpoint(cancel ? (cancelEndpoint ?? ""):statusEndpoint) else {throw NexusImageRequestError.configuration}
        if cancel {
            var request=URLRequest(url:endpoint,timeoutInterval:30);request.httpMethod="POST"
            request.setValue("application/json",forHTTPHeaderField:"Content-Type")
            request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
            request.httpBody=try JSONSerialization.data(withJSONObject:["job_id":jobID])
            return request
        }
        guard var parts=URLComponents(url:endpoint,resolvingAgainstBaseURL:false) else {throw NexusImageRequestError.configuration}
        parts.queryItems=[URLQueryItem(name:"job_id",value:jobID)]
        guard let url=parts.url else {throw NexusImageRequestError.configuration}
        var request=URLRequest(url:url,timeoutInterval:30);request.httpMethod="GET"
        request.setValue("Bearer "+key,forHTTPHeaderField:"Authorization")
        return request
    }
}
struct NexusImageJobItem:Decodable {
    let b64_json:String?;let url:String?
}
struct NexusImageJobReceipt:Decodable {
    enum State:String,Codable {case queued,running,cancelling,succeeded,failed,cancelled}
    let job_id:String
    let status:State
    let progress:Int?
    let data:[NexusImageJobItem]?
    var progressText:String {
        switch status {
        case .queued:return "服务端排队中"
        case .running:return "服务端正在生成"
        case .cancelling:return "服务端正在取消，尚未确认"
        case .succeeded:return "服务端已完成"
        case .failed:return "服务端报告失败"
        case .cancelled:return "服务端确认取消"
        }
    }
    var displayProgress:String {
        guard let progress,(0...100).contains(progress) else{return progressText+"（无百分比回执）"}
        return progressText+" · "+String(progress)+"%"
    }
    static func decode(_ data:Data,expectedID:String?=nil)throws->Self {
        guard let receipt=try? JSONDecoder().decode(Self.self,from:data),
              NexusImageJobSettings.validID(receipt.job_id),
              expectedID==nil || expectedID==receipt.job_id,
              receipt.progress==nil || (0...100).contains(receipt.progress!) else {throw NexusImageRequestError.malformed}
        return receipt
    }
}

struct NexusImagePendingJob:Codable {
    let jobID:String
    var state:NexusImageJobReceipt.State
    let subject:String
    let prompt:String
    let options:NexusImageOptions
    let templateID:String
    let templateName:String
    let endpoint:String
    let modelName:String
    let credentialKey:String // Keychain lookup label only, never secret material
    let settings:NexusImageJobSettings
}
struct NexusGeneratedImage: Codable, Identifiable, Equatable {
    let id:UUID
    let created:Date
    let templateID:String
    let templateName:String
    let subject:String
    let prompt:String
    let modelName:String
    let options:NexusImageOptions
    let isEdit:Bool
    var canvasPlacement:String?=nil
    var canvasSize:String?=nil
    var sourceJobID:String?=nil
    var sourceJobEndpoint:String?=nil
    var sourceJobProvider:String?=nil
    var sourceJobIndex:Int?=nil
}

/// Separate immutable result folders; a regenerated template never overwrites a
/// previous image. Interrupted/failed saves cannot appear in the history list.
enum NexusImageHistory {
    static func root() throws -> URL {
        try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:false)
            .appendingPathComponent("NexusImageHistory",isDirectory:true)
    }
    static func imageURL(_ record:NexusGeneratedImage,root:URL?=nil) -> URL? {
        guard let base=root ?? (try? Self.root()) else { return nil }
        return base.appendingPathComponent(record.id.uuidString,isDirectory:true).appendingPathComponent("image.png")
    }
    static func list(root:URL?=nil) -> [NexusGeneratedImage] {
        guard let base=root ?? (try? Self.root()),
              let dirs=try? FileManager.default.contentsOfDirectory(at:base,includingPropertiesForKeys:[.isDirectoryKey],options:[.skipsHiddenFiles]) else { return [] }
        return dirs.compactMap { dir -> NexusGeneratedImage? in
            guard (try? dir.resourceValues(forKeys:[.isDirectoryKey]).isDirectory)==true,
                  UUID(uuidString:dir.lastPathComponent) != nil,
                  let data=try? Data(contentsOf:dir.appendingPathComponent("record.json")),data.count<128*1024,
                  let record=try? JSONDecoder().decode(NexusGeneratedImage.self,from:data),
                  record.id.uuidString==dir.lastPathComponent,
                  FileManager.default.fileExists(atPath:dir.appendingPathComponent("image.png").path) else { return nil }
            return record
        }.sorted { $0.created > $1.created }
    }
    static func save(_ image:Data,record:NexusGeneratedImage,root:URL?=nil) throws {
        guard !image.isEmpty,image.count<=24*1024*1024 else { throw NexusImageRequestError.invalidImage }
        let base:URL
        if let root {base=root} else {base=try Self.root()}
        try FileManager.default.createDirectory(at:base,withIntermediateDirectories:true)
        let temp=base.appendingPathComponent(".pending-"+record.id.uuidString,isDirectory:true)
        let final=base.appendingPathComponent(record.id.uuidString,isDirectory:true)
        // Do not overwrite any existing record, even on an unexpected ID collision.
        guard !FileManager.default.fileExists(atPath:final.path) else { throw CocoaError(.fileWriteFileExists) }
        try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:false)
        do {
            try image.write(to:temp.appendingPathComponent("image.png"),options:.atomic)
            try JSONEncoder().encode(record).write(to:temp.appendingPathComponent("record.json"),options:.atomic)
            try FileManager.default.moveItem(at:temp,to:final)
        } catch {
            try? FileManager.default.removeItem(at:temp);throw error
        }
    }
}

#if canImport(ImageIO)
enum NexusImageService {
    static let maxImageBytes=24*1024*1024
    static func safeImageSource(_ data:Data) -> CGImageSource? {
        guard !data.isEmpty,data.count<=maxImageBytes,
              let src=CGImageSourceCreateWithData(data as CFData,nil),CGImageSourceGetCount(src)==1,
              let props=CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [String:Any],
              let w=props[kCGImagePropertyPixelWidth as String] as? NSNumber,
              let h=props[kCGImagePropertyPixelHeight as String] as? NSNumber,w.int64Value>0,h.int64Value>0,
              w.int64Value<=8192,h.int64Value<=8192,w.int64Value*h.int64Value<=24_000_000 else { return nil }
        return src
    }
    static func maskCompatible(_ mask:Data,reference:Data) -> Bool {
        guard let source=safeImageSource(mask),let original=safeImageSource(reference),
              let mi=CGImageSourceCreateImageAtIndex(source,0,nil),
              let ri=CGImageSourceCreateImageAtIndex(original,0,nil),
              mi.width==ri.width,mi.height==ri.height else { return false }
        switch mi.alphaInfo {
        case .first,.last,.premultipliedFirst,.premultipliedLast,.alphaOnly:break
        default:return false
        }
        // The format may declare an alpha channel even if every pixel is opaque.
        // A small coverage check rejects opaque non-masks before sending them.
        let side=48
        var rgba=[UInt8](repeating:0,count:side*side*4)
        let drawn=rgba.withUnsafeMutableBytes { ptr -> Bool in
            guard let base=ptr.baseAddress,let context=CGContext(data:base,width:side,height:side,bitsPerComponent:8,bytesPerRow:side*4,
                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue) else {return false}
            context.draw(mi,in:CGRect(x:0,y:0,width:CGFloat(side),height:CGFloat(side)));return true
        }
        return drawn && stride(from:3,to:rgba.count,by:4).contains{rgba[$0]<250}
    }
    static func png(_ data:Data, thumbnailLimit:Int?=nil) -> Data? {
        guard let src=safeImageSource(data) else { return nil }
        let image:CGImage?
        if let limit=thumbnailLimit {
            image=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:limit] as CFDictionary)
        } else {
            // Preserve EXIF orientation as raster orientation; PNG has no reliance
            // on UI-specific metadata for display after export.
            image=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:8192] as CFDictionary)
        }
        guard let image else { return nil }
        return encodePNG(image)
    }
    static func encodePNG(_ image:CGImage)->Data? {
        #if os(iOS)
        let result=UIImage(cgImage:image).pngData()
        #elseif canImport(AppKit)
        let result=NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])
        #else
        let result:Data?=nil
        #endif
        guard let result,result.count<=maxImageBytes else { return nil }
        return result
    }

    private final class NoRedirect:NSObject, URLSessionTaskDelegate {
        func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) { completionHandler(nil) }
    }
    private struct Response:Decodable {
        let data:[NexusImageJobItem]
    }
    private static func bounded(_ session:URLSession,_ request:URLRequest,limit:Int) async throws -> Data {
        let (stream,response)=try await session.bytes(for:request)
        guard let http=response as? HTTPURLResponse,(200..<300).contains(http.statusCode) else {
            throw NexusImageRequestError.http((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        if response.expectedContentLength>Int64(limit) { throw NexusImageRequestError.tooLarge }
        var data=Data()
        if response.expectedContentLength>0 { data.reserveCapacity(Int(response.expectedContentLength)) }
        for try await byte in stream {
            if data.count>=limit { throw NexusImageRequestError.tooLarge }
            data.append(byte)
            if data.count % 16384 == 0 { try Task.checkCancellation() }
        }
        try Task.checkCancellation();return data
    }

    private static func session()->URLSession {
        let config=URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest=180;config.timeoutIntervalForResource=240
        return URLSession(configuration:config,delegate:NoRedirect(),delegateQueue:nil)
    }
    private static func normalized(_ items:[NexusImageJobItem],session:URLSession,maximum:Int)async throws->[Data] {
        guard !items.isEmpty else {throw NexusImageRequestError.empty}
        var results=[Data]()
        for item in items.prefix(min(3,max(1,maximum))) {
            try Task.checkCancellation()
            var raw:Data?
            if let b64=item.b64_json,b64.utf8.count<=32*1024*1024+4{raw=Data(base64Encoded:b64)}
            else if let address=item.url,let remote=URL(string:address),remote.scheme?.lowercased()=="https",remote.host != nil,remote.user==nil,remote.password==nil {
                raw=try await bounded(session,URLRequest(url:remote,timeoutInterval:60),limit:maxImageBytes)
            }
            guard let raw,let normalized=png(raw) else {throw NexusImageRequestError.invalidImage}
            results.append(normalized)
        }
        guard !results.isEmpty else {throw NexusImageRequestError.empty}
        return results
    }
    static func generate(_ request:URLRequest,maximum:Int) async throws -> [Data] {
        let session=Self.session();defer {session.invalidateAndCancel()}
        let json=try await bounded(session,request,limit:48*1024*1024)
        guard let decoded=try? JSONDecoder().decode(Response.self,from:json) else {throw NexusImageRequestError.malformed}
        return try await normalized(decoded.data,session:session,maximum:maximum)
    }
    static func job(_ request:URLRequest,expectedID:String?=nil)async throws->NexusImageJobReceipt {
        let session=Self.session();defer{session.invalidateAndCancel()}
        let data=try await bounded(session,request,limit:48*1024*1024)
        return try NexusImageJobReceipt.decode(data,expectedID:expectedID)
    }
    static func jobOutputs(_ receipt:NexusImageJobReceipt,maximum:Int)async throws->[Data] {
        guard receipt.status == .succeeded,let items=receipt.data else{throw NexusImageRequestError.malformed}
        let session=Self.session();defer{session.invalidateAndCancel()}
        return try await normalized(items,session:session,maximum:maximum)
    }

}

/// Data-only expansion preparation. Generates an actual padded RGBA PNG and
/// an alpha mask with the same dimensions. No provider request is initiated here.
enum NexusImageCanvas {
    enum Placement:String,CaseIterable,Identifiable,Hashable {
        case center="四周扩展", left="左侧扩展", right="右侧扩展", top="顶部扩展", bottom="底部扩展"
        var id:String{rawValue}
    }
    static let sizes=["1024x1024","1536x1024","1024x1536"]
    struct Prepared { let canvas:Data;let mask:Data;let size:String }
    static func dimensions(_ size:String)->(Int,Int)? {
        guard sizes.contains(size) else{return nil}
        let values=size.split(separator:"x").compactMap{Int($0)}
        guard values.count==2 else{return nil};return(values[0],values[1])
    }
    static func sourceSize(_ data:Data)->(Int,Int)? {
        guard let source=NexusImageService.safeImageSource(data),
              let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any],
              let width=props[kCGImagePropertyPixelWidth as String] as? NSNumber,
              let height=props[kCGImagePropertyPixelHeight as String] as? NSNumber else {return nil}
        return(width.intValue,height.intValue)
    }
    static func contentRect(sourceWidth:Int,sourceHeight:Int,size:String,placement:Placement)->CGRect? {
        guard sourceWidth>0,sourceHeight>0,let(w,h)=dimensions(size) else{return nil}
        let width=CGFloat(w),height=CGFloat(h),sw=CGFloat(sourceWidth),sh=CGFloat(sourceHeight)
        let factorX:CGFloat=(placement == .left || placement == .right) ? 0.68:(placement == .center ? 0.76:0.96)
        let factorY:CGFloat=(placement == .top || placement == .bottom) ? 0.68:(placement == .center ? 0.76:0.96)
        let scale=min(1,min(width*factorX/sw,height*factorY/sh))
        let cw=max(1,floor(sw*scale)),ch=max(1,floor(sh*scale))
        var x=floor((width-cw)/2),y=floor((height-ch)/2)
        // CoreGraphics bitmap origin is the lower-left; anchor the existing
        // subject opposite the requested new space.
        switch placement {
        case .left:x=width-cw
        case .right:x=0
        case .top:y=0
        case .bottom:y=height-ch
        case .center:break
        }
        return CGRect(x:x,y:y,width:cw,height:ch)
    }
    private static func context(_ width:Int,_ height:Int)->CGContext? {
        CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,
                  space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue)
    }
    static func prepare(_ original:Data,size:String,placement:Placement) throws -> Prepared {
        guard let source=NexusImageService.safeImageSource(original),
              let image=CGImageSourceCreateImageAtIndex(source,0,nil),
              let (w,h)=dimensions(size),
              let rect=contentRect(sourceWidth:image.width,sourceHeight:image.height,size:size,placement:placement),
              let imageContext=context(w,h),let maskContext=context(w,h) else {throw NexusImageRequestError.invalidImage}
        let full=CGRect(x:0,y:0,width:CGFloat(w),height:CGFloat(h))
        imageContext.clear(full);imageContext.interpolationQuality = .high;imageContext.draw(image,in:rect)
        maskContext.clear(full)
        // A bounded 8-pixel overlap allows the provider to blend the seam;
        // all interior pixels remain opaque (unchanged by the requested mask).
        let edge=min(8,min(rect.width,rect.height)*0.08)
        maskContext.setFillColor(red:1,green:1,blue:1,alpha:1)
        maskContext.fill(rect.insetBy(dx:edge,dy:edge))
        guard let canvasCG=imageContext.makeImage(),let maskCG=maskContext.makeImage(),
              let canvas=NexusImageService.encodePNG(canvasCG),let mask=NexusImageService.encodePNG(maskCG),
              canvas.count<=8*1024*1024,mask.count<=8*1024*1024,
              NexusImageService.maskCompatible(mask,reference:canvas) else {throw NexusImageRequestError.invalidImage}
        return Prepared(canvas:canvas,mask:mask,size:size)
    }
}

/// Build a real animated GIF from explicit user-selected existing stills.
/// There is no AI interpolation and no network call. Frames retain input order.
enum NexusImageGIF {
    static func build(_ frames:[Data],delay:Double=0.38) throws -> Data {
        guard (2...3).contains(frames.count),delay.isFinite,(0.2...2.0).contains(delay) else {throw NexusImageRequestError.references}
        let output=NSMutableData()
        guard let dest=CGImageDestinationCreateWithData(output as CFMutableData,"com.compuserve.gif" as CFString,frames.count,nil) else {throw NexusImageRequestError.invalidImage}
        CGImageDestinationSetProperties(dest,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        let side=384
        for raw in frames {
            guard let source=NexusImageService.safeImageSource(raw),
                  let thumbnail=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:side] as CFDictionary),
                  let context=CGContext(data:nil,width:side,height:side,bitsPerComponent:8,bytesPerRow:side*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {throw NexusImageRequestError.invalidImage}
            context.setFillColor(red:1,green:1,blue:1,alpha:1)
            context.fill(CGRect(x:0,y:0,width:CGFloat(side),height:CGFloat(side)))
            let factor=min(CGFloat(side)/CGFloat(thumbnail.width),CGFloat(side)/CGFloat(thumbnail.height))
            let w=CGFloat(thumbnail.width)*factor,h=CGFloat(thumbnail.height)*factor
            context.interpolationQuality = .high
            context.draw(thumbnail,in:CGRect(x:(CGFloat(side)-w)/2,y:(CGFloat(side)-h)/2,width:w,height:h))
            guard let image=context.makeImage() else {throw NexusImageRequestError.invalidImage}
            CGImageDestinationAddImage(dest,image,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:delay,kCGImagePropertyGIFUnclampedDelayTime:delay]] as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest),output.length<=4*1024*1024 else {throw NexusImageRequestError.invalidImage}
        let data=output as Data
        guard let source=CGImageSourceCreateWithData(data as CFData,nil),CGImageSourceGetCount(source)==frames.count else {throw NexusImageRequestError.invalidImage}
        return data
    }
    static func root() throws -> URL {try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:false).appendingPathComponent("NexusImageGIFs",isDirectory:true)}
    static func list()->[URL] {
        guard let dir=try? root(),let files=try? FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey,.contentModificationDateKey]) else{return []}
        return files.filter{url in
            guard url.pathExtension=="gif",UUID(uuidString:url.deletingPathExtension().lastPathComponent) != nil,let values=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]) else{return false}
            return values.isRegularFile==true && values.isSymbolicLink != true
        }.sorted{((try? $0.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast) > ((try? $1.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast)}
    }
    static func save(_ data:Data) throws -> URL {
        let root=try Self.root()
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let count=try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:nil).count
        guard count<64,data.count<=4*1024*1024 else {throw NexusImageRequestError.tooLarge}
        let url=root.appendingPathComponent(UUID().uuidString+".gif")
        try data.write(to:url,options:.atomic)
        return url
    }
}

#endif
