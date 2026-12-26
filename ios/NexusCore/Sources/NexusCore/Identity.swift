import SwiftUI

func activityLabel(_ value: String?) -> String {
    let stage = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if stage.isEmpty || stage.contains("连接") || ["thinking","starting","connecting","running"].contains(stage.lowercased()) { return "正在思考…" }
    return stage
}

struct NexusBackdrop: View {
    @AppStorage("accentIndex") var hue = 0
    @AppStorage("dot.face") private var profile = Data()
    var followPersona = false
    @Environment(\.accessibilityReduceMotion) var reduced
    @State private var drift = false
    init(followPersona:Bool=false) { self.followPersona=followPersona }
    static let colors: [Color] = [.pink,.indigo,.blue,.teal,.orange,.purple,.primary]
    static func tint(_ i: Int) -> Color { colors.indices.contains(i) ? colors[i] : .pink }
    var body: some View {
        ZStack {
            Color.chatPaper
            RadialGradient(colors:[(followPersona ? Persona.palette[Persona.read(profile).hue] : Self.tint(hue)).opacity(0.065),.clear],center:drift ? .topTrailing : .topLeading,startRadius:0,endRadius:440)
            RadialGradient(colors:[Color.indigo.opacity(0.045),.clear],center:drift ? .bottomLeading : .bottomTrailing,startRadius:0,endRadius:360)
        }.ignoresSafeArea().allowsHitTesting(false)
        .onAppear { if !reduced { withAnimation(.easeInOut(duration:14).repeatForever(autoreverses:true)) { drift = true } } }
    }
}

// The stored appearance is a local visual profile, independent of the agent's
// account, conversation history and identity. Older profiles keep their indices.
struct Persona: Codable, Equatable {
    var name="Dot", body=1, hue=0, eyes=0, glasses=1, ornament=1, metal=2, texture=0
    var eyeHue = -1
    var material=0, light=0, expression=0, motion=0
    var temperament="", address="", speechStyle=""
    static let palette:[Color] = [
        Color(red:0.91,green:0.24,blue:0.49),Color(red:0.48,green:0.43,blue:0.93),
        Color(red:0.10,green:0.46,blue:0.74),Color(red:0.20,green:0.70,blue:0.62),
        Color(red:1,green:0.73,blue:0.24),Color(red:0.76,green:0.47,blue:0.94),
        Color(red:0.20,green:0.20,blue:0.27),Color(red:0.95,green:0.86,blue:0.77),
        Color(red:0.71,green:0.83,blue:0.25),Color.white,Color(red:0.38,green:0.29,blue:0.86)
    ]
    static let paletteNames=["柔粉","雾紫","天空蓝","薄荷绿","明黄","兰紫","墨黑","暖白","青柠","雪白","深紫"]
    enum CodingKeys: String, CodingKey {
        case name,body,hue,eyes,glasses,ornament,metal,texture,eyeHue,material,light,expression,motion,temperament,address,speechStyle
    }
    init() {}
    init(from decoder: Decoder) throws {
        self.init()
        let c=try decoder.container(keyedBy:CodingKeys.self)
        func int(_ key:CodingKeys,_ fallback:Int) -> Int { (try? c.decode(Int.self,forKey:key)) ?? fallback }
        func str(_ key:CodingKeys,_ fallback:String) -> String { (try? c.decode(String.self,forKey:key)) ?? fallback }
        name=str(.name,name); body=int(.body,body); hue=int(.hue,hue); eyes=int(.eyes,eyes)
        glasses=int(.glasses,glasses); ornament=int(.ornament,ornament); metal=int(.metal,metal); texture=int(.texture,texture)
        eyeHue=int(.eyeHue,eyeHue); material=int(.material,material); light=int(.light,light); expression=int(.expression,expression); motion=int(.motion,motion)
        temperament=str(.temperament,temperament); address=str(.address,address); speechStyle=str(.speechStyle,speechStyle)
        self=normalized
    }
    var normalized: Persona {
        var p=self
        p.body=AvatarGeometry.index(body,AvatarGeometry.bodyCount,fallback:1)
        p.hue=AvatarGeometry.index(hue,Self.palette.count)
        p.eyes=AvatarGeometry.index(eyes,AvatarGeometry.eyeCount)
        p.glasses=AvatarGeometry.index(glasses,AvatarGeometry.glassesCount,fallback:1)
        p.ornament=AvatarGeometry.index(ornament,AvatarGeometry.ornamentCount,fallback:1)
        p.metal=AvatarGeometry.index(metal,Self.palette.count,fallback:2)
        p.texture=AvatarGeometry.index(texture,3)
        p.eyeHue=(-1..<Self.palette.count).contains(eyeHue) ? eyeHue : -1
        p.material=AvatarGeometry.index(material,3); p.light=AvatarGeometry.index(light,3)
        p.expression=AvatarGeometry.index(expression,3); p.motion=AvatarGeometry.index(motion,4)
        p.name=String(name.trimmingCharacters(in:.whitespacesAndNewlines).prefix(40))
        if p.name.isEmpty { p.name="Dot" }
        p.temperament=String(temperament.prefix(160))
        p.address=String(address.prefix(40))
        p.speechStyle=String(speechStyle.prefix(160))
        return p
    }
    var renderKey: String {
        [body,hue,eyes,glasses,ornament,metal,texture,eyeHue,material,light,expression,motion].map(String.init).joined(separator:":")
    }
    static func read(_ data:Data) -> Persona { ((try? JSONDecoder().decode(Self.self,from:data)) ?? Self()).normalized }
}

