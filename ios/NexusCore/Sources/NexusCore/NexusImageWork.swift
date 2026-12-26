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
        let data:[Item]
        struct Item:Decodable { let b64_json:String?;let url:String? }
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
    static func generate(_ request:URLRequest,maximum:Int) async throws -> [Data] {
        let config=URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest=180;config.timeoutIntervalForResource=240
        let session=URLSession(configuration:config,delegate:NoRedirect(),delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        let json=try await bounded(session,request,limit:48*1024*1024)
        guard let decoded=try? JSONDecoder().decode(Response.self,from:json) else { throw NexusImageRequestError.malformed }
        guard !decoded.data.isEmpty else { throw NexusImageRequestError.empty }
        var results=[Data]()
        for item in decoded.data.prefix(maximum) {
            try Task.checkCancellation()
            var raw:Data?
            if let b64=item.b64_json,b64.utf8.count<=32*1024*1024+4 { raw=Data(base64Encoded:b64) }
            else if let address=item.url,let remote=URL(string:address),remote.scheme?.lowercased()=="https",remote.host != nil,remote.user==nil,remote.password==nil {
                // A separately returned HTTPS image URL receives no API key.
                raw=try await bounded(session,URLRequest(url:remote,timeoutInterval:60),limit:maxImageBytes)
            }
            guard let raw,let normalized=png(raw) else { throw NexusImageRequestError.invalidImage }
            results.append(normalized)
        }
        guard !results.isEmpty else { throw NexusImageRequestError.empty }
        return results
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

#endif
