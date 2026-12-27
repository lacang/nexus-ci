import Foundation
import SwiftUI
import CryptoKit
#if canImport(AVFoundation)
import AVFoundation
#endif

/// Local device preferences only. No network, credential, permission, or financial writes.
enum NexusDotSettings {
    struct Field:Identifiable {
        let id:String
        let label:String
        let choices:[String:String]
        let initial:String
        let kind:String
        let range:ClosedRange<Double>?
        init(_ id:String,_ label:String,_ initial:String,choices:[String:String]=[:],kind:String="choice",range:ClosedRange<Double>?=nil){
            self.id=id;self.label=label;self.choices=choices;self.initial=initial;self.kind=kind;self.range=range
        }
        func normalized(_ raw:String)->String? {
            let v=raw.trimmingCharacters(in:.whitespacesAndNewlines)
            if let mapped=choices[v] {return mapped}
            if choices.values.contains(v){return v}
            if kind=="toolOrder" || kind=="toolFavorites" {
                if v.isEmpty{return kind=="toolFavorites" ? "":nil}
                let parts=v.replacingOccurrences(of:"，",with:",").split(separator:",",omittingEmptySubsequences:false).map{$0.trimmingCharacters(in:.whitespaces)}
                let resolved=parts.compactMap{choices[$0] ?? (choices.values.contains($0) ? $0:nil)}
                guard parts.count==resolved.count,Set(resolved).count==resolved.count else{return nil}
                return resolved.joined(separator:",")
            }
            if kind=="integer",let n=Int(v),let range,range.contains(Double(n)){return String(n)}
            if kind=="number",let n=Double(v),n.isFinite,let range,range.contains(n){return String(n)}
            if kind=="hex" {
                let text=String(v.drop(while:{$0=="#"})).uppercased()
                return text.isEmpty || text.range(of:"^[0-9A-F]{6}$",options:.regularExpression) != nil ? text:nil
            }
            return nil
        }
        func current(_ defaults:UserDefaults)->String {
            if id=="nexus.theme.followDot"{return NexusThemePalette.followsDot(defaults) ? "true":"false"}
            if kind=="avatarMode" || kind=="avatarHue" || kind=="avatarPreset" {
                let avatar=Persona.read(defaults.data(forKey:"dot.face") ?? Data())
                if kind=="avatarMode"{return String(avatar.mode)}
                if kind=="avatarHue"{return String(avatar.hue)}
                return NexusDotSettings.presets(defaults).first(where:{$0.value==avatar})?.id ?? ""
            }
            if kind=="toolOrder" {
                let stored=(defaults.string(forKey:id) ?? "").split(separator:",").map(String.init)
                var seen=Set<String>()
                return (stored+NexusFeatureHub.Tool.allCases.map(\.rawValue)).filter{choices.values.contains($0) && seen.insert($0).inserted}.joined(separator:",")
            }
            if let n=defaults.object(forKey:id) as? NSNumber {
                return kind=="bool" ? (n.boolValue ? "true":"false"):n.stringValue
            }
            return defaults.string(forKey:id) ?? initial
        }
        func display(_ v:String)->String {
            if kind=="toolOrder" || kind=="toolFavorites" {
                if v.isEmpty{return "无"}
                return v.split(separator:",").map{part in choices.filter{$0.value==String(part)}.keys.sorted().first ?? String(part)}.joined(separator:"、")
            }
            return choices.filter{$0.value==v}.keys.sorted().first ?? (v.isEmpty ? "默认":v)
        }
        func write(_ v:String,defaults:UserDefaults) {
            switch kind {
            case "avatarMode","avatarHue","avatarPreset":
                var profile=Persona.read(defaults.data(forKey:"dot.face") ?? Data())
                if kind=="avatarMode",let n=Int(v){profile.mode=n}
                else if kind=="avatarHue",let n=Int(v){profile.hue=n}
                else if kind=="avatarPreset",let preset=NexusDotSettings.presets(defaults).first(where:{$0.id==v}){profile=preset.value}
                else{return}
                if let data=try? JSONEncoder().encode(profile.normalized){defaults.set(data,forKey:"dot.face")}
            case "bool":defaults.set(v=="true",forKey:id)
            case "integer","choice": if let n=Int(v){defaults.set(n,forKey:id)}else{defaults.set(v,forKey:id)}
            case "number":if let n=Double(v){defaults.set(n,forKey:id)}
            default:defaults.set(v,forKey:id)
            }
        }
    }
    struct Preset {let id:String;let label:String;let value:Persona}
    static func presets(_ defaults:UserDefaults)->[Preset] {
        let rows=(try? JSONDecoder().decode([Persona].self,from:defaults.data(forKey:"dot.presets.v1") ?? Data())) ?? []
        return rows.prefix(100).enumerated().compactMap{i,row in
            let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
            guard let data=try? encoder.encode(row.normalized) else{return nil}
            let digest=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()
            // Name is used only as a bounded, safe on-device label; the typed ID binds exact preset bytes.
            let label="预设 "+String(i+1)
            return Preset(id:digest,label:label,value:row.normalized)
        }
    }
    static let toggle=["开启":"true","关闭":"false"]
    static let standard=["紧凑":"0","标准":"1","宽松":"2"]
    static var fields:[Field] {
        var result:[Field]=[]
        result.append(.init("appearance","外观","0",choices:["系统":"0","浅色":"1","深色":"2"]))
        result.append(.init("quietTaps","触感反馈","false",choices:["开启":"false","关闭":"true"],kind:"bool"))
        let legacyThemeNames=["粉红":"0","蓝色":"2","橙色":"4"]
        let themeChoices=Dictionary(uniqueKeysWithValues:NexusThemePalette.presets.map{($0.title,String($0.id))}).merging(legacyThemeNames){first,_ in first}
        result.append(.init("accentIndex","主题色","0",choices:themeChoices))
        result.append(.init("nexus.customAccentHex","自定义主题色","",kind:"hex"))
        result.append(.init("nexus.theme.followDot","主题色跟随Dot","true",choices:toggle,kind:"bool"))
        result.append(.init("nexus.glassIntensity","玻璃材质","1",choices:["不透明":"0","标准":"1","通透":"2"]))
        result.append(.init("nexus.navigationMotion","导航动效强度","1",choices:["轻柔":"0","标准":"1","明显":"2"]))
        result.append(.init("nexus.reduceMotion","减少动态效果","false",choices:toggle,kind:"bool"))
        result.append(.init("nexus.displayDensity","界面显示密度","1",choices:standard))
        result.append(.init("nexus.readingSize","聊天正文","0",choices:["紧凑":"-1","标准":"0","大字":"1"]))
        result.append(.init("nexus.readingSpacing","聊天行距","1",choices:standard))
        result.append(.init("nexus.dockLabels","底部导航显示文字","false",choices:toggle,kind:"bool"))
        result.append(.init("quickTurns","短对话保留轮数","5",kind:"integer",range:1...10))
        result.append(.init("startDot","旧设置启动时打开Dot","false",choices:toggle,kind:"bool"))
        result.append(.init("nexus.startupDestination","默认启动页","",choices:Dictionary(uniqueKeysWithValues:NexusStartupDestination.fixedOptions.map{($0.title,$0.key)}).merging(["沿用旧设置":""]){a,_ in a},kind:"string"))
        result.append(.init("nexus.autoProviderTitle","普通会话自动标题","true",choices:toggle,kind:"bool"))
        result.append(.init("nexus.autoQuickTitle","短对话自动标题","true",choices:toggle,kind:"bool"))
        result.append(.init("nexus.voice.local.pitch","本机朗读音调","1.0",kind:"number",range:0.5...2.0))
        result.append(.init("nexus.image.size","图像默认尺寸","auto",choices:["服务默认":"auto","正方形":"1024x1024","横图":"1536x1024","竖图":"1024x1536"],kind:"string"))
        result.append(.init("nexus.image.quality","图像默认清晰度","auto",choices:["服务默认":"auto","低":"low","中":"medium","高":"high"],kind:"string"))
        result.append(.init("nexus.image.count","图像默认生成张数","1",kind:"integer",range:1...3))
        var modes=["立体精灵":"0","极简":"1","动物":"2","机器人":"3","原创人物":"5"]
        var probe=Persona();probe.mode=6
        if probe.normalized.mode==6{modes["星核"]="6"}
        result.append(.init("avatar.mode","Dot形象","0",choices:modes,kind:"avatarMode"))
        result.append(.init("avatar.hue","Dot形象颜色","0",choices:Dictionary(uniqueKeysWithValues:Persona.paletteNames.enumerated().map{($0.element,String($0.offset))}),kind:"avatarHue"))
        let presets=Self.presets(.standard)
        result.append(.init("avatar.preset","Dot形象预设","",choices:Dictionary(uniqueKeysWithValues:presets.map{($0.label,$0.id)}),kind:"avatarPreset"))
        let featureChoices=NexusFeatureHub.Tool.allCases.reduce(into:[String:String]()){$0[$1.title]=$1.rawValue}
        result.append(.init("nexus.toolOrder","功能中心排序","",choices:featureChoices,kind:"toolOrder"))
        result.append(.init("nexus.favoriteTools","功能中心收藏","",choices:featureChoices,kind:"toolFavorites"))
        #if canImport(AVFoundation)
        result.append(.init("nexus.voice.local.rate","本机朗读语速",String(Double(AVSpeechUtteranceDefaultSpeechRate)),kind:"number",range:Double(AVSpeechUtteranceMinimumSpeechRate)...Double(AVSpeechUtteranceMaximumSpeechRate)))
        var voices=["系统默认":""]
        for voice in AVSpeechSynthesisVoice.speechVoices() where voice.language.lowercased().hasPrefix("zh") {
            voices[voice.name+" · "+voice.identifier]=voice.identifier
        }
        result.append(.init("nexus.voice.local.id","本机朗读音色","",choices:voices,kind:"string"))
        #endif
        return result
    }
    struct Edit:Codable,Equatable {let key:String;let value:String}
    struct Proposal:Decodable {let nexus_settings_proposal:[Edit]}
    struct Change:Identifiable {let field:Field;let before:String;let after:String;var fingerprint:Data?=nil;var id:String{field.id}}
    static func field(_ key:String)->Field? {fields.first{$0.id==key || $0.label==key}}
    static func plan(_ edits:[Edit],defaults:UserDefaults)->[Change]? {
        guard !edits.isEmpty,edits.count<=8 else{return nil}
        var changes:[Change]=[]
        for item in edits {
            guard let f=field(item.key),let v=f.normalized(item.value),!changes.contains(where:{$0.field.id==f.id}) else{return nil}
            var target=v
            if f.kind=="toolOrder" {
                let existing=f.current(defaults).split(separator:",").map(String.init)
                let ordered=target.split(separator:",").map(String.init)
                let remainder=existing+NexusFeatureHub.Tool.allCases.map(\.rawValue)
                var seen=Set<String>()
                target=(ordered+remainder).filter{f.choices.values.contains($0) && seen.insert($0).inserted}.joined(separator:",")
            }
            let fingerprint=f.kind.hasPrefix("avatar") ? (defaults.data(forKey:"dot.face") ?? Data()):nil
            changes.append(Change(field:f,before:f.current(defaults),after:target,fingerprint:fingerprint))
        }
        if changes.contains(where:{$0.field.kind=="avatarPreset"}) && changes.filter({$0.field.kind.hasPrefix("avatar")}).count>1 {return nil}
        // These mutually related settings must have an unambiguous final state.
        if changes.contains(where:{$0.id=="accentIndex"}) {
            guard !changes.contains(where:{$0.id=="nexus.customAccentHex"}),let f=field("nexus.customAccentHex") else{return nil}
            changes.append(Change(field:f,before:f.current(defaults),after:""))
        }
        if changes.contains(where:{$0.id=="accentIndex" || $0.id=="nexus.customAccentHex"}) {
            if let existing=changes.first(where:{$0.id=="nexus.theme.followDot"}){guard existing.after=="false" else{return nil}}
            else if let f=field("nexus.theme.followDot"){changes.append(Change(field:f,before:f.current(defaults),after:"false"))}
            else{return nil}
        }
        return changes
    }
    /// User-confirmed CAS; validates whole batch before writing. Reads actual preferences back.
    static func apply(_ changes:[Change],defaults:UserDefaults = .standard)->String? {
        guard !changes.isEmpty,changes.allSatisfy({ $0.field.current(defaults)==$0.before && $0.field.normalized($0.after)==$0.after && ($0.fingerprint==nil || $0.fingerprint==(defaults.data(forKey:"dot.face") ?? Data()))}) else{return nil}
        for change in changes {
            change.field.write(change.after,defaults:defaults)
        }
        guard changes.allSatisfy({$0.field.normalized($0.field.current(defaults))==$0.field.normalized($0.after)}) else{return nil}
        return changes.map{"\($0.field.label)：\($0.field.display($0.field.current(defaults)))（已从实际设置读回）"}.joined(separator:"\n")
    }
    static func direct(_ command:String,defaults:UserDefaults = .standard)->String? {
        if ["查看设置","查看所有设置","列出设置"].contains(command){return discovery(defaults:defaults)}
        for prefix in ["查看","读取","查询"] where command.hasPrefix(prefix) {
            if let f=field(String(command.dropFirst(prefix.count)).trimmingCharacters(in:.whitespaces)) {
                return f.label+"："+f.display(f.current(defaults))+"（当前实际设置）"
            }
        }
        if let natural=naturalEdit(command),let changes=plan([natural],defaults:defaults) {
            return apply(changes,defaults:defaults) ?? "设置已变化或读取回执不符，未确认成功。"
        }
        guard command.hasPrefix("设置 ") else{return nil}
        let remainder=command.dropFirst(3).trimmingCharacters(in:.whitespaces)
        let components=remainder.split(separator:" ",maxSplits:1,omittingEmptySubsequences:true)
        guard components.count==2,let changes=plan([Edit(key:String(components[0]),value:String(components[1]))],defaults:defaults) else {
            return "这个设置或目标值未在可自动设置范围。请输入「查看设置」，或在「Dot 设置助手」让 Dot 生成提案；未更改设置。"
        }
        return apply(changes,defaults:defaults) ?? "设置已变化或读取回执不符，未确认成功。"
    }
    static func naturalEdit(_ raw:String)->Edit? {
        var text=raw.trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"。！!")))
            .replacingOccurrences(of:" ",with:"")
        for prefix in ["请帮我","麻烦你","帮我","请你","请","给我","你","我想"] where text.hasPrefix(prefix){text=String(text.dropFirst(prefix.count));break}
        if text.hasPrefix("把") || text.hasPrefix("将"){text=String(text.dropFirst())}
        guard ["设置为","改成","调成","换成","设为","改为","调整为","打开","开启","关闭","禁用"].contains(where:{text.contains($0)}) else{return nil}
        for f in fields {
            let name=f.label.replacingOccurrences(of:" ",with:"")
            for verb in ["设置为","改成","调成","换成","设为","改为","调整为"] where text.hasPrefix(name+verb){
                let value=String(text.dropFirst(name.count+verb.count))
                if f.normalized(value) != nil{return Edit(key:f.id,value:value)}
            }
            if f.kind=="bool" {
                for (verb,value) in [("打开","开启"),("开启","开启"),("关闭","关闭"),("禁用","关闭")] where text==verb+name {
                    return Edit(key:f.id,value:value)
                }
            }
        }
        return nil
    }
    static func proposalIntent(_ text:String)->String? {
        for prefix in ["/设置 ","让Dot设置：","让 Dot 设置："] where text.hasPrefix(prefix) {
            let value=String(text.dropFirst(prefix.count)).trimmingCharacters(in:.whitespacesAndNewlines)
            if !value.isEmpty {return String(value.prefix(2000))}
        }
        // Natural owner requests: only clearly local app settings and explicit intent;
        // questions, quoted/example text, reports and ordinary chats remain ordinary.
        if text.contains("？") || text.contains("?") || ["怎么","如何","是不是","能不能","可以吗","举例","他说","如果","不要修改","别改"].contains(where:{text.contains($0)}) {return nil}
        let action=["设置","改成","调成","调大","调小","调高","调低","换成","改为","弄成","打开","开启","关闭","切换","排序","收藏","设为","调整","免打扰"]
        guard action.contains(where:{text.contains($0)}) else{return nil}
        let subjects=fields.map(\.label)+["天枢","APP","App","应用设置","深色","浅色","暗色","亮色","毛玻璃","主题","字体","行距","语速","音色","音调","Dot形象","星核","免打扰","通知优先级","功能中心","底部导航"]
        guard subjects.contains(where:{text.localizedCaseInsensitiveContains($0)}) else{return nil}
        let request=["你","麻烦","帮我","给我","请","把","将","我想","设置","打开","开启","关闭","切换","调大","调小","改","换"]
        guard request.contains(where:{text.hasPrefix($0)}) else{return nil}
        return String(text.prefix(2000))
    }
    static func discovery(defaults:UserDefaults = .standard)->String {
        fields.map{"\($0.label)：\($0.display($0.current(defaults)))"}.joined(separator:"\n")
    }
    static func schema(defaults:UserDefaults = .standard)->String {
        let rows:[[String:Any]]=fields.map{f in
            var row:[String:Any]=["key":f.id,"label":f.label,"type":f.kind,"current":f.normalized(f.current(defaults)) ?? "未确认","choices":f.choices]
            if let range=f.range{row["min"]=range.lowerBound;row["max"]=range.upperBound}
            return row
        }
        guard let data=try? JSONSerialization.data(withJSONObject:rows,options:[.sortedKeys]),let result=String(data:data,encoding:.utf8) else{return "[]"}
        return result
    }
    static let manual:[(String,String)]=[
        ("服务器与账号","设置 → 服务器 / 账号；需原站登录、网络与身份验证，不可自动改服务器或凭据"),
        ("Face ID、系统权限与聊天隐私","设置 → 安全与隐私；需系统和用户本人确认，Dot 不得改变权限或解锁"),
        ("记忆、资料、共享权限","设置 → 能力注册表及我的共享记忆；单次共享、删除、扩大权限需明确授权"),
        ("GitHub、技能、连接器、DSH 节点","设置 → GitHub / 技能与连接器 / 其他 DSH 节点；外部授权和钥匙禁止从模型文本传入"),
        ("语音供应商、云音色及独立角色设置","设置 → 语音与朗读；收费服务需要单独选择、验证；本机音调/语速/可用中文音色可由 Dot 修改"),
        ("Dot 名称、服装与自定义资产","设置 → Dot 形象与名称；Dot 可设置已实现的样式、配色和已存预设，复杂自定义模型及身份文本仍需专用编辑器"),
        ("系统通知授权","设置 → 免打扰与通知优先级；Dot 可调整服务器策略，系统通知权限仍由本人/OS管理"),
        ("图片供应商、费用上限","功能中心 → 图像工作台；供应商凭据及预算不可自动更改。Dot 可改默认尺寸、画质、张数，并不自动生成图像"),
        ("模型路由、预算和推理","模型选择及费用观察页面；付费及外部发送不经此本机设置工具执行"),
        ("项目置顶/归档、会话置顶、历史与文档","工程、任务和资料空间各自页面；属于范围化或复合记录，不是全局标量设置。功能中心收藏与排序可由 Dot 调整")
    ]
}


