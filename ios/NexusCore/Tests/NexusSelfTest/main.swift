import Foundation
import SwiftUI
import NexusHermesKitUI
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
func isFailure<T, E: Error>(_ result: Result<T, E>) -> Bool {
    if case .failure = result { return true }
    return false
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
    let status = decode(DotStatus.self, "{\"online\":true,\"agent\":\"hermes\",\"session_id\":\"api_dot_1\",\"session_title\":\"Dot\",\"session_created_at\":1798000000000,\"memory\":{\"files\":[{\"name\":\"USER.md\",\"path\":\"/opt/data/memories/USER.md\",\"updated_at\":1,\"facts\":[\"喜欢简洁\"]}],\"updated_at\":1},\"counts\":{\"active_tasks\":1,\"scheduled_tasks\":2,\"attention\":3},\"fetched_at\":1798000000000}")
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
    check(AppModel.appVersion == "0.8.3", "客户端版本 0.8.3")
    check(AppModel.appBuild == "17", "客户端构建 17")
    check(!HermesLegacyGating.legacyLoadingEnabled, "非 legacy 构建不加载旧 Hermes 会话 API")
    check(!HermesLegacyGating.allowsLegacyRequest(path: "api/agents/hermes/sessions/s1/messages"), "非 legacy 拒绝旧 Hermes 消息 API")
    check(HermesLegacyGating.allowsLegacyRequest(path: "api/dot/status"), "非 legacy 仍允许 Dot 自身接口")
}

// MARK: DSH Server
do {
    let st = decode(DshStatus.self, "{\"online\":true,\"version\":\"1.2.3\",\"plugin_version\":\"0.4.0\",\"workspaces_count\":2,\"sessions_count\":5,\"capabilities\":[\"files\",\"sessions\"],\"fetched_at\":1}")
    check(st?.online == true && st?.version == "1.2.3" && st?.capabilities?.count == 2, "DshStatus 解码")
    let ws = decode(WorkspacesResponse.self, "{\"workspaces\":[{\"id\":\"w1\",\"path\":\"/opt/data/nexus\",\"title\":\"Nexus\",\"session_ids\":[\"s1\"]}]}")
    check(ws?.workspaces?.first?.path == "/opt/data/nexus" && ws?.workspaces?.first?.session_ids?.count == 1, "DSH workspaces 解码")
    let dir = decode(DirectoryListing.self, "{\"path\":\"/opt/data\",\"parent\":\"/opt\",\"dirs\":[{\"name\":\"nexus\",\"path\":\"/opt/data/nexus\"}],\"files\":[{\"name\":\"a.txt\",\"path\":\"/opt/data/a.txt\",\"size\":10,\"mtime_ms\":1,\"mime\":\"text/plain\"}]}")
    check(dir?.dirs?.count == 1 && dir?.files?.first?.size == 10 && dir?.parent == "/opt", "DSH 目录解码")
    let file = decode(FileContent.self, "{\"path\":\"/opt/data/a.txt\",\"name\":\"a.txt\",\"size\":5,\"mime\":\"text/plain\",\"content\":\"hello\",\"encoding\":\"utf-8\",\"truncated\":false}")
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

    // 0.8.3 任务页 P0：时间字段容错（ISO 字符串 / 毫秒 / 秒 / 缺失 / 非法）
    let isoTime = "2026-12-25T16:57:17.532933+08:00"
    let isoMs = 1798189037533
    let fromISO = decode(TaskV2.self, "{\"id\":\"t-iso\",\"started_at\":\"\(isoTime)\"}")
    check(fromISO?.id == "t-iso" && fromISO?.started_at == isoMs, "TaskV2 started_at ISO 字符串 → ms")
    let fromNum = decode(TaskV2.self, "{\"id\":\"t-num\",\"started_at\":\(isoMs),\"finished_at\":1798189047533}")
    check(fromNum?.started_at == isoMs && fromNum?.finished_at == 1798189047533, "TaskV2 started_at 毫秒数字")
    let fromSec = decode(TaskV2.self, "{\"id\":\"t-sec\",\"started_at\":1700000000,\"finished_at\":\"1700000065000\"}")
    check(fromSec?.started_at == 1700000000000 && fromSec?.finished_at == 1700000065000, "TaskV2 秒值/数字字符串")
    let missingTime = decode(TaskV2.self, "{\"id\":\"t-missing\"}")
    check(missingTime?.started_at == nil && missingTime?.updated_at == nil && missingTime?.finished_at == nil, "TaskV2 缺失时间为 nil")
    let nullTime = decode(TaskV2.self, "{\"id\":\"t-null\",\"started_at\":null,\"finished_at\":\"not-a-time\"}")
    check(nullTime?.id == "t-null" && nullTime?.started_at == nil && nullTime?.finished_at == nil, "TaskV2 null/非法时间为 nil")
    let badTimeResp = decode(TasksV2Response.self, "{\"tasks\":[{\"id\":\"a\",\"started_at\":\"\(isoTime)\"}],\"scheduled\":[{\"id\":\"s\",\"started_at\":\"\(isoTime)\",\"updated_at\":null}],\"history\":[{\"id\":\"h\",\"finished_at\":\"1700000065000\"}],\"errors\":{},\"fetched_at\":\"\(isoTime)\"}")
    check(badTimeResp?.tasks?.first?.started_at == isoMs && badTimeResp?.scheduled?.first?.started_at == isoMs, "TasksV2Response scheduled/tasks ISO 时间不整页失败")
    check(badTimeResp?.history?.first?.finished_at == 1700000065000 && badTimeResp?.fetched_at == isoMs, "TasksV2Response history/fetched_at 容错")
    check(badTimeResp?.tasks?.count == 1 && badTimeResp?.scheduled?.count == 1 && badTimeResp?.history?.count == 1, "TasksV2Response 三类任务均保留")
    let badDetail = decode(TaskV2Detail.self, "{\"task\":{\"id\":\"td\",\"started_at\":\"\(isoTime)\"},\"events\":[{\"seq\":1,\"ts\":\"\(isoTime)\",\"type\":\"task.tool\"}],\"timeline\":[{\"seq\":1,\"label\":\"开始\",\"ts\":\"\(isoTime)\"}]}")
    check(badDetail?.task?.started_at == isoMs && badDetail?.events?.first?.ts == isoMs && badDetail?.timeline?.first?.ts == isoMs, "TaskV2Detail 事件/时间字符串 → ms")
    let lossyResp = decode(TasksV2Response.self, "{\"tasks\":[{\"id\":\"ok\"},\"junk\",null],\"scheduled\":\"oops\",\"history\":[],\"errors\":{\"x\":1},\"fetched_at\":\"bad\"}")
    check(lossyResp?.tasks?.count == 1 && lossyResp?.scheduled == nil && lossyResp?.history?.isEmpty == true && lossyResp?.fetched_at == nil, "TasksV2Response 非对象/类型异常不整页失败")
    check(NexusFlexibleTime.millis(from: isoTime) == isoMs && NexusFlexibleTime.millis(from: "1700000000") == 1700000000000, "NexusFlexibleTime 字符串解析")
    check(NexusFlexibleTime.millis(from: "not-a-time") == nil && NexusFlexibleTime.millis(from: "") == nil, "NexusFlexibleTime 非法返回 nil")
    check(nexusOrMissing(nil) == "未获取到" && nexusOrMissing("  ") == "未获取到" && nexusOrMissing("ok") == "ok", "缺失字段显示未获取到")
    check(nexusDuration(nil) == "未获取到" && nexusDuration(125) == "2 分 5 秒" && nexusDuration(3720) == "1 小时 2 分", "耗时格式化")
    check(nexusBytes(nil) == "未获取到" && nexusBytes(2048) == "2.0 KB", "字节格式化")
}

