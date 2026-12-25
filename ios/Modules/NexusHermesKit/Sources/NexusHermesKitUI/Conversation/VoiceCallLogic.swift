import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

// MARK: - Call state machine

public enum VoiceCallPhase: Equatable, Sendable {
    case idle
    case connecting
    case listening
    case thinking
    case speaking
    case ended
    case failed(String)
}

public enum VoiceCallEvent: Equatable, Sendable {
    case callRequested
    case connected
    case utteranceStarted
    case utteranceEnded
    case replyReady
    case speechFinished
    case bargeIn
    case hangUp
    case failure(String)
    case reset
}

public enum VoiceCallStateMachine {
    public static func transition(_ phase: VoiceCallPhase, event: VoiceCallEvent) -> VoiceCallPhase {
        switch event {
        case .callRequested:
            switch phase {
            case .idle, .ended, .failed: return .connecting
            default: return phase
            }
        case .connected:
            return phase == .connecting ? .listening : phase
        case .utteranceStarted:
            return phase == .listening ? .listening : phase
        case .utteranceEnded:
            return phase == .listening || phase == .speaking ? .thinking : phase
        case .replyReady:
            return phase == .thinking ? .speaking : phase
        case .speechFinished:
            return phase == .speaking ? .listening : phase
        case .bargeIn:
            return phase == .speaking || phase == .thinking ? .listening : phase
        case .hangUp:
            return .ended
        case .failure(let message):
            return .failed(message)
        case .reset:
            if case .ended = phase { return .idle }
            if case .failed = phase { return .idle }
            return phase == .idle ? .idle : phase
        }
    }

    public static func isActive(_ phase: VoiceCallPhase) -> Bool {
        switch phase {
        case .connecting, .listening, .thinking, .speaking: return true
        case .idle, .ended, .failed: return false
        }
    }
}

// MARK: - VAD / barge-in

public struct VoiceVADConfig: Equatable, Sendable {
    public var speechThreshold: Double
    public var bargeInThreshold: Double
    public var minSpeechFrames: Int
    public var silenceFrames: Int
    public var maxUtteranceFrames: Int

    public init(speechThreshold: Double = 0.02, bargeInThreshold: Double = 0.06,
                minSpeechFrames: Int = 2, silenceFrames: Int = 19, maxUtteranceFrames: Int = 468) {
        self.speechThreshold = speechThreshold
        self.bargeInThreshold = bargeInThreshold
        self.minSpeechFrames = minSpeechFrames
        self.silenceFrames = silenceFrames
        self.maxUtteranceFrames = maxUtteranceFrames
    }
}

public enum VoiceVADEvent: Equatable, Sendable {
    case none
    case speechStarted
    case speech
    case speechEnded
    case bargeIn
}

public struct VoiceVAD: Equatable, Sendable {
    public let config: VoiceVADConfig
    public private(set) var isSpeechActive = false
    private var speechRun = 0
    private var silenceRun = 0
    private var activeFrames = 0

    public init(config: VoiceVADConfig = VoiceVADConfig()) {
        self.config = config
    }

    /// Feed one frame RMS. While TTS is playing, use the higher barge-in threshold and
    /// require `minSpeechFrames` consecutive frames so playback echo does not self-trigger.
    public mutating func feed(rms: Double, isPlaying: Bool) -> VoiceVADEvent {
        let threshold = isPlaying ? config.bargeInThreshold : config.speechThreshold
        let voiced = rms >= threshold
        if !isSpeechActive {
            if voiced {
                speechRun += 1
                if speechRun >= max(1, config.minSpeechFrames) {
                    speechRun = 0
                    isSpeechActive = true
                    activeFrames = 0
                    silenceRun = 0
                    return isPlaying ? .bargeIn : .speechStarted
                }
            } else {
                speechRun = 0
            }
            return .none
        }
        guard voiced else {
            silenceRun += 1
            if silenceRun >= max(1, config.silenceFrames) {
                reset()
                return .speechEnded
            }
            return .speech
        }
        silenceRun = 0
        activeFrames += 1
        if config.maxUtteranceFrames > 0 && activeFrames >= config.maxUtteranceFrames {
            reset()
            return .speechEnded
        }
        return .speech
    }

