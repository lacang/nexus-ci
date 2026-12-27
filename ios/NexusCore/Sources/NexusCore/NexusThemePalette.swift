import SwiftUI
import Foundation

/// Nexus's own sRGB swatches. The first seven IDs retain pre-Build42 meanings.
/// Publicly observed screenshot color is a reference, not OpenAI/Pantone internal data.
enum NexusThemePalette {
    struct Swatch:Identifiable {
        let id:Int,title:String,hex:UInt32?,family:String
        var color:Color{hex.map{NexusThemePalette.color($0)} ?? .primary}
    }
    static let presets:[Swatch]=[
        .init(id:0,title:"绯粉",hex:0xFD1AAF,family:"鲜明"),.init(id:1,title:"靛蓝",hex:0x5149C4,family:"冷调"),
        .init(id:2,title:"海蓝",hex:0x1678BF,family:"冷调"),.init(id:3,title:"青绿",hex:0x188C83,family:"自然"),
        .init(id:4,title:"暖橙",hex:0xE67B28,family:"暖调"),.init(id:5,title:"紫色",hex:0x8C55B8,family:"冷调"),
        .init(id:6,title:"跟随文字色",hex:nil,family:"中性"),
        .init(id:7,title:"石榴",hex:0xA72B48,family:"鲜明"),.init(id:8,title:"玫瑰",hex:0xCB577A,family:"鲜明"),
        .init(id:9,title:"蔓越莓",hex:0x9D244F,family:"鲜明"),.init(id:10,title:"珊瑚",hex:0xDC7766,family:"暖调"),
        .init(id:11,title:"杏桃",hex:0xF0A985,family:"暖调"),.init(id:12,title:"陶土",hex:0xB66743,family:"暖调"),
        .init(id:13,title:"金砂",hex:0xC4A15D,family:"暖调"),.init(id:14,title:"琥珀",hex:0xC18126,family:"暖调"),
        .init(id:15,title:"橄榄",hex:0x85874B,family:"自然"),.init(id:16,title:"鼠尾草",hex:0x829D82,family:"自然"),
        .init(id:17,title:"青瓷",hex:0x6DADA0,family:"自然"),.init(id:18,title:"海松",hex:0x28746D,family:"自然"),
        .init(id:19,title:"森林",hex:0x335D49,family:"自然"),.init(id:20,title:"雾蓝",hex:0x7D9EB9,family:"冷调"),
        .init(id:21,title:"湖蓝",hex:0x3788AF,family:"冷调"),.init(id:22,title:"深洋",hex:0x325D82,family:"冷调"),
        .init(id:23,title:"鸢尾",hex:0x7772B0,family:"冷调"),.init(id:24,title:"李子",hex:0x6D416D,family:"冷调"),
        .init(id:25,title:"灰藤",hex:0x9A89A9,family:"冷调"),.init(id:26,title:"可可",hex:0x977365,family:"中性"),
        .init(id:27,title:"砂岩",hex:0xAA9C88,family:"中性"),.init(id:28,title:"雾灰",hex:0x777C85,family:"中性"),
        .init(id:29,title:"石墨",hex:0x454951,family:"中性"),.init(id:30,title:"月白",hex:0xE3E5EB,family:"中性")
    ]
    /// Existing Dot hues are stable; each hue has a coordinated, not necessarily identical, UI pigment.
    /// The pink entry comes from the supplied screenshot's user bubble median; other entries are ours.
    static let dotPigments:[UInt32]=[0xFD1AAF,0x7A6EED,0x1975BD,0x33B39E,0xFFBA3D,0xC279F0,0x333345,0xF2DBC4,0xB5D940,0xFFFFFF,0x613DDB]

