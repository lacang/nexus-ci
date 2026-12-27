import Foundation
@testable import NexusCore
func runDotSettingsChecks(_ check:(Bool,String)->Void) {
    let suite="nexus.dot.settings.test."+UUID().uuidString
    guard let d=UserDefaults(suiteName:suite) else {check(false,"设置测试存储不可用");return}
    defer{d.removePersistentDomain(forName:suite)}
    let edits=[NexusDotSettings.Edit(key:"appearance",value:"深色"),NexusDotSettings.Edit(key:"quickTurns",value:"8")]
    let plan=NexusDotSettings.plan(edits,defaults:d)
    check(plan?.count==2,"真实设置注册的合法批次")
    check(plan.flatMap{NexusDotSettings.apply($0,defaults:d)} != nil && d.integer(forKey:"appearance")==2 && d.integer(forKey:"quickTurns")==8,"与原手动 UserDefaults 键一致并实际读回")
    let stale=NexusDotSettings.plan([.init(key:"appearance",value:"浅色")],defaults:d)
    d.set(0,forKey:"appearance")
    check(stale.flatMap{NexusDotSettings.apply($0,defaults:d)}==nil && d.integer(forKey:"appearance")==0,"拒绝过期提案")
    check(NexusDotSettings.plan([.init(key:"nexus.biometric",value:"false")],defaults:d)==nil,"拒绝自行关闭设备安全")
    check(NexusDotSettings.plan([.init(key:"quickTurns",value:"11")],defaults:d)==nil,"拒绝超边界数值")
    check(NexusDotSettings.plan([.init(key:"appearance",value:"深色"),.init(key:"appearance",value:"浅色")],defaults:d)==nil,"拒绝重复冲突项")
    check(NexusDotSettings.direct("设置 外观 深色",defaults:d) != nil && d.integer(forKey:"appearance")==2,"明确本人指令操作真实设置")
    check(NexusDotSettings.direct("模型建议：设置 外观 浅色",defaults:d)==nil && d.integer(forKey:"appearance")==2,"拒绝模型普通文本自动触发")
    check(NexusDotSettings.direct("把外观改成浅色",defaults:d) != nil && d.integer(forKey:"appearance")==1,"普通自然指令修改同源设置")
    check(NexusDotSettings.proposalIntent("帮我把 APP 外观换成深色，同时把正文调大") != nil,"自然多设置请求生成提案")
    check(NexusDotSettings.proposalIntent("怎么把外观改成深色？")==nil,"咨询问题不触发提案")
    let avatarPlan=NexusDotSettings.plan([.init(key:"avatar.hue",value:"雾紫")],defaults:d)
    check(avatarPlan.flatMap{NexusDotSettings.apply($0,defaults:d)} != nil && Persona.read(d.data(forKey:"dot.face") ?? Data()).hue==1,"头像颜色真实写回既有档案")
    let order=NexusDotSettings.plan([.init(key:"nexus.toolOrder",value:"settings,images")],defaults:d)
    check(order.flatMap{NexusDotSettings.apply($0,defaults:d)} != nil && d.string(forKey:"nexus.toolOrder")?.hasPrefix("settings,images")==true,"工具顺序保留原存储并补齐未提到项目")
    let remote=NexusDotNotificationPolicy(enabled:false,timezone:"Asia/Shanghai",start:"22:00",end:"08:00",minimum_priority:"high",exceptions:["error"],error:nil,compare_and_swap:true)
    let next=remote.proposal([.init(key:"notification.enabled",value:"true"),.init(key:"notification.start",value:"21:30")])
    check(next?.enabled==true && next?.start=="21:30" && next?.exceptions==["error"],"通知策略保留未修改字段")
    check(remote.proposal([.init(key:"notification.start",value:"99:00")])==nil,"拒绝非法免打扰时间")
    let raw=NexusDotSettings.schema(defaults:d)
    check(raw.contains("appearance") && !raw.contains("nexus.biometric") && !raw.contains("password"),"发现注册项但不暴露安全字段")
    let theme=NexusDotSettings.plan([.init(key:"accentIndex",value:"可可")],defaults:d)
    check(theme?.contains(where:{$0.id=="nexus.theme.followDot" && $0.after=="false"})==true,"手动主题提案同时关闭跟随Dot")
    check(theme.flatMap{NexusDotSettings.apply($0,defaults:d)} != nil && d.integer(forKey:"accentIndex")==26 && !d.bool(forKey:"nexus.theme.followDot"),"主题真实写回与主题模式一致")
    check(NexusDotSettings.plan([.init(key:"accentIndex",value:"靛蓝"),.init(key:"nexus.theme.followDot",value:"开启")],defaults:d)==nil,"拒绝手动色与跟随Dot冲突提案")
    check(NexusDotSettings.direct("打开主题色跟随Dot",defaults:d) != nil && d.bool(forKey:"nexus.theme.followDot"),"明确开启跟随Dot真实保存")
    check(NexusDotSettings.proposalIntent("/设置 调成深色并增加聊天轮数") != nil,"自由文本提案通道")
}