/// Existing server-side notification policy. CAS is mandatory for Dot writes;
/// legacy servers remain read-only until upgraded.
struct NexusDotNotificationPolicy:Codable,Equatable {
    var enabled:Bool
    var timezone:String
    var start:String
    var end:String
    var minimum_priority:String
    var exceptions:[String]
    var error:String?
    var compare_and_swap:Bool?
    var values:[String:Any] {["enabled":enabled,"timezone":timezone,"start":start,"end":end,"minimum_priority":minimum_priority,"exceptions":exceptions.sorted()]}
    var fields:[String:String] {["notification.enabled":enabled ? "true":"false","notification.timezone":timezone,"notification.start":start,"notification.end":end,"notification.priority":minimum_priority,"notification.exceptions":exceptions.sorted().joined(separator:",")]}
    static let exceptionNames:Set<String> = ["approval","question","error","alert","failed","incident","completed","info","success","warning","task"]
    static let labels=["notification.enabled":"免打扰","notification.timezone":"免打扰时区","notification.start":"开始时间","notification.end":"结束时间","notification.priority":"最低提醒优先级","notification.exceptions":"通知例外"]
    static func wanted(_ text:String)->Bool{["免打扰","通知","提醒优先级"].contains(where:{text.contains($0)})}
    var valid:Bool { TimeZone(identifier:timezone) != nil &&
        [start,end].allSatisfy{$0.range(of:"^(?:[01][0-9]|2[0-3]):[0-5][0-9]$",options:.regularExpression) != nil} &&
        (!enabled || start != end) && ["low","normal","high","critical"].contains(minimum_priority) && Set(exceptions).isSubset(of:Self.exceptionNames) }
    func proposal(_ edits:[NexusDotSettings.Edit])->NexusDotNotificationPolicy?{
        guard compare_and_swap==true,error==nil,!edits.isEmpty,edits.count<=6,Set(edits.map(\.key)).count==edits.count else{return nil}
        var next=self
        for edit in edits {
            switch edit.key {
            case "notification.enabled":
                guard ["true","false"].contains(edit.value) else{return nil};next.enabled=edit.value=="true"
            case "notification.timezone":next.timezone=edit.value
            case "notification.start":next.start=edit.value
            case "notification.end":next.end=edit.value
            case "notification.priority":next.minimum_priority=edit.value
            case "notification.exceptions":
                let values=edit.value.split(separator:",").map(String.init)
                guard Set(values).count==values.count else{return nil};next.exceptions=values.sorted()
            default:return nil
            }
        }
        return next.valid ? next:nil
    }
    var schema:String {
        let info:[String:Any]=["current":fields,"allowed":["notification.enabled":"true,false","notification.timezone":"IANA timezone","notification.start":"HH:mm","notification.end":"HH:mm","notification.priority":"low,normal,high,critical","notification.exceptions":Self.exceptionNames.sorted().joined(separator:",")]]
        guard let data=try? JSONSerialization.data(withJSONObject:info,options:[.sortedKeys]),let value=String(data:data,encoding:.utf8) else{return "{}"}
        return value
    }
    func changes(to next:Self)->[String] {
        Self.labels.keys.sorted().compactMap{key in
            guard let old=fields[key],let new=next.fields[key],old != new else{return nil}
            return (Self.labels[key] ?? key)+"："+old+" → "+new
        }
    }
}
struct NexusDotNotificationProposal {
    let before:NexusDotNotificationPolicy
    let after:NexusDotNotificationPolicy
    var descriptions:[String]{before.changes(to:after)}
}

