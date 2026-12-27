import Foundation
import SwiftUI
@testable import NexusCore

var failures = 0
var checks = 0
func check(_ cond: Bool, _ name: String) {
    checks += 1
    if !cond { failures += 1; print("FAIL: \(name)") }
}
func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T? {
    try? JSONDecoder().decode(T.self, from: Data(json.utf8))
}

do {
    let origin = MobileSite.parse("https://example.com:8082/dsh/")!
    for bad in ["http://example.com", "https://u:p@example.com","https://example.com/m/api/", "https://example.com/?key=x","https://example.com/#token=x"] {
        check(MobileSite.parse(bad)==nil, "网页入口拦截不合规地址")
    }
    check(MobileSite.permits(URL(string:"https://example.com:8082/chat")!,home:origin),"当前站点")
    check(!MobileSite.permits(URL(string:"https://example.com/chat")!,home:origin),"端口隔离")
    check(!MobileSite.permits(URL(string:"https://example.com.evil:8082/chat")!,home:origin),"域名隔离")
    check(MobileSite.permits(URL(string:"blob:https://example.com:8082/file")!,home:origin),"下载本站文件")
    check(Set(MobileSite.allCases.map{$0.storeID}).count == 3,"网页存储隔离")
}
// DSH mobile origin policy
do {
    check(DSHMobileSite.accepts(DSHMobileSite.home), "DSH home")
    check(DSHMobileSite.accepts(DSHMobileSite.pairing), "DSH pairing")
    let host = DSHMobileSite.home.host!
    for url in ["http://"+host, "https://"+host+".invalid", "https://"+host+":8443",
                "https://user@"+host, "https://"+host+"@invalid.example", "file:///tmp/x"] {
        check(!DSHMobileSite.accepts(URL(string: url)!), "DSH reject foreign origin")
    }
    check(DSHMobileSite.localBlob(URL(string: "blob:https://"+host+"/x")!), "DSH local file")
    check(!DSHMobileSite.localBlob(URL(string: "blob:https://invalid.example/x")!), "DSH foreign file")
}

// MARK: SSE 解析
do {
    var p = SSEParser()
    check(p.feed(line: ": ping") == nil, "SSE 注释忽略")
    check(p.feed(line: "id: 12") == nil, "SSE id 不立即产出")
    check(p.feed(line: "event: task") == nil, "SSE event 不立即产出")
    check(p.feed(line: "data: {\"seq\":12}") == nil, "SSE data 不立即产出")
    let f = p.feed(line: "")
    check(f?.id == "12" && f?.event == "task" && f?.data == "{\"seq\":12}", "SSE 帧解析")
    check(p.feed(line: "") == nil, "SSE 空行不重复产出")
    _ = p.feed(line: "data: line1\r")
    _ = p.feed(line: "data: line2\r")
    let g = p.feed(line: "\r")
    check(g?.data == "line1\nline2", "SSE 多行/CRLF")
    _ = p.feed(line: "data:{\"a\":1}")
    check(p.feed(line: "")?.data == "{\"a\":1}", "SSE 无空格 data")
}

// MARK: JSONValue
do {
    let raw = "{\"a\":1,\"b\":\"x\",\"c\":true,\"d\":null,\"e\":[1,2]}"
    let v = try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
    check(v["a"]?.intValue == 1, "JSON 数字")
    check(v["b"]?.stringValue == "x", "JSON 字符串")
    check(v["c"]?.boolValue == true, "JSON 布尔")
    check(v["e"]?.arrayValue?.count == 2, "JSON 数组")
    check(v["missing"] == nil, "JSON 缺失键")
    check(v.displayText.contains("a: 1"), "JSON displayText")
    check(v.prettyText.contains("\n"), "JSON prettyText")
}

// MARK: SSE 事件（模型 / 智能体 / 旧版）
do {
    let done = decode(StreamEvent.self, "{\"type\":\"done\",\"message\":{\"content\":\"回答\",\"model\":\"deepseek-flash\"},\"usage\":{\"input\":3,\"output\":5,\"total\":8}}")
    check(done?.type == "done", "StreamEvent done 类型")
    check(done?.messageText == "回答", "StreamEvent message 对象 content")
    check(done?.messageModel == "deepseek-flash", "StreamEvent message model")
    check(done?.usage?.total == 8, "StreamEvent usage")
    let legacy = decode(StreamEvent.self, "{\"type\":\"done\",\"message\":\"旧版文本\"}")
    check(legacy?.messageText == "旧版文本", "StreamEvent message 字符串")
    let delta = decode(StreamEvent.self, "{\"type\":\"delta\",\"text\":\"逐字\"}")
    check(delta?.text == "逐字", "StreamEvent delta")
    let tool = decode(StreamEvent.self, "{\"type\":\"tool\",\"name\":\"bash\",\"phase\":\"started\"}")
    check(tool?.name == "bash" && tool?.phase == "started", "StreamEvent tool")
    let deliver = decode(StreamEvent.self, "{\"type\":\"deliverable\",\"deliverable\":{\"name\":\"r.md\",\"text\":\"ok\"}}")
    check(nexusDeliverableFrom(deliver?.deliverable)?.name == "r.md", "StreamEvent deliverable")
}

