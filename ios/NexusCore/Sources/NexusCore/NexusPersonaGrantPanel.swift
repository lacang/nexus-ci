import SwiftUI

/// This panel is separate from archive import/sync. "Save avatar" never grants network permission.
struct NexusPersonaGrantPanel: View {
    @ObservedObject var model: AppModel
    let saved: Persona
    let draft: Persona
    @State private var capability: NexusPersonaContract.Capability?
    @State private var checkedServer = ""
    @State private var checkedSession = ""
    @State private var checking = false
    @State private var note = ""
    @State private var confirm = false
    @State private var grantRevision = 0

    private var sid: String { model.dotSessionId ?? "" }
    private var fields: NexusPersonaContract.Fields { .init(saved) }
    private var dirty: Bool { fields != .init(draft) }
    private var canCheck: Bool { model.authenticated && NexusPersonaContract.valid(model.serverURL,sid) }
    private var checkedHere: Bool { checkedServer == model.serverURL && checkedSession == sid }
    private var granted: Bool {
        _ = grantRevision
        guard let g=NexusPersonaContract.current else {return false}
        return g.server==model.serverURL && g.sid==sid
    }
    var body: some View {
        Section("仅此 Dot 会话的交流偏好") {
            Text("默认仅保存在本机。授权后，仅向此服务器的当前 Hermes 会话附上以下已保存字段，不含聊天、记忆、文件或账号信息。切换模型不发送。").font(.footnote)
            ForEach(["name","address","temperament","style"],id:\.self) { key in
                if let value=fields.wire[key] {
                    LabeledContent(["name":"名称","address":"称呼","temperament":"性格","style":"交流方式"][key] ?? key, value:value)
                }
            }
            if dirty {Text("上面是已保存的内容。编辑后的新值需要先保存，再回来授权。").font(.footnote)}
            if granted {
                Button("撤回当前授权",role:.destructive) {
                    NexusPersonaContract.revoke();grantRevision += 1
                    note="已撤回，新消息不再附带偏好。已经发出的请求无法撤回。"
                }
            } else {
                Button(checking ? "正在核对通道…" : "核对此会话是否支持临时偏好") {Task {await checkCapability()}}
                    .disabled(!canCheck || checking)
                if checkedHere && capability?.usable == true {
                    Button("授权此会话使用以上偏好"){confirm=true}
                        .disabled(!canCheck || dirty || fields.wire.isEmpty)
                }
            }
            if !canCheck {Text("请先在 HTTPS 服务器登录并打开一个 Dot 会话。").font(.footnote)}
            if checkedHere && !note.isEmpty {Text(note).font(.footnote).accessibilityLabel(note)}
        }
        .confirmationDialog("只授权当前 Hermes 会话？",isPresented:$confirm,titleVisibility:.visible) {
            Button("同意，仅限以上字段") {
                guard canCheck,checkedHere,!dirty,let c=capability else {return}
                if NexusPersonaContract.grant(fields,server:model.serverURL,sid:sid,capability:c) {
                    grantRevision += 1; note="已授权，重启应用后需重新授权。"
                }
            }
            Button("取消",role:.cancel){}
        } message:{Text("偏好是当轮的用户资料，不修改系统指令、记忆或已经发送的消息。")}
    }
    @MainActor private func checkCapability() async {
        guard canCheck,!checking else {return}
        let origin=model.serverURL, session=sid
        capability=nil;checkedServer=origin;checkedSession=session;checking=true
        defer {checking=false}
        do {
            let c=try await model.client.decode(NexusPersonaContract.Capability.self,path:"api/dot/persona-capability")
            guard model.authenticated,model.serverURL==origin,sid==session else {return}
            capability=c;note=c.usable ? "通道支持临时偏好；尚未授权。":"当前服务器不支持独立传递临时偏好。未发送任何偏好。"
        } catch {
            guard model.serverURL==origin,sid==session else {return}
            note="未核实服务器支持此能力。偏好仍仅保存在本机。"
        }
    }
}
