import Foundation
var checked = 0
func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    guard condition() else { fatalError("activity contract: " + label) }
    checked += 1
}
func decode(_ json: String) throws -> NexusActivityPage { try JSONDecoder().decode(NexusActivityPage.self, from: Data(json.utf8)) }

let first = try decode("""
{"items":[
 {"id":"task:a","title":"A","status":"processing","progress":"实际阶段","updated_at":1700000000000,"source":"hermes","kind":"task","target":{"type":"task","id":"real-a","agent":"hermes"},"evidence":"task","linked_tasks":[]},
 {"id":"attention:b","title":"B","status":"unknown","progress":"","source":"dsh","kind":"attention","evidence":"unknown","linked_tasks":[]},
 {"id":"goal:c","title":"C","status":"completed","progress":"真实完成","source":"goals","kind":"goal","evidence":"receipt","linked_tasks":[{"id":"task:d","title":"D","status":"completed","progress":"real","source":"codex","kind":"task","target":{"type":"task","id":"d","agent":"codex"},"evidence":"receipt"}]}
],"total":4,"offset":0,"next_offset":3,"sources":[{"id":"hermes","status":"available","detail":""},{"id":"dsh","status":"partial","detail":"timeout"}],"fetched_at":1700000000000}
""")
check(first.valid(expectedOffset: 0), "decode exact contract")
check(first.items[0].group == .processing, "processing")
check(first.items[1].group == .needsAttention && first.items[1].statusLabel == "状态未知", "unknown not success")
check(first.items[2].group == .completed, "explicit completed")
check(first.items[2].linked_tasks?.first?.target?.agent == "codex", "linked exact target")
check(first.items[0].target?.id == "real-a" && first.items[0].target?.isSupported == true, "target identity")
check(!first.sourcesConfirmed && !first.complete, "partial sources not complete")
check(!first.valid(expectedOffset: 3), "offset mismatch")
check(NexusActivityGroup.forStatus("failed") == .needsAttention, "failed not completed")
check(NexusActivityGroup.forStatus("cancelled") == .needsAttention, "cancelled not completed")
check(NexusActivityGroup.forStatus("future-state") == .needsAttention, "future status unknown")
var collection = NexusActivityCollection()
check(collection.apply(first, append: false), "first page")
check(collection.items(in: .processing).count == 1, "processing section")
check(collection.items(in: .needsAttention).count == 1, "attention section")
check(collection.items(in: .completed).count == 1, "completed section")
check(!collection.emptyCertain, "partial sources and pagination not a confirmed empty")
let second = try decode("""
{"items":[{"id":"task:a","title":"A","status":"needs_attention","progress":"最新事件","source":"hermes","kind":"task","evidence":"new"},{"id":"task:e","title":"E","status":"processing","progress":"running","source":"dsh","kind":"task","evidence":"task"}],"total":5,"offset":3,"next_offset":null,"sources":[{"id":"hermes","status":"available","detail":""},{"id":"dsh","status":"available","detail":""}],"fetched_at":1700000010000}
""")
check(collection.apply(second, append: true), "valid continuation")
check(collection.items.count == 4, "deduplicated across reordered pages")
check(collection.items.first?.progress == "最新事件" && collection.items.first?.group == .needsAttention, "latest actual progress")
check(!collection.emptyCertain, "dedup doesn't fake complete total")
check(!collection.apply(second, append: true), "cursor exhausted")
let empty = try decode("""
{"items":[],"total":0,"offset":0,"next_offset":null,"sources":[{"id":"hermes","status":"available","detail":""}],"fetched_at":1700000000000}
""")
check(collection.apply(empty, append: false) && collection.items.isEmpty && collection.emptyCertain, "confirmed empty after refresh")
let unavailable = try decode("""
{"items":[],"total":0,"offset":0,"next_offset":null,"sources":[{"id":"hermes","status":"unavailable","detail":"read error"}],"fetched_at":1700000000000}
""")
check(collection.apply(unavailable, append: false) && !collection.emptyCertain, "unavailable cannot claim empty")
let noSources = try decode("""
{"items":[],"total":0,"offset":0,"next_offset":null,"sources":[],"fetched_at":1700000000000}
""")
check(!noSources.complete, "no sources cannot claim complete")
let badCursor = try decode("""
{"items":[],"total":1,"offset":0,"next_offset":0,"sources":[],"fetched_at":1700000000000}
""")
check(!badCursor.valid(expectedOffset: 0), "bad cursor rejected")
check(NexusActivityEndpoint.list(offset: 0) == "api/activity/v1?limit=100&offset=0", "list exact route")
check(NexusActivityEndpoint.list(offset: -1) == nil, "negative cursor rejected")
check(NexusActivityEndpoint.detail(id: "task/a?b#c") == "api/activity/v1/task%2Fa%3Fb%23c", "exact encoded path segment")
check(NexusActivityEndpoint.detail(id: "..") == nil && NexusActivityEndpoint.detail(id: "") == nil, "invalid path rejected")
check(!NexusActivityTarget(type: "unknown", id: "id", agent: nil).isSupported, "unknown route not enabled")
check(!NexusActivityTarget(type: "session", id: "", agent: "hermes").isSupported, "malformed session target")
let decoded = try JSONDecoder().decode(NexusActivityDetail.self, from: Data("""
{"item":{"id":"goal:test","title":"Test","status":"processing","progress":"real","source":"goals","kind":"goal","evidence":"explicit"}}
""".utf8))
check(decoded.item.id == "goal:test" && decoded.item.group == .processing, "detail contract")
let rawGoal = try JSONDecoder().decode(NexusActivityDetail.self, from: Data("""
{"item":{"id":"goal-test","title":"Target","status":"needs_attention","progress":"Aggregated","source":"nexus.activity.local","kind":"goal","evidence":"conflict","revision":4,"manual_status":"completed","manual_progress":"Owner text","task_ids":["task-real"],"linked_tasks":[{"id":"task-real","title":"Task","status":"processing","progress":"Observed","source":"hermes","kind":"task","target":{"type":"task","id":"real","agent":"hermes"},"evidence":"task"}]}}
""".utf8))
check(rawGoal.item.goalCanEdit, "revision and true manual fields available")
check(rawGoal.item.status == "needs_attention" && rawGoal.item.manual_status == "completed", "aggregate differs from owner status")
check(rawGoal.item.progress == "Aggregated" && rawGoal.item.manual_progress == "Owner text", "aggregate differs from owner progress")
check(!decoded.item.goalCanEdit, "old goal without raw fields cannot edit")
let update = NexusGoalWrite(title: rawGoal.item.title, progress: rawGoal.item.manual_progress!,
                            status: rawGoal.item.manual_status!, task_ids: rawGoal.item.task_ids!, revision: rawGoal.item.revision)