// MARK: 供应商 / 模型会话
do {
    let raw = "{\"id\":\"deepseek\",\"name\":\"DeepSeek\",\"kind\":\"openai_compatible\",\"base_url\":\"https://api.deepseek.com/v1\",\"configured\":true,\"key_source\":\"file\",\"key_hint\":\"sk-…abcd\",\"models\":[\"deepseek-flash\"],\"selected_model\":\"deepseek-flash\",\"enabled\":true,\"custom\":false,\"test\":{\"ok\":true,\"latency_ms\":88,\"at\":1798000000000,\"error\":null},\"note\":null}"
    let p = decode(Provider.self, raw)
    check(p?.id == "deepseek" && p?.isConfigured == true, "Provider 基础字段")
    check(p?.key_hint == "sk-…abcd" && p?.keySourceLabel == "本机密钥文件", "Provider key_hint / key_source")
    check(p?.test?.ok == true && p?.test?.latency_ms == 88, "Provider test 状态")
    check(p?.models?.first == "deepseek-flash" && p?.isCustom == false, "Provider 模型列表")
    let resp = decode(ProvidersResponse.self, "{\"providers\":[],\"presets\":[\"deepseek\",\"hunyuan\",\"doubao\",\"openai\",\"grok\"]}")
    check(resp?.presets?.count == 5, "ProvidersResponse presets")
    let sess = decode(ChatSessionInfo.self, "{\"id\":\"s1\",\"provider\":\"deepseek\",\"title\":\"新对话\",\"model\":\"deepseek-flash\",\"created_at\":1,\"updated_at\":2,\"message_count\":3}")
    check(sess?.title == "新对话" && sess?.model == "deepseek-flash" && sess?.message_count == 3, "ChatSessionInfo 解码")
    let hist = decode(ChatHistoryResponse.self, "{\"session\":{\"id\":\"s1\"},\"messages\":[{\"id\":\"m1\",\"role\":\"user\",\"content\":\"hi\",\"ts\":1},{\"id\":\"m2\",\"role\":\"assistant\",\"content\":\"yo\",\"ts\":2,\"model\":\"m\"}],\"usage\":{\"input\":1,\"output\":2,\"total\":3}}")
    check(hist?.messages?.count == 2 && hist?.messages?.last?.content == "yo", "ChatHistoryResponse 解码")
    check(hist?.usage?.total == 3, "ChatHistoryResponse usage")
    let img = ChatImagePayload(media_type: "image/png", data: "AAA")
    let imgData = try? JSONEncoder().encode(img)
    let imgStr = imgData.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    let imgRound = imgData.flatMap { try? JSONDecoder().decode(ChatImagePayload.self, from: $0) }
    check(imgStr.contains("media_type") && imgRound == img, "ChatImagePayload 编码")
    let testResp = decode(ProviderTestResponse.self, "{\"ok\":false,\"error\":\"未配置 API Key\",\"latency_ms\":0,\"models\":[]}")
    check(testResp?.ok == false && testResp?.error == "未配置 API Key", "ProviderTestResponse 失败")
}

// MARK: Dot
do {
    let status = decode(DotStatus.self, "{\"online\":true,\"agent\":\"hermes\",\"session_id\":\"api_dot_1\",\"session_title\":\"Dot\",\"session_created_at\":1798000000000,\"memory\":{\"files\":[{\"name\":\"USER.md\",\"path\":\"/example/data/memories/USER.md\",\"updated_at\":1,\"facts\":[\"喜欢简洁\"]}],\"updated_at\":1},\"counts\":{\"active_tasks\":1,\"scheduled_tasks\":2,\"attention\":3},\"fetched_at\":1798000000000}")
    check(status?.online == true && status?.session_id == "api_dot_1", "DotStatus 会话")
    check(status?.counts?.active_tasks == 1 && status?.counts?.attention == 3, "DotStatus counts")
    check(status?.memory?.files?.first?.facts?.first == "喜欢简洁", "DotStatus memory")
    let briefing = decode(DotBriefing.self, "{\"summary\":{\"active_tasks\":1,\"scheduled_tasks\":2,\"attention_count\":1},\"items\":[{\"id\":\"a1\",\"source\":\"taiyi\",\"kind\":\"incident\",\"severity\":\"high\",\"title\":\"服务异常\",\"what\":\"进程退出\",\"impact\":\"不可用\",\"resolved\":false,\"taiyi_actions\":[\"已重启\"],\"need_user\":true,\"how_to_handle\":\"确认服务\",\"target\":{\"type\":\"device\",\"id\":\"server\"},\"ts\":1}]}")
    check(briefing?.summary?.attention_count == 1 && briefing?.items?.count == 1, "DotBriefing 解码")
    check(briefing?.items?.first?.target?.type == "device" && briefing?.items?.first?.target?.id == "server", "DotBriefing target")
    let mem = decode(DotMemory.self, "{\"files\":[{\"name\":\"USER.md\",\"updated_at\":1,\"facts\":[\"喜欢简洁\",\"早上喝咖啡\"]},{\"name\":\"MEMORY.md\",\"updated_at\":2,\"facts\":[\"项目在推进\"]}]}")
    check(DotMemorySearch.filter(mem, query: "咖啡").count == 1, "记忆搜索命中")
    check(DotMemorySearch.filter(mem, query: "咖啡").first?.facts?.count == 1, "记忆搜索过滤条目")
    check(DotMemorySearch.filter(mem, query: "").count == 2, "记忆空搜索返回全部")
    check(DotMemorySearch.filter(mem, query: "不存在").isEmpty, "记忆无匹配")
    let dotSess = decode(DotSessionResponse.self, "{\"session\":{\"id\":\"api_dot_2\",\"title\":\"Dot\"}}")
    check(dotSess?.session?.id == "api_dot_2", "DotSessionResponse 解码")
    check(AppModel.appVersion == "0.9.0", "客户端版本 0.9.0")
}

