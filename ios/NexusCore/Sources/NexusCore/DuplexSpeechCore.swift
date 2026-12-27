import Foundation

/// An Apple on-device ASR task can reset its transcription at any time.
/// Every event is tied to the recognition request that produced it.
struct DuplexRecognitionEvent: Equatable {
    let segment: UUID
    let text: String
    let final: Bool
    let failed: Bool
    init(segment: UUID, text: String, final: Bool, failed: Bool = false) {
        self.segment = segment; self.text = text; self.final = final; self.failed = failed
    }
}

/// Accept real synthesizer boundaries only. In particular, future words in a
/// queued sentence must not be treated as acoustic echo or shown as spoken.
struct VoiceSpokenWindow {
    private(set) var current = ""
    private(set) var echo = ""
    private var seenThrough = 0

    mutating func advance(in text: String, range: NSRange) {
        let units = text.utf16.count
        guard range.location >= 0, range.length > 0, range.location < units,
              range.length <= units - range.location else { return }
        let end = range.location + range.length
        guard end > seenThrough, let full = Range(range, in: text) else { return }
        let start = max(seenThrough, range.location)
        guard let added = Range(NSRange(location: start, length: end - start), in: text) else { return }
        current = String(text[full].prefix(80))
        echo = String((echo + String(text[added])).suffix(24))
        seenThrough = end
    }
}

/// A final can correct a streaming reply after its first sentence was queued.
/// This gate concerns only possibly-spoken text, never unspoken pending tail.
struct VoiceReplyRevisionGate {
    enum Action: Equatable {
        case append, wait, stopStale, announce(stopFirst: Bool)
    }
    private var staleStopped = false
    private var announced = false

    mutating func observe(_ text: String, queued: String, final: Bool) -> Action {
        if announced { return .wait }
        if !staleStopped {
            if text.hasPrefix(queued) { return .append }
            // A transient empty/short SSE snapshot is not a confirmed rewrite.
            if !final && queued.hasPrefix(text) { return .wait }
        }
        if final {
            announced = true
            return .announce(stopFirst: !staleStopped)
        }
        if staleStopped { return .wait }
        staleStopped = true
        return .stopStale
    }
}

enum DuplexText {
    static func normalized(_ value: String) -> String {
        value.lowercased().unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0)
        }.map { String($0) }.joined()
    }

    // Only swallow a standalone playback control during a real interruption.
    // A longer sentence and the same words in ordinary dictation are content.
    static func localStop(_ phrase: String, interrupted: Bool) -> Bool {
        interrupted && ["停", "停止", "停下", "先停", "暂停", "先别说了", "别说了", "等一下", "stop"].contains(normalized(phrase))
    }

    static func qualifiesForBargeIn(_ value: String) -> Bool {
        let text = normalized(value)
        return text.count >= 2 || ["停", "等", "不"].contains(text)
    }

    /// Voice processing is the acoustic cancellation path. This is a second,
    /// conservative text filter for residual playback leaking into ASR.
    /// Explicit interrupt words must never be suppressed.
    static func likelyEcho(_ candidate: String, playback: String) -> Bool {
        let heard = normalized(candidate)
        let reference = normalized(playback)
        guard !heard.isEmpty, !reference.isEmpty else { return false }
        if localStop(heard, interrupted: true) || ["等", "不"].contains(heard) { return false }
        if heard.count == 1 { return reference.contains(heard) }
        if reference.contains(heard) { return true }
        // Recognizers may add a final character or misrecognize one character.
        // Do not discard genuinely unrelated brief interruptions.
        if heard.count >= 6 {
            let chars = Array(heard)
            let windows = (0...(chars.count - 3)).map { String(chars[$0..<($0 + 3)]) }
            let matches = windows.filter { reference.contains($0) }.count
            return Double(matches) / Double(windows.count) >= 0.75
        }
        return false
    }

    /// Consume only new text, avoiding duplicate synthesis as SSE accumulates.
    /// Speech begins at the first natural boundary; long unpunctuated replies
    /// also produce bounded chunks. A corrected final reply is not replayed.
    static func nextSpeechChunk(_ value: String, after cursor: String, final: Bool) -> String {
        guard value.hasPrefix(cursor) else { return "" }
        let tail = value.dropFirst(cursor.count)
        guard !tail.isEmpty else { return "" }
        let limit = 120
        if final { return String(tail.prefix(limit)) }
        let window = tail.prefix(limit)
        if let boundary = window.firstIndex(where: { "。！？!?；\n".contains($0) }) {
            return String(window[...boundary])
        }
        // Commas are reasonable low-latency boundaries after a full phrase.
        if let boundary = window.firstIndex(where: { "，,、;".contains($0) }),
           window.distance(from: window.startIndex, to: boundary) >= 12 {
            return String(window[...boundary])
        }
        guard window.count >= 44 else { return "" }
        if let space = window.lastIndex(where: { $0.isWhitespace }),
           window.distance(from: window.startIndex, to: space) >= 24 {
            return String(window[...space])
        }
        return String(window.prefix(44))
    }

    static func ttsChunks(_ value: String) -> [String] {
        var rest = value
        var chunks: [String] = []
        while !rest.isEmpty {
            let part = nextSpeechChunk(rest, after: "", final: true)
            guard !part.isEmpty else { break }
            let clean = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty { chunks.append(clean) }
            rest.removeFirst(part.count)
        }
        return chunks
    }
}

