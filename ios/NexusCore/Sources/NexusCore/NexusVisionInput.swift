import Foundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

/// One native vision turn. Staging uploads individual bounded bytes and sends
/// only exact slot IDs in the message. Legacy servers keep their small inline
/// path, never silently dropping a fifth image.
struct NexusVisionTurnPlan {
    let fields:[String:Any]
    let images:[Data]
    let staged:Bool
}
struct NexusVisionInputError:LocalizedError {
    let message:String
    var errorDescription:String?{message}
}
private struct NexusVisionCapabilities:Decodable {
    let staged_images:Bool
    let max_file_bytes:Int
    let max_turn_bytes:Int
    let provider_image_limit:Int?
}
private struct NexusVisionSlotReceipt:Decodable {
    let accepted:Bool
    let id:String
    let mime:String
    let size:Int
    let sha256:String
    let agent:String
    let session_id:String
}
private final class NexusVisionNoRedirect:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void){completionHandler(nil)}
}
enum NexusVisionInput {
    static let maxFile=6*1024*1024
    static let maxTurn=64*1024*1024
    static func mime(_ data:Data)->String? {
        if data.starts(with:[0xff,0xd8,0xff]){return "image/jpeg"}
        if data.starts(with:[0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a]){return "image/png"}
        return nil
    }
    static func imageFile(_ file:PendingAttachment)->Bool {
        file.mimeType.lowercased().hasPrefix("image/") || ["jpg","jpeg","png","heic","heif","webp","gif","tiff"].contains((file.name as NSString).pathExtension.lowercased())
    }
    static func normalize(_ data:Data)throws->Data {
        if mime(data) != nil,data.count<=maxFile{return data}
        guard let image=CGImageSourceCreateWithData(data as CFData,nil),
              CGImageSourceGetCount(image)==1,
              let pixel=CGImageSourceCreateThumbnailAtIndex(image,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:2048
              ] as CFDictionary) else{throw NexusVisionInputError(message:"无法读取静态图片；原附件仍保留。")}
        let out=NSMutableData()
        guard let destination=CGImageDestinationCreateWithData(out as CFMutableData,UTType.jpeg.identifier as CFString,1,nil) else{throw NexusVisionInputError(message:"无法转换图片；原附件仍保留。")}
        CGImageDestinationAddImage(destination,pixel,[kCGImageDestinationLossyCompressionQuality:0.84] as CFDictionary)
        guard CGImageDestinationFinalize(destination),out.length>0,out.length<=maxFile else{throw NexusVisionInputError(message:"单张图片超过上传容量；原附件仍保留。")}
        return out as Data
    }
    static func digest(_ data:Data)->String {SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
    static func slot(_ data:Data,index:Int)->String {
        String(digest(Data(("nexus-vision-input-v1:"+String(index)+":"+digest(data)).utf8)).prefix(32))
    }
    private struct Rejection:Decodable {let status:String?;let terminal:Bool?;let request_id:String?;let session_id:String?}
    @MainActor static func rejected(client:APIClient,agent:String,session:String,request:String) async->Bool {
        guard agent=="hermes" else{return false}
        let path="api/agents/hermes/sessions/"+pathSegment(session)+"/turn-status?request_id="+pathSegment(request)
        for attempt in 0..<3 {
            if attempt>0 {try? await Task.sleep(nanoseconds:250_000_000)}
            guard !Task.isCancelled else{return false}
            if let (bytes,_)=try? await client.raw(path,timeout:2),let proof=try? JSONDecoder().decode(Rejection.self,from:bytes),proof.terminal==true {
                return proof.status=="rejected" && (proof.request_id==nil || proof.request_id?.lowercased()==request.lowercased()) && (proof.session_id==nil || proof.session_id==session)
            }
        }
        return false
    }
    static func legacy(_ photos:[Data],provider:Bool=false)throws->NexusVisionTurnPlan {
        guard photos.count<=4 else{throw NexusVisionInputError(message:"当前来源尚未接通分批原生图片清单，本次 \(photos.count) 张图片全部保留，未发送。")}
        let images=try photos.enumerated().map{index,data->[String:String] in
            guard let mime=mime(data),data.count<=(provider ? 5*1024*1024:maxFile) else{throw NexusVisionInputError(message:"图片格式或大小不符合当前来源限制；全部保留。")}
            if provider {return ["data":data.base64EncodedString(),"media_type":mime]}
            return ["data":data.base64EncodedString(),"mediaType":mime,"name":"image-\(index+1)."+(mime=="image/jpeg" ? "jpg":"png")]
        }
        return .init(fields:["images":images],images:photos,staged:false)
    }

    @MainActor static func prepare(_ photos:[Data],client:APIClient,agent:String,session:String,
                                     stillCurrent:()->Bool,progress:(Int,Int)->Void) async throws->NexusVisionTurnPlan {
        guard !photos.isEmpty else{return .init(fields:[:],images:photos,staged:false)}
        guard stillCurrent(),!Task.isCancelled else{throw CancellationError()}
        guard photos.allSatisfy({mime($0) != nil && $0.count<=maxFile}) else{throw NexusVisionInputError(message:"存在不符合图片格式或单张容量的附件；全部保留。")}
        let provider=agent.hasPrefix("provider:")
        if agent != "hermes" && !provider {return try legacy(photos)}
        guard client.baseURL.scheme=="https" else{throw NexusVisionInputError(message:"原生图片上传需要当前安全连接。")}
        let path=provider ? "api/chat/sessions/"+pathSegment(session)+"/image-inputs/" : "api/agents/hermes/sessions/"+pathSegment(session)+"/image-inputs/"
        let caps:NexusVisionCapabilities
        do{caps=try await client.decode(NexusVisionCapabilities.self,path:path+"capabilities")}
        catch let error as APIError where error.statusCode==404 {return try legacy(photos,provider:provider)}
        guard stillCurrent(),!Task.isCancelled else{throw CancellationError()}
        guard caps.staged_images,caps.max_file_bytes>0,caps.max_turn_bytes>0 else{throw NexusVisionInputError(message:"服务器未确认原生图片上传能力；全部图片保留。")}
        if let limit=caps.provider_image_limit,photos.count>limit{throw NexusVisionInputError(message:"当前模型明确支持最多 \(limit) 张，本次 \(photos.count) 张全部保留，未发送。")}
        let total=photos.reduce(0){sum,image in sum+image.count}
        guard total<=min(maxTurn,caps.max_turn_bytes),photos.allSatisfy({$0.count<=min(maxFile,caps.max_file_bytes)}) else {
            throw NexusVisionInputError(message:"本消息 \(photos.count) 张图片总量超过当前传输容量；全部保留。模型的视觉容量也可能更低。")
        }
        var manifest=[String]();manifest.reserveCapacity(photos.count)
        for (index,image) in photos.enumerated(){
            guard stillCurrent(),!Task.isCancelled else{throw CancellationError()}
            let id=slot(image,index:index),sha=digest(image),kind=mime(image)!
            var request=client.makeRequest(path+id,method:"PUT",body:image,timeout:45)
            request.setValue(kind,forHTTPHeaderField:"Content-Type")
            request.setValue(sha,forHTTPHeaderField:"X-Nexus-Image-SHA256")
            let (bytes,response)=try await APIClient.plainSession.data(for:request,delegate:NexusVisionNoRedirect())
            guard stillCurrent(),!Task.isCancelled else{throw CancellationError()}
            guard let http=response as? HTTPURLResponse,http.url==request.url,(200..<300).contains(http.statusCode),
                  let receipt=try? JSONDecoder().decode(NexusVisionSlotReceipt.self,from:bytes),
                  receipt.accepted,receipt.id==id,receipt.agent==agent,receipt.session_id==session,receipt.size==image.count,
                  receipt.sha256==sha,receipt.mime==kind else{throw NexusVisionInputError(message:"第 \(index+1) / \(photos.count) 张图片未确认上传；所有图片保留，重试会复用已确认上传。")}
            manifest.append(id);progress(index+1,photos.count)
        }
        return .init(fields:["image_slots":manifest],images:photos,staged:true)
    }
}
