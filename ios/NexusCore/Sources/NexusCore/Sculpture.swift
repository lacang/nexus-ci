#if os(iOS) || os(macOS)
import SwiftUI
import SceneKit
import CoreGraphics
#if os(iOS)
import UIKit
private typealias AvatarColor=UIColor
private typealias AvatarImage=UIImage
private typealias AvatarPath=UIBezierPath
#else
import AppKit
private typealias AvatarColor=NSColor
private typealias AvatarImage=NSImage
private typealias AvatarPath=NSBezierPath
private extension NSBezierPath {
    func addLine(to point:CGPoint){line(to:point)}
}
#endif

/// Persistent native scene. Changing a business state does not rebuild meshes,
/// discard the camera, restart the idle clock or drop the user's customization.
struct Sculpture {
    let style: Persona
    let mood: DotMood
    let still: Bool
    let feedback: Int
    let detail:AvatarRenderTier
    let toolPose:DotToolPose
    let connectionOnline:Bool?
    let speechLevel:Double?
    let listeningLevel:Double?
    let replayToken:Int
    var look:CGSize = .zero

    final class Coordinator {
        var key = ""
        fileprivate var rig: AvatarRig?
        var mood: DotMood?
        var still: Bool?
        var motion:Int?
        var feedback = 0
        var toolPose:DotToolPose = .generic
        var connectivity=AvatarConnectivityEdges()
        var speechBin:Int?
        var listeningBin:Int?
        var replay=0
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    @MainActor private func makeSceneView() -> SCNView {
        let view=SCNView()
        view.backgroundColor = .clear
        #if os(iOS)
        view.isOpaque=false
        view.isUserInteractionEnabled=false
        #endif
        view.antialiasingMode = detail == .full ? .multisampling4X:.multisampling2X
        view.preferredFramesPerSecond=detail == .full ? 30:18
        view.autoenablesDefaultLighting=false
        return view
    }
    @MainActor private func updateSceneView(_ view:SCNView,coordinator c:Coordinator) {
        let p=style.normalized
        let mesh=detail.meshTier
        let key=p.renderKey+":"+String(mesh.rawValue)
        if c.key != key || c.rig == nil {
            let first=c.rig==nil
            c.rig?.stop()
            let rig=AvatarRig(p,detail:mesh)
            c.key=key;c.rig=rig
            view.antialiasingMode=mesh == .full ? .multisampling4X:.multisampling2X
            view.preferredFramesPerSecond=mesh == .full ? 30:18
            c.mood=nil;c.still=nil;c.motion=nil
            // A just-mounted representation establishes the current click
            // token as baseline; it is not a new tap by the user.
            if first {c.feedback=feedback}
            view.scene=rig.scene;view.pointOfView=rig.camera
        }
        let frozen=still || p.motion == 3 || detail == .frozen
        if p.mode==6 {
            let yaw = frozen ? 0:min(0.78,max(-0.78,look.width/100))
            let pitch = frozen ? 0:min(0.42,max(-0.42,-look.height/140))
            c.rig?.doll.eulerAngles=SCNVector3(SCNFloat(pitch),SCNFloat(yaw),0)
        }
        let pose=mood == .tool ? toolPose:.generic
        let refresh=c.mood != mood || c.still != frozen || c.motion != p.motion || c.toolPose != pose || c.replay != replayToken
        if refresh {
            c.rig?.animate(mood:mood,still:frozen,style:p.motion,toolPose:pose)
            c.mood=mood;c.still=frozen;c.motion=p.motion;c.toolPose=pose;c.replay=replayToken;c.speechBin=nil;c.listeningBin=nil
        }
        let speech=mood == .speaking ? DotAudioEnvelope.quantized(speechLevel):nil
        let listening=mood == .listening ? DotAudioEnvelope.quantized(listeningLevel):nil
        if !frozen && (refresh || c.speechBin != speech || c.listeningBin != listening) {
            c.rig?.updateAudioEnvelope(speech:speech.map{Double($0)/16},listening:listening.map{Double($0)/16},mood:mood)
            c.speechBin=speech;c.listeningBin=listening
        }
        if c.connectivity.observe(connectionOnline),!frozen {c.rig?.reconnected()}
        if c.feedback != feedback {
            c.feedback=feedback
            if !frozen { c.rig?.tap(variant: feedback % 3) }
        }
        view.rendersContinuously = !frozen
        view.isPlaying = !frozen
        if frozen {
            #if os(iOS)
            view.setNeedsDisplay()
            #else
            view.needsDisplay=true
            #endif
        }
    }
    @MainActor private static func dismantleSceneView(_ view:SCNView,coordinator:Coordinator) {
        view.isPlaying=false; view.rendersContinuously=false
        coordinator.rig?.stop()
        view.scene=nil; view.pointOfView=nil
        coordinator.rig=nil
    }
}

#if os(iOS)
extension Sculpture:UIViewRepresentable {
    func makeUIView(context:Context)->SCNView {makeSceneView()}
    func updateUIView(_ view:SCNView,context:Context){updateSceneView(view,coordinator:context.coordinator)}
    static func dismantleUIView(_ view:SCNView,coordinator:Coordinator){dismantleSceneView(view,coordinator:coordinator)}
}
#else
extension Sculpture:NSViewRepresentable {
    func makeNSView(context:Context)->SCNView {makeSceneView()}
    func updateNSView(_ view:SCNView,context:Context){updateSceneView(view,coordinator:context.coordinator)}
    static func dismantleNSView(_ view:SCNView,coordinator:Coordinator){dismantleSceneView(view,coordinator:coordinator)}
}
#endif

/// A snapshot of the displayed native scene node, before its actions are retired.
private struct AvatarDisplayedPose {
    let position:SCNVector3
    let rotation:SCNVector3
    let scale:SCNVector3
    static let neutral=AvatarDisplayedPose(position:SCNVector3Zero,rotation:SCNVector3Zero,scale:SCNVector3(1,1,1))
    static func capture(_ node:SCNNode)->Self {
        let shown=node.presentation
        return .init(position:shown.position,rotation:shown.eulerAngles,scale:shown.scale)
    }
    func apply(to node:SCNNode) {
        node.position=position;node.eulerAngles=rotation;node.scale=scale
    }
    func interpolated(to target:Self,fraction:SCNFloat)->Self {
        let q=min(max(fraction,0),1),e=q*q*(3-2*q)
        func mix(_ a:SCNVector3,_ b:SCNVector3)->SCNVector3 {
            SCNVector3(a.x+(b.x-a.x)*e,a.y+(b.y-a.y)*e,a.z+(b.z-a.z)*e)
        }
        return .init(position:mix(position,target.position),rotation:mix(rotation,target.rotation),scale:mix(scale,target.scale))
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
    private var moodProp:SCNNode?
    private var starSeam:SCNNode?
    private var humanMouth:SCNNode?
    private var humanBrows:[SCNNode]=[]
    private var celebration:SCNNode?
    private var audioSpeechActive=false
    private var audioBarsActive=false
    private var statusBars=[SCNNode]()
    private var articulated=[(node:SCNNode,rest:SCNVector3,kind:Int)]()
    private let ink=AvatarColor(red:0.055,green:0.071,blue:0.108,alpha:1)
    private let p: Persona
    private let detail:AvatarRenderTier
    private static let studio: AvatarImage = {
        #if os(iOS)
        // A compact equirectangular studio reflection map: large softboxes,
        // no external texture, network dependency, or model generation.
        let format=UIGraphicsImageRendererFormat()
        format.opaque=true; format.scale=1
        return UIGraphicsImageRenderer(size:CGSize(width:512,height:256),format:format).image { ctx in
            AvatarColor(white:0.27,alpha:1).setFill()
            ctx.fill(CGRect(x:0,y:0,width:512,height:256))
            let cg=ctx.cgContext, cs=CGColorSpaceCreateDeviceRGB()
            func box(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat,_ color:AvatarColor) {
                guard let gradient=CGGradient(colorsSpace:cs,colors:[color.cgColor,color.withAlphaComponent(0).cgColor] as CFArray,locations:[0,1]) else { return }
                cg.drawRadialGradient(gradient,startCenter:CGPoint(x:x,y:y),startRadius:r*0.18,endCenter:CGPoint(x:x,y:y),endRadius:r,options:[])
            }
            box(162,57,100,AvatarColor(white:0.98,alpha:1))
            box(382,94,68,AvatarColor(red:0.68,green:0.82,blue:1,alpha:1))
            box(11,138,60,AvatarColor(white:0.68,alpha:1))
            box(501,138,60,AvatarColor(white:0.68,alpha:1))
        }
        #else
        let width=512,height=256,cs=CGColorSpaceCreateDeviceRGB()
        guard let ctx=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:cs,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else {return NSImage(size:CGSize(width:CGFloat(width),height:CGFloat(height)))}
        ctx.setFillColor(AvatarColor(white:0.27,alpha:1).cgColor)
        ctx.fill(CGRect(x:0,y:0,width:CGFloat(width),height:CGFloat(height)))
        func box(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat,_ color:AvatarColor) {
            guard let gradient=CGGradient(colorsSpace:cs,colors:[color.cgColor,color.withAlphaComponent(0).cgColor] as CFArray,locations:[0,1]) else{return}
            ctx.drawRadialGradient(gradient,startCenter:CGPoint(x:x,y:y),startRadius:r*0.18,endCenter:CGPoint(x:x,y:y),endRadius:r,options:[])
        }
        box(162,199,100,AvatarColor(white:0.98,alpha:1))
        box(382,162,68,AvatarColor(red:0.68,green:0.82,blue:1,alpha:1))
        box(11,118,60,AvatarColor(white:0.68,alpha:1));box(501,118,60,AvatarColor(white:0.68,alpha:1))
        guard let image=ctx.makeImage() else{return NSImage(size:CGSize(width:512,height:256))}
        return NSImage(cgImage:image,size:CGSize(width:512,height:256))
        #endif
    }()

    private static let microGrain: AvatarImage? = {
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
        #if os(iOS)
        return AvatarImage(cgImage:image)
        #else
        return AvatarImage(cgImage:image,size:CGSize(width:CGFloat(side),height:CGFloat(side)))
        #endif
    }()

    init(_ style: Persona,detail:AvatarRenderTier = .full) {
        p=style;self.detail=detail
        let root=scene.rootNode
        scene.lightingEnvironment.contents=Self.studio
        scene.lightingEnvironment.intensity=1.12
        camera.camera=SCNCamera()
        camera.camera?.usesOrthographicProjection=true
        camera.camera?.orthographicScale=1.39
        camera.camera?.zNear=0.1; camera.camera?.zFar=30
        // Preserve highlight detail on glossy enamel while lifting the face.
        // Fixed exposure is important: turning the head should not pump exposure.
        camera.camera?.wantsHDR=true
        camera.camera?.wantsExposureAdaptation=false
        camera.camera?.exposureOffset=0.32
        camera.camera?.whitePoint=1.3
        camera.position=SCNVector3(0,0.22,6)
        root.addChildNode(camera)
        let keyColor: AvatarColor = p.light == 1 ? AvatarColor(red:1,green:0.86,blue:0.73,alpha:1) : .white
        let rimColor: AvatarColor = p.light == 2 ? AvatarColor(red:0.51,green:0.77,blue:1,alpha:1) : AvatarColor(red:0.83,green:0.89,blue:1,alpha:1)
        // Soft portrait lighting. Neutral frontal fill is deliberately stronger
        // than the old side fill; keep a different key angle and soft rim so
        // the sphere does not become a flat bright disk. No palette mutation.
        addLight(.directional, at:SCNVector3(-3,5,5), power:760, color:keyColor)
        addLight(.directional, at:SCNVector3(4,1,5), power:395, color:.white)
        addLight(.directional, at:SCNVector3(0,-1,6), power:230, color:.white)
        addLight(.directional, at:SCNVector3(1,3,-4), power:470, color:rimColor)
        addLight(.ambient, at:SCNVector3Zero, power:185, color:.white)
        root.addChildNode(motionRoot)
        motionRoot.addChildNode(responseRoot)
        responseRoot.addChildNode(doll)
        // Neutral framing that leaves space for the tallest hat and the breathing motion.
        let pigment=AvatarColor(Persona.palette[p.hue])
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
        case 6: makeStarCore(material)
        case 5: makeHuman(clothing:material)
        case 4:
            if let mesh=AvatarAssetStore.load(p.customAssetID) {
                doll.name="avatar.mode.imported"
                material.isDoubleSided=true
                add(geometry(mesh),material,SCNVector3Zero,doll).name="avatar.imported.obj"
            } else {makeSprite(material)}
        default:makeSprite(material)
        }
    }