enum DotMood: String, CaseIterable, Hashable {
    case idle, typing, thinking, reading, searching, coding, tool, dispatching, listening, speaking, completed, approval, error, sleeping, offline
    static func resolve(active: Bool,status: String?,error: String? = nil,online: Bool? = nil) -> Self {
        if online == false { return .offline }
        if !active, let error, !error.isEmpty { return .error }
        guard active else { return .idle }
        let s=status?.lowercased() ?? ""
        if s.contains("审批") || s.contains("approval") { return .approval }
        if s.contains("派发") || s.contains("delegate") { return .dispatching }
        if s.contains("搜索") || s.contains("search") || s.contains("联网") { return .searching }
        if s.contains("阅读") || s.contains("读文件") || s.contains("read_file") { return .reading }
        if s.contains("编程") || s.contains("代码") || s.contains("编译") || s.contains("code") { return .coding }
        if s.contains("工具") || s.contains("tool") { return .tool }
        return .thinking
    }
    var gaze: (Float,Float) {
        switch self {
        case .typing,.reading: return (0,-0.029)
        case .thinking: return (-0.016,0.024)
        case .coding: return (0.016,-0.018)
        case .searching,.dispatching: return (0.016,0.009)
        case .approval: return (0,0.018)
        case .listening: return (0,0.012)
        default:return (0,0)
        }
    }
}

/// Small, intentionally flat editor thumbnails / non-iOS fallback. The hero
/// character on iPhone is the actual SceneKit body, not this thumbnail.
private struct Petal: Shape {
    let variant:Int
    func path(in rect:CGRect) -> Path {
        var path=Path()
        for i in 0...180 {
            let a=Double(i)*2*Double.pi/180
            let r=AvatarGeometry.contour(variant,a)*0.445
            let p=CGPoint(x:rect.midX+rect.width*CGFloat(r*sin(a)),y:rect.midY-rect.height*CGFloat(r*cos(a)))
            if i == 0 { path.move(to:p) } else { path.addLine(to:p) }
        }
        path.closeSubpath(); return path
    }
}

