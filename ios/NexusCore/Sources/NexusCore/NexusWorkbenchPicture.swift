import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import CryptoKit

/// Workbench-only photo data. Never persist a draft image to shared state or
/// use a model-provided URL/path. Imported images are resized and metadata is
/// discarded before the user submits them to the selected session.
struct NexusWorkbenchPhoto:Identifiable,Equatable,Sendable {
    let id=UUID()
    let data:Data
    static func normalize(_ data:Data)->NexusWorkbenchPhoto? {
        guard !data.isEmpty,data.count<=20_000_000,
              let source=CGImageSourceCreateWithData(data as CFData,nil),
              let pixels=CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:2048
              ] as CFDictionary) else{return nil}
        let out=NSMutableData()
        guard let destination=CGImageDestinationCreateWithData(out as CFMutableData,UTType.jpeg.identifier as CFString,1,nil) else{return nil}
        CGImageDestinationAddImage(destination,pixels,[kCGImageDestinationLossyCompressionQuality:0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination),out.length>0,out.length<=6*1024*1024 else{return nil}
        return NexusWorkbenchPhoto(data:out as Data)
    }
    var thumbnail:CGImage? {
        guard let source=CGImageSourceCreateWithData(data as CFData,nil) else{return nil}
        return CGImageSourceCreateThumbnailAtIndex(source,0,[
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceThumbnailMaxPixelSize:360] as CFDictionary)
    }
}
struct NexusWorkbenchPicture:Identifiable {
    let item:AttachmentItem
    let agent:String
    let session:String
    let owner:String
    var id:String {owner+":"+agent+":"+session+":"+item.id}
}

/// Reconstruct path solely from verified scoped descriptor identity, never
/// trust the payload's preview_url, download_url, ref, or server_path.
enum NexusWorkbenchPicturePolicy {
    static func path(_ item:AttachmentItem,agent:String,session:String)->String? {
        guard ["hermes","dsh"].contains(agent),item.agent==agent,item.session_id==session,item.kind=="image",
              item.id.utf8.count==32,item.id.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}),
              let size=item.size,(1...8_388_608).contains(size),
              let sha=item.sha256,sha.utf8.count==64,sha.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}),
              let mime=item.media_type,["image/jpeg","image/png"].contains(mime),
              let sid=try? NexusWorkbenchContract.segment(session) else{return nil}
        return "api/agents/"+agent+"/sessions/"+sid+"/attachments/"+item.id+"/download?inline=1"
    }
}
private final class NexusWorkbenchPictureNoRedirect:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void){completionHandler(nil)}
}
enum NexusWorkbenchPictureWire {
    static func read(_ request:URLRequest,item:AttachmentItem,pixels:Int) async->CGImage? {
        guard let size=item.size,let sha=item.sha256,(1...8_388_608).contains(size),
              request.url?.scheme?.lowercased()=="https" else{return nil}
        let config=URLSessionConfiguration.ephemeral
        config.urlCache=nil;config.httpCookieStorage=nil;config.httpShouldSetCookies=false;config.urlCredentialStorage=nil
        let client=URLSession(configuration:config,delegate:NexusWorkbenchPictureNoRedirect(),delegateQueue:nil)
        defer{client.invalidateAndCancel()}
        do{
            let (bytes,response)=try await client.bytes(for:request)
            guard let http=response as? HTTPURLResponse,http.statusCode==200,http.url==request.url,
                  http.mimeType==item.media_type,
                  http.expectedContentLength<0 || http.expectedContentLength==Int64(size) else{return nil}
            var data=Data();data.reserveCapacity(size)
            for try await byte in bytes {guard data.count<size,!Task.isCancelled else{return nil};data.append(byte)}
            guard data.count==size,!Task.isCancelled,
                  SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==sha,
                  let source=CGImageSourceCreateWithData(data as CFData,nil) else{return nil}
            return CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:max(1,min(2048,pixels))] as CFDictionary)
        }catch{return nil}
    }
}
@MainActor struct NexusWorkbenchPictureView:View {
    let item:AttachmentItem
    let pixels:Int
    let load:@MainActor (AttachmentItem,Int) async->CGImage?
    @State private var image:CGImage?
    @State private var failed=false
    var body:some View {
        Group{
            if let image {
                Image(decorative:image,scale:1).resizable().scaledToFit()
                    .frame(maxWidth:pixels>360 ? .infinity:210,maxHeight:pixels>360 ? .infinity:180)
                    .clipShape(RoundedRectangle(cornerRadius:12,style:.continuous))
                    .accessibilityLabel("图片附件")
            }else if failed {
                Label("图片暂不可读",systemImage:"photo").font(.caption).foregroundStyle(.secondary)
            }else{
                ProgressView().accessibilityLabel("正在读取图片").frame(minWidth:60,minHeight:44)
            }
        }.task(id:item.id+":"+(item.sha256 ?? "")){
            image=nil;failed=false
            let next=await load(item,pixels)
            guard !Task.isCancelled else{return}
            image=next;failed=next==nil
        }.onDisappear{image=nil;failed=false}
    }
}
