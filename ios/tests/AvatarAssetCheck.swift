// Run on Apple Swift host, no renderer, no network:
// swiftc ios/NexusCore/Sources/NexusCore/AvatarGeometry.swift ios/NexusCore/Sources/NexusCore/AvatarAsset.swift ios/tests/AvatarAssetCheck.swift -o /tmp/nexus-obj-check && /tmp/nexus-obj-check
import Foundation

@main struct AvatarAssetCheck {
    static let tetra="""
v 0 0 0
v 1 0 0
v 0 1 0
v 0 0 1
f 1 3 2
f 1 2 4
f 1 4 3
f 2 3 4
"""
    static let quad="""
o original
v 0 0 0
v 1 0 0
v 1 1 0
v 0 1 0
vt 0 0
vt 1 0
vt 1 1
vt 0 1
vn 0 0 1
f 1/1/1 2/2/1 3/3/1 4/4/1
"""
    static func reject(_ label:String,_ data:Data) {
        do {_=try AvatarAssetParser.parse(data);preconditionFailure("accepted \(label)")}
        catch {print("PASS reject \(label)")}
    }
    static func main() throws {
        let a=try AvatarAssetParser.parse(Data(tetra.utf8))
        precondition(a.vertices.count==4 && a.indices.count==12 && a.normals.allSatisfy{abs($0.magnitude-1)<0.001})
        let b=try AvatarAssetParser.parse(Data(quad.utf8))
        precondition(b.vertices.count==4 && b.indices.count==6)
        print("PASS tetra and textured-index quad (ignored UV/normal, pure geometry)")
        reject("oversize",Data(repeating:65,count:AvatarAssetParser.maxBytes+1))
        reject("NUL",Data([0,1,2]))
        reject("material path",Data((tetra+"\nmtllib ../../secret.mtl").utf8))
        reject("use material",Data((tetra+"\nusemtl other").utf8))
        reject("metadata path",Data((tetra+"\no ../anything").utf8))
        reject("nonfinite",Data(tetra.replacingOccurrences(of:"v 1 0 0",with:"v nan 0 0").utf8))
        reject("large coordinate",Data(tetra.replacingOccurrences(of:"v 1 0 0",with:"v 9999999 0 0").utf8))
        reject("negative index",Data(tetra.replacingOccurrences(of:"f 1 3 2",with:"f -1 3 2").utf8))
        reject("index overflow",Data(tetra.replacingOccurrences(of:"f 1 3 2",with:"f 2147483648 3 2").utf8))
        reject("duplicate vertex face",Data(tetra.replacingOccurrences(of:"f 1 3 2",with:"f 1 1 2").utf8))
        reject("orphan vertex",Data((tetra+"\nv 2 2 2").utf8))
        reject("collinear face",Data("v 0 0 0\nv 1 0 0\nv 2 0 0\nf 1 2 3".utf8))
        reject("missing UV",Data(quad.replacingOccurrences(of:"1/1/1",with:"1/9/1").utf8))
        reject("long line",Data((tetra+"\n#"+String(repeating:"x",count:513)).utf8))
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent("avatar-import-check-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        defer{try? FileManager.default.removeItem(at:dir)}
        let good=dir.appendingPathComponent("valid.obj")
        try Data(tetra.utf8).write(to:good)
        let selected=try AvatarAssetStore.readBounded(good)
        precondition(selected==Data(tetra.utf8))
        let link=dir.appendingPathComponent("link.obj")
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:good)
        do {_=try AvatarAssetStore.readBounded(link);preconditionFailure("symlink accepted")} catch {}
        let text=dir.appendingPathComponent("wrong.txt")
        try selected.write(to:text)
        do {_=try AvatarAssetStore.readBounded(text);preconditionFailure("wrong extension accepted")} catch {}
        let json=dir.appendingPathComponent("profile.json")
        try Data("{\"schemaVersion\":1}".utf8).write(to:json)
        let config=try AvatarAssetStore.readBounded(json,fileExtension:"json",limit:64)
        precondition(config==Data("{\"schemaVersion\":1}".utf8))
        do {_=try AvatarAssetStore.readBounded(json,fileExtension:"json",limit:4);preconditionFailure("profile size limit bypassed")}catch {}
        precondition(AvatarAssetStore.load("../anything")==nil)
        print("PASS file-extension, symlink, path-ID boundaries")
    }
}
