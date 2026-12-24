import Foundation

/// 会话目录：按 live/stored 页合并、去重、保留 cursor；不持有活跃流状态。
public actor SessionCatalog {
    private var order: [String] = []
    private var byID: [String: SessionSummary] = [:]
    private var lastScope: String?
    private var nextCursor: String?

    public init() {}

    public var sessions: [SessionSummary] {
        order.compactMap { byID[$0] }
    }

    public var cursor: String? { nextCursor }
    public var scope: String? { lastScope }

    /// 应用一页 session.list 结果；`append == false` 时替换当前 scope 的目录。
    public func apply(page: SessionListPage, append: Bool = false) {
        if !append {
            order.removeAll()
            byID.removeAll()
        }
        for item in page.sessions {
            upsert(item, moveToFront: false)
        }
        lastScope = page.scope ?? lastScope
        nextCursor = page.nextCursor
    }

    public func upsert(_ summary: SessionSummary, moveToFront: Bool = true) {
        if let existing = byID[summary.id] {
            var merged = existing
            merged.title = summary.title
            merged.source = summary.source ?? merged.source
            merged.model = summary.model ?? merged.model
            merged.createdAt = summary.createdAt ?? merged.createdAt
            merged.updatedAt = summary.updatedAt ?? merged.updatedAt
            merged.lastActiveAt = summary.lastActiveAt ?? merged.lastActiveAt
            merged.messageCount = summary.messageCount ?? merged.messageCount
            merged.running = summary.running
            merged.archived = summary.archived || merged.archived
            merged.pinned = summary.pinned
            merged.preview = summary.preview ?? merged.preview
            merged.cwd = summary.cwd ?? merged.cwd
            merged.workspace = summary.workspace ?? merged.workspace
            merged.storedSessionID = summary.storedSessionID ?? merged.storedSessionID
            byID[summary.id] = merged
        } else {
            byID[summary.id] = summary
            order.append(summary.id)
        }
        if moveToFront, let index = order.firstIndex(of: summary.id) {
            order.remove(at: index)
            order.insert(summary.id, at: 0)
        }
    }

    public func session(id: String) -> SessionSummary? {
        byID[id]
    }

    public func setArchived(id: String, archived: Bool) {
        guard var summary = byID[id] else { return }
        summary.archived = archived
        byID[id] = summary
    }

    public func rename(id: String, title: String) {
        guard var summary = byID[id] else { return }
        summary.title = title
        byID[id] = summary
    }

    public func remove(id: String) {
        byID.removeValue(forKey: id)
        order.removeAll { $0 == id }
    }

    public func clear() {
        order.removeAll()
        byID.removeAll()
        lastScope = nil
        nextCursor = nil
    }

    /// 过滤当前目录（标题/预览/模型/cwd）；不修改存储。
    public func filtered(query: String, includeArchived: Bool = false) -> [SessionSummary] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return sessions.filter { summary in
            if !includeArchived && summary.archived { return false }
            if q.isEmpty { return true }
            let haystack = [summary.title, summary.preview ?? "", summary.model ?? "", summary.cwd ?? ""].joined(separator: "\n").lowercased()
            return haystack.contains(q)
        }
    }
}