/// Keeps only the latest hypothesis for a segment. Final and timeout
/// boundaries commit a segment exactly once rather than appending revisions.
struct DuplexCaptureBuffer {
    private var current: UUID?
    private var finalized: [UUID] = []
    private var pieces: [String] = []
    private(set) var partial = ""

    var phrase: String { (pieces + [partial]).filter { !$0.isEmpty }.joined(separator: " ") }

    func accepts(_ event: DuplexRecognitionEvent) -> Bool {
        !event.failed && !finalized.contains(event.segment)
    }

    @discardableResult
    mutating func ingest(_ event: DuplexRecognitionEvent, playback: String = "") -> Bool {
        guard accepts(event) else { return false }
        let previous = phrase
        if current != event.segment {
            commitCurrent()
            current = event.segment
        }
        let candidate = event.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.isEmpty && event.final {
            // A terminal callback with no hypothesis must not erase the last
            // recognized partial, which was already visible to the owner.
        } else if !DuplexText.likelyEcho(candidate, playback: playback) {
            partial = candidate
        } else if partial.isEmpty || DuplexText.likelyEcho(partial, playback: playback) {
            partial = ""
        }
        if event.final { commitCurrent() }
        return previous != phrase
    }

    /// A recoverable partial from a failing ASR task is neither final speech
    /// nor permission to send a model request. Do not disturb another segment.
    mutating func retireFailure(_ event: DuplexRecognitionEvent, playback: String) -> (confirmed: String, uncertain: String)? {
        guard event.failed, !finalized.contains(event.segment), current == nil || current == event.segment else { return nil }
        let candidate = event.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let usable = !candidate.isEmpty && !DuplexText.likelyEcho(candidate, playback: playback)
        guard (current == event.segment && !partial.isEmpty) || usable else { return nil }
        let confirmed = pieces.joined(separator: " ")
        let uncertain = usable ? candidate : partial
        current = event.segment
        _ = take()
        return (confirmed, uncertain)
    }

    mutating func take() -> String {
        commitCurrent()
        let value = phrase
        pieces.removeAll(keepingCapacity: true)
        return value
    }

    /// Preserve only finalized recognition when capture must stop. Partial
    /// hypotheses can still change and are not silently converted into drafts.
    mutating func takeConfirmedOnly() -> String {
        partial = ""
        return take()
    }

    mutating func clear() {
        _ = take()
    }

    private mutating func commitCurrent() {
        if !partial.isEmpty { pieces.append(partial) }
        partial = ""
        if let current {
            finalized.append(current)
            if finalized.count > 24 { finalized.removeFirst(finalized.count - 24) }
        }
        current = nil
    }
}

/// Only measured signal reaches the avatar; invalid or unavailable samples are
/// silence, and the user's reduced-motion setting overrides scaling.
enum DuplexMeter {
    static func normalized(_ measured: Double, gain: Double) -> Double {
        guard measured.isFinite, gain.isFinite, measured >= 0, gain >= 0 else { return 0 }
        return min(1, max(0, measured * gain))
    }

    static func avatarScale(level: Double, reduceMotion: Bool) -> Double {
        guard !reduceMotion else { return 1 }
        return 1 + 0.065 * normalized(level, gain: 1)
    }
}


/// Session lifetime independent of the sheet presenting the call.
/// No persistent setting can start a microphone; permission is per call.
struct VoiceCallLifecycle: Equatable {
    private(set) var active = false
    private(set) var presented = false
    private(set) var inBackground = false
    private(set) var backgroundAllowed = false

