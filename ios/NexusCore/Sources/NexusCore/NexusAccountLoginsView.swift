import SwiftUI

struct NexusAccountLoginsView: View {
    @ObservedObject var model:AppModel
    private struct Origin:Hashable { let server:String; let login:String }
    private struct Selection:Identifiable {
        let id=UUID()
        let row:NexusAccountLogin
        let origin:Origin
    }
    @State private var rows=[NexusAccountLogin]()
    @State private var includesLegacy:Bool?
    @State private var listedOrigin:Origin?
    @State private var reading:UUID?
    @State private var writing:UUID?
    @State private var selection:Selection?
    @State private var password=""
    @State private var result:String?
    @State private var problem:String?
    @State private var readProblem:String?
    private var origin:Origin? {
        guard model.authenticated, !model.locked, let cookie=model.cookie, !cookie.isEmpty else {return nil}
        return .init(server:model.serverURL,login:cookie)
    }
    private var available:Bool { listedOrigin != nil && listedOrigin == origin }

    var body: some View {
        List {
            Section {
                Text("这里管理天枢账号的登录，不是聊天记录、原版 DSH 登录或硬件配对。服务端没有返回机型和位置。")
                    .font(NexusFont.footnote).foregroundStyle(.secondary)
                if let result { Label(result,systemImage:"checkmark.circle") }
                if let readProblem { Label(readProblem,systemImage:"exclamationmark.triangle").foregroundStyle(Color.nexusWarning) }
                if let problem { Label(problem,systemImage:"exclamationmark.triangle").foregroundStyle(Color.nexusWarning) }
            }
            Section("登录会话") {
                if let origin, available {
                    if rows.isEmpty { Text("服务端未返回可列出的登录。").foregroundStyle(.secondary) }
                    ForEach(rows) { r in
                        VStack(alignment:.leading,spacing:5) {
                            Label(r.current ? "当前登录（本机）" : "其他登录 · " + r.shortCode,systemImage:r.current ? "iphone" : "person.crop.circle")
                            Text("登录："+nexusClock(r.created_at)+"　到期："+nexusClock(r.expires_at))
                                .font(NexusFont.caption).foregroundStyle(.secondary)
                            if r.current { Text("要退出本机，请使用设置底部的「退出登录」。").font(NexusFont.caption).foregroundStyle(.secondary) }
                            else {
                                Button("撤销此登录",role:.destructive) {
                                    guard available, self.origin == origin, writing == nil, reading == nil,
                                          rows.contains(where:{ $0.id == r.id && !$0.current }) else {return}
                                    password=""; selection = .init(row:r,origin:origin)
                                }.buttonStyle(.borderless).disabled(writing != nil || reading != nil)
                                    .accessibilityLabel("撤销登录，编号尾号 "+r.shortCode)
                            }
                        }.padding(.vertical,3)
                    }
                    if includesLegacy == false { Text("列表不包含旧版登录；没有列出不等于已经撤销。").font(NexusFont.caption).foregroundStyle(.secondary) }
                } else if reading != nil { LoadingRow("正在读取服务器登录列表…") }
                else if origin == nil { Text("先登录并解锁天枢。") }
                Button { Task { await reload() } } label: { Label("重新获取列表",systemImage:"arrow.clockwise") }
                    .disabled(origin == nil || reading != nil || writing != nil)
            }
        }
        .navigationTitle("天枢登录设备")
        .task(id:origin) {
            rows=[]; includesLegacy=nil; listedOrigin=nil
            selection=nil; password=""; reading=nil; writing=nil; result=nil; problem=nil; readProblem=nil
            await reload()
        }
        .refreshable { await reload() }
        .sheet(item:$selection,onDismiss:{password=""}) { chosen in
            NavigationStack {
                Form {
                    Section("确认撤销这个登录？") {
                        Text("编号尾号 "+chosen.row.shortCode+"，登录于 "+nexusClock(chosen.row.created_at)+"。该登录将无法继续访问天枢，需要重新登录。")
                        SecureField("输入天枢登录口令",text:$password)
                    }
                    Section {
                        Button("验证口令并撤销此登录",role:.destructive) {
                            guard writing == nil, selection?.id == chosen.id, !password.isEmpty else {return}
                            let secret=password; password=""
                            let request=UUID(); writing=request; selection=nil
                            Task { @MainActor in await revoke(chosen,secret:secret,request:request) }
                        }.disabled(writing != nil || password.isEmpty || chosen.origin != origin)
                        Button("取消",role:.cancel) { password=""; selection=nil }
                    }
                }.navigationTitle("撤销其他登录")
            }
        }
        .overlay(alignment:.bottom) {
            if writing != nil { Label("正在验证并向服务器请求撤销…",systemImage:"hourglass").font(.footnote).padding(10).background(.regularMaterial,in:Capsule()).allowsHitTesting(false) }
        }
    }

