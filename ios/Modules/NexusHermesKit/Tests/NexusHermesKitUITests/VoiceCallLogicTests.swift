import XCTest
import Foundation
import NexusHermesKit
import NexusDesignTokens
@testable import NexusHermesKitUI

final class VoiceCallLogicTests: XCTestCase {
    func testStateMachineHappyPathAndHangup() {
        var phase: VoiceCallPhase = .idle
        phase = VoiceCallStateMachine.transition(phase, event: .callRequested)
        XCTAssertEqual(phase, .connecting)
        phase = VoiceCallStateMachine.transition(phase, event: .connected)
        XCTAssertEqual(phase, .listening)
        phase = VoiceCallStateMachine.transition(phase, event: .utteranceEnded)
        XCTAssertEqual(phase, .thinking)
        phase = VoiceCallStateMachine.transition(phase, event: .replyReady)
        XCTAssertEqual(phase, .speaking)
        phase = VoiceCallStateMachine.transition(phase, event: .speechFinished)
        XCTAssertEqual(phase, .listening)
        phase = VoiceCallStateMachine.transition(phase, event: .hangUp)
        XCTAssertEqual(phase, .ended)
        phase = VoiceCallStateMachine.transition(phase, event: .reset)
        XCTAssertEqual(phase, .idle)
        XCTAssertTrue(VoiceCallStateMachine.isActive(.speaking))
        XCTAssertFalse(VoiceCallStateMachine.isActive(.ended))
        XCTAssertEqual(VoiceCallStateMachine.transition(.thinking, event: .bargeIn), .listening)
        XCTAssertEqual(VoiceCallStateMachine.transition(.idle, event: .failure("mic")), .failed("mic"))
        XCTAssertEqual(VoiceCallStateMachine.transition(.failed("mic"), event: .reset), .idle)
        XCTAssertEqual(VoiceCallStateMachine.transition(.idle, event: .failure("mic")), .failed("mic"))
    }

    func testVADThresholdConsecutiveSilenceAndBargeIn() {
        var vad = VoiceVAD(config: VoiceVADConfig(speechThreshold: 0.02, bargeInThreshold: 0.06, minSpeechFrames: 2, silenceFrames: 2, maxUtteranceFrames: 10))
        XCTAssertEqual(vad.feed(rms: 0.03, isPlaying: false), .none)
        XCTAssertEqual(vad.feed(rms: 0.03, isPlaying: false), .speechStarted)
        XCTAssertEqual(vad.feed(rms: 0.01, isPlaying: false), .speech)
        XCTAssertEqual(vad.feed(rms: 0.01, isPlaying: false), .speechEnded)
        XCTAssertFalse(vad.isSpeechActive)
        // 0.03 is below barge-in threshold 0.06 while playing.
        XCTAssertEqual(vad.feed(rms: 0.03, isPlaying: true), .none)
        XCTAssertEqual(vad.feed(rms: 0.03, isPlaying: true), .none)
        XCTAssertEqual(vad.feed(rms: 0.07, isPlaying: true), .none)
        XCTAssertEqual(vad.feed(rms: 0.07, isPlaying: true), .bargeIn)
        XCTAssertTrue(vad.isSpeechActive)
        vad.reset()
        XCTAssertFalse(vad.isSpeechActive)
    }

    func testVADMaxUtteranceEnds() {
        var vad = VoiceVAD(config: VoiceVADConfig(minSpeechFrames: 1, silenceFrames: 5, maxUtteranceFrames: 3))
        XCTAssertEqual(vad.feed(rms: 0.5, isPlaying: false), .speechStarted)
        XCTAssertEqual(vad.feed(rms: 0.5, isPlaying: false), .speech)
        XCTAssertEqual(vad.feed(rms: 0.5, isPlaying: false), .speech)
        XCTAssertEqual(vad.feed(rms: 0.5, isPlaying: false), .speechEnded)
    }

