import SwiftUI
import UniformTypeIdentifiers
import CryptoKit

func activityLabel(_ value: String?) -> String {
    let stage = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if stage.isEmpty || stage.contains("连接") || ["thinking","starting","connecting","running"].contains(stage.lowercased()) { return "正在思考…" }
    return stage
}

struct NexusBackdrop: View {
    @AppStorage("accentIndex") var hue = 0
    @AppStorage("nexus.customAccentHex") private var customAccent = ""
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
            RadialGradient(colors:[(followPersona ? Persona.palette[Persona.read(profile).hue] : NexusAppearanceValues.tint(hue, hex:customAccent)).opacity(0.065),.clear],center:drift ? .topTrailing : .topLeading,startRadius:0,endRadius:440)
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
    // 0 sculptural sprite, 1 minimal, 2 animal, 3 robot, 4 local OBJ, 5 original stylized human.
    var mode=0, customAssetID=""
    var temperament="", address="", speechStyle=""
    // Optional, per-outfit, local synthesis only. Old profiles follow the
    // global voice settings; these preferences never leave via profile sharing.
    var localVoiceID: String?
    var localRate: Double?
    var localPitch: Double?
    var hasLocalSpeechProfile: Bool { localVoiceID != nil || localRate != nil || localPitch != nil }
    static let palette:[Color] = [
        Color(red:0.91,green:0.24,blue:0.49),Color(red:0.48,green:0.43,blue:0.93),
        Color(red:0.10,green:0.46,blue:0.74),Color(red:0.20,green:0.70,blue:0.62),
        Color(red:1,green:0.73,blue:0.24),Color(red:0.76,green:0.47,blue:0.94),
        Color(red:0.20,green:0.20,blue:0.27),Color(red:0.95,green:0.86,blue:0.77),
        Color(red:0.71,green:0.83,blue:0.25),Color.white,Color(red:0.38,green:0.29,blue:0.86)
    ]
    static let paletteNames=["柔粉","雾紫","天空蓝","薄荷绿","明黄","兰紫","墨黑","暖白","青柠","雪白","深紫"]
    enum CodingKeys: String, CodingKey {
        case name,body,hue,eyes,glasses,ornament,metal,texture,eyeHue,material,light,expression,motion,mode,customAssetID,temperament,address,speechStyle
        case localVoiceID,localRate,localPitch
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
        mode=int(.mode,mode); customAssetID=str(.customAssetID,customAssetID)
        temperament=str(.temperament,temperament); address=str(.address,address); speechStyle=str(.speechStyle,speechStyle)
        localVoiceID=try? c.decode(String.self,forKey:.localVoiceID)
        localRate=try? c.decode(Double.self,forKey:.localRate)
        localPitch=try? c.decode(Double.self,forKey:.localPitch)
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
        p.mode=AvatarGeometry.index(mode,7); p.customAssetID=UUID(uuidString:customAssetID)?.uuidString ?? ""
        p.name=String(name.trimmingCharacters(in:.whitespacesAndNewlines).prefix(40))
        if p.name.isEmpty { p.name="Dot" }
        p.temperament=String(temperament.prefix(160))
        p.address=String(address.prefix(40))
        p.speechStyle=String(speechStyle.prefix(160))
        if let value=localVoiceID?.trimmingCharacters(in:.whitespacesAndNewlines), !value.isEmpty,
           value.utf8.count <= 256, value.rangeOfCharacter(from:.controlCharacters) == nil { p.localVoiceID=value }
        else { p.localVoiceID=nil }
        p.localRate=localRate.flatMap { $0.isFinite ? min(1,max(0,$0)) : nil }
        p.localPitch=localPitch.flatMap { $0.isFinite ? min(2,max(0.5,$0)) : nil }
        return p
    }
    // Cadence is a playback setting, not a geometry change.
    var renderKey: String {
        [body,hue,eyes,glasses,ornament,metal,texture,eyeHue,material,light,expression,mode].map(String.init).joined(separator:":")+":"+customAssetID
    }
    static func read(_ data:Data) -> Persona { ((try? JSONDecoder().decode(Self.self,from:data)) ?? Self()).normalized }
}

/// Versioned local profile transfer DTO. A future authorized server sync can
/// use revision/asset descriptor matching; never send device-local paths or
/// silently push an imported model to a third party.
struct AvatarProfileEnvelope: Codable, Equatable {
    let schemaVersion:Int
    let revision:String?
    let profile:Persona
    let asset:AvatarAssetDescriptor?
    init(profile:Persona,revision:String?=nil){
        let normalized=profile.normalized
        var portable=normalized
        portable.customAssetID="" // UUID is only meaningful on this device
        portable.localVoiceID=nil; portable.localRate=nil; portable.localPitch=nil
        self.schemaVersion=normalized.mode==6 ? 3:(normalized.mode==5 ? 2:1);self.revision=revision;self.profile=portable
        self.asset=normalized.mode==4 ? AvatarAssetStore.descriptor(normalized.customAssetID):nil
    }
}


enum AvatarTransferError:LocalizedError {
    case invalid, version, asset
    var errorDescription:String? {
        switch self {
        case .invalid:return "形象配置文件无效或大小超限。"
        case .version:return "不支持此形象配置版本。"
        case .asset:return "OBJ 几何资产缺失、格式不支持或摘要不一致。"
        }
    }
}

/// Explicit, bounded user-selected JSON transfer. Local UUIDs, credentials,
/// conversations and memories are not exported. Optional geometry travels
/// together with its SHA256, and is parsed again before any local write.
struct AvatarProfileArchive:Codable,Equatable {
    let schemaVersion:Int
    let envelope:AvatarProfileEnvelope
    let obj:Data?
    static let maxBytes=768*1024
    init(profile:Persona) throws {
        let portable=AvatarProfileEnvelope(profile:profile);envelope=portable;schemaVersion=portable.schemaVersion
        if profile.normalized.mode==4 {
            obj=try AvatarAssetStore.exportData(profile.customAssetID)
            guard envelope.asset?.sha256 != nil else {throw AvatarTransferError.asset}
        } else {obj=nil}
    }
    var supportsCurrentApp:Bool { schemaVersion==envelope.schemaVersion && ((schemaVersion==1 && envelope.profile.mode<5) || (schemaVersion==2 && envelope.profile.mode==5) || (schemaVersion==3 && envelope.profile.mode==6)) }
    func validatedProfile() throws -> (Persona,String?) {
        guard supportsCurrentApp else {throw AvatarTransferError.version}
        var p=envelope.profile.normalized
        // Do not let files or remote profiles enable device-specific voice picks.
        p.localVoiceID=nil; p.localRate=nil; p.localPitch=nil
        guard p.customAssetID.isEmpty else {throw AvatarTransferError.invalid}
        if p.mode==4 {
            guard let data=obj,let asset=envelope.asset,asset.format=="obj-geometry-v1",
                  let digest=asset.sha256,data.count==asset.bytes,data.count<=AvatarAssetParser.maxBytes,
                  SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==digest else {throw AvatarTransferError.asset}
            let mesh=try AvatarAssetParser.parse(data)
            guard mesh.vertices.count==asset.vertices,mesh.indices.count/3==asset.triangles else {throw AvatarTransferError.asset}
            let id=try AvatarAssetStore.ingestData(data)
            p.customAssetID=id
            return (p,id)
        }
        guard obj==nil,envelope.asset==nil else {throw AvatarTransferError.invalid}
        return (p,nil)
    }
    static func read(_ url:URL) throws -> Self {
        let granted=url.startAccessingSecurityScopedResource()
        defer{if granted{url.stopAccessingSecurityScopedResource()}}
        let data=try AvatarAssetStore.readBounded(url,fileExtension:"json",limit:maxBytes)
        return try JSONDecoder().decode(Self.self,from:data)
    }
    func encoded() throws -> Data {
        let data=try JSONEncoder().encode(self)
        guard data.count<=Self.maxBytes else {throw AvatarTransferError.invalid}
        return data
    }
}