// MARK: DSH Server
do {
    let st = decode(DshStatus.self, "{\"online\":true,\"version\":\"1.2.3\",\"plugin_version\":\"0.4.0\",\"workspaces_count\":2,\"sessions_count\":5,\"capabilities\":[\"files\",\"sessions\"],\"fetched_at\":1}")
    check(st?.online == true && st?.version == "1.2.3" && st?.capabilities?.count == 2, "DshStatus 解码")
    let ws = decode(WorkspacesResponse.self, "{\"workspaces\":[{\"id\":\"w1\",\"path\":\"/example/data/nexus\",\"title\":\"Nexus\",\"session_ids\":[\"s1\"]}]}")
    check(ws?.workspaces?.first?.path == "/example/data/nexus" && ws?.workspaces?.first?.session_ids?.count == 1, "DSH workspaces 解码")
    let dir = decode(DirectoryListing.self, "{\"path\":\"/example/data\",\"parent\":\"/example\",\"dirs\":[{\"name\":\"nexus\",\"path\":\"/example/data/nexus\"}],\"files\":[{\"name\":\"a.txt\",\"path\":\"/example/data/a.txt\",\"size\":10,\"mtime_ms\":1,\"mime\":\"text/plain\"}]}")
    check(dir?.dirs?.count == 1 && dir?.files?.first?.size == 10 && dir?.parent == "/example", "DSH 目录解码")
    let file = decode(FileContent.self, "{\"path\":\"/example/data/a.txt\",\"name\":\"a.txt\",\"size\":5,\"mime\":\"text/plain\",\"content\":\"hello\",\"encoding\":\"utf-8\",\"truncated\":false}")
    check(file?.content == "hello" && file?.truncated == false, "DSH 文件解码")
    let models = decode(DshModelsResponse.self, "{\"default\":{\"provider\":\"deepseek\",\"model\":\"deepseek-flash\",\"reasoning_effort\":\"high\"},\"groups\":[{\"provider\":\"deepseek\",\"models\":[{\"id\":\"deepseek-flash\",\"name\":\"Flash\",\"context_window\":64000}]}],\"count\":1}")
    check(models?.default?.model == "deepseek-flash" && models?.groups?.first?.models?.first?.context_window == 64000 && models?.count == 1, "DSH models 解码")
    let cfgRaw = try JSONDecoder().decode(JSONValue.self, from: Data("{\"config\":{\"provider\":\"deepseek\",\"model\":\"deepseek-flash\",\"reasoning_effort\":\"high\"}}".utf8))
    let cfg = nexusExtractDshConfig(cfgRaw)
    check(cfg.provider == "deepseek" && cfg.model == "deepseek-flash" && cfg.reasoning_effort == "high", "DSH session-config 解析")
    let sched = decode(DshSchedulesResponse.self, "{\"items\":[{\"id\":\"j1\",\"title\":\"日报\",\"status\":\"active\",\"enabled\":true,\"running\":false,\"schedule\":\"FREQ=DAILY\",\"next_run_at\":1,\"last_run_at\":null}]}")
    check(sched?.items?.first?.title == "日报" && sched?.items?.first?.enabled == true, "DSH schedules 解码")
    let usage = decode(DshUsageResponse.self, "{\"usage\":{\"inputTokens\":10,\"outputTokens\":20}}")
    check(usage?.usage?["inputTokens"]?.intValue == 10, "DSH usage 解码")
}

// MARK: DSH Mac
do {
    let st = decode(MacStatus.self, "{\"online\":true,\"host\":\"MacBook-Pro\",\"os\":\"macOS\",\"bridge\":{\"ok\":true,\"version\":\"2\"},\"dsh\":{\"running\":true,\"version\":\"0.4\"},\"codex\":{\"version\":\"1.0\",\"auth\":true},\"workspaces_count\":2,\"capabilities\":[{\"name\":\"files\",\"available\":false,\"detail\":\"文件浏览\",\"reason\":\"桥接离线\"}]}")
    check(st?.online == true && st?.bridge?.ok == true, "MacStatus 解码")
    check(st?.capabilities?.first?.available == false && st?.capabilities?.first?.reason == "桥接离线", "MacStatus 能力不可用原因")
    let task = decode(MacTaskDetail.self, "{\"task\":{\"id\":\"t1\",\"title\":\"构建\",\"prompt\":\"swift build\",\"status\":\"running\",\"created_at\":1,\"started_at\":2,\"finished_at\":null,\"cwd\":\"/tmp\",\"exit_code\":null,\"output_excerpt\":\"...\",\"error\":null},\"events\":[{\"seq\":1,\"ts\":5,\"type\":\"stage\",\"text\":\"编译中\"}]}")
    check(task?.task?.status == "running" && task?.events?.first?.text == "编译中", "MacTaskDetail 解码")
    let models = decode(MacModelsResponse.self, "{\"models\":[{\"id\":\"m1\",\"name\":\"模型\",\"provider\":\"deepseek\"}],\"default\":\"m1\",\"note\":\"来自配置\"}")
    check(models?.models?.first?.id == "m1" && models?.default == "m1" && models?.note == "来自配置", "MacModelsResponse 解码")
    let sched = decode(MacSchedulesResponse.self, "{\"items\":[{\"name\":\"com.nexus.job\",\"source\":\"launchd\",\"schedule\":\"daily\",\"status\":\"loaded\",\"last_exit\":0,\"path\":\"/tmp/a.plist\"}]}")
    check(sched?.items?.first?.source == "launchd" && sched?.items?.first?.last_exit == 0, "MacSchedules 解码")
}

