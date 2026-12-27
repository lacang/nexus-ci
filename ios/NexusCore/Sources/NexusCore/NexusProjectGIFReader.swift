import Foundation
import CryptoKit

struct NexusProjectGIFRow:Decodable,Identifiable {
    let project_id:String,asset_id:String,sha256:String,name:String,mime:String
    let size_bytes:Int,stored_at:Int64,frames:Int
    var id:String {asset_id}
    func valid(_ project:String)->Bool {
        project_id==project && !project.isEmpty && project.count<=200 && asset_id==sha256 &&
        sha256.utf8.count==64 && sha256.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)} &&
        mime=="image/gif" && (2...48).contains(frames) && (14...8*1024*1024).contains(size_bytes) &&
        stored_at>0 && name.count<=120 && name.lowercased().hasSuffix(".gif") &&
        !name.contains("/") && !name.contains("\\") && !name.unicodeScalars.contains{$0.value<32 || $0.value==127}
    }
    func matches(_ bytes:Data)->Bool {
        guard bytes.count==size_bytes,SHA256.hash(data:bytes).map({String(format:"%02x",$0)}).joined()==sha256,
              let anim=NexusProviderGIF.validated(bytes),anim.frameCount==frames,anim.bytes==bytes else{return false}
        return true
    }
}
/// Project asset reads share the same authenticated, bounded, no-redirect path.
/// This avoids mixing a generic API data request with a private file download.
enum NexusProjectAssetReader {
    private final class NoRedirect:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
        func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void){completionHandler(nil)}
    }
    static func get(_ client:APIClient,_ path:String,_ mime:String,limit:Int) async throws->Data {
        let url=client.baseURL
        guard url.scheme?.lowercased()=="https",url.host != nil,url.user==nil,url.password==nil,
              url.query==nil,url.fragment==nil,client.cookie?.isEmpty==false else{throw APIError.noCredential}
        var req=client.makeRequest(path);req.setValue(mime,forHTTPHeaderField:"Accept")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let cfg=URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage=nil;cfg.httpShouldSetCookies=false;cfg.urlCache=nil;cfg.urlCredentialStorage=nil
        let session=URLSession(configuration:cfg,delegate:NoRedirect(),delegateQueue:nil)
        defer{session.invalidateAndCancel()}
        let (stream,resp)=try await session.bytes(for:req)
        guard let http=resp as? HTTPURLResponse,http.url==req.url else{throw APIError.invalidResponse}
        guard http.statusCode==200 else{throw APIError.http(http.statusCode,"")}
        guard http.mimeType?.lowercased()==mime,http.expectedContentLength<=Int64(limit) else{throw APIError.invalidResponse}
        var data=Data();if http.expectedContentLength>0 {data.reserveCapacity(Int(http.expectedContentLength))}
        for try await value in stream {guard data.count<limit else{throw APIError.invalidResponse};data.append(value)}
        try Task.checkCancellation();return data
    }
}

enum NexusProjectGIFReader {
    private struct Listing:Decodable {let assets:[NexusProjectGIFRow]}
    static func list(_ client:APIClient,project:String) async throws->[NexusProjectGIFRow] {
        guard !project.isEmpty,project.count<=200,let q=projectImageQuery(project) else{throw APIError.invalidResponse}
        let data=try await NexusProjectAssetReader.get(client,"api/project-gifs/v1?project_id="+q,"application/json",limit:512*1024)
        let rows=try JSONDecoder().decode(Listing.self,from:data).assets
        guard rows.count<=256,rows.allSatisfy({$0.valid(project)}),Set(rows.map(\.id)).count==rows.count else{throw APIError.invalidResponse}
        return rows
    }
    static func content(_ client:APIClient,project:String,item:NexusProjectGIFRow) async throws->Data {
        guard item.valid(project),let q=projectImageQuery(project),let id=projectImageQuery(item.asset_id) else{throw APIError.invalidResponse}
        let data=try await NexusProjectAssetReader.get(client,"api/project-gifs/v1/content?project_id="+q+"&asset_id="+id,"image/gif",limit:item.size_bytes)
        guard item.matches(data) else{throw APIError.invalidResponse};return data
    }
}

enum NexusProjectPNGReader {
    private struct Listing:Decodable {let assets:[NexusProjectImageAsset]}
    static func list(_ client:APIClient,project:String) async throws->[NexusProjectImageAsset] {
        guard !project.isEmpty,project.count<=200,let q=projectImageQuery(project) else{throw APIError.invalidResponse}
        let data=try await NexusProjectAssetReader.get(client,"api/project-images/v1?project_id="+q,"application/json",limit:1024*1024)
        let rows=try JSONDecoder().decode(Listing.self,from:data).assets
        guard rows.count<=512,rows.allSatisfy({$0.valid(for:project)}),Set(rows.map(\.id)).count==rows.count else{throw APIError.invalidResponse}
        return rows
    }
    static func content(_ client:APIClient,project:String,item:NexusProjectImageAsset) async throws->Data {
        guard item.valid(for:project),let q=projectImageQuery(project),let id=projectImageQuery(item.asset_id) else{throw APIError.invalidResponse}
        let data=try await NexusProjectAssetReader.get(client,"api/project-images/v1/content?project_id="+q+"&asset_id="+id,"image/png",limit:item.size_bytes)
        guard item.matches(data) else{throw APIError.invalidResponse}
        return data
    }
}