struct DotFace: View {
    @AppStorage("dot.face") private var stored=Data()
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @State private var lowPower=ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var rested=false
    var active=false
    var preview:Persona?=nil
    var mood:DotMood?=nil
    var thumbnail=false
    var tapToken=0
    init(active: Bool=false, preview: Persona?=nil, mood: DotMood?=nil, thumbnail: Bool=false, tapToken: Int=0) {
        self.active=active; self.preview=preview; self.mood=mood; self.thumbnail=thumbnail; self.tapToken=tapToken
    }
    private var appearance: Persona { (preview ?? Persona.read(stored)).normalized }
    private var state: DotMood { mood ?? (active ? .thinking : .idle) }
    private var visibleState: DotMood { state == .idle && rested ? .sleeping:state }
    private var still: Bool { reduced || lowPower || phase != .active || appearance.motion == 3 || thumbnail }
    var body: some View {
        ZStack(alignment:.bottom) {
            if !thumbnail {
                Ellipse().fill(Color.black.opacity(0.12))
                    .frame(height:8).padding(.horizontal,24).blur(radius:5)
                    .padding(.bottom,3)
            }
            #if os(iOS)
            if thumbnail { portrait(appearance,0) }
            else { Sculpture(style:appearance,mood:visibleState,still:still,feedback:tapToken) }
            #else
            TimelineView(.animation(minimumInterval:1/24,paused:still)) { context in
                let t=still ? 0:context.date.timeIntervalSinceReferenceDate
                portrait(appearance,t)
                    .rotationEffect(.degrees(still ? 0:sin(t*1.5)*(active ? 4:1.5)))
                    .offset(y:still ? 0:CGFloat(sin(t*2))*2)
            }
            #endif
        }.aspectRatio(1,contentMode:.fit)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id:state) {
            rested=false
            if state == .idle && !thumbnail {
                try? await Task.sleep(nanoseconds:45_000_000_000)
                if !Task.isCancelled { rested=true }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:.NSProcessInfoPowerStateDidChange)) { _ in
            lowPower=ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }
    private func portrait(_ p:Persona,_ t:Double) -> some View {
        GeometryReader { geo in
            let size=min(geo.size.width,geo.size.height), color=Persona.palette[p.hue]
            let shape=Petal(variant:p.body)
            ZStack {
                shape.fill(RadialGradient(colors:[color.opacity(0.63),color,color.opacity(0.90)],center:.init(x:0.24,y:0.17),startRadius:0,endRadius:size*0.68))
                    .frame(width:size*0.79,height:size*0.79)
                HStack(spacing:size*0.05) {
                    ForEach(0..<2,id:\.self) { i in
                        ZStack {
                            Capsule().fill(p.eyeHue < 0 ? Color.black.opacity(0.93):Persona.palette[p.eyeHue])
                                .frame(width:size*(p.eyes == 1 ? 0.054:0.126),height:size*(p.eyes == 7 ? 0.032:p.eyes == 1 ? 0.065:p.eyes == 2 ? 0.13:0.189))
                            if p.eyes != 1 && p.eyes != 7 {
                                Image(systemName:p.eyes == 3 ? "sparkle":"circle.fill")
                                    .font(.system(size:size*0.037)).foregroundStyle(.white).offset(y:-size*0.046)
                            }
                        }.scaleEffect(x:1,y:!still && t.truncatingRemainder(dividingBy:4.1)<0.13 ? 0.08:1)
                        .frame(width:size*0.17,height:size*0.23)
                        .overlay {
                            if p.glasses == 1 || (p.glasses == 2 && i == 1) { Capsule().stroke(.black,lineWidth:size*0.020) }
                            else if p.glasses >= 3 { RoundedRectangle(cornerRadius:size*(p.glasses == 3 ? 0.08:0.025)).fill(.black.opacity(0.94)).frame(height:size*0.14) }
                        }
                    }
                }
                if p.ornament > 0 {
                    Image(systemName:["","crown.fill","headphones","star.fill","graduationcap.fill","leaf.fill","heart.fill","gift.fill","sun.horizon.fill","tophat.fill","baseball.cap.fill","antenna.radiowaves.left.and.right"][p.ornament])
                        .font(.system(size:size*0.23)).foregroundStyle(Persona.palette[p.metal].gradient)
                        .rotationEffect(.degrees(-8)).offset(x:-size*0.035,y:-size*0.34)
                }
            }.frame(width:size,height:size)
        }
    }
}