// MARK: Codex
do {
    let st = decode(CodexStatus.self, "{\"online\":true,\"version\":\"0.1\",\"auth\":true,\"detail\":\"SSH ok\",\"latency_ms\":42,\"source\":\"SSH codex app-server\"}")
    check(st?.online == true && st?.auth == true && st?.latency_ms == 42, "CodexStatus 解码")
    let sessions = decode(CodexSessionsResponse.self, "{\"sessions\":[{\"id\":\"c1\",\"title\":\"工作\",\"live\":true,\"created_at\":1,\"updated_at\":2}]}")
    check(sessions?.sessions?.first?.live == true, "CodexSessions 解码")
    let msgs = decode(CodexMessagesResponse.self, "{\"session\":{\"id\":\"c1\"},\"messages\":[{\"id\":\"m1\",\"role\":\"assistant\",\"content\":\"完成\",\"ts\":3}],\"activities\":[{\"type\":\"tool\",\"name\":\"bash\"}]}")
    check(msgs?.messages?.first?.content == "完成" && msgs?.activities?.count == 1, "CodexMessages 解码")
}

// MARK: 任务中心 v2
do {
    let raw = "{\"tasks\":[{\"id\":\"t1\",\"agent\":\"dsh\",\"device\":\"server\",\"kind\":\"session\",\"title\":\"部署服务\",\"goal\":\"部署 v0.4\",\"stage\":\"执行\",\"status\":\"running\",\"started_at\":1,\"updated_at\":2,\"finished_at\":null,\"elapsed_sec\":125,\"actions\":[{\"ts\":1,\"name\":\"bash\",\"detail\":\"swift build\",\"status\":\"started\"}],\"completed\":[\"拉取代码\"],\"results\":[{\"name\":\"日志\",\"text\":\"ok\"}],\"blockers\":[\"等待测试\"],\"consumption\":{\"tokens\":1234,\"cost_usd\":0.01,\"source\":\"usage\"},\"next_plan\":\"运行测试\",\"deliverables\":[{\"name\":\"报告\",\"text\":\"完成\",\"url\":\"https://example.com\"}],\"can_stop\":true,\"source\":\"dsh\"}],\"scheduled\":[],\"history\":[],\"errors\":{},\"fetched_at\":3}"
    let resp = decode(TasksV2Response.self, raw)
    let t = resp?.tasks?.first
    check(t?.goal == "部署 v0.4" && t?.agent == "dsh" && t?.device == "server", "TaskV2 基础字段")
    check(t?.actions?.first?.name == "bash" && t?.completed?.first == "拉取代码", "TaskV2 动作/已完成")
    check(t?.results?.first?.text == "ok" && t?.blockers?.first == "等待测试", "TaskV2 成果/阻塞")
    check(t?.consumption?.tokens?.doubleValue == 1234 && t?.consumption?.cost_usd == 0.01, "TaskV2 消耗")
    check(t?.next_plan == "运行测试" && t?.deliverables?.first?.url == "https://example.com" && t?.can_stop == true, "TaskV2 计划/交付物/可停止")
    let list = resp?.tasks ?? []
    check(TaskV2Filter(query: "部署", agent: "all").apply(list).count == 1, "TaskV2 搜索")
    check(TaskV2Filter(query: "部署", agent: "hermes").apply(list).isEmpty, "TaskV2 智能体筛选")
    check(TaskStopEndpoint.path(agent: "hermes", id: "t1") == "api/agents/hermes/sessions/t1/stop", "停止路由 hermes")
    check(TaskStopEndpoint.path(agent: "dsh-mac", id: "t1") == "api/dsh-mac/tasks/t1/cancel", "停止路由 dsh-mac")
    check(TaskStopEndpoint.path(agent: "codex", id: "t1") == "api/codex/sessions/t1/stop", "停止路由 codex")
    let detail = decode(TaskV2Detail.self, "{\"task\":{\"id\":\"t1\"},\"events\":[{\"seq\":1,\"ts\":2,\"type\":\"task.tool\",\"data\":{\"name\":\"bash\"}}],\"timeline\":[{\"seq\":1,\"label\":\"开始\",\"ts\":1}]}")
    check(detail?.events?.first?.type == "task.tool" && detail?.timeline?.first?.label == "开始", "TaskV2Detail 解码")
    check(nexusOrMissing(nil) == "未获取到" && nexusOrMissing("  ") == "未获取到" && nexusOrMissing("ok") == "ok", "缺失字段显示未获取到")
    check(nexusDuration(nil) == "未获取到" && nexusDuration(125) == "2 分 5 秒" && nexusDuration(3720) == "1 小时 2 分", "耗时格式化")
    check(nexusBytes(nil) == "未获取到" && nexusBytes(2048) == "2.0 KB", "字节格式化")
}

