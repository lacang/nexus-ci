import SwiftUI
import CryptoKit

/// This organizer lives on this device. Never interpret it as the project's server status.
@MainActor final class NexusProjectShelf:ObservableObject {
    static let shared=NexusProjectShelf()
    struct Entry:Codable,Equatable {
        var pinned=false
        var archived=false
        var symbol:String?
        var empty:Bool { !pinned && !archived && symbol==nil }
    }
    static let symbols:[(glyph:String,name:String)]=[
        ("folder","文件夹"),("hammer","工具"),("cpu","芯片"),("chevron.left.forwardslash.chevron.right","代码"),
        ("waveform","声音"),("photo","图像"),("sparkles","灵感"),("book","书籍"),("network","网络"),("chart.bar","数据"),
        ("circle.grid.2x2.fill","控制中心"),("checklist","巡检"),("archivebox","档案"),("terminal","工作台"),
        ("person.2","人物"),("lock.shield","隐私"),("bubble.left","讨论"),("checkmark.shield","验证"),("arrow.clockwise","迭代")
    ]

    // Presentation choices for exact IDs in the supplied project catalog;
    // not a server classification, capability claim or remote project field.
    static func defaultSymbol(project:String)->String {
        let digest = SHA256.hash(data: Data(project.lowercased().utf8)).map { String(format: "%02x", $0) }.joined()
        switch digest {
        case "f5cfcb570b7edac2ed16e1a025d50155d6148de7397f4068790cdfc142300070":return "circle.grid.2x2.fill"
        case "aea5cfdf69ddda90daba47baa329e321c33a30509fe86bea563cb524ecb70755":return "book"
        case "0c1cbd0a56891aa596c0b4fc3aa444ef9841d045a753c702e1b8b6205254ce3e":return "sparkles"
        case "82b1ce5ac1b9f99f11ba6ab7a108cf6d0fe8d87fd8610c0ee0854ddf410077dd":return "checklist"
        case "9eed7f63983b7254ab31ca1e1a6778e82e07b500bab0b9587385479f34699574":return "archivebox"
        case "82f2dd9fb0bafaa1bf74cb312a752c5761b0cf3a0578b764a6e09dd315142a03":return "terminal"
        case "98c5bae5ca665d868020d1d85533febc9ebfca928528e956c26191b771096088":return "chart.bar"
        case "03e453b9d90487d3b613decf5db9928782ffbf3f1833e6e6fe0272907f11b9ca":return "person.2"
        case "e4ea7bfd1c3f9df9effa218932541d64e757cd7ee6c1dd78e1d2de9a4a64f723":return "lock.shield"
        case "33801db5848cbcacfa9c19ac24902b06f148c7ae8e8017cd32b3680d3c93a139":return "cpu"
        case "f1920b8bd7f08960eebdcb4eaeb5dd3c46e308f9438e4b92885289c3bda5214a":return "bubble.left"
        case "f025eaf99d9660f9f58023edc063b97411d01e5b64451ef6753487d56a8c4ed5":return "checkmark.shield"
        case "ab4e9ce1655f577baf9b726448015208350acddeb5627315f42ac056dc709260":return "arrow.clockwise"
        case "65d906f4c511d149b6ec8fb487bd3a9a789dec87eee1e036d3e5e9d38e73a864":return "photo"
        default:return "folder"
        }
    }
    static func resolvedSymbol(project:String,customSymbol:String?)->String {
        if let customSymbol,Self.symbols.contains(where:{$0.glyph==customSymbol}) {return customSymbol}
        return defaultSymbol(project:project)
    }
    private let defaults:UserDefaults
    private static let storage="nexus.projectShelf.local.v1"
    @Published private var records:[String:Entry]
    init(defaults:UserDefaults = .standard) {
        self.defaults=defaults
        self.records=defaults.data(forKey:Self.storage).flatMap {try? JSONDecoder().decode([String:Entry].self,from:$0)} ?? [:]
    }
    func key(server:String, project:String)->String? {
        NexusChatPrivacyKey.make(server:server,scope:"project:shelf",session:project)
    }
    func entry(_ key:String?)->Entry {key.flatMap{records[$0]} ?? Entry()}
    private func change(_ key:String?, _ update:(inout Entry)->Void) {
        guard let key else {return}
        var next=records, e=next[key] ?? Entry()
        update(&e)
        if e.empty {next.removeValue(forKey:key)} else {next[key]=e}
        guard next != records,let data=try? JSONEncoder().encode(next) else {return}
        defaults.set(data,forKey:Self.storage); records=next
    }
    func setPinned(_ yes:Bool,key:String?) {change(key){if !$0.archived {$0.pinned=yes}}}
    func setArchived(_ yes:Bool,key:String?) {change(key){$0.archived=yes;if yes {$0.pinned=false}}}
    func setSymbol(_ s:String?,key:String?) {
        guard s==nil || Self.symbols.contains(where:{$0.glyph==s}) else {return}
        change(key){$0.symbol=s}
    }
}

struct NexusProjectShelfActions:View {
    @ObservedObject var model:AppModel
    @ObservedObject var shelf:NexusProjectShelf
    let project:String
    let server:String
    let login:String?
    private var key:String? {shelf.key(server:server,project:project)}
    private var allowed:Bool {
        model.authenticated && !model.locked && login != nil && model.cookie==login && model.serverURL==server && key != nil
    }
    var body:some View {
        let e=shelf.entry(key)
        Group {
            if !e.archived {
                Button { if allowed {shelf.setPinned(!e.pinned,key:key)} } label:{Label(e.pinned ? "取消本机置顶" : "在本机置顶",systemImage:e.pinned ? "pin.slash" : "pin")}
            }
            Menu {
                ForEach(NexusProjectShelf.symbols.indices,id:\.self) { i in
                    let choice=NexusProjectShelf.symbols[i]
                    Button {if allowed {shelf.setSymbol(choice.glyph,key:key)}} label:{
                        Label(choice.name,systemImage:e.symbol==choice.glyph ? "checkmark" : choice.glyph)
                    }
                }
                Button {if allowed {shelf.setSymbol(nil,key:key)}} label:{
                    Label("使用默认图标",systemImage:e.symbol==nil ? "checkmark" : NexusProjectShelf.defaultSymbol(project:project))
                }.disabled(e.symbol==nil)
            } label:{Label("本机工程图标",systemImage:"square.grid.2x2")}
            Button {if allowed {shelf.setArchived(!e.archived,key:key)}} label:{
                Label(e.archived ? "从本机归档恢复" : "移入本机归档",systemImage:e.archived ? "arrow.uturn.backward":"archivebox")
            }
        }.disabled(!allowed)
    }
}
