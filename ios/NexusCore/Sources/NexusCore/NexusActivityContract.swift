import Foundation

enum NexusActivityGroup: String, CaseIterable, Identifiable, Hashable {
    case processing, needsAttention, completed
    var id: String { rawValue }
    var title: String {
        switch self {
        case .processing: return "处理中"
        case .needsAttention: return "需要关注"
        case .completed: return "已完成"
        }
    }
    static func forStatus(_ status: String) -> Self {
        switch status {
        case "processing": return .processing
        case "completed": return .completed
        default: return .needsAttention // including unknown/new statuses, not success
        }
    }
}

struct NexusActivityTarget: Codable, Equatable {
    let type: String
    let id: String
    let agent: String?
    var isSupported: Bool {
        !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        ["task", "session", "chat", "message", "notification", "incident", "device", "project"].contains(type)
    }
}

struct NexusActivityItem: Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let status: String
    let progress: String
    let updated_at: Int?
    let source: String
    let kind: String
    let target: NexusActivityTarget?
    let evidence: String
    let linked_tasks: [NexusActivityItem]?
    let revision: Int?
    // Optional owner-entered fields are separate from aggregated progress.
    // Never initialize an editor from derived progress/status.
    let manual_status: String?
    let manual_progress: String?
    let task_ids: [String]?

    var group: NexusActivityGroup { .forStatus(status) }
    var statusLabel: String {
        switch status {
        case "processing": return "处理中"
        case "needs_attention": return "需要关注"
        case "completed": return "已完成"
        default: return "状态未知"
        }
    }
}

struct NexusActivitySource: Codable, Equatable, Identifiable {
    let id: String
    let status: String
    let detail: String
    var isAvailable: Bool { status == "available" }
    var statusLabel: String {
        switch status {
        case "available": return "已读取"
        case "partial": return "部分可用"
        case "unavailable": return "暂不可达"
        default: return "状态未知"
        }
    }
}

struct NexusActivityPage: Codable, Equatable {
    let items: [NexusActivityItem]
    let total: Int
    let offset: Int
    let next_offset: Int?
    let sources: [NexusActivitySource]
    let fetched_at: Int

    var sourcesConfirmed: Bool { !sources.isEmpty && sources.allSatisfy(\.isAvailable) }
    var complete: Bool { sourcesConfirmed && next_offset == nil }

    func valid(expectedOffset: Int, limit: Int = 100) -> Bool {
        guard offset == expectedOffset, offset >= 0, total >= 0, items.count <= limit,
              items.allSatisfy({ !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              Set(items.map(\.id)).count == items.count,
              Set(sources.map(\.id)).count == sources.count else { return false }
        if let next_offset {
            guard !items.isEmpty, next_offset > offset, next_offset <= total else { return false }
        }
        // Offset may exceed the new total if upstream entries disappear between pages.
        return true
    }
}

struct NexusActivityDetail: Codable {
    let item: NexusActivityItem
}

struct NexusActivityCollection: Equatable {
    private(set) var items: [NexusActivityItem] = []
    private(set) var page: NexusActivityPage?

    mutating func apply(_ incoming: NexusActivityPage, append: Bool) -> Bool {
        let expected = append ? page?.next_offset : 0
        guard let expected, incoming.valid(expectedOffset: expected) else { return false }
        if !append { items = incoming.items }
        else {
            // Upstream activity can reorder between pages. Deduplicate stable
            // IDs; keep the newest actual row, never invent missing rows/counts.
            for item in incoming.items {
                if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item }
                else { items.append(item) }
            }
        }
        page = incoming
        return true
    }

    func items(in group: NexusActivityGroup) -> [NexusActivityItem] {
        items.filter { $0.group == group }
    }

    var emptyCertain: Bool { page?.complete == true && page?.total == items.count }

    var linkableTasks: [NexusActivityItem] {
        let all = items + items.flatMap { $0.linked_tasks ?? [] }
        var known = Set<String>()
        return all.filter { item in
            guard item.kind == "task", item.target?.type == "task", item.target?.isSupported == true,
                  item.target?.agent?.isEmpty == false else { return false }
            return known.insert(item.id).inserted
        }
    }

    var goalsAvailable: Bool { page?.sources.contains { $0.id == "goals" && $0.isAvailable } == true }
}

enum NexusActivityEndpoint {
    static let limit = 100
    static func list(offset: Int) -> String? {
        guard offset >= 0 else { return nil }
        return "api/activity/v1?limit=\(limit)&offset=\(offset)"
    }
    static func detail(id: String) -> String? {
        guard !id.isEmpty, id.utf8.count <= 512, id != ".", id != "..",
              !id.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        // Encode the ID as exactly one path segment, not a URL or query.
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        guard let encoded = id.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return "api/activity/v1/" + encoded
    }
}

struct NexusGoalWrite: Encodable, Equatable {
    let title: String
    let progress: String
    let status: String
    let task_ids: [String]
    let revision: Int?

    var valid: Bool {
        let titleSize = title.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
        return titleSize > 0 && titleSize <= 240 && progress.unicodeScalars.count <= 512 &&
            ["unknown", "processing", "needs_attention", "completed"].contains(status) &&
            task_ids.count <= 30 && Set(task_ids).count == task_ids.count &&
            task_ids.allSatisfy { $0.hasPrefix("task-") } &&
            (revision.map { $0 > 0 } ?? true)
    }
}

extension NexusActivityItem {
    var goalCanEdit: Bool {
        kind == "goal" && revision.map { $0 > 0 } == true &&
        manual_status.map { ["unknown", "processing", "needs_attention", "completed"].contains($0) } == true &&
        manual_progress != nil && task_ids != nil
    }
}

extension NexusActivityEndpoint {
    static let goals = "api/activity/v1/goals"
    static func goal(id: String) -> String? {
        guard id.hasPrefix("goal-"), let path = detail(id: id) else { return nil }
        return goals + "/" + String(path.dropFirst("api/activity/v1/".count))
    }
}