@MainActor final class NexusDotSettingsInbox:ObservableObject {
    static let shared=NexusDotSettingsInbox()
    @Published var pending:[NexusDotSettings.Change]=[]
    @Published var notice:String?
    @Published private(set) var notification:NexusDotNotificationProposal?
    @Published private(set) var applying=false
    var hasPending:Bool{!pending.isEmpty || notification != nil}
    private var fence:String?
    private var issued=Date.distantPast
    func bind(_ model:AppModel)->String? {
        guard model.authenticated,!model.locked,let login=model.cookie else{return nil}
        return SHA256.hash(data:Data((model.serverURL+"\n"+login+"\n"+(model.dotSessionId ?? "")).utf8)).map{String(format:"%02x",$0)}.joined()
    }
    func discard(){pending=[];notification=nil;fence=nil;notice=nil}
    func receive(_ raw:String,model:AppModel,notificationPolicy:NexusDotNotificationPolicy?=nil){
        discard()
        guard let identity=bind(model),raw.utf8.count<16000,
              let data=raw.data(using:.utf8),
              let rawObject=try? JSONSerialization.jsonObject(with:data),
              let object=rawObject as? [String:Any],
              Set(object.keys)==["nexus_settings_proposal"],
              let proposal=try? JSONDecoder().decode(NexusDotSettings.Proposal.self,from:data) else {
            notice="Dot 没有返回有效设置提案，未修改任何设置。";return
        }
        if proposal.nexus_settings_proposal.contains(where:{$0.key.hasPrefix("notification.")}) {
            guard let base=notificationPolicy,let next=base.proposal(proposal.nexus_settings_proposal),!base.changes(to:next).isEmpty else {
                notice="服务器策略未读取、参数无效或没有变化；未修改。请重新请求。";return
            }
            notification=NexusDotNotificationProposal(before:base,after:next)
        } else {
            guard let changes=NexusDotSettings.plan(proposal.nexus_settings_proposal,defaults:.standard) else {
                notice="存在未登记或无效的设置，未修改任何设置。";return
            }
            pending=changes
        }
        fence=identity;issued=Date()
        notice="设置提案已准备好；请核对并确认。"
    }
    func approve(_ model:AppModel) async {
        guard !applying else{return}
        guard fence != nil,fence==bind(model),(0...900).contains(Date().timeIntervalSince(issued)) else {
            discard();notice="登录身份或授权时间发生变化，请重新请求。";return
        }
        if let proposal=notification,let origin=fence {
            applying=true
            defer {applying=false}
            var payload=proposal.after.values
            payload["expected_policy"]=proposal.before.values
            let client=model.client
            do {
                let saved=try await client.decode(NexusDotNotificationPolicy.self,path:"api/nexus/notification-policy",method:"PUT",body:model.jsonBody(payload))
                guard origin==bind(model),fence==origin else{return}
                guard saved.compare_and_swap==true,saved.error==nil,
                      saved.fields==proposal.after.fields else{discard();notice="服务器未确认策略，未报告成功。请重新读取。";return}
                let readback=try await client.decode(NexusDotNotificationPolicy.self,path:"api/nexus/notification-policy")
                guard origin==bind(model),fence==origin else{return}
                discard()
                guard readback.error==nil,readback.fields==proposal.after.fields else{notice="已请求保存，但策略读回不同；请重新查看。";return}
                notice="通知策略已保存并实际读回："+proposal.descriptions.joined(separator:"；")
                await model.refreshNotifications()
            } catch {
                guard origin==bind(model),fence==origin else{return}
                discard()
                notice="通知策略未确认保存（可能已有其他修改或连接失败）；请重新读取。"
            }
            return
        }
        let result=NexusDotSettings.apply(pending)
        discard();notice=result ?? "现有设置发生变化或未读取到目标值，未确认成功，请重新查看。"
    }
}

