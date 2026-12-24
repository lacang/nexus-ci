import Foundation

/// 会话运行时存储：按 sessionID 隔离状态；切换 active 不会清空/覆盖其他会话。
public actor SessionStore {
    private var runtimes: [String: SessionRuntime] = [:]
    private var activeID: String?
    private var attachedIDs: Set<String> = []
    private var lastStatusText: [String: String] = [:]

    public init() {}

    public var activeSessionID: String? { activeID }

    public func setActive(_ sessionID: String?) {
        activeID = sessionID
    }

    public func runtime(_ sessionID: String) -> SessionRuntime? {
        runtimes[sessionID]
    }

    public func allRuntimes() -> [SessionRuntime] {
        Array(runtimes.values).sorted { $0.sessionID < $1.sessionID }
    }

    public func attachedSessions() -> [String] {
        Array(attachedIDs).sorted()
    }

    public func isAttached(_ sessionID: String) -> Bool {
        attachedIDs.contains(sessionID)
    }

    public func markAttached(_ sessionID: String, attached: Bool = true) {
        if attached {
            attachedIDs.insert(sessionID)
            var runtime = ensure(sessionID)
            runtime.attached = true
            runtimes[sessionID] = runtime
        } else {
            attachedIDs.remove(sessionID)
            if var runtime = runtimes[sessionID] {
                runtime.attached = false
                runtimes[sessionID] = runtime
            }
        }
    }

    public func ensure(_ sessionID: String) -> SessionRuntime {
        if let runtime = runtimes[sessionID] { return runtime }
        let runtime = SessionRuntime(sessionID: sessionID)
        runtimes[sessionID] = runtime
        return runtime
    }

    public func upsert(_ runtime: SessionRuntime) {
        runtimes[runtime.sessionID] = runtime
    }

    public func apply(snapshot: SessionSnapshot, sessionID: String, identity: ClientIdentity? = nil) {
        var runtime = ensure(sessionID)
        runtime.storedSessionID = snapshot.storedSessionID ?? runtime.storedSessionID
        if let info = snapshot.info {
            if let title = info["title"]?.stringValue { runtime.title = title }
            if let state = info["execution_state"]?.stringValue { runtime.executionState = state }
        }
        if let running = snapshot.running { runtime.running = running }
        if let generation = snapshot.executionGeneration { runtime.executionGeneration = generation }
        if let epoch = snapshot.authorityEpoch { runtime.authorityEpoch = epoch }
        if let revision = snapshot.revision { runtime.revision = revision }
        if let last = snapshot.lastSequence {
            runtime.lastSequence = max(runtime.lastSequence, last)
            runtime.watermark = max(runtime.watermark, last)
        }
        if let replayEpoch = snapshot.replayEpoch, !replayEpoch.isEmpty {
            runtime.replayEpoch = replayEpoch
        }
        if let open = snapshot.openRequests {
            runtime.openRequests = open
        }
        if snapshot.running == false {
            runtime.executionState = runtime.executionState ?? "idle"
        }
        runtime.lastUpdatedAt = Date()
        runtimes[sessionID] = runtime
    }

    /// 事件归并到会话运行时；只改本 session，不触碰其他会话。
    public func apply(event: GatewayEvent, fallbackSessionID: String? = nil) {
        guard let sessionID = event.sessionID ?? fallbackSessionID else { return }
        var runtime = ensure(sessionID)
        if let seq = event.seq {
            runtime.lastSequence = max(runtime.lastSequence, seq)
            runtime.watermark = max(runtime.watermark, seq)
        }
        if let replayEpoch = event.raw["replay_epoch"]?.stringValue, !replayEpoch.isEmpty {
            runtime.replayEpoch = replayEpoch
        }
        if let epoch = event.raw["replay_epoch"]?.stringValue, !epoch.isEmpty {
            runtime.epoch = epoch
        }
        if let authority = event.raw["authority_epoch"]?.intValue {
            runtime.authorityEpoch = authority
        }
        if let generation = event.raw["execution_generation"]?.intValue {
            runtime.executionGeneration = generation
        }
        switch event.kind {
        case .messageStart:
            runtime.running = true
            runtime.executionState = "running"
        case .messageComplete:
            runtime.running = false
            runtime.executionState = "idle"
        case .error:
            runtime.running = false
            runtime.executionState = "failed"
        case .sessionTitle(let payload):
            if let title = payload.title, !title.isEmpty { runtime.title = title }
        default:
            break
        }
        // status.update 只记录会话最近状态文本，不覆盖 running。
        if event.type == "status.update", let text = event.payload["text"]?.stringValue, !text.isEmpty {
            lastStatusText[sessionID] = text
        }
        if event.type == "session.info" {
            if let title = event.payload["title"]?.stringValue, !title.isEmpty { runtime.title = title }
            if let gen = event.payload["execution_generation"]?.intValue { runtime.executionGeneration = gen }
            if let rev = event.payload["revision"]?.intValue { runtime.revision = rev }
            if let running = event.payload["running"]?.boolValue { runtime.running = running }
            if let state = event.payload["execution_state"]?.stringValue { runtime.executionState = state }
            if let title = event.payload["session_title"]?.stringValue, !title.isEmpty { runtime.title = title }
        }
        if event.type == "sessions.changed" || event.type == "session.updated" {
            if let running = event.payload["running"]?.boolValue { runtime.running = running }
        }
        runtime.lastUpdatedAt = Date()
        runtimes[sessionID] = runtime
    }

    public func recordOpenRequests(_ requests: [OpenRequestEntry], sessionID: String) {
        var runtime = ensure(sessionID)
        runtime.openRequests = requests
        runtimes[sessionID] = runtime
    }

    public func clearOpenRequests(sessionID: String) {
        var runtime = ensure(sessionID)
        runtime.openRequests = []
        runtimes[sessionID] = runtime
    }

    public func applyReplayEpoch(_ epoch: String?, adopt: Bool = true) -> [String] {
        guard adopt, let epoch, !epoch.isEmpty else { return [] }
        var cleared: [String] = []
        for (id, var runtime) in runtimes {
            if let existing = runtime.replayEpoch, !existing.isEmpty, existing != epoch {
                runtime.lastSequence = 0
                runtime.watermark = 0
                runtime.replayEpoch = epoch
                runtime.epoch = epoch
                runtimes[id] = runtime
                cleared.append(id)
            } else {
                runtime.replayEpoch = epoch
                runtime.epoch = runtime.epoch ?? epoch
                runtimes[id] = runtime
            }
        }
        return cleared.sorted()
    }

    public func clearWatermark(sessionID: String) {
        guard var runtime = runtimes[sessionID] else { return }
        runtime.lastSequence = 0
        runtime.watermark = 0
        runtimes[sessionID] = runtime
    }

    public func noteSequence(sessionID: String, seq: Int, replayEpoch: String? = nil, epoch: String? = nil) {
        var runtime = ensure(sessionID)
        runtime.lastSequence = max(runtime.lastSequence, seq)
        runtime.watermark = max(runtime.watermark, seq)
        if let replayEpoch, !replayEpoch.isEmpty { runtime.replayEpoch = replayEpoch }
        if let epoch, !epoch.isEmpty { runtime.epoch = epoch }
        runtimes[sessionID] = runtime
    }

    public func setRevision(sessionID: String, revision: Int?, generation: Int? = nil, title: String? = nil) {
        var runtime = ensure(sessionID)
        if let revision { runtime.revision = revision }
        if let generation { runtime.executionGeneration = generation }
        if let title { runtime.title = title }
        runtime.lastUpdatedAt = Date()
        runtimes[sessionID] = runtime
    }

    public func remove(_ sessionID: String) {
        runtimes.removeValue(forKey: sessionID)
        attachedIDs.remove(sessionID)
        if activeID == sessionID { activeID = nil }
    }

    public func statusText(sessionID: String) -> String? {
        lastStatusText[sessionID]
    }
}
