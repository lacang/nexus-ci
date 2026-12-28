import Foundation

/// Display policy only: timestamps are evidence, not proof of recovery; no command is authorized here.
public enum NexusOperationsPresentation {
    public static func recent(_ timestamp: Int?, now: Date = Date(), seconds: TimeInterval = 120) -> Bool {
        guard let timestamp, timestamp > 0 else { return false }
        let time = Double(timestamp) / (timestamp > 10_000_000_000 ? 1000 : 1)
        let age = now.timeIntervalSince1970 - time
        return age >= -30 && age <= seconds
    }

    public static func serviceTarget(_ target: NexusTarget) -> NexusTarget? {
        if target.type == "device" || target.type == "service" {
            switch target.id.lowercased() {
            case "server", "dsh", "hermes", "taiyi", "nexus": return NexusTarget(type:"device",id:"server")
            case "mac", "dsh-mac", "dshmac": return NexusTarget(type:"device",id:"mac")
            case "zero", "mitv", "c152", "p4x":
                return target.type == "device" ? target : nil
            default: return nil
            }
        }
        if target.type == "alert" { return NexusTarget(type:"notification",id:target.id) }
        return ["project","task","session","chat","notification","message","incident"].contains(target.type) ? target : nil
    }

    /// Taiyi's incident/blocked workflow and explicit approval/question are durable
    /// records. A notification-only alarm is an observation, not an outstanding decision.
    public static func actionable(_ item: AttentionItem) -> Bool {
        guard item.resolved != true, item.need_user == true else { return false }
        let kind = item.kind?.lowercased()
        if kind == "approval" || kind == "question" { return true }
        return item.source == "taiyi" && (kind == "incident" || kind == "task")
    }

    public static func historical(_ item: AttentionItem, now: Date = Date()) -> Bool {
        if item.resolved == true { return true }
        if actionable(item) || item.source == "taiyi" { return false }
        return !recent(item.ts, now: now, seconds: 24 * 3600)
    }

    public enum ResourceState: String {
        case stale, disconnected, unknown, partial, critical, busy, idle, moderate
        public var label: String {
            switch self {
            case .stale: return "采样过期 · 待刷新"
            case .disconnected: return "离线"
            case .unknown: return "连接待确认"
            case .partial: return "在线 · 部分指标未知"
            case .critical: return "资源压力过高"
            case .busy: return "资源使用较高"
            case .idle: return "CPU 使用较低"
            case .moderate: return "在线 · 采样指标正常"
            }
        }
    }

    public static func validPercent(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0, value <= 100 else { return nil }
        return value
    }
    public static func validRate(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }
    public static func resourceState(online: Bool?, fetched: Int?, values: [Double?], receive: Double?, send: Double?, now: Date = Date()) -> ResourceState {
        guard recent(fetched, now: now) else { return .stale }
        if online == false { return .disconnected }
        guard online == true else { return .unknown }
        let readings = values.compactMap(validPercent)
        if readings.contains(where: { $0 >= 95 }) { return .critical }
        if readings.contains(where: { $0 >= 80 }) { return .busy }
        guard !values.isEmpty, readings.count == values.count, validRate(receive) != nil, validRate(send) != nil else { return .partial }
        if let cpu = validPercent(values.first ?? nil), cpu < 15 { return .idle }
        return .moderate
    }

    public static func taskStatus(_ value: String?) -> String? {
        switch value?.lowercased() {
        case "running", "active", "working", "executing", "in_progress": return "运行中"
        case "queued", "pending", "waiting": return "排队中"
        case "blocked", "awaiting_approval", "needs_approval": return "等待处理"
        default: return nil
        }
    }
}
