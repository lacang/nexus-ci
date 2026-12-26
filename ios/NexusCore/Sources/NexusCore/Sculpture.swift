#if os(iOS)
import SwiftUI
import SceneKit
import UIKit

/// Persistent native scene. Changing a business state does not rebuild meshes,
/// discard the camera, restart the idle clock or drop the user's customization.
struct Sculpture: UIViewRepresentable {
    let style: Persona
    let mood: DotMood
    let still: Bool
    let feedback: Int

    final class Coordinator {
        var key = ""
        fileprivate var rig: AvatarRig?
        var mood: DotMood?
        var still: Bool?
        var feedback = 0
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> SCNView {
        let view=SCNView()
        view.backgroundColor = .clear
        view.isOpaque=false
        view.isUserInteractionEnabled=false
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond=30
        view.autoenablesDefaultLighting=false
        return view
    }
    func updateUIView(_ view: SCNView, context: Context) {
        let p=style.normalized
        let c=context.coordinator
        if c.key != p.renderKey || c.rig == nil {
            c.rig?.stop()
            let rig=AvatarRig(p)
            c.key=p.renderKey; c.rig=rig
            c.mood=nil; c.still=nil
            view.scene=rig.scene; view.pointOfView=rig.camera
        }
        let frozen=still || p.motion == 3
        if c.mood != mood || c.still != frozen {
            c.rig?.animate(mood: mood, still: frozen, style:p.motion)
            c.mood=mood; c.still=frozen
        }
        if c.feedback != feedback {
            c.feedback=feedback
            if !frozen { c.rig?.tap(variant: feedback % 3) }
        }
        view.rendersContinuously = !frozen
        view.isPlaying = !frozen
        if frozen { view.setNeedsDisplay() }
    }
    static func dismantleUIView(_ view: SCNView, coordinator: Coordinator) {
        view.isPlaying=false; view.rendersContinuously=false
        coordinator.rig?.stop()
        view.scene=nil; view.pointOfView=nil
        coordinator.rig=nil
    }
}

fileprivate final class AvatarRig {
    let scene=SCNScene()
    let camera=SCNNode()
    let motionRoot=SCNNode()
    let responseRoot=SCNNode()
    let doll=SCNNode()
    var eyes=[SCNNode]()
    var gazes=[SCNNode]()
    private var orbital:SCNNode?
    private var statusBars=[SCNNode]()
    private var articulated=[(node:SCNNode,rest:SCNVector3,kind:Int)]()
    private let ink=UIColor(red:0.026,green:0.028,blue:0.035,alpha:1)
    private let p: Persona
    private static let studio: UIImage = {
        // A compact equirectangular studio reflection map: large softboxes,
        // no external texture, network dependency, or model generation.
        let format=UIGraphicsImageRendererFormat()
        format.opaque=true; format.scale=1
        return UIGraphicsImageRenderer(size:CGSize(width:512,height:256),format:format).image { ctx in
            UIColor(white:0.14,alpha:1).setFill()
            ctx.fill(CGRect(x:0,y:0,width:512,height:256))
            let cg=ctx.cgContext, cs=CGColorSpaceCreateDeviceRGB()
            func box(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat,_ color:UIColor) {
                guard let gradient=CGGradient(colorsSpace:cs,colors:[color.cgColor,color.withAlphaComponent(0).cgColor] as CFArray,locations:[0,1]) else { return }
                cg.drawRadialGradient(gradient,startCenter:CGPoint(x:x,y:y),startRadius:r*0.18,endCenter:CGPoint(x:x,y:y),endRadius:r,options:[])
            }
            box(162,57,100,UIColor(white:0.98,alpha:1))
            box(382,94,68,UIColor(red:0.68,green:0.82,blue:1,alpha:1))
            box(11,138,60,UIColor(white:0.68,alpha:1))
            box(501,138,60,UIColor(white:0.68,alpha:1))
        }
    }()

    private static let microGrain: UIImage? = {
        let side=128
        var pixels=[UInt8](); pixels.reserveCapacity(side*side*4)
        var state: UInt32=193567
        func next() -> Int { state ^= state << 13; state ^= state >> 17; state ^= state << 5; return Int(state & 31)-16 }
        for _ in 0..<(side*side) {
            pixels += [UInt8(128+next()),UInt8(128+next()),254,255]
        }
        guard let data=CGDataProvider(data:Data(pixels) as CFData),
              let image=CGImage(width:side,height:side,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:side*4,
                space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.last.rawValue),
                provider:data,decode:nil,shouldInterpolate:true,intent:.defaultIntent) else { return nil }
        return UIImage(cgImage:image)
    }()

