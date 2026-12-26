import Foundation

/// A shared clock and typed route for already-loaded native sessions. No network/index side effects.
enum NexusHistoryRoute: Hashable {
    case quick(UUID), hermes(String), provider(String,String)
}
struct NexusDrawerHistoryItem: Identifiable {
    let id: NexusHistoryRoute
    let title: String
    let source: String
    let stamp: Int?
    let pinned: Bool
    let archived: Bool
    let permitted: Bool

    static func seconds(_ stamp: Int?) -> Double? {
        guard let stamp, stamp > 0 else { return nil }
        return stamp > 10_000_000_000 ? Double(stamp) / 1000 : Double(stamp)
    }
    enum Bucket: String, CaseIterable, Hashable {
        case pinned = "已置顶", today = "今天", yesterday = "昨天", week = "过去七天"
        case earlier = "更早", future = "未来日期", unknown = "时间未知", protected = "受保护会话", archived = "已归档"
    }
    func bucket(now: Date, calendar: Calendar) -> Bucket {
        guard permitted else { return .protected }
        if archived { return .archived }
        if pinned { return .pinned }
        guard let seconds = Self.seconds(stamp) else { return .unknown }
        let day = calendar.startOfDay(for:Date(timeIntervalSince1970:seconds))
        let today = calendar.startOfDay(for:now)
        if day > today { return .future }
        if day == today { return .today }
        if let yesterday = calendar.date(byAdding:.day,value:-1,to:today), day == yesterday { return .yesterday }
        if let week = calendar.date(byAdding:.day,value:-6,to:today), day >= week { return .week }
        return .earlier
    }
    static func groups(_ items: [Self], now: Date = Date(), calendar: Calendar = .current) -> [Bucket:[Self]] {
        // Stable source order for equal/missing dates: don't fabricate a "today" timestamp for drafts.
        let ordered = items.enumerated().sorted { left, right in
            let lhs = left.element.permitted ? seconds(left.element.stamp) ?? 0 : 0
            let rhs = right.element.permitted ? seconds(right.element.stamp) ?? 0 : 0
            return lhs == rhs ? left.offset < right.offset : lhs > rhs
        }.map(\.element)
        return Dictionary(grouping:ordered) { $0.bucket(now:now,calendar:calendar) }
    }
}