// MARK: 工程中心 v2
do {
    let raw = "{\"id\":\"PROJ-2026-123\",\"name\":\"天枢 Nexus\",\"aliases\":[\"Nexus\"],\"status\":\"active\",\"stage\":\"开发\",\"priority\":\"P0\",\"updated\":\"2026-12-24\",\"goal\":\"统一控制中心\",\"capabilities\":[{\"name\":\"iOS\",\"detail\":\"原生客户端\",\"evidence\":\"/opt/data/nexus/ios\"}],\"assets\":[{\"name\":\"仓库\",\"kind\":\"repo\",\"location\":\"/opt/data/nexus\",\"evidence\":\"/opt/data/nexus\"}],\"outcomes\":[{\"name\":\"v0.4\",\"evidence\":\"/opt/data/nexus/docs/30\"}],\"issues\":[{\"title\":\"缺真机\",\"detail\":\"需 iPhone\",\"evidence\":\"/opt/data/nexus/docs\"}],\"next_actions\":[{\"action\":\"真机验收\",\"evidence\":\"/opt/data/nexus/docs\"}],\"evidence\":[{\"label\":\"仓库\",\"path\":\"/opt/data/nexus\"}],\"secondary\":{\"docs\":[{\"title\":\"README\",\"path\":\"/opt/data/nexus/README.md\"}],\"sessions\":[],\"git\":[{\"hash\":\"abc\",\"at\":1798000000000,\"subject\":\"v0.4\"}],\"updated_at\":1},\"source\":\"projects_v2\"}"
    let p = decode(ProjectV2.self, raw)
    check(p?.goal == "统一控制中心" && p?.stage == "开发", "ProjectV2 目标/阶段")
    check(p?.capabilities?.first?.evidence == "/opt/data/nexus/ios" && p?.assets?.first?.location == "/opt/data/nexus", "ProjectV2 能力/资产")
    check(p?.outcomes?.first?.name == "v0.4" && p?.issues?.first?.title == "缺真机" && p?.next_actions?.first?.action == "真机验收", "ProjectV2 成果/问题/下一步")
    check(p?.evidence?.first?.path == "/opt/data/nexus" && p?.secondary?.git?.first?.hash == "abc" && p?.secondary?.docs?.first?.title == "README", "ProjectV2 证据/二级")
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
    check(dsh?.tab == .dsh && dsh?.engine == nil && dsh?.openDSHHub == true, "深链 chat dsh")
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
    let expectedPrimaryTabs: [String]
    #if os(iOS)
    expectedPrimaryTabs = ["简报", "对话", "任务", "DSH", "资源"]
    #else
    expectedPrimaryTabs = ["简报", "对话", "任务", "资源"]
    #endif
    check(NexusTab.primaryTabs.map { $0.title } == expectedPrimaryTabs, "可见一级 Tab 与 5 Tab 信息架构一致")
    check(NexusTab.allCases.map { $0.title } == ["简报", "对话", "任务", "DSH", "资源", "工程", "设备"], "Tab 枚举标题完整")
    check(ResourceSection.allCases.map { $0.title } == ["工程", "设备"], "资源页分段标题")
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
    let c = APIClient(baseURL: URL(string: "https://120.53.91.20:8082/nexus")!, cookie: "nexus_session=abc", csrf: "csrf123")
    let req = c.makeRequest("api/agents", method: "POST", body: Data("{}".utf8))
    check(req.url?.absoluteString == "https://120.53.91.20:8082/nexus/api/agents", "URL 拼接")
    check(req.value(forHTTPHeaderField: "Cookie") == "nexus_session=abc", "Cookie 头")
    check(req.value(forHTTPHeaderField: "X-Nexus-CSRF") == "csrf123", "CSRF 头")
    let patch = c.makeRequest("api/chat/sessions/s1", method: "PATCH", body: Data("{}".utf8))
    check(patch.value(forHTTPHeaderField: "X-Nexus-CSRF") == "csrf123", "PATCH 带 CSRF")
    check(c.makeRequest("api/agents").value(forHTTPHeaderField: "X-Nexus-CSRF") == nil, "GET 不带 CSRF")
    check(c.makeRequest("api/events/stream", lastEventID: "42").value(forHTTPHeaderField: "Last-Event-ID") == "42", "Last-Event-ID 头")
    let url = c.url("api/dsh-server/directories", query: ["path": "/opt/data/nexus"])
    check(url.absoluteString.contains("path=/opt/data/nexus"), "查询参数编码")
    check(nexusQueryEncode("a&b=c?") == "a%26b%3Dc%3F", "query 特殊字符编码")
    check(nexusTokens(12000) == "1.2 万" && nexusTokens(999) == "999" && nexusTokens(nil) == "未获取到", "Token 格式化")
    check(nexusClock(0) == "未获取到" && nexusTimeAgo(nil) == "未获取到", "时间缺失文案")
    check(NexusSpace.md == 12 && NexusRadius.lg == 16 && NexusTone.allCases.count == 6, "设计系统令牌")
    check(NexusTone.severity("critical") == .danger && NexusTone.status("running") == .success && NexusTone.status("failed") == .danger, "语义色映射")
    _ = StatusPill("在线", tone: .success)
    _ = Color.nexusAccent
    check(true, "设计系统组件可实例化")
}