/// The user explicitly enters this local settings interface. The model can propose, not
/// authorize, a change; it is never permitted to execute arbitrary assistant text.
struct NexusDotSettingsView:View {
    @ObservedObject var model:AppModel
    @ObservedObject private var inbox=NexusDotSettingsInbox.shared
    @State private var goal=""
    @State private var refresh=UUID()
    @State private var confirming=false
    var body:some View {
        List {
            Section("让 Dot 设置") {
                TextField("例如：把界面换成深色，正文调大",text:$goal,axis:.vertical)
                Button("生成设置提案") {
                    let request=goal.trimmingCharacters(in:.whitespacesAndNewlines);goal=""
                    inbox.discard()
                    Task{await model.sendDot("/设置 "+request,consumeComposer:false)}
                }.disabled(goal.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !model.authenticated || model.locked || model.dotStreaming || model.dotPreparing)
                if let notice=inbox.notice {Text(notice).font(.footnote)}
                if inbox.hasPending {
                    ForEach(inbox.pending){c in
                        VStack(alignment:.leading){Text(c.field.label);Text(c.field.display(c.before)+" → "+c.field.display(c.after)).font(.caption)}
                    }
                    if let remote=inbox.notification {ForEach(remote.descriptions,id:\.self){Text($0).font(.caption)}}
                    Button("确认应用提案"){confirming=true}.disabled(inbox.applying)
                    Button("拒绝提案",role:.destructive){inbox.discard()}
                }
                Text("提案只针对设备设置，必须确认后修改。图像默认画质和张数可能影响之后的费用，但本工具不会生成图像。直接在 Dot 聊天说「把外观改成深色」可执行明确的一次性指令；复杂目标在聊天内确认。").font(.caption).foregroundStyle(.secondary)
            }
            Section("可直接读写 · 与手动界面同一设置") {
                ForEach(NexusDotSettings.fields){field in
                    HStack {Text(field.label);Spacer();Text(field.display(field.current(.standard))).foregroundStyle(.secondary)}.id(field.id+refresh.uuidString)
                }
                Button("重新读取实际设置"){refresh=UUID()}
            }
            Section("专用入口 · 暂未授权自动改动") {
                ForEach(NexusDotSettings.manual.indices,id:\.self){i in
                    VStack(alignment:.leading){Text(NexusDotSettings.manual[i].0);Text(NexusDotSettings.manual[i].1).font(.caption).foregroundStyle(.secondary)}
                }
            }
        }.navigationTitle("Dot 设置助手")
         .confirmationDialog("应用上述设置？",isPresented:$confirming,titleVisibility:.visible) {
            Button("确认"){Task{await inbox.approve(model);refresh=UUID()}}
            Button("取消",role:.cancel){}
         }
    }
}