    @discardableResult mutating func begin() -> Bool {
        guard !active else { return false }
        active = true
        presented = true
        inBackground = false
        backgroundAllowed = false
        return true
    }

    mutating func minimize() { if active { presented = false } }
    mutating func resume() { if active && !inBackground { presented = true } }

    mutating func allowBackground(_ allowed: Bool) {
        // Only a visible user can grant, but revocation always wins.
        guard active && (!allowed || !inBackground) else { return }
        backgroundAllowed = allowed
    }

    /// Caller must immediately release microphone/audio when false. Merely
    /// returning to active never restarts an ended call.
    mutating func enterBackground() -> Bool {
        guard active else { return false }
        inBackground = true
        presented = false
        return backgroundAllowed
    }

    mutating func enterForeground() { inBackground = false }

    mutating func end() {
        active = false
        presented = false
        inBackground = false
        backgroundAllowed = false
    }

    static func localHangup(_ transcript: String) -> Bool {
        ["挂断通话", "结束通话", "结束语音通话"].contains(DuplexText.normalized(transcript))
    }
}

struct VoiceSynthesisUsage: Codable, Equatable {
    private(set) var attemptedCharacters = 0
    private(set) var observedCompletedCharacters = 0
    private(set) var attemptedRequests = 0
    private(set) var observedCompletedRequests = 0

    mutating func attempted(_ characters: Int) {
        guard characters > 0 else { return }
        attemptedCharacters += characters
        attemptedRequests += 1
    }

    mutating func completed(_ characters: Int) {
        guard characters > 0 else { return }
        observedCompletedCharacters += characters
        observedCompletedRequests += 1
    }
}

/// At most one neutral audible acknowledgement for a real controlled-tool
/// dispatch event. Caller enforces current request and authenticated privacy.
/// No tool labels, arguments or results enter voice feedback or TTS payload.
struct VoiceToolFeedbackGate {
    private var announced: UUID?
    mutating func consume(request: UUID, current: UUID, eligible: Bool) -> String? {
        guard eligible, request == current, announced != request else { return nil }
        announced = request
        return "我正在调用工具，稍等一下。"
    }
}

enum VoiceBackgroundPolicy {
    static func permits(active: Bool, inBackground: Bool, authenticated: Bool, locked: Bool,
                        privacyPermits: Bool, protected: Bool, mode: String, hasSession: Bool) -> Bool {
        active && !inBackground && authenticated && !locked && privacyPermits && !protected &&
            ["dot", "provider"].contains(mode) && hasSession
    }
}

/// Watch exactly one already-running, explicitly selected DSH session.
/// DSH's event receipt identifies a session/turn, not a named sub-job. Do not
/// infer completion from disappearance, stale replay or assistant text.
struct VoiceActivityObservation {
    let agent: String
    let id: String
    let afterSequence: Int
    let afterTimestamp: Int
    private(set) var terminal: String?

    init(agent: String, id: String, afterSequence: Int, afterTimestamp: Int) {
        self.agent = agent; self.id = id
        self.afterSequence = afterSequence; self.afterTimestamp = afterTimestamp
    }

    mutating func observe(agent: String?, id: String?, sequence: Int, timestamp: Int?,
                          type: String, evidence: String?, reason: String?) -> Bool {
        guard terminal == nil, agent == self.agent, id == self.id, sequence > afterSequence,
              let timestamp, timestamp > afterTimestamp, evidence == "DSH turn/end" else { return false }
        switch type {
        case "task.completed" where reason == "completed": terminal = "已收到完成回执"
        case "task.failed" where reason == "failed" || reason == "error": terminal = "已收到失败回执"
        case "task.cancelled" where ["cancelled", "canceled", "stopped"].contains(reason ?? ""): terminal = "已收到取消回执"
        default: return false
        }
        return true
    }
}

struct VoiceBackgroundNoticeQueue {
    private var seen = Set<String>()
    private var pending: [(id: String, message: String)] = []
    private var sequenceByID: [String: Int] = [:]
    func number(for id: String) -> Int? { sequenceByID[id] }
    mutating func keepAuthorized(_ ids: Set<String>) {
        pending.removeAll { !ids.contains($0.id) }
    }
    mutating func observe(id: String, status: String, enabled: Bool) {
        if sequenceByID[id] == nil { sequenceByID[id] = sequenceByID.count + 1 }
        let label: String
        switch status {
        case "completed": label = "已完成"
        case "failed": label = "已失败"
        case "cancelled": label = "已确认取消"
        default: return
        }
        guard seen.insert(id).inserted, enabled else { return }
        // Only a call-local ordinal and terminal category enter speech.
        guard let number = sequenceByID[id] else { return }
        pending.append((id, "后台任务" + String(number) + "号" + label + "，可以查看任务回执。"))
    }
    mutating func next(enabled: Bool) -> String? {
        guard enabled else { pending.removeAll(); return nil }
        guard !pending.isEmpty else { return nil }
        return pending.removeFirst().message
    }
    mutating func discard() { pending.removeAll() }
}