    public mutating func reset() {
        isSpeechActive = false
        speechRun = 0
        silenceRun = 0
        activeFrames = 0
    }
}

// MARK: - PCM/WAV

public enum VoicePCM16 {
    /// Convert float samples to mono 16k PCM16. Linear resampling is intentional:
    /// deterministic, no third-party dependency, and enough for ASR upload.
    public static func resample(_ samples: [Float], inputRate: Double, outputRate: Double = 16_000) -> [Int16] {
        guard !samples.isEmpty, inputRate > 0, outputRate > 0 else { return [] }
        let ratio = inputRate / outputRate
        let count = max(1, Int(Double(samples.count) / ratio))
        var out = [Int16]()
        out.reserveCapacity(count)
        for i in 0..<count {
            let pos = Double(i) * ratio
            let lo = min(samples.count - 1, Int(pos))
            let hi = min(samples.count - 1, lo + 1)
            let frac = Float(pos - Double(lo))
            let value = samples[lo] * (1 - frac) + samples[hi] * frac
            let clipped = max(-1, min(1, value))
            out.append(Int16(clipped * 32_767))
        }
        return out
    }

    public static func data(from samples: [Int16]) -> Data {
        var data = Data(capacity: samples.count * 2)
        for sample in samples {
            var value = sample.littleEndian
            data.append(Data(bytes: &value, count: 2))
        }
        return data
    }

    public static func rms(samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        let sum = samples.reduce(0.0) { $0 + Double($1 * $1) }
        return min(1, (sum / Double(samples.count)).squareRoot())
    }
}

public enum VoiceCallWAV {
    public static func encode(pcm16: Data, sampleRate: UInt32 = 16_000) -> Data {
        var data = Data()
        let dataSize = UInt32(pcm16.count)
        let byteRate = sampleRate * 2
        data.append(contentsOf: Array("RIFF".utf8))
        data.appendLE(UInt32(36 + dataSize))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        data.appendLE(UInt32(16))
        data.appendLE(UInt16(1))
        data.appendLE(UInt16(1))
        data.appendLE(sampleRate)
        data.appendLE(byteRate)
        data.appendLE(UInt16(2))
        data.appendLE(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        data.appendLE(dataSize)
        data.append(pcm16)
        return data
    }
}

private extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
}

// MARK: - TTS chunking / cache / lease

public enum VoiceTTSChunker {
    public static let maxLength = 120