// Editor: selected local appearance, twelve named saved outfits, undo,
// explicit save/cancel, live hero preview, lightweight option silhouettes.
struct FaceStudio: View {
    @AppStorage("dot.face") private var saved=Data()
    @AppStorage("dot.presets.v1") private var storedPresets=Data()
    @State private var draft=Persona()
    @State private var initial=Persona()
    @State private var undoStack=[Persona]()
    @State private var part=0
    @State private var play=false
    @State private var previewMood=DotMood.idle
    @State private var taps=0
    @State private var showOutfits=false
    @State private var confirmExit=false
    @GestureState private var drag=CGSize.zero
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    private let groups=["身形","眼部","眼镜","角色配饰","纹理","材质","灯光","表情","动作"]
    private let keys:[WritableKeyPath<Persona,Int>]=[\.body,\.eyes,\.glasses,\.ornament,\.texture,\.material,\.light,\.expression,\.motion]
    private let labels=[
        ["圆球","花朵","四叶","三角","云朵","星形","软糖","菱形"],
        ["水滴","豆豆","圆眼","星光","睫毛","竖眼","虹膜","困倦"],
        ["无","圆框","单片链","圆片墨镜","方框墨镜","猫眼墨镜"],
        ["无","皇冠","耳机","星星","学士帽","嫩芽","心形","蝴蝶结","圆边帽","礼帽","贝雷帽","头顶圆点"],
        ["光泽","柔雾","绒感"],
        ["软胶","陶瓷","珐琅"],
        ["自然","暖光","冷光"],
        ["自然","灵动","沉静"],
        ["标准","舒缓","活泼","关闭动画"]
    ]
    private var tint: Color { Persona.palette[draft.normalized.hue] }
    private var presets:[Persona] { (try? JSONDecoder().decode([Persona].self,from:storedPresets)) ?? [] }
    private var dirty:Bool { draft != initial }
    var body: some View {
        VStack(spacing:12) {
            preview
            TextField("名称",text:Binding(get:{draft.name},set:{value in update { $0.name=String(value.prefix(40)) }}))
                .font(.title2.weight(.semibold)).multilineTextAlignment(.center).textFieldStyle(.plain)
                .accessibilityIdentifier("avatar.name")
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:9) {
                    ForEach(groups.indices,id:\.self) { i in
                        Button { Haptics.tick(); part=i } label: {
                            Text(groups[i]).font(.subheadline.weight(part == i ? .semibold:.regular))
                                .foregroundStyle(part == i ? Color.primary:.secondary).padding(.horizontal,15).padding(.vertical,11)
                                .background { if part == i { Capsule().fill(.regularMaterial).overlay(Capsule().strokeBorder(Color.primary.opacity(0.13),lineWidth:0.7)) } }
                        }.buttonStyle(.plain).accessibilityAddTraits(part == i ? [.isSelected]:[])
                    }
                }.padding(.horizontal,2)
            }.padding(.horizontal,4)
            if [0,1,3].contains(part) { colorStrip }
            Divider().opacity(0.48)
            ScrollView {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:12),count:3),spacing:12) {
                    ForEach(labels[part].indices,id:\.self) { i in
                        let selected=draft[keyPath:keys[part]] == i
                        Button {
                            Haptics.tick(); update { $0[keyPath:keys[part]]=i }
                        } label: {
                            VStack(spacing:8) {
                                DotFace(preview:sample(i),thumbnail:true).frame(height:69)
                                Text(labels[part][i]).font(.caption.weight(selected ? .semibold:.regular)).foregroundStyle(Color.primary)
                            }
                            .frame(maxWidth:.infinity).padding(.vertical,12)
                            .background(Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:22))
                            .overlay(RoundedRectangle(cornerRadius:22).strokeBorder(selected ? tint:.clear,lineWidth:2))
                        }.buttonStyle(.plain).accessibilityAddTraits(selected ? [.isSelected]:[])
                        .accessibilityIdentifier("avatar.option.\(part).\(i)")
                    }
                }.padding(3)
            }
            HStack(spacing:18) {
                Button { if let old=undoStack.popLast() { draft=old; Haptics.tick() } } label: { Label("撤销",systemImage:"arrow.uturn.backward") }.disabled(undoStack.isEmpty)
                Spacer()
                Button { update { $0=Persona() } } label: { Label("默认",systemImage:"arrow.counterclockwise") }
                Button { showOutfits=true } label: { Label("形象库",systemImage:"square.grid.2x2") }
            }.font(.footnote).buttonStyle(.plain).padding(.horizontal,5).padding(.vertical,4)
        }
        .padding(.horizontal,16).padding(.bottom,8)
        .background(NexusBackdrop(followPersona:true))
        .navigationTitle("形象")
        #if os(iOS)
        .navigationBarBackButtonHidden(true)
        #endif
        .onAppear { draft=Persona.read(saved); initial=draft; undoStack=[] }
        .toolbar {
            ToolbarItem(placement:.cancellationAction) {
                Button { if dirty { confirmExit=true } else { dismiss() } } label: { Image(systemName:"chevron.left").font(.body.weight(.semibold)) }
                    .accessibilityLabel("取消")
            }
            ToolbarItemGroup(placement:.primaryAction) {
                Button { randomize(); Haptics.tick() } label: { Image(systemName:"shuffle") }.accessibilityLabel("随机搭配")
                Button { save() } label: {
                    Image(systemName:"checkmark").font(.body.weight(.semibold)).foregroundStyle(.white)
                        .padding(9).background(tint,in:Circle())
                }.accessibilityLabel("保存").accessibilityIdentifier("avatar.save")
                    .disabled(draft.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.confirmationDialog("放弃本次形象更改？",isPresented:$confirmExit,titleVisibility:.visible) {
            Button("放弃",role:.destructive) { dismiss() }
            Button("继续编辑",role:.cancel) {}
        }.sheet(isPresented:$showOutfits) { outfitSheet }
    }
    private var preview: some View {
        VStack(spacing:3) {
            DotFace(active:play,preview:draft,mood:previewMood,tapToken:taps)
                .frame(maxWidth:240,maxHeight:240)
                .frame(height:240)
                .scaleEffect(x:reduced ? 1:1+min(abs(drag.width),60)/900,y:reduced ? 1:1-min(abs(drag.width),60)/1200)
                .rotationEffect(.degrees(reduced ? 0:Double(drag.width/14)))
                .offset(x:reduced ? 0:drag.width/3,y:reduced ? 0:drag.height/3)
                .frame(maxWidth:.infinity).contentShape(Rectangle())
                .onTapGesture {
                    Haptics.tick(); taps+=1
                    previewMood=taps%3 == 1 ? .completed:(taps%3 == 2 ? .thinking:.idle)
                    play=previewMood != .idle
                }
                .simultaneousGesture(DragGesture(minimumDistance:10).updating($drag) { value,state,_ in state=value.translation })
                .animation(reduced ? nil:.spring(response:0.32,dampingFraction:0.48),value:drag)
                .accessibilityLabel("实时三维形象预览，点击切换动作")
            Text("轻点互动 · 拖动回弹").font(.caption2).foregroundStyle(.secondary)
        }
    }
    private var colorStrip: some View {
        let selection=part == 0 ? draft.hue:(part == 3 ? draft.metal:draft.eyeHue)
        let indices=part == 1 ? [-1]+Array(Persona.palette.indices):Array(Persona.palette.indices)
        return ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:10) {
                ForEach(indices,id:\.self) { i in
                    let color=i == -1 ? Color.black:Persona.palette[i]
                    Button {
                        Haptics.tick()
                        update { if part == 0 { $0.hue=i } else if part == 3 { $0.metal=i } else { $0.eyeHue=i } }
                    } label: {
                        Circle().fill(color).frame(width:31,height:31)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.10),lineWidth:0.5))
                            .padding(4).overlay(Circle().strokeBorder(selection == i ? color:.clear,lineWidth:2))
                    }.buttonStyle(.plain).accessibilityLabel(i == -1 ? "默认墨黑":Persona.paletteNames[i])
                    .accessibilityAddTraits(selection == i ? [.isSelected]:[])
                }
            }.padding(.horizontal,2)
        }.padding(.vertical,2)
    }
    private var outfitSheet: some View {
        NavigationStack {
            List {
                Section {
                    Button("保存当前搭配到形象库") {
                        var list=presets
                        let current=draft.normalized
                        if !list.contains(current) { list.insert(current,at:0) }
                        storedPresets=(try? JSONEncoder().encode(Array(list.prefix(12)))) ?? storedPresets
                        Haptics.success()
                    }
                    ForEach(Array(presets.enumerated()),id:\.offset) { index,preset in
                        HStack {
                            Button {
                                update { $0=preset }; showOutfits=false; Haptics.tick()
                            } label: {
                                HStack { DotFace(preview:preset,thumbnail:true).frame(width:48,height:48); Text(preset.name); Spacer() }
                            }.buttonStyle(.borderless)
                            Button(role:.destructive) {
                                var list=presets
                                guard let current=list.firstIndex(of:preset) else { return }
                                list.remove(at:current); storedPresets=(try? JSONEncoder().encode(list)) ?? storedPresets
                            } label:{Image(systemName:"trash")}.buttonStyle(.borderless).accessibilityLabel("移除搭配")
                        }
                    }
                } footer: { Text("最多保留 12 套本机搭配；切换形象不会修改账号、会话或记忆。") }
            }.navigationTitle("形象库").toolbar { ToolbarItem(placement:.cancellationAction) { Button("关闭") { showOutfits=false } } }
        }
    }
    private func sample(_ index:Int) -> Persona { var p=draft; p[keyPath:keys[part]]=index; return p.normalized }
    private func update(_ change:(inout Persona)->Void) {
        var p=draft
        change(&p)
        guard p != draft else { return }
        undoStack.append(draft); if undoStack.count > 30 { undoStack.removeFirst() }
        draft=p
    }
    private func randomize() {
        update { p in
            for k in keys.indices { p[keyPath:keys[k]]=Int.random(in:labels[k].indices) }
            p.hue=Int.random(in:0..<Persona.palette.count); p.metal=Int.random(in:0..<Persona.palette.count)
            p.eyeHue = -1; if p.motion == 3 { p.motion=0 }
        }
    }
    private func save() {
        if let data=try? JSONEncoder().encode(draft.normalized) { saved=data; Haptics.success(); dismiss() }
    }
}