    init(_ style: Persona) {
        p=style
        let root=scene.rootNode
        scene.lightingEnvironment.contents=Self.studio
        scene.lightingEnvironment.intensity=0.9
        camera.camera=SCNCamera()
        camera.camera?.usesOrthographicProjection=true
        camera.camera?.orthographicScale=1.39
        camera.camera?.zNear=0.1; camera.camera?.zFar=30
        camera.position=SCNVector3(0,0.22,6)
        root.addChildNode(camera)
        let keyColor: UIColor = p.light == 1 ? UIColor(red:1,green:0.86,blue:0.73,alpha:1) : .white
        let rimColor: UIColor = p.light == 2 ? UIColor(red:0.51,green:0.77,blue:1,alpha:1) : UIColor(red:0.83,green:0.89,blue:1,alpha:1)
        addLight(.directional, at:SCNVector3(-3,5,5), power:780, color:keyColor)
        addLight(.directional, at:SCNVector3(4,1,5), power:215, color:.white)
        addLight(.directional, at:SCNVector3(1,3,-4), power:540, color:rimColor)
        addLight(.ambient, at:SCNVector3Zero, power:95, color:.white)
        root.addChildNode(motionRoot)
        motionRoot.addChildNode(responseRoot)
        responseRoot.addChildNode(doll)
        // Neutral framing that leaves space for the tallest hat and the breathing motion.
        let pigment=UIColor(Persona.palette[p.hue])
        let finish: CGFloat = p.material == 1 ? 0.44 : (p.material == 2 ? 0.18 : 0.28)
        let texture=(p.mode==1 || p.mode==3) ? 0:p.texture
        let material=surface(pigment,roughness:texture == 1 ? 0.59 : finish,metalness:p.material == 2 ? 0.36 : 0.0)
        if texture == 2 {
            // Very fine colored micro-grain; avoid noisy stippling at avatar size.
            material.roughness.contents=CGFloat(0.68)
            material.normal.contents=Self.microGrain
            material.normal.intensity=0.31
            material.normal.wrapS = .repeat
            material.normal.wrapT = .repeat
        }
        switch p.mode {
        case 1: makeMinimal(pigment: pigment, finish: material)
        case 2: makeAnimal(pigment: pigment, finish: material)
        case 3: makeRobot(pigment: pigment, finish: material)
        case 4:
            if let mesh=AvatarAssetStore.load(p.customAssetID) {
                doll.name="avatar.mode.imported"
                material.isDoubleSided=true
                add(geometry(mesh),material,SCNVector3Zero,doll).name="avatar.imported.obj"
            } else {makeSprite(material)}
        default:makeSprite(material)
        }
    }

