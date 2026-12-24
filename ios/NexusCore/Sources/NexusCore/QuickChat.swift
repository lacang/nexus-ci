import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import PhotosUI
#endif

struct QuickThread: Identifiable {
    let id = UUID()
    var rows = [ChatMessage]()
    var draft = ""
    var pinned = false
    var archived = false
    var title = ""
    var name: String { title.isEmpty ? String((rows.first?.text ?? "新对话").prefix(30)) : title }
}
@MainActor final class QuickStore: ObservableObject {
    @Published var current = QuickThread()
    @Published var history = [QuickThread]()
    @Published var provider = ""
    @Published var model = ""
    @Published var effort = ""
    @Published var pending = ""
    @Published var status = ""
    @Published var busy = false
    @Published var error: String?
    @Published var skills = [NexusLocalSkill]()
    @Published var images = [Data]()
    @Published var caps = [String:[String:[String]]]()
    var sid: String?
    var run = UUID()
    func change(_ thread:QuickThread) {
        guard !busy else { return }
        history.removeAll { $0.id == thread.id }
        if !current.rows.isEmpty || !current.draft.isEmpty { history.insert(current,at:0) }
        current = thread
        error = nil; skills = []; images = []
    }
    func cancel(_ app:AppModel) async {
        run = UUID()
        busy = false; pending = ""; status = ""
        if let id = sid {
            sid = nil
            _ = try? await app.client.raw("api/chat/sessions/\(id)/stop",method:"POST",body:Data("{}".utf8))
        }
    }
    func send(_ app:AppModel) async {
        let question = current.draft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !busy, !model.isEmpty, !question.isEmpty || !images.isEmpty else { return }
        let token = UUID(); run = token
        busy = true; error = nil; status = "正在思考…"
        defer { if run == token { busy = false; pending = ""; status = ""; sid = nil } }
        let limit = UserDefaults.standard.integer(forKey:"quickTurns")
        let tail = Array(current.rows.suffix(2 * (limit == 0 ? 5 : limit)))
        let selection = model
        let route = provider
        let level = effort
        let photos = images
        let instructions = skills.map { $0.instruction }.joined(separator:"\n")
        do {
            let r:ChatSessionResponse = try await app.decode(ChatSessionResponse.self,path:"api/chat/sessions",method:"POST",payload:["provider":route,"model":selection,"title":"短对话"])
            guard let id = r.session?.id else { throw URLError(.badServerResponse) }
            defer { Task { _ = try? await app.client.raw("api/chat/sessions/\(id)",method:"DELETE") } }
            guard token == run, app.authenticated else { return }
            sid = id
            var body:[String:Any] = ["text":question]
            if !instructions.isEmpty { body["system"] = instructions }
            if caps[route] != nil {
                body["context"] = tail.map { ["role":$0.role,"content":$0.text] }
                if !level.isEmpty { body["reasoning_effort"] = level }
            } else if !tail.isEmpty {
                body["text"] = tail.map { ($0.role == "user" ? "我：" : "助手：") + $0.text }.joined(separator:"\n") + "\n我：" + question
            }
            if !photos.isEmpty { body["images"] = photos.map { ["data":$0.base64EncodedString(),"media_type":"image/jpeg"] } }
            current.rows.append(ChatMessage(role:"user",text:question,localImages:photos))
            current.draft = ""; images = []
            var done = false
            try await app.streamSSE(path:"api/chat/sessions/\(id)/messages",body:app.jsonBody(body)) { ev in
                guard token == run, !done else { return }
                switch ev.type {
                case "status": status = activityLabel(ev.stage)
                case "delta": if ev.reasoning != true { pending += ev.text ?? ""; status = "" }
                case "tool": status = "正在调用 " + (ev.name ?? "工具")
                case "error": error = ev.messageText ?? ev.text ?? "请求失败"
                case "done":
                    let answer = ev.messageText ?? ev.text ?? pending
                    if !answer.isEmpty {
                        current.rows.append(ChatMessage(role:"assistant",text:answer,model:ev.messageModel ?? selection))
                        done = true
                    }
                default: break
                }
            }
            if token == run && !done && error == nil { error = "回复中断，点击重试" }
        } catch { if token == run { self.error = error.localizedDescription } }
        if token == run && error != nil && current.rows.last?.role == "user" && current.draft.isEmpty {
            current.draft = current.rows.removeLast().text; images = photos
        }
    }
}
struct QuickChat: View {
    @ObservedObject var model:AppModel
    @ObservedObject var q:QuickStore
    @State private var picker = false
    @State private var archive = false
    @State private var importing = false

