#if os(iOS)
import SceneKit
import UIKit
import simd

enum CloudHull {
    typealias V = SIMD3<Float>
    static func grid(_ n:Int,_ rows:Int,point:(Float,Float)->V)->SCNGeometry {
        var positions = [SCNVector3](), normals = [SCNVector3](), tex = [CGPoint]()
        var indices = [Int32]()
        let step:Float = 0.0003
        for y in 0...rows {
            let v = Float(y)/Float(rows)
            for x in 0...n {
                let u = Float(x)/Float(n)
                let p = point(u,v)
                let b = max(0.0005,min(0.9995,v))
                let du = point(u+step,b)-point(u-step,b)
                let dv = point(u,b+step)-point(u,b-step)
                let normal = simd_normalize(simd_cross(du,dv))
                positions.append(SCNVector3(p.x,p.y,p.z))
                normals.append(SCNVector3(normal.x,normal.y,normal.z))
                tex.append(CGPoint(x:CGFloat(u),y:CGFloat(1-v)))
                if x<n && y<rows {
                    let i = Int32(y*(n+1)+x), j = i+Int32(n+1)
                    indices += [i,i+1,j,j,i+1,j+1]
                }
            }
        }
        return SCNGeometry(sources:[SCNGeometrySource(vertices:positions),SCNGeometrySource(normals:normals),SCNGeometrySource(textureCoordinates:tex)],elements:[SCNGeometryElement(indices:indices,primitiveType:.triangles)])
    }
    static func build(_ kind:Int,detail:Int)->SCNGeometry {
        let k:Float = [0,6,4,3,10,5][kind]
        let depth:Float = [0,0.086,0.145,0.12,0.052,0.165][kind]
        return grid(detail,detail/2) { u,v in
            let a = u * 2 * Float.pi, b = (v-0.5)*Float.pi
            let x = sin(a)*cos(b), y = sin(b), z = cos(a)*cos(b)
            let r2 = x*x+y*y
            let t = atan2(x,y)
            let phase = k*t + (kind == 1 ? 0.37*sin(3*t)+0.24 : 0)
            let ripple = cos(phase)-0.16*cos(2*phase)
            let width = 1 + depth*r2*r2*ripple
            let soft = kind == 1 ? 1 - 0.055*y + 0.026*x : 1
            return V(x*width*soft,y*width*0.985,z*(0.795 + depth*r2*0.4*ripple))
        }
    }
    static func crown()->SCNGeometry {
        // Closed ring with a curved five-point rim, inner wall and rolled edges.
        grid(100,36) { u,v in
            let a = u*2*Float.pi, t = (v-0.25)*2*Float.pi
            let crest = pow((1+cos(a*5))*0.5,Float(2.2))
            let h = 0.217+0.201*crest
            let y = h*(0.5+0.5*tanh(2.5*sin(t))/tanh(Float(2.5)))
            let r = 0.373+0.095*pow(max(0,y)/0.418,Float(1.5))+0.022*cos(t)
            return V(r*sin(a),y,r*cos(a))
        }
    }
}
#endif
