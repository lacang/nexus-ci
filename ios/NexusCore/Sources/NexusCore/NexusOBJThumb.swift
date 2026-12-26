import Foundation
import SwiftUI
import CoreGraphics

/// Make an actual thumbnail from the validated, normalized local geometry.
/// The store assigns an immutable UUID on every import; no cross-user paths or external materials.
private final class NexusOBJBitmap:NSObject,@unchecked Sendable {
    let cg:CGImage
    init(_ cg:CGImage){self.cg=cg}
}
private actor NexusOBJPreviewRenderer {
    static let shared=NexusOBJPreviewRenderer()
    let cache=NSCache<NSString,NexusOBJBitmap>()
    init(){cache.countLimit=16;cache.totalCostLimit=2*1024*1024}
    private struct Face {let a,b,c:CGPoint;let depth:Double;let light:CGFloat}
    func image(_ id:String)->NexusOBJBitmap? {
        guard UUID(uuidString:id) != nil,!Task.isCancelled else{return nil}
        if let hit=cache.object(forKey:id as NSString){return hit}
        guard let mesh=AvatarAssetStore.load(id),mesh.indices.count>=3 else{return nil}
        let yaw=0.31,pitch=0.13,cy=cos(yaw),sy=sin(yaw),cx=cos(pitch),sx=sin(pitch)
        struct V{let x,y,z:Double}
        let v=mesh.vertices.map{p->V in
            let x=Double(p.x),y=Double(p.y),z=Double(p.z),zr = -sy*x+cy*z
            return V(x:cy*x+sy*z,y:cx*y-sx*zr,z:sx*y+cx*zr)
        }
        guard let first=v.first else{return nil}
        var xmin=first.x,xmax=first.x,ymin=first.y,ymax=first.y
        for t in v {xmin=min(xmin,t.x);xmax=max(xmax,t.x);ymin=min(ymin,t.y);ymax=max(ymax,t.y)}
        let span=max(xmax-xmin,ymax-ymin)
        guard span.isFinite,span>1e-8 else{return nil}
        let side=160,scale=140.0/span,mx=(xmin+xmax)/2,my=(ymin+ymax)/2
        func pt(_ t:V)->CGPoint{CGPoint(x:80+(t.x-mx)*scale,y:80+(t.y-my)*scale)}
        var faces=[Face]();faces.reserveCapacity(mesh.indices.count/3)
        for i in stride(from:0,to:mesh.indices.count-2,by:3) {
            if i%300==0,Task.isCancelled{return nil}
            let a=v[Int(mesh.indices[i])],b=v[Int(mesh.indices[i+1])],c=v[Int(mesh.indices[i+2])]
            let ux=b.x-a.x,uy=b.y-a.y,uz=b.z-a.z,vx=c.x-a.x,vy=c.y-a.y,vz=c.z-a.z
            let nx=uy*vz-uz*vy,ny=uz*vx-ux*vz,nz=ux*vy-uy*vx
            let norm=sqrt(nx*nx+ny*ny+nz*nz)
            guard norm>1e-12,abs(nz)>1e-12 else{continue}
            // Both windings render for common author-created meshes; light the visible normal.
            let dir=nz<0 ? -1.0:1.0,dot=dir*(-0.36*nx+0.52*ny+0.77*nz)/norm
            faces.append(Face(a:pt(a),b:pt(b),c:pt(c),depth:(a.z+b.z+c.z)/3,light:CGFloat(0.38+0.62*max(0,min(1,dot)))))
        }
        guard !faces.isEmpty,!Task.isCancelled,let ctx=CGContext(data:nil,width:side,height:side,bitsPerComponent:8,bytesPerRow:side*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return nil}
        faces.sort{$0.depth<$1.depth}
        ctx.setShouldAntialias(true)
        for (i,f) in faces.enumerated(){
            if i%128==0,Task.isCancelled{return nil}
            ctx.setFillColor(gray:f.light,alpha:1)
            ctx.beginPath();ctx.move(to:f.a);ctx.addLine(to:f.b);ctx.addLine(to:f.c);ctx.closePath();ctx.fillPath()
        }
        guard let cg=ctx.makeImage(),!Task.isCancelled else{return nil}
        let value=NexusOBJBitmap(cg);cache.setObject(value,forKey:id as NSString,cost:side*side*4);return value
    }
}
struct NexusOBJThumb:View {
    let asset:String,tint:Color
    @State private var resolved:String?
    @State private var image:NexusOBJBitmap?
    var body:some View{
        Group{
            if resolved==asset,let image{
                Image(decorative:image.cg,scale:1,orientation:.up).resizable().scaledToFit().colorMultiply(tint)
            }else if resolved==asset{Text("模型缺失").font(.caption2).foregroundStyle(.secondary)}
            else{Color.clear}
        }.task(id:asset) {
            let key=asset,bitmap=await NexusOBJPreviewRenderer.shared.image(asset)
            guard !Task.isCancelled else{return};image=bitmap;resolved=key
        }
    }
}
