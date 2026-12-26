// Offline contract + persistence test. No network request or credentials.
 // swiftc ios/NexusCore/Sources/NexusCore/NexusImageWork.swift ios/tests/NexusImageContractCheck.swift -o /tmp/nexus-image-check && /tmp/nexus-image-check
import Foundation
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
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("nexus-image-check-"+UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let a=NexusGeneratedImage(id:UUID(),created:Date(),templateID:"t",templateName:"test",subject:"",prompt:"a",modelName:"m",options:custom,isEdit:false)
        let b=NexusGeneratedImage(id:UUID(),created:Date().addingTimeInterval(1),templateID:"t",templateName:"test",subject:"",prompt:"b",modelName:"m",options:custom,isEdit:false)
        try NexusImageHistory.save(Data([1]),record:a,root:root);try NexusImageHistory.save(Data([2]),record:b,root:root)
        precondition(NexusImageHistory.list(root:root).map(\.id)==[b.id,a.id])
        let recovered=try Data(contentsOf:NexusImageHistory.imageURL(a,root:root)!)
        precondition(recovered==Data([1]))
        do {try NexusImageHistory.save(Data([9]),record:a,root:root);preconditionFailure("overwritten history")} catch {}
        print("PASS offline request contract, same-origin protection, multi-reference body, and immutable history")
    }
}
