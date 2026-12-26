import Foundation
import SwiftUI

private struct ComparisonRoute: Identifiable, Hashable {
    let provider:String
    let model:String
    let baseURL:String
    var id:String {provider+"\u{1f}"+model+"\u{1f}"+baseURL}
}
private struct ComparisonLane: Identifiable {
    let id=UUID()
    let route:ComparisonRoute
    var session:String?
    var phase="准备请求"
    var answer=""
    var active=true
    var cancelRequested=false
}
@MainActor private final class ComparisonRun:ObservableObject {
    @Published var lanes:[ComparisonLane]=[]
    var busy:Bool {lanes.contains{$0.active}}
    private func index(_ id:UUID)->Int? {lanes.firstIndex{$0.id==id}}
    func start(app:AppModel,question:String,routes:[ComparisonRoute]) {
        guard !busy,(1...2).contains(routes.count),Set(routes).count==routes.count,app.authenticated else {return}
        lanes=routes.map{ComparisonLane(route:$0)}
        let pair=String(UUID().uuidString.prefix(8))
        for (i,lane) in lanes.enumerated() {
            Task {await run(app:app,id:lane.id,question:question,title:(routes.count==1 ? "其他模型回答 ":"模型对比 ")+pair+" · "+(i==0 ? "A":"B"))}
        }
    }
    private func run(app:AppModel,id:UUID,question:String,title:String) async {
        guard let i=index(id) else {return}
        if lanes[i].cancelRequested {lanes[i].phase="已取消，未向模型发送";lanes[i].active=false;return}
        let route=lanes[i].route
        do {
            guard app.authenticated,let p=app.provider(route.provider),p.isEnabled,p.isConfigured,p.base_url==route.baseURL,
                  (p.models ?? []).contains(route.model) else {
                throw URLError(.userAuthenticationRequired)
            }
            let created:ChatSessionResponse=try await app.decode(ChatSessionResponse.self,path:"api/chat/sessions",method:"POST",
                payload:["provider":route.provider,"model":route.model,"title":title])
            guard let sid=created.session?.id, let n=index(id) else {throw URLError(.badServerResponse)}
            lanes[n].session=sid
            if lanes[n].cancelRequested {lanes[n].phase="已取消，未向模型发送";lanes[n].active=false;return}
            guard app.authenticated,app.provider(route.provider)?.base_url==route.baseURL else {throw URLError(.userAuthenticationRequired)}
            lanes[n].phase="等待模型"
            var complete=false
            var failed=false
            try await app.streamSSE(path:"api/chat/sessions/\(sid)/messages",body:app.jsonBody(["text":question,"request_id":id.uuidString,"expected_route":["provider":route.provider,"model":route.model,"base_url":route.baseURL]])) { ev in
                guard let j=self.index(id),!self.lanes[j].cancelRequested,!complete,!failed else {return}
                switch ev.type {
                case "delta": if ev.reasoning != true {self.lanes[j].answer += ev.text ?? ""}
                case "error": failed=true;self.lanes[j].phase=ev.messageText ?? ev.text ?? "模型请求失败"
                case "done":
                    let answer=ev.messageText ?? ev.text ?? self.lanes[j].answer
                    if !answer.isEmpty {self.lanes[j].answer=answer;complete=true;self.lanes[j].phase="已完成"}
                default:break
                }
            }
            guard let j=index(id),!lanes[j].cancelRequested else {return}
            if !complete && !failed {lanes[j].phase="连接结束，未收到完整回答"}
            lanes[j].active=false
        } catch {
            guard let j=index(id) else {return}
            if lanes[j].cancelRequested && lanes[j].session==nil {
                lanes[j].phase="已取消，未向模型发送";lanes[j].active=false
            } else if !lanes[j].cancelRequested {
                lanes[j].phase="失败："+error.localizedDescription;lanes[j].active=false
            }
        }
    }
    func stop(_ id:UUID,app:AppModel) async {
        guard let i=index(id),lanes[i].active,!lanes[i].cancelRequested else {return}
        lanes[i].cancelRequested=true
        lanes[i].phase="正在确认取消"
        // With no session yet the creation route will finish then refuse to dispatch.
        guard let sid=lanes[i].session else {return}
        var confirmed=false
        do {
            let (data,_)=try await app.client.raw("api/chat/sessions/\(sid)/stop",method:"POST",
                body:app.jsonBody(["request_id":id.uuidString]),timeout:5.5)
            let ack=try JSONDecoder().decode(SharedStopAck.self,from:data)
            confirmed=ack.confirmed(id)
        } catch {}
        guard let j=index(id) else {return}
        lanes[j].phase=confirmed ? "已确认取消" : "停止等待，服务器取消未确认"
        lanes[j].active=false
    }
}
struct ModelComparisonView: View {
    @ObservedObject var app:AppModel
    @StateObject private var run=ComparisonRun()
    @Environment(\.dismiss) private var dismiss
    @State private var question=""
    @State private var first=""
    @State private var second=""
    @State private var confirmed=false
    @State private var details=[String:[String:ProviderModelDetail]]()
    @State private var pendingRoutes:[ComparisonRoute]=[]
    @State private var pendingQuestion=""
    private var options:[ComparisonRoute] {
        app.providers.filter{$0.isEnabled && $0.isConfigured}.flatMap{p in
            (p.models ?? []).compactMap { m in
                guard let endpoint=p.base_url,!endpoint.isEmpty else {return nil}
                return ComparisonRoute(provider:p.id,model:m,baseURL:endpoint)
            }
        }
    }
    private var choice:[ComparisonRoute] {[first,second].compactMap{id in options.first{$0.id==id}}}
    private var valid:Bool {choice.count==2 && choice[0] != choice[1] && !question.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}
    var body:some View {
        NavigationStack {
            content
                .navigationTitle("模型同题对比")
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) {
                        Button("关闭"){dismiss()}.disabled(run.busy)
                    }
                }
                .interactiveDismissDisabled(run.busy)
                .confirmationDialog("同意发送两次实际模型请求？",isPresented:$confirmed,titleVisibility:.visible,actions:confirmationActions,message:confirmationMessage)
                .task {await refreshRoutes()}
        }
    }
    private var content:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                questionSection
                routeSection
                submitButton
                resultSection
                Text("各模型费用独立，实时账单未知。结果保存在对应供应商的会话记录，未自动转发给其他模型。").font(.caption2).foregroundStyle(.secondary)
            }.padding()
        }
    }
    private var questionSection:some View {
        VStack(alignment:.leading,spacing:8) {
            Text("只发送这里输入的同一道题。不会共享已有对话、个人记忆、技能、连接器或附件。两个模型各自形成独立服务器会话。").font(.caption).foregroundStyle(.secondary)
            TextEditor(text:$question).frame(minHeight:100).disabled(run.busy)
        }
    }
    private var routeSection:some View {
        VStack(alignment:.leading,spacing:6) {
            routePicker("模型 A",value:$first)
            routePicker("模型 B",value:$second)
            ForEach(choice) { route in
                Text(routePriceText(route)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func routePriceText(_ route:ComparisonRoute)->String {
        let price=details[route.provider]?[route.model]?.priceText ?? "价格未知"
        return app.providerName(route.provider)+" · "+route.model+" · "+price
    }
    private var submitButton:some View {
        Button("确认发送同题至两个模型",action:prepare)
            .buttonStyle(.borderedProminent).disabled(!valid || run.busy)
    }
    private func prepare() {
        pendingRoutes=choice;pendingQuestion=question;confirmed=true
    }
    @ViewBuilder private var resultSection:some View {
        if !run.lanes.isEmpty {
            HStack(alignment:.top,spacing:10) {
                ForEach(run.lanes) { lane in laneCard(lane) }
            }
        }
    }
    @ViewBuilder private func confirmationActions()->some View {
        Button("同意两次发送及各自费用") {run.start(app:app,question:pendingQuestion,routes:pendingRoutes)}
        Button("取消",role:.cancel){}
    }
    private func confirmationMessage()->Text {
        let addresses=pendingRoutes.map{"\($0.provider) · \($0.model) · \($0.baseURL)"}
        return Text(addresses.joined(separator:"\n")+"\n实际费用可能未知，不会自动切换或额外重试。")
    }
    @MainActor private func refreshRoutes() async {
        await app.refreshProviders()
        typealias Details=[String:[String:ProviderModelDetail]]
        details=(try? await app.client.decode(Details.self,path:"api/providers/model-details")) ?? [:]
    }
    private func routePicker(_ label:String,value:Binding<String>)->some View {
        Picker(label,selection:value) {
            Text("请选择").tag("")
            ForEach(options) { route in
                Text(app.providerName(route.provider)+" · "+route.model).tag(route.id)
            }
        }.disabled(run.busy)
    }
    private func laneCard(_ lane:ComparisonLane)->some View {
        VStack(alignment:.leading,spacing:8) {
            Text(app.providerName(lane.route.provider)+" · "+lane.route.model).font(.caption.weight(.semibold))
            Text(lane.phase).font(.caption2).foregroundStyle(.secondary)
            if lane.active {Button("取消此模型"){Task{await run.stop(lane.id,app:app)}}.font(.caption).disabled(lane.cancelRequested)}
            if !lane.answer.isEmpty {Text(lane.answer).font(.body).textSelection(.enabled)}
        }.frame(maxWidth:.infinity,alignment:.leading).padding(8).nexusGlass(radius:16)
    }
}

struct ReanswerSelection:Identifiable {
    let id=UUID()
    let server:String
    let session:String
    let provider:String
    let model:String
    let question:String
    let original:String
}
/// Request one alternate model without changing the original thread or sending its answer.
struct ModelReanswerView:View {
    @ObservedObject var app:AppModel
    let sourceProvider:String
    let sourceModel:String
    let question:String
    let originalAnswer:String
    let permits:()->Bool
    @StateObject private var run=ComparisonRun()
    @State private var selection=""
    @State private var details=[String:[String:ProviderModelDetail]]()
    @State private var approval=false
    @State private var approved:ComparisonRoute?
    @State private var outgoing=""
    @State private var approvedText=""
    @Environment(\.dismiss) private var dismiss
    private var routes:[ComparisonRoute] {
        app.providers.filter{$0.isEnabled && $0.isConfigured}.flatMap {p in
            (p.models ?? []).compactMap {m in
                guard let endpoint=p.base_url,!endpoint.isEmpty, p.id != sourceProvider || m != sourceModel else {return nil}
                return ComparisonRoute(provider:p.id,model:m,baseURL:endpoint)
            }
        }
    }
    private var chosen:ComparisonRoute? {routes.first{$0.id==selection}}
    var body:some View {
        NavigationStack{
            ScrollView{
                if permits(){content}
                else{VStack {
                    Text("原会话已切换、锁定或不可访问，不能发送。")
                    if let lane=run.lanes.first,lane.active{Button("停止已发送请求"){Task{await run.stop(lane.id,app:app)}}}
                }}
            }.navigationTitle("其他模型重新回答")
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}.disabled(run.busy)}}
                .interactiveDismissDisabled(run.busy)
                .confirmationDialog("确认独立发送一条问题？",isPresented:$approval,titleVisibility:.visible,actions:approveActions,message:approveMessage)
                .task{if outgoing.isEmpty{outgoing=question};await refresh()}
        }
    }
    @ViewBuilder private func approveActions()->some View{
        Button("同意发送并承担该模型费用"){if permits(),let approved{run.start(app:app,question:approvedText,routes:[approved])}}
        Button("取消",role:.cancel){}
    }
    private func approveMessage()->Text{
        guard let approved else{return Text("接收方未知")}
        return Text("接收方："+approved.provider+" · "+approved.model+" · "+approved.baseURL)
    }
    private var content:some View{
        VStack(alignment:.leading,spacing:12){
            Text("审核下方将发送的确切文字；如果原问题含附件转成的文字，可先删除。不会自动发送原回答、其它历史、附件对象、记忆或工具。原会话和原回答不变。").font(.caption).foregroundStyle(.secondary)
            TextEditor(text:$outgoing).frame(minHeight:120).disabled(run.busy)
            Picker("其他模型",selection:$selection){
                Text("请选择").tag("")
                ForEach(routes){r in Text(app.providerName(r.provider)+" · "+r.model).tag(r.id)}
            }.disabled(run.busy)
            if let chosen{Text(details[chosen.provider]?[chosen.model]?.priceText ?? "价格未知").font(.caption).foregroundStyle(.secondary)}
            Button("确认重新回答"){approved=chosen;approvedText=outgoing;approval=true}.buttonStyle(.borderedProminent).disabled(chosen==nil || run.busy || outgoing.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            responseSection
            Text("新回复独立存于对应供应商的会话记录，实际费用以供应商账单为准。").font(.caption2).foregroundStyle(.secondary)
        }.padding()
    }
    private var responseSection:some View{
        HStack(alignment:.top,spacing:10){
            VStack(alignment:.leading,spacing:5){
                Text("原回答 · "+sourceModel).font(.caption.weight(.semibold))
                Text(originalAnswer).textSelection(.enabled)
            }.frame(maxWidth:.infinity,alignment:.leading).padding(8).nexusGlass(radius:16)
            if let lane=run.lanes.first{
                VStack(alignment:.leading,spacing:5){
                    Text(lane.route.model).font(.caption.weight(.semibold))
                    Text(lane.phase).font(.caption2)
                    if lane.active{Button("取消"){Task{await run.stop(lane.id,app:app)}}.disabled(lane.cancelRequested)}
                    Text(lane.answer).textSelection(.enabled)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(8).nexusGlass(radius:16)
            }
        }
    }
    @MainActor private func refresh() async{
        await app.refreshProviders()
        typealias Details=[String:[String:ProviderModelDetail]]
        details=(try? await app.client.decode(Details.self,path:"api/providers/model-details")) ?? [:]
    }
}