// MARK: DSH 配对/深链/清洗（18 项）
do {
    let token = String(repeating: "A", count: 43)
    let link = "https://example.test/mobile-access/pair#instance=abc123&token=\(token)"
    let p = try DSHPairing.parsePairLink(link)
    check(p.origin.serialized == "https://example.test", "DSH 配对链接 origin")
    check(p.pairURL?.absoluteString.hasSuffix("#token=\(token)") == true, "DSH 配对链接 token")
    check(p.instanceID == "abc123", "DSH 配对链接 instance")
    check(!p.requiresRemoteCA, "DSH 配对链接公网 CA")
    let keyLink = "https://mac.example.com:3443/mobile-access/pair#key=dsh2.instance-1.\(token)"
    let kp = try DSHPairing.parsePairLink(keyLink)
    check(kp.requiresRemoteCA, "DSH dsh2 远程 CA 标记")
    check(kp.pairURL?.absoluteString.contains("#token=\(token)") == true, "DSH dsh2 转 token")
    check(kp.origin.port == 3443, "DSH 自定义端口")
    let manual = try DSHPairing.parseManual(originInput: "mac.example.com:3443", code: token)
    check(manual.origin.serialized == "https://mac.example.com:3443", "DSH 手动地址补 https")
    check(manual.hasCode, "DSH 手动配对码")
    let noCode = try DSHPairing.parseManual(originInput: "https://dsh.example.com", code: "")
    check(!noCode.hasCode && noCode.origin.serialized == "https://dsh.example.com", "DSH 仅地址")
    check((try? DSHPairing.parseManual(originInput: "http://dsh.example.com", code: nil)) == nil, "DSH 拒绝 http")
    check((try? DSHPairing.parseManual(originInput: "https://dsh.example.com/path", code: nil)) == nil, "DSH 拒绝路径")
    check((try? DSHPairing.parseManual(originInput: "https://user@dsh.example.com", code: nil)) == nil, "DSH 拒绝 userinfo")
    check((try? DSHPairing.parsePairLink("https://dsh.example.com/mobile-access/pair")) == nil, "DSH 配对链接缺少码")
    check((try? DSHPairing.parsePairLink("https://dsh.example.com/other#token=\(token)")) == nil, "DSH 配对链接错误路径")
    let encoded = link.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
    if let deep = URL(string: "nexus://dsh/pair?url=\(encoded)"), case let .pair(dp, _) = DSHDeepLink.parse(deep) {
        check(dp.origin.serialized == p.origin.serialized, "DSH 深链配对")
    } else { check(false, "DSH 深链配对解析") }
    if let open = URL(string: "nexus://dsh/open?name=mac"), case let .open(id) = DSHDeepLink.parse(open) {
        check(id == "mac", "DSH 深链打开")
    } else { check(false, "DSH 深链打开解析") }
    check(DSHDeepLink.parse(URL(string: "nexus://chat?agent=hermes")!) == nil, "DSH 深链不抢 chat")
    check(DSHOrigin(input: "https://[::1]:3443")?.admits(URL(string: "https://[::1]:3443/x")!) == true, "DSH IPv6 origin")
    check(DSHOrigin(input: "https://dsh.example.com")?.admits(URL(string: "https://dsh.example.com:3443/")!) == false, "DSH 端口不同不匹配")
    check(DSHSanitize.filename("../../etc/passwd") == "passwd", "DSH 文件名清洗")
    check(DSHSanitize.mime("text/html; charset=utf-8") == "text/html", "DSH MIME 清洗")
    let webLink = try DSHPairing.parseWebLink("http://120.53.91.20/dsh/?token=\(token)")
    check(webLink.origin.serialized == "http://120.53.91.20/dsh", "DSH 网页版启动链接 origin")
    check(webLink.origin.scheme == "http" && webLink.origin.port == 80, "DSH 网页版启动链接 http/port")
    check(webLink.origin.pathPrefix == "/dsh", "DSH 网页版启动链接 path")
    check(webLink.directWebEntry && webLink.hasCode, "DSH 网页版启动链接标记")
    check(webLink.origin.admits(URL(string: "http://120.53.91.20/dsh/assets/app.js")!), "DSH 网页版同路径前缀")
    check(!webLink.origin.admits(URL(string: "http://120.53.91.20/other")!), "DSH 网页版外路径不留在壳内")
    check((try? DSHPairing.parseWebLink("http://120.53.91.20/dsh/")) == nil, "DSH 网页版启动链接缺 token")
    let tunnelLink = try DSHPairing.parseWebLink("https://abc.example.test/?token=\(token)")
    check(tunnelLink.origin.serialized == "https://abc.example.test" && tunnelLink.directWebEntry, "DSH HTTPS 隧道启动链接")
} catch {
    check(false, "DSH pairing threw: \(error)")
}