    @State private var skills = false
    @State private var naming = false
    @State private var query = ""
    #if os(iOS)
    @State private var photo:PhotosPickerItem?
    @State private var album = false
    @State private var camera = false
    @State private var dictating = false
    #endif
    init(model:AppModel) { self.model = model; self.q = model.quickStore }
    var label:String { ["":"自动","low":"低","medium":"中","high":"高","xhigh":"极高","none":"关闭","max":"最高","minimal":"极低","no_think":"关闭"][q.effort] ?? q.effort }
    var body: some View {
        ConversationFeed(messages:q.current.rows,pending:q.pending,status:q.status,streaming:q.busy)
            .id(q.current.id)
            .safeAreaInset(edge:.top) { header }
            .safeAreaInset(edge:.bottom,spacing:0) { composer }
            .background(NexusBackdrop())
            .sheet(isPresented:$picker) { selection }
            .sheet(isPresented:$archive) { threads }

            .sheet(isPresented:$skills) { NavigationStack {
                List {
                    ForEach(NexusSkillStore.read()) { skill in
                        Button { if q.skills.contains(where:{$0.id == skill.id}) { q.skills.removeAll{$0.id == skill.id} } else { q.skills.append(skill) } } label: {
                            Label(skill.name,systemImage:q.skills.contains(where:{$0.id == skill.id}) ? "checkmark.circle.fill" : "circle")
                        }
                    }
                    NavigationLink("管理与导入技能") { NexusSkillsView(model:model) }
                }.navigationTitle("本次会话技能").toolbar { Button("完成") { skills = false } }
            } }
            .alert("重命名",isPresented:$naming) { TextField("标题",text:$q.current.title); Button("完成") {} }
            .fileImporter(isPresented:$importing,allowedContentTypes:[.text,.json,.sourceCode]) { result in
                do { q.current.draft += "\n" + (try readNexusText(result.get())) } catch { q.error = error.localizedDescription }
            }
            .task {
                guard model.authenticated else { return }
                await model.refreshProviders()
                if q.model.isEmpty,let p = model.providers.first(where:{$0.isConfigured && $0.isEnabled && $0.models?.isEmpty == false}) {
                    q.provider = p.id; q.model = p.selected_model ?? p.models?.first ?? ""
                }
                typealias Caps = [String:[String:[String]]]
                q.caps = (try? await model.client.decode(Caps.self,path:"api/providers/capabilities")) ?? [:]
                if !(q.caps[q.provider]?[q.model] ?? []).contains(q.effort) { q.effort = "" }
            }
    }
    var header:some View {
        HStack {
            Button { archive = true } label: { Image(systemName:"line.3.horizontal").frame(width:44,height:44).nexusGlass() }.accessibilityLabel("短对话记录")
            Spacer()
            HStack {
                Button { q.change(QuickThread()) } label: { Image(systemName:"square.and.pencil").frame(width:40,height:44) }.disabled(q.busy).accessibilityLabel("新对话")
                Menu {
                    if q.current.rows.last?.role == "assistant" && q.current.rows.count >= 2 {
                        Button("重新生成") {
                            let question = q.current.rows[q.current.rows.count-2]
                            q.current.rows.removeLast(2)
                            q.current.draft = question.text; q.images = question.localImages; submit()
                        }.disabled(q.busy || !q.current.draft.isEmpty || !q.images.isEmpty)
                    }
                    Button("重命名") { naming = true }
                    Button(q.current.pinned ? "取消置顶" : "置顶") { q.current.pinned.toggle() }
                    ShareLink(item:q.current.rows.map{$0.text}.joined(separator:"\n\n")) { Label("分享",systemImage:"square.and.arrow.up") }
                    Button("归档") { q.current.archived = true; q.change(QuickThread()) }.disabled(q.busy)
                    Button("设置") { model.showSettings = true }
                } label: { Image(systemName:"ellipsis").frame(width:44,height:44) }
            }.padding(.horizontal,6).nexusGlass()
        }.buttonStyle(.plain).padding(.horizontal,18).padding(.vertical,6)
    }
    var composer:some View {
        VStack(alignment:.leading,spacing:3) {
            if let error = q.error ?? model.providersError { Text(error).font(.footnote).foregroundStyle(.red).padding(.horizontal) }
            if !q.skills.isEmpty || !q.images.isEmpty {
                ScrollView(.horizontal) { HStack {
                    ForEach(q.skills) { skill in Button(skill.name+" ×") { q.skills.removeAll{$0.id == skill.id} } }
                    ForEach(Array(q.images.enumerated()),id:\.offset) { idx,data in
                        Button { q.images.remove(at:idx) } label: { nexusImageFromData(data)?.resizable().scaledToFit().frame(height:52) }
                    }
                } }.padding(.horizontal)
            }
            Button { picker = true } label: {
                HStack(spacing:6) {
                    Text(q.model.isEmpty ? "选择模型" : model.providerName(q.provider)+" · "+q.model).lineLimit(1)
                    Text(label).foregroundStyle(.secondary)
                    Image(systemName:"chevron.down").font(.caption2)
                }.font(.subheadline.weight(.medium)).padding(.horizontal,16).frame(minHeight:35)
            }.buttonStyle(.plain).disabled(q.busy)
            #if os(iOS)
            ChatInput(text:$q.current.draft,streaming:q.busy,hasFiles:!q.images.isEmpty,image:{album=true},file:{importing=true},camera:{if UIImagePickerController.isSourceTypeAvailable(.camera) {camera=true} else {q.error="相机不可用"}},skills:{skills=true},microphone:{dictating=true},submit:submit)
                .photosPicker(isPresented:$album,selection:$photo,matching:.images)
                .onChange(of:photo) { item in Task { if let d = try? await item?.loadTransferable(type:Data.self),let im = UIImage(data:d) { add(im) }; photo=nil } }
                .sheet(isPresented:$camera) { NexusCameraPicker { add($0) } }
                .sheet(isPresented:$dictating) { NexusDictationSheet { q.current.draft += $0 } }
            #else
            ChatInput(text:$q.current.draft,streaming:q.busy,submit:submit)
            #endif
        }.padding(.top,5).nexusGlass(radius:28).padding(.horizontal,12).padding(.bottom,5)
    }
    #if os(iOS)
    func add(_ image:UIImage) {
        guard q.images.count < 4, let data = image.jpegData(compressionQuality:0.72), data.count < 4000000 else { q.error = "最多 4 张，每张小于 4 MB"; return }
        q.images.append(data)
    }
    #endif
    func submit() {
        if q.model.isEmpty { picker = true; return }
        Task { if q.busy { await q.cancel(model) } else { await q.send(model) } }
    }
    var selection:some View {
        NavigationStack {
            List {
                Section("推理强度") {
                    Picker("强度",selection:$q.effort) {
                        Text("自动").tag("")
                        ForEach(q.caps[q.provider]?[q.model] ?? [],id:\.self) { value in
                            Text(["low":"低","medium":"中","high":"高","xhigh":"极高","none":"关闭","max":"最高","minimal":"极低","no_think":"关闭"][value] ?? value).tag(value)
                        }
                    }.pickerStyle(.segmented)
                    if q.caps[q.provider]?[q.model]?.isEmpty != false { Text("服务端尚未声明这个模型支持哪些档位").font(.caption).foregroundStyle(.secondary) }
                }
                ForEach(model.providers) { p in
                    Section(p.name) {
                        ForEach(p.models ?? [],id:\.self) { name in
                            Button { q.provider = p.id; q.model = name; q.effort = "" } label: {
                                HStack { Text(name); Spacer(); if q.provider == p.id && q.model == name { Image(systemName:"checkmark") } }
                            }.disabled(!p.isConfigured || !p.isEnabled)
                        }
                        if !p.isConfigured { Text("尚未配置").foregroundStyle(.secondary) }
                    }
                }
                NavigationLink("配置供应商与同步模型") { ProvidersView(model:model) }
                Text("切换供应商后，接下来的请求会携带最近几轮对话。本机记录保留至退出登录或 App 结束。每轮结束后请求删除服务端临时会话，意外中断可能留存。").font(.caption)
            }.scrollContentBackground(.hidden).background(NexusBackdrop()).navigationTitle("模型与推理").toolbar { Button("完成") { picker = false } }
        }
    }
    var threads:some View {
        NavigationStack {
            List {
                Button("新对话") { q.change(QuickThread()); archive = false }
                ForEach(["置顶","最近","归档"],id:\.self) { group in
                    Section(group) {
                        ForEach(q.history.filter { ($0.archived ? "归档" : ($0.pinned ? "置顶" : "最近")) == group && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }) { thread in
                            Button(thread.name) { q.change(thread); archive = false }
                                .swipeActions { Button("删除",role:.destructive) { q.history.removeAll{$0.id == thread.id} } }
                        }
                    }
                }
            }.disabled(q.busy).navigationTitle("短对话").searchable(text:$query)
            .toolbar { Button("关闭") { archive = false } }
        }
    }
}
func readNexusText(_ url:URL) throws -> String {
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max) <= 256000 else { throw URLError(.dataLengthExceedsMaximum) }
    return try String(contentsOf:url,encoding:.utf8)
}