    private func addLight(_ type: SCNLight.LightType, at: SCNVector3, power: CGFloat, color: UIColor) {
        let node=SCNNode(), light=SCNLight()
        light.type=type; light.intensity=power; light.color=color
        node.light=light; node.position=at
        if type == .directional { node.look(at:SCNVector3Zero) }
        scene.rootNode.addChildNode(node)
    }
    private func surface(_ color: UIColor, roughness: CGFloat=0.32, metalness: CGFloat=0) -> SCNMaterial {
        let m=SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents=color; m.roughness.contents=roughness; m.metalness.contents=metalness
        m.isDoubleSided=false
        return m
    }
    private func geometry(_ mesh: AvatarGeometry.Mesh) -> SCNGeometry {
        let vs=mesh.vertices.map { SCNVector3($0.x,$0.y,$0.z) }
        let ns=mesh.normals.map { SCNVector3($0.x,$0.y,$0.z) }
        let uv=mesh.vertices.map { v -> CGPoint in
            CGPoint(x:(atan2(Double(v.x),Double(v.y))+Double.pi)/(2*Double.pi),
                    y:acos(max(-1,min(1,Double(v.z)/0.68)))/Double.pi)
        }
        let sources=[SCNGeometrySource(vertices:vs),SCNGeometrySource(normals:ns),SCNGeometrySource(textureCoordinates:uv)]
        return SCNGeometry(sources:sources,elements:[SCNGeometryElement(indices:mesh.indices,primitiveType:.triangles)])
    }
    @discardableResult private func add(_ geometry: SCNGeometry, _ material: SCNMaterial, _ position: SCNVector3, _ parent: SCNNode) -> SCNNode {
        geometry.materials=[material]
        let node=SCNNode(geometry:geometry); node.position=position; parent.addChildNode(node); return node
    }
    @discardableResult private func ellipsoid(_ x:Float,_ y:Float,_ z:Float,_ pos:SCNVector3,_ mat:SCNMaterial,_ parent:SCNNode) -> SCNNode {
        let sphere=SCNSphere(radius:1); sphere.segmentCount=40
        let n=add(sphere,mat,pos,parent)
        n.scale=SCNVector3(x,y,z)
        return n
    }
    @discardableResult private func pill(_ from:SCNVector3,_ to:SCNVector3,r:CGFloat,mat:SCNMaterial,parent:SCNNode) -> SCNNode {
        let dx=to.x-from.x,dy=to.y-from.y,dz=to.z-from.z
        let length=sqrt(dx*dx+dy*dy+dz*dz)
        let capsule=SCNCapsule(capRadius:r,height:CGFloat(length)+2*r)
        capsule.radialSegmentCount=12; capsule.capSegmentCount=6
        let n=add(capsule,mat,SCNVector3((from.x+to.x)/2,(from.y+to.y)/2,(from.z+to.z)/2),parent)
        // A capsule is y-aligned. Convert a shortest-arc quaternion to rotation.
        if length > 0.0001 {
            let dot=dy/length
            if dot < -0.9999 { n.rotation=SCNVector4(1,0,0,Float.pi) }
            else if dot < 0.9999 {
                let x=dz/length, z = -dx/length, axis=sqrt(x*x+z*z)
                n.rotation=SCNVector4(x/axis,0,z/axis,acos(max(-1,min(1,dot))))
            }
        }
        return n
    }
    // Rounded lines with real geometry; never draw an SF Symbol in an avatar.
    private func line(_ points:[SCNVector3],r:CGFloat,mat:SCNMaterial,parent:SCNNode,closed:Bool=false) {
        guard points.count>1 else { return }
        for i in 1..<points.count { pill(points[i-1],points[i],r:r,mat:mat,parent:parent) }
        if closed, let first=points.first,let last=points.last { pill(last,first,r:r,mat:mat,parent:parent) }
    }
    private func torus(_ radius: CGFloat,_ thickness: CGFloat,_ mat:SCNMaterial,_ position:SCNVector3,_ parent:SCNNode) -> SCNNode {
        let shape=SCNTorus(ringRadius:radius,pipeRadius:thickness)
        shape.ringSegmentCount=72; shape.pipeSegmentCount=16
        return add(shape,mat,position,parent)
    }
    private func starPath(points:Int, outer:CGFloat, inner:CGFloat) -> UIBezierPath {
        let path=UIBezierPath()
        for i in 0..<(points*2) {
            let a=CGFloat(i)*CGFloat.pi/CGFloat(points),r=i%2 == 0 ? outer:inner
            let point=CGPoint(x:r*sin(a),y:r*cos(a))
            if i == 0 { path.move(to:point) } else { path.addLine(to:point) }
        }
        path.close(); return path
    }
    private func sculptedBadge(_ path:UIBezierPath, thickness:CGFloat, bevel:CGFloat, mat:SCNMaterial, at:SCNVector3, parent:SCNNode) -> SCNNode {
        let shape=SCNShape(path:path,extrusionDepth:thickness); shape.chamferRadius=bevel
        return add(shape,mat,at,parent)
    }
    private func makeSprite(_ material:SCNMaterial) {
        doll.name="avatar.mode.sprite"
        let body=geometry(AvatarGeometry.body(p.body))
        add(body,material,SCNVector3Zero,doll).name="avatar.body"
        for side:Float in [-1,1]{makeEye(side:side)}
        makeGlasses();makeOrnament()
    }
    private func luminous(_ color:UIColor, strength:CGFloat=0.65) -> SCNMaterial {
        let m=surface(color,roughness:0.24,metalness:0.13)
        m.emission.contents=color;m.emission.intensity=strength
        return m
    }
    // Original separate orb, orbital ring system, 3D particles and state wave.
    private func makeMinimal(pigment:UIColor,finish:SCNMaterial) {
        doll.name="avatar.mode.minimal"
        finish.emission.contents=pigment;finish.emission.intensity=0.12
        let core=SCNSphere(radius:0.64);core.segmentCount=80
        add(core,finish,SCNVector3(0,0.05,0),doll)
        let orbit=SCNNode();doll.addChildNode(orbit);orbital=orbit
        orbit.name="avatar.minimal.orbits"
        let lit=luminous(pigment,strength:0.5)
        let soft=luminous(UIColor.white.withAlphaComponent(0.82),strength:0.50)
        for (i,r) in [CGFloat(0.80),0.91,1.01].enumerated() {
            let ring=torus(r,i==0 ? 0.016:0.011,i==1 ? soft:lit,SCNVector3(0,0.05,0),orbit)
            ring.eulerAngles=SCNVector3(0.63+Float(i)*0.43,Float(i)*0.69,0.13+Float(i)*0.51)
        }
        for i in 0..<24 {
            let a=Float(i)*2*Float.pi/24,r:Float=i%2==0 ? 0.88:0.99
            let y:Float=sin(a*2+0.4)*0.41,size:Float=i%5==0 ? 0.034:0.016
            ellipsoid(size,size,size,SCNVector3(cos(a)*r,y+0.05,sin(a)*r*0.52),i%5==0 ? soft:lit,orbit)
        }
        let wave=SCNNode();doll.addChildNode(wave);wave.name="avatar.minimal.stateWave"
        for i in 0..<13 {
            let bar=SCNBox(width:0.033,height:0.095,length:0.035,chamferRadius:0.014)
            statusBars.append(add(bar,lit,SCNVector3(Float(i-6)*0.079,-0.94,0.26),wave))
        }
    }
    // Original animal: real separate ears, paws, snout and articulated tail.
    private func makeAnimal(pigment:UIColor,finish:SCNMaterial) {
        doll.name="avatar.mode.animal"
        let cream=surface(UIColor(red:0.99,green:0.89,blue:0.80,alpha:1),roughness:0.48)
        let dark=surface(ink,roughness:0.46)
        let paw=surface(pigment,roughness:0.48)
        ellipsoid(0.52,0.53,0.43,SCNVector3(0,-0.46,-0.045),finish,doll).name="animal.body"
        ellipsoid(0.30,0.33,0.11,SCNVector3(0,-0.48,0.34),cream,doll)
        ellipsoid(0.77,0.66,0.64,SCNVector3(0,0.27,0),finish,doll).name="animal.head"
        for side:Float in [-1,1] {
            let ear=SCNNode();doll.addChildNode(ear)
            ear.position=SCNVector3(side*0.56,0.77,-0.045);ear.eulerAngles.z = -side*0.15
            ellipsoid(0.24,0.27,0.15,SCNVector3(0,0.095,0),finish,ear)
            ellipsoid(0.145,0.175,0.045,SCNVector3(0,0.105,0.126),cream,ear)
            articulated.append((ear,ear.eulerAngles,side == -1 ? 0:1))
            let arm=ellipsoid(0.14,0.27,0.16,SCNVector3(side*0.48,-0.44,0.05),paw,doll)
            arm.eulerAngles.z=side*0.38
            ellipsoid(0.21,0.13,0.23,SCNVector3(side*0.27,-0.89,0.12),paw,doll)
            ellipsoid(0.135,0.104,0.073,SCNVector3(side*0.088,0.084,0.577),cream,doll)
        }
        ellipsoid(0.070,0.050,0.04,SCNVector3(0,0.14,0.642),dark,doll)
        line([SCNVector3(0,0.095,0.645),SCNVector3(0,-0.012,0.632)],r:0.016,mat:dark,parent:doll)
        let face=SCNNode();face.position=SCNVector3(0,0.28,-0.036);face.scale=SCNVector3(0.87,0.87,1)
        doll.addChildNode(face)
        for side:Float in [-1,1]{makeEye(side:side,parent:face)}
        let tail=SCNNode();tail.position=SCNVector3(0.39,-0.63,-0.16);tail.eulerAngles.z=0.36
        doll.addChildNode(tail)
        ellipsoid(0.28,0.13,0.14,SCNVector3(0.20,0,0),finish,tail)
        ellipsoid(0.12,0.10,0.115,SCNVector3(0.35,0,0),cream,tail)
        articulated.append((tail,tail.eulerAngles,2))
    }
    // Original rounded robot with a dark visor, luminous eyes and moving joints.
    private func makeRobot(pigment:UIColor,finish:SCNMaterial) {
        doll.name="avatar.mode.robot"
        finish.roughness.contents=CGFloat(p.material==1 ? 0.48:0.24)
        finish.metalness.contents=CGFloat(p.material==2 ? 0.78:0.32)
        let visor=surface(UIColor(red:0.027,green:0.046,blue:0.064,alpha:1),roughness:0.22,metalness:0.16)
        let joint=surface(UIColor(white:0.16,alpha:1),roughness:0.38,metalness:0.46)
        let lightColor=p.eyeHue<0 ? UIColor(red:0.52,green:0.98,blue:0.92,alpha:1):UIColor(Persona.palette[p.eyeHue])
        let led=luminous(lightColor,strength:0.75)
        add(SCNBox(width:1.50,height:1.13,length:0.86,chamferRadius:0.22),finish,SCNVector3(0,0.27,0),doll).name="robot.head"
        add(SCNBox(width:1.25,height:0.83,length:0.10,chamferRadius:0.15),visor,SCNVector3(0,0.27,0.435),doll)
        add(SCNCylinder(radius:0.18,height:0.19),joint,SCNVector3(0,-0.37,0),doll)
        add(SCNBox(width:0.82,height:0.64,length:0.57,chamferRadius:0.17),finish,SCNVector3(0,-0.64,0),doll)
        add(SCNBox(width:0.32,height:0.11,length:0.03,chamferRadius:0.035),visor,SCNVector3(0,-0.56,0.294),doll)
        for j in 0..<3{ellipsoid(0.024,0.024,0.014,SCNVector3(Float(j-1)*0.075,-0.56,0.320),led,doll)}
        for side:Float in [-1,1]{
            let eye=SCNNode();doll.addChildNode(eye);eyes.append(eye)
            eye.position=SCNVector3(side*0.268,0.29,0.495)
            let gaze=SCNNode();eye.addChildNode(gaze);gazes.append(gaze)
            let sizes:[(Float,Float)]=[(0.104,0.175),(0.061,0.062),(0.116,0.116),(0.13,0.16),(0.11,0.178),(0.071,0.17),(0.12,0.14),(0.12,0.045)]
            let(w,h)=sizes[p.eyes]
            if p.eyes==3 {sculptedBadge(starPath(points:4,outer:0.15,inner:0.064),thickness:0.028,bevel:0.012,mat:led,at:SCNVector3Zero,parent:gaze)}
            else{ellipsoid(w,h,0.032,SCNVector3Zero,led,gaze)}
            let arm=SCNNode();doll.addChildNode(arm);arm.position=SCNVector3(side*0.45,-0.52,-0.005)
            arm.eulerAngles.z=side*0.24
            ellipsoid(0.10,0.10,0.10,SCNVector3Zero,joint,arm)
            add(SCNBox(width:0.205,height:0.36,length:0.22,chamferRadius:0.07),finish,SCNVector3(0,-0.17,0),arm)
            articulated.append((arm,arm.eulerAngles,side == -1 ? 3:4))
            add(SCNBox(width:0.29,height:0.15,length:0.40,chamferRadius:0.06),joint,SCNVector3(side*0.25,-0.98,0.045),doll)
            ellipsoid(0.09,0.17,0.14,SCNVector3(side*0.76,0.26,0),joint,doll)
        }
        let antenna=SCNNode();doll.addChildNode(antenna);antenna.position=SCNVector3(0.12,0.84,0)
        pill(SCNVector3Zero,SCNVector3(0.025,0.27,0),r:0.034,mat:joint,parent:antenna)
        ellipsoid(0.087,0.087,0.087,SCNVector3(0.025,0.29,0),led,antenna)
        articulated.append((antenna,antenna.eulerAngles,5))
    }