// MARK: DSH 插件桥 / UA / 回复 / 文件分片 / 元数据
do {
    check(DSHBridge.nativeCapabilities == ["files.save"], "DSH 能力仅声明 files.save")
    check(DSHBridge.preludeScript.contains("\"files.save\""), "DSH prelude 注入能力")
    check(DSHBridge.preludeScript.contains("__NEXUS_DSH_VIEWPORT__ = 1280"), "DSH prelude 视口")
    check(DSHBridge.userAgentHasToken("Mozilla/5.0 NexusDSH/1"), "DSH UA 边界匹配")
    check(!DSHBridge.userAgentHasToken("Mozilla/5.0 XNexusDSH"), "DSH UA 前缀字母拒绝")
    check(!DSHBridge.userAgentHasToken("Mozilla/5.0 NexusDSHX"), "DSH UA 后缀字母拒绝")
    check(!DSHBridge.userAgentHasToken("Mozilla/5.0 nexusdsh"), "DSH UA 小写拒绝")
    check(DSHBridge.userAgent(base: "base").hasSuffix("NexusDSH/1"), "DSH UA 追加")

    let valid: [String: Any] = ["version": 1, "requestId": "r1", "action": "files.save.begin", "input": ["name": "a.txt", "mime": "text/plain", "bytes": 3]]
    if case .request(let req) = DSHBridge.parse(valid) {
        check(req.requestId == "r1" && req.action == "files.save.begin", "DSH 桥请求解析")
    } else { check(false, "DSH 桥请求解析失败") }
    if case .invalid = DSHBridge.parse(["version": 2, "requestId": "r1", "action": "x"]) {
        check(true, "DSH 桥 version 校验")
    } else { check(false, "DSH 桥 version 校验失败") }
    if case .invalid = DSHBridge.parse(["version": 1, "requestId": "", "action": "x"]) {
        check(true, "DSH 桥 requestId 校验")
    } else { check(false, "DSH 桥 requestId 校验失败") }
    if case .event(let name, let rid, _) = DSHBridge.parse(["version": 1, "event": "request.cancel", "requestId": "r1"]) {
        check(name == "request.cancel" && rid == "r1", "DSH 桥事件解析")
    } else { check(false, "DSH 桥事件解析失败") }

    let okReply = DSHBridge.encodeReplyJSON(requestId: "r1", ok: true, value: ["ok": true, "nextOffset": 3])
    check(okReply?.contains("\"nextOffset\":3") == true, "DSH 桥成功回复")
    let errReply = DSHBridge.encodeReplyJSON(requestId: "r1", ok: false, code: "invalid_offset", message: "bad")
    check(errReply?.contains("\"code\":\"invalid_offset\"") == true, "DSH 桥失败回复")
    let script = DSHBridge.receiveScript(requestId: "r1", ok: true, value: ["ok": true])
    check(script?.contains("__nexusDshReceive") == true, "DSH 桥回复脚本")
    check(DSHBridge.jsStringLiteral("a\u{2028}b")?.contains("\\u2028") == true, "DSH 桥 JS 字符串转义")

    let root = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-dsh-selftest-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let manager = DSHSaveManager(rootDirectory: root)
    if case .success(let id) = manager.begin(name: "../../etc/a.txt", mime: "text/plain; charset=utf-8", bytes: 3) {
        let append = manager.append(id: id, offset: 0, data: Data("abc".utf8))
        check((try? append.get()) == 3, "DSH 保存 append 返回 nextOffset")
        check(isFailure(manager.append(id: id, offset: 1, data: Data("x".utf8))), "DSH 保存 offset 不连续拒绝")
        if case .success(let url) = manager.finish(id: id) {
            check((try? Data(contentsOf: url)) == Data("abc".utf8), "DSH 保存落盘内容")
            check(url.lastPathComponent == "a.txt", "DSH 保存文件名清洗")
            manager.removeExport(at: url)
        } else { check(false, "DSH 保存 finish") }
        check(isFailure(manager.append(id: id, offset: 3, data: Data("x".utf8))), "DSH 保存完成后不可 append")
    } else { check(false, "DSH 保存 begin") }
    if case .success(let id) = manager.begin(name: "empty.bin", mime: "application/octet-stream", bytes: 0) {
        check((try? manager.finish(id: id).get()) != nil, "DSH 零字节保存")
    } else { check(false, "DSH 零字节 begin") }
    if case .success(let id) = manager.begin(name: "too.bin", mime: "application/octet-stream", bytes: 1) {
        let big = Data(repeating: 1, count: DSHBridge.maxChunkBytes + 1)
        _ = manager.append(id: id, offset: 0, data: big)
        check(isFailure(manager.append(id: id, offset: 0, data: Data(repeating: 1, count: DSHBridge.maxChunkBytes + 1))), "DSH 分片超 256KiB 拒绝")
        manager.cancel(id: id)
        check(isFailure(manager.append(id: id, offset: 0, data: Data([1]))), "DSH cancel 后不可用")
    } else { check(false, "DSH 超限 begin") }
    check(isFailure(DSHBridgeInput.saveBegin(["name": "x", "mime": "text/plain", "bytes": 161 * 1024 * 1024])), "DSH begin 超 160MiB 拒绝")
    check(isFailure(DSHBridgeInput.saveAppend(["id": "x", "offset": 0, "data": "!!!!"])), "DSH append 非法 base64 拒绝")

    let metaCapabilities: [String: Any] = ["pluginVersion": "0.1.0", "bridge": ["messageHandler": "nexusDsh"]]
    let metaInstance: [String: Any] = ["pluginVersion": "0.1.0", "instanceId": String(repeating: "a", count: 64), "displayName": "synthetic", "remote": ["provider": "origin"]]
    let meta = DSHPluginMetadata.parse(capabilities: metaCapabilities, instance: metaInstance)
    check(meta?.instanceID == String(repeating: "a", count: 64), "DSH 元数据 instance")
    check(meta?.messageHandler == "nexusDsh", "DSH 元数据 handler")
    check(meta?.remoteProvider == "origin", "DSH 元数据 remote")
    let four = manager
    var ids: [String] = []
    for i in 0..<5 {
        if case .success(let id) = four.begin(name: "f\(i)", mime: "text/plain", bytes: 0) { ids.append(id) }
    }
    check(ids.count == 4, "DSH 并发保存上限 4")
    for id in ids { four.cancel(id: id) }
} catch {
    check(false, "DSH bridge threw: \(error)")
}


