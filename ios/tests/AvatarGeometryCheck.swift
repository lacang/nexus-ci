// Run on an Apple Swift host (or any Swift Foundation toolchain):
// swiftc ios/NexusCore/Sources/NexusCore/AvatarGeometry.swift ios/tests/AvatarGeometryCheck.swift -o /tmp/nexus-avatar-check && /tmp/nexus-avatar-check
import Foundation
@main struct AvatarGeometryCheck {
    static func assert(_ mesh: AvatarGeometry.Mesh, _ label: String, euler: Int) {
        precondition(mesh.indices.count % 3 == 0 && mesh.vertices.count == mesh.normals.count,label)
        precondition(mesh.indices.allSatisfy { $0 >= 0 && Int($0)<mesh.vertices.count },label)
        precondition(mesh.vertices.allSatisfy{ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite },label)
        precondition(mesh.normals.allSatisfy { abs($0.magnitude-1)<0.002 },label)
        var edges=[String:Int]()
        var volume:Double=0
        for i in stride(from:0,to:mesh.indices.count,by:3) {
            let a=mesh.indices[i],b=mesh.indices[i+1],c=mesh.indices[i+2]
            let p=mesh.vertices[Int(a)],q=mesh.vertices[Int(b)],r=mesh.vertices[Int(c)]
            precondition((q-p).cross(r-p).magnitude>0.0000001,"degenerate "+label)
            let cross=q.cross(r)
            volume += Double(p.x*cross.x+p.y*cross.y+p.z*cross.z)/6
            for edge in [(a,b),(b,c),(c,a)] {
                let key="\(min(edge.0,edge.1)):\(max(edge.0,edge.1))"
                edges[key,default:0]+=1
            }
        }
        precondition(edges.values.allSatisfy{$0==2},"open mesh "+label)
        precondition(mesh.vertices.count-edges.count+mesh.indices.count/3==euler,"topology "+label)
        precondition(volume>0,"reversed winding "+label)
        print("PASS \(label) V=\(mesh.vertices.count) F=\(mesh.indices.count/3)")
    }
    static func main() {
        for i in 0..<AvatarGeometry.bodyCount { assert(AvatarGeometry.body(i),"body \(i)",euler:2) }
        assert(AvatarGeometry.crown(),"crown",euler:0)
        assert(AvatarGeometry.body(-999),"invalid body fallback",euler:2)
        precondition(AvatarGeometry.index(Int.max,3,fallback:2)==2)
        precondition(AvatarGeometry.index(Int.min,3)==0)
        print("PASS 10 watertight meshes and two migration bounds")
    }
}
