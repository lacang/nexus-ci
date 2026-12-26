import SwiftUI

func activityLabel(_ value: String?) -> String {
    let stage = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if stage.isEmpty || stage.contains("连接") || ["thinking","starting","connecting","running"].contains(stage.lowercased()) { return "正在思考…" }
    return stage
}

struct NexusBackdrop: View {
    @AppStorage("accentIndex") var hue = 0
    @Environment(\.accessibilityReduceMotion) var reduced
    @State private var drift = false
    static let colors: [Color] = [.pink,.indigo,.blue,.teal,.orange,.purple,.primary]
    static func tint(_ i: Int) -> Color { colors.indices.contains(i) ? colors[i] : .pink }
    var body: some View {
        ZStack {
            Color.chatPaper
            RadialGradient(colors:[Self.tint(hue).opacity(0.115),.clear],center:drift ? .topTrailing : .topLeading,startRadius:0,endRadius:440)
            RadialGradient(colors:[Color.indigo.opacity(0.085),.clear],center:drift ? .bottomLeading : .bottomTrailing,startRadius:0,endRadius:360)
        }.ignoresSafeArea().allowsHitTesting(false)
        .onAppear { if !reduced { withAnimation(.easeInOut(duration:14).repeatForever(autoreverses:true)) { drift = true } } }
    }
}