// MARK: 工程中心 v2
do {
    let raw = "{\"id\":\"DEMO-001\",\"name\":\"天枢 Nexus\",\"aliases\":[\"Nexus\"],\"status\":\"active\",\"stage\":\"开发\",\"priority\":\"P0\",\"updated\":\"2026-12-24\",\"goal\":\"统一控制中心\",\"capabilities\":[{\"name\":\"iOS\",\"detail\":\"原生客户端\",\"evidence\":\"/example/data/nexus/ios\"}],\"assets\":[{\"name\":\"仓库\",\"kind\":\"repo\",\"location\":\"/example/data/nexus\",\"evidence\":\"/example/data/nexus\"}],\"outcomes\":[{\"name\":\"v0.4\",\"evidence\":\"/example/data/nexus/docs/30\"}],\"issues\":[{\"title\":\"缺真机\",\"detail\":\"需 iPhone\",\"evidence\":\"/example/data/nexus/docs\"}],\"next_actions\":[{\"action\":\"真机验收\",\"evidence\":\"/example/data/nexus/docs\"}],\"evidence\":[{\"label\":\"仓库\",\"path\":\"/example/data/nexus\"}],\"secondary\":{\"docs\":[{\"title\":\"README\",\"path\":\"/example/data/nexus/README.md\"}],\"sessions\":[],\"git\":[{\"hash\":\"abc\",\"at\":1798000000000,\"subject\":\"v0.4\"}],\"updated_at\":1},\"source\":\"projects_v2\"}"
    let p = decode(ProjectV2.self, raw)
    check(p?.goal == "统一控制中心" && p?.stage == "开发", "ProjectV2 目标/阶段")
    check(p?.capabilities?.first?.evidence == "/example/data/nexus/ios" && p?.assets?.first?.location == "/example/data/nexus", "ProjectV2 能力/资产")
    check(p?.outcomes?.first?.name == "v0.4" && p?.issues?.first?.title == "缺真机" && p?.next_actions?.first?.action == "真机验收", "ProjectV2 成果/问题/下一步")
    check(p?.evidence?.first?.path == "/example/data/nexus" && p?.secondary?.git?.first?.hash == "abc" && p?.secondary?.docs?.first?.title == "README", "ProjectV2 证据/二级")
    check(ProjectV2Filter.filter([p].compactMap { $0 }, query: "原生", status: nil).count == 1, "工程搜索能力")
    check(ProjectV2Filter.filter([p].compactMap { $0 }, query: "", status: "paused").isEmpty, "工程状态筛选")
    let detail = decode(ProjectV2Detail.self, "{\"project\":{\"id\":\"P1\"},\"project_md\":\"# 标题\",\"related_sessions\":[{\"id\":\"s1\",\"agent\":\"hermes\",\"title\":\"会话\"}],\"related_tasks\":[{\"id\":\"t1\",\"agent\":\"dsh\",\"title\":\"任务\"}]}")
    check(detail?.project_md == "# 标题" && detail?.related_sessions?.first?.id == "s1" && detail?.related_tasks?.count == 1, "ProjectV2Detail 解码")
}

// MARK: 设备面板
do {
    let server = decode(ServerPanel.self, "{\"online\":true,\"hostname\":\"srv\",\"os\":\"Linux\",\"kernel\":\"6\",\"uptime_sec\":3600,\"metrics\":{\"cpu\":{\"cores\":4,\"usage_pct\":12.5,\"load\":[0.1,0.2]},\"memory\":{\"total\":100,\"used\":40,\"available\":60},\"disk\":{\"total\":100,\"used\":50,\"available\":50,\"pct\":50},\"network\":{\"rx_bytes\":10,\"tx_bytes\":20}},\"containers\":[{\"name\":\"taiyi-web\",\"image\":\"img\",\"status\":\"Up\",\"state\":\"running\",\"ports\":\"80:80\"}],\"api_health\":[{\"name\":\"health\",\"url\":\"https://x/healthz\",\"ok\":true,\"status\":200,\"latency_ms\":12}],\"actions_allowed\":[\"container_restart\"],\"fetched_at\":1,\"source\":\"local\"}")
    check(server?.online == true && server?.metrics?.cpu?.usage_pct == 12.5, "ServerPanel 指标")
    check(server?.containers?.first?.name == "taiyi-web" && server?.containers?.first?.state == "running", "ServerPanel 容器")
    check(server?.api_health?.first?.ok == true && server?.actions_allowed?.contains("container_restart") == true, "ServerPanel API 健康/白名单")
    let logs = decode(ContainerLogsResponse.self, "{\"name\":\"taiyi-web\",\"logs\":\"line1\\nline2\"}")
    check(logs?.logs?.contains("line1") == true, "容器日志解码")
    let mac = decode(MacPanel.self, "{\"online\":true,\"hostname\":\"mbp\",\"os\":\"macOS\",\"model\":\"MBP\",\"uptime_sec\":100,\"metrics\":{\"cpu_load\":1.2,\"memory\":{\"total\":16,\"used\":8,\"available\":8}},\"projects\":[{\"name\":\"nexus\",\"path\":\"/Users/x/Projects/nexus\",\"branch\":\"main\",\"last_commit\":\"abc\"}],\"processes\":[{\"name\":\"dsh\",\"pid\":1,\"cpu\":1.0,\"mem\":2.0}],\"services\":[{\"label\":\"dsh\",\"status\":\"running\"}],\"files_roots\":[\"/Users/x/Projects\"],\"capabilities\":[{\"name\":\"files\",\"available\":true,\"detail\":\"ok\"}],\"actions_allowed\":[\"bridge_restart\"],\"fetched_at\":1,\"source\":\"bridge\"}")
    check(mac?.online == true && mac?.files_roots?.first == "/Users/x/Projects" && mac?.actions_allowed?.first == "bridge_restart", "MacPanel 解码")
    check(mac?.projects?.first?.objectValue?["name"]?.stringValue == "nexus", "MacPanel 项目")
    let zero = decode(GenericDevicePanelResponse.self, "{\"device\":{\"id\":\"zero\",\"name\":\"天枢 Zero\",\"online\":false,\"status\":\"offline\",\"summary\":\"离线\",\"detail\":{\"version\":\"0.4\"},\"capabilities\":[{\"name\":\"taskd\",\"available\":false,\"detail\":\"任务总线\",\"reason\":\"设备离线\"}],\"source\":\"probe\",\"fetched_at\":1}}")
    check(zero?.device?.id == "zero" && zero?.device?.capabilities?.first?.reason == "设备离线", "其他设备面板与不可用原因")
    let up = decode(UploadResponse.self, "{\"ok\":true,\"path\":\"/Users/x/Downloads/nexus-inbox/a.txt\",\"size\":12}")
    check(up?.ok == true && up?.size == 12, "上传响应解码")
}

