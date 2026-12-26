import SwiftUI

/// Reuses a file already attached to this Hermes session. Never inserts an absolute path or an upstream private reference.
struct NexusAttachmentTextQuote:View {
    @ObservedObject var model:AppModel
    @ObservedObject private var privacy=NexusChatPrivacy.shared
    let sid:String
    let item:AttachmentItem
    let append:(String)->Bool
    @Environment(\.dismiss) private var dismiss
    @State private var text=""
    @State private var loading=true
    @State private var failed=false
    @State private var truncated=false
    @State private var size=1000
    @State private var note:String?
    @State private var serial=UUID()
    private var allowed:Bool {
        model.authenticated && !model.locked && !sid.isEmpty && item.session_id==sid && item.agent=="hermes" &&
        model.chatPrivacyPermits("hermes",sid)
    }
    private var isText:Bool {["text","markdown","json"].contains(item.kind ?? "")}
    private var fileName:String {
        let n=(item.name ?? "附件").split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
        return String((n.isEmpty ? "附件":n).prefix(160))
    }
    private var snippet:String {String(text.prefix(size))}
    private var quote:String {
        let header="已上传附件「"+fileName+"」"
        if !isText { return header+"（本会话附件标识："+item.id+"；此次只引用标识，没有附上或读取文件内容。）" }
        return header+" · 文字摘录"+((truncated || text.count>size) ? "（节选）":"")+"\n" +
            snippet.components(separatedBy:"\n").map{"> "+$0}.joined(separator:"\n")
    }
    var body:some View {
        NavigationStack {
            Form {
                if allowed {
                    Section("引用到当前对话草稿") {
                        Text(fileName).font(.headline)
                        Text(isText ? "先看摘录再加入。保留现有草稿，不重新上传，也不自动发送。" : "仅添加文件名和当前会话内的附件标识，不代表模型已经看过图片、听过录音或读取了文件。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if loading && isText {LoadingRow("正在读取本会话的文本预览…")}
                    if failed {
                        Section {
                            Text("未能读取这份文件的文字预览。").foregroundStyle(Color.nexusWarning)
                            Button("重新读取") {serial=UUID()}
                        }
                    } else if !isText || (!loading && !text.isEmpty) {
                        Section("将要加入的内容") {
                            if isText {
                                Picker("摘录上限",selection:$size) {ForEach([500,1000,4000],id:\.self){Text("\($0) 字").tag($0)}}
                            }
                            Text(quote).font(.footnote).textSelection(.enabled)
                        }
                        Button("加入草稿（不发送）") {
                            guard allowed,append(quote) else {note="原对话已切换、锁定或正在回复；没有写入任何草稿。";return}
                        }
                    } else if !loading {Text("文件中没有可引用的文字。")}
                    if let note {Text(note).foregroundStyle(Color.nexusWarning)}
                } else {Text("会话已锁定或身份已变化。")}
            }
            .navigationTitle("引用附件")
            .toolbar {ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}}
            .task(id:serial) {await load()}
            .onChange(of:allowed) { ok in if !ok {text="";dismiss()} }
            .onDisappear {text=""}
        }
    }
    @MainActor private func load() async {
        guard allowed,isText else {loading=false;return}
        let login=model.cookie,server=model.serverURL,id=serial
        loading=true;failed=false;text="";note=nil
        defer {if serial==id {loading=false}}
        do {
            let p=try await model.attachmentPreview(agent:"hermes",sid:sid,id:item.id)
            guard !Task.isCancelled,allowed,id==serial,server==model.serverURL,login==model.cookie else {return}
            guard p.ok==true,p.id==item.id,p.kind==item.kind,let value=p.text else {failed=true;return}
            text=String(value.prefix(4001));truncated=p.truncated==true || value.count>4000
        } catch {
            if !Task.isCancelled,allowed,id==serial,server==model.serverURL,login==model.cookie {failed=true}
        }
    }
}
