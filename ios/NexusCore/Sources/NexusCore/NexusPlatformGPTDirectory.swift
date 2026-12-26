import Foundation
import SwiftUI

/// Stores user-entered names and opaque external GPT IDs only. No cookie, pasted query,
/// assistant instructions, default grant, fetched metadata, model run, or chat history.
struct NexusPlatformGPTBookmark:Identifiable,Codable,Equatable {
    let id:String
    var name:String
    var destination:URL? {Self.validID(id) ? URL(string:"https://chatgpt.com/g/g-"+id):nil}
    static func validID(_ id:String)->Bool {
        (6...80).contains(id.utf8.count) && id.utf8.allSatisfy{(48...57).contains($0)||(65...90).contains($0)||(97...122).contains($0)}
    }
    static func from(name:String,link:String)->Self? {
        let label=name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !label.isEmpty,label.count<=80,!label.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0)}),
              link.utf8.count<=1000,let c=URLComponents(string:link),
              c.scheme?.lowercased()=="https",c.host?.lowercased()=="chatgpt.com",c.port==nil,c.user==nil,c.password==nil,
              c.query==nil,c.fragment==nil else{return nil}
        let p=c.percentEncodedPath, prefix="/g/g-"
        guard p.hasPrefix(prefix) else{return nil}
        let tail=p.dropFirst(prefix.count)
        guard !tail.contains("/"),!tail.contains("\\"),!tail.contains("%") else{return nil}
        let parts=tail.split(separator:"-",maxSplits:1,omittingEmptySubsequences:false)
        guard let first=parts.first,validID(String(first)) else{return nil}
        if parts.count==2 && (parts[1].isEmpty || parts[1].utf8.contains(where:{ !((48...57).contains($0)||(65...90).contains($0)||(97...122).contains($0)||$0==45) })) {return nil}
        return Self(id:String(first),name:label)
    }
}

