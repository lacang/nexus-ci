#if os(iOS)
import SwiftUI
import SceneKit

struct Sculpture: UIViewRepresentable {
    let style: Persona
    let busy: Bool
    let still: Bool
    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 30
        return view
    }
    func updateUIView(_ view:SCNView,context: Context) {
        let p = style
        let key = [p.body,p.hue,p.eyes,p.glasses,p.ornament,p.metal,p.texture,busy ? 1:0,still ? 1:0].description
        guard view.scene?.rootNode.name != key else { return }
        let scene = SCNScene()
        let root = scene.rootNode
        root.name = key
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.usesOrthographicProjection = true
        camera.camera?.orthographicScale = 1.48
        camera.position = SCNVector3(0,0.16,6)
        root.addChildNode(camera)
        for (x,y,z,power) in [(-4,6,3,720),(5,3,2,260),(-1,2,-4,1100),(0,-4,2,95)] {
            let light = SCNNode()
            light.light = SCNLight()
            light.light?.type = .omni
            light.light?.intensity = CGFloat(power)
            light.position = SCNVector3(Float(x),Float(y),Float(z))
            root.addChildNode(light)
        }
        let fill = SCNNode()
        fill.light = SCNLight(); fill.light?.type = .ambient; fill.light?.intensity = 490
        root.addChildNode(fill)
        let doll = SCNNode()
        root.addChildNode(doll)
        let ink = UIColor(white:0.085,alpha:1)
        let color = UIColor(Persona.palette[p.hue])
        let metal = UIColor(Persona.palette[p.metal])
        @discardableResult func mesh(_ shape: SCNGeometry,_ tint:UIColor,_ x:Float,_ y:Float,_ z:Float,_ parent:SCNNode? = nil) -> SCNNode {
            let m = SCNMaterial()
            m.diffuse.contents = tint
            m.lightingModel = .blinn
            m.specular.contents = UIColor(white:tint == ink ? 0.12:0.52,alpha:1)
            m.shininess = 0.32
            shape.materials = [m]
            let n = SCNNode(geometry:shape)
            n.position = SCNVector3(x,y,z)
            (parent ?? doll).addChildNode(n)
            return n
        }
        func orb(_ size:CGFloat,_ tint:UIColor,_ x:Float,_ y:Float,_ z:Float,_ parent:SCNNode? = nil) -> SCNNode {
            mesh(SCNSphere(radius:size),tint,x,y,z,parent)
        }
        // Smooth closed surface with a scalloped equator and rounded poles.
        let surface = SCNSphere(radius:1)
        surface.segmentCount = still ? 72:160
        surface.firstMaterial?.isDoubleSided = true
        let body = mesh(surface,color,0,0,0)
        body.scale = SCNVector3(1,1,0.79)
        let lobes = [0,7,4,3,10,5][p.body]
        let depth = [0.0,0.072,0.14,0.135,0.06,0.17][p.body]
        surface.shaderModifiers = [.geometry:"""
        #pragma body
        float3 v = _geometry.position.xyz;
        float r = length(v.xy);
        if (r > 0.001) {
            float a = atan2(v.x,v.y);
            float k = \(Float(lobes));
            float d = \(Float(depth));
            float wave = k*a + 0.26*sin(3.0*a);
            float f = 1.0 + d*r*r*(cos(wave)-0.13*cos(2.0*wave));
            float2 u = v.xy/r;
            float2 t = float2(u.y,-u.x);
            _geometry.position.xy *= f;
            _geometry.normal = normalize(float3(u*r*f + t*d*r*r*r*(k+0.78*cos(3.0*a))*(sin(wave)-0.26*sin(2.0*wave)),v.z*(f+2.0*d*r*r*cos(k*a))*f));
        }
        """]
        surface.firstMaterial?.specular.contents = UIColor(white:0.23,alpha:1)
        surface.firstMaterial?.shininess = 0.16
        if p.texture != 0 {
            surface.firstMaterial?.specular.contents = UIColor(white:0.16,alpha:1)
            surface.firstMaterial?.shininess = 0.08
        }
        if p.texture == 2 {
            surface.firstMaterial?.shaderModifiers = [.surface:"""
            #pragma body
            float grain = fract(sin(dot(floor(_surface.diffuseTexcoord*550.0),float2(13.6,78.2)))*43758.54);
            _surface.diffuse.rgb *= 0.77+0.28*grain;
            """]
        }
        for side:Float in [-1,1] {
            let x = side*0.295
            let eye = SCNNode()
            doll.addChildNode(eye)
            eye.position = SCNVector3(x,0.01,0.772)
            let s:CGFloat = p.eyes == 1 ? 0.103:0.181
            orb(s,ink,0,0,0,eye).scale = SCNVector3(1,p.eyes == 2 ? 1:1.52,0.62)
            orb(s*0.32,.white,-Float(s)*0.23,Float(s)*0.46,Float(s)*0.6,eye)
            orb(s*0.12,.white,Float(s)*0.32,-Float(s)*0.27,Float(s)*0.63,eye)
            let blush = orb(0.105,UIColor(red:0.99,green:0.42,blue:0.56,alpha:1),side*0.55,-0.22,0.644)
            blush.scale = SCNVector3(1,0.48,0.2)
            blush.eulerAngles.y = side*0.52
            if p.eyes == 3 { orb(0.024,.white,0.05,-0.05,0.10,eye) }
            if !still {
                let blink = SCNAction.scaleYToSmall()
                eye.runAction(.repeatForever(.sequence([.wait(duration:3.2),blink])))
            }
            if p.glasses == 1 || (p.glasses == 2 && side == 1) {
                let rim = mesh(SCNTorus(ringRadius:0.243,pipeRadius:0.024),ink,x,0.01,0.922)
                rim.eulerAngles.x = .pi/2; rim.scale.z = 1.37
            }
            if p.glasses == 3 { orb(0.298,ink,x,0.04,0.92).scale = SCNVector3(1,0.78,0.24) }
            if p.ornament == 2 { orb(0.25,metal,side*1.0,0.05,0).scale = SCNVector3(0.6,1.36,1) }
        }
        if [1,3].contains(p.glasses) { mesh(SNCylinderShape(),ink,0,0.02,0.92).eulerAngles.z = .pi/2 }
        let hat = SCNNode()
        doll.addChildNode(hat)
        hat.position = SCNVector3(-0.105,0.89,0.12)
        hat.eulerAngles = SCNVector3(0.17,0,0.105)
        switch p.ornament {
        case 1:
            mesh(SCNCone(topRadius:0.435,bottomRadius:0.36,height:0.22),metal,0,0.07,0,hat)
            mesh(SCNTorus(ringRadius:0.378,pipeRadius:0.039),metal,0,0.025,0,hat)
            orb(0.063,.white,0,0.126,0.425,hat)
            for i in 0..<7 {
                let a = Float(i)*2*Float.pi/7
                let x = sin(a)*0.396, z = cos(a)*0.396
                mesh(SCNCone(topRadius:0.026,bottomRadius:0.191,height:0.278),metal,x,0.24,z,hat)
                orb(0.062,metal,x,0.395,z,hat)
            }
        case 2:
            mesh(SCNTorus(ringRadius:1.038,pipeRadius:0.058),metal,0,-0.85,-0.26,hat).eulerAngles.x = 1.14
        case 3,6:
            let path = UIBezierPath()
            for i in 0...80 {
                let a = CGFloat(i)*CGFloat.pi/40
                let r:CGFloat = i%16 == 0 ? 0.375:0.217
                let y:CGFloat = 13*cos(a)-5*cos(2*a)-2*cos(3*a)-cos(4*a)
                let heart = CGPoint(x:0.31*sin(a)*sin(a)*sin(a),y:0.018*y)
                let point = p.ornament == 3 ? CGPoint(x:r*sin(a),y:r*cos(a)) : heart
                if i == 0 { path.move(to:point) } else if p.ornament == 6 || i%8 == 0 { path.addLine(to:point) }
            }
            path.close()
            let badge = SCNShape(path:path,extrusionDepth:0.16)
            badge.chamferRadius = 0.047
            mesh(badge,metal,0,0.18,0.18,hat)
        case 4:
            mesh(SCNCylinder(radius:0.35,height:0.23),metal,0,0.08,0,hat)
            mesh(SCNBox(width:0.91,height:0.08,length:0.91,chamferRadius:0.03),metal,0,0.21,0,hat).eulerAngles.y = .pi/4
        case 5:
            for s:Float in [-1,1] {
                let leaf = orb(0.22,metal,s*0.145,0.2,0,hat)
                leaf.scale = SCNVector3(0.5,1.32,0.43); leaf.eulerAngles.z = -s*0.7
            }
        default: break
        }
        if !still {
            hat.runAction(.repeatForever(.sequence([.rotateBy(x:0,y:0,z:0.075,duration:1.25),.rotateBy(x:0,y:0,z:-0.075,duration:1.25)])))
            let cycle:Double = busy ? 0.62:1.55
            let move = SCNAction.moveBy(x:0,y:0.073,z:0,duration:cycle)
            let turn = SCNAction.rotateBy(x:0.075,y:busy ? 0.41:0.22,z:0.085,duration:cycle)
            doll.eulerAngles.y = busy ? -0.20:-0.11
            let bob = SCNAction.group([move,turn]); bob.timingMode = .easeInEaseOut
            doll.runAction(.repeatForever(.sequence([bob,bob.reversed()])))
        }
        view.scene = scene; view.pointOfView = camera; view.isPlaying = !still
    }
    private func SNCylinderShape() -> SCNCylinder { SCNCylinder(radius:0.024,height:0.12) }
}
private extension SCNAction {
    static func scaleYToSmall() -> SCNAction {
        customAction(duration:0.185) { node,t in node.scale.y = Float(max(0.06,abs(1-2*t/0.185))) }
    }
}
#endif