public enum NexusAvatarProfileCheck {
    /// Pure contract check on Apple CI; no network or persistent asset write.
    public static func run() throws {
        let legacy=Persona.read(Data(#"{"name":"兼容旧配置"}"#.utf8))
        precondition(!legacy.hasLocalSpeechProfile)
        var native=legacy; native.localVoiceID="voice.local.example"; native.localRate=3; native.localPitch=0
        let stored=try JSONEncoder().encode(native.normalized)
        let restored=Persona.read(stored)
        precondition(restored.localVoiceID == native.localVoiceID && restored.localRate == 1 && restored.localPitch == 0.5)
        precondition(!AvatarProfileEnvelope(profile:restored).profile.hasLocalSpeechProfile)
        var original=Persona();original.mode=3;original.name="契约样本";original.customAssetID=UUID().uuidString
        let archive=try AvatarProfileArchive(profile:original)
        let data=try archive.encoded()
        let decoded=try JSONDecoder().decode(AvatarProfileArchive.self,from:data)
        let (profile,id)=try decoded.validatedProfile()
        precondition(profile.mode==3 && profile.name==original.name && profile.customAssetID.isEmpty && id==nil)
        var star=Persona();star.mode=6
        let starArchive=try AvatarProfileArchive(profile:star)
        let (starRead,starID)=try starArchive.validatedProfile()
        precondition(starArchive.schemaVersion==3 && starRead.mode==6 && starID==nil)
        precondition(AvatarRenderManifest(starRead).modeID=="nexus-star-core")
        var human=Persona();human.mode=5
        precondition(AvatarRenderTier.resolve(0,quiet:false,desktop:true) == .economy)
        precondition(AvatarRenderTier.resolve(1,quiet:true,desktop:false) == .frozen)
        precondition(AvatarRenderTier.frozen.meshTier == AvatarRenderTier.economy.meshTier)
        precondition(AvatarRenderTier.full.meshTier != AvatarRenderTier.economy.meshTier)
        var cadence=Persona();let meshKey=cadence.renderKey
        cadence.motion=3;precondition(cadence.renderKey==meshKey)
        cadence.mode=3;precondition(cadence.renderKey != meshKey)
        precondition(DotMood.resolve(active:false,status:nil,drafting:true) == .typing)
        precondition(DotMood.resolve(active:false,status:nil,completed:true) == .completed)
        precondition(DotMood.resolve(active:true,status:"工具完成") != .completed)
        precondition(DotMood.resolve(active:true,status:"approval_requested") == .approval)
        precondition(DotMood.resolve(active:false,status:nil,online:false,completed:true) == .offline)
        precondition(DotToolPose.resolve(status:"工具 exec_command") == .terminal)
        precondition(DotToolPose.resolve(status:"未知动作") == .generic)
        precondition(DotMotionSignature.forMood(.typing).pitch > DotMotionSignature.forMood(.idle).pitch)
        precondition(DotMotionSignature.forMood(.listening).gazeSweep < DotMotionSignature.forMood(.searching).gazeSweep)
        precondition(DotMotionSignature.forMood(.completed).lift > DotMotionSignature.forMood(.idle).lift)
        precondition(DotAudioEnvelope.quantized(nil)==nil && DotAudioEnvelope.quantized(Double.nan)==nil && DotAudioEnvelope.quantized(2)==16)
        precondition(DotAudioEnvelope.speakingMouth(1)>DotAudioEnvelope.speakingMouth(0))
        let portable=AvatarRenderManifest(original)
        let manifestData=try portable.encoded(),manifestText=String(decoding:manifestData,as:UTF8.self)
        precondition(portable.modeID=="robot" && portable.previewSVG.hasPrefix("<svg ") && !portable.previewSVG.contains("<script") && !manifestText.contains(original.name))
        let humanArchive=try AvatarProfileArchive(profile:human)
        precondition(humanArchive.schemaVersion==2 && humanArchive.supportsCurrentApp)
        let (humanProfile,humanAssetID)=try humanArchive.validatedProfile()
        precondition(humanProfile.mode==5 && humanAssetID==nil)
        var json=try JSONSerialization.jsonObject(with:data) as! [String:Any]
        json["schemaVersion"]=99
        let unsupported=try JSONDecoder().decode(AvatarProfileArchive.self,from:JSONSerialization.data(withJSONObject:json))
        do{_=try unsupported.validatedProfile();preconditionFailure("unsupported schema accepted")}catch{}
        json["schemaVersion"]=1
        json["obj"]=Data("bad".utf8).base64EncodedString()
        let inconsistent=try JSONDecoder().decode(AvatarProfileArchive.self,from:JSONSerialization.data(withJSONObject:json))
        do{_=try inconsistent.validatedProfile();preconditionFailure("unexpected geometry accepted")}catch{}
    }
}


/** Standalone non-renderer transport descriptor. Exported by explicit action,
    deliberately excludes account, character name/prefs, local UUID and files.
    SVG is an original static low-detail illustration, not a rendered screenshot. */
struct AvatarRenderManifest:Codable {
    let schemaVersion:Int
    let rigVersion:Int
    let modeID:String
    let body:Int
    let eyes:Int
    let glasses:Int
    let ornament:Int
    let material:Int
    let texture:Int
    let motion:Int
    let bodyColor:String
    let eyeColor:String
    let ornamentColor:String
    let geometry:AvatarAssetDescriptor?
    let supportedTiers:[String]
    let previewSVG:String
    static let colorHex=["#E83D7D","#7A6EED","#1975BD","#33B39E","#FFBA3D","#C279F0","#333345","#F2DBC4","#B5D940","#FFFFFF","#613DDB"]
    init(_ profile:Persona) {
        let p=profile.normalized
        schemaVersion=1;rigVersion=1
        modeID=["sprite","orb","animal","robot","obj-geometry-v1","human","nexus-star-core"][p.mode]
        body=p.body;eyes=p.eyes;glasses=p.glasses;ornament=p.ornament;material=p.material;texture=p.texture;motion=p.motion
        let base=Self.colorHex[p.hue],iris=p.eyeHue<0 ? "#171A20":Self.colorHex[p.eyeHue],metal=Self.colorHex[p.metal]
        bodyColor=base;eyeColor=iris;ornamentColor=metal
        geometry=p.mode==4 ? AvatarAssetStore.descriptor(p.customAssetID):nil
        supportedTiers=["full","economy","frozen","static_svg"]
        previewSVG=Self.preview(p,bodyColor:base,eyeColor:iris,ornamentColor:metal)
    }
    private static func preview(_ p:Persona,bodyColor c:String,eyeColor eye:String,ornamentColor metal:String)->String {
        func n(_ x:Double)->String {String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),x)}
        func ellipse(_ x:Int,_ y:Int,_ rx:Int,_ ry:Int,_ fill:String,_ extra:String="")->String {
            "<ellipse cx=\"\(x)\" cy=\"\(y)\" rx=\"\(rx)\" ry=\"\(ry)\" fill=\"\(fill)\" \(extra)/>"
        }
        func rect(_ x:Int,_ y:Int,_ w:Int,_ h:Int,_ r:Int,_ fill:String)->String {
            "<rect x=\"\(x)\" y=\"\(y)\" width=\"\(w)\" height=\"\(h)\" rx=\"\(r)\" fill=\"\(fill)\"/>"
        }
        var shapes=ellipse(100,184,53,5,"#000000","opacity=\"0.10\"")
        switch p.mode {
        case 0:
            let points=(0..<96).map {i -> String in
                let a=Double(i)*2*Double.pi/96,r=72*AvatarGeometry.contour(p.body,a)
                return (i==0 ? "M":"L")+n(100+sin(a)*r)+" "+n(102-cos(a)*r)
            }.joined(separator:" ")+" Z"
            shapes+="<path d=\"\(points)\" fill=\"\(c)\"/>"
            let ew=p.eyes==1 ? 9:15,eh=p.eyes==7 ? 5:21
            for x in [77,123] {
                shapes+=ellipse(x,99,ew,eh,eye)+ellipse(x-4,90,4,4,"#FFFFFF")
                if p.glasses != 0 {shapes+=ellipse(x,99,21,26,"none","stroke=\"#171A20\" stroke-width=\"4\"")}
            }
            if p.glasses != 0 {shapes+=rect(98,97,4,4,2,"#171A20")}
            if p.ornament==1 {
                shapes+="<path d=\"M54 22 L79 35 L100 12 L121 35 L146 22 L136 57 L64 57 Z\" fill=\"\(metal)\"/>"
                for (x,y) in [(54,22),(100,12),(146,22)] {shapes+=ellipse(x,y,5,5,metal)}
            }
        case 1:
            shapes+=ellipse(100,100,44,44,c)
            shapes+=ellipse(100,100,84,31,"none","stroke=\"\(metal)\" stroke-width=\"3\" transform=\"rotate(-28 100 100)\"")
            shapes+=ellipse(100,100,84,31,"none","stroke=\"\(c)\" stroke-width=\"2\" transform=\"rotate(43 100 100)\"")
            shapes+=ellipse(30,65,4,4,metal)+ellipse(167,133,4,4,metal)
        case 2:
            shapes+=ellipse(100,143,42,32,c)+ellipse(55,46,18,21,c)+ellipse(145,46,18,21,c)
            shapes+=ellipse(100,94,62,55,c)+ellipse(100,119,22,13,"#FFE7CD")
            shapes+=ellipse(80,89,9,13,eye)+ellipse(120,89,9,13,eye)+ellipse(100,111,5,4,"#171A20")
        case 3:
            shapes+=rect(64,132,72,42,13,c)+rect(31,40,138,91,23,c)+rect(45,54,110,63,13,"#1C2432")
            shapes+=rect(68,70,17,32,8,eye == "#171A20" ? "#78EEE0":eye)+rect(115,70,17,32,8,eye == "#171A20" ? "#78EEE0":eye)
            shapes+=rect(97,17,6,24,3,metal)+ellipse(100,16,7,7,metal)
        case 4:
            if let mesh=AvatarAssetStore.load(p.customAssetID) {
                let count=mesh.indices.count/3,step=max(1,(count+799)/800)
                var paths=""
                for index in Swift.stride(from:0,to:count,by:step) {
                    let corners=(0..<3).map { mesh.vertices[Int(mesh.indices[index*3+$0])] }
                    let coords=corners.enumerated().map { i,point in (i==0 ? "M":"L")+n(100+Double(point.x)*70)+" "+n(100-Double(point.y)*70) }.joined(separator:" ")
                    paths+=coords+" Z "
                }
                shapes+="<path d=\"\(paths)\" fill=\"none\" stroke=\"\(c)\" stroke-width=\"0.65\" opacity=\"0.8\"/>"
            }
        case 6:
            shapes+=ellipse(100,100,74,74,c)+ellipse(77,89,10,16,"#182137")+ellipse(123,89,10,16,"#182137")
            shapes+=ellipse(74,83,3,4,"#FFFFFF")+ellipse(120,83,3,4,"#FFFFFF")
            shapes+="<path d=\"M42 136 L64 143 L88 146 L112 146 L136 143 L158 136 L136 146 L112 149 L88 149 L64 146 Z\" fill=\"#B8E1DB\"/>"
        default:
            shapes+=rect(65,123,70,48,15,c)+ellipse(100,73,58,60,"#382023")+ellipse(100,78,50,50,"#FAC9AD")
            shapes+=ellipse(79,78,9,12,eye)+ellipse(121,78,9,12,eye)+ellipse(100,102,6,3,"#82414D")
            for x in [64,88,112,136]{shapes+=ellipse(x,36,18,21,"#382023")}
        }
        return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 200 200\">"+shapes+"</svg>"
    }
    func encoded()throws->Data {
        guard modeID != "obj-geometry-v1" || geometry != nil else {throw AvatarTransferError.asset}
        let data=try JSONEncoder().encode(self)
        guard data.count<=128*1024 else {throw AvatarTransferError.invalid}
        return data
    }
}

