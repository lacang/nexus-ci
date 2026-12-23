import Foundation
@testable import NexusCore

var failures = 0
var checks = 0
func check(_ cond: Bool, _ name: String) {
    checks += 1
    if !cond { failures += 1; print("FAIL: \(name)") }
}

// SSE：单事件 / 多行 / 注释 / CRLF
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

// JSONValue
do {
    let raw = "{\"a\":1,\"b\":\"x\",\"c\":true,\"d\":null,\"e\":[1,2]}"
    let v = try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
    check(v["a"]?.intValue == 1, "JSON 数字")
    check(v["b"]?.stringValue == "x", "JSON 字符串")
    check(v["c"]?.boolValue == true, "JSON 布尔")
    check(v["e"]?.arrayValue?.count == 2, "JSON 数组")
    check(v["missing"] == nil, "JSON 缺失键")
}

// TaskEvent / TaskDetail / 协议字段
do {
    let raw = "{\"seq\":7,\"ts\":1798000000000,\"type\":\"task.tool\",\"agent\":\"dsh\",\"task_id\":\"t1\",\"data\":{\"phase\":\"started\",\"name\":\"bash\"}}"
    let ev = try JSONDecoder().decode(TaskEvent.self, from: Data(raw.utf8))
    check(ev.seq == 7 && ev.type == "task.tool" && ev.data?["name"]?.stringValue == "bash", "TaskEvent 解码")
    let raw2 = "{\"agent\":\"dsh\",\"id\":\"t1\",\"title\":\"测试任务\",\"protocol\":{\"goal\":\"完成协议\",\"stage\":\"执行中\",\"current_tools\":[{\"name\":\"bash\"}],\"completed\":[{\"label\":\"步骤一\"}],\"blockers\":[],\"subtasks\":[],\"elapsed_sec\":125,\"tokens\":{\"inputTokens\":100,\"outputTokens\":20},\"cost\":null,\"deliverables\":[{\"name\":\"最终回复\",\"text\":\"完成\"}],\"source\":\"test\"},\"timeline\":[{\"seq\":1,\"type\":\"user\",\"label\":\"收到指令\",\"text\":\"hi\",\"ts\":1000}]}"
    let d = try JSONDecoder().decode(TaskDetail.self, from: Data(raw2.utf8))
    check(d.taskProtocol?.goal == "完成协议", "TaskDetail protocol.goal")
    check(d.taskProtocol?.elapsed_sec == 125, "TaskDetail elapsed_sec")
    check(d.taskProtocol?.deliverables?.first?.text == "完成", "TaskDetail deliverables")
    check(d.timeline?.first?.label == "收到指令", "TaskDetail timeline")
    let raw3 = "{\"devices\":[{\"id\":\"zero\",\"name\":\"天枢 Zero\",\"status\":\"online\",\"online\":true}],\"fetched_at\":1}"
    let dv = try JSONDecoder().decode(DevicesResponse.self, from: Data(raw3.utf8))
    check(dv.devices?.first?.statusText == "在线", "设备状态文案")
}

// Markdown 分块
do {
    let blocks = parseMarkdownBlocks("你好\n```swift\nprint(1)\n```\n结束")
    check(blocks.count == 3, "Markdown 三块")
    if case .code(let lang, let code) = blocks[1] { check(lang == "swift" && code == "print(1)", "Markdown 代码块") } else { check(false, "Markdown 代码块类型") }
}

// 请求头
do {
    let c = APIClient(baseURL: URL(string: "https://120.53.91.20:8082/nexus")!, cookie: "nexus_session=abc", csrf: "csrf123")
    let req = c.makeRequest("api/agents", method: "POST", body: Data("{}".utf8))
    check(req.url?.absoluteString == "https://120.53.91.20:8082/nexus/api/agents", "URL 拼接")
    check(req.value(forHTTPHeaderField: "Cookie") == "nexus_session=abc", "Cookie 头")
    check(req.value(forHTTPHeaderField: "X-Nexus-CSRF") == "csrf123", "CSRF 头")
    check(c.makeRequest("api/agents").value(forHTTPHeaderField: "X-Nexus-CSRF") == nil, "GET 不带 CSRF")
    check(c.makeRequest("api/events/stream", lastEventID: "42").value(forHTTPHeaderField: "Last-Event-ID") == "42", "Last-Event-ID 头")
}

// 格式化
check(nexusTokens(12000) == "1.2 万", "Token 万位格式")
check(nexusTokens(999) == "999", "Token 个位格式")
check(nexusTokens(nil) == "—", "Token 空值")

print("NexusSelfTest: \(checks - failures)/\(checks) checks passed, failures=\(failures)")
exit(failures == 0 ? 0 : 1)