    private func addLight(_ type: SCNLight.LightType, at: SCNVector3, power: CGFloat, color: AvatarColor) {
        let node=SCNNode(), light=SCNLight()
        light.type=type; light.intensity=power; light.color=color
        node.light=light; node.position=at
        if type == .directional { node.look(at:SCNVector3Zero) }
        scene.rootNode.addChildNode(node)
    }
    private func surface(_ color: AvatarColor, roughness: CGFloat=0.32, metalness: CGFloat=0) -> SCNMaterial {
        let m=SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents=color; m.roughness.contents=roughness; m.metalness.contents=metalness
        m.isDoubleSided=false
        return m
    }
    private func geometry(_ mesh: AvatarGeometry.Mesh) -> SCNGeometry {
        let vs=mesh.vertices.map { SCNVector3(SCNFloat($0.x),SCNFloat($0.y),SCNFloat($0.z)) }
        let ns=mesh.normals.map { SCNVector3(SCNFloat($0.x),SCNFloat($0.y),SCNFloat($0.z)) }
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
    @discardableResult private func ellipsoid(_ x:SCNFloat,_ y:SCNFloat,_ z:SCNFloat,_ pos:SCNVector3,_ mat:SCNMaterial,_ parent:SCNNode) -> SCNNode {
        let sphere=SCNSphere(radius:1); sphere.segmentCount=detail == .full ? 40:20
        let n=add(sphere,mat,pos,parent)
        n.scale=SCNVector3(x,y,z)
        return n
    }
    @discardableResult private func pill(_ from:SCNVector3,_ to:SCNVector3,r:CGFloat,mat:SCNMaterial,parent:SCNNode) -> SCNNode {
        let dx=to.x-from.x,dy=to.y-from.y,dz=to.z-from.z
        let length=sqrt(dx*dx+dy*dy+dz*dz)
        let capsule=SCNCapsule(capRadius:r,height:CGFloat(length)+2*r)
        capsule.radialSegmentCount=detail == .full ? 12:8; capsule.capSegmentCount=detail == .full ? 6:4
        let n=add(capsule,mat,SCNVector3((from.x+to.x)/2,(from.y+to.y)/2,(from.z+to.z)/2),parent)
        // A capsule is y-aligned. Convert a shortest-arc quaternion to rotation.
        if length > 0.0001 {
            let dot=dy/length
            if dot < -0.9999 { n.rotation=SCNVector4(1,0,0,SCNFloat.pi) }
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
        shape.ringSegmentCount=detail == .full ? 72:36; shape.pipeSegmentCount=detail == .full ? 16:8
        return add(shape,mat,position,parent)
    }
    private func starPath(points:Int, outer:CGFloat, inner:CGFloat) -> AvatarPath {
        let path=AvatarPath()
        for i in 0..<(points*2) {
            let a=CGFloat(i)*CGFloat.pi/CGFloat(points),r=i%2 == 0 ? outer:inner
            let point=CGPoint(x:r*sin(a),y:r*cos(a))
            if i == 0 { path.move(to:point) } else { path.addLine(to:point) }
        }
        path.close(); return path
    }
    private func sculptedBadge(_ path:AvatarPath, thickness:CGFloat, bevel:CGFloat, mat:SCNMaterial, at:SCNVector3, parent:SCNNode) -> SCNNode {
        let shape=SCNShape(path:path,extrusionDepth:thickness); shape.chamferRadius=bevel
        return add(shape,mat,at,parent)
    }
    /// Original ceramic sphere. Eye anchors are placed on the outward normal,
    /// not billboards: at an oblique angle a far eye shortens and self-occludes.
    private func makeStarCore(_ ceramic:SCNMaterial) {
        doll.name="avatar.mode.starCore"
        let radius:SCNFloat=0.86,cy:SCNFloat=0.13
        ellipsoid(radius,radius,radius,SCNVector3(0,cy,0),ceramic,doll).name="star.body"
        let iris=surface(AvatarColor(red:0.037,green:0.063,blue:0.112,alpha:1),roughness:0.22)
        let glint=SCNMaterial()
        glint.lightingModel = .constant
        glint.diffuse.contents=AvatarColor(white:0.98,alpha:1)
        for side:SCNFloat in [-1,1] {
            let lon=side*0.35, lat:SCNFloat=0.105
            let anchor=SCNNode()
            anchor.position=SCNVector3(radius*cos(lat)*sin(lon),cy+radius*sin(lat),radius*cos(lat)*cos(lon))
            anchor.eulerAngles=SCNVector3(-lat,lon,side*0.045)
            doll.addChildNode(anchor)
            let lid=SCNNode();anchor.addChildNode(lid);eyes.append(lid)
            let gaze=SCNNode();lid.addChildNode(gaze);gazes.append(gaze)
            ellipsoid(0.104,0.161,0.037,SCNVector3Zero,iris,gaze)
            ellipsoid(0.029,0.038,0.009,SCNVector3(-0.025,0.058,0.040),glint,gaze)
        }
        // A restrained ceramic inlay: visible passively only as a fine seam;
        // illuminated exclusively by measured PCM. Never a looping waveform.
        let band=SCNNode();band.name="star.measuredSeam";doll.addChildNode(band)
        let pearl=luminous(AvatarColor(red:0.77,green:0.97,blue:0.94,alpha:1),strength:0.48)
        let latitude:SCNFloat = -0.40
        let arc=(0...18).map { i -> SCNVector3 in
            let lon=(SCNFloat(i)/18-0.5)*1.85, r=radius+0.006
            return SCNVector3(r*cos(latitude)*sin(lon),cy+r*sin(latitude),r*cos(latitude)*cos(lon))
        }
        line(arc,r:0.018,mat:pearl,parent:band)
        band.opacity=0.14;starSeam=band
    }

    private func makeSprite(_ material:SCNMaterial) {
        doll.name="avatar.mode.sprite"
        let body=geometry(AvatarGeometry.body(p.body,rings:detail == .full ? 48:28,steps:detail == .full ? 96:56))
        add(body,material,SCNVector3Zero,doll).name="avatar.body"
        for side in [SCNFloat(-1),SCNFloat(1)]{makeEye(side:side)}
        makeGlasses();makeOrnament()
    }
    private func luminous(_ color:AvatarColor, strength:CGFloat=0.65) -> SCNMaterial {
        let m=surface(color,roughness:0.24,metalness:0.13)
        m.emission.contents=color;m.emission.intensity=strength
        return m
    }
    // Original separate orb, orbital ring system, 3D particles and state wave.
    private func makeMinimal(pigment:AvatarColor,finish:SCNMaterial) {
        doll.name="avatar.mode.minimal"
        finish.emission.contents=pigment;finish.emission.intensity=0.12
        let core=SCNSphere(radius:0.64);core.segmentCount=detail == .full ? 80:36
        add(core,finish,SCNVector3(0,0.05,0),doll)
        let orbit=SCNNode();doll.addChildNode(orbit);orbital=orbit
        orbit.name="avatar.minimal.orbits"
        let lit=luminous(pigment,strength:0.5)
        let soft=luminous(AvatarColor.white.withAlphaComponent(0.82),strength:0.50)
        for (i,r) in [CGFloat(0.80),0.91,1.01].enumerated() {
            let ring=torus(r,i==0 ? 0.016:0.011,i==1 ? soft:lit,SCNVector3(0,0.05,0),orbit)
            ring.eulerAngles=SCNVector3(0.63+SCNFloat(i)*0.43,SCNFloat(i)*0.69,0.13+SCNFloat(i)*0.51)
        }
        for i in 0..<24 {
            let a=SCNFloat(i)*2*SCNFloat.pi/24,r:SCNFloat=i%2==0 ? 0.88:0.99
            let y:SCNFloat=sin(a*2+0.4)*0.41,size:SCNFloat=i%5==0 ? 0.034:0.016
            ellipsoid(size,size,size,SCNVector3(cos(a)*r,y+0.05,sin(a)*r*0.52),i%5==0 ? soft:lit,orbit)
        }
        let wave=SCNNode();doll.addChildNode(wave);wave.name="avatar.minimal.stateWave"
        for i in 0..<13 {
            let bar=SCNBox(width:0.033,height:0.095,length:0.035,chamferRadius:0.014)
            statusBars.append(add(bar,lit,SCNVector3(SCNFloat(i-6)*0.079,-0.94,0.26),wave))
        }
    }
    // Original animal: real separate ears, paws, snout and articulated tail.
    private func makeAnimal(pigment:AvatarColor,finish:SCNMaterial) {
        doll.name="avatar.mode.animal"
        let cream=surface(AvatarColor(red:0.99,green:0.89,blue:0.80,alpha:1),roughness:0.48)
        let dark=surface(ink,roughness:0.46)
        let paw=surface(pigment,roughness:0.48)
        ellipsoid(0.52,0.53,0.43,SCNVector3(0,-0.46,-0.045),finish,doll).name="animal.body"
        ellipsoid(0.30,0.33,0.11,SCNVector3(0,-0.48,0.34),cream,doll)
        ellipsoid(0.77,0.66,0.64,SCNVector3(0,0.27,0),finish,doll).name="animal.head"
        for side:SCNFloat in [-1,1] {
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
        for side:SCNFloat in [-1,1]{makeEye(side:side,parent:face)}
        let tail=SCNNode();tail.position=SCNVector3(0.39,-0.63,-0.16);tail.eulerAngles.z=0.36
        doll.addChildNode(tail)
        ellipsoid(0.28,0.13,0.14,SCNVector3(0.20,0,0),finish,tail)
        ellipsoid(0.12,0.10,0.115,SCNVector3(0.35,0,0),cream,tail)
        articulated.append((tail,tail.eulerAngles,2))
    }
    // Original rounded robot with a dark visor, luminous eyes and moving joints.
    private func makeRobot(pigment:AvatarColor,finish:SCNMaterial) {
        doll.name="avatar.mode.robot"
        finish.roughness.contents=CGFloat(p.material==1 ? 0.48:0.24)
        finish.metalness.contents=CGFloat(p.material==2 ? 0.78:0.32)
        let visor=surface(AvatarColor(red:0.027,green:0.046,blue:0.064,alpha:1),roughness:0.22,metalness:0.16)
        let joint=surface(AvatarColor(white:0.16,alpha:1),roughness:0.38,metalness:0.46)
        let lightColor=p.eyeHue<0 ? AvatarColor(red:0.52,green:0.98,blue:0.92,alpha:1):AvatarColor(Persona.palette[p.eyeHue])
        let led=luminous(lightColor,strength:0.75)
        add(SCNBox(width:1.50,height:1.13,length:0.86,chamferRadius:0.22),finish,SCNVector3(0,0.27,0),doll).name="robot.head"
        add(SCNBox(width:1.25,height:0.83,length:0.10,chamferRadius:0.15),visor,SCNVector3(0,0.27,0.435),doll)
        add(SCNCylinder(radius:0.18,height:0.19),joint,SCNVector3(0,-0.37,0),doll)
        add(SCNBox(width:0.82,height:0.64,length:0.57,chamferRadius:0.17),finish,SCNVector3(0,-0.64,0),doll)
        add(SCNBox(width:0.32,height:0.11,length:0.03,chamferRadius:0.035),visor,SCNVector3(0,-0.56,0.294),doll)
        for j in 0..<3{ellipsoid(0.024,0.024,0.014,SCNVector3(SCNFloat(j-1)*0.075,-0.56,0.320),led,doll)}
        for side:SCNFloat in [-1,1]{
            let eye=SCNNode();doll.addChildNode(eye);eyes.append(eye)
            eye.position=SCNVector3(side*0.268,0.29,0.495)
            let gaze=SCNNode();eye.addChildNode(gaze);gazes.append(gaze)
            let sizes:[(SCNFloat,SCNFloat)]=[(0.104,0.175),(0.061,0.062),(0.116,0.116),(0.13,0.16),(0.11,0.178),(0.071,0.17),(0.12,0.14),(0.12,0.045)]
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


    /// Original stylized human character, articulated native nodes rather
    /// than a renamed sprite. Speech state is a visual mouth motion only;
    /// no phoneme timing is invented.
    private func makeHuman(clothing:SCNMaterial) {
        doll.name="avatar.mode.human"
        let skin=surface(AvatarColor(red:0.98,green:0.79,blue:0.68,alpha:1),roughness:0.47)
        let hair=surface(AvatarColor(red:0.18,green:0.11,blue:0.11,alpha:1),roughness:0.37)
        let iris=surface(p.eyeHue<0 ? AvatarColor(red:0.29,green:0.19,blue:0.15,alpha:1):AvatarColor(Persona.palette[p.eyeHue]),roughness:0.29)
        let lip=surface(AvatarColor(red:0.49,green:0.19,blue:0.22,alpha:1),roughness:0.5)
        let white=surface(AvatarColor(white:0.97,alpha:1),roughness:0.28)
        let shoe=surface(AvatarColor(red:0.13,green:0.15,blue:0.20,alpha:1),roughness:0.36)
        let head=SCNNode();head.position=SCNVector3(0,0.42,0);doll.addChildNode(head)
        head.name="human.head"
        ellipsoid(0.52,0.56,0.40,SCNVector3(0,0.015,-0.09),hair,head)
        if let mesh=NexusHumanMesh.face(full:detail == .full) {
            add(geometry(mesh),skin,SCNVector3(0,-0.04,0.10),head).name="human.face.sculpted"
        }else{ellipsoid(0.47,0.49,0.36,SCNVector3(0,-0.04,0.10),skin,head)}
        for side in [SCNFloat(-1),SCNFloat(1)] {
            ellipsoid(0.11,0.15,0.10,SCNVector3(side*0.45,-0.12,0.08),skin,head)
            let temple=ellipsoid(0.13,0.32,0.16,SCNVector3(side*0.40,0.09,-0.01),hair,head)
            temple.eulerAngles.z=side*0.22
            let eye=SCNNode();head.addChildNode(eye);eyes.append(eye)
            eye.position=SCNVector3(side*0.19,-0.085,0.435)
            let spec=NexusHumanEyeSpec.styles[p.eyes]
            let w=SCNFloat(spec.width),h=SCNFloat(spec.height)
            let gaze=SCNNode();eye.addChildNode(gaze);gazes.append(gaze)
            if spec.closed {
                line((-5...5).map{ j in
                    let x=SCNFloat(j)/5*w
                    return SCNVector3(x,0.015-0.035*(x/w)*(x/w),0.036)
                },r:0.013,mat:hair,parent:gaze)
            }else{
                ellipsoid(w,h,0.032,SCNVector3Zero,white,eye)
                let iw=w*0.66,ih=h*0.72
                ellipsoid(iw,ih,0.024,SCNVector3(0,-0.002,0.037),iris,gaze)
                ellipsoid(iw*0.60,ih*0.70,0.012,SCNVector3(0,-0.003,0.058),shoe,gaze)
                if spec.star {
                    sculptedBadge(starPath(points:4,outer:CGFloat(iw*0.62),inner:CGFloat(iw*0.26)),thickness:0.006,bevel:0.0015,mat:white,at:SCNVector3(-iw*0.08,ih*0.25,0.073),parent:gaze)
                }else if spec.highlight {
                    ellipsoid(iw*0.27,ih*0.26,0.009,SCNVector3(-iw*0.23,ih*0.39,0.073),white,gaze)
                }
                if spec.ring {
                    let ring=torus(CGFloat(iw*0.63),0.007,surface(AvatarColor(white:0.72,alpha:1),roughness:0.32),SCNVector3(0,0,0.066),gaze)
                    ring.eulerAngles.x=SCNFloat.pi/2
                    ring.scale=SCNVector3(1,1,ih/iw)
                }
                if spec.lashes {
                    for i in 0..<3 {
                        let x=side*(w*0.45+SCNFloat(i)*0.018)
                        pill(SCNVector3(x,h*0.81-SCNFloat(i)*0.015,0.038),SCNVector3(x+side*0.026,h*1.13-SCNFloat(i)*0.01,0.042),r:0.008,mat:hair,parent:eye)
                    }
                }
            }
            let brow=SCNNode();brow.position=SCNVector3(side*0.19,0.095,0.415);head.addChildNode(brow);humanBrows.append(brow)
            pill(SCNVector3(-0.09,0,0),SCNVector3(0.09,0,0),r:0.018,mat:hair,parent:brow)
        }
        if let mesh=NexusHumanMesh.fringe(full:detail == .full) {
            add(geometry(mesh),hair,SCNVector3Zero,head).name="human.fringe.swept"
        }
        ellipsoid(0.053,0.067,0.06,SCNVector3(0,-0.195,0.448),skin,head)
        let mouth=ellipsoid(0.070,0.032,0.015,SCNVector3(0,-0.30,0.405),lip,head)
        humanMouth=mouth;mouth.name="human.mouth"
        let neck=SCNNode();neck.position=SCNVector3(0,-0.07,0);doll.addChildNode(neck)
        add(SCNCylinder(radius:0.105,height:0.19),skin,SCNVector3Zero,neck)
        add(SCNBox(width:0.62,height:0.55,length:0.38,chamferRadius:0.16),clothing,SCNVector3(0,-0.38,0),doll).name="human.body"
        // Collar and jacket seam.
        line([SCNVector3(-0.16,-0.14,0.20),SCNVector3(0,-0.32,0.211),SCNVector3(0.16,-0.14,0.20)],r:0.018,mat:white,parent:doll)
        pill(SCNVector3(0,-0.32,0.21),SCNVector3(0,-0.59,0.21),r:0.012,mat:white,parent:doll)
        for side in [SCNFloat(-1),SCNFloat(1)] {
            let arm=SCNNode();arm.position=SCNVector3(side*0.28,-0.23,0);arm.eulerAngles.z=side*0.30;doll.addChildNode(arm)
            arm.name=side<0 ? "human.arm.left":"human.arm.right"
            pill(SCNVector3Zero,SCNVector3(0,-0.24,0),r:0.091,mat:clothing,parent:arm)
            let lower=SCNNode();lower.position=SCNVector3(0,-0.25,0);arm.addChildNode(lower);lower.eulerAngles.z=side*0.17
            pill(SCNVector3Zero,SCNVector3(0,-0.16,0.035),r:0.069,mat:skin,parent:lower)
            ellipsoid(0.072,0.084,0.065,SCNVector3(0,-0.19,0.038),skin,lower)
            articulated.append((arm,arm.eulerAngles,side<0 ? 3:4))
            articulated.append((lower,lower.eulerAngles,side<0 ? 3:4))
            let leg=SCNNode();leg.position=SCNVector3(side*0.15,-0.61,0);doll.addChildNode(leg)
            leg.name=side<0 ? "human.leg.left":"human.leg.right"
            pill(SCNVector3Zero,SCNVector3(0,-0.26,0),r:0.105,mat:shoe,parent:leg)
            ellipsoid(0.135,0.083,0.18,SCNVector3(0,-0.30,0.042),shoe,leg)
            articulated.append((leg,leg.eulerAngles,side<0 ? 6:7))
        }
    }

    private func makeEye(side:SCNFloat,parent:SCNNode?=nil) {
        let anchor=SCNNode()
        anchor.position=SCNVector3(side*0.273,0.025,0.635)
        (parent ?? doll).addChildNode(anchor)
        eyes.append(anchor)
        let gaze=SCNNode(); anchor.addChildNode(gaze); gazes.append(gaze)
        // Dark, vertically oval inset eyes with one large softbox highlight,
        // no cherry cheeks or floating eyeballs. Alternate expressions keep scale stable.
        let sizes:[(SCNFloat,SCNFloat)]=[(0.174,0.255),(0.088,0.090),(0.162,0.163),(0.16,0.228),(0.167,0.243),(0.103,0.243),(0.171,0.231),(0.168,0.062)]
        let (w,h)=sizes[p.eyes]
        let base=surface(ink,roughness:0.42)
        if p.eyes == 7 {
            line((-6...6).map { j in
                let x=SCNFloat(j)/6*w
                return SCNVector3(x,0.035-0.07*(x/w)*(x/w),0.045)
            },r:0.025,mat:base,parent:gaze)
            return
        }
        ellipsoid(w,h,0.068,SCNVector3Zero,base,gaze)
        if p.eyeHue >= 0 || p.eyes == 6 {
            let iris:AvatarColor=p.eyeHue >= 0 ? AvatarColor(Persona.palette[p.eyeHue]) : AvatarColor(red:0.16,green:0.43,blue:0.67,alpha:1)
            ellipsoid(w*0.61,h*0.60,0.019,SCNVector3(0,-0.016,0.055),surface(iris,roughness:0.29),gaze)
            ellipsoid(w*0.32,h*0.36,0.016,SCNVector3(0,-0.012,0.074),base,gaze)
        }
        let glint=SCNMaterial()
        glint.lightingModel = .constant
        glint.diffuse.contents=AvatarColor(white:0.99,alpha:1)
        if p.eyes == 3 {
            sculptedBadge(starPath(points:4,outer:0.092,inner:0.036),thickness:0.008,bevel:0.002,mat:glint,at:SCNVector3(-0.02,0.065,0.070),parent:gaze)
        } else if p.eyes != 1 {
            ellipsoid(w*0.40,w*0.40,0.011,SCNVector3(-w*0.12,h*0.41,p.eyeHue >= 0 || p.eyes == 6 ? 0.092:0.062),glint,gaze)
        } else {
            // The smallest "bean" eye still needs a readable specular point
            // against dark body colors at conversation-header size.
            ellipsoid(w*0.24,w*0.24,0.008,SCNVector3(-w*0.15,h*0.37,0.066),glint,gaze)
        }
        if p.eyes == 4 {
            for i in 0..<3 {
                let x=side*(w*0.51+SCNFloat(i)*0.036)
                pill(SCNVector3(x,h*0.79-SCNFloat(i)*0.026,0.041),SCNVector3(x+side*0.036,h*1.02-SCNFloat(i)*0.012,0.052),r:0.014,mat:base,parent:gaze)
            }
        }
    }
    private func makeGlasses() {
        guard p.glasses != 0 else { return }
        let frame=surface(ink,roughness:0.39)
        let shades=surface(AvatarColor(red:0.065,green:0.073,blue:0.09,alpha:1),roughness:0.19)
        for side:SCNFloat in [-1,1] {
            if p.glasses == 2 && side == -1 { continue }
            let cx=side*0.273
            if p.glasses == 4 || p.glasses == 5 {
                let rx:SCNFloat=0.225, ry:SCNFloat=0.215
                var vertices=[SCNVector3]()
                for i in 0..<40 {
                    let a=SCNFloat(i)*2*SCNFloat.pi/40
                    let x=cos(a),y=sin(a)
                    let sx=(x<0 ? -1:1)*pow(abs(x),0.58)
                    let sy=(y<0 ? -1:1)*pow(abs(y),0.58)
                    vertices.append(SCNVector3(cx+sx*rx,0.025+sy*ry+(p.glasses == 5 ? sx*side*0.055:0),0.728))
                }
                line(vertices,r:0.031,mat:frame,parent:doll,closed:true)
                let path=AvatarPath()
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
                let chain=surface(AvatarColor(Persona.palette[p.metal]),roughness:0.3,metalness:0.60)
                for j in 0..<7 {
                    let t=SCNFloat(j)/6
                    let loop=torus(0.026,0.009,chain,SCNVector3(cx+0.224+0.06*t,-0.19-0.30*t,0.62-0.06*t),doll)
                    loop.eulerAngles.x=SCNFloat.pi/2; loop.eulerAngles.y=j%2 == 0 ? 0:SCNFloat.pi/2
                }
            }
        }
        if [3,4,5].contains(p.glasses) { pill(SCNVector3(-0.067,0.07,0.75),SCNVector3(0.067,0.07,0.75),r:0.026,mat:frame,parent:doll) }
    }
    private func makeOrnament() {
        guard p.ornament != 0 else { return }
        let vivid=AvatarColor(Persona.palette[p.metal])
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
            add(geometry(AvatarGeometry.crown(steps:detail == .full ? 128:64)),metal,SCNVector3Zero,cap)
            torus(0.374,0.047,metal,SCNVector3(0,0.025,0),cap)
            torus(0.401,0.019,metal,SCNVector3(0,0.091,0),cap)
            for i in 0..<4 {
                let a=SCNFloat(i)*SCNFloat.pi/2
                ellipsoid(0.061,0.061,0.061,SCNVector3(sin(a)*0.428,SCNFloat(AvatarGeometry.crownHeight(Double(a)))+0.05,cos(a)*0.428),metal,cap)
            }
        case 2:
            cap.position=SCNVector3Zero; cap.eulerAngles=SCNVector3Zero
            let band=(0...26).map { i -> SCNVector3 in
                let a=SCNFloat(i)*SCNFloat.pi/26
                return SCNVector3(cos(a)*1.005,sin(a)*1.055+0.01,-0.07)
            }
            line(band,r:0.066,mat:metal,parent:cap)
            for side:SCNFloat in [-1,1] {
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
            for side:SCNFloat in [-1,1] {
                let leaf=ellipsoid(0.124,0.26,0.081,SCNVector3(side*0.136,0.25,0.025),fabric,cap)
                leaf.eulerAngles.z = -side*0.63
            }
        case 6:
            let path=AvatarPath()
            for i in 0...80 {
                let a=CGFloat(i)*2*CGFloat.pi/80
                let q=CGPoint(x:0.019*16*pow(sin(a),3),y:0.019*(13*cos(a)-5*cos(2*a)-2*cos(3*a)-cos(4*a)))
                if i == 0 { path.move(to:q) } else { path.addLine(to:q) }
            }
            path.close(); sculptedBadge(path,thickness:0.15,bevel:0.035,mat:metal,at:SCNVector3(0,0.28,0.22),parent:cap)
        case 7:
            for side:SCNFloat in [-1,1] {
                let bow=ellipsoid(0.29,0.19,0.13,SCNVector3(side*0.20,0.19,0.19),fabric,cap)
                bow.eulerAngles.z=side*0.16
            }
            ellipsoid(0.104,0.128,0.143,SCNVector3(0,0.20,0.27),metal,cap)
        case 8:
            add(SCNCone(topRadius:0.35,bottomRadius:0.48,height:0.32),fabric,SCNVector3(0,0.14,0),cap)
            add(SCNCone(topRadius:0.48,bottomRadius:0.60,height:0.10),fabric,SCNVector3(0,-0.035,0),cap)
            torus(0.467,0.035,metal,SCNVector3(0,0.015,0),cap)
        case 9:
            let top=SCNCylinder(radius:0.31,height:0.37); top.radialSegmentCount=detail == .full ? 64:32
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


    /// Small physical props driven only by the supplied mood. They are
    /// removed on state transitions; no geometry churn during frame updates.
    private func makeMoodProp(_ mood:DotMood,still:Bool,toolPose:DotToolPose) {
        guard [0,2,3,5].contains(p.mode) || mood == .offline else{return}
        let root=SCNNode()
        root.name="avatar.mood."+mood.rawValue
        root.position=SCNVector3(0,-0.53,0.56)
        let dark=surface(AvatarColor(red:0.14,green:0.19,blue:0.26,alpha:1),roughness:0.34,metalness:0.15)
        let ivory=surface(AvatarColor(red:0.98,green:0.92,blue:0.80,alpha:1),roughness:0.54)
        let blue=surface(AvatarColor(red:0.25,green:0.57,blue:0.85,alpha:1),roughness:0.26,metalness:0.25)
        let glow=luminous(AvatarColor(red:0.47,green:0.86,blue:0.98,alpha:1),strength:0.50)
        let hand=surface(AvatarColor(Persona.palette[p.hue]),roughness:0.32)
        var moving:SCNNode?
        switch mood {
        case .reading:
            for side:SCNFloat in [-1,1] {
                let page=SCNNode();page.position=SCNVector3(side*0.20,0,0);page.eulerAngles.y=side*0.22
                root.addChildNode(page)
                add(SCNBox(width:0.40,height:0.34,length:0.05,chamferRadius:0.018),blue,SCNVector3(0,0,-0.024),page)
                add(SCNBox(width:0.37,height:0.31,length:0.026,chamferRadius:0.014),ivory,SCNVector3(0,0,0.012),page)
                for n in 0..<4 {
                    let y=0.092-SCNFloat(n)*0.055
                    pill(SCNVector3(-0.125,y,0.029),SCNVector3(n==3 ? 0.05:0.125,y,0.029),r:0.007,mat:dark,parent:page)
                }
            }
            pill(SCNVector3(0,-0.17,0),SCNVector3(0,0.17,0),r:0.013,mat:blue,parent:root)
        case .coding:
            let screen=SCNNode();screen.position=SCNVector3(0,0.08,0);screen.eulerAngles.x = -0.17;root.addChildNode(screen)
            add(SCNBox(width:0.73,height:0.40,length:0.045,chamferRadius:0.035),dark,SCNVector3Zero,screen)
            add(SCNBox(width:0.65,height:0.32,length:0.013,chamferRadius:0.016),blue,SCNVector3(0,0,0.029),screen)
            for n in 0..<3 {
                let y=0.085-SCNFloat(n)*0.082
                pill(SCNVector3(-0.22,y,0.041),SCNVector3(n==1 ? 0.10:0.17,y,0.041),r:0.010,mat:glow,parent:screen)
            }
            let keyboard=SCNNode();keyboard.position=SCNVector3(0,-0.18,0.14);keyboard.eulerAngles.x=0.88;root.addChildNode(keyboard)
            add(SCNBox(width:0.77,height:0.28,length:0.040,chamferRadius:0.025),dark,SCNVector3Zero,keyboard)
            for row in 0..<3 {for col in 0..<7{
                add(SCNBox(width:0.074,height:0.050,length:0.013,chamferRadius:0.006),ivory,SCNVector3(-0.28+SCNFloat(col)*0.093,-0.085+SCNFloat(row)*0.08,0.027),keyboard)
            }}
            let finger=ellipsoid(0.075,0.052,0.083,SCNVector3(0.22,-0.13,0.24),hand,root);moving=finger
        case .searching:
            root.position=SCNVector3(0.42,-0.37,0.58)
            torus(0.15,0.032,blue,SCNVector3(0,0.10,0),root).eulerAngles.x=SCNFloat.pi/2
            pill(SCNVector3(0.10,0,0),SCNVector3(0.25,-0.18,0),r:0.034,mat:dark,parent:root)
            moving=root

        case .tool:
            root.position=SCNVector3(0.38,-0.43,0.61)
            let detailNode=SCNNode();detailNode.name="avatar.tool."+toolPose.rawValue;root.addChildNode(detailNode)
            switch toolPose {
            case .terminal:
                add(SCNBox(width:0.57,height:0.39,length:0.065,chamferRadius:0.045),dark,SCNVector3Zero,detailNode)
                line([SCNVector3(-0.18,0.09,0.045),SCNVector3(-0.09,0,0.045),SCNVector3(-0.18,-0.09,0.045)],r:0.018,mat:glow,parent:detailNode)
                pill(SCNVector3(-0.015,-0.09,0.045),SCNVector3(0.14,-0.09,0.045),r:0.015,mat:glow,parent:detailNode)
            case .files:
                add(SCNBox(width:0.49,height:0.34,length:0.09,chamferRadius:0.04),blue,SCNVector3(0,-0.015,0),detailNode)
                add(SCNBox(width:0.19,height:0.11,length:0.08,chamferRadius:0.025),blue,SCNVector3(-0.14,0.16,-0.004),detailNode)
                add(SCNBox(width:0.27,height:0.18,length:0.02,chamferRadius:0.015),ivory,SCNVector3(0.03,0.035,0.065),detailNode)
                for j in 0..<3 {pill(SCNVector3(-0.06,0.085-SCNFloat(j)*0.045,0.082),SCNVector3(0.10,0.085-SCNFloat(j)*0.045,0.082),r:0.007,mat:dark,parent:detailNode)}
            case .browser:
                add(SCNBox(width:0.58,height:0.40,length:0.065,chamferRadius:0.042),ivory,SCNVector3Zero,detailNode)
                add(SCNBox(width:0.53,height:0.078,length:0.015,chamferRadius:0.02),dark,SCNVector3(0,0.14,0.043),detailNode)
                for j in 0..<3{ellipsoid(0.014,0.014,0.009,SCNVector3(-0.22+SCNFloat(j)*0.047,0.14,0.054),glow,detailNode)}
                for j in 0..<3{pill(SCNVector3(-0.19,0.045-SCNFloat(j)*0.067,0.044),SCNVector3(j==2 ? 0.08:0.19,0.045-SCNFloat(j)*0.067,0.044),r:0.012,mat:blue,parent:detailNode)}
            case .repository:
                let points=[SCNVector3(-0.17,-0.14,0),SCNVector3(-0.17,0.11,0),SCNVector3(0.16,0.12,0),SCNVector3(0.16,-0.13,0)]
                line([points[0],points[1],points[2],points[3]],r:0.022,mat:blue,parent:detailNode)
                pill(points[0],points[3],r:0.018,mat:dark,parent:detailNode)
                for point in points{ellipsoid(0.068,0.068,0.068,point,glow,detailNode)}
            case .calculation:
                add(SCNBox(width:0.36,height:0.49,length:0.075,chamferRadius:0.05),dark,SCNVector3Zero,detailNode)
                add(SCNBox(width:0.27,height:0.11,length:0.016,chamferRadius:0.016),glow,SCNVector3(0,0.15,0.045),detailNode)
                for row in 0..<3{for column in 0..<3{
                    add(SCNBox(width:0.056,height:0.056,length:0.02,chamferRadius:0.009),ivory,SCNVector3(-0.09+SCNFloat(column)*0.09,0.045-SCNFloat(row)*0.082,0.048),detailNode)
                }}
            case .clock:
                let face=add(SCNCylinder(radius:0.19,height:0.045),ivory,SCNVector3Zero,detailNode);face.eulerAngles.x=SCNFloat.pi/2
                torus(0.18,0.020,blue,SCNVector3(0,0,0.018),detailNode).eulerAngles.x=SCNFloat.pi/2
                pill(SCNVector3(0,0,0.031),SCNVector3(0.04,0.105,0.031),r:0.012,mat:dark,parent:detailNode)
                pill(SCNVector3(0,0,0.031),SCNVector3(-0.095,-0.045,0.031),r:0.010,mat:blue,parent:detailNode)
            case .generic:
                pill(SCNVector3(-0.13,-0.16,0),SCNVector3(0.10,0.09,0),r:0.046,mat:blue,parent:detailNode)
                torus(0.083,0.035,blue,SCNVector3(0.14,0.14,0),detailNode).eulerAngles.x=SCNFloat.pi/2
            }
            moving=detailNode
        case .dispatching:
            root.position=SCNVector3(0.42,-0.31,0.56)
            let plane=AvatarPath()
            plane.move(to:CGPoint(x:-0.25,y:-0.12));plane.addLine(to:CGPoint(x:0.29,y:0.17));plane.addLine(to:CGPoint(x:0.09,y:-0.28));plane.addLine(to:CGPoint(x:-0.01,y:-0.07));plane.close()
            let air=sculptedBadge(plane,thickness:0.036,bevel:0.009,mat:ivory,at:SCNVector3Zero,parent:root)
            pill(SCNVector3(-0.01,-0.07,0.024),SCNVector3(0.25,0.15,0.024),r:0.008,mat:blue,parent:root)
            moving=air
        case .approval:
            root.position=SCNVector3(0.53,-0.01,0.46)
            pill(SCNVector3(-0.06,-0.29,0),SCNVector3(0.04,-0.07,0),r:0.055,mat:hand,parent:root)
            ellipsoid(0.10,0.12,0.070,SCNVector3(0.04,0.015,0),hand,root)
            for n in 0..<4 {
                let x=SCNFloat(n)*0.046-0.025
                pill(SCNVector3(x,0.045,0),SCNVector3(x,0.18+(n==1 ? 0.027:0),0),r:0.023,mat:hand,parent:root)
            }
            moving=root
        case .offline:
            root.position=SCNVector3(0.43,-0.32,0.58)
            let gray=surface(AvatarColor(white:0.42,alpha:1),roughness:0.58)
            let a=torus(0.10,0.025,gray,SCNVector3(-0.085,0.065,0),root);a.eulerAngles.x=SCNFloat.pi/2
            let b=torus(0.10,0.025,gray,SCNVector3(0.085,-0.065,0),root);b.eulerAngles.x=SCNFloat.pi/2
            pill(SCNVector3(-0.18,-0.16,0.04),SCNVector3(0.18,0.16,0.04),r:0.022,mat:ivory,parent:root)
        default:return
        }
        responseRoot.addChildNode(root);moodProp=root
        if !still,let moving {
            let rest=moving.position,angle=moving.eulerAngles.z
            moving.runAction(.repeatForever(.customAction(duration:1.8){node,t in
                let w=sin(SCNFloat(t/1.8)*2*SCNFloat.pi)
                node.position=SCNVector3(rest.x,rest.y+(mood == .coding ? 0.025:0.045)*w,rest.z)
                node.eulerAngles.z=angle+(mood == .approval ? 0.15:0.075)*w
            }),forKey:"avatar.prop")
        }
    }
    private func clearCelebration() {
        celebration?.enumerateChildNodes{node,_ in node.removeAllActions()}
        celebration?.removeAllActions();celebration?.removeFromParentNode();celebration=nil
    }
    func stop() {
        clearCelebration()
        starSeam?.opacity=0.14
        audioSpeechActive=false;audioBarsActive=false
        moodProp?.enumerateChildNodes{node,_ in node.removeAllActions()}
        moodProp?.removeAllActions();moodProp?.removeFromParentNode();moodProp=nil
        motionRoot.removeAllActions(); responseRoot.removeAllActions()
        eyes.forEach { $0.removeAllActions() }; gazes.forEach { $0.removeAllActions() }
        orbital?.removeAllActions();humanMouth?.removeAllActions()
        for bar in statusBars{bar.removeAllActions()}
        for item in articulated{item.node.removeAllActions();item.node.eulerAngles=item.rest}
    }
    private func articulationBase(rest:SCNVector3,kind:Int,mood:DotMood)->SCNVector3 {
        let side:SCNFloat=(kind==0 || kind==3 || kind==6) ? -1:1
        let raised:SCNFloat=(kind==3 || kind==4) ? (mood == .completed ? side*0.60:(mood == .approval && kind==4 ? 1.45:(mood == .dispatching && kind==4 ? 0.55:0))):0
        var pose=rest
        pose.z+=raised
        if kind==3 || kind==4 {pose.x+=(mood == .reading || mood == .coding ? 0.24:0)}
        return pose
    }
    func animate(mood:DotMood,still:Bool,style:Int,toolPose:DotToolPose = .generic) {
        let priorMotion=AvatarDisplayedPose.capture(motionRoot)
        let priorResponse=AvatarDisplayedPose.capture(responseRoot)
        stop()
        makeMoodProp(mood,still:still,toolPose:toolPose)
        let signature=DotMotionSignature.forMood(mood)
        let sleepy = mood == .sleeping || mood == .offline
        let expressionScale:SCNFloat=(p.expression == 1 ? 1.08:(p.expression == 2 ? 0.82:1.0))*(mood == .completed ? 0.76:1.0)
        let slumber: SCNFloat = sleepy ? 0.15:expressionScale
        let gazeDirection=mood.gaze
        let aim=(SCNFloat(gazeDirection.0),SCNFloat(gazeDirection.1))
        for eye in eyes { eye.scale=SCNVector3(1,slumber,1) }
        for gaze in gazes { gaze.position=SCNVector3(aim.0,aim.1,0) }
        humanMouth?.scale.y=0.032*(mood == .completed ? 0.72:(mood == .speaking ? 1.8:0.72))
        humanMouth?.scale.x=mood == .completed ? 0.10:(mood == .error ? 0.045:0.070)
        for (index,brow) in humanBrows.enumerated(){
            let side:SCNFloat=index==0 ? -1:1
            brow.eulerAngles.z=side*(mood == .error ? 0.24:(mood == .thinking ? -0.12:0.035))
            brow.position.y=mood == .approval || mood == .completed ? 0.125:0.095
        }
        if still {
            AvatarDisplayedPose.neutral.apply(to:responseRoot)
            for item in articulated {item.node.eulerAngles=articulationBase(rest:item.rest,kind:item.kind,mood:mood)}
            statusBars.forEach{$0.scale.y=0.45}
            motionRoot.position=SCNVector3(0,SCNFloat(signature.lift),0)
            motionRoot.eulerAngles=SCNVector3(SCNFloat(signature.pitch),0,SCNFloat(signature.roll))
            motionRoot.scale=SCNVector3(1,1,1)
            if mood == .completed {celebrate(recovery:false,still:true)}
            return
        }
        let lively: SCNFloat = style == 2 ? 1.36 : (style == 1 ? 0.56:1)
        let basePosition=SCNVector3(0,SCNFloat(signature.lift),0)
        let baseRotation=SCNVector3(SCNFloat(signature.pitch),0,SCNFloat(signature.roll))
        let amp=SCNFloat(signature.breathe),period=signature.period*(style == 1 ? 1.18:(style==2 ? 0.86:1))
        priorMotion.apply(to:motionRoot)
        priorResponse.apply(to:responseRoot)
        let base=AvatarDisplayedPose(position:basePosition,rotation:baseRotation,scale:SCNVector3(1,1,1))
        let transition=SCNAction.customAction(duration:0.30) { node,t in
            priorMotion.interpolated(to:base,fraction:SCNFloat(t/0.30)).apply(to:node)
        }
        responseRoot.runAction(.customAction(duration:0.30){node,t in
            priorResponse.interpolated(to:.neutral,fraction:SCNFloat(t/0.30)).apply(to:node)
        },forKey:"avatar.responseSettle")
        let breathe=SCNAction.customAction(duration:period) { node,t in
            let phase=(SCNFloat(t)/SCNFloat(period))*2*SCNFloat.pi
            let wave=sin(phase)
            let yaw=SCNFloat(signature.yawAmplitude)*lively*wave
            let tilt=SCNFloat(0.018)*lively*wave
            let puff=SCNFloat(signature.squash)*lively*wave
            node.position=SCNVector3(0,basePosition.y+amp*lively*wave,0)
            node.eulerAngles=SCNVector3(baseRotation.x+puff,yaw,baseRotation.z+tilt)
            node.scale=SCNVector3(1+puff,1-puff*0.75,1+puff*0.35)
        }
        motionRoot.runAction(.sequence([transition,.repeatForever(breathe)]),forKey:"avatar.breathe")
        if !sleepy {
            let delays=(0..<4).map{ _ in Double.random(in:signature.blinkMin...signature.blinkMax) }
            for eye in eyes {
                func blink(_ delay:Double) -> SCNAction {
                    let close=SCNAction.customAction(duration:0.092) { n,t in n.scale.y=expressionScale*(1-0.94*SCNFloat(t/0.092)) }
                    let open=SCNAction.customAction(duration:0.12) { n,t in n.scale.y=expressionScale*(0.06+0.94*SCNFloat(t/0.12)) }
                    return .sequence([.wait(duration:delay),close,.wait(duration:0.035),open])
                }
                eye.runAction(.repeatForever(.sequence(delays.map{blink($0)})),forKey:"avatar.blink")
            }
        }
        for gaze in gazes {
            let glance=SCNAction.customAction(duration:period) { node,t in
                let phase=(SCNFloat(t)/SCNFloat(period))*2*SCNFloat.pi
                let x=SCNFloat(signature.gazeSweep)*sin(phase)
                let y=(mood == .speaking ? SCNFloat(0.009):SCNFloat(0.004))*sin(phase*2)
                node.position=SCNVector3(aim.0+x,aim.1+y,0)
            }
            gaze.runAction(.repeatForever(glance),forKey:"avatar.gaze")
        }
        if let orbital {
            let speed:Double=mood == .speaking || mood == .thinking || mood == .searching ? 5:12
            orbital.runAction(.repeatForever(.rotateBy(x:0,y:0,z:2*CGFloat.pi,duration:speed)),forKey:"avatar.orbit")
        }
        decorativeBars(mood:mood,period:period)
        if mood == .speaking {decorativeMouth()}
        for item in articulated {
            let strength:SCNFloat=mood == .listening ? 0.07:(mood == .completed || mood == .speaking ? 0.24:0.07)
            let side:SCNFloat=(item.kind==0 || item.kind==3 || item.kind==6) ? -1:1
            let basePose=articulationBase(rest:item.rest,kind:item.kind,mood:mood)
            let frequency:SCNFloat=item.kind==2 ? 2:1
            let articulation=SCNAction.customAction(duration:period) { node,t in
                let theta=SCNFloat(t)/SCNFloat(period)*2*SCNFloat.pi
                node.eulerAngles=SCNVector3(basePose.x,basePose.y,basePose.z+side*(item.kind>=6 ? strength*0.32:strength)*sin(theta*frequency))
            }
            item.node.runAction(.repeatForever(articulation),forKey:"avatar.articulation")
        }
        if mood == .completed {tap(variant:0);celebrate(recovery:false,still:false)}
    }

    private func decorativeMouth() {
        guard let mouth=humanMouth else{return}
        mouth.removeAction(forKey:"avatar.audioMouth")
        mouth.runAction(.repeatForever(.customAction(duration:0.48){node,t in
            // Nil actual PCM: state-level illustration, not an audio measurement.
            node.scale.y=0.032*(0.65+1.15*abs(sin(SCNFloat(t/0.48)*SCNFloat.pi)))
        }),forKey:"avatar.speakingMouth")
    }
    private func decorativeBars(mood:DotMood,period:Double) {
        for (index,bar) in statusBars.enumerated(){
            bar.removeAction(forKey:"avatar.audioEnvelope")
            let activity:SCNFloat=(mood == .speaking || mood == .thinking || mood == .listening) ? 1.2:0.26
            let wave=SCNAction.customAction(duration:period) { node,t in
                let theta=SCNFloat(t)/SCNFloat(period)*2*SCNFloat.pi+SCNFloat(index)*0.47
                node.scale.y=0.4+activity*abs(sin(theta*2))
            }
            bar.runAction(.repeatForever(wave),forKey:"avatar.stateWave")
        }
    }
    private func scaleY(_ node:SCNNode,to target:SCNFloat,key:String) {
        node.removeAction(forKey:key)
        let start=node.presentation.scale.y
        node.runAction(.customAction(duration:0.10){n,t in
            let q=min(max(SCNFloat(t/0.10),0),1)
            n.scale.y=start+(target-start)*q
        },forKey:key)
    }
    func updateAudioEnvelope(speech:Double?,listening:Double?,mood:DotMood) {
        if let seam=starSeam {
            let level=mood == .speaking ? DotAudioEnvelope.normalized(speech):mood == .listening ? DotAudioEnvelope.normalized(listening):nil
            seam.opacity=CGFloat(0.14+0.86*(level ?? 0))
            return
        }
        // Never drive a mouth from microphone input. Both channels remain
        // nil unless a real controller supplies its measured 0..1 level.
        if mood == .speaking,let actual=DotAudioEnvelope.normalized(speech) {
            audioSpeechActive=true
            if let mouth=humanMouth {
                mouth.removeAction(forKey:"avatar.speakingMouth")
                scaleY(mouth,to:SCNFloat(DotAudioEnvelope.speakingMouth(actual)),key:"avatar.audioMouth")
            }
        }else if audioSpeechActive {
            audioSpeechActive=false
            if mood == .speaking {decorativeMouth()}
        }
        let level=mood == .speaking ? DotAudioEnvelope.normalized(speech):(mood == .listening ? DotAudioEnvelope.normalized(listening):nil)
        if let level {
            audioBarsActive=true
            let midpoint=Double(max(1,statusBars.count-1))/2
            for (index,bar) in statusBars.enumerated() {
                bar.removeAction(forKey:"avatar.stateWave")
                let position=1-abs(Double(index)-midpoint)/max(1,midpoint)
                // Single measured amplitude envelope distributed spatially,
                // expressly not a fabricated FFT/frequency spectrum.
                let target=0.30+level*(0.35+1.45*max(0,position))
                scaleY(bar,to:SCNFloat(target),key:"avatar.audioEnvelope")
            }
        }else if audioBarsActive {
            audioBarsActive=false
            decorativeBars(mood:mood,period:DotMotionSignature.forMood(mood).period)
        }
    }
    private func celebrate(recovery:Bool,still:Bool) {
        clearCelebration()
        let root=SCNNode();root.name=recovery ? "avatar.reconnected":"avatar.completed";motionRoot.addChildNode(root);celebration=root
        let color:AvatarColor=recovery ? AvatarColor(red:0.32,green:0.88,blue:0.70,alpha:1):AvatarColor(red:1,green:0.83,blue:0.39,alpha:1)
        let material=luminous(color,strength:0.40)
        for (index,side) in [SCNFloat(-1),SCNFloat(1)].enumerated(){
            let sparkle=sculptedBadge(starPath(points:4,outer:0.072,inner:0.027),thickness:0.022,bevel:0.006,mat:material,at:SCNVector3(side*0.67,0.48,0.42),parent:root)
            sparkle.eulerAngles.z=side*0.26
            ellipsoid(0.031,0.031,0.031,SCNVector3(side*0.80,0.20,0.42),material,root)
            if !still {
                let start=sparkle.position
                sparkle.runAction(.customAction(duration:0.85){node,t in
                    let q=min(SCNFloat(t/0.85),1),w=sin(SCNFloat.pi*q)
                    node.position=SCNVector3(start.x+side*q*0.11,start.y+q*0.15,start.z)
                    node.scale=SCNVector3(0.6+w*0.7,0.6+w*0.7,0.6+w*0.7)
                    node.eulerAngles.z=side*(0.26+q*0.32)+SCNFloat(index)*0.01
                })
            }
        }
        if !still {
            root.runAction(.sequence([.wait(duration:0.38),.fadeOpacity(to:0,duration:0.52),.removeFromParentNode()]),forKey:"avatar.celebrate")
        }
    }
    func reconnected() {tap(variant:0);celebrate(recovery:true,still:false)}
    func tap(variant: Int) {
        let prior=AvatarDisplayedPose.capture(responseRoot)
        responseRoot.removeAllActions()
        prior.apply(to:responseRoot)
        let tilt:SCNFloat=variant == 1 ? -0.10 : (variant == 2 ? 0.10:0)
        let bounce=SCNAction.customAction(duration:0.54) { n,t in
            let q=min(max(SCNFloat(t/0.54),0),1), wave=sin(SCNFloat.pi*q)
            let target=AvatarDisplayedPose(position:SCNVector3(0,0.102*wave,0),rotation:SCNVector3(0,0,tilt*wave),
                                           scale:SCNVector3(1+0.035*wave,1-0.07*wave,1+0.025*wave))
            prior.interpolated(to:target,fraction:min(q/0.24,1)).apply(to:n)
        }
        responseRoot.runAction(bounce,forKey:"avatar.tap")
    }
}
public enum NexusAvatarMoodCheck {
    /// Apple renderer contract: actual geometry prop exists only in the active
    /// state. No network or screenshot claim.
    public static func run() {
        let rig=AvatarRig(Persona())
        let reduced=AvatarRig(Persona(),detail:.economy)
        for mode in 0...6 {
            var sample=Persona();sample.mode=mode
            let portrait=AvatarRig(sample,detail:.economy)
            precondition(portrait.camera.camera?.wantsHDR==true)
            precondition(portrait.camera.camera?.wantsExposureAdaptation==false)
            precondition((portrait.camera.camera?.exposureOffset ?? 0)>0)
            precondition(portrait.scene.lightingEnvironment.intensity>1)
            portrait.stop()
        }
        let fullGeometry=rig.scene.rootNode.childNode(withName:"avatar.body",recursively:true)?.geometry
        let reducedGeometry=reduced.scene.rootNode.childNode(withName:"avatar.body",recursively:true)?.geometry
        let fullCount=fullGeometry?.sources(for:.vertex).first?.vectorCount ?? 0
        let reducedCount=reducedGeometry?.sources(for:.vertex).first?.vectorCount ?? 0
        precondition(fullCount>reducedCount && reducedCount>1000)
        reduced.stop()
        for mood in [DotMood.reading,.coding,.searching,.tool,.dispatching,.approval] {
            rig.animate(mood:mood,still:true,style:0)
            let prop=rig.scene.rootNode.childNode(withName:"avatar.mood."+mood.rawValue,recursively:true)
            precondition(prop != nil && !(prop?.childNodes.isEmpty ?? true))
            rig.animate(mood:.idle,still:true,style:0)
            precondition(rig.scene.rootNode.childNode(withName:"avatar.mood."+mood.rawValue,recursively:true)==nil)
        }
        rig.stop()
        var star=Persona();star.mode=6
        let starRig=AvatarRig(star,detail:.economy)
        precondition(starRig.eyes.count==2 && starRig.gazes.count==2)
        precondition(starRig.doll.childNode(withName:"star.body",recursively:true)?.geometry is SCNSphere)
        let band=starRig.doll.childNode(withName:"star.measuredSeam",recursively:true)!
        starRig.animate(mood:.speaking,still:false,style:0)
        starRig.updateAudioEnvelope(speech:nil,listening:1,mood:.speaking)
        precondition(abs(band.opacity-0.14)<0.001)
        starRig.updateAudioEnvelope(speech:1,listening:0,mood:.speaking)
        precondition(abs(band.opacity-1)<0.001)
        starRig.animate(mood:.listening,still:true,style:0)
        precondition(abs(band.opacity-0.14)<0.001)
        starRig.updateAudioEnvelope(speech:1,listening:nil,mood:.listening)
        precondition(abs(band.opacity-0.14)<0.001)
        starRig.stop()
        var human=Persona();human.mode=5
        let humanRig=AvatarRig(human)
        for pose in DotToolPose.allCases {
            rig.animate(mood:.tool,still:true,style:0,toolPose:pose)
            precondition(rig.scene.rootNode.childNode(withName:"avatar.tool."+pose.rawValue,recursively:true) != nil)
            rig.animate(mood:.idle,still:true,style:0)
            precondition(rig.scene.rootNode.childNode(withName:"avatar.tool."+pose.rawValue,recursively:true)==nil)
        }
        rig.animate(mood:.typing,still:true,style:0)
        let typingPitch=rig.motionRoot.eulerAngles.x
        rig.animate(mood:.completed,still:true,style:0)
        precondition(rig.motionRoot.eulerAngles.x<typingPitch)
        precondition(rig.scene.rootNode.childNode(withName:"avatar.completed",recursively:true) != nil)
        rig.animate(mood:.offline,still:true,style:0)
        precondition(rig.scene.rootNode.childNode(withName:"avatar.mood.offline",recursively:true) != nil)
        precondition(rig.scene.rootNode.childNode(withName:"avatar.completed",recursively:true)==nil)
        rig.stop()
        for name in ["human.head","human.mouth","human.arm.left","human.arm.right","human.leg.left","human.leg.right"] {
            precondition(humanRig.scene.rootNode.childNode(withName:name,recursively:true) != nil)
        }
        // Reduced motion keeps the real semantic pose without running actions.
        humanRig.animate(mood:.idle,still:true,style:0)
        let arm=humanRig.scene.rootNode.childNode(withName:"human.arm.right",recursively:true)
        let restingArm=arm?.eulerAngles.z ?? 0
        humanRig.animate(mood:.approval,still:true,style:0)
        precondition(abs((arm?.eulerAngles.z ?? 0)-restingArm)>0.5)
        precondition(arm?.action(forKey:"avatar.articulation")==nil)
        humanRig.animate(mood:.idle,still:true,style:0)
        precondition(abs((arm?.eulerAngles.z ?? 0)-restingArm)<0.001)
        // Interpolation starts from every displayed transform, not a neutral snap.
        let current=AvatarDisplayedPose(position:SCNVector3(0.2,0.3,0.4),rotation:SCNVector3(0.1,0.2,0.3),scale:SCNVector3(1.2,0.8,1.1))
        let first=current.interpolated(to:.neutral,fraction:0)
        let last=current.interpolated(to:.neutral,fraction:1)
        precondition(first.position.x==current.position.x && first.rotation.z==current.rotation.z && first.scale.y==current.scale.y)
        precondition(abs(last.position.x)<0.001 && abs(last.rotation.z)<0.001 && abs(last.scale.y-1)<0.001)
        humanRig.animate(mood:.speaking,still:true,style:0)
        let opening=humanRig.scene.rootNode.childNode(withName:"human.mouth",recursively:true)?.scale.y ?? 0
        humanRig.animate(mood:.idle,still:true,style:0)
        let closed=humanRig.scene.rootNode.childNode(withName:"human.mouth",recursively:true)?.scale.y ?? 0
        precondition(opening>closed && closed>0 && opening<0.1)
        humanRig.animate(mood:.listening,still:false,style:0)
        humanRig.updateAudioEnvelope(speech:nil,listening:0.8,mood:.listening)
        precondition(humanRig.scene.rootNode.childNode(withName:"human.mouth",recursively:true)?.action(forKey:"avatar.audioMouth")==nil)
        humanRig.animate(mood:.speaking,still:false,style:0)
        humanRig.updateAudioEnvelope(speech:0.5,listening:nil,mood:.speaking)
        precondition(humanRig.scene.rootNode.childNode(withName:"human.mouth",recursively:true)?.action(forKey:"avatar.audioMouth") != nil)
        precondition(humanRig.scene.rootNode.childNode(withName:"human.mouth",recursively:true)?.action(forKey:"avatar.speakingMouth")==nil)
        humanRig.stop()
    }
}
#endif