/// A stale close must not release a later device/audio owner. The actual
/// AVAudioSession lease wraps this deterministic policy on the main actor.
struct VoiceAudioOwnership {
    private(set) var owner: UUID?
    mutating func claim(_ id: UUID) -> Bool {
        guard owner == nil || owner == id else { return false }
        owner = id
        return true
    }
    func owns(_ id: UUID) -> Bool { owner == id }
    mutating func release(_ id: UUID) -> Bool {
        guard owner == id else { return false }
        owner = nil
        return true
    }
}

/// Text input is intentionally independent from a failed route. Do not
/// reopen a mic or attempt TTS to deliver an explicitly typed message.
enum VoiceTurnSpeechOutput {
    /// A call-local choice can only narrow global permission; changing to
    /// an external processor is never implicit and revocation takes priority.
    static func cloudForNextTurn(requested: Bool, globallyAllowed: Bool) -> Bool {
        requested && globallyAllowed
    }
}

enum VoiceTurnIOPolicy {
    static func permitsDispatch(typed: Bool, muted: Bool, suspended: Bool) -> Bool {
        typed || (!muted && !suspended)
    }
}

enum VoiceRecoveryDraft {
    static func merge(_ existing: String, _ recovered: String) -> String {
        [existing, recovered].filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n")
    }
}


/// Unsent speech and uncertain delivery remain distinct. No automatic retry,
/// no raw audio, and no assistant response is captured by recovery.
struct VoiceRecoverySnapshot: Equatable {
    var typed = ""
    var queued = ""
    var uncertain = ""
    var empty: Bool { [typed, queued, uncertain].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    var editable: String { VoiceRecoveryDraft.merge(typed, queued) }
    var allText: String { VoiceRecoveryDraft.merge(editable, uncertain) }
    mutating func append(_ other: VoiceRecoverySnapshot) {
        typed = VoiceRecoveryDraft.merge(typed, other.typed)
        queued = VoiceRecoveryDraft.merge(queued, other.queued)
        uncertain = VoiceRecoveryDraft.merge(uncertain, other.uncertain)
    }
}

/// The conversation thread is not itself a model route. Freeze the selected
/// provider/model/effort/endpoint, so changing one cannot redirect queued speech.
struct VoiceRouteIdentity: Hashable {
    let provider: String
    let model: String
    let effort: String
    let endpoint: String
}

/// Distinguish a local phrase from a request whose delivery is unconfirmed.
struct VoicePendingDispatch {
    private(set) var invoked = false
    mutating func begin() { invoked = false }
    mutating func invoke() { invoked = true }
    func recover(_ phrase: String) -> VoiceRecoverySnapshot {
        invoked ? .init(uncertain: phrase) : .init(typed: phrase)
    }
}

/// A login generation is random and process-local, not a retained credential.
struct VoiceRecoveryBinding: Hashable {
    let generation: UUID
    let server: String
    let scope: String
    let session: String
    let route: VoiceRouteIdentity?

    init(generation: UUID, server: String, scope: String, session: String, route: VoiceRouteIdentity? = nil) {
        self.generation = generation
        self.server = server
        self.scope = scope
        self.session = session
        self.route = route
    }
}

struct VoiceRecoveryBuffer {
    private var saved: [VoiceRecoveryBinding: VoiceRecoverySnapshot] = [:]
    mutating func retain(_ snapshot: VoiceRecoverySnapshot, binding: VoiceRecoveryBinding) {
        guard !snapshot.empty, !binding.session.isEmpty else { return }
        var merged = saved[binding] ?? VoiceRecoverySnapshot()
        merged.append(snapshot)
        saved[binding] = merged
    }
    func has(_ binding: VoiceRecoveryBinding) -> Bool { saved[binding]?.empty == false }
    mutating func take(_ binding: VoiceRecoveryBinding) -> VoiceRecoverySnapshot? { saved.removeValue(forKey: binding) }
    mutating func remove(where denied: (VoiceRecoveryBinding) -> Bool) {
        saved = saved.filter { !denied($0.key) }
    }
    mutating func clear() { saved.removeAll() }
}

/// Screen geometry only: the avatar gets most of the available space in
/// portrait and yields to captions / accessible text and keyboard. Controls
/// always retain a minimum 44-point touch target.
struct VoiceCallLayout: Equatable {
    let avatarHeight: Double
    let controlSize: Double
    let controlColumns: Int

