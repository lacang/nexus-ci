// Offline contract + persistence test. No network request or credentials.
 // swiftc ios/NexusCore/Sources/NexusCore/NexusImageWork.swift ios/tests/NexusImageContractCheck.swift -o /tmp/nexus-image-check && /tmp/nexus-image-check
import Foundation
#if canImport(ImageIO)
import ImageIO
import CoreGraphics
#endif
@main struct NexusImageContractCheck {
    static func main() throws {
        let gen="https://example.test/v1/images/generations", edit="https://example.test/v1/images/edits"
        precondition(NexusImageRequest.endpoint(gen) != nil)
        for bad in ["http://example.test","https://user:secret@example.test","https://example.test/?key=a","https://example.test/#token","https:///broken"] {
            precondition(NexusImageRequest.endpoint(bad)==nil,bad)
        }
        precondition(NexusImageRequest.sameOrigin(gen,edit))
        precondition(!NexusImageRequest.sameOrigin(gen,"https://other.test/v1/images/edits"))
        precondition(!NexusImageRequest.sameOrigin(gen,"https://example.test:8443/v1/images/edits"))
        let defaults=try NexusImageRequest.make(generations:gen,edits:edit,model:"test-model",key:"test-key-placeholder",prompt:"离线测试",options:NexusImageOptions())
        let json=try JSONSerialization.jsonObject(with:defaults.httpBody!) as! [String:Any]
        precondition(defaults.httpMethod=="POST" && json["size"]==nil && json["quality"]==nil && json["n"] as? Int==1)
        let custom=NexusImageOptions(size:"1536x1024",quality:"high",count:2)
        let rq=try NexusImageRequest.make(generations:gen,edits:edit,model:"test-model",key:"test-key-placeholder",prompt:"mock",options:custom,references:[Data([1,2,3]),Data([4,5,6])])
        precondition(rq.url?.absoluteString==edit)
        let body=String(decoding:rq.httpBody!,as:UTF8.self)
        precondition(body.contains("name=\"image[]\"") && body.contains("reference-2.png") && body.contains("1536x1024"))
        do {
            _=try NexusImageRequest.make(generations:gen,edits:"https://other.test/v1/images/edits",model:"test",key:"test",prompt:"mock",options:custom,references:[Data([1])])
            preconditionFailure("cross-origin editing key leak")
        } catch NexusImageRequestError.configuration {}
        do {
            _=try NexusImageRequest.make(generations:gen,edits:edit,model:"test",key:"test",prompt:"mock",options:custom,references:[Data([1]),Data([2])],mask:Data([3]))
            preconditionFailure("mask on multiple images")
        } catch NexusImageRequestError.references {}
        let jobs=NexusImageJobSettings(statusEndpoint:"https://example.test/v1/image-jobs/status",cancelEndpoint:"https://example.test/v1/image-jobs/cancel")
        precondition(jobs.valid(for:gen))
        let poll=try jobs.request(submit:gen,key:"fixture",jobID:"job_123",cancel:false)
        precondition(poll.httpMethod=="GET" && URLComponents(url:poll.url!,resolvingAgainstBaseURL:false)?.queryItems?.first?.value=="job_123")
        let cancel=try jobs.request(submit:gen,key:"fixture",jobID:"job_123",cancel:true)
        let cancelBody=try JSONSerialization.jsonObject(with:cancel.httpBody!) as! [String:Any]
        precondition(cancel.httpMethod=="POST" && cancelBody["job_id"] as? String=="job_123")
        let running=try NexusImageJobReceipt.decode(Data(#"{"job_id":"job_123","status":"running","progress":37}"#.utf8),expectedID:"job_123")
        precondition(running.status == .running && running.progress==37)
        let pending=try NexusImageJobReceipt.decode(Data(#"{"job_id":"job_123","status":"cancelling"}"#.utf8))
        precondition(pending.status != .cancelled && pending.progress==nil)
        let confirmed=try NexusImageJobReceipt.decode(Data(#"{"job_id":"job_123","status":"cancelled"}"#.utf8))
        precondition(confirmed.status == .cancelled)
        do{_=try NexusImageJobReceipt.decode(Data(#"{"job_id":"other","status":"cancelled"}"#.utf8),expectedID:"job_123");preconditionFailure("job ID mismatch accepted")}catch NexusImageRequestError.malformed{}
        do{_=try jobs.request(submit:gen,key:"fixture",jobID:"../other",cancel:false);preconditionFailure("path injection accepted")}catch NexusImageRequestError.configuration{}
        let foreign=NexusImageJobSettings(statusEndpoint:"https://other.test/status",cancelEndpoint:nil)
        precondition(!foreign.valid(for:gen))
        print("PASS optional async image job contract: real IDs, status, cancellation receipt, same origin")
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("nexus-image-check-"+UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let a=NexusGeneratedImage(id:UUID(),created:Date(),templateID:"t",templateName:"test",subject:"",prompt:"a",modelName:"m",options:custom,isEdit:false)
        let b=NexusGeneratedImage(id:UUID(),created:Date().addingTimeInterval(1),templateID:"t",templateName:"test",subject:"",prompt:"b",modelName:"m",options:custom,isEdit:false)
        try NexusImageHistory.save(Data([1]),record:a,root:root);try NexusImageHistory.save(Data([2]),record:b,root:root)
        precondition(NexusImageHistory.list(root:root).map(\.id)==[b.id,a.id])
        let recovered=try Data(contentsOf:NexusImageHistory.imageURL(a,root:root)!)
        precondition(recovered==Data([1]))
        do {try NexusImageHistory.save(Data([9]),record:a,root:root);preconditionFailure("overwritten history")} catch {}
        #if canImport(ImageIO)
        let context=CGContext(data:nil,width:500,height:320,bitsPerComponent:8,bytesPerRow:500*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue|CGBitmapInfo.byteOrder32Big.rawValue)!
        context.setFillColor(red:0.8,green:0.25,blue:0.1,alpha:1)
        context.fill(CGRect(x:0,y:0,width:500,height:320))
        let original=NexusImageService.encodePNG(context.makeImage()!)!
        for placement in NexusImageCanvas.Placement.allCases {
            let size="1536x1024"
            let prepared=try NexusImageCanvas.prepare(original,size:size,placement:placement)
            precondition(NexusImageCanvas.sourceSize(prepared.canvas)?.0==1536)
            precondition(NexusImageCanvas.sourceSize(prepared.mask)?.1==1024)
            precondition(NexusImageService.maskCompatible(prepared.mask,reference:prepared.canvas))
            let rect=NexusImageCanvas.contentRect(sourceWidth:500,sourceHeight:320,size:size,placement:placement)!
            precondition(rect.width<=500 && rect.height<=320)
            switch placement {
            case .left:precondition(rect.maxX==1536)
            case .right:precondition(rect.minX==0)
            case .top:precondition(rect.minY==0)
            case .bottom:precondition(rect.maxY==1024)
            case .center:precondition(rect.midX==768 && rect.midY==512)
            }
        }
        print("PASS 5 real local canvas/mask preparations and geometry anchors")
        context.setFillColor(red:0.1,green:0.7,blue:0.9,alpha:1)
        context.fill(CGRect(x:0,y:0,width:500,height:320))
        let other=NexusImageService.encodePNG(context.makeImage()!)!
        let gif=try NexusImageGIF.build([original,other],delay:0.38)
        let gifSource=CGImageSourceCreateWithData(gif as CFData,nil)!
        precondition(CGImageSourceGetCount(gifSource)==2)
        precondition(CGImageSourceCreateImageAtIndex(gifSource,0,nil)?.width==384)
        do {_=try NexusImageGIF.build([original]);preconditionFailure("single frame accepted as animated GIF")}catch NexusImageRequestError.references{}
        print("PASS 2-frame native GIF and single-frame rejection")
        #endif
        print("PASS offline request contract, same-origin protection, multi-reference body, and immutable history")
    }
}
