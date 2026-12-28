import SwiftUI

/// A project can request work only from a node whose actual authenticated
/// status, creation contract and receipt can all be checked. No generic
/// node dispatcher, inferred directory, or preceding chat is substituted.
struct NexusProjectDispatchView: View {
    @ObservedObject var model:AppModel
    let project:ProjectV2
    let server:String
    let login:String
    @State private var instruction=""
    @State private var includeLabel=false
    @State private var checking=false
    @State private var ready=false
    @State private var submitting=false
    @State private var confirming=false
    @State private var uncertain=false
    @State private var message:String?
    @State private var taskID:String?
    @State private var statusKey=UUID()
    @State private var showReceipt=false
    @State private var checkingRecent=false
    @State private var nearby:[MacTaskItem]=[]
    @State private var recentNote:String?

    private var current:Bool {
        model.authenticated && !model.locked && model.serverURL==server && model.cookie==login
    }
    private var prompt:String {
        let typed=instruction.trimmingCharacters(in:.whitespacesAndNewlines)
        guard includeLabel else { return typed }
        return "工程：\(project.displayName)（\(project.id)）\n\n" + typed
    }
    private var canSend:Bool {
        current && ready && !checking && !submitting && !uncertain && taskID==nil &&
        !instruction.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && prompt.count<=4000
    }

    var body:some View {
        Form {
            if current {
                Section {
                    LabeledContent("接收节点",value:"DSH Mac")
                    Label(checking ? "正在核对节点…" : (ready ? "已读取在线状态" : "节点未确认"),systemImage:ready ? "checkmark.circle" : "network")
                    Button("重新检查节点"){ Task{await checkNode()} }
                        .disabled(checking || submitting || taskID != nil)
                } header:{Text("目标")} footer:{Text("只派发到这个节点，不会改送到其他智能体。")}
                if taskID == nil {
                    Section {
                        TextField("希望这个节点完成什么？",text:$instruction,axis:.vertical)
                            .lineLimit(3...8)
                        Toggle("附上工程名称和编号",isOn:$includeLabel)
                        if includeLabel { Text("\(project.displayName) · \(project.id)").textSelection(.enabled) }
                    } header:{Text("任务内容")} footer:{Text("不附加聊天、文档、凭据或目录。\(prompt.count)/4000 字。")}
                    .disabled(submitting || uncertain)
                    Section {
                        Text(prompt.isEmpty ? "输入后可预览" : prompt).font(.footnote).textSelection(.enabled)
                        Button(submitting ? "正在提交…" : "派发给 DSH Mac") { confirming=true }
                            .disabled(!canSend).accessibilityIdentifier("project.dispatch.submit")
                    } header:{Text("将发送的完整内容")}
                }
                if let message { Section { Text(message).textSelection(.enabled) } }
                if uncertain {
                    Section("核对是否已创建") {
                        Button(checkingRecent ? "正在读取…" : "读取该节点最近任务"){Task{await checkRecent()}}
                            .disabled(checkingRecent)
                        if let recentNote {Text(recentNote).font(.footnote)}
                        ForEach(nearby){ item in
                            VStack(alignment:.leading) {
                                Text(item.title ?? "未命名任务")
                                Text(item.id).font(.footnote.monospaced()).textSelection(.enabled)
                            }
                        }
                    }
                }
                if let taskID {
                    Section("服务器回执") {
                        Text(taskID).font(.footnote.monospaced()).textSelection(.enabled)
                        Button("查看节点任务"){showReceipt=true}
                    }
                }
            } else {
                Text("登录或服务器已切换，不能继续派发。")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .nexusNavigationSurface().navigationTitle("从工程派发")
        .sheet(isPresented:$showReceipt){if current, let taskID {MacTaskDetailSheet(model:model,taskId:taskID)}}
        .task(id:current){ if current {await checkNode()} else { reset() } }
        .confirmationDialog("将这条任务实际提交到 DSH Mac？",isPresented:$confirming,titleVisibility:.visible){
            Button("确认派发"){ Task{await send()} }
            Button("取消",role:.cancel){}
        } message: { Text("节点收到后可能立即执行。只发送上面预览的内容。") }
    }
    private func reset(){
        statusKey=UUID();ready=false;checking=false;submitting=false
        confirming=false;uncertain=false;message=nil;taskID=nil;instruction="";includeLabel=false
        checkingRecent=false;showReceipt=false;nearby=[];recentNote=nil
    }
    private func checkNode() async {
        guard current, !submitting else {return}
        let key=UUID();statusKey=key;checking=true;ready=false
        defer { if statusKey==key {checking=false} }
        do {
            let receipt:MacStatus=try await model.client.decode(MacStatus.self,path:"api/dsh-mac/status")
            guard current, statusKey==key, !Task.isCancelled else{return}
            ready=receipt.online==true && receipt.bridge?.ok==true && receipt.dsh?.running==true
            if !uncertain && taskID==nil {message=ready ? nil : "未确认节点和 DSH 同时在线，未派发。"}
        } catch {
            guard current, statusKey==key else {return}
            if !uncertain && taskID==nil {message="无法读取节点状态，未派发。"}
        }
    }
    private func checkRecent() async {
        guard current, uncertain, !checkingRecent else {return}
        checkingRecent=true
        defer {if current {checkingRecent=false}}
        do {
            let rows:MacTasksResponse=try await model.client.decode(MacTasksResponse.self,path:"api/dsh-mac/tasks")
            guard current, !Task.isCancelled else{return}
            guard let list=rows.tasks else {nearby=[];recentNote="未取得节点任务清单。";return}
            var seen=Set<String>()
            nearby=Array(list.filter{ !$0.id.isEmpty && seen.insert($0.id).inserted }.prefix(10))
            recentNote=nearby.isEmpty ? "节点清单为空，仍不能断定上次没有接单。" : "只显示节点返回的前十条，请按标题和编号核对。未自动认领其中任何一条。"
        } catch {
            guard current else {return}
            nearby=[];recentNote="未能取得节点清单，不能推断上次结果。"
        }
    }
    private func send() async {
        guard canSend else {return}
        let client=model.client, text=prompt
        submitting=true;message=nil
        defer { if current {submitting=false} }
        do {
            let body=try JSONEncoder().encode(["prompt":text])
            let receipt:MacTaskDetail=try await client.decode(MacTaskDetail.self,path:"api/dsh-mac/tasks",method:"POST",body:body)
            guard current else {return}
            guard let id=receipt.task?.id, (1...64).contains(id.utf8.count),
                  id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0==45 || $0==95 }) else {
                uncertain=true;message="回执缺少有效的任务编号。可能已接单，请先去 DSH Mac 任务列表核对，不要重复派发。";return
            }
            taskID=id;message="DSH Mac 已接单，不代表任务已完成。"
        } catch {
            guard current else {return}
            if let api=error as? APIError, let code=api.statusCode, [400,401,403,422].contains(code) {
                if code==401 { model.handleUnauthorized() }
                message="节点拒绝了请求（HTTP \(code)），未确认接单。"
            } else {
                uncertain=true;message="没收到可核对的回执，任务可能已经创建。先去 DSH Mac 的任务列表核对，不要重复派发。"
            }
        }
    }
}