// MARK: DSH 生命周期纯逻辑（R2-F-17 / R2-F-18 / R2-F-19）
do {
    // 加载超时：12s 未 finish → timeout；finish 后不再超时
    let t0 = Date(timeIntervalSince1970: 1000)
    check(!DSHLoadTimeoutPolicy.timedOut(startedAt: nil, finishedAt: nil, now: t0), "加载超时：未开始不超时")
    check(!DSHLoadTimeoutPolicy.timedOut(startedAt: t0, finishedAt: nil, now: t0.addingTimeInterval(11.9)), "加载超时：11.9s 未超时")
    check(DSHLoadTimeoutPolicy.timedOut(startedAt: t0, finishedAt: nil, now: t0.addingTimeInterval(12)), "加载超时：12s 触发")
    check(!DSHLoadTimeoutPolicy.timedOut(startedAt: t0, finishedAt: t0.addingTimeInterval(5), now: t0.addingTimeInterval(60)), "加载超时：已完成不触发")

    // 进程被杀自动重试 1 次，成功后预算重置
    var recovery = DSHContentProcessRecovery()
    check(recovery.recordTermination(), "崩溃自动重试第 1 次")
    check(!recovery.recordTermination(), "崩溃自动重试仅 1 次")
    recovery.recordSuccess()
    check(recovery.recordTermination(), "崩溃成功后重试预算重置")

    // 内存告警：保留活跃实例，丢弃其余；无活跃时全清
    let a = UUID(), b = UUID(), c = UUID()
    check(DSHMemoryPressurePolicy.maxWarmSessions == 1, "DSH 预热池上限 1")
    check(DSHMemoryPressurePolicy.victims(order: [a, b, c], active: b) == [a, c], "内存告警丢弃非活跃")
    check(DSHMemoryPressurePolicy.victims(order: [a, b], active: nil) == [a, b], "内存告警无活跃全丢弃")
    check(DSHMemoryPressurePolicy.victims(order: [a, b], active: UUID()) == [a, b], "内存告警活跃不在池中全丢弃")

    // 登录/配对路由判定
    check(DSHLoginRoute.isPairRoute(path: "/mobile-access/pair"), "配对页判定")
    check(!DSHLoginRoute.isPairRoute(path: "/"), "首页不是配对页")
    check(DSHLoginRoute.isLogin(path: "/login"), "登录页判定")
    check(DSHLoginRoute.isLogin(path: "/mobile-access/login"), "移动访问登录页判定")
    check(DSHLoginRoute.isLogin(path: "/mobile-access/renew"), "续期页判定")
    check(!DSHLoginRoute.isLogin(path: "/sessions/login-history"), "普通路径不误判登录页")

    // 会话 cookie 判定
    let cookies = [
        DSHSessionCookie(name: "session", domain: "dsh.example.test", expired: false),
        DSHSessionCookie(name: "old", domain: ".other.test", expired: false),
    ]
    check(DSHSessionCookiePolicy.hasSessionCookie(host: "dsh.example.test", cookies: cookies), "会话 cookie 同域命中")
    check(DSHSessionCookiePolicy.hasSessionCookie(host: "sub.dsh.example.test", cookies: cookies), "会话 cookie 子域命中")
    check(!DSHSessionCookiePolicy.hasSessionCookie(host: "evil.test", cookies: cookies), "会话 cookie 跨域不命中")
    check(!DSHSessionCookiePolicy.hasSessionCookie(host: "dsh.example.test", cookies: [DSHSessionCookie(name: "s", domain: "dsh.example.test", expired: true)]), "过期 cookie 不算会话")
    check(!DSHSessionCookiePolicy.hasSessionCookie(host: "", cookies: cookies), "空 host 不命中")

    // didFinish 判定：配对页/登录失效/空白/正常
    let readyBase = DSHDidFinishInput(path: "/", readyState: "complete", hasRootNode: true, keyNodeCount: 3, bodyTextLength: 200, hasSessionCookie: true)
    check(DSHDidFinishPolicy.decide(readyBase) == .ready, "didFinish：正常就绪")
    check(DSHDidFinishPolicy.decide(DSHDidFinishInput(path: "/mobile-access/pair", readyState: "complete", hasRootNode: true, keyNodeCount: 3, bodyTextLength: 200, hasSessionCookie: false)) == .pairingPage, "didFinish：配对页不 markPaired")
    check(DSHDidFinishPolicy.decide(DSHDidFinishInput(path: "/login", readyState: "complete", hasRootNode: true, keyNodeCount: 3, bodyTextLength: 200, hasSessionCookie: true)) == .needsRepair, "didFinish：登录页需要重新配对")
    var noCookie = readyBase; noCookie.hasSessionCookie = false
    check(DSHDidFinishPolicy.decide(noCookie) == .needsRepair, "didFinish：无会话 cookie 需要重新配对")
    var unauthorized = readyBase; unauthorized.sawUnauthorized = true
    check(DSHDidFinishPolicy.decide(unauthorized) == .needsRepair, "didFinish：401 需要重新配对")
    check(DSHDidFinishPolicy.decide(DSHDidFinishInput(path: "/", readyState: "complete", hasRootNode: false, keyNodeCount: 0, bodyTextLength: 0, hasSessionCookie: true)) == .blank, "didFinish：空白 DOM 判定")
    check(DSHDidFinishPolicy.decide(DSHDidFinishInput(path: "/", readyState: "loading", hasRootNode: true, keyNodeCount: 3, bodyTextLength: 200, hasSessionCookie: true)) == .blank, "didFinish：未解析完成判定空白")

    // 视口模式
    check(DSHViewportMode.desktop.other == .fit && DSHViewportMode.fit.other == .desktop, "DSH 视口模式切换")
}

