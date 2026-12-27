import SwiftUI
import ImageIO

private struct HistoryThumbnailKey: EnvironmentKey {
    static let defaultValue: (@MainActor (AttachmentItem) async -> CGImage?)? = nil
}
extension EnvironmentValues {
    var historyImageLoader: (@MainActor (AttachmentItem) async -> CGImage?)? {
        get { self[HistoryThumbnailKey.self] }
        set { self[HistoryThumbnailKey.self] = newValue }
    }
}

@MainActor
struct NexusHistoryThumbnail: View {
    var file: AttachmentItem
    @Environment(\.historyImageLoader) private var load
    @State private var image: CGImage?
    var body: some View {
        Group {
            if let image {
                Image(decorative:image,scale:1).resizable().scaledToFit()
                    .frame(maxWidth:180,maxHeight:180).clipShape(RoundedRectangle(cornerRadius:12))
            } else { Label("查看图片",systemImage:"photo") }
        }
        .task(id:file.id) {
            image=nil
            guard let load else{return}
            let result=await load(file)
            if !Task.isCancelled {image=result}
        }.onDisappear { image=nil }
    }
}

extension AppModel {
    /// No unauthenticated AsyncImage, remote URI, disk path or cross-origin redirect.
    /// The visible conversation and the login must still be current after the await.
    @MainActor func historyImageLoader(agent:String, sid:String?, dot:Bool) -> (@MainActor (AttachmentItem) async -> CGImage?)? {
        let bound=client
        guard let sid, !sid.isEmpty, sid != ".", sid != "..", authenticated, !locked,
              bound.cookie?.isEmpty == false else {return nil}
        return { [weak self] file in
            guard let self else{return nil}
            @MainActor func permitted() -> Bool {
                self.authenticated && !self.locked && self.client.baseURL==bound.baseURL &&
                self.client.cookie==bound.cookie && self.chatPrivacyPermits(agent,sid) &&
                (dot ? self.dotSessionId : self.currentSessionId[agent]) == sid
            }
            guard permitted(),file.agent==agent,file.session_id==sid,file.kind=="image",
                  file.id.utf8.count==32,file.id.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}),
                  let size=file.size,(1...8_388_608).contains(size),
                  let segment=sid.addingPercentEncoding(withAllowedCharacters:.alphanumerics),
                  bound.baseURL.scheme?.lowercased()=="https" else{return nil}
            let req=bound.makeRequest("api/agents/"+agent+"/sessions/"+segment+"/attachments/"+file.id+"/download?inline=1",timeout:12)
            guard let thumb=await NexusThumbnailWire.read(req,size:size),permitted(),!Task.isCancelled else{return nil}
            return thumb
        }
    }
}


// Keep bounded transport and thumbnail decoding off the UI executor.
private enum NexusThumbnailWire {
    static func read(_ req:URLRequest,size:Int) async -> CGImage? {
            let config=URLSessionConfiguration.ephemeral
            config.urlCache=nil;config.httpCookieStorage=nil;config.httpShouldSetCookies=false;config.urlCredentialStorage=nil
            let session=URLSession(configuration:config,delegate:NexusQuickNoRedirect(),delegateQueue:nil)
            defer {session.invalidateAndCancel()}
            do {
                let (stream,response)=try await session.bytes(for:req)
                guard let h=response as? HTTPURLResponse,h.url==req.url,h.statusCode==200,
                      h.mimeType=="image/jpeg" || h.mimeType=="image/png",
                      h.expectedContentLength < 0 || h.expectedContentLength==Int64(size) else{return nil}
                var bytes=Data();bytes.reserveCapacity(size)
                for try await b in stream {guard bytes.count<size,!Task.isCancelled else{return nil};bytes.append(b)}
                guard bytes.count==size,!Task.isCancelled,
                      let source=CGImageSourceCreateWithData(bytes as CFData,nil) else{return nil}
                return CGImageSourceCreateThumbnailAtIndex(source,0,[
                    kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceCreateThumbnailWithTransform:true,
                    kCGImageSourceThumbnailMaxPixelSize:360] as CFDictionary)
            }catch{return nil}
    }
}