    public static func split(_ text: String, maxLength: Int = VoiceTTSChunker.maxLength) -> [String] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return [] }
        var sentences: [String] = []
        var current = ""
        let hardStops: Set<Character> = ["。", "！", "？", "!", "?", "；", ";", "\n"]
        for ch in normalized {
            current.append(ch)
            if hardStops.contains(ch) {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { sentences.append(trimmed) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { sentences.append(tail) }
        var result: [String] = []
        for sentence in sentences {
            result.append(contentsOf: chunkLongSentence(sentence, maxLength: max(20, maxLength)))
        }
        return result
    }

    private static func chunkLongSentence(_ sentence: String, maxLength: Int) -> [String] {
        if sentence.count <= maxLength { return [sentence] }
        var chunks: [String] = []
        var current = ""
        let softStops: Set<Character> = ["，", ",", "、", "：", ":", " "]
        for ch in sentence {
            current.append(ch)
            if softStops.contains(ch) && current.count >= maxLength / 2 {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { chunks.append(trimmed) }
                current = ""
            } else if current.count >= maxLength {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { chunks.append(trimmed) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { chunks.append(tail) }
        return chunks
    }
}

/// LRU cache of synthesized audio (`key = SHA256(text + voice)` on Apple platforms).
public struct VoiceTTSCache: Sendable {
    public let maxEntries: Int
    private var storage: [String: Data] = [:]
    private var order: [String] = []

    public init(maxEntries: Int = 24) {
        self.maxEntries = max(1, maxEntries)
    }

    public var count: Int { storage.count }

    public mutating func get(_ key: String) -> Data? {
        guard let value = storage[key] else { return nil }
        touch(key)
        return value
    }

    public mutating func put(_ key: String, data: Data) {
        if storage[key] != nil {
            storage[key] = data
            touch(key)
            return
        }
        storage[key] = data
        order.append(key)
        while order.count > maxEntries {
            let victim = order.removeFirst()
            storage.removeValue(forKey: victim)
        }
    }

    public mutating func removeAll() {
        storage.removeAll()
        order.removeAll()
    }

    private mutating func touch(_ key: String) {
        order.removeAll { $0 == key }
        order.append(key)
    }

    public static func makeKey(text: String, voice: String = "") -> String {
        let payload = text + "\u{1F}" + voice
        #if canImport(CryptoKit)
        let digest = SHA256.hash(data: Data(payload.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
        #else
        // Deterministic fallback for Linux tests / tooling; the iOS app uses SHA256.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in payload.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
        #endif
    }
}

public enum VoiceTTSLease {
    public static let callPrefix = "voice-call:"
    public static let readPrefix = "hermes-read:"
    public static func identifier(prefix: String, id: UUID = UUID()) -> String {
        prefix + id.uuidString.lowercased()
    }
}

// MARK: - Call records

public struct VoiceCallRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var sessionID: String
    public var startedAt: Date
    public var endedAt: Date
    public var turnCount: Int
    public var error: String?

    public init(id: UUID = UUID(), sessionID: String, startedAt: Date, endedAt: Date, turnCount: Int, error: String? = nil) {
        self.id = id
        self.sessionID = sessionID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.turnCount = turnCount
        self.error = error
    }

    public var duration: TimeInterval { max(0, endedAt.timeIntervalSince(startedAt)) }
}

public final class VoiceCallRecordStore {
    public let fileURL: URL
    private let maxRecords: Int

    public init(fileURL: URL? = nil, maxRecords: Int = 100) {
        self.maxRecords = max(1, maxRecords)
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            self.fileURL = base.appendingPathComponent("Nexus", isDirectory: true).appendingPathComponent("voice-calls.json")
        }
    }

    public func load() -> [VoiceCallRecord] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return Self.decode(data)
    }

    @discardableResult
    public func append(_ record: VoiceCallRecord) -> [VoiceCallRecord] {
        var records = load()
        records.append(record)
        if records.count > maxRecords { records = Array(records.suffix(maxRecords)) }
        save(records)
        return records
    }

    public func save(_ records: [VoiceCallRecord]) {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .millisecondsSince1970
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(records).write(to: fileURL, options: [.atomic])
        } catch {
            // Records are best-effort local history; never crash a call teardown for disk errors.
        }
    }

    public static func decode(_ data: Data) -> [VoiceCallRecord] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return (try? decoder.decode([VoiceCallRecord].self, from: data)) ?? []
    }

    public static func encode(_ records: [VoiceCallRecord]) -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(records)) ?? Data()
    }

    public static func sanitizedError(_ raw: String) -> String {
        let single = raw.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(single.prefix(200))
    }
}

// MARK: - Audio lifecycle reducer

public enum VoiceAudioLifecycleEvent: Equatable, Sendable {
    case interruptionBegan
    case interruptionEnded(shouldResume: Bool)
    case routeChanged(oldDeviceUnavailable: Bool)
    case mediaServicesReset
    case scenePhaseBackground
    case scenePhaseActive
    case networkPathChanged(satisfied: Bool)
    case reset
}