// MARK: 连接状态聚合优先级（R2-F-26）
do {
    check(ConnectionStatusAggregator.aggregate(nexus: .online, hermes: .online, dsh: .online) == .online, "连接聚合：全在线→online")
    check(ConnectionStatusAggregator.aggregate(nexus: .online, hermes: .degraded, dsh: .online) == .degraded, "连接聚合：degraded 优先于 online")
    check(ConnectionStatusAggregator.aggregate(nexus: .degraded, hermes: .reconnecting, dsh: .online) == .reconnecting, "连接聚合：reconnecting 优先于 degraded")
    check(ConnectionStatusAggregator.aggregate(nexus: .reconnecting, hermes: .unauthorized, dsh: .online) == .unauthorized, "连接聚合：401 优先于 reconnecting")
    check(ConnectionStatusAggregator.aggregate(nexus: .unauthorized, hermes: .offline, dsh: .online) == .offline, "连接聚合：offline 优先于 401")
    check(ConnectionStatusAggregator.aggregate(nexus: .offline, hermes: .unauthorized, dsh: .reconnecting) == .offline, "连接聚合：offline 最高优先")
    check(ConnectionStatusAggregator.aggregate(nexus: .unconfigured, hermes: .unconfigured, dsh: .unconfigured) == .unconfigured, "连接聚合：未配置")
    check(ConnectionStatusAggregator.aggregate(nexus: .unconfigured, hermes: .online, dsh: .unconfigured) == .online, "连接聚合：忽略未配置")
    let overview = ConnectionOverview(nexus: .unauthorized, hermes: .offline, dsh: .unconfigured)
    check(overview.overall == .offline && overview.nexusLabel == ConnectionStatus.unauthorized.label, "连接概览：整体与分项一致")
}