check(update.valid && update.revision == 4, "revision-bound update uses owner fields")
let create = NexusGoalWrite(title: "New", progress: "", status: "unknown", task_ids: ["task-real"], revision: nil)
check(create.valid, "explicit create payload")
let createJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(create)) as! [String: Any]
check(createJSON["revision"] == nil && (createJSON["task_ids"] as? [String]) == ["task-real"], "POST excludes revision and uses activity IDs")
let updateJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(update)) as! [String: Any]
check((updateJSON["revision"] as? Int) == 4 && (updateJSON["progress"] as? String) == "Owner text", "PUT exact raw owner fields")
let unlink = NexusGoalWrite(title: "Target", progress: "Owner text", status: "completed", task_ids: [], revision: 4)
check(unlink.valid && unlink.task_ids.isEmpty, "explicit unlink payload")
check(!NexusGoalWrite(title: " ", progress: "", status: "unknown", task_ids: [], revision: nil).valid, "blank title rejected")
check(!NexusGoalWrite(title: "X", progress: "", status: "succeeded", task_ids: [], revision: nil).valid, "invalid status rejected")
check(!NexusGoalWrite(title: "X", progress: "", status: "unknown", task_ids: ["real-target-id"], revision: nil).valid, "raw target ID not linkable")
check(!NexusGoalWrite(title: "X", progress: "", status: "unknown", task_ids: ["task-x","task-x"], revision: nil).valid, "duplicate link rejected")
check(!NexusGoalWrite(title: "X", progress: "", status: "unknown", task_ids: [], revision: 0).valid, "invalid revision")
check(NexusActivityEndpoint.goal(id: "goal-test") == "api/activity/v1/goals/goal-test", "PUT goal route")
check(NexusActivityEndpoint.goal(id: "task-real") == nil, "not a goal route")
let goalPage = NexusActivityPage(items: [rawGoal.item], total: 1, offset: 0, next_offset: nil,
                                sources: [NexusActivitySource(id: "goals", status: "available", detail: "")], fetched_at: 0)
check(collection.apply(goalPage, append: false) && collection.goalsAvailable, "goals source confirmed")
check(collection.linkableTasks.map(\.id) == ["task-real"], "real linked task ID selectable")
print("Activity UI contracts: \(checked)/\(checked)")
