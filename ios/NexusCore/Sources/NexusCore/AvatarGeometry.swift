import Foundation

// Portable, deterministic mesh recipe. No shader deformation or downloaded assets.
// Surface coordinates use y as up and +z as the face/camera direction.
enum AvatarGeometry {
    struct V {
        let x: Float, y: Float, z: Float
        static func - (a: V, b: V) -> V { V(x:a.x-b.x,y:a.y-b.y,z:a.z-b.z) }
        static func + (a: V, b: V) -> V { V(x:a.x+b.x,y:a.y+b.y,z:a.z+b.z) }
        func cross(_ b: V) -> V { V(x:y*b.z-z*b.y,y:z*b.x-x*b.z,z:x*b.y-y*b.x) }
        var magnitude: Float { sqrt(x*x+y*y+z*z) }
        var unit: V {
            let length = max(magnitude, 0.000001)
            return V(x:x/length,y:y/length,z:z/length)
        }
    }
    struct Mesh {
        let vertices: [V]
        let indices: [Int32]
        let normals: [V]
    }
    static let bodyCount = 8
    static let eyeCount = 8
    static let glassesCount = 6
    static let ornamentCount = 12
    static func index(_ value: Int, _ count: Int, fallback: Int = 0) -> Int {
        (0..<count).contains(value) ? value : fallback
    }

    // Full rounded petals, not a faceted star. Small phase and amplitude variations
    // give the default flower its soft, asymmetrical hand-sculpted contour.
    static func contour(_ body: Int, _ angle: Double) -> Double {
        let a = angle
        switch index(body,bodyCount) {
        case 1:
            let centers=[0.56,0.51,0.55,0.53,0.55,0.53]
            let radii=[0.48,0.49,0.47,0.49,0.45,0.47]
            let angles=[0.10,1.11,2.20,3.00,4.12,5.23]
            var radius=0.76
            // Each petal is a rounded lobe; smooth union rounds the valleys
            // without the pointy tips produced by one high-frequency cosine.
            for i in angles.indices {
                let d=a-angles[i], c=centers[i], r=radii[i]
                let inside=r*r-c*c*sin(d)*sin(d)
                guard inside>0 && cos(d)>0 else { continue }
                let petal=c*cos(d)+sqrt(inside), blend=0.13
                let h=max(blend-abs(radius-petal),0)/blend
                radius=max(radius,petal)+0.25*blend*h*h
            }
            return radius
        case 2: return 0.95 - 0.125*cos(4*a) + 0.014*cos(2*a)
        case 3: return 0.93 + 0.15*cos(3*a+Double.pi) + 0.018*cos(6*a)
        case 4: return 0.96 + 0.055*cos(10*a+0.42*sin(a)) + 0.023*cos(3*a+1.4)
        case 5: return 0.91 + 0.16*cos(5*a-0.08) + 0.025*cos(10*a)
        case 6: return 0.96 + 0.10*cos(2*a) + 0.045*cos(4*a+0.6)
        case 7: return 0.95 + 0.115*cos(4*a) + 0.018*cos(8*a)
        default: return 1.0
        }
    }
    static func position(body: Int, polar theta: Double, azimuth a: Double) -> V {
        let r = sin(theta), z = cos(theta)
        let s = 1.0 + (contour(body,a)-1.0)*pow(max(0,r),2.2)
        let x = sin(a)*r*s
        let y = cos(a)*r*s
        // Continuous front/back poles and thick center keep a sculptural, not stamped look.
        return V(x:Float(x), y:Float(y*0.97), z:Float(0.68*z))
    }
    static func body(_ type: Int, rings: Int = 48, steps: Int = 96) -> Mesh {
        let rings=max(8,rings), steps=max(12,steps)
        var vertices=[V(x:0,y:0,z:0.68)]
        var normals=[V(x:0,y:0,z:1)]
        var indices=[Int32]()
        let epsilon=0.0001
        for t in 1..<rings {
            let theta=Double.pi*Double(t)/Double(rings)
            for j in 0..<steps {
                let a=2*Double.pi*Double(j)/Double(steps)
                vertices.append(position(body:type,polar:theta,azimuth:a))
                let dp=position(body:type,polar:theta,azimuth:a+epsilon)-position(body:type,polar:theta,azimuth:a-epsilon)
                let dt=position(body:type,polar:theta+epsilon,azimuth:a)-position(body:type,polar:theta-epsilon,azimuth:a)
                normals.append(dp.cross(dt).unit)
            }
        }
        let back=Int32(vertices.count)
        vertices.append(V(x:0,y:0,z:-0.68)); normals.append(V(x:0,y:0,z:-1))
        func id(_ ring: Int, _ j: Int) -> Int32 { Int32(1+ring*steps+j%steps) }
        for j in 0..<steps { indices += [0,id(0,j+1),id(0,j)] }
        for r in 0..<(rings-2) {
            for j in 0..<steps {
                let a=id(r,j), b=id(r,j+1), c=id(r+1,j), d=id(r+1,j+1)
                indices += [a,b,c,b,d,c]
            }
        }
        for j in 0..<steps { indices += [id(rings-2,j),id(rings-2,j+1),back] }
        return Mesh(vertices:vertices,indices:indices,normals:normals)
    }

    static func crownHeight(_ angle: Double) -> Double {
        0.16 + (0.19+0.055*cos(angle))*pow(0.5+0.5*cos(4*angle),1.1)
    }
    // Connected, hollow crown; exterior, interior, softened lip and base are one
    // watertight surface. Four peaks surround the head; three visible from front.
    static func crown(steps: Int = 128) -> Mesh {
        let steps=max(16,steps)
        var vertices=[V](), indices=[Int32]()
        for layer in 0..<8 {
            for j in 0..<steps {
                let a=Double(j)*2*Double.pi/Double(steps), h=crownHeight(a)
                let r:Double, y:Double
                switch layer {
                case 0: r=0.355; y=0.0
                case 1: r=0.402; y=0.075
                case 2: r=0.446; y=h-0.017
                case 3: r=0.433; y=h+0.004
                case 4: r=0.409; y=h-0.006
                case 5: r=0.395; y=h-0.035
                case 6: r=0.362; y=0.07
                default: r=0.325; y=0.010
                }
                vertices.append(V(x:Float(r*sin(a)),y:Float(y),z:Float(r*cos(a))))
            }
        }
        func id(_ layer:Int,_ j:Int) -> Int32 { Int32((layer%8)*steps+j%steps) }
        for l in 0..<8 {
            for j in 0..<steps {
                let a=id(l,j), b=id(l,j+1), c=id(l+1,j), d=id(l+1,j+1)
                indices += [a,b,c,b,d,c]
            }
        }
        var sums=Array(repeating:V(x:0,y:0,z:0),count:vertices.count)
        for i in stride(from:0,to:indices.count,by:3) {
            let a=Int(indices[i]), b=Int(indices[i+1]), c=Int(indices[i+2])
            let n=(vertices[b]-vertices[a]).cross(vertices[c]-vertices[a])
            sums[a]=sums[a]+n; sums[b]=sums[b]+n; sums[c]=sums[c]+n
        }
        return Mesh(vertices:vertices,indices:indices,normals:sums.map{$0.unit})
    }
}
