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
        for (x,y,z,power) in [(-4,6,3,530),(5,3,2,165),(-1,2,-4,870),(0,-4,2,55)] {
            let light = SCNNode()
            light.light = SCNLight()
            light.light?.type = .omni
            light.light?.intensity = CGFloat(power)
            light.position = SCNVector3(Float(x),Float(y),Float(z))
            root.addChildNode(light)
        }
        let fill = SCNNode()
        fill.light = SCNLight(); fill.light?.type = .ambient; fill.light?.intensity = 635
        root.addChildNode(fill)
        let doll = SCNNode()
        root.addChildNode(doll)
        let ink = UIColor(red:0.10,green:0.082,blue:0.155,alpha:1)
        let color = UIColor(Persona.palette[p.hue])
        let metal = UIColor(Persona.palette[p.metal])
        @discardableResult func mesh(_ shape: SCNGeometry,_ tint:UIColor,_ x:Float,_ y:Float,_ z:Float,_ parent:SCNNode? = nil) -> SCNNode {
            let m = SCNMaterial()
            m.diffuse.contents = tint
            m.lightingModel = .blinn
            m.specular.contents = UIColor(white:tint == ink ? 0.12:0.52,alpha:1)
            m.shininess = 0.32
            if tint == metal {
                m.specular.contents = UIColor(white:0.85,alpha:1)
                m.shininess = 0.48
                m.fresnelExponent = 1.4
            }
            shape.materials = [m]
            let n = SCNNode(geometry:shape)
            n.position = SCNVector3(x,y,z)
            (parent ?? doll).addChildNode(n)
            return n
        }
        func orb(_ size:CGFloat,_ tint:UIColor,_ x:Float,_ y:Float,_ z:Float,_ parent:SCNNode? = nil) -> SCNNode {
            mesh(SCNSphere(radius:size),tint,x,y,z,parent)
        }
        let surface = CloudHull.build(p.body, detail:still ? 48:100)
        let body = mesh(surface,color,0,0,0)
        let skin = surface.firstMaterial!
        skin.lightingModel = .blinn
        skin.ambient.contents = color
        skin.specular.contents = UIColor(white:p.texture == 0 ? 0.40:0.09,alpha:1)
        skin.shininess = p.texture == 0 ? 0.27:0.065
        skin.emission.contents = UIColor(white:0.025,alpha:1)
        if !still {
            let inhale = SCNAction.customAction(duration:3.8) { node,t in
                let v = Float(sin(t * 2 * .pi / 3.8))
                node.scale = SCNVector3(1-0.009*v,1+0.016*v,1)
            }
            body.runAction(.repeatForever(inhale))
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
            eye.position = SCNVector3(x,0.015,0.763)
            let s:CGFloat = p.eyes == 1 ? 0.103:0.181
            orb(s,ink,0,0,0,eye).scale = SCNVector3(1,p.eyes == 2 ? 1:1.52,0.62)
            orb(s*0.32,.white,-Float(s)*0.23,Float(s)*0.46,Float(s)*0.6,eye)
            orb(s*0.12,.white,Float(s)*0.32,-Float(s)*0.27,Float(s)*0.63,eye)
            let blush = orb(0.112,UIColor(red:0.99,green:0.42,blue:0.56,alpha:1),side*0.53,-0.218,0.645)
            blush.scale = SCNVector3(1,0.43,0.28)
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
            if p.ornament == 2 {
                orb(0.21,ink,side*0.91,0.05,0).scale = SCNVector3(0.7,1.64,1.16)
                orb(0.25,metal,side*1.0,0.05,0).scale = SCNVector3(0.6,1.36,1) }
        }
        if [1,3].contains(p.glasses) { mesh(SNCylinderShape(),ink,0,0.02,0.92).eulerAngles.z = .pi/2 }
        let hat = SCNNode()
        doll.addChildNode(hat)
        hat.position = SCNVector3(-0.105,0.89,0.12)
        hat.eulerAngles = SCNVector3(0.17,0,0.105)
        switch p.ornament {
        case 1:
            let crown = CloudHull.crown()
            mesh(crown,metal,0,0,0,hat)
            mesh(SCNTorus(ringRadius:0.39,pipeRadius:0.033),metal,0,0.035,0,hat)
            for i in 0..<5 {
                let a = Float(i)*2*Float.pi/5
                orb(0.05,metal,sin(a)*0.472,0.418,cos(a)*0.472,hat)
            }
            orb(0.057,UIColor(red:0.90,green:0.99,blue:1,alpha:1),0,0.122,0.414,hat).scale = SCNVector3(0.78,1,0.52)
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
            mesh(SCNCylinder(radius:0.014,height:0.31),metal,0.59,0.05,0,hat)
            orb(0.045,metal,0.59,-0.115,0,hat)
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
