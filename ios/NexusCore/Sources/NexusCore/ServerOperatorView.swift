import SwiftUI
import Foundation

private struct ServerOperatorStatus:Decodable {
    let state:String?
    let runner_uid:Int?
    let runner_is_root:Bool?
    let workspace_readable:[String:Bool]?
    let docker_available:Bool?
    let authorized_containers:[String]?
    let authorized_compose_projects:[String]?
    let auto_actions:[String]?
    let notice:String?
    let error:String?
}
private struct ServerOperatorTask:Decodable,Identifiable {
    struct Action:Decodable {
        let operation:String
        let root:String?
        let path:String?
        let container:String?
        let project:String?
        let expected_sha256:String?
        let content_sha256:String?
        let content:String?
        let task_id:String?
        var title:String {
            switch operation {
            case "write_file":return "修改文件"
            case "restore_file":return "恢复备份"
            case "container_start":return "启动容器"
            case "container_stop":return "停止容器"
            case "container_restart":return "重启容器"
            case "compose_deploy":return "部署 Compose 项目"
            default:return operation
            }
        }
        var target:String {
            if let root,let path {return root+"/"+path}
            return container ?? project ?? task_id ?? "服务器"
        }
    }
    struct Result:Decodable {
        let notice:String?
        let sha256:String?
        let backup_available:Bool?
        let command_exit:Int?
    }
    let task_id:String
    let state:String
    let action:Action
    let action_digest:String
    let created_at:Int
    let result:Result?
    var id:String { task_id }
    var statusText:String {
        switch state {
        case "awaiting_owner_confirmation":return "待你确认 · 未执行"
        case "queued":return "已提交 · 等待执行"
        case "running":return "正在执行"
        case "completed":return "实际命令/文件操作已返回"
        case "failed":return "未取得成功结果"
        case "outcome_unknown":return "执行结果未确认 · 勿自动重试"
        case "cancelled":return "已取消"
        default:return "状态未确认"
        }
    }
}
private struct ServerOperatorTasks:Decodable {let items:[ServerOperatorTask]}

struct ServerOperatorView:View {
    @ObservedObject var model:AppModel
    @State private var status:ServerOperatorStatus?
    @State private var tasks:[ServerOperatorTask]=[]
    @State private var error:String?
    @State private var notice:String?
    @State private var loading=false
    @State private var generation=UUID()
    @State private var pending:ServerOperatorTask?
    @State private var unlockPending:ServerOperatorTask?
    @State private var showUnlock=false
    @State private var loadedOrigin=""
    private var origin:String {SharedScope.fence(model,nonce:"server-operator")}
    private var ready:Bool {!origin.isEmpty && loadedOrigin==origin}

