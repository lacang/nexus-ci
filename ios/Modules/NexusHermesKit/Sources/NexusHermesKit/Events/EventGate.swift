import Foundation

// MARK: - 水位持久化

public struct SessionWatermark: Sendable, Equatable, Codable {
    public var sessionID: String
    public var lastSequence: Int
    public var replayEpoch: String?
    public var epoch: String?
    public var updatedAt: Date

    public init(sessionID: String, lastSequence: Int, replayEpoch: String? = nil, epoch: String? = nil, updatedAt: Date = Date()) {
        self.sessionID = sessionID
        self.lastSequence = lastSequence
        self.replayEpoch = replayEpoch
        self.epoch = epoch
        self.updatedAt = updatedAt
    }
}

public protocol SessionWatermarkStoring: Sendable {
    func loadAllWatermarks() async throws -> [SessionWatermark]
    func saveWatermark(_ watermark: SessionWatermark) async throws
    func deleteWatermark(sessionID: String) async throws
}

public actor InMemorySessionWatermarkStore: SessionWatermarkStoring {
    private var storage: [String: SessionWatermark]

    public init(initial: [SessionWatermark] = []) {
        var map: [String: SessionWatermark] = [:]
        for item in initial { map[item.sessionID] = item }
        self.storage = map
    }

    public func loadAllWatermarks() async throws -> [SessionWatermark] {
        Array(storage.values)
    }

    public func saveWatermark(_ watermark: SessionWatermark) async throws {
        storage[watermark.sessionID] = watermark
    }

    public func deleteWatermark(sessionID: String) async throws {
        storage.removeValue(forKey: sessionID)
    }

    public func snapshot() -> [SessionWatermark] {
        Array(storage.values)
    }
}

// MARK: - 重放窗口/结果

public struct ReplayWindow: Sendable, Equatable {
    public var events: [GatewayEvent]
    public var latestSeq: Int?
    public var lastSequence: Int?
    public var epoch: String?
    public var replayEpoch: String?
    public var truncated: Bool
    public var snapshotRequired: Bool
    public var error: String?

    public init(
        events: [GatewayEvent] = [],
        latestSeq: Int? = nil,
        lastSequence: Int? = nil,
        epoch: String? = nil,
        replayEpoch: String? = nil,
        truncated: Bool = false,
        snapshotRequired: Bool = false,
        error: String? = nil
    ) {
        self.events = events
        self.latestSeq = latestSeq
        self.lastSequence = lastSequence
        self.epoch = epoch
        self.replayEpoch = replayEpoch
        self.truncated = truncated
        self.snapshotRequired = snapshotRequired
        self.error = error
    }
}

public enum ReplayOutcome: Sendable, Equatable {
    case applied
    case snapshotRequired
    case truncated
    case notFound
    case failed(String)
}

public struct ReplayResult: Sendable, Equatable {
    public var outcome: ReplayOutcome
    public var events: [GatewayEvent]

    public init(outcome: ReplayOutcome, events: [GatewayEvent]) {
        self.outcome = outcome
        self.events = events
    }
}

public enum EventGateDecision: Sendable, Equatable {
    case deliver(GatewayEvent, sessionID: String?)
    case duplicate(sessionID: String, seq: Int)
    case held(sessionID: String)
}

public extension GatewayEvent {
    var replayEpochValue: String? { raw["replay_epoch"]?.stringValue }
    var authorityEpochValue: Int? { raw["authority_epoch"]?.intValue }
    var executionGenerationValue: Int? { raw["execution_generation"]?.intValue }
}