// MARK: 运维 / 六问
do {
    let inc = decode(Incident.self, "{\"id\":\"inc1\",\"title\":\"服务异常\",\"severity\":\"high\",\"status\":\"open\",\"what_happened\":\"web 进程退出\",\"impact\":\"控制台 502\",\"resolved\":false,\"resolved_at\":null,\"resolution\":null,\"actions\":[{\"ts\":1,\"action_id\":\"restart\",\"status\":\"done\",\"detail\":\"已自动重启\"}],\"need_user\":true,\"need_user_reason\":\"需要确认数据\",\"how_to_handle\":\"检查容器日志\",\"target\":{\"type\":\"incident\",\"id\":\"inc1\"},\"related\":{\"device\":\"server\",\"project\":\"PROJ-1\",\"task\":{\"id\":\"t1\",\"agent\":\"dsh\"}},\"timestamps\":{\"first_seen\":1,\"last_seen\":2,\"updated_at\":2},\"source\":\"taiyi\"}")
    check(inc?.id == "inc1" && inc?.resolved == false && inc?.need_user == true, "Incident 解码")
    let answers = nexusIncidentAnswers(inc!)
    check(answers.count == 6, "Incident 六问数量")
    check(answers.map { $0.label } == ["发生了什么", "影响", "是否解决", "太医操作", "是否需用户", "如何处理"], "Incident 六问标签")
    check(answers[0].value == "web 进程退出" && answers[2].value == "未解决" && answers[4].value.contains("需要确认数据"), "Incident 六问内容")
    let missingInc = decode(Incident.self, "{\"id\":\"inc2\"}")
    let missingAnswers = nexusIncidentAnswers(missingInc!)
    check(missingAnswers[0].value == "未获取到" && missingAnswers[2].value == "未解决" && missingAnswers[3].value == "暂无操作记录" && missingAnswers[4].value == "否", "Incident 缺省值")
    let resolvedInc = decode(Incident.self, "{\"id\":\"inc3\",\"what_happened\":\"x\",\"impact\":\"y\",\"resolved\":true,\"resolved_at\":1798000000000,\"resolution\":\"已修复\",\"need_user\":false,\"how_to_handle\":\"观察\"}")
    check(nexusIncidentAnswers(resolvedInc!)[2].value.contains("已解决") && nexusIncidentAnswers(resolvedInc!)[2].value.contains("已修复"), "Incident 已解决答案")
    let related = nexusIncidentRelatedTargets(inc!)
    check(related.contains { $0.type == "device" && $0.id == "server" } && related.contains { $0.type == "project" && $0.id == "PROJ-1" } && related.contains { $0.type == "task" && $0.id == "t1" && $0.agent == "dsh" }, "Incident 关联目标")
    let att = decode(AttentionItem.self, "{\"id\":\"a1\",\"source\":\"nexus\",\"kind\":\"task\",\"severity\":\"info\",\"title\":\"任务执行中\",\"what\":\"部署中\",\"impact\":\"server\",\"resolved\":false,\"taiyi_actions\":[],\"need_user\":false,\"how_to_handle\":\"打开任务中心\",\"target\":{\"type\":\"task\",\"id\":\"task:dsh:t1\"},\"ts\":1}")
    let attAnswers = nexusAttentionAnswers(att!)
    check(attAnswers.count == 6 && attAnswers[1].value == "server" && attAnswers[4].value == "否", "Attention 六问")
    let attResp = decode(AttentionResponse.self, "{\"items\":[],\"count\":0,\"quiet\":true,\"fetched_at\":1}")
    check(attResp?.quiet == true && attResp?.items?.isEmpty == true, "Attention 安静空态")
    let incResp = decode(IncidentsResponse.self, "{\"incidents\":[],\"quiet\":true,\"source\":\"taiyi\",\"fetched_at\":1}")
    check(incResp?.quiet == true, "Incidents 安静解码")
    let notif = decode(NotifItem.self, "{\"id\":\"n1\",\"agent\":\"dsh\",\"kind\":\"alert\",\"title\":\"失败\",\"detail\":\"任务失败\",\"time\":1,\"sessionId\":\"s1\",\"unread\":true,\"target\":{\"type\":\"task\",\"id\":\"t1\",\"agent\":\"dsh\"},\"actionable\":true}")
    check(notif?.target?.id == "t1" && notif?.actionable == true, "通知 target/actionable 解码")
    check(nexusTargetForNotification(notif!)?.type == "task", "通知 target 优先")
    let oldNotif = decode(NotifItem.self, "{\"id\":\"n2\",\"agent\":\"hermes\",\"sessionId\":\"s2\",\"unread\":true}")
    check(nexusTargetForNotification(oldNotif!)?.type == "session" && nexusTargetForNotification(oldNotif!)?.agent == "hermes", "旧通知 sessionId 兜底")
    let deadNotif = decode(NotifItem.self, "{\"id\":\"n3\"}")
    check(nexusTargetForNotification(deadNotif!) == nil, "无目标通知仍可展开")
}