struct Persona: Codable {
    var name = "Dot", body = 1, hue = 0, eyes = 0, glasses = 1, ornament = 1, metal = 2, texture = 0
    static let palette:[Color] = [
        Color(red:0.98,green:0.52,blue:0.69),Color(red:0.48,green:0.43,blue:0.93),
        Color(red:0.24,green:0.66,blue:0.93),Color(red:0.20,green:0.75,blue:0.67),
        Color(red:1,green:0.69,blue:0.25),Color(red:0.76,green:0.47,blue:0.94),
        Color(red:0.20,green:0.20,blue:0.27),Color(red:0.95,green:0.86,blue:0.77),
        Color(red:0.72,green:0.84,blue:0.40)]
    static func read(_ data: Data) -> Persona { (try? JSONDecoder().decode(Self.self, from:data)) ?? Self() }
}
private struct Petal: Shape {
    let variant:Int
    func path(in rect:CGRect) -> Path {
        var path = Path()
        for i in 0...180 {
            let t: Double = Double(i)*Double.pi/90
            let lobes = [0,7,4,3,10,5][variant]
            let r: Double = lobes == 0 ? 0.5 : 0.46 + 0.04*cos(Double(lobes)*(t+Double.pi/2.0))
            let dx: Double = r*cos(t)
            let dy: Double = r*sin(t)
            let p = CGPoint(x:rect.midX+rect.width*CGFloat(dx),y:rect.midY+rect.height*CGFloat(dy))
            if i == 0 { path.move(to:p) } else { path.addLine(to:p) }
        }
        path.closeSubpath()
        return path
    }
}
struct DotFace: View {
    @AppStorage("dot.face") private var stored = Data()
    @Environment(\.accessibilityReduceMotion) var reduced
    var active = false
    var preview: Persona? = nil
    var thumbnail = false
    @State private var bounce = false
    var body: some View {
        #if os(iOS)
        Sculpture(style:preview ?? Persona.read(stored),busy:active,still:reduced || thumbnail)
            .aspectRatio(1,contentMode:.fit).allowsHitTesting(false)
            .background(alignment:.bottom) { Ellipse().fill(.black.opacity(0.095)).frame(height:6).padding(.horizontal,16).blur(radius:6) }
        #else
        TimelineView(.animation(minimumInterval:1/24,paused:reduced)) { clock in
            let t = reduced ? 0 : clock.date.timeIntervalSinceReferenceDate
            portrait(preview ?? Persona.read(stored),t)
                .rotationEffect(.degrees(bounce ? 12 : sin(t*2)*(active ? 6 : 1.6)))
                .offset(y:CGFloat(sin(t*(active ? 4 : 2)) as Double) * (active ? 4 : 2))
        }.aspectRatio(1,contentMode:.fit)
        #endif
    }
    private func portrait(_ p:Persona,_ t:Double) -> some View {
        GeometryReader { geo in
            let size = min(geo.size.width,geo.size.height)
            let color = NexusBackdrop.tint(p.hue)
            let shape = Petal(variant:p.body)
            ZStack {
                Ellipse().fill(.black.opacity(0.11)).frame(width:size*0.46,height:size*0.085).blur(radius:size*0.035).offset(y:size*0.445)
                shape.fill(RadialGradient(colors:[color.opacity(0.58),color,color.mixShade],center:.init(x:0.28,y:0.22),startRadius:0,endRadius:size*0.66))
                    .overlay {
                        if p.texture == 0 {
                            Ellipse().fill(.white.opacity(0.52)).frame(width:size*0.22,height:size*0.085).blur(radius:size*0.03).rotationEffect(.degrees(-40)).offset(x:-size*0.19,y:-size*0.21)
                        } else if p.texture == 2 {
                            Canvas { ctx, area in
                                for n in 0..<700 {
                                    let pt = CGRect(x:Double(n*71%701)/701*area.width,y:Double(n*103%709)/709*area.height,width:1.8,height:1.8)
                                    ctx.fill(Path(ellipseIn:pt),with:.color(.white.opacity(0.28)))
                                }
                            }.clipShape(shape)
                        }
                    }.frame(width:size*0.78,height:size*0.78)
                HStack(spacing:size*0.052) {
                    ForEach(0..<2,id:\.self) { i in
                        ZStack {
                            Capsule().fill(.black.opacity(0.88)).frame(width:size*(p.eyes == 1 ? 0.055 : 0.11),height:size*[0.185,0.08,0.11,0.16][p.eyes])
                            if p.eyes != 1 {
                                Image(systemName:p.eyes == 3 ? "sparkle" : "circle.fill").font(.system(size:size*0.042)).foregroundStyle(.white).offset(x:size*0.009*CGFloat(sin(t) as Double),y:-size*0.026)
                            }
                        }.scaleEffect(x:1,y: !reduced && t.truncatingRemainder(dividingBy:4.1) < 0.13 ? 0.08 : 1)
                        .frame(width:size*0.155,height:size*0.23)
                        .overlay {
                            if p.glasses == 1 || (p.glasses == 2 && i == 1) { Capsule().stroke(.black,lineWidth:size*0.017) }
                            if p.glasses == 3 { RoundedRectangle(cornerRadius:size*0.03).fill(.black.opacity(0.92)).frame(height:size*0.13) }
                        }
                    }
                }
                if p.ornament > 0 {
                    Image(systemName:["","crown.fill","headphones","sparkles","graduationcap.fill","leaf.fill","heart.fill"][p.ornament])
                        .font(.system(size:size*0.24)).foregroundStyle(NexusBackdrop.tint(p.metal).gradient)
                        .shadow(radius:size*0.01).rotationEffect(.degrees(-9)).offset(y:-size*0.35)
                }
            }.frame(width:size,height:size)
        }
    }
}
private extension Color {
    var mixShade:Color { self.opacity(0.85) }
}
struct FaceStudio: View {
    @AppStorage("dot.face") var saved = Data()
    @State private var draft = Persona()
    @State private var part = 0
    @State private var play = false
    @Environment(\.dismiss) var dismiss
    let groups = ["身形","眼部","眼镜","角色配饰","纹理"]
    let keys: [WritableKeyPath<Persona,Int>] = [\.body,\.eyes,\.glasses,\.ornament,\.texture]
    let labels = [["圆球","花朵","四叶","三角","云朵","星形"],["水滴","豆豆","圆眼","星光"],["无","圆框","单片","墨镜"],["无","皇冠","耳机","星星","学士帽","嫩芽","心形"],["亮面","柔雾","颗粒"]]
    var body: some View {
        VStack {
            DotFace(active:play,preview:draft).frame(maxHeight:320).contentShape(Rectangle()).onTapGesture { play.toggle() }
            Button("恢复推荐搭配") { Haptics.tick(); let name = draft.name; draft = Persona(); draft.name = name }.font(.footnote)
            TextField("名称",text:$draft.name).font(.title2.bold()).multilineTextAlignment(.center)
            ScrollView(.horizontal,showsIndicators:false) {
                HStack { ForEach(groups.indices,id:\.self) { i in
                    Button(groups[i]) { Haptics.tick(); part = i }.foregroundStyle(part == i ? Color.primary : Color.secondary).padding(11).background(part == i ? Color.primary.opacity(0.07) : .clear,in:Capsule())
                } }
            }.nexusGlass()
            if part == 0 || part == 3 {
                HStack(spacing:2) { ForEach(Persona.palette.indices,id:\.self) { i in
                    Button { Haptics.tick(); if part == 0 { draft.hue = i } else { draft.metal = i } } label: {
                        Circle().fill(Persona.palette[i]).frame(maxWidth:32,maxHeight:32).aspectRatio(1,contentMode:.fit).padding(3).overlay(Circle().stroke(Persona.palette[i],lineWidth:(part == 0 ? draft.hue : draft.metal) == i ? 2 : 0))
                    }.accessibilityLabel("色彩 \(i+1)")
                } }
            }
            ScrollView {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:3)) {
                    ForEach(labels[part].indices,id:\.self) { i in
                        Button { Haptics.tick(); draft[keyPath:keys[part]] = i } label: {
                            VStack {
                                DotFace(preview:sample(i),thumbnail:true).frame(height:76)
                                Text(labels[part][i]).font(.caption)
                            }.frame(maxWidth:.infinity).padding(8).background(Color.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:22))
                            .overlay(RoundedRectangle(cornerRadius:22).stroke(Color.accentColor,lineWidth:draft[keyPath:keys[part]] == i ? 2 : 0))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(.horizontal).background(NexusBackdrop()).navigationTitle("形象")
        .onAppear { draft = Persona.read(saved) }
        .toolbar {
            Button { Haptics.tick(); for k in keys.indices { draft[keyPath:keys[k]] = Int.random(in:labels[k].indices) }; draft.hue = Int.random(in:0..<6) } label: { Image(systemName:"shuffle") }
            Button("保存") { Haptics.success(); saved = (try? JSONEncoder().encode(draft)) ?? saved; dismiss() }.disabled(draft.name.trimmingCharacters(in:.whitespaces).isEmpty)
        }
    }
    private func sample(_ index:Int) -> Persona { var p = draft; p[keyPath:keys[part]] = index; return p }
}
