import SwiftUI

/// Lightweight 2D swatches, not a second SceneKit scene for every grid cell.
struct NexusAvatarEyeSwatch:View {
    let index:Int,tint:Color,side:CGFloat
    var body:some View{
        let eye=NexusHumanEyeSpec.styles[max(0,min(index,NexusHumanEyeSpec.styles.count-1))]
        let w=side*CGFloat(eye.width/0.123),h=side*CGFloat(eye.height/0.146)
        ZStack {
            if eye.closed {
                Capsule().fill(tint).frame(width:w,height:max(1,side*0.11)).rotationEffect(.degrees(-5))
            }else{
                Capsule().fill(tint).frame(width:w,height:h)
                if eye.ring {
                    Circle().strokeBorder(.white.opacity(0.7),lineWidth:max(1,side*0.07)).frame(width:w*0.66,height:h*0.66)
                    Circle().fill(.black).frame(width:w*0.36,height:h*0.39)
                }
                if eye.star {
                    Image(systemName:"sparkle").resizable().scaledToFit().foregroundStyle(.white).frame(width:w*0.64,height:h*0.62)
                }else if eye.highlight {
                    Circle().fill(.white.opacity(0.94)).frame(width:w*0.30,height:w*0.30).offset(x:-w*0.18,y:-h*0.23)
                }
                if eye.lashes {
                    ForEach(0..<3,id:\.self){i in
                        Capsule().fill(tint).frame(width:max(1,side*0.08),height:side*0.34)
                            .rotationEffect(.degrees(-25+Double(i)*23))
                            .offset(x:w*0.31+CGFloat(i-1)*w*0.20,y:-h*0.42)
                    }
                }
            }
        }.frame(width:side,height:side)
    }
}
struct NexusAvatarOptionSwatch:View {
    let part:Int,index:Int,tint:Color
    var body:some View {
        ZStack {
            switch part {
            case 4,5,6:
                sampleSurface
            case 7:
                expression
            default:
                motion
            }
        }.accessibilityHidden(true)
    }
    private var sampleSurface:some View{
        let matte=part==4 && index==1 || part==5 && index==0
        let grain=part==4 && index==2
        let warm=part==6 && index==1,cold=part==6 && index==2
        let bright=warm ? Color.orange.opacity(0.70):(cold ? Color.cyan.opacity(0.77):Color.white.opacity(matte ? 0.20:0.92))
        return ZStack {
            Circle().fill(RadialGradient(colors:[bright,tint,tint.opacity(0.60),Color.black.opacity(0.40)],center:.topLeading,startRadius:0,endRadius:65))
            if grain {
                Canvas { ctx,size in
                    for j in 0..<13 {for i in 0..<13 {
                        let k=(i*73+j*137)%11
                        let r=CGRect(x:CGFloat(i)*size.width/13,y:CGFloat(j)*size.height/13,width:1.1,height:1.1)
                        ctx.fill(Path(ellipseIn:r),with:.color(k%2==0 ? Color.white.opacity(0.34):Color.black.opacity(0.22)))
                    }}
                }.clipShape(Circle())
            }
            if part==5 && index>0 {
                Ellipse().fill(.white.opacity(index==2 ? 0.88:0.55)).frame(width:18,height:index==2 ? 5:9).blur(radius:index==2 ? 0.4:2).rotationEffect(.degrees(-32)).offset(x:-10,y:-11)
                Circle().strokeBorder(.white.opacity(index==2 ? 0.5:0.2),lineWidth:index==2 ? 1.6:0.6)
            }
        }.frame(width:51,height:51)
    }
    private var expression:some View{
        ZStack {
            Circle().fill(tint.opacity(0.85)).frame(width:52,height:52)
            HStack(spacing:7){ForEach(0..<2,id:\.self){_ in
                NexusAvatarEyeSwatch(index:index==1 ? 3:(index==2 ? 7:0),tint:.black,side:14)
            }}.offset(y:-3)
            Path{p in p.move(to:CGPoint(x:20,y:38));p.addQuadCurve(to:CGPoint(x:32,y:38),control:CGPoint(x:26,y:index==2 ? 38:44))}
                .stroke(.black.opacity(0.8),style:StrokeStyle(lineWidth:1.8,lineCap:.round)).frame(width:52,height:52)
        }
    }
    private var motion:some View {
        let amplitudes:[CGFloat]=[6,3,13,0],a=amplitudes[max(0,min(3,index))]
        return ZStack{
            if a>0 {
                ForEach(0..<2,id:\.self){k in
                    Circle().strokeBorder(tint.opacity(k==0 ? 0.24:0.13),lineWidth:1.5).frame(width:32,height:32)
                        .offset(x:CGFloat(k==0 ? -1:1)*a,y:CGFloat(k==0 ? -1:1)*a*0.5)
                }
            }
            Circle().fill(tint.gradient).frame(width:32,height:32)
            if a==0 {Image(systemName:"pause").font(.caption.bold()).foregroundStyle(.white)}
        }.frame(width:65,height:65)
    }
}