// MARK: 深链 / 路由 / 外部跳转
do {
    let chat = parseNexusDeepLink(URL(string: "nexus://chat?agent=hermes")!)
    check(chat?.tab == .chat && chat?.engine == .hermes, "深链 chat hermes")
    let dsh = parseNexusDeepLink(URL(string: "nexus://chat?agent=dsh")!)
    check(dsh?.engine == .dsh, "深链 chat dsh")
    let codex = parseNexusDeepLink(URL(string: "nexus://codex")!)
    check(codex?.tab == .chat && codex?.engine == .codex, "深链 codex")
    let ops = parseNexusDeepLink(URL(string: "nexus://ops")!)
    check(ops?.openOps == true && ops?.opsSection == .attention, "深链 ops")
    let msg = parseNexusDeepLink(URL(string: "nexus://messages")!)
    check(msg?.openOps == true && msg?.opsSection == .messages, "深链 messages")
    let target = parseNexusDeepLink(URL(string: "nexus://target?type=task&id=t1&agent=codex")!)
    check(target?.target?.type == "task" && target?.target?.id == "t1" && target?.target?.agent == "codex", "深链 target")
    let proj = parseNexusDeepLink(URL(string: "nexus://project?id=P1")!)
    check(proj?.tab == .projects && proj?.target?.type == "project" && proj?.target?.id == "P1", "深链 project")
    let dev = parseNexusDeepLink(URL(string: "nexus://device?id=server")!)
    check(dev?.tab == .devices && dev?.target?.id == "server", "深链 device")
    check(parseNexusDeepLink(URL(string: "https://example.com")!) == nil, "非 nexus scheme 忽略")
    check(parseNexusDeepLink(URL(string: "nexus://provider?id=hunyuan")!)?.engine == .provider("hunyuan"), "深链 provider")
    let r1 = nexusResolveTaskTarget(NexusTarget(type: "task", id: "task:dsh:t1"))
    check(r1.agent == "dsh" && r1.id == "t1", "任务目标解析 task:agent:id")
    let r2 = nexusResolveTaskTarget(NexusTarget(type: "task", id: "dsh-mac:abc"))
    check(r2.agent == "dsh-mac" && r2.id == "abc", "任务目标解析 agent:id")
    let r3 = nexusResolveTaskTarget(NexusTarget(type: "task", id: "t9", agent: "codex"))
    check(r3.agent == "codex" && r3.id == "t9", "任务目标解析 agent 字段")
    check(CodexOpenTarget.url(chatGPTInstalled: true).absoluteString == "chatgpt://", "ChatGPT 已安装走 app scheme")
    check(CodexOpenTarget.url(chatGPTInstalled: false).absoluteString == "https://chatgpt.com/codex", "ChatGPT 未安装走网页")
    let eng = ChatEngine(storageKey: "provider:doubao")
    check(eng == .provider("doubao") && eng?.storageKey == "provider:doubao", "引擎存储键往返")
    check(NexusTab.allCases.map { $0.title } == ["Dot", "对话", "任务", "工程", "设备"], "保留五个导航目标")
}

// MARK: 附件 / Markdown / 请求头 / 设计系统
do {
    let txt = nexusFilePromptPayload(name: "a.md", mimeType: "text/markdown", data: Data("hello".utf8))
    check(txt.contains("```md") && txt.contains("hello"), "文本附件转文本")
    let bin = nexusFilePromptPayload(name: "a.bin", mimeType: "application/octet-stream", data: Data([0, 1, 2]))
    check(bin.contains("a.bin") && bin.contains("3 字节"), "二进制附件引用")
    check(nexusImageMimeType(forFileName: "a.png") == "image/png" && nexusImageMimeType(forFileName: "a.webp") == "image/webp", "图片 MIME")
    let blocks = parseMarkdownBlocks("你好\n```swift\nprint(1)\n```\n结束")
    check(blocks.count == 3, "Markdown 三块")
    if case .code(let lang, let code) = blocks[1] {
        check(lang == "swift" && code == "print(1)", "Markdown 代码块")
    } else {
        check(false, "Markdown 代码块类型")
    }
    let c = APIClient(baseURL: URL(string: "https://nexus.example.invalid/nexus")!, cookie: "nexus_session=abc", csrf: "csrf123")
    let req = c.makeRequest("api/agents", method: "POST", body: Data("{}".utf8))
    check(req.url?.absoluteString == "https://nexus.example.invalid/nexus/api/agents", "URL 拼接")
    check(req.value(forHTTPHeaderField: "Cookie") == "nexus_session=abc", "Cookie 头")
    check(req.value(forHTTPHeaderField: "X-Nexus-CSRF") == "csrf123", "CSRF 头")
    let patch = c.makeRequest("api/chat/sessions/s1", method: "PATCH", body: Data("{}".utf8))
    check(patch.value(forHTTPHeaderField: "X-Nexus-CSRF") == "csrf123", "PATCH 带 CSRF")
    check(c.makeRequest("api/agents").value(forHTTPHeaderField: "X-Nexus-CSRF") == nil, "GET 不带 CSRF")
    check(c.makeRequest("api/events/stream", lastEventID: "42").value(forHTTPHeaderField: "Last-Event-ID") == "42", "Last-Event-ID 头")
    let url = c.url("api/dsh-server/directories", query: ["path": "/example/data/nexus"])
    check(url.absoluteString.contains("path=/example/data/nexus"), "查询参数编码")
    check(nexusQueryEncode("a&b=c?") == "a%26b%3Dc%3F", "query 特殊字符编码")
    check(nexusTokens(12000) == "1.2 万" && nexusTokens(999) == "999" && nexusTokens(nil) == "未获取到", "Token 格式化")
    check(nexusClock(0) == "未获取到" && nexusTimeAgo(nil) == "未获取到", "时间缺失文案")
    check(NexusSpace.md == 12 && NexusRadius.lg == 16 && NexusTone.allCases.count == 6, "设计系统令牌")
    check(NexusTone.severity("critical") == .danger && NexusTone.status("running") == .success && NexusTone.status("failed") == .danger, "语义色映射")
    _ = StatusPill("在线", tone: .success)
    _ = Color.nexusAccent
    check(true, "设计系统组件可实例化")
}