private struct AvatarProfileDocument:FileDocument {
    static var readableContentTypes:[UTType] { [.json] }
    let bytes:Data
    init(bytes:Data){self.bytes=bytes}
    init(configuration:ReadConfiguration) throws {
        guard let data=configuration.file.regularFileContents,data.count<=AvatarProfileArchive.maxBytes else {throw AvatarTransferError.invalid}
        bytes=data
    }
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper {FileWrapper(regularFileWithContents:bytes)}
}

/// Device-local render preference: never synchronized as part of appearance.
enum AvatarRenderTier:Int,CaseIterable {
    case auto=0,full=1,economy=2,frozen=3
    var title:String {
        switch self {case .auto:return "自动";case .full:return "完整 3D";case .economy:return "轻量 3D";case .frozen:return "静态 3D"}
    }
    // Static and economy use exactly the same native meshes. Pausing
    // playback should not replace a scene or camera with equivalent geometry.
    var meshTier:Self {self == .full ? .full:.economy}
    static func resolve(_ preference:Int,quiet:Bool,desktop:Bool)->Self {
        if quiet {return .frozen}
        switch Self(rawValue:preference) ?? .auto {
        case .auto:return desktop ? .economy:.full
        case .full:return .full
        case .economy:return .economy
        case .frozen:return .frozen
        }
    }
}