// MARK: 错误呈现（R2-F-30：断网/401/5xx/未配对/无权限）
do {
    let off = ErrorPresenter.present(URLError(.notConnectedToInternet))
    check(off.kind == .offline && off.actionTitle != nil, "错误：断网→offline+重试")
    check(!off.message.contains("NSURLError"), "错误：断网无裸错误码")
    let un = ErrorPresenter.present(statusCode: 401, detail: "session expired for user alice", context: .general)
    check(un.kind == .unauthorized && un.title == CoreL10n.string("登录已失效"), "错误：401→重新登录")
    check(un.diagnostic?.contains("session expired") == true && !un.message.contains("401"), "错误：401 detail 折叠到诊断")
    let unLogin = ErrorPresenter.present(statusCode: 401, detail: "bad password", context: .login)
    check(unLogin.title == CoreL10n.string("口令不正确"), "错误：登录 401→口令不正确")
    let server = ErrorPresenter.present(statusCode: 503, detail: "upstream connect error")
    check(server.kind == .server && server.title == CoreL10n.string("服务暂时不可用"), "错误：5xx→服务不可用")
    check(!server.message.contains("503") && !server.message.contains("upstream"), "错误：5xx 主文案不含技术细节")
    check(server.diagnostic?.contains("HTTP 503") == true, "错误：5xx 诊断保留 HTTP 状态")
    let unpaired = ErrorPresenter.present(statusCode: 401, detail: "pairing expired", context: .dshPairing)
    check(unpaired.kind == .unpaired && unpaired.actionTitle == CoreL10n.string("重新配对"), "错误：DSH 未配对→重新配对")
    let forbidden = ErrorPresenter.present(statusCode: 403, detail: "elevation_required")
    check(forbidden.kind == .forbidden && forbidden.title == CoreL10n.string("没有权限"), "错误：403→无权限")
    check(!forbidden.message.contains("403"), "错误：403 主文案不含状态码")
    let api = APIError.http(500, "internal trace")
    check(ErrorPresenter.present(apiError: api).kind == .server, "错误：APIError 5xx")
    check(ErrorPresenter.present(APIError.noCredential).kind == .unauthorized, "错误：APIError noCredential")
}

// MARK: 深链路由表（R2-F-23 / R2-F-24 / R2-F-29）
do {
    // 旧 DSH 引擎枚举已移除，selectEngine 不再可能落到 Hermes fallback
    check(ChatEngine(storageKey: "dsh") == nil && ChatEngine(storageKey: "dshmac") == nil, "ChatEngine：DSH 不再是对话引擎")
    check(ChatEngine(storageKey: "hermes") == .hermes && ChatEngine(storageKey: "codex") == .codex, "ChatEngine：Hermes/Codex 保留")

    let dshChat = URL(string: "nexus://chat?agent=dsh")!
    if case .nexus(let link) = AppRouteParser.parse(dshChat) {
        check(link.tab == .dsh && link.engine == nil && link.openDSHHub, "深链：agent=dsh 无 id → DSH Hub")
        check(link.dshSessionID == nil, "深链：agent=dsh 无 id 不带会话")
    } else { check(false, "深链：agent=dsh 路由解析") }

    let dshSession = URL(string: "nexus://chat?agent=dsh&session=s-123")!
    if case .nexus(let link) = AppRouteParser.parse(dshSession) {
        check(link.tab == .dsh && link.dshSessionID == "s-123" && link.engine == nil, "深链：agent=dsh&session → DSH 会话")
    } else { check(false, "深链：agent=dsh&session 路由解析") }

    let dshTask = URL(string: "nexus://chat?agent=dsh&task=t-9")!
    if case .nexus(let link) = AppRouteParser.parse(dshTask) {
        check(link.tab == .dsh && link.dshTaskID == "t-9", "深链：agent=dsh&task → DSH 任务")
    } else { check(false, "深链：agent=dsh&task 路由解析") }

    let targetDsh = URL(string: "nexus://target?type=session&id=s-77&agent=dsh")!
    if case .nexus(let link) = AppRouteParser.parse(targetDsh) {
        check(link.tab == .dsh && link.dshSessionID == "s-77" && link.target == nil, "深链：DSH 通知目标 session → DSH 会话")
    } else { check(false, "深链：DSH target 路由解析") }

    let hermesURL = URL(string: "nexus-hermes://conversation?session_id=s-1")!
    if case .hermes(let link) = AppRouteParser.parse(hermesURL) {
        check(link == .conversation(sessionID: "s-1"), "深链：nexus-hermes 会话")
    } else { check(false, "深链：nexus-hermes 路由解析") }

    let dshPair = URL(string: "nexus://dsh/open?id=abc")!
    if case .dsh(let link) = AppRouteParser.parse(dshPair) {
        check(link == .open(id: "abc"), "深链：DSH open")
    } else { check(false, "深链：DSH open 路由解析") }

    let unknown = URL(string: "https://example.test/x")!
    if case .unknown = AppRouteParser.parse(unknown) { check(true, "深链：未知 scheme 不处理") } else { check(false, "深链：未知 scheme") }

    let deep = NexusDeepLink(tab: .chat, engine: .hermes)
    check(deep.dshSessionID == nil && !deep.openDSHHub, "NexusDeepLink 默认字段")
}