struct NexusDotSettingsChatCard:View {
    @ObservedObject var model:AppModel
    @ObservedObject private var inbox=NexusDotSettingsInbox.shared
    var body:some View {
        if model.authenticated && !model.locked && (inbox.hasPending || inbox.notice != nil) {
            VStack(alignment:.leading,spacing:8){
                HStack {
                    Label("Dot 设置",systemImage:"slider.horizontal.3").font(.headline)
                    Spacer()
                    Button{inbox.discard()}label:{Image(systemName:"xmark").frame(width:32,height:32)}.buttonStyle(.plain)
                        .accessibilityLabel("关闭设置回执")
                }
                if let notice=inbox.notice {Text(notice).font(.caption).foregroundStyle(.secondary)}
                if !inbox.pending.isEmpty {
                    ForEach(inbox.pending){change in
                        Text(change.field.label+"："+change.field.display(change.before)+" → "+change.field.display(change.after))
                            .font(.subheadline)
                    }
                    if let remote=inbox.notification {ForEach(remote.descriptions,id:\.self){Text($0).font(.subheadline)}}
                    HStack {
                        Button("确认应用设置"){Task{await inbox.approve(model)}}.buttonStyle(.borderedProminent).disabled(inbox.applying)
                        Button("取消设置",role:.cancel){inbox.discard()}.buttonStyle(.bordered)
                    }
                    Text("也可直接回复「确认设置」或「取消设置」。").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(12).nexusGlass(radius:18).padding(.horizontal,12)
        }
    }
}
