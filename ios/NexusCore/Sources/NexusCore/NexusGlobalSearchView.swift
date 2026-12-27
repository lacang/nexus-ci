import SwiftUI

/// Search routes are tied to the authenticated owner and originating server.
struct NexusGlobalSearchTarget:Equatable {
    let agent:String
    let session:String
    let messageID:String?
    let server:String
    let owner:String?
}
@MainActor final class NexusGlobalSearchNavigation:ObservableObject {
    static let shared=NexusGlobalSearchNavigation()
    @Published var presented=false
    @Published var target:NexusGlobalSearchTarget?
    func quickAnchor(server:String,owner:String?,thread:UUID)->UUID? {
        guard let target,target.server==server,target.owner==owner,
              ["short","quick"].contains(target.agent),
              UUID(uuidString:target.session)==thread,let id=target.messageID else{return nil}
        return UUID(uuidString:id)
    }
}
private struct NexusGlobalSearchHit:Decodable,Hashable {
    let kind:String
    let title:String
    let snippet:String?
    let agent:String?
    let session_id:String?
    let message_id:String?
    let project_id:String?
    let task_id:String?
    let timestamp_ms:Int?
}
private struct NexusGlobalSearchCoverage:Decodable,Hashable {
    let source:String
    let state:String
    let detail:String?
    let next_session_offset:Int?
}
private struct NexusGlobalSearchReply:Decodable {
    let results:[NexusGlobalSearchHit]
    let coverage:[NexusGlobalSearchCoverage]
    let fetched_at:Int?
}
private struct NexusSearchArchiveManifest:Decodable {let revision:Int}
struct NexusGlobalSearchView: View {
    @ObservedObject var model:AppModel
    @ObservedObject private var privacy=NexusChatPrivacy.shared
    @ObservedObject private var navigation=NexusGlobalSearchNavigation.shared
    @Environment(\.scenePhase) private var scene
    @State private var query=""
    @State private var scope="all"
    @State private var serverHits:[NexusGlobalSearchHit]=[]
    @State private var coverage:[NexusGlobalSearchCoverage]=[]
    @State private var loading=false
    @State private var opening=false
    @State private var error:String?
    @State private var request=UUID()
    @State private var searched=""
    @ObservedObject private var quickStore:QuickStore
    init(model:AppModel){self.model=model;self.quickStore=model.quickStore}
    private var identity:String {model.serverURL+"|"+(model.cookie ?? "")+"|"+String(privacy.policy.epoch)+"|"+String(scene == .active && model.authenticated && !model.locked)}
    private var allowed:Bool {scene == .active && model.authenticated && !model.locked}
    private let filters=[("all","全部"),("short","短会话"),("hermes","Hermes"),("dsh","云端 DSH"),("dsh-mac","Mac DSH"),("codex","Codex"),("projects","工程")]
    private var local:[NexusGlobalSearchHit] {
        let needle=query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard allowed,!needle.isEmpty,["short","all"].contains(scope),quickStore.hasHistory(for:model.serverURL) else{return []}
        var threads:[QuickThread]=[quickStore.current]
        threads.append(contentsOf:quickStore.history.filter {$0.id != quickStore.current.id})
        var output:[NexusGlobalSearchHit]=[]
        for thread in threads {
            guard !thread.temporary,quickStore.privacyPermits(thread) else{continue}
            var count=0
            for row in thread.rows where row.text.localizedCaseInsensitiveContains(needle) {
                let hit=NexusGlobalSearchHit(kind:"message",title:thread.name,
                    snippet:NexusMessageFinder.excerpt(row.text,around:needle),agent:"short",
                    session_id:thread.id.uuidString,message_id:row.id.uuidString,
                    project_id:nil,task_id:nil,timestamp_ms:row.ts)
                output.append(hit);count += 1
                if output.count==50{return output}
                if count==20{break}
            }
            if count==0 && thread.name.localizedCaseInsensitiveContains(needle) {
                let hit=NexusGlobalSearchHit(kind:"conversation",title:thread.name,snippet:nil,agent:"short",
                    session_id:thread.id.uuidString,message_id:nil,project_id:nil,task_id:nil,timestamp_ms:nil)
                output.append(hit)
                if output.count==50{return output}
            }
        }
        return output
    }
    private func visible(_ row:NexusGlobalSearchHit)->Bool {
        guard allowed else{return false}
        if row.kind=="project" {return row.project_id?.isEmpty==false}
        if row.kind=="task" {guard row.task_id?.isEmpty==false else{return false}}
        guard let agent=row.agent,let sid=row.session_id,!sid.isEmpty else{return false}
        let short=["short","quick"].contains(agent)
        // Archived UUIDs are serialized lowercase by the server; device
        // privacy keys use Foundation canonical uppercase uuidString. Do not
        // allow alternate casing of a protected short session to expose a hit.
        if short {
            guard let canonical=UUID(uuidString:sid)?.uuidString else{return false}
            return model.chatPrivacyPermits("quick",canonical) && model.chatPrivacyPermits("quick",sid)
        }
        let aliases = agent=="dsh-mac" ? ["dsh-mac","dshmac"] : agent=="dot" ? ["hermes"]:[agent]
        return aliases.allSatisfy{model.chatPrivacyPermits($0,sid)}
    }
    private var results:[NexusGlobalSearchHit] {
        guard searched==query.trimmingCharacters(in:.whitespacesAndNewlines) else{return local}
        var seen=Set<String>()
        return (serverHits+local).filter{ r in
            guard visible(r) else{return false}
            let key=[r.kind,r.agent ?? "",r.session_id ?? "",r.message_id ?? "",r.project_id ?? "",r.task_id ?? ""].joined(separator:"|").lowercased()
            return seen.insert(key).inserted
        }
    }
    var body:some View {
        NavigationStack {
            searchList
                .nexusNavigationSurface()
                .navigationTitle("全局搜索")
                .searchable(text:$query,prompt:"搜索聊天正文、工程")
                .scrollDismissesKeyboard(.interactively)
                .toolbar { ToolbarItem(placement:.cancellationAction) { closeButton } }
                .task(id:identity) { resetSearch() }
                .task(id:searchIdentity) { await search() }
                .task { if allowed {await quickStore.activateHistory(model.serverURL)} }
        }
    }
    private var searchIdentity:String { [query,scope,identity].joined(separator:"|") }
    private var closeButton:some View {
        Button("关闭") { navigation.presented=false }
    }
    private func resetSearch() {
        serverHits=[];coverage=[];query=""
        if !allowed {navigation.presented=false}
    }
    private var searchList:some View {
        List {
            if allowed { availableContent }
            else { Text("会话已锁定") }
        }
    }
    @ViewBuilder private var availableContent:some View {
        filterBar
        searchStatus
        resultSection(kind:"message",title:"消息正文")
        resultSection(kind:"conversation",title:"对话")
        resultSection(kind:"task",title:"任务")
        resultSection(kind:"project",title:"工程")
        coverageSection
    }
    private var filterBar:some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack {
                ForEach(filters.indices,id:\.self){index in
                    filterButton(id:filters[index].0,title:filters[index].1)
                }
            }
        }.listRowSeparator(.hidden)
    }
    private func filterButton(id:String,title:String)->some View {
        let tint:Color = id==scope ? Color.nexusAccent : Color.secondary
        return Button(title) {scope=id}
            .buttonStyle(.bordered).tint(tint)
    }
    @ViewBuilder private var searchStatus:some View {
        if loading {ProgressView("搜索中")}
        if let error {Text(error).font(.caption).foregroundStyle(.secondary)}
        if results.isEmpty && !loading && searched==query && !query.isEmpty {
            Text("当前已检索范围没有匹配项").foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private func resultSection(kind:String,title:String)->some View {
        let group:[NexusGlobalSearchHit]=results.filter{$0.kind==kind}
        if !group.isEmpty {
            Section(title) {
                ForEach(group,id:\.self){item in resultRow(item)}
            }
        }
    }
    private func resultRow(_ item:NexusGlobalSearchHit)->some View {
        Button {Task{await open(item)}} label:{
            VStack(alignment:.leading,spacing:5) {
                Text(item.title).font(.headline).lineLimit(2)
                if let snippet=item.snippet,!snippet.isEmpty {
                    Text(snippet).font(.callout).lineLimit(3)
                }
                if let agent=item.agent {
                    Text(sourceTitle(agent)).font(.caption).foregroundStyle(.secondary)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }.disabled(opening)
    }
    private func sourceTitle(_ source:String)->String {
        for entry in filters where entry.0==source {return entry.1}
        return model.agentName(source)
    }
    @ViewBuilder private var coverageSection:some View {
        if !coverage.isEmpty {
            DisclosureGroup("搜索范围") {
                ForEach(coverage,id:\.self){entry in coverageRow(entry)}
            }
        }
    }
    private func coverageState(_ state:String)->String {
        switch state {case "complete":return "已覆盖";case "partial":return "部分覆盖";default:return "未接通"}
    }
    @ViewBuilder private func coverageRow(_ entry:NexusGlobalSearchCoverage)->some View {
        let title=sourceTitle(entry.source)
        let status=coverageState(entry.state)
        Text(title+" · "+status).font(.caption)
        if let detail=entry.detail {Text(detail).font(.caption2).foregroundStyle(.secondary)}
        if let offset=entry.next_session_offset,entry.state=="partial",filters.contains(where:{$0.0==entry.source}) {
            Button("继续搜索 "+title) {Task{await searchMore(source:entry.source,offset:offset)}}
                .disabled(loading || opening)
        }
    }
    @MainActor private func search() async {
        let term=query.trimmingCharacters(in:.whitespacesAndNewlines),origin=identity,id=UUID()
        request=id;serverHits=[];coverage=[];searched="";error=nil;loading=false
        guard allowed,!term.isEmpty else{return}
        do {try await Task.sleep(nanoseconds:280_000_000)}catch{return}
        guard request==id,identity==origin,!Task.isCancelled else{return}
        loading=true;defer{if request==id{loading=false}}
        var c=URLComponents();c.queryItems=[URLQueryItem(name:"q",value:String(term.prefix(300))),URLQueryItem(name:"scope",value:scope),URLQueryItem(name:"limit",value:"50")]
        do {
            let reply=try await model.client.decode(NexusGlobalSearchReply.self,path:"api/nexus/global-search?"+(c.percentEncodedQuery ?? ""))
            guard request==id,identity==origin,allowed,!Task.isCancelled else{return}
            serverHits=reply.results;coverage=reply.coverage;searched=term
        }catch{
            guard request==id,identity==origin,!Task.isCancelled else{return}
            searched=term;self.error="服务器搜索暂不可用；仅显示本机已读取短会话。"
        }
    }
    @MainActor private func searchMore(source:String,offset:Int) async {
        let term=query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard allowed,!loading,!term.isEmpty,searched==term,offset>=0 else{return}
        let origin=identity,token=request
        loading=true;defer{if request==token{loading=false}}
        var c=URLComponents();c.queryItems=[URLQueryItem(name:"q",value:String(term.prefix(300))),URLQueryItem(name:"scope",value:source),URLQueryItem(name:"session_offset",value:String(offset)),URLQueryItem(name:"limit",value:"50")]
        do {
            let reply=try await model.client.decode(NexusGlobalSearchReply.self,path:"api/nexus/global-search?"+(c.percentEncodedQuery ?? ""))
            guard request==token,identity==origin,allowed else{return}
            serverHits.append(contentsOf:reply.results)
            for item in reply.coverage {
                if let index=coverage.firstIndex(where:{$0.source==item.source}){coverage[index]=item}
                else{coverage.append(item)}
            }
        }catch{
            if request==token,identity==origin {self.error="暂未能继续搜索该来源。"}
        }
    }
    @MainActor private func open(_ row:NexusGlobalSearchHit) async {
        guard visible(row),!opening else{return}
        let origin=identity
        opening=true;defer{opening=false}
        if row.kind=="project",let project=row.project_id {
            guard identity==origin else{return}
            navigation.presented=false;model.showFeatureHub=false
            model.openTarget(NexusTarget(type:"project",id:project));return
        }
        guard let agent=row.agent,let sid=row.session_id else{return}
        if row.kind=="task",let task=row.task_id {
            navigation.presented=false;model.showFeatureHub=false
            model.openTarget(NexusTarget(type:"task",id:task,agent:agent));return
        }
        if ["short","quick"].contains(agent) {
            guard let id=UUID(uuidString:sid),!model.quickStore.busy else{return}
            let q=model.quickStore
            await q.activateHistory(model.serverURL)
            var item=([q.current]+q.history).first{$0.id==id && !$0.temporary}
            if item==nil {
                do {
                    let manifest=try await model.client.decode(NexusSearchArchiveManifest.self,path:"api/chat/quick-archive/manifest")
                    guard identity==origin,allowed else{return}
                    let snap:QuickSyncSnapshot=try await model.decode(QuickSyncSnapshot.self,path:"api/chat/quick-archive/restore",method:"POST",payload:["confirmed":true,"expected_revision":manifest.revision,"include_drafts":false,"ids":[sid]])
                    guard identity==origin,allowed,snap.revision==manifest.revision,snap.threads.count==1,snap.threads.first?.id==id else{return}
                    item=snap.threads.first?.local(copy:false)
                }catch{self.error="未能读取对应的远端短会话。";return}
            }
            guard let item,identity==origin,allowed,q.privacyPermits(item) else{return}
            if row.kind=="message" {
                guard let mid=row.message_id,let uuid=UUID(uuidString:mid),item.rows.contains(where:{$0.id==uuid}) else {
                    self.error="此命中消息尚未同步，不能定位。";return
                }
            }
            if q.current.id != id {q.change(item)}
            navigation.target = .init(agent:"short",session:sid,messageID:row.message_id,server:model.serverURL,owner:model.cookie)
            navigation.presented=false;model.openShortConversation()
        } else {
            guard identity==origin,allowed else{return}
            navigation.target = .init(agent:agent=="dot" ? "hermes":agent,session:sid,messageID:row.message_id,server:model.serverURL,owner:model.cookie)
            navigation.presented=false;model.openNativeWorkbench()
        }
    }
}