    var body:some View {
        List {
            if let error {Section{Text(error).font(.footnote).foregroundStyle(.red)}}
            if let notice {Section{Text(notice).font(.footnote).foregroundStyle(.secondary)}}
            Section("真实执行能力") {
                if ready,let status {
                    if status.state=="observed" {
                        Label("本机执行器已响应",systemImage:"checkmark.circle")
                        Text(status.runner_is_root==true ? "实际运行身份：root" :
                            "实际运行身份：UID \(status.runner_uid ?? -1) · 非 root")
                            .font(.subheadline)
                        Text(status.docker_available==true ? "Docker 真实探针通过" : "Docker 未确认可用")
                            .font(.footnote).foregroundStyle(.secondary)
                        ForEach((status.workspace_readable ?? [:]).keys.sorted(),id:\.self){name in
                            Label(name+" · "+((status.workspace_readable ?? [:])[name]==true ? "可读取":"未确认可读取"),
                                  systemImage:"folder").font(.subheadline)
                        }
                        Text("已批准容器 \(status.authorized_containers?.count ?? 0) 个；部署项目 \(status.authorized_compose_projects?.count ?? 0) 个")
                            .font(.footnote).foregroundStyle(.secondary)
                        if let notice=status.notice {Text(notice).font(.caption).foregroundStyle(.secondary)}
                    } else {
                        Label("服务器执行器未获确认授权",systemImage:"lock")
                        Text(status.error ?? "待所有者完成一次服务器接线；不显示虚构可执行能力。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else if loading {ProgressView("读取实际执行身份…")}
                else {Text("当前执行器状态未知").foregroundStyle(.secondary)}
            }
            Section("服务器任务与审批") {
                if ready {
                    if tasks.isEmpty {Text("暂无真实服务器任务").foregroundStyle(.secondary)}
                    ForEach(tasks){task in
                        taskRow(task)
                    }
                }
                Button("刷新状态与任务"){Task{await load()}}.disabled(loading)
            }
        }
        .nexusNavigationSurface()
        .navigationTitle("服务器统一执行器")
        .refreshable{await load()}
        .task(id:origin){
            generation=UUID();status=nil;tasks=[];pending=nil;unlockPending=nil;loadedOrigin="";notice=nil;error=nil;loading=false
            if !origin.isEmpty{await load()}
        }
        .confirmationDialog("批准精确服务器操作",isPresented:Binding(get:{pending != nil},set:{if !$0{pending=nil}}),titleVisibility:.visible) {
            if let pending {
                Button("确认此操作"){
                    self.pending=nil
                    if model.elevatedRemaining<=0{unlockPending=pending;showUnlock=true}
                    else{Task{await resolve(pending,true)}}
                }
            }
            Button("取消",role:.cancel){pending=nil}
        } message:{
            if let pending {Text(pending.action.title+" · "+pending.action.target+"\n操作摘要 "+pending.action_digest+"\n确认后才提交实际执行。")}
        }
        .sheet(isPresented:$showUnlock){
            UnlockSheet(model:model){
                if let task=unlockPending{unlockPending=nil;Task{await resolve(task,true)}}
            }
        }
    }
    private func taskRow(_ task:ServerOperatorTask)->some View {
        VStack(alignment:.leading,spacing:8) {
            Text(task.action.title+" · "+task.action.target).font(.headline)
            Text(task.statusText).font(.footnote).foregroundStyle(.secondary)
            Text("任务 "+task.task_id).font(.caption2).textSelection(.enabled)
            if let result=task.result {
                if let note=result.notice{Text(note).font(.caption).foregroundStyle(.secondary)}
                if result.backup_available==true{Text("已保存可恢复的旧文件备份").font(.caption)}
            }
            if task.state=="awaiting_owner_confirmation" {
                DisclosureGroup("精确操作和内容") {
                    Text("操作摘要："+task.action_digest).font(.caption2).textSelection(.enabled)
                    if let sha=task.action.expected_sha256{Text("预期文件摘要："+sha).font(.caption2).textSelection(.enabled)}
                    if let data=task.action.content{
                        Text(data).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }.font(.footnote)
                HStack{
                    Button("批准此操作"){
                        guard ready,!loading else{return}
                        pending=task
                    }.buttonStyle(.borderedProminent).disabled(loading)
                    Button("拒绝",role:.destructive){Task{await cancel(task)}}.buttonStyle(.bordered).disabled(loading)
                }
            } else if task.state=="queued" || task.state=="running" {
                Button("请求取消",role:.destructive){Task{await cancel(task)}}.buttonStyle(.bordered).disabled(loading)
            }
        }.padding(.vertical,7)
    }
    @MainActor private func load() async {
        let start=origin
        guard !start.isEmpty,!loading else{return}
        let ticket=UUID();generation=ticket;loading=true;error=nil
        defer{if generation==ticket{loading=false}}
        do{
            let client=model.client
            let value=try await client.decode(ServerOperatorStatus.self,path:"api/nexus/server-operator/status")
            let rows=try await client.decode(ServerOperatorTasks.self,path:"api/nexus/server-operator/tasks")
            guard generation==ticket,origin==start,!Task.isCancelled else{return}
            status=value;tasks=rows.items;loadedOrigin=start
        }catch{
            guard generation==ticket,origin==start else{return}
            self.error="无法核实执行器状态或任务记录。";status=nil;tasks=[];loadedOrigin=""
        }
    }
    @MainActor private func resolve(_ task:ServerOperatorTask,_ decision:Bool) async {
        let start=origin
        guard ready,!loading,tasks.contains(where:{$0.id==task.id && $0.action_digest==task.action_digest && $0.state=="awaiting_owner_confirmation"}) else{return}
        let ticket=UUID();generation=ticket;loading=true;error=nil;notice=nil
        defer{if generation==ticket{loading=false}}
        do {
            let body=model.jsonBody(["task_id":task.id,"action_digest":task.action_digest,"confirmed":decision] as [String:Any])
            let result=try await model.client.decode(ServerOperatorTask.self,path:"api/nexus/server-operator/resolve",method:"POST",body:body)
            guard generation==ticket,origin==start,!Task.isCancelled,result.id==task.id else{return}
            notice=result.statusText;loading=false;await load()
        }catch{
            guard generation==ticket,origin==start else{return}
            self.error="未取得批准回执；先刷新服务器任务状态，勿重复执行。"
        }
    }
    @MainActor private func cancel(_ task:ServerOperatorTask) async {
        let start=origin
        guard ready,!loading,tasks.contains(where:{$0.id==task.id}) else{return}
        let ticket=UUID();generation=ticket;loading=true;error=nil;notice=nil
        defer{if generation==ticket{loading=false}}
        do {
            let result=try await model.client.decode(ServerOperatorTask.self,path:"api/nexus/server-operator/cancel",method:"POST",body:model.jsonBody(["task_id":task.id]))
            guard generation==ticket,origin==start,!Task.isCancelled,result.id==task.id else{return}
            notice="已请求取消；以实际状态为准。";loading=false;await load()
        }catch{
            guard generation==ticket,origin==start else{return}
            self.error="无法确认取消回执；请刷新任务状态。"
        }
    }
}