/// 每会话 seq 水位、epoch、replay hold 与重放窗口归并。
///
/// 规则：
/// - `seq <= lastSequence` 丢弃；无 seq 的事件直通（不参与顺序契约）；
/// - replay hold 期间带 seq 的 live 帧先缓存，窗口返回后与窗口合并按 seq 排序；
/// - `snapshot_required` / 会话 epoch 变化：清 cursor 并返回 `.snapshotRequired`；
/// - `truncated`：跳过整窗，把水位推到 head，只释放 head 之后的 held live 帧；
/// - 进程级 replay epoch 变化：清掉全部旧编号水位（不静默复用旧 seq）。
public actor SessionEventGate {
    private let store: any SessionWatermarkStoring
    private var watermarks: [String: SessionWatermark] = [:]
    private var loaded = false
    private var holding: Set<String> = []
    private var heldEvents: [String: [GatewayEvent]] = [:]
    private var processReplayEpoch: String?

    public init(store: any SessionWatermarkStoring = InMemorySessionWatermarkStore()) {
        self.store = store
    }

    public func load() async {
        guard !loaded else { return }
        loaded = true
        if let stored = try? await store.loadAllWatermarks() {
            for item in stored {
                watermarks[item.sessionID] = item
            }
        }
    }

    public func watermark(for sessionID: String) async -> SessionWatermark {
        await load()
        return watermarks[sessionID] ?? SessionWatermark(sessionID: sessionID, lastSequence: 0)
    }

    public func allWatermarks() async -> [SessionWatermark] {
        await load()
        return Array(watermarks.values).sorted { $0.sessionID < $1.sessionID }
    }

    public func lastSequence(for sessionID: String) async -> Int {
        await watermark(for: sessionID).lastSequence
    }

    public func beginReplayHold(for sessionID: String) async {
        await load()
        holding.insert(sessionID)
        heldEvents[sessionID] = []
    }

    public func beginReplayHold(sessions: [String]) async {
        for sessionID in sessions { await beginReplayHold(for: sessionID) }
    }

    public func isHolding(_ sessionID: String) -> Bool {
        holding.contains(sessionID)
    }

    public func heldCount(for sessionID: String) -> Int {
        heldEvents[sessionID]?.count ?? 0
    }

    /// 归并 live 事件；hold 期间带 seq 的事件先缓存，返回 `.held`。
    public func accept(_ event: GatewayEvent, fallbackSessionID: String? = nil) async -> EventGateDecision {
        await load()
        guard let sessionID = event.sessionID ?? fallbackSessionID else {
            return .deliver(event, sessionID: nil)
        }
        if holding.contains(sessionID), event.seq != nil {
            heldEvents[sessionID, default: []].append(event)
            return .held(sessionID: sessionID)
        }
        var current = watermarks[sessionID] ?? SessionWatermark(sessionID: sessionID, lastSequence: 0)
        if let seq = event.seq {
            if seq <= current.lastSequence {
                return .duplicate(sessionID: sessionID, seq: seq)
            }
            current.lastSequence = seq
            if let epoch = event.replayEpochValue, !epoch.isEmpty { current.replayEpoch = epoch }
            if let epoch = event.raw["replay_epoch"]?.stringValue, !epoch.isEmpty { current.epoch = epoch }
            current.updatedAt = Date()
            watermarks[sessionID] = current
            try? await store.saveWatermark(current)
        }
        return .deliver(event, sessionID: sessionID)
    }

    /// 消费一个 replay 窗口（session.events.since / client.hello per_session_replay）并释放 hold。
    public func completeReplay(sessionID: String, window: ReplayWindow) async -> ReplayResult {
        await load()
        var current = watermarks[sessionID] ?? SessionWatermark(sessionID: sessionID, lastSequence: 0)
        let held = heldEvents[sessionID] ?? []
        holding.remove(sessionID)
        heldEvents.removeValue(forKey: sessionID)

        if let error = window.error, !error.isEmpty {
            if error.lowercased().contains("not_found") || error.lowercased().contains("not found") {
                await clear(sessionID: sessionID)
                return ReplayResult(outcome: .notFound, events: [])
            }
            return ReplayResult(outcome: .failed(error), events: [])
        }

        // 会话级 replay_epoch 变化：旧编号不可信，清 cursor，走权威 resume。
        if let incomingEpoch = window.replayEpoch, !incomingEpoch.isEmpty,
           let existing = current.replayEpoch, !existing.isEmpty, existing != incomingEpoch {
            await clear(sessionID: sessionID)
            let delivered = await applySequence(held, sessionID: sessionID, startingFrom: 0)
            return ReplayResult(outcome: .snapshotRequired, events: delivered)
        }

        if window.snapshotRequired {
            await clear(sessionID: sessionID)
            let delivered = await applySequence(held, sessionID: sessionID, startingFrom: 0)
            return ReplayResult(outcome: .snapshotRequired, events: delivered)
        }

        let windowEvents = window.events.sorted { ($0.seq ?? Int.max) < ($1.seq ?? Int.max) }
        if window.truncated {
            let maxWindow = windowEvents.compactMap(\.seq).max() ?? 0
            let head = max(current.lastSequence, window.latestSeq ?? 0, window.lastSequence ?? 0, maxWindow)
            current.lastSequence = head
            current.updatedAt = Date()
            if let epoch = window.replayEpoch, !epoch.isEmpty { current.replayEpoch = epoch }
            if let epoch = window.epoch, !epoch.isEmpty { current.epoch = epoch }
            watermarks[sessionID] = current
            try? await store.saveWatermark(current)
            let candidates = held.filter { ($0.seq ?? -1) > head }.sorted { ($0.seq ?? Int.max) < ($1.seq ?? Int.max) }
            let delivered = await applySequence(candidates, sessionID: sessionID, startingFrom: head)
            return ReplayResult(outcome: .truncated, events: delivered)
        }

        // 正常窗口：窗口事件 + held live 帧合并、排序、去重，只应用 > lastSequence 的帧。
        var combined = windowEvents + held
        combined.sort { ($0.seq ?? Int.max) < ($1.seq ?? Int.max) }
        let starting = current.lastSequence
        if let epoch = window.replayEpoch, !epoch.isEmpty { current.replayEpoch = epoch }
        if let epoch = window.epoch, !epoch.isEmpty { current.epoch = epoch }
        if let latest = window.latestSeq, latest > current.lastSequence {
            // 只有当窗口没有事件时才直接推进到 latest（避免跳过尚未应用的未来事件）。
            if windowEvents.isEmpty { current.lastSequence = latest }
        }
        watermarks[sessionID] = current
        try? await store.saveWatermark(current)
        let delivered = await applySequence(combined, sessionID: sessionID, startingFrom: starting)
        if let latest = window.latestSeq {
            await advance(sessionID: sessionID, to: latest)
        }
        return ReplayResult(outcome: .applied, events: delivered)
    }

    /// 采用会话级 replay_epoch（来自 session.create/resume snapshot；不是 gateway.ready 的进程 epoch）。
    public func setReplayEpoch(sessionID: String, replayEpoch: String?, epoch: String? = nil) async {
        await load()
        var current = watermarks[sessionID] ?? SessionWatermark(sessionID: sessionID, lastSequence: 0)
        if let replayEpoch, !replayEpoch.isEmpty { current.replayEpoch = replayEpoch }
        if let epoch, !epoch.isEmpty { current.epoch = epoch }
        current.updatedAt = Date()
        watermarks[sessionID] = current
        try? await store.saveWatermark(current)
    }

    /// 丢弃某个会话水位（not_found / 会话删除 / replay_gap 后的权威恢复）。
    public func clear(sessionID: String) async {
        watermarks.removeValue(forKey: sessionID)
        try? await store.deleteWatermark(sessionID: sessionID)
    }

    /// truncated 后把水位推进到已知 head（不产生事件）。
    public func advance(sessionID: String, to sequence: Int) async {
        guard sequence > 0 else { return }
        var current = watermarks[sessionID] ?? SessionWatermark(sessionID: sessionID, lastSequence: 0)
        if sequence > current.lastSequence {
            current.lastSequence = sequence
            current.updatedAt = Date()
            watermarks[sessionID] = current
            try? await store.saveWatermark(current)
        }
    }

    /// 进程级 replay_epoch：首次采纳；变化时清掉所有旧编号水位，返回被清水的会话。
    public func adoptProcessReplayEpoch(_ epoch: String?) async -> [String] {
        await load()
        guard let epoch, !epoch.isEmpty else { return [] }
        guard let existing = processReplayEpoch else {
            processReplayEpoch = epoch
            return []
        }
        guard existing != epoch else { return [] }
        processReplayEpoch = epoch
        let ids = Array(watermarks.keys).sorted()
        watermarks.removeAll()
        for id in ids { try? await store.deleteWatermark(sessionID: id) }
        return ids
    }

    public func processEpoch() -> String? {
        processReplayEpoch
    }

    /// 重放窗口/held 事件逐个按 seq 应用并推进水位；无 seq 的事件直通。
    private func applySequence(_ events: [GatewayEvent], sessionID: String, startingFrom: Int) async -> [GatewayEvent] {
        var current = watermarks[sessionID] ?? SessionWatermark(sessionID: sessionID, lastSequence: startingFrom)
        current.lastSequence = max(current.lastSequence, startingFrom)
        var delivered: [GatewayEvent] = []
        for event in events {
            if let seq = event.seq {
                if seq <= current.lastSequence { continue }
                current.lastSequence = seq
            }
            if let epoch = event.replayEpochValue, !epoch.isEmpty { current.replayEpoch = epoch }
            delivered.append(event)
        }
        current.updatedAt = Date()
        watermarks[sessionID] = current
        try? await store.saveWatermark(current)
        return delivered
    }
}
