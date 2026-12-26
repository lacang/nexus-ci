import Foundation

/// Bounded decode of build-time original meshes. Zero downloads and zero runtime mesh authoring.
enum NexusHumanMesh {
    private static let hiFace=decode(NexusHumanMeshData.faceFull)
    private static let loFace=decode(NexusHumanMeshData.faceEconomy)
    private static let hiFringe=decode(NexusHumanMeshData.fringeFull)
    private static let loFringe=decode(NexusHumanMeshData.fringeEconomy)
    static func face(full:Bool)->AvatarGeometry.Mesh? {full ? hiFace:loFace}
    static func fringe(full:Bool)->AvatarGeometry.Mesh? {full ? hiFringe:loFringe}
    static func decode(_ text:String)->AvatarGeometry.Mesh?{
        guard text.utf8.count<=45000,let source=Data(base64Encoded:text,options:.ignoreUnknownCharacters),source.count>=4 else{return nil}
        let bytes=[UInt8](source)
        func u16(_ offset:Int)->UInt16{UInt16(bytes[offset]) | UInt16(bytes[offset+1])<<8}
        func scalar(_ offset:Int)->Float{Float(Int16(bitPattern:u16(offset)))/32767}
        let vc=Int(u16(0)),tc=Int(u16(2))
        guard (3...1500).contains(vc),(1...2500).contains(tc),4+12*vc+6*tc==bytes.count else{return nil}
        var ps=[AvatarGeometry.V](),ns=[AvatarGeometry.V](),indices=[Int32]()
        ps.reserveCapacity(vc);ns.reserveCapacity(vc);indices.reserveCapacity(3*tc)
        for j in 0..<vc{
            let i=4+j*12
            ps.append(.init(x:scalar(i),y:scalar(i+2),z:scalar(i+4)))
            let n=AvatarGeometry.V(x:scalar(i+6),y:scalar(i+8),z:scalar(i+10))
            guard (0.985...1.015).contains(n.magnitude) else{return nil}
            ns.append(n.unit)
        }
        for j in 0..<(tc*3){
            let ix=Int32(u16(4+vc*12+j*2))
            guard Int(ix)<vc else{return nil}
            indices.append(ix)
        }
        return .init(vertices:ps,indices:indices,normals:ns)
    }
}