    private func makeEye(side:Float,parent:SCNNode?=nil) {
        let anchor=SCNNode()
        anchor.position=SCNVector3(side*0.273,0.025,0.635)
        (parent ?? doll).addChildNode(anchor)
        eyes.append(anchor)
        let gaze=SCNNode(); anchor.addChildNode(gaze); gazes.append(gaze)
        // Dark, vertically oval inset eyes with one large softbox highlight,
        // no cherry cheeks or floating eyeballs. Alternate expressions keep scale stable.
        let sizes:[(Float,Float)]=[(0.174,0.255),(0.088,0.090),(0.162,0.163),(0.16,0.228),(0.167,0.243),(0.103,0.243),(0.171,0.231),(0.168,0.062)]
        let (w,h)=sizes[p.eyes]
        let base=surface(ink,roughness:0.42)
        if p.eyes == 7 {
            line((-6...6).map { j in
                let x=Float(j)/6*w
                return SCNVector3(x,0.035-0.07*(x/w)*(x/w),0.045)
            },r:0.025,mat:base,parent:gaze)
            return
        }
        ellipsoid(w,h,0.068,SCNVector3Zero,base,gaze)
        if p.eyeHue >= 0 || p.eyes == 6 {
            let iris:UIColor=p.eyeHue >= 0 ? UIColor(Persona.palette[p.eyeHue]) : UIColor(red:0.16,green:0.43,blue:0.67,alpha:1)
            ellipsoid(w*0.61,h*0.60,0.019,SCNVector3(0,-0.016,0.055),surface(iris,roughness:0.29),gaze)
            ellipsoid(w*0.32,h*0.36,0.016,SCNVector3(0,-0.012,0.074),base,gaze)
        }
        let glint=SCNMaterial()
        glint.lightingModel = .constant
        glint.diffuse.contents=UIColor(white:0.99,alpha:1)
        if p.eyes == 3 {
            sculptedBadge(starPath(points:4,outer:0.092,inner:0.036),thickness:0.008,bevel:0.002,mat:glint,at:SCNVector3(-0.02,0.065,0.070),parent:gaze)
        } else if p.eyes != 1 {
            ellipsoid(w*0.40,w*0.40,0.011,SCNVector3(-w*0.12,h*0.41,p.eyeHue >= 0 || p.eyes == 6 ? 0.092:0.062),glint,gaze)
        }
        if p.eyes == 4 {
            for i in 0..<3 {
                let x=side*(w*0.51+Float(i)*0.036)
                pill(SCNVector3(x,h*0.79-Float(i)*0.026,0.041),SCNVector3(x+side*0.036,h*1.02-Float(i)*0.012,0.052),r:0.014,mat:base,parent:gaze)
            }
        }
    }
    private func makeGlasses() {
        guard p.glasses != 0 else { return }
        let frame=surface(ink,roughness:0.39)
        let shades=surface(UIColor(red:0.065,green:0.073,blue:0.09,alpha:1),roughness:0.19)
        for side:Float in [-1,1] {
            if p.glasses == 2 && side == -1 { continue }
            let cx=side*0.273
            if p.glasses == 4 || p.glasses == 5 {
                let rx:Float=0.225, ry:Float=0.215
                var vertices=[SCNVector3]()
                for i in 0..<40 {
                    let a=Float(i)*2*Float.pi/40
                    let x=cos(a),y=sin(a)
                    let sx=(x<0 ? -1:1)*pow(abs(x),0.58)
                    let sy=(y<0 ? -1:1)*pow(abs(y),0.58)
                    vertices.append(SCNVector3(cx+sx*rx,0.025+sy*ry+(p.glasses == 5 ? sx*side*0.055:0),0.728))
                }
                line(vertices,r:0.031,mat:frame,parent:doll,closed:true)
                let path=UIBezierPath()
                for (i,v) in vertices.enumerated() {
                    let point=CGPoint(x:CGFloat(v.x-cx),y:CGFloat(v.y-0.025))
                    if i == 0 { path.move(to:point) } else { path.addLine(to:point) }
                }
                path.close(); sculptedBadge(path,thickness:0.028,bevel:0.012,mat:shades,at:SCNVector3(cx,0.025,0.735),parent:doll)
            } else {
                let rim=torus(0.223,0.037,frame,SCNVector3(cx,0.025,0.742),doll)
                rim.eulerAngles.x = .pi/2
                rim.scale=SCNVector3(1,1,p.glasses == 3 ? 0.84:1.40)
                if p.glasses == 3 {
                    ellipsoid(0.237,0.196,0.050,SCNVector3(cx,0.025,0.743),shades,doll)
                }
            }
            pill(SCNVector3(cx+side*0.222,0.02,0.738),SCNVector3(cx+side*0.278,0.02,0.712),r:0.028,mat:frame,parent:doll)
            if p.glasses == 2 {
                let chain=surface(UIColor(Persona.palette[p.metal]),roughness:0.3,metalness:0.60)
                for j in 0..<7 {
                    let t=Float(j)/6
                    let loop=torus(0.026,0.009,chain,SCNVector3(cx+0.224+0.06*t,-0.19-0.30*t,0.62-0.06*t),doll)
                    loop.eulerAngles.x=Float.pi/2; loop.eulerAngles.y=j%2 == 0 ? 0:Float.pi/2
                }
            }
        }
        if [3,4,5].contains(p.glasses) { pill(SCNVector3(-0.067,0.07,0.75),SCNVector3(0.067,0.07,0.75),r:0.026,mat:frame,parent:doll) }
    }
    private func makeOrnament() {
        guard p.ornament != 0 else { return }
        let vivid=UIColor(Persona.palette[p.metal])
        let metal=surface(vivid,roughness:0.19,metalness:0.78)
        let fabric=surface(vivid,roughness:0.56)
        let rubber=surface(ink,roughness:0.63)
        let cap=SCNNode(); doll.addChildNode(cap)
        cap.position=SCNVector3(-0.075,0.81,0.04)
        cap.eulerAngles=SCNVector3(-0.04,0.02,0.12)
        cap.name="avatar.accessory"
        switch p.ornament {
        case 1:
            // A single continuous hollow crown and rounded lower rim, not a row
            // of cones. PBR reflection follows the curvature as the head turns.
            add(geometry(AvatarGeometry.crown()),metal,SCNVector3Zero,cap)
            torus(0.374,0.047,metal,SCNVector3(0,0.025,0),cap)
            torus(0.401,0.019,metal,SCNVector3(0,0.091,0),cap)
            for i in 0..<4 {
                let a=Float(i)*Float.pi/2
                ellipsoid(0.061,0.061,0.061,SCNVector3(sin(a)*0.428,Float(AvatarGeometry.crownHeight(Double(a)))+0.05,cos(a)*0.428),metal,cap)
            }
        case 2:
            cap.position=SCNVector3Zero; cap.eulerAngles=SCNVector3Zero
            let band=(0...26).map { i -> SCNVector3 in
                let a=Float(i)*Float.pi/26
                return SCNVector3(cos(a)*1.005,sin(a)*1.055+0.01,-0.07)
            }
            line(band,r:0.066,mat:metal,parent:cap)
            for side:Float in [-1,1] {
                ellipsoid(0.175,0.290,0.214,SCNVector3(side*0.96,-0.015,0),rubber,cap)
                ellipsoid(0.116,0.253,0.19,SCNVector3(side*1.08,0.005,0.02),metal,cap)
                ellipsoid(0.037,0.083,0.084,SCNVector3(side*1.18,0.005,0.025),fabric,cap)
            }
        case 3:
            let badge=sculptedBadge(starPath(points:5,outer:0.32,inner:0.177),thickness:0.17,bevel:0.042,mat:metal,at:SCNVector3(0.05,0.25,0.23),parent:cap)
            badge.eulerAngles.z=0.18
        case 4:
            add(SCNCylinder(radius:0.31,height:0.22),fabric,SCNVector3(0,0.09,0),cap)
            add(SCNBox(width:0.80,height:0.065,length:0.80,chamferRadius:0.027),fabric,SCNVector3(0,0.23,0),cap).eulerAngles.y = .pi/4
            pill(SCNVector3(0,0.268,0),SCNVector3(0.29,0.268,0.07),r:0.015,mat:metal,parent:cap)
            pill(SCNVector3(0.29,0.268,0.07),SCNVector3(0.35,0.044,0.09),r:0.022,mat:metal,parent:cap)
        case 5:
            pill(SCNVector3(0,0.01,0),SCNVector3(0,0.25,0),r:0.034,mat:fabric,parent:cap)
            for side:Float in [-1,1] {
                let leaf=ellipsoid(0.124,0.26,0.081,SCNVector3(side*0.136,0.25,0.025),fabric,cap)
                leaf.eulerAngles.z = -side*0.63
            }
        case 6:
            let path=UIBezierPath()
            for i in 0...80 {
                let a=CGFloat(i)*2*CGFloat.pi/80
                let q=CGPoint(x:0.019*16*pow(sin(a),3),y:0.019*(13*cos(a)-5*cos(2*a)-2*cos(3*a)-cos(4*a)))
                if i == 0 { path.move(to:q) } else { path.addLine(to:q) }
            }
            path.close(); sculptedBadge(path,thickness:0.15,bevel:0.035,mat:metal,at:SCNVector3(0,0.28,0.22),parent:cap)
        case 7:
            for side:Float in [-1,1] {
                let bow=ellipsoid(0.29,0.19,0.13,SCNVector3(side*0.20,0.19,0.19),fabric,cap)
                bow.eulerAngles.z=side*0.16
            }
            ellipsoid(0.104,0.128,0.143,SCNVector3(0,0.20,0.27),metal,cap)
        case 8:
            add(SCNCone(topRadius:0.35,bottomRadius:0.48,height:0.32),fabric,SCNVector3(0,0.14,0),cap)
            add(SCNCone(topRadius:0.48,bottomRadius:0.60,height:0.10),fabric,SCNVector3(0,-0.035,0),cap)
            torus(0.467,0.035,metal,SCNVector3(0,0.015,0),cap)
        case 9:
            let top=SCNCylinder(radius:0.31,height:0.37); top.radialSegmentCount=64
            add(top,fabric,SCNVector3(0,0.18,0),cap)
            add(SCNCylinder(radius:0.48,height:0.07),fabric,SCNVector3(0,-0.015,0),cap)
            add(SCNCylinder(radius:0.324,height:0.06),metal,SCNVector3(0,0.036,0),cap)
        case 10:
            ellipsoid(0.47,0.174,0.38,SCNVector3(0,0.11,0),fabric,cap)
            torus(0.30,0.036,fabric,SCNVector3(0,0.015,0),cap)
            pill(SCNVector3(-0.02,0.25,0),SCNVector3(0.03,0.31,0),r:0.029,mat:fabric,parent:cap)
        case 11:
            pill(SCNVector3(0,0.02,0),SCNVector3(0.05,0.37,0),r:0.034,mat:metal,parent:cap)
            ellipsoid(0.114,0.114,0.114,SCNVector3(0.05,0.40,0),metal,cap)
        default: break
        }
    }