    static func resolve(width: Double, height: Double, expanded: Bool, accessibility: Bool) -> VoiceCallLayout {
        let w = width.isFinite ? max(0, width) : 0
        let h = height.isFinite ? max(0, height) : 0
        let fraction = accessibility ? 0.32 : (expanded ? 0.40 : 0.60)
        let avatar = max(56, min(h * fraction, min(max(56, w * 1.25), max(56, h * 0.72))))
        let columns = w >= 220 ? 4 : 2
        let available = (w - Double(columns - 1) * 12) / Double(columns)
        return VoiceCallLayout(avatarHeight: avatar, controlSize: min(62, max(44, available)), controlColumns: columns)
    }
}

enum VoiceRecoveryAccess {
    static func permits(binding: VoiceRecoveryBinding, generation: UUID, server: String,
                        authenticated: Bool, hasCredential: Bool, privacyAllowed: Bool,
                        locked: Bool, requireUnlocked: Bool) -> Bool {
        binding.generation == generation && binding.server == server && authenticated && hasCredential &&
            !binding.session.isEmpty && privacyAllowed && (!requireUnlocked || !locked)
    }
}

  
/// Byte-free meter history of the current take, at most 120 seconds × 10 bins.
/// nil is unmeasured (e.g. while the main thread was suspended), not silence.
struct VoiceTakeWaveform {
    private var values: [Int: Double] = [:]
    mutating func observe(seconds: Double, amplitude: Double) {
        guard seconds.isFinite, seconds >= 0, seconds <= 121,
              amplitude.isFinite, amplitude >= 0 else { return }
        let bin = min(1199, Int(seconds * 10))
        values[bin] = max(values[bin] ?? 0, min(1, amplitude))
    }
    func bars(duration: Double, limit: Int = 40) -> [Double?] {
        guard duration.isFinite, duration > 0, limit > 0 else { return [] }
        let bins = max(1, Int(ceil(min(120,duration) * 10)))
        let count = min(80, min(limit, bins))
        var result = [Double?](repeating: nil, count: count)
        for (index,value) in values where index < bins {
            let column = min(count-1, index * count / bins)
            result[column] = max(result[column] ?? 0, value)
        }
        return result
    }
}

/// Per-call statistics. Monotonic timestamps only; never retain audio, text or account data.
struct VoiceResponseTiming {
    private var pending: (UUID, Double)?
    private(set) var firstOutputMS: Int?
    private(set) var lastStopMS: Int?
    private(set) var interruptions = 0
    private(set) var starts = 0
    private(set) var slowestStartMS: Int?
    private(set) var lastEndpointMS: Int?

    private func elapsed(_ from: Double, _ to: Double) -> Int? {
        let d = to - from
        guard d.isFinite, d >= 0, d < 86_400 else { return nil }
        return Int((d * 1_000).rounded())
    }
    mutating func begin(_ turn: UUID, at time: Double) {
        pending = (turn, time)
        firstOutputMS = nil
    }
    mutating func started(_ turn: UUID, at time: Double) {
        guard let (expected, began) = pending, turn == expected,
              let ms = elapsed(began,time) else { return }
        pending = nil
        firstOutputMS = ms
        slowestStartMS = max(slowestStartMS ?? 0, ms)
        starts += 1
    }
    mutating func discardPending() { pending = nil }
    mutating func cutOff(detected: Double, stopped: Double) {
        discardPending()
        guard let ms = elapsed(detected,stopped) else { return }
        lastStopMS = ms
        interruptions += 1
    }
    mutating func endpoint(recognized: Double, committed: Double) {
        lastEndpointMS = elapsed(recognized, committed)
    }
    static func quietTime(_ text: String, final: Bool) -> UInt64 {
        guard final else { return 720_000_000 }
        // Only definitive sentence endings shorten the gap. Mid-clause pauses retain the grace period.
        if let end = text.last, "。！？!?".contains(end) { return 160_000_000 }
        return 320_000_000
    }
}
