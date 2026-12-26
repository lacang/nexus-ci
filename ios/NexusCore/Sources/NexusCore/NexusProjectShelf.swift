import SwiftUI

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
        ("waveform","声音"),("photo","图像"),("sparkles","灵感"),("book","书籍"),("network","网络"),("chart.bar","数据")
    ]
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
                Button("使用默认图标") {if allowed {shelf.setSymbol(nil,key:key)}}.disabled(e.symbol==nil)
            } label:{Label("本机工程图标",systemImage:"square.grid.2x2")}
            Button {if allowed {shelf.setArchived(!e.archived,key:key)}} label:{
                Label(e.archived ? "从本机归档恢复" : "移入本机归档",systemImage:e.archived ? "arrow.uturn.backward":"archivebox")
            }
        }.disabled(!allowed)
    }
}