public struct VoiceAudioLifecycleState: Equatable, Sendable {
    public var isSuspended = false
    public var shouldResume = false
    public var needsEngineRebuild = false
    public var shouldUseSpeaker = true
    public var shouldReconnect = false
    public var isInBackground = false
    public var isNetworkAvailable = true

    public init() {}
}

public enum VoiceAudioLifecycle {
    public static func reduce(_ state: VoiceAudioLifecycleState, event: VoiceAudioLifecycleEvent) -> (VoiceAudioLifecycleState, VoiceAudioLifecycleAction) {
        var next = state
        switch event {
        case .interruptionBegan:
            next.isSuspended = true
            next.shouldResume = false
            return (next, .pausePlaybackAndCapture)
        case .interruptionEnded(let shouldResume):
            next.isSuspended = false
            next.shouldResume = shouldResume
            return (next, shouldResume ? .resume : .remainPaused)
        case .routeChanged(let oldDeviceUnavailable):
            next.shouldUseSpeaker = oldDeviceUnavailable ? true : next.shouldUseSpeaker
            return (next, oldDeviceUnavailable ? .routeToSpeaker : .none)
        case .mediaServicesReset:
            next.needsEngineRebuild = true
            next.isSuspended = false
            return (next, .rebuildEngine)
        case .scenePhaseBackground:
            next.isInBackground = true
            return (next, .none)
        case .scenePhaseActive:
            next.isInBackground = false
            return (next, next.needsEngineRebuild ? .rebuildEngine : .none)
        case .networkPathChanged(let satisfied):
            let wasUnavailable = !next.isNetworkAvailable
            next.isNetworkAvailable = satisfied
            next.shouldReconnect = satisfied
            return (next, (satisfied && wasUnavailable) ? .reconnect : .none)
        case .reset:
            return (VoiceAudioLifecycleState(), .none)
        }
    }
}

public enum VoiceAudioLifecycleAction: Equatable, Sendable {
    case pausePlaybackAndCapture
    case resume
    case remainPaused
    case routeToSpeaker
    case rebuildEngine
    case reconnect
    case none
}

// MARK: - Latency / scroll policy

public enum VoiceLatencyStage: String, CaseIterable, Sendable {
    case send = "send"
    case firstDelta = "first_delta"
    case firstFrame = "first_frame"
    case ttsFirstByte = "tts_first_byte"
}

public struct VoiceLatencySummary: Equatable, Sendable {
    public var count: Int
    public var p50Ms: Double
    public var p95Ms: Double
}

public final class VoiceLatencyTracker {
    private var samples: [VoiceLatencyStage: [Double]] = [:]
    public init() {}

    public func record(_ stage: VoiceLatencyStage, milliseconds: Double) {
        guard milliseconds.isFinite, milliseconds >= 0 else { return }
        samples[stage, default: []].append(milliseconds)
    }

    public func summary(for stage: VoiceLatencyStage) -> VoiceLatencySummary? {
        guard let values = samples[stage], !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return VoiceLatencySummary(count: sorted.count, p50Ms: percentile(sorted, 0.5), p95Ms: percentile(sorted, 0.95))
    }

    public func reset() { samples.removeAll() }

    private func percentile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let index = Int((Double(sorted.count - 1) * p).rounded())
        return sorted[max(0, min(sorted.count - 1, index))]
    }
}

public enum HermesScrollPolicy {
    /// Only scroll when a new message arrives (user or near-bottom) or a new assistant
    /// delta arrives while the user is near the bottom; never animate every token.
    public static func shouldAutoScroll(isNearBottom: Bool, isNewMessage: Bool, lastRoleIsUser: Bool, isStreamingTextChange: Bool) -> Bool {
        // Streaming token deltas never trigger scroll animation; only a new message
        // (or the user's own message) may scroll, and only when already near bottom.
        if isNewMessage { return isNearBottom || lastRoleIsUser }
        return false
    }
}
