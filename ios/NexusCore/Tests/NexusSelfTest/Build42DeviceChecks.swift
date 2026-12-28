import Foundation
import NexusCore

/// Reconstructed payload *shapes* from the Build41 screenshots and confirmed server parsers.
/// They are synthetic regression fixtures; no personal device content or live response is stored.
func runBuild42DeviceChecks(_ check:(Bool,String)->Void){
    func decode<T:Decodable>(_ t:T.Type,_ json:String)->T?{try? JSONDecoder().decode(t,from:Data(json.utf8))}
    func roundTrip<T:Codable>(_ t:T.Type,_ model:T?)->T?{guard let model,let data=try? JSONEncoder().encode(model) else{return nil};return try? JSONDecoder().decode(t,from:data)}
    let mac=decode(MacPanel.self,#"{"online":true,"hostname":"Mac","os":"macOS","codex":{"version":"codex-cli 0.1","auth":"logged_in:ChatGPT"},"dsh":{"running":true},"metrics":{"memory":{"used":1024}},"services":[{"label":"bridge","status":"running"}]}"#)
    check(mac?.online==true && mac?.codex?.auth==true && mac?.codex?.authDisplay=="已认证","Mac 真机错误形状 codex.auth 字符串可解码")
    check(mac?.services?.first?.label=="bridge" && mac?.dsh?.running==true && mac?.decodeWarnings.isEmpty==true,"Mac 其他有效区块与状态保留")
    let cloud=decode(ServerPanel.self,#"{"online":true,"hostname":"cloud","images":[{"repo":"nexus","tag":"test","size":"1.23GB","id":"abc"}],"containers":[{"name":"bridge","state":"running"}],"metrics":{"cpu":{"cores":4},"memory":{"total":8192}}}"#)
    check(cloud?.online==true && cloud?.images?.first?.sizeText=="1.23GB" && cloud?.images?.first?.size==nil,"服务器真机错误形状 images[0].size 保留单位文本")
    check(cloud?.containers?.first?.name=="bridge" && cloud?.metrics?.cpu?.cores==4 && cloud?.decodeWarnings.isEmpty==true,"服务器详情其余区块正常")
    for (json,wanted) in [("true",Optional(true)),("false",Optional(false)),("\"true\"",Optional(true)),("\"false\"",Optional(false)),("\"not_logged_in\"",Optional(false)),("\"logged_in\"",Optional(true)),("\"logged_in:API key\"",Optional(true)),("\"chatgpt\"",Optional(true)),("\"api_key\"",Optional(true)),("null",nil),("\"unknown\"",nil),("1",nil),("{}",nil),("\"logged_in:\"",nil),("\"logged_in:secret-looking-string\"",nil)] as [(String,Bool?)] {
        let status=decode(CodexStatus.self,"{\"online\":true,\"auth\":"+json+"}")
        let nested=decode(MacCodexInfo.self,"{\"auth\":"+json+"}")
        check(status != nil && nested != nil && status?.auth==wanted && nested?.auth==wanted,"认证 schema 兼容 \(json)")
        if wanted==nil {check(status?.authDisplay=="认证状态未知","未知认证不显示已认证或未认证")}
    }
    let badAuth=decode(MacCodexInfo.self,#"{"version":"1","auth":"logged_in:\u0000bad"}"#)
    check(badAuth?.auth==nil && badAuth?.authText==nil,"控制字符认证不得成为有效凭据或留存")
    let old=decode(ServerPanel.self,#"{"images":[{"size":1024},{"size":"2048"},{"size":"12 MiB"},{"size":null},{"size":-1},{"size":"-1 GB"},{"size":"secret:value"},{"size":{"bad":true}}],"backups":[{"path":"test","size":"10MB"}]}"#)
    check(old?.images?.count==8 && old?.images?[0].size==1024 && old?.images?[1].size==2048 && old?.images?[1].sizeText=="2048","旧数值及数字字符串保留")
    check(old?.images?[2].size==nil && old?.images?[2].sizeText=="12 MiB","二进制单位不擅自换算")
    check(old?.images?[3].size==nil && old?.images?[3].sizeText==nil && old?.images?[3].sizeUnavailable==false,"null 不作零值")
    check(old?.images?.suffix(4).allSatisfy{$0.size==nil && $0.sizeText==nil && $0.sizeUnavailable}==true && old?.decodeWarnings.contains("images.size")==true,"负值、恶意文本和结构错误不显示假体积")
    check(old?.backups?.first?.sizeText=="10MB" && old?.backups?.first?.size==nil,"备份体积兼容相同真实单位协议")
    let broken=decode(ServerPanel.self,#"{"online":"unknown","images":[{"repo":"valid","size":"2GB"},null,42,{"repo":"other","size":"3GB"}],"services":"old bad field","metrics":{"cpu":{"cores":4},"disk":"old bad section","memory":{"total":8192}},"actions_allowed":["read_status",7],"containers":[{"name":"valid"}]}"#)
    check(broken?.online==nil && broken?.decodeWarnings.contains("online")==true && broken?.actions_allowed==nil,"错误在线状态/授权动作 fail closed")
    check(broken?.images?.map{$0.repo ?? ""}==["valid","other"] && broken?.decodeWarnings.contains("images[1]")==true && broken?.decodeWarnings.contains("images[2]")==true,"坏数组行局部隔离")
    check(broken?.services==nil && broken?.decodeWarnings.contains("services")==true && broken?.containers?.first?.name=="valid","坏 section 不让全页失败")
    check(broken?.metrics?.disk==nil && broken?.metrics?.cpu?.cores==4 && broken?.metrics?.memory?.total==8192 && broken?.decodeWarnings.contains("metrics.disk")==true,"坏磁盘 section 不抹掉 CPU/内存")
    let badMac=decode(MacPanel.self,#"{"online":null,"codex":{"auth":"unknown"},"dsh":123,"projects":[{"name":"test"}],"processes":[null,{"name":"valid","pid":1}],"actions_allowed":{"allow":true},"capabilities":[{"name":"bad","available":{}},{"name":"visible","available":null}]}"#)
    check(badMac?.online==nil && badMac?.dsh==nil && badMac?.codex?.auth==nil && badMac?.projects?.count==1 && badMac?.actions_allowed==nil,"Mac 缺失/旧 schema 独立收敛")
    check(badMac?.processes?.first?.name=="valid" && badMac?.capabilities?.first?.available==nil && badMac?.decodeWarnings.contains("capabilities[0]")==true,"Mac 保留合法行，不把未知能力作可用")
    let cloudBack=roundTrip(ServerPanel.self,cloud),macBack=roundTrip(MacPanel.self,mac)
    check(cloudBack?.images==cloud?.images && cloudBack?.metrics?.cpu==cloud?.metrics?.cpu,"服务器单位编码再解码保持")
    check(macBack?.codex==mac?.codex && macBack?.dsh==mac?.dsh,"Mac 真实认证字串编码再解码保持")
    check(JSONValue.number(1e100).intValue==nil && JSONValue.number(1e100).stringValue != nil && JSONValue.string("nan").doubleValue==nil,"极端监控数值不触发 Int 溢出或 NaN 进度")
    check(nexusDeviceWarningLabel("metrics.disk")=="磁盘" && nexusDeviceWarningLabel("images[1]")=="镜像","兼容警告可读中文")

    let now=Date(timeIntervalSince1970:1_800_000_000)
    let stamp=1_800_000_000_000
    check(NexusOperationsPresentation.resourceState(online:true,fetched:stamp,values:[nil,74,40],receive:nil,send:nil,now:now) == .partial,"Mac CPU/network absent cannot imply normal")
    check(NexusOperationsPresentation.resourceState(online:true,fetched:stamp,values:[55,51,60,28],receive:12,send:22,now:now) == .moderate,"All measured metrics valid")
    check(NexusOperationsPresentation.resourceState(online:true,fetched:stamp,values:[5,51,60],receive:0,send:0,now:now) == .idle,"Measured CPU low, network zero is valid")
    check(NexusOperationsPresentation.resourceState(online:true,fetched:stamp,values:[95,nil,40],receive:nil,send:nil,now:now) == .critical,"Measured dangerous pressure wins over missing metrics")
    check(NexusOperationsPresentation.resourceState(online:true,fetched:stamp-180_000,values:[5,10,10],receive:0,send:0,now:now) == .stale,"Old sample not current green")
    check(NexusOperationsPresentation.serviceTarget(.init(type:"device",id:"dsh"))?.id == "server","DSH service uses server diagnostic panel, not generic hardware endpoint")
    check(NexusOperationsPresentation.serviceTarget(.init(type:"device",id:"dsh-mac"))?.id == "mac","Mac DSH uses Mac panel")
    check(NexusOperationsPresentation.serviceTarget(.init(type:"device",id:"made_up")) == nil,"Unknown device cannot launch generic hardware endpoint")
    let oldAlarm=decode(AttentionItem.self,#"{"id":"n1","source":"dsh","kind":"alert","resolved":false,"need_user":true,"ts":1700000000000}"#)
    let pending=decode(AttentionItem.self,#"{"id":"n2","source":"dsh","kind":"approval","resolved":false,"need_user":true,"ts":1700000000000}"#)
    let resolved=decode(AttentionItem.self,#"{"id":"n3","source":"taiyi","kind":"incident","resolved":true,"need_user":true}"#)
    if let oldAlarm,let pending,let resolved {
        check(!NexusOperationsPresentation.actionable(oldAlarm) && NexusOperationsPresentation.historical(oldAlarm,now:now),"Old legacy alarm is archived, not user action or recovery")
        check(NexusOperationsPresentation.actionable(pending) && !NexusOperationsPresentation.historical(pending,now:now),"Durable approval stays pending despite age")
        check(!NexusOperationsPresentation.actionable(resolved) && NexusOperationsPresentation.historical(resolved,now:now),"Confirmed resolved incident archived")
    } else {check(false,"Ops fixtures decode")}
    check(NexusOperationsPresentation.taskStatus("running")=="运行中" && NexusOperationsPresentation.taskStatus("completed")==nil,"Only actual active task statuses displayed")
}