    func stop() {
        motionRoot.removeAllActions(); responseRoot.removeAllActions()
        eyes.forEach { $0.removeAllActions() }; gazes.forEach { $0.removeAllActions() }
        orbital?.removeAllActions()
        for bar in statusBars{bar.removeAllActions()}
        for item in articulated{item.node.removeAllActions();item.node.eulerAngles=item.rest}
    }
    func animate(mood: DotMood, still: Bool, style: Int) {
        stop()
        responseRoot.scale=SCNVector3(1,1,1); responseRoot.eulerAngles=SCNVector3Zero; responseRoot.position=SCNVector3Zero
        let sleepy = mood == .sleeping || mood == .offline
        let expressionScale:Float=p.expression == 1 ? 1.08:(p.expression == 2 ? 0.82:1.0)
        let slumber: Float = sleepy ? 0.15:expressionScale
        let aim=mood.gaze
        for eye in eyes { eye.scale=SCNVector3(1,slumber,1) }
        for gaze in gazes { gaze.position=SCNVector3(aim.0,aim.1,0) }
        if still {
            statusBars.forEach{$0.scale.y=0.45}
            motionRoot.position=SCNVector3Zero; motionRoot.eulerAngles=SCNVector3Zero
            motionRoot.scale=SCNVector3(1,1,1)
            return
        }
        let lively: Float = style == 2 ? 1.36 : (style == 1 ? 0.56:1)
        let amp: Float = sleepy ? 0.016 : (mood == .thinking || mood == .speaking || mood == .completed ? 0.057:0.031)
        let period:Double = sleepy ? 4.0 : (mood == .speaking || mood == .completed ? 2.0:3.0)
        let start=motionRoot.presentation.position
        let startRotation=motionRoot.presentation.eulerAngles
        let transition=SCNAction.customAction(duration:0.30) { node,t in
            let q=min(Float(t/0.30),1), e=q*q*(3-2*q)
            node.position=SCNVector3(start.x*(1-e),start.y*(1-e),start.z*(1-e))
            node.eulerAngles=SCNVector3(startRotation.x*(1-e),startRotation.y*(1-e),startRotation.z*(1-e))
            node.scale=SCNVector3(1,1,1)
        }
        let breathe=SCNAction.customAction(duration:period) { node,t in
            let phase=(Float(t)/Float(period))*2*Float.pi
            let wave=sin(phase)
            let yaw=(mood == .searching ? Float(0.22):Float(0.10))*lively*wave
            let tilt=(mood == .error ? Float(0.11):Float(0.034))*lively*wave
            let puff=(mood == .thinking ? Float(0.020):Float(0.012))*lively*wave
            node.position=SCNVector3(0,amp*lively*wave,0)
            node.eulerAngles=SCNVector3(puff,yaw,tilt)
            node.scale=SCNVector3(1+puff,1-puff*0.75,1+puff*0.35)
        }
        motionRoot.runAction(.sequence([transition,.repeatForever(breathe)]),forKey:"avatar.breathe")
        if !sleepy {
            let delays=(0..<4).map{ _ in Double.random(in:2.8...5.4) }
            for eye in eyes {
                func blink(_ delay:Double) -> SCNAction {
                    let close=SCNAction.customAction(duration:0.092) { n,t in n.scale.y=expressionScale*(1-0.94*Float(t/0.092)) }
                    let open=SCNAction.customAction(duration:0.12) { n,t in n.scale.y=expressionScale*(0.06+0.94*Float(t/0.12)) }
                    return .sequence([.wait(duration:delay),close,.wait(duration:0.035),open])
                }
                eye.runAction(.repeatForever(.sequence(delays.map{blink($0)})),forKey:"avatar.blink")
            }
        }
        for gaze in gazes {
            let glance=SCNAction.customAction(duration:period) { node,t in
                let phase=(Float(t)/Float(period))*2*Float.pi
                let x=(mood == .searching ? Float(0.043):Float(0.012))*sin(phase)
                let y=(mood == .speaking ? Float(0.009):Float(0.004))*sin(phase*2)
                node.position=SCNVector3(aim.0+x,aim.1+y,0)
            }
            gaze.runAction(.repeatForever(glance),forKey:"avatar.gaze")
        }
        if let orbital {
            let speed:Double=mood == .speaking || mood == .thinking || mood == .searching ? 5:12
            orbital.runAction(.repeatForever(.rotateBy(x:0,y:0,z:2*CGFloat.pi,duration:speed)),forKey:"avatar.orbit")
        }
        for (index,bar) in statusBars.enumerated(){
            let activity:Float=(mood == .speaking || mood == .thinking || mood == .listening) ? 1.2:0.26
            let wave=SCNAction.customAction(duration:period) { node,t in
                let theta=Float(t)/Float(period)*2*Float.pi+Float(index)*0.47
                // State waveform, not a fabricated microphone measurement.
                node.scale.y=0.4+activity*abs(sin(theta*2))
            }
            bar.runAction(.repeatForever(wave),forKey:"avatar.stateWave")
        }
        for item in articulated {
            let strength:Float=mood == .listening || mood == .completed || mood == .speaking ? 0.26:0.07
            let side:Float=(item.kind==0 || item.kind==3) ? -1:1
            let rest=item.rest.z,frequency:Float=item.kind==2 ? 2:1
            let articulation=SCNAction.customAction(duration:period) { node,t in
                let theta=Float(t)/Float(period)*2*Float.pi
                node.eulerAngles.z=rest+side*strength*sin(theta*frequency)
            }
            item.node.runAction(.repeatForever(articulation),forKey:"avatar.articulation")
        }
        if mood == .completed { tap(variant:0) }
    }
    func tap(variant: Int) {
        responseRoot.removeAllActions()
        let tilt:Float=variant == 1 ? -0.10 : (variant == 2 ? 0.10:0)
        let bounce=SCNAction.customAction(duration:0.54) { n,t in
            let q=min(max(Float(t/0.54),0),1), wave=sin(Float.pi*q)
            n.scale=SCNVector3(1+0.035*wave,1-0.07*wave,1+0.025*wave)
            n.position=SCNVector3(0,0.102*wave,0)
            n.eulerAngles.z=tilt*wave
        }
        responseRoot.runAction(bounce,forKey:"avatar.tap")
    }
}
#endif