    @MainActor private func reload() async {
        guard let target=origin, reading == nil, writing == nil else {return}
        let request=UUID(); reading=request; readProblem=nil
        defer { if reading == request { reading=nil } }
        do {
            let response=try await model.client.decode(NexusAccountLoginList.self,path:"api/security/sessions")
            guard !Task.isCancelled, target==origin, reading==request else {return}
            guard response.valid else {throw APIError.invalidResponse}
            rows=response.sessions; includesLegacy=response.includes_legacy; listedOrigin=target
        } catch {
            guard !Task.isCancelled, target==origin, reading==request else {return}
            rows=[]; includesLegacy=nil; listedOrigin=nil
            if (error as? APIError)?.statusCode == 404 { readProblem="此服务器暂未提供登录设备列表。" }
            else { readProblem="无法读取登录设备，请重新获取；登录过期时请重新登录。" }
        }
    }

    @MainActor private func revoke(_ chosen:Selection, secret:String, request:UUID) async {
        func valid() -> Bool {
            writing==request && chosen.origin==origin && available && chosen.row.validHandle && !chosen.row.current &&
            rows.contains { $0.id==chosen.row.id && !$0.current }
        }
        guard valid() else { if writing==request {writing=nil}; return }
        let client=model.client
        result=nil; problem=nil
        var sendingRevoke=false
        do {
            let body=try JSONSerialization.data(withJSONObject:["password":secret])
            let unlocked=try await client.decode(NexusAccountElevation.self,path:"api/security/unlock",method:"POST",body:body)
            guard valid() else { if writing==request {writing=nil}; return }
            guard unlocked.confirmed else {throw APIError.invalidResponse}
            sendingRevoke=true
            let receipt=try await client.decode(NexusAccountRevokeReceipt.self,path:"api/security/sessions/"+chosen.row.id+"/revoke",method:"POST")
            guard valid() else { if writing==request {writing=nil}; return }
            guard receipt.confirmed else {throw APIError.invalidResponse}
            result="服务器已确认撤销尾号 "+chosen.row.shortCode+" 的登录。"
        } catch {
            guard chosen.origin==origin, writing==request else {return}
            switch (error as? APIError)?.statusCode {
            case 401: problem = sendingRevoke ? "本机登录已失效；未确认撤销。" : "口令验证未通过或登录已过期，未发送撤销请求。"
            case 403: problem = "服务器拒绝本次操作，未确认撤销。"
            case 404: problem = sendingRevoke ? "目标登录已不存在，未记为本次撤销成功。" : "服务器不支持此验证入口。"
            case 503: problem = "服务器暂时无法确认撤销。请先重新获取列表，不要连续重复提交。"
            default: problem = sendingRevoke ? "没有收到有效撤销回执，先查看最新列表。" : "没有完成口令验证，未发送撤销请求。"
            }
        }
        if writing==request { writing=nil; await reload() }
    }
}
