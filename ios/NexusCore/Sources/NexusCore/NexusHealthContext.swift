import Foundation

/// An on-device, short-lived preview of selected HealthKit data. This never
/// requests permissions, writes files, calls the network or contains ECG IDs,
/// source bundle identifiers, device names or identifiers. The existing
/// recipient-specific SharedScope confirmation is still mandatory.
@MainActor
final class NexusHealthContext {
    static let shared = NexusHealthContext()
    private let store = NexusHealthStore()
    private struct Preview {
        let item: SharedItem
        let expires: Date
        let requested: Set<NexusHealthMetric>
    }
    private var previews: [String:Preview] = [:]

    var eligibleMetrics: [NexusHealthMetric] {
        let allowed = Self.requestedMetrics
        return NexusHealthMetric.allCases.filter{allowed.contains($0)}
    }
    private static var requestedMetrics: Set<NexusHealthMetric> {
        Set((UserDefaults.standard.array(forKey:"nexus.health.requested-types.v1") as? [String] ?? []).compactMap(NexusHealthMetric.init(rawValue:)))
    }
    func clear() { previews.removeAll() }

    /// Owner-selected dates and types only. Metric summaries are preferred; raw
    /// values are limited and included only by an explicit selection. The full
    /// raw history remains browsable on-device via NexusHealthStore.historyPage.
    func makeItem(metrics: Set<NexusHealthMetric>, from: Date, to: Date, includeRecentRaw: Bool = false) async throws -> SharedItem {
        guard store.isAvailable else {throw NexusHealthError.unavailable}
        guard from < to, to.timeIntervalSince(from) <= 366 * 86400 else {throw NexusHealthError.invalidRange}
        guard !metrics.isEmpty, metrics.isSubset(of:Self.requestedMetrics) else {throw NexusHealthError.unknownType}
        let calendar=Calendar.current
        let date=ISO8601DateFormatter()
        var sections=["Apple 健康；用户所选时间 \(date.string(from:from)) 至 \(date.string(from:to))，时区 \(calendar.timeZone.identifier)。"]
        let sorted=metrics.sorted{$0.id<$1.id}
        guard sorted.count <= 20 else {throw NexusHealthError.tooMany}
        for metric in sorted {
            try Task.checkCancellation()
            guard metrics.isSubset(of:Self.requestedMetrics) else {throw NexusHealthError.unknownType}
            do {
                var lines=[metric.title+"（"+metric.unit+"）"]
                if metric.supportsDailySummary {
                    let daily=try await store.daily(metric,from:from,to:to,calendar:calendar)
                    if daily.isEmpty { lines.append("此范围无可读取的每日记录。") }
                    else {
                        let values=daily.suffix(31).map{"\(date.string(from:$0.date)): \(String(format:"%.2f",$0.value))"}
                        lines.append("共 \(daily.count) 天有记录，最近至多31天："+values.joined(separator:"；"))
                    }
                }
                if includeRecentRaw || !metric.supportsDailySummary {
                    if includeRecentRaw {
                        let data=try await store.read(metric,from:from,to:to)
                        if data.records.isEmpty {lines.append("无可读取的原始记录。")}
                        else {
                            let entries=data.records.prefix(12).map{r in
                                "\(date.string(from:r.start))–\(date.string(from:r.end)) \(r.value.map{String(format:"%.2f",$0)} ?? r.label ?? "记录")"
                            }
                            lines.append("最近最多12条记录（\(data.isTruncated ? "范围过大，结果截断":"本次取得 \(data.records.count) 条")）："+entries.joined(separator:"；"))
                        }
                    } else {
                        lines.append("此类型仅有原始记录；本次未授权发送原始值。")
                    }
                }
                sections.append(lines.joined(separator:"\n"))
            } catch is CancellationError { throw CancellationError() }
            catch { sections.append(metric.title+"：读取失败，未取得数据。") }
        }
        guard metrics.isSubset(of:Self.requestedMetrics) else {throw NexusHealthError.unknownType}
        var preview=sections.joined(separator:"\n\n")
        if preview.count>4600 {preview=String(preview.prefix(4600))+"\n已达本次共享长度上限，部分项目未包含。"}
        preview+="\n缺失不等于零或拒绝许可；此数据不能替代医学诊断。"
        let id="local.health."+UUID().uuidString.lowercased()
        let item=SharedItem(id:id,kind:"health",label:"本轮 Apple 健康数据",preview:preview,source:"设备 HealthKit",permission:"仅本轮明确授权")
        previews=previews.filter{$0.value.expires>Date()}
        previews[id]=Preview(item:item,expires:Date().addingTimeInterval(900),requested:metrics)
        return item
    }

    func matches(_ item:SharedItem) -> Bool {
        guard let preview=previews[item.id],preview.expires > Date(),preview.requested.isSubset(of:Self.requestedMetrics) else {return false}
        return preview.item.preview==item.preview && preview.item.label==item.label && item.kind=="health"
    }
}
