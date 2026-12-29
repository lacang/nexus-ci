import Foundation
import CryptoKit

/// Ephemeral confirmation: do not persist a previous grant, cookie or raw route URL.
struct NexusQuickRecipient:Equatable {
    let thread:UUID,server:String,provider:String,model:String,base:String,ownerHash:String
    let visibleRows:[UUID]
    let contentMarks:[String]
    let host:String
    var outgoingMark:String = ""
    static func hash(_ text:String)->String{SHA256.hash(data:Data(text.utf8)).map{String(format:"%02x",$0)}.joined()}
    var endpointHash:String{Self.hash(ownerHash+"\n"+server+"\n"+provider+"\n"+base)}
    var request:[String:String]{["provider":provider,"model":model,"base_url":base]}
    func needsConsent(lastProvider:String,previousEndpoint:String?,hasHistory:Bool)->Bool{
        hasHistory && (lastProvider != provider || previousEndpoint != endpointHash)
    }
    static let historyRows=512
    static let historyBytes=3_500_000
    static func historyText(_ text:String)->String {String(text.prefix(200_000))}
    /// Same candidate projection is hashed for consent and serialized on the wire.
    /// Keep a user-selected small history window; automatic mode has a bounded
    /// local envelope, and the server selects the actual declared model budget.
    static func projected<T>(_ rows:[T],floor:UUID?,turns:Int,id:(T)->UUID,text:(T)->String)->[T] {
        let eligible:[T]
        if let floor {guard let i=rows.firstIndex(where:{id($0)==floor}) else{return []};eligible=Array(rows[i...])}
        else {eligible=rows}
        let maxRows=turns>0 ? min(10,turns)*2 : historyRows
        var output:[T]=[],bytes=0
        for row in eligible.suffix(maxRows).reversed() {
            let count=historyText(text(row)).utf8.count
            if bytes+count>historyBytes {break}
            bytes+=count;output.append(row)
        }
        return Array(output.reversed())
    }
    static func bounded<T>(_ rows:[T],floor:UUID?,turns:Int,id:(T)->UUID)->[T]{
        let n=min(10,max(1,turns==0 ? 5:turns))*2
        if let floor{guard let i=rows.firstIndex(where:{id($0)==floor})else{return []};return Array(rows[i...].suffix(n))}
        return Array(rows.suffix(n))
    }
}
struct NexusQuickHistoryGrant {
    let recipient:NexusQuickRecipient
    let includeRecent:Bool
}

final class NexusQuickNoRedirect:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void){completionHandler(nil)}
}
/// Session creation, stop and deletion use the same authenticated client snapshot; do not
/// follow redirects or retain response bodies in shared caches. No arbitrary URL parameter.
enum NexusQuickSessionWire {
    static func request(_ client:APIClient,path:String,method:String,body:Data?,timeout:TimeInterval=12) async throws->Data {
        guard client.baseURL.scheme?.lowercased()=="https", client.baseURL.host != nil else{throw APIError.noCredential}
        let req=client.makeRequest(path,method:method,body:body,timeout:timeout)
        let cfg=URLSessionConfiguration.ephemeral;cfg.httpCookieStorage=nil;cfg.httpShouldSetCookies=false;cfg.urlCache=nil;cfg.urlCredentialStorage=nil
        let session=URLSession(configuration:cfg,delegate:NexusQuickNoRedirect(),delegateQueue:nil)
        defer{session.invalidateAndCancel()}
        let (bytes,resp)=try await session.bytes(for:req)
        guard let http=resp as? HTTPURLResponse,http.url==req.url else{throw APIError.invalidResponse}
        guard (200..<300).contains(http.statusCode) else{throw APIError.http(http.statusCode,"本轮会话请求未获确认（HTTP \(http.statusCode)）")}
        guard http.expectedContentLength<=256*1024 else{throw APIError.invalidResponse}
        var data=Data()
        for try await byte in bytes {guard data.count<256*1024 else{throw APIError.invalidResponse};data.append(byte)}
        return data
    }
}