enum NexusPlatformGPTStore {
    private static let lock=NSLock()
    private static func url()throws->URL{
        try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            .appendingPathComponent("NexusExternalGPTBookmarks.v1.json")
    }
    private static func entries(_ path:URL)throws->[NexusPlatformGPTBookmark]{
        guard FileManager.default.fileExists(atPath:path.path) else{return []}
        let meta=try path.resourceValues(forKeys:[.isSymbolicLinkKey,.fileSizeKey,.isRegularFileKey])
        guard meta.isSymbolicLink != true,meta.isRegularFile==true,(meta.fileSize ?? Int.max)<=128*1024 else{throw CocoaError(.fileReadCorruptFile)}
        let bytes=try Data(contentsOf:path)
        guard bytes.count<=128*1024 else{throw CocoaError(.fileReadCorruptFile)}
        let rows=try JSONDecoder().decode([NexusPlatformGPTBookmark].self,from:bytes)
        guard rows.count<=100,Set(rows.map(\.id)).count==rows.count,
              rows.allSatisfy({r in guard let url=r.destination else{return false};return NexusPlatformGPTBookmark.from(name:r.name,link:url.absoluteString)==r}) else{throw CocoaError(.fileReadCorruptFile)}
        return rows
    }
    static func read(at fixtureURL:URL?=nil)throws->[NexusPlatformGPTBookmark]{
        lock.lock();defer{lock.unlock()};return try entries(fixtureURL ?? url())
    }
    static func change(expected:NexusPlatformGPTBookmark?,value:NexusPlatformGPTBookmark?,at fixtureURL:URL?=nil)throws->[NexusPlatformGPTBookmark]{
        lock.lock();defer{lock.unlock()}
        guard let id=expected?.id ?? value?.id else{throw CocoaError(.fileWriteUnknown)}
        var path=try fixtureURL ?? url();var rows=try entries(path)
        guard rows.first(where:{$0.id==id})==expected else{throw CocoaError(.fileWriteFileExists)}
        if let value {
            guard value.id==id,let dest=value.destination,NexusPlatformGPTBookmark.from(name:value.name,link:dest.absoluteString)==value else{throw CocoaError(.fileWriteUnknown)}
            if let i=rows.firstIndex(where:{$0.id==id}){rows[i]=value}else{rows.append(value)}
        }else{rows.removeAll{$0.id==id}}
        guard rows.count<=100 else{throw CocoaError(.fileWriteOutOfSpace)}
        let data=try JSONEncoder().encode(rows)
        #if os(iOS)
        try data.write(to:path,options:[.atomic,.completeFileProtection])
        #else
        try data.write(to:path,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:path.path)
        #endif
        var attrs=URLResourceValues();attrs.isExcludedFromBackup=true;try? path.setResourceValues(attrs)
        return rows
    }
}
struct NexusPlatformGPTDirectory:View{
    @Environment(\.openURL) private var openURL
    @State private var rows:[NexusPlatformGPTBookmark]=[]
    @State private var query=""
    @State private var message:String?
    @State private var presenting=false
    @State private var link=""
    @State private var name=""
    @State private var editing:NexusPlatformGPTBookmark?
    @State private var opening:NexusPlatformGPTBookmark?
    @State private var removing:NexusPlatformGPTBookmark?
    var body:some View{
        List{
            Text("来源：你保存的 ChatGPT 平台链接。运行在外部平台，由对方账号决定权限。天枢不导入或运行这些 GPT，也不会附带你的对话、文件、密钥或共享授权。").font(.footnote)
            if let message{Text(message).foregroundStyle(.secondary)}
            Button("保存一个 GPT 链接"){editing=nil;name="";link="";presenting=true}
            ForEach(rows.filter{query.isEmpty || ($0.name+" "+$0.id).localizedCaseInsensitiveContains(query)}){item in
                Button{opening=item}label:{
                    VStack(alignment:.leading){Text(item.name);Text("ChatGPT 平台 · 仅外部打开").font(.caption)}
                }.swipeActions{
                    Button("移除",role:.destructive){removing=item}
                    Button("改名"){editing=item;name=item.name;link=item.destination?.absoluteString ?? "";presenting=true}
                }
            }
        }.navigationTitle("外部平台 GPT").searchable(text:$query,prompt:"搜已保存的平台链接")
        .onAppear{reload()}
        .sheet(isPresented:$presenting){
            NavigationStack{Form{
                TextField("显示名",text:$name)
                if editing==nil{TextField("https://chatgpt.com/g/g-…",text:$link).autocorrectionDisabled()}else{Text(link).font(.caption)}
                Text("仅接受官方 GPT 页面。不要粘贴登录链接、查询参数或共享对话地址。保留标识符，不保存跟踪参数。").font(.footnote)
                if let message{Text(message).foregroundStyle(.secondary)}
                Button("保存到本机"){
                    guard let item=NexusPlatformGPTBookmark.from(name:name,link:link.trimmingCharacters(in:.whitespacesAndNewlines)) else{message="请输入名称及有效的 ChatGPT GPT 链接。";return}
                    if change(editing,item){presenting=false}
                }
            }.navigationTitle("平台链接").toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){presenting=false}}}}
        }
        .confirmationDialog("在 ChatGPT 打开此 GPT？",isPresented:Binding(get:{opening != nil},set:{if !$0{opening=nil}}),presenting:opening){item in
            Button("打开 chatgpt.com"){if let dest=item.destination{openURL(dest){accepted in if !accepted{message="未能打开外部平台。"}}}}
            Button("取消",role:.cancel){}
        }message:{item in Text(item.name+"：只打开平台地址，不会从天枢发送对话或共享内容。")}
        .confirmationDialog("移除此平台链接？",isPresented:Binding(get:{removing != nil},set:{if !$0{removing=nil}}),presenting:removing){item in
            Button("移除本机链接",role:.destructive){_ = change(item,nil)}
            Button("取消",role:.cancel){}
        }
    }
    private func reload(){do{rows=try NexusPlatformGPTStore.read();message=nil}catch{message="本机目录读取失败，未覆盖已有配置。"}}
    private func change(_ old:NexusPlatformGPTBookmark?,_ new:NexusPlatformGPTBookmark?)->Bool{
        do{rows=try NexusPlatformGPTStore.change(expected:old,value:new);message=nil;return true}
        catch{if let latest=try? NexusPlatformGPTStore.read(){rows=latest};message="未保存：链接重复、已被更改，或目录不可写。";return false}
    }
}