// MARK: 通知未读去重（R2-F-28）
do {
    var agg = NotificationBadgeAggregator()
    check(agg.upsert(BadgeNotification(id: "1", key: "k1", source: "nexus")), "通知去重：首条插入")
    check(!agg.upsert(BadgeNotification(id: "2", key: "k1", source: "nexus")), "通知去重：同 key 更新")
    check(agg.items.count == 1 && agg.unreadCount == 1, "通知去重：同 key 不重复计数")
    _ = agg.upsert(BadgeNotification(id: "3", key: "k2", source: "hermes"))
    check(agg.unreadCount == 2 && agg.unreadCount(source: "hermes") == 1, "通知未读：分源计数")
    agg.markRead(key: "k1")
    check(agg.unreadCount == 1 && agg.unreadCount(source: "nexus") == 0, "通知未读：标记已读")
    agg.markAllRead()
    check(agg.unreadCount == 0, "通知未读：全部已读")
    check(NotificationBadgeAggregator(items: [
        BadgeNotification(id: "a", key: "same", source: "nexus"),
        BadgeNotification(id: "b", key: "same", source: "nexus"),
    ]).unreadCount == 1, "通知聚合：初始化去重")

    // Hermes 通知 feed 同 key 去重 + 未读计数
    var feed = HermesNotificationFeed()
    let first = HermesInAppNotification(id: "h1", key: "approval-1", title: "t", body: "b", kind: .approval, sessionID: "s", createdAt: Date(), isRead: false)
    let second = HermesInAppNotification(id: "h2", key: "approval-1", title: "t2", body: "b2", kind: .approval, sessionID: "s", createdAt: Date(), isRead: false)
    check(feed.upsert(first) && !feed.upsert(second), "Hermes 通知：同 key 去重")
    check(feed.items.count == 1 && feed.unreadCount == 1, "Hermes 通知：未读计数")
    feed.markRead(id: feed.items[0].id)
    check(feed.unreadCount == 0, "Hermes 通知：已读后未读为 0")
    let opsAgg = NotificationBadgeAggregator(items: [
        BadgeNotification(id: "n1", key: "n1", source: "nexus", isRead: false),
        BadgeNotification(id: "n1", key: "n1", source: "nexus", isRead: false),
    ])
    check(opsAgg.unreadCount == 1 && opsAgg.uniqueIDs == ["n1"], "全局未读：按 id 去重")
}

// MARK: 缓存 TTL / 网络计数（R2-F-11）
do {
    var cache = TimedCache<[String]>(ttl: 45)
    let start = Date(timeIntervalSince1970: 5000)
    cache.store(["s1"], for: "hermes", now: start)
    check(cache.lookup("hermes", now: start.addingTimeInterval(10))?.isFresh == true, "缓存：TTL 内 fresh")
    let stale = cache.lookup("hermes", now: start.addingTimeInterval(46))
    check(stale?.value == ["s1"] && stale?.isFresh == false, "缓存：过 TTL 仍返回 stale 值")
    check(cache.lookup("missing", now: start) == nil, "缓存：未命中")
    cache.invalidate("hermes")
    check(cache.lookup("hermes", now: start) == nil, "缓存：失效")
    cache.store(["s2"], for: "a", now: start)
    cache.removeAll()
    check(cache.count == 0, "缓存：清空")

    NexusNetworkMetrics.shared.reset()
    NexusNetworkMetrics.shared.record("api/agents")
    NexusNetworkMetrics.shared.record("api/agents?x=1")
    NexusNetworkMetrics.shared.record("api/version")
    check(NexusNetworkMetrics.shared.requestCount == 3, "网络计数：总请求数")
    check(NexusNetworkMetrics.shared.count(for: "api/agents") == 2, "网络计数：按路径聚合 query")
    check(NexusNetworkMetrics.shared.count(for: "api/version") == 1, "网络计数：单路径")
    NexusNetworkMetrics.shared.reset()
    check(NexusNetworkMetrics.shared.requestCount == 0, "网络计数：重置")
}

// MARK: Hermes Gateway 默认地址派生（R2-F-33）
do {
    check(HermesGatewayURL.derive(fromNexus: "https://120.53.91.20:8082/nexus") == "https://120.53.91.20:8082/hermes", "Gateway 派生：/nexus → /hermes")
    check(HermesGatewayURL.derive(fromNexus: "https://120.53.91.20:8082/nexus/") == "https://120.53.91.20:8082/hermes", "Gateway 派生：尾斜杠")
    check(HermesGatewayURL.derive(fromNexus: "https://host.test/nexus/app") == "https://host.test/nexus/app/hermes", "Gateway 派生：自定义子路径")
    check(HermesGatewayURL.derive(fromNexus: "https://host.test/hermes") == "https://host.test/hermes", "Gateway 派生：幂等")
    check(HermesGatewayURL.derive(fromNexus: "https://host.test") == "https://host.test/hermes", "Gateway 派生：无路径")
    check(HermesGatewayURL.derive(fromNexus: "") == nil, "Gateway 派生：空值")
    check(HermesGatewayURL.derive(fromNexus: "ftp://host.test") == nil, "Gateway 派生：非 HTTP")
    check(HermesGatewayURL.derive(fromNexus: "https://120.53.91.20:8082/nexus") != "https://120.53.91.20:8082/nexus", "Gateway 派生：不再返回 Nexus URL")
}

print("NexusSelfTest: \(checks - failures)/\(checks) checks passed, failures=\(failures)")
exit(failures == 0 ? 0 : 1)