enum DotMood: String, CaseIterable, Hashable {
    case idle, typing, thinking, reading, searching, coding, tool, dispatching, listening, speaking, completed, approval, error, sleeping, offline
    static func resolve(active:Bool,status:String?,error:String?=nil,online:Bool?=nil,drafting:Bool=false,completed:Bool=false,requiresApproval:Bool=false)->Self {
        if online == false {return .offline}
        if !active,let error,!error.isEmpty {return .error}
        if requiresApproval {return .approval}
        if !active {
            if drafting {return .typing}
            return completed ? .completed:.idle
        }
        let s=status?.lowercased() ?? ""
        if s.contains("待审批") || s.contains("等待审批") || s.contains("approval_required") || s.contains("approval pending") || s.contains("approval_requested") {return .approval}
        if s.contains("派发") || s.contains("delegate") || s.contains("dispatch") {return .dispatching}
        if s.contains("搜索") || s.contains("search") || s.contains("联网") || s.contains("web_lookup") {return .searching}
        if s.contains("阅读") || s.contains("读文件") || s.contains("读取文件") || s.contains("read_file") {return .reading}
        if s.contains("编程") || s.contains("代码") || s.contains("编译") || s.contains("code") || s.contains("build") {return .coding}
        if s.contains("工具") || s.contains("tool") {return .tool}
        return .thinking
    }
    var previewTitle:String {
        switch self {
        case .idle:return "静候"
        case .typing:return "输入"
        case .thinking:return "思考"
        case .reading:return "阅读"
        case .searching:return "搜索"
        case .coding:return "编程"
        case .tool:return "工具"
        case .dispatching:return "派发"
        case .listening:return "倾听"
        case .speaking:return "说话"
        case .completed:return "完成"
        case .approval:return "等待审批"
        case .error:return "异常"
        case .sleeping:return "休眠"
        case .offline:return "离线"
        }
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


/// Tool-specific pose is selected only from a real tool/status label, never
/// by guessing which tool might be running. Generic is always a safe fallback.
enum DotToolPose:String,CaseIterable,Hashable {
    case generic,terminal,files,browser,repository,calculation,clock
    var title:String {
        switch self {case .generic:return "通用工具";case .terminal:return "终端";case .files:return "文件";case .browser:return "浏览器";case .repository:return "代码仓库";case .calculation:return "计算";case .clock:return "时钟"}
    }
    static func resolve(status:String?)->Self {
        let s=status?.lowercased() ?? ""
        if s.contains("terminal") || s.contains("exec_command") || s.contains("shell") || s.contains("命令") {return .terminal}
        if s.contains("github") || s.contains("git_") || s.contains("仓库") {return .repository}
        if s.contains("browser") || s.contains("网页") || s.contains("浏览器") {return .browser}
        if s.contains("calculator") || s.contains("计算") || s.contains("math") {return .calculation}
        if s.contains("clock") || s.contains("时钟") {return .clock}
        if s.contains("file") || s.contains("文件") || s.contains("library") {return .files}
        return .generic
    }
}

/// Per-mood motion signature lets the renderer animate distinct postures
/// instead of merely changing eye position on a generic breathing loop.
struct DotMotionSignature {
    let pitch:Double
    let roll:Double
    let yawAmplitude:Double
    let lift:Double
    let breathe:Double
    let squash:Double
    let period:Double
    let gazeSweep:Double
    let blinkMin:Double
    let blinkMax:Double
    static func forMood(_ mood:DotMood)->Self {
        switch mood {
        case .idle:return .init(pitch:0,roll:0,yawAmplitude:0.075,lift:0,breathe:0.031,squash:0.012,period:3.2,gazeSweep:0.012,blinkMin:2.8,blinkMax:5.4)
        case .typing:return .init(pitch:0.13,roll:0,yawAmplitude:0.035,lift:-0.025,breathe:0.018,squash:0.012,period:2.5,gazeSweep:0.008,blinkMin:3.1,blinkMax:5.5)
        case .thinking:return .init(pitch:-0.07,roll:-0.055,yawAmplitude:0.085,lift:0.015,breathe:0.043,squash:0.024,period:3.2,gazeSweep:0.012,blinkMin:2.7,blinkMax:4.8)
        case .reading:return .init(pitch:0.11,roll:0,yawAmplitude:0.045,lift:-0.015,breathe:0.018,squash:0.012,period:2.2,gazeSweep:0.038,blinkMin:2.5,blinkMax:4.4)
        case .searching:return .init(pitch:0.01,roll:0,yawAmplitude:0.22,lift:0.01,breathe:0.029,squash:0.009,period:2.2,gazeSweep:0.045,blinkMin:2.6,blinkMax:4.9)
        case .coding:return .init(pitch:0.10,roll:-0.015,yawAmplitude:0.035,lift:-0.015,breathe:0.018,squash:0.010,period:1.8,gazeSweep:0.024,blinkMin:2.6,blinkMax:4.8)
        case .tool:return .init(pitch:0.04,roll:0.035,yawAmplitude:0.075,lift:0,breathe:0.025,squash:0.016,period:2.3,gazeSweep:0.018,blinkMin:2.8,blinkMax:4.8)
        case .dispatching:return .init(pitch:-0.045,roll:-0.05,yawAmplitude:0.07,lift:0.035,breathe:0.035,squash:0.014,period:1.9,gazeSweep:0.018,blinkMin:3,blinkMax:5)
        case .listening:return .init(pitch:0.055,roll:0.035,yawAmplitude:0.012,lift:0,breathe:0.014,squash:0.008,period:3.6,gazeSweep:0.003,blinkMin:4.0,blinkMax:6.4)
        case .speaking:return .init(pitch:-0.015,roll:0,yawAmplitude:0.045,lift:0.015,breathe:0.035,squash:0.018,period:2.0,gazeSweep:0.010,blinkMin:2.6,blinkMax:4.8)
        case .completed:return .init(pitch:-0.12,roll:0,yawAmplitude:0.065,lift:0.06,breathe:0.04,squash:0.022,period:1.6,gazeSweep:0.009,blinkMin:2.0,blinkMax:3.3)
        case .approval:return .init(pitch:-0.025,roll:-0.05,yawAmplitude:0.025,lift:0.025,breathe:0.018,squash:0.010,period:2.1,gazeSweep:0.007,blinkMin:3.5,blinkMax:5.5)
        case .error:return .init(pitch:0.02,roll:0.14,yawAmplitude:0.035,lift:-0.035,breathe:0.014,squash:0.015,period:2.5,gazeSweep:0.010,blinkMin:2.3,blinkMax:4.0)
        case .sleeping:return .init(pitch:0.095,roll:0.07,yawAmplitude:0.012,lift:-0.09,breathe:0.019,squash:0.012,period:4.2,gazeSweep:0,blinkMin:4,blinkMax:6)
        case .offline:return .init(pitch:0.11,roll:-0.055,yawAmplitude:0,lift:-0.11,breathe:0.009,squash:0.008,period:4.8,gazeSweep:0,blinkMin:4,blinkMax:6)
        }
    }
}

/// Optional actual device audio envelope only; no microphone-driven mouth.
/// A nil value means no amplitude evidence and falls back to decorative state motion.
enum DotAudioEnvelope {
    static func normalized(_ value:Double?)->Double? {
        guard let value,value.isFinite else{return nil}
        return min(max(value,0),1)
    }
    static func quantized(_ value:Double?)->Int? {normalized(value).map{Int(($0*16).rounded())}}
    static func speakingMouth(_ value:Double)->Double {0.018+0.047*min(max(value,0),1)}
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
    @AppStorage("nexus.avatar.render-tier") private var renderPreference=0
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @State private var lowPower=ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var restedFor:AvatarIdleWindow?
    var active=false
    var preview:Persona?=nil
    var mood:DotMood?=nil
    var thumbnail=false
    var tapToken=0
    var toolPose:DotToolPose = .generic
    var connectionOnline:Bool?=nil
    var speechLevel:Double?=nil
    var listeningLevel:Double?=nil
    var replayToken=0
    var look=CGSize.zero
    init(active: Bool=false, preview: Persona?=nil, mood: DotMood?=nil, thumbnail: Bool=false, tapToken: Int=0,toolPose:DotToolPose = .generic,connectionOnline:Bool?=nil,speechLevel:Double?=nil,listeningLevel:Double?=nil,replayToken:Int=0,look:CGSize = .zero) {
        self.active=active; self.preview=preview; self.mood=mood; self.thumbnail=thumbnail; self.tapToken=tapToken;self.toolPose=toolPose;self.connectionOnline=connectionOnline;self.speechLevel=speechLevel;self.listeningLevel=listeningLevel;self.replayToken=replayToken;self.look=look
    }
    private var appearance: Persona { (preview ?? Persona.read(stored)).normalized }
    private var state: DotMood { mood ?? (active ? .thinking : .idle) }
    private var idleWindow:AvatarIdleWindow {
        .init(idle:state == .idle,foreground:phase == .active,thumbnail:thumbnail,
              tap:tapToken,replay:replayToken,online:connectionOnline)
    }
    private var visibleState: DotMood {
        idleWindow.eligible && restedFor==idleWindow ? .sleeping:state
    }
    private var still: Bool { reduced || lowPower || phase != .active || appearance.motion == 3 ||
        renderPreference == AvatarRenderTier.frozen.rawValue || thumbnail }
    private var renderTier:AvatarRenderTier {
        // The playback state above freezes rendering in place. Do not rebuild
        // a higher-detail scene for temporary background/low-power transitions.
        #if os(macOS)
        return .resolve(renderPreference,quiet:false,desktop:true)
        #else
        return .resolve(renderPreference,quiet:false,desktop:false)
        #endif
    }
    var body: some View {
        ZStack(alignment:.bottom) {
            if !thumbnail {
                Ellipse().fill(Color.black.opacity(0.12))
                    .frame(height:8).padding(.horizontal,24).blur(radius:5)
                    .padding(.bottom,3)
            }
            #if os(iOS) || os(macOS)
            if thumbnail {
                if appearance.mode == 0 {portrait(appearance,0)}
                else {modeThumbnail(appearance)}
            }
            else { Sculpture(style:appearance,mood:visibleState,still:still,feedback:tapToken,detail:renderTier,toolPose:toolPose,connectionOnline:connectionOnline,speechLevel:speechLevel,listeningLevel:listeningLevel,replayToken:replayToken,look:look) }
            #else
            TimelineView(.animation(minimumInterval:1/24,paused:still)) { context in
                let t=still ? 0:context.date.timeIntervalSinceReferenceDate
                Group {
                    if appearance.mode == 0 {portrait(appearance,t)}
                    else {modeThumbnail(appearance)}
                }
                    .rotationEffect(.degrees(still ? 0:sin(t*1.5)*(active ? 4:1.5)))
                    .offset(y:still ? 0:CGFloat(sin(t*2))*2)
            }
            #endif
        }.aspectRatio(1,contentMode:.fit)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id:idleWindow) {
            let window=idleWindow
            restedFor=nil
            guard window.eligible else{return}
            do {try await Task.sleep(nanoseconds:45_000_000_000)} catch {return}
            guard !Task.isCancelled else{return}
            restedFor=window
        }
        .onReceive(NotificationCenter.default.publisher(for:.NSProcessInfoPowerStateDidChange)) { _ in
            lowPower=ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }
    private func modeThumbnail(_ p:Persona) -> some View {
        GeometryReader { geo in
            let size=min(geo.size.width,geo.size.height),color=Persona.palette[p.hue]
            let eyeColor=p.eyeHue<0 ? Color.cyan:Persona.palette[p.eyeHue]
            ZStack {
                switch p.mode {
                case 1:
                    Circle().fill(RadialGradient(colors:[.white,color,color.opacity(0.4)],center:.topLeading,startRadius:0,endRadius:size*0.54))
                        .frame(width:size*0.50,height:size*0.50)
                    Ellipse().stroke(color.opacity(0.8),lineWidth:size*0.025).frame(width:size*0.84,height:size*0.33).rotationEffect(.degrees(-27))
                    Ellipse().stroke(color.opacity(0.6),lineWidth:size*0.017).frame(width:size*0.84,height:size*0.29).rotationEffect(.degrees(38))
                    ForEach(0..<5,id:\.self){n in
                        Circle().fill(color).frame(width:size*0.045,height:size*0.045)
                            .offset(x:CGFloat(cos(Double(n)*1.25))*size*0.39,y:CGFloat(sin(Double(n)*1.25))*size*0.31)
                    }
                case 2:
                    Capsule().fill(color).frame(width:size*0.46,height:size*0.39).offset(y:size*0.24)
                    HStack(spacing:size*0.27) {
                        ForEach(0..<2,id:\.self){_ in Circle().fill(color).frame(width:size*0.24,height:size*0.24)
                            .overlay(Circle().fill(.white.opacity(0.46)).frame(width:size*0.12,height:size*0.12))}
                    }.offset(y:-size*0.26)
                    Ellipse().fill(color.gradient).frame(width:size*0.67,height:size*0.57).offset(y:-size*0.035)
                    HStack(spacing:size*0.11){ForEach(0..<2,id:\.self){_ in NexusAvatarEyeSwatch(index:p.eyes,tint:p.eyeHue<0 ? .black:Persona.palette[p.eyeHue],side:size*0.15)}}.offset(y:-size*0.06)
                    Ellipse().fill(.white.opacity(0.65)).frame(width:size*0.22,height:size*0.13).offset(y:size*0.10)
                    Capsule().fill(.black.opacity(0.8)).frame(width:size*0.06,height:size*0.04).offset(y:size*0.07)
                case 3:
                    RoundedRectangle(cornerRadius:size*0.12).fill(color).frame(width:size*0.45,height:size*0.34).offset(y:size*0.25)
                    RoundedRectangle(cornerRadius:size*0.16).fill(color.gradient).frame(width:size*0.70,height:size*0.52).offset(y:-size*0.055)
                    RoundedRectangle(cornerRadius:size*0.11).fill(Color.black.opacity(0.86)).frame(width:size*0.56,height:size*0.34).offset(y:-size*0.055)
                    HStack(spacing:size*0.095){ForEach(0..<2,id:\.self){_ in NexusAvatarEyeSwatch(index:p.eyes,tint:eyeColor,side:size*0.15)}}.offset(y:-size*0.055)
                    Capsule().fill(color).frame(width:size*0.045,height:size*0.17).offset(y:-size*0.37)
                    Circle().fill(eyeColor).frame(width:size*0.1,height:size*0.1).offset(y:-size*0.47)
                case 6:
                    ZStack {
                        Circle().fill(RadialGradient(colors:[.white,color,.black.opacity(0.90)],center:.topLeading,startRadius:0,endRadius:size*1.02))
                        HStack(spacing:size*0.14) {
                            ForEach(0..<2,id:\.self) { _ in
                                Capsule().fill(Color(red:0.06,green:0.10,blue:0.18)).frame(width:size*0.09,height:size*0.16)
                                    .overlay(alignment:.topLeading) { Circle().fill(.white.opacity(0.84)).frame(width:size*0.029).padding(size*0.012) }
                            }
                        }
                    }.frame(width:size*0.81,height:size*0.81)
                case 5:
                    Capsule().fill(color).frame(width:size*0.42,height:size*0.35).offset(y:size*0.24)
                    Ellipse().fill(Color(red:0.22,green:0.12,blue:0.11)).frame(width:size*0.63,height:size*0.61).offset(y:-size*0.12)
                    Ellipse().fill(Color(red:0.98,green:0.79,blue:0.68)).frame(width:size*0.53,height:size*0.51).offset(y:-size*0.10)
                    HStack(spacing:size*0.10){ForEach(0..<2,id:\.self){_ in NexusAvatarEyeSwatch(index:p.eyes,tint:p.eyeHue<0 ? Color(red:0.27,green:0.16,blue:0.12):Persona.palette[p.eyeHue],side:size*0.14)}}.offset(y:-size*0.08)
                    Capsule().fill(Color(red:0.42,green:0.17,blue:0.20)).frame(width:size*0.08,height:size*0.026).offset(y:size*0.08)
                    HStack(spacing:size*0.02){ForEach(0..<3,id:\.self){_ in Ellipse().fill(Color(red:0.22,green:0.12,blue:0.11)).frame(width:size*0.17,height:size*0.22)}}.offset(y:-size*0.30)
                default:
                    NexusOBJThumb(asset:p.customAssetID,tint:color)
                }
            }.frame(width:size,height:size)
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
    var model:AppModel?=nil
    init(model:AppModel?=nil){self.model=model}
    @State private var showProfileSync=false
    @State private var showPersonaPreferences=false
    @AppStorage("nexus.avatar.render-tier") private var renderPreference=0
    @AppStorage("dot.face") private var saved=Data()
    @AppStorage("dot.presets.v1") private var storedPresets=Data()
    @State private var draft=Persona()
    @State private var initial=Persona()
    @State private var undoStack=[Persona]()
    @State private var part=0
    @State private var play=false
    @State private var previewMood=DotMood.idle
    @State private var previewToolPose=DotToolPose.generic
    @State private var replayToken=0
    @State private var taps=0
    @State private var showOutfits=false
    @State private var confirmExit=false
    @State private var importingAsset=false
    @State private var importingProfile=false
    @State private var exportingProfile=false
    @State private var profileDocument:AvatarProfileDocument?
    @State private var exportName="Nexus-avatar"
    @State private var transferStatus:String?
    @State private var assetError:String?
    @State private var draftAssets=Set<String>()
    @State private var importedInfo:AvatarAssetDescriptor?
    @State private var loaded=false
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
    private let modeLabels=["精灵","极简","动物伙伴","机器人","导入模型","二次元人形","星核"]
    private var availableParts:[Int] {
        switch draft.mode {
        case 1:return [0,5,6,8]
        case 2:return [0,1,4,5,6,7,8]
        case 3:return [0,1,5,6,7,8]
        case 4:return [0,4,5,6,8]
        case 6:return [0,5,6,8]
        case 5:return [0,1,4,5,6,7,8]
        default:return Array(groups.indices)
        }
    }
    private var modeHint:String {
        switch draft.mode {
        case 1:return "本机光球、星环与粒子；活动状态改变轨道节奏。"
        case 2:return "原创柔软动物伙伴，耳朵、尾巴和眼睛参与动作。"
        case 3:return "原创圆角机器人，发光眼睛和天线随状态变化。"
        case 4:return "纯几何 OBJ：本机材质与整体悬浮/转动；不读取外部纹理、骨骼或脚本。"
        case 6:return "原创三维球体；眼睛沿球面转向，声音光纹只跟随真实音量。拖动预览可以转头。"
        case 5:return "原创立体 Q 版人物，眼部视线、手脚关节和说话状态嘴部动作；未接音素级口型。"
        default:return "自由组合身形、眼部和三维配饰。"
        }
    }
    var body: some View {
        VStack(spacing:12) {
            preview
            TextField("名称",text:Binding(get:{draft.name},set:{value in update { $0.name=String(value.prefix(40)) }}))
                .font(.title2.weight(.semibold)).multilineTextAlignment(.center).textFieldStyle(.plain)
                .accessibilityIdentifier("avatar.name")
            modeStrip
            assetStatus
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:9) {
                    ForEach(availableParts,id:\.self) { i in
                        Button { Haptics.tick(); part=i } label: {
                            Text(i==0 && draft.mode != 0 ? "色彩":groups[i]).font(.subheadline.weight(part == i ? .semibold:.regular))
                                .foregroundStyle(part == i ? Color.primary:.secondary).padding(.horizontal,15).padding(.vertical,11)
                                .background { if part == i { Capsule().fill(.regularMaterial).overlay(Capsule().strokeBorder(Color.primary.opacity(0.13),lineWidth:0.7)) } }
                        }.buttonStyle(.plain).accessibilityAddTraits(part == i ? [.isSelected]:[])
                    }
                }.padding(.horizontal,2)
            }.padding(.horizontal,4)
            if [0,1,3].contains(part) { colorStrip }
            Divider().opacity(0.48)
            ScrollView {
                if part==0 && draft.mode != 0 {
                    Text(modeHint).font(.footnote).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading).padding(14)
                } else {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:12),count:3),spacing:12) {
                    ForEach(labels[part].indices,id:\.self) { i in
                        let selected=draft[keyPath:keys[part]] == i
                        Button {
                            Haptics.tick(); update { $0[keyPath:keys[part]]=i }
                        } label: {
                            VStack(spacing:8) {
                                if part>=4 {
                                    NexusAvatarOptionSwatch(part:part,index:i,tint:tint).frame(height:69)
                                }else{
                                    DotFace(preview:sample(i),thumbnail:true).frame(height:69)
                                }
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
            }
            HStack(spacing:18) {
                Button { if let old=undoStack.popLast() { draft=old; Haptics.tick() } } label: { Label("撤销",systemImage:"arrow.uturn.backward") }.disabled(undoStack.isEmpty)
                Spacer()
                Button { update { $0=Persona() };part=0 } label: { Label("默认",systemImage:"arrow.counterclockwise") }
                Button { showOutfits=true } label: { Label("形象库",systemImage:"square.grid.2x2") }
                Menu {
                    Button("名称与交流偏好") { showPersonaPreferences=true }
                    Menu("本机渲染等级") {
                        ForEach(AvatarRenderTier.allCases,id:\.rawValue){tier in Button(tier.title+(renderPreference==tier.rawValue ? " ✓":"")){renderPreference=tier.rawValue}}
                    }
                    Button("导出当前形象配置（JSON）") { exportProfile() }
                    Button("导出轻量角色资产说明（含SVG）") { exportManifest() }
                    Button("导入形象配置（JSON）") { importingProfile=true;importingAsset=true }
                    Button("设备间共享配置") { showProfileSync=true }.disabled(model==nil)
                } label:{Image(systemName:"arrow.up.arrow.down.circle")}.accessibilityLabel("形象配置迁移")
            }.font(.footnote).buttonStyle(.plain).padding(.horizontal,5).padding(.vertical,4)
        }
        .padding(.horizontal,16).padding(.bottom,8)
        .background(NexusBackdrop(followPersona:true))
        .navigationTitle("形象")
        #if os(iOS)
        .navigationBarBackButtonHidden(true)
        #endif
        .onAppear {
            if !loaded {loaded=true;draft=Persona.read(saved);initial=draft;undoStack=[];part=0;importedInfo=AvatarAssetStore.descriptor(draft.customAssetID)}
        }
        .onChange(of:draft.customAssetID){ id in importedInfo=AvatarAssetStore.descriptor(id) }
        .onChange(of:draft.mode) { _ in if !availableParts.contains(part) {part=0} }
         .fileImporter(isPresented:$importingAsset,allowedContentTypes:importingProfile ? [.json]:[UTType(filenameExtension:"obj") ?? .plainText]) { result in
            let profileImport=importingProfile;importingProfile=false
            do {
                let url=try result.get()
                if profileImport {
                    let (profile,id)=try AvatarProfileArchive.read(url).validatedProfile()
                    if let id {draftAssets.insert(id)}
                    update{$0=profile};part=0;assetError=nil;transferStatus="配置已载入预览，请确认保存。";Haptics.success();return
                }
                let id=try AvatarAssetStore.ingest(url)
                draftAssets.insert(id);assetError=nil
                update{$0.customAssetID=id;$0.mode=4};part=0;Haptics.success()
            } catch { assetError=(error as? LocalizedError)?.errorDescription ?? "文件未能读取。"}
        }
        .fileExporter(isPresented:$exportingProfile,document:profileDocument,contentType:.json,defaultFilename:exportName) { result in
            profileDocument=nil
            switch result {
            case .success:transferStatus="形象配置已导出。";Haptics.success()
            case .failure:assetError="形象配置未导出。"
            }
        }
        .toolbar {
            ToolbarItem(placement:.cancellationAction) {
                Button { if dirty { confirmExit=true } else {cleanupDraftAssets(keeping:initial);dismiss()} } label: { Image(systemName:"chevron.left").font(.body.weight(.semibold)) }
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
            Button("放弃",role:.destructive) {cleanupDraftAssets(keeping:initial);dismiss()}
            Button("继续编辑",role:.cancel) {}
        }.sheet(isPresented:$showOutfits) { outfitSheet }
        .sheet(isPresented:$showPersonaPreferences) { personaPreferences }
        .sheet(isPresented:$showProfileSync) {
            if let model {
                AvatarProfileSyncView(model:model,local:draft) { profile,id in
                    if let id {draftAssets.insert(id)}
                    update{$0=profile};part=0;transferStatus="共享配置已载入本机预览，请确认保存。";showProfileSync=false
                }
            }
        }
    }
    private var personaPreferences:some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("Dot 名称",text:Binding(get:{draft.name},set:{value in update{$0.name=String(value.prefix(40))}}))
                }
                PersonaNativeVoiceSection(profile: draft) { value in update { $0=value } }
                Section("交流偏好") {
                    TextField("希望怎样称呼你",text:Binding(get:{draft.address},set:{value in update{$0.address=String(value.prefix(40))}}))
                    TextField("希望的性格",text:Binding(get:{draft.temperament},set:{value in update{$0.temperament=String(value.prefix(160))}}),axis:.vertical).lineLimit(2...4)
                    TextField("希望的交流风格",text:Binding(get:{draft.speechStyle},set:{value in update{$0.speechStyle=String(value.prefix(160))}}),axis:.vertical).lineLimit(2...4)
                }
                if let model { NexusPersonaGrantPanel(model:model,saved:Persona.read(saved),draft:draft) }
                Section { Text("保存形象不代表允许模型读取偏好。JSON 导出和设备间共享始终是单独的主动操作。").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("名称与交流偏好")
            .toolbar {ToolbarItem(placement:.confirmationAction){Button("完成编辑"){showPersonaPreferences=false}}}
        }
    }
    private var modeStrip:some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:7) {
                ForEach(modeLabels.indices,id:\.self){index in
                    Button {
                        Haptics.tick()
                        if index==4 && importedInfo==nil {importingProfile=false;importingAsset=true}
                        else {update{$0.mode=index};part=0}
                    }label:{
                        Text(modeLabels[index]).font(.caption.weight(draft.mode==index ? .semibold:.regular))
                            .padding(.horizontal,10).padding(.vertical,8)
                            .background(draft.mode==index ? tint.opacity(0.16):Color.primary.opacity(0.045),in:Capsule())
                    }.buttonStyle(.plain).accessibilityAddTraits(draft.mode==index ? [.isSelected]:[])
                }
            }
        }
    }
    @ViewBuilder private var assetStatus:some View {
        if let assetError {Text(assetError).font(.caption).foregroundStyle(.red)}
        if let transferStatus {Text(transferStatus).font(.caption).foregroundStyle(.secondary)}
        if draft.mode==4 {
            HStack {
                Text(importedInfo.map{"\($0.vertices) 顶点 · \($0.triangles) 三角面"} ?? "模型不可用，显示本机精灵作为后备")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer();Button("重新导入"){importingProfile=false;importingAsset=true}.font(.caption)
            }
        }
    }
    private var preview: some View {
        VStack(spacing:3) {
            DotFace(active:play,preview:draft,mood:previewMood,tapToken:taps,toolPose:previewToolPose,replayToken:replayToken,look:draft.mode==6 ? drag:.zero)
                .frame(maxWidth:240,maxHeight:240)
                .frame(height:240)
                .scaleEffect(x:reduced || draft.mode==6 ? 1:1+min(abs(drag.width),60)/900,y:reduced || draft.mode==6 ? 1:1-min(abs(drag.width),60)/1200)
                .rotationEffect(.degrees(reduced || draft.mode==6 ? 0:Double(drag.width/14)))
                .offset(x:reduced || draft.mode==6 ? 0:drag.width/3,y:reduced || draft.mode==6 ? 0:drag.height/3)
                .frame(maxWidth:.infinity).contentShape(Rectangle())
                .onTapGesture {
                    Haptics.tick(); taps+=1
                    previewMood=taps%3 == 1 ? .completed:(taps%3 == 2 ? .thinking:.idle)
                    play=previewMood != .idle
                }
                .simultaneousGesture(DragGesture(minimumDistance:10).updating($drag) { value,state,_ in state=value.translation }
                    .onEnded { _ in taps &+= 1 })
                .animation(reduced ? nil:.spring(response:0.32,dampingFraction:0.48),value:drag)
                .accessibilityLabel("实时三维形象预览，点击切换动作")
            previewControls
        }
    }
    private var previewControls:some View {
        VStack(spacing:4) {
            HStack(spacing:8) {
                Text("轻点互动 · 拖动回弹").font(.caption2).foregroundStyle(.secondary)
                Menu {
                    ForEach(DotMood.allCases,id:\.self){mood in Button(mood.previewTitle){previewMood=mood;play=mood != .idle;replayToken &+= 1;Haptics.tick()}}
                } label:{Label("预览："+previewMood.previewTitle,systemImage:"play.circle").font(.caption2)}
                .accessibilityLabel("选择形象动作预览")
                Button {replayToken+=1;Haptics.tick()} label:{Image(systemName:"arrow.clockwise.circle")}.accessibilityLabel("重播当前预览动作")
            }
            if previewMood == .tool {
                Menu {
                    ForEach(DotToolPose.allCases,id:\.self){pose in Button(pose.title){previewToolPose=pose;replayToken+=1}}
                }label:{Label(previewToolPose.title,systemImage:"wrench.and.screwdriver").font(.caption2)}
                .accessibilityLabel("预览工具道具")
            }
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
                    }.buttonStyle(.plain).accessibilityLabel(i == -1 ? (draft.mode==3 ? "默认发光青":"默认墨黑"):Persona.paletteNames[i])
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
                        // Returning to the studio exposes the import error and repair action.
                        guard validateCurrentAsset() else { showOutfits=false; return }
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
    private func exportManifest() {
        do {exportName="Nexus-avatar-render-v1";profileDocument=AvatarProfileDocument(bytes:try AvatarRenderManifest(draft).encoded());assetError=nil;exportingProfile=true}
        catch {assetError="无法导出轻量角色资产说明。"}
    }
    private func exportProfile() {
        do {exportName="Nexus-avatar";profileDocument=AvatarProfileDocument(bytes:try AvatarProfileArchive(profile:draft).encoded());assetError=nil;exportingProfile=true}
        catch {assetError=(error as? LocalizedError)?.errorDescription ?? "无法导出当前形象。"}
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
    private func cleanupDraftAssets(keeping profile:Persona) {
        let references=Set(presets.map(\.customAssetID)+[profile.customAssetID])
        for id in draftAssets where !references.contains(id){AvatarAssetStore.removeDraftAsset(id)}
        draftAssets=[]
    }
    // The hero deliberately falls back to a sprite when an imported OBJ is
    // absent, so a visible preview alone is not proof that this outfit works.
    private func validateCurrentAsset() -> Bool {
        let p=draft.normalized
        guard p.mode==4 else {return true}
        importedInfo=AvatarAssetStore.descriptor(p.customAssetID)
        guard importedInfo != nil else {
            assetError="当前导入模型无法读取，尚未保存。请重新导入 OBJ 或选择其他形象。"
            return false
        }
        assetError=nil
        return true
    }
    private func save() {
        guard validateCurrentAsset() else { return }
        if let data=try? JSONEncoder().encode(draft.normalized) {
            if NexusPersonaContract.Fields(draft) != NexusPersonaContract.Fields(Persona.read(saved)) { NexusPersonaContract.revoke() }
            saved=data;cleanupDraftAssets(keeping:draft);Haptics.success();dismiss()
        }
    }
}

private struct AvatarProfileSyncResponse:Codable {
    let revision:Int64
    let archive:AvatarProfileArchive?
}
private struct AvatarProfileSyncWrite:Encodable {
    let expected_revision:Int64
    let archive:AvatarProfileArchive
}

/// User opens this panel deliberately. No automatic push/pull, or background
/// overwrite; HTTP 409 requires a new read and a new explicit confirmation.
private struct AvatarProfileSyncView:View {
    @ObservedObject var model:AppModel
    let local:Persona
    let accept:(Persona,String?)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var remote:AvatarProfileSyncResponse?
    @State private var busy=false
    @State private var error:String?
    @State private var status:String?
    @State private var confirmUpload=false
    @State private var confirmPull=false
    var body:some View {
        NavigationStack {
            Form {
                Section("设备间共享") {
                    Text("默认每台设备的形象独立保存。此共享区仅用于你主动上传和导入，另一台设备不会自动被覆盖。只上传名称、外观、人格偏好和选定模型，不含凭据、记忆或聊天。").font(.footnote)
                    if let remote {
                        Text(remote.archive==nil ? "共享区尚无配置":"共享配置 · 修订 \(remote.revision)")
                        if let archive=remote.archive {Text(archive.envelope.profile.name).font(.subheadline)}
                        Button("读取共享配置到本机预览"){confirmPull=true}
                            .disabled(busy || remote.archive==nil)
                        Button("上传当前搭配到共享区"){confirmUpload=true}.disabled(busy)
                    }
                    Button("读取服务器版本"){Task{await refresh()}}.disabled(busy)
                    if busy {ProgressView()}
                    if let status {Text(status).foregroundStyle(.secondary)}
                    if let error {Text(error).foregroundStyle(.red)}
                }
            }
            .navigationTitle("共享形象")
            .toolbar {ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}.disabled(busy)}}
            .interactiveDismissDisabled(busy)
            .confirmationDialog("将当前搭配及已选 OBJ 上传到 Nexus 共享区？",isPresented:$confirmUpload,titleVisibility:.visible) {
                Button("确认上传"){Task{await push()}}
                Button("取消",role:.cancel){}
            }
            .alert("将共享配置载入本机预览？",isPresented:$confirmPull) {
                Button("载入预览"){
                    do {
                        guard let archive=remote?.archive else {return}
                        let (profile,id)=try archive.validatedProfile()
                        accept(profile,id)
                    }catch {self.error="共享配置或模型校验失败；本机配置未改变。"}
                }
                Button("取消",role:.cancel){}
            } message:{Text("只有你之后点击保存才应用；可继续撤销或取消。")}
        }
    }
    @MainActor private func canConnect()->Bool {
        model.client.baseURL.scheme?.lowercased()=="https" && model.client.cookie != nil && model.client.csrf != nil
    }
    @MainActor private func refresh() async {
        guard !busy else{return}
        remote=nil;error=nil;status=nil
        guard canConnect() else {error="请先连接并登录 HTTPS Nexus 服务器。";return}
        busy=true;defer{busy=false}
        do {
            let result=try await model.client.decode(AvatarProfileSyncResponse.self,path:"api/avatar-profile/v1")
            guard result.revision>=0,(result.revision==0)==(result.archive==nil) else {throw APIError.invalidResponse}
            if let profile=result.archive {
                guard profile.supportsCurrentApp else {throw AvatarTransferError.version}
            }
            remote=result
        }catch let e as APIError {
            if e.statusCode==401 {model.handleUnauthorized()}
            error=e.statusCode==404 ? "服务器共享接口尚未接通，可继续使用本机 JSON 文件迁移。":"读取服务器配置失败，本机配置未修改。"
        }catch {self.error="共享配置读取或校验失败，本机配置未修改。"}
    }
    @MainActor private func push() async {
        guard !busy,let previous=remote,canConnect() else{return}
        busy=true;error=nil;status=nil;defer{busy=false}
        do {
            let archive=try AvatarProfileArchive(profile:local)
            _=try archive.encoded()
            let data=try JSONEncoder().encode(AvatarProfileSyncWrite(expected_revision:previous.revision,archive:archive))
            let result=try await model.client.decode(AvatarProfileSyncResponse.self,path:"api/avatar-profile/v1",method:"PUT",body:data)
            guard result.revision==previous.revision+1,result.archive==archive else {throw APIError.invalidResponse}
            remote=result;status="服务器确认已保存修订 \(result.revision)。各设备仍须主动导入。";Haptics.success()
        }catch let e as APIError {
            if e.statusCode==401 {model.handleUnauthorized()}
            if e.statusCode==409 {remote=nil;error="其他设备已更新共享配置，未覆盖。请先重新读取服务器版本。"}
            else {remote=nil;error="服务器未确认保存；本机配置不变，请重新读取版本。"}
        }catch {remote=nil;self.error="未确认共享保存；本机配置不变。"}
    }
}