for sep in ["\n","\r\n","\r"] {
    var stream = EventBytes()
    let raw = ["event: delta","data: 你好","","data: second","","data: end"].joined(separator:sep)
    var frames = try raw.utf8.compactMap { try stream.feed($0) }
    if let tail = stream.finish() { frames.append(tail) }
    check(frames.map(\.data) == ["你好","second","end"] && frames.first?.event == "delta", "字节流分帧")
}
check(activityLabel("正在连接 Hermes…") == "正在思考…", "连接提示")
check(Persona.read(Data()).name == "Dot","形象默认值")
runVoiceDuplexChecks(check)
NexusAvatarMoodCheck.run()
do { try NexusAvatarProfileCheck.run(); check(true, "avatar profile roundtrip") } catch { check(false, "avatar profile roundtrip") }

check(NexusReleaseComparison.compare(installedVersion: "0.9.1", installedBuild: "28", offeredVersion: "0.9.1", offeredBuild: "29") == .newer, "同版本较新构建")
check(NexusReleaseComparison.compare(installedVersion: "0.9.1", installedBuild: "29", offeredVersion: "0.9.1", offeredBuild: "28") == .older, "分发源旧构建")
check(NexusReleaseComparison.compare(installedVersion: "0.9.1", installedBuild: "29", offeredVersion: "0.9.1", offeredBuild: nil) == .unknown, "缺构建不能称最新")
check(NexusReleaseComparison.compare(installedVersion: "0.9.1", installedBuild: "29", offeredVersion: "0.9.1", offeredBuild: "029") == .same, "数字构建一致")
check(NexusReleaseComparison.compare(installedVersion: "0.9.1", installedBuild: "29", offeredVersion: "1.0.0", offeredBuild: nil) == .newer, "跨语义版本更新")
let releaseFixture = try JSONDecoder().decode(VersionInfo.self, from: Data("{\"latest\":\"0.9.1\",\"build\":29,\"available\":true}".utf8))
check(releaseFixture.build == "29", "兼容数字构建回执")
let legacyReleaseFixture = try JSONDecoder().decode(VersionInfo.self, from: Data("{\"latest\":\"0.9.1\"}".utf8))
check(legacyReleaseFixture.build == nil, "旧版本源没有build时保持未知")
runDotSettingsChecks(check)
runBuild41InteractionChecks(check)
runBuild41HealthChecks(check)
runBuild42TraceChecks(check)
runBuild42DeviceChecks(check)
runBuild42VisualChecks(check)
print("NexusSelfTest: \(checks - failures)/\(checks) checks passed, failures=\(failures)")

// Verify the catalog has unique, actionable templates and no fabricated preview URLs.
precondition(NexusImageCatalog.all.count >= 120)
precondition(Set(NexusImageCatalog.all.map(\.id)).count == NexusImageCatalog.all.count)
precondition(Set(NexusImageCatalog.all.map(\.prompt)).count == NexusImageCatalog.all.count)
let namedSSE = decodeChatEvent(Data("{\"text\":\"ok\"}".utf8), event: "delta")
precondition(namedSSE?.type == "delta" && namedSSE?.text == "ok")
let recoveredRows = try JSONDecoder().decode([MessageRow].self, from: Data("[{\"role\":\"user\",\"text\":\"same\"},{\"role\":\"assistant\",\"text\":\"old\"},{\"role\":\"user\",\"text\":\"same\"},{\"role\":\"assistant\",\"text\":\"new\"}]".utf8))
precondition(recoveredHistory(recoveredRows, sent: "same", baseline: 2)?.last?.text == "new")
precondition(recoveredHistory(Array(recoveredRows.prefix(2)), sent: "same", baseline: 2) == nil)
precondition(recoveredHistory(Array(recoveredRows.prefix(3)), sent: "same", baseline: 2) == nil)
print("PASS: 120+ unique templates; named SSE; history reconciliation and duplicate protection")

exit(failures == 0 ? 0 : 1)