    static func followsDot(_ defaults:UserDefaults)->Bool {
        if let explicit=defaults.object(forKey:"nexus.theme.followDot") as? Bool{return explicit}
        return defaults.integer(forKey:"accentIndex")==0 && (defaults.string(forKey:"nexus.customAccentHex") ?? "").isEmpty
    }
    static var initialFollowDot:Bool {followsDot(.standard)}
    static func preset(_ index:Int)->Swatch{presets.first(where:{$0.id==index}) ?? presets[0]}
    static func parse(_ raw:String)->UInt32?{NexusAppearanceValues.normalizedHex(raw).flatMap{UInt32($0,radix:16)}}
    static func pigment(preset:Int,customHex:String,followDot:Bool,persona:Persona)->UInt32?{
        if followDot {
            let hue=persona.normalized.hue
            return dotPigments.indices.contains(hue) ? dotPigments[hue]:dotPigments[0]
        }
        return parse(customHex) ?? self.preset(preset).hex
    }
    static func color(_ hex:UInt32)->Color {
        Color(.sRGB,red:Double((hex>>16)&255)/255,green:Double((hex>>8)&255)/255,blue:Double(hex&255)/255,opacity:1)
    }
    static func rgb(_ v:UInt32)->[Double]{[Double((v>>16)&255)/255,Double((v>>8)&255)/255,Double(v&255)/255]}
    static func luminance(_ v:UInt32)->Double {
        let channels=rgb(v).map{$0<=0.04045 ? $0/12.92:pow(($0+0.055)/1.055,2.4)}
        return channels[0]*0.2126+channels[1]*0.7152+channels[2]*0.0722
    }
    static func contrast(_ a:UInt32,_ b:UInt32)->Double{
        let l=luminance(a),r=luminance(b);return (max(l,r)+0.05)/(min(l,r)+0.05)
    }
    private static func mix(_ a:UInt32,_ b:UInt32,_ t:Double)->UInt32{
        let x=rgb(a),y=rgb(b)
        let values=(0..<3).map{UInt32((255*(x[$0]+(y[$0]-x[$0])*t)).rounded())}
        return values[0]<<16 | values[1]<<8 | values[2]
    }
    /// Smallest sRGB shift toward contrasting black/white; 4.6 leaves a rounding margin.
    static func readable(_ base:UInt32,on background:UInt32,target:Double=4.6)->UInt32 {
        if contrast(base,background)>=target{return base}
        let black:UInt32=0,white:UInt32=0xFFFFFF
        let far=contrast(black,background)>contrast(white,background) ? black:white
        var low=0.0,high=1.0
        for _ in 0..<24{
            let mid=(low+high)/2
            if contrast(mix(base,far,mid),background)>=target{high=mid}else{low=mid}
        }
        return mix(base,far,min(1,high+0.004))
    }
    struct Bubble:Equatable {let fill:UInt32,text:UInt32}
    /// Strong pigments keep white lettering (a contrast-safe darker shade).
    /// Pale / low-chroma chips retain their color and use ink, not illegible white.
    static func bubble(_ pigment:UInt32?,dark:Bool)->Bubble {
        guard let pigment else{return dark ? Bubble(fill:0xF3F3F3,text:0x141414):Bubble(fill:0x242424,text:0xFFFFFF)}
        let c=rgb(pigment),chroma=(c.max() ?? 0)-(c.min() ?? 0)
        if luminance(pigment)>0.48 || (luminance(pigment)>0.32 && chroma<0.27){
            return Bubble(fill:pigment,text:readable(0x141414,on:pigment))
        }
        return Bubble(fill:readable(pigment,on:0xFFFFFF),text:0xFFFFFF)
    }
    static func control(_ pigment:UInt32?,dark:Bool)->UInt32{
        let bg:UInt32=dark ? 0x2C2C2E:0xF1F1F1
        return readable(pigment ?? (dark ? 0xF6F6F6:0x171717),on:bg)
    }
    static func controlAccent(preset:Int,customHex:String,followDot:Bool,persona:Persona)->Color{
        let base=pigment(preset:preset,customHex:customHex,followDot:followDot,persona:persona)
        return Color.nexusDynamic(light:control(base,dark:false),dark:control(base,dark:true))
    }
    static func orbTint(preset:Int,customHex:String,followDot:Bool,persona:Persona)->Color{
        guard let base=pigment(preset:preset,customHex:customHex,followDot:followDot,persona:persona) else{return Color.nexusDynamic(light:0x777C85,dark:0xAEB1BB)}
        return color(base)
    }
    static var activePigment:UInt32?{
        let d=UserDefaults.standard
        return pigment(preset:d.integer(forKey:"accentIndex"),customHex:d.string(forKey:"nexus.customAccentHex") ?? "",followDot:initialFollowDot,persona:Persona.read(d.data(forKey:"dot.face") ?? Data()))
    }
}
public extension Color {
    static var nexusThemePigment:Color {NexusThemePalette.activePigment.map{NexusThemePalette.color($0)} ?? .nexusDynamic(light:0x777C85,dark:0xAEB1BB)}
    static var nexusUserBubble:Color {
        let p=NexusThemePalette.activePigment
        return .nexusDynamic(light:NexusThemePalette.bubble(p,dark:false).fill,dark:NexusThemePalette.bubble(p,dark:true).fill)
    }
    static var nexusOnAccent:Color {
        let p=NexusThemePalette.activePigment
        return .nexusDynamic(light:NexusThemePalette.bubble(p,dark:false).text,dark:NexusThemePalette.bubble(p,dark:true).text)
    }
    static var nexusAssistantBubble:Color {.nexusDynamic(light:0xF1F1F1,dark:0x27272A)}
}