    func testPCMResampleAndWAVHeader() {
        let samples: [Float] = Array(repeating: 0.25, count: 3200)
        let pcm = VoicePCM16.resample(samples, inputRate: 32_000)
        XCTAssertEqual(pcm.count, 1600)
        XCTAssertEqual(pcm.first, 8191)
        let raw = VoicePCM16.data(from: pcm)
        let wav = VoiceCallWAV.encode(pcm16: raw)
        XCTAssertEqual(wav.count, 44 + raw.count)
        XCTAssertEqual(String(data: wav.prefix(4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: wav[8..<12], encoding: .ascii), "WAVE")
        XCTAssertEqual(String(data: wav[36..<40], encoding: .ascii), "data")
        XCTAssertEqual(raw.count, 3200)
        XCTAssertGreaterThan(VoicePCM16.rms(samples: [0.5, -0.5]), 0.4)
    }

    func testTTSChunkerSplitsPunctuationAndLongSentence() {
        let parts = VoiceTTSChunker.split("你好。今天怎么样？好的！")
        XCTAssertEqual(parts, ["你好。", "今天怎么样？", "好的！"])
        XCTAssertTrue(VoiceTTSChunker.split("   \n  ").isEmpty)
        let long = String(repeating: "一", count: 300)
        let chunks = VoiceTTSChunker.split(long)
        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= VoiceTTSChunker.maxLength })
        XCTAssertEqual(chunks.joined(), long)
        let soft = "第一段很长的内容，" + String(repeating: "二", count: 200) + "，最后一段。"
        let softChunks = VoiceTTSChunker.split(soft)
        XCTAssertGreaterThan(softChunks.count, 1)
    }

    func testTTSCacheLRUAndKeys() {
        var cache = VoiceTTSCache(maxEntries: 3)
        let key1 = VoiceTTSCache.makeKey(text: "一", voice: "v")
        let key2 = VoiceTTSCache.makeKey(text: "二", voice: "v")
        let key3 = VoiceTTSCache.makeKey(text: "三", voice: "v")
        let key4 = VoiceTTSCache.makeKey(text: "四", voice: "v")
        XCTAssertNotEqual(key1, key2)
        cache.put(key1, data: Data([1]))
        cache.put(key2, data: Data([2]))
        cache.put(key3, data: Data([3]))
        XCTAssertNotNil(cache.get(key1)) // touch key1 -> key2 is oldest
        cache.put(key4, data: Data([4]))
        XCTAssertEqual(cache.count, 3)
        XCTAssertNil(cache.get(key2))
        XCTAssertNotNil(cache.get(key1))
        XCTAssertNotNil(cache.get(key3))
        XCTAssertNotNil(cache.get(key4))
        cache.removeAll()
        XCTAssertEqual(cache.count, 0)
    }

    func testCallRecordCodableDurationAndStore() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let record = VoiceCallRecord(sessionID: "s1", startedAt: start, endedAt: start.addingTimeInterval(42.5), turnCount: 3, error: nil)
        XCTAssertEqual(record.duration, 42.5, accuracy: 0.001)
        let data = VoiceCallRecordStore.encode([record])
        let decoded = VoiceCallRecordStore.decode(data)
        XCTAssertEqual(decoded, [record])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("voice-records-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = VoiceCallRecordStore(fileURL: dir.appendingPathComponent("calls.json"), maxRecords: 2)
        XCTAssertTrue(store.load().isEmpty)
        store.append(record)
        store.append(VoiceCallRecord(sessionID: "s2", startedAt: start, endedAt: start, turnCount: 0))
        store.append(VoiceCallRecord(sessionID: "s3", startedAt: start, endedAt: start, turnCount: 1))
        let loaded = store.load()
        XCTAssertEqual(loaded.count, 2)
        XCTAssertEqual(loaded.map(\.sessionID), ["s2", "s3"])
        XCTAssertEqual(VoiceCallRecordStore.sanitizedError("  a\nb  "), "a b")
    }

    func testAudioLifecycleReducer() {
        var state = VoiceAudioLifecycleState()
        var result = VoiceAudioLifecycle.reduce(state, event: .interruptionBegan)
        state = result.0
        XCTAssertEqual(result.1, .pausePlaybackAndCapture)
        XCTAssertTrue(state.isSuspended)
        result = VoiceAudioLifecycle.reduce(state, event: .interruptionEnded(shouldResume: true))
        state = result.0
        XCTAssertEqual(result.1, .resume)
        XCTAssertFalse(state.isSuspended)
        result = VoiceAudioLifecycle.reduce(state, event: .routeChanged(oldDeviceUnavailable: true))
        state = result.0
        XCTAssertEqual(result.1, .routeToSpeaker)
        XCTAssertTrue(state.shouldUseSpeaker)
        result = VoiceAudioLifecycle.reduce(state, event: .mediaServicesReset)
        state = result.0
        XCTAssertEqual(result.1, .rebuildEngine)
        XCTAssertTrue(state.needsEngineRebuild)
        result = VoiceAudioLifecycle.reduce(state, event: .scenePhaseActive)
        XCTAssertEqual(result.1, .rebuildEngine)
        state = VoiceAudioLifecycle.reduce(result.0, event: .scenePhaseBackground).0
        XCTAssertTrue(state.isInBackground)
        result = VoiceAudioLifecycle.reduce(state, event: .networkPathChanged(satisfied: false))
        XCTAssertEqual(result.1, .none)
        result = VoiceAudioLifecycle.reduce(result.0, event: .networkPathChanged(satisfied: true))
        XCTAssertEqual(result.1, .reconnect)
    }

    func testTransportReusesSharedStreamingSession() {
        let a = URLSessionHTTPTransport()
        let b = URLSessionHTTPTransport()
        XCTAssertTrue(a.streamSession === b.streamSession)
        XCTAssertEqual(a.streamSession.configuration.httpMaximumConnectionsPerHost, 5)
    }

    func testLatencyTrackerPercentilesAndScrollPolicy() {
        let tracker = VoiceLatencyTracker()
        for value in [100.0, 200.0, 300.0, 400.0, 500.0] {
            tracker.record(.send, milliseconds: value)
        }
        let summary = tracker.summary(for: .send)
        XCTAssertEqual(summary?.count, 5)
        XCTAssertEqual(summary?.p50Ms ?? 0, 300, accuracy: 1)
        XCTAssertEqual(summary?.p95Ms ?? 0, 500, accuracy: 1)
        XCTAssertNil(tracker.summary(for: .firstDelta))
        XCTAssertTrue(HermesScrollPolicy.shouldAutoScroll(isNearBottom: false, isNewMessage: true, lastRoleIsUser: true, isStreamingTextChange: false))
        XCTAssertFalse(HermesScrollPolicy.shouldAutoScroll(isNearBottom: false, isNewMessage: false, lastRoleIsUser: true, isStreamingTextChange: true))
        XCTAssertFalse(HermesScrollPolicy.shouldAutoScroll(isNearBottom: true, isNewMessage: false, lastRoleIsUser: false, isStreamingTextChange: true))
        // 0.6.1 glass baseline invariants (e4ce311): no invented tint/highlight/shadow/spring.
        XCTAssertEqual(NexusGlassSpec.backdropAccentOpacity, 0.065, accuracy: 0.0001)
        XCTAssertEqual(NexusGlassSpec.backdropIndigoOpacity, 0.045, accuracy: 0.0001)
        XCTAssertEqual(NexusGlassSpec.backdropAccentEndRadius, 440)
        XCTAssertEqual(NexusGlassSpec.backdropIndigoEndRadius, 360)
        XCTAssertEqual(NexusGlassSpec.backdropDriftDuration, 14)
        XCTAssertEqual(NexusGlassSpec.glassBorderOpacity, 0.09, accuracy: 0.0001)
        XCTAssertEqual(NexusGlassSpec.glassBorderWidth, 0.75, accuracy: 0.0001)
        XCTAssertEqual(NexusGlassSpec.glassDefaultRadius, 24)
        XCTAssertEqual(NexusGlassSpec.cardRadius, 18)
        XCTAssertEqual(NexusGlassSpec.composerRadius, 22)
        XCTAssertEqual(NexusGlassSpec.composerWideRadius, 28)
        XCTAssertEqual(NexusGlassSpec.barRadius, 29)
        XCTAssertEqual(NexusGlassSpec.dockRadius, 30)
        XCTAssertEqual(NexusGlassSpec.minimumRadius, 16)
        XCTAssertEqual(NexusGlassSpec.tileMinHeight, 105)
        XCTAssertEqual(NexusGlassSpec.statusPillOpacity, 0.14, accuracy: 0.0001)
        XCTAssertEqual(NexusGlassSpec.errorBannerOpacity, 0.10, accuracy: 0.0001)
        XCTAssertEqual(NexusGlassSpec.maxLayersPerScreen, 2)
        XCTAssertEqual(NexusMotionSpec.easeOutDuration, 0.2, accuracy: 0.0001)
        XCTAssertEqual(NexusMotionSpec.backdropDriftDuration, 14)
        XCTAssertFalse(NexusGlassMaterial.allCases.map(\.rawValue).contains("thick"))
        XCTAssertEqual(NexusStatusTone.allCases.count, 6)
    }
}
