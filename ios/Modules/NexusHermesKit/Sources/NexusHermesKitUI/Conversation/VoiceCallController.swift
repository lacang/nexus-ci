#if os(iOS) && canImport(AVFoundation) && canImport(SwiftUI)
import Foundation
import AVFoundation
import Combine
import Network
import NexusHermesKit

private struct VoiceCallTTSAudio: Sendable {
    let data: Data
    let mimeType: String
}

/// 全双工通话（路径 A）：同一个 AVAudioEngine 同时采集与播放，输入 tap 做本地 VAD，
/// 识别后的文字走当前 Hermes session 的 `HermesWorkspaceModel.send`，回复按句 TTS 流水播放。
/// 服务端 AEC 未实现；这里依赖 iOS 系统 voice processing，不宣称服务端 AEC。
@MainActor
public final class VoiceCallController: NSObject, ObservableObject {
    @Published public private(set) var phase: VoiceCallPhase = .idle
    @Published public private(set) var elapsedSeconds: TimeInterval = 0
    @Published public private(set) var transcript = ""
    @Published public private(set) var replyText = ""
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var permissionDenied = false
    @Published public private(set) var isMuted = false
    @Published public private(set) var isEngineRunning = false
    @Published public private(set) var records: [VoiceCallRecord] = []
    @Published public private(set) var aecMode = "ios.voice_processing"

    public let sessionID: String
    private let model: HermesWorkspaceModel
    private let coordinator: AudioSessionCoordinator
    private let recordStore: VoiceCallRecordStore
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var inputTapInstalled = false
    private var vad = VoiceVAD()
    private var utterance: [Int16] = []
    private var playerIsPlaying = false
    private var playbackContinuation: CheckedContinuation<Void, Never>?
    private var playbackTask: Task<Void, Never>?
    private var utteranceTask: Task<Void, Never>?
    private var ttsTasks: [Task<VoiceCallTTSAudio?, Never>] = []
    private var cache = VoiceTTSCache(maxEntries: 24)
    private var leaseID = ""
    private var timer: Timer?
    private var startedAt: Date?
    private var callRecordID = UUID()
    private var turnCount = 0
    private var interruptionWasSpeaking = false
    private var lifecycleState = VoiceAudioLifecycleState()
    private var pathMonitor: NWPathMonitor?
    private let pathQueue = DispatchQueue(label: "com.tianshu.nexus.voice.network")
    private var isEnded = false

    public init(model: HermesWorkspaceModel, sessionID: String) {
        self.model = model
        self.sessionID = sessionID
        self.coordinator = AudioSessionCoordinator.shared
        self.recordStore = VoiceCallRecordStore()
        super.init()
        self.records = recordStore.load()
    }

    public var isActive: Bool { VoiceCallStateMachine.isActive(phase) }

    // MARK: - Lifecycle

    public func start() async {
        guard phase == .idle || phase == .ended || isFailed else { return }
        errorMessage = nil
        permissionDenied = false
        isEnded = false
        transcript = ""
        replyText = ""
        elapsedSeconds = 0
        turnCount = 0
        callRecordID = UUID()
        phase = VoiceCallStateMachine.transition(phase, event: .callRequested)
        guard await requestMicrophonePermission() else {
            permissionDenied = true
            let message = L10n.string("voice.permission.denied")
            errorMessage = message
            phase = VoiceCallStateMachine.transition(phase, event: .failure(message))
            return
        }
        guard model.hasClient else {
            let message = L10n.string("voice.call.noClient")
            errorMessage = message
            phase = VoiceCallStateMachine.transition(phase, event: .failure(message))
            return
        }
        startedAt = Date()
        leaseID = VoiceTTSLease.identifier(prefix: VoiceTTSLease.callPrefix)
        coordinator.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in self?.handleAudioLifecycle(event) }
        }
        do {
            try coordinator.activateForCall()
        } catch {
            fail(HermesErrorPresenter.message(for: error))
            return
        }
        let http = model.currentHTTPClient
        if let http {
            _ = try? await HermesVoiceService(http: http).ttsLease(lease: leaseID, active: true)
        }
        do {
            try setupEngine()
        } catch {
            fail(HermesErrorPresenter.message(for: error))
            return
        }
        startTimer()
        startNetworkMonitor()
        phase = VoiceCallStateMachine.transition(phase, event: .connected)
    }

    public func hangUp() {
        guard !isEnded else { return }
        isEnded = true
        let wasActive = startedAt != nil
        cancelTasks()
        stopPlayback()
        teardownEngine()
        timer?.invalidate()
        timer = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        coordinator.onEvent = nil
        coordinator.deactivate()
        if let startedAt, wasActive {
            let record = VoiceCallRecord(
                id: callRecordID,
                sessionID: sessionID,
                startedAt: startedAt,
                endedAt: Date(),
                turnCount: turnCount,
                error: errorMessage.map { VoiceCallRecordStore.sanitizedError($0) }
            )
            records = recordStore.append(record)
        }
        phase = VoiceCallStateMachine.transition(phase, event: .hangUp)
        if let http = model.currentHTTPClient, !leaseID.isEmpty {
            let lease = leaseID
            Task { _ = try? await HermesVoiceService(http: http).ttsLease(lease: lease, active: false) }
        }
        timer = nil
        playerIsPlaying = false
        elapsedSeconds = 0
    }

    public func toggleMute() { isMuted.toggle() }

    /// Called by the UI when returning from Settings after granting microphone access.
    public func retryAfterPermissionReturn() async {
        guard permissionDenied else { return }
        let granted = await requestMicrophonePermission()
        if granted {
            permissionDenied = false
            errorMessage = nil
            phase = .idle
            await start()
        }
    }

    public func handleScenePhase(active: Bool) {
        let event: VoiceAudioLifecycleEvent = active ? .scenePhaseActive : .scenePhaseBackground
        lifecycleState = VoiceAudioLifecycle.reduce(lifecycleState, event: event).0
        if active, lifecycleState.needsEngineRebuild, isActive {
            rebuildEngine()
        }
    }

    // MARK: - Permissions

    private var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    private func requestMicrophonePermission() async -> Bool {
        if #available(iOS 17.0, *) {
            return await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        } else {
            return await withCheckedContinuation { continuation in
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        }
    }

    // MARK: - Engine setup / teardown

    private func setupEngine() throws {
        player.stop()
        if !player.engineIsAttached {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: nil)
        }
        let input = engine.inputNode
        if !inputTapInstalled {
            try? input.setVoiceProcessingEnabled(true)
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else {
                throw NSError(domain: "VoiceCall", code: 1, userInfo: [NSLocalizedDescriptionKey: L10n.string("voice.recording.failed")])
            }
            let inputRate = format.sampleRate
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                guard let channel = buffer.floatChannelData?[0] else { return }
                let count = Int(buffer.frameLength)
                guard count > 0 else { return }
                let samples = Array(UnsafeBufferPointer(start: channel, count: count))
                let rms = VoicePCM16.rms(samples: samples)
                Task { @MainActor [weak self] in
                    self?.handleInput(samples: samples, sampleRate: inputRate, rms: rms)
                }
            }
            inputTapInstalled = true
        }
        engine.prepare()
        try engine.start()
        isEngineRunning = true
    }

    private func teardownEngine() {
        if inputTapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            inputTapInstalled = false
        }
        if engine.isRunning { engine.stop() }
        isEngineRunning = false
    }

    private func rebuildEngine() {
        guard isActive else { return }
        teardownEngine()
        do {
            try setupEngine()
            lifecycleState.needsEngineRebuild = false
        } catch {
            fail(HermesErrorPresenter.message(for: error))
        }
    }

    // MARK: - Input / VAD

    private func handleInput(samples: [Float], sampleRate: Double, rms: Double) {
        guard VoiceCallStateMachine.isActive(phase), !isMuted, isEngineRunning else { return }
        let event = vad.feed(rms: rms, isPlaying: playerIsPlaying || phase == .speaking)
        switch event {
        case .bargeIn:
            interruptForBargeIn()
            append(samples, sampleRate: sampleRate)
        case .speechStarted:
            if phase == .thinking || phase == .speaking {
                interruptForBargeIn()
            }
            utterance.removeAll(keepingCapacity: true)
            append(samples, sampleRate: sampleRate)
        case .speech:
            append(samples, sampleRate: sampleRate)
        case .speechEnded:
            finishUtterance()
        case .none:
            break
        }
    }

    private func append(_ samples: [Float], sampleRate: Double) {
        let pcm = VoicePCM16.resample(samples, inputRate: sampleRate)
        utterance.append(contentsOf: pcm)
        if utterance.count > 16_000 * 30 {
            utterance.removeFirst(utterance.count - 16_000 * 30)
        }
    }

    private func finishUtterance() {
        guard !utterance.isEmpty else { return }
        let pcm = VoicePCM16.data(from: utterance)
        utterance.removeAll(keepingCapacity: true)
        let wav = VoiceCallWAV.encode(pcm16: pcm)
        guard phase == .listening else { return }
        phase = VoiceCallStateMachine.transition(phase, event: .utteranceEnded)
        utteranceTask?.cancel()
        utteranceTask = Task { [weak self] in
            await self?.processUtterance(wav: wav)
        }
    }

    private func processUtterance(wav: Data) async {
        guard let http = model.currentHTTPClient else {
            fail(L10n.string("error.notConnected"))
            return
        }
        do {
            let result = try await retryOnce {
                try await HermesVoiceService(http: http).transcribe(audio: wav, mimeType: "audio/wav")
            }
            let text = result.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                fail(L10n.string("voice.transcription.empty"))
                return
            }
            guard !Task.isCancelled else { return }
            transcript = text
            let baseline = model.messages(for: sessionID).count
            await model.send(sessionID: sessionID, text: text)
            guard !Task.isCancelled else { return }
            if let err = model.errorMessage, !err.isEmpty {
                fail(err)
                return
            }
            turnCount += 1
            let reply = await waitForReply(baselineCount: baseline)
            guard !Task.isCancelled else { return }
            if let reply, !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                replyText = reply
                phase = VoiceCallStateMachine.transition(phase, event: .replyReady)
                enqueueSpeech(reply)
            } else {
                phase = .failed(L10n.string("voice.call.noReply"))
                errorMessage = L10n.string("voice.call.noReply")
            }
        } catch {
            if Task.isCancelled { return }
            fail(HermesErrorPresenter.message(for: error))
        }
    }

    private func waitForReply(baselineCount: Int) async -> String? {
        for _ in 0..<600 {
            if Task.isCancelled { return nil }
            let messages = model.messages(for: sessionID)
            let turn = model.turnState(for: sessionID)
            let assistant = messages.dropFirst(baselineCount).last(where: { $0.role == .assistant })
            if turn == .idle || turn == .completed || turn == .stopped {
                if let assistant, !assistant.text.isEmpty { return assistant.text }
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return model.messages(for: sessionID).last(where: { $0.role == .assistant })?.text
    }

    // MARK: - TTS pipeline

    private func enqueueSpeech(_ text: String) {
        let chunks = VoiceTTSChunker.split(text)
        guard !chunks.isEmpty else {
            phase = VoiceCallStateMachine.transition(phase, event: .speechFinished)
            return
        }
        cancelTTSOnly()
        let tasks = chunks.map { chunk in
            Task<VoiceCallTTSAudio?, Never> { [weak self] in
                await self?.fetchSpeech(chunk)
            }
        }
        ttsTasks = tasks
        playbackTask = Task { @MainActor [weak self] in
            guard let self else { return }
            for task in tasks {
                let audio = await task.value
                if Task.isCancelled { return }
                guard let audio else { continue }
                await self.play(data: audio.data, mimeType: audio.mimeType)
            }
            guard !Task.isCancelled else { return }
            self.phase = VoiceCallStateMachine.transition(self.phase, event: .speechFinished)
        }
    }

    private func fetchSpeech(_ text: String) async -> VoiceCallTTSAudio? {
        let key = VoiceTTSCache.makeKey(text: text, voice: "default")
        if let cached = cache.get(key) {
            return VoiceCallTTSAudio(data: cached, mimeType: "audio/mpeg")
        }
        guard let http = model.currentHTTPClient else { return nil }
        do {
            let result = try await retryOnce {
                try await HermesVoiceService(http: http).speak(text: text)
            }
            let payload = try AttachmentDataURL.decode(result.dataURL)
            cache.put(key, data: payload.data)
            return VoiceCallTTSAudio(data: payload.data, mimeType: payload.mimeType)
        } catch {
            if !Task.isCancelled { errorMessage = HermesErrorPresenter.message(for: error) }
            return nil
        }
    }

    private func play(data: Data, mimeType: String) async {
        let ext: String
        if mimeType.contains("wav") { ext = "wav" }
        else if mimeType.contains("mp4") || mimeType.contains("m4a") { ext = "m4a" }
        else { ext = "mp3" }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-call-tts-\(UUID().uuidString).\(ext)")
        do {
            try data.write(to: url, options: [.atomic])
        } catch {
            return
        }
        defer { try? FileManager.default.removeItem(at: url) }
        guard let file = try? AVAudioFile(forReading: url) else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            playbackContinuation = continuation
            playerIsPlaying = true
            player.scheduleFile(file, at: nil) { [weak self] _ in
                Task { @MainActor [weak self] in self?.resumePlayback() }
            }
            player.play()
        }
        playerIsPlaying = false
    }

    private func cancelTTSOnly() {
        ttsTasks.forEach { $0.cancel() }
        ttsTasks.removeAll()
        playbackTask?.cancel()
        playbackTask = nil
        stopPlayback()
    }

    private func stopPlayback() {
        player.stop()
        playerIsPlaying = false
        resumePlayback()
    }

    private func resumePlayback() {
        if let continuation = playbackContinuation {
            playbackContinuation = nil
            continuation.resume()
        }
    }

    private func interruptForBargeIn() {
        cancelTTSOnly()
        utteranceTask?.cancel()
        if phase == .speaking || phase == .thinking {
            phase = VoiceCallStateMachine.transition(phase, event: .bargeIn)
        }
        let sid = sessionID
        Task { [weak self] in
            guard let self else { return }
            if self.model.turnState(for: sid).isRunning {
                await self.model.stop(sessionID: sid)
            }
        }
    }

    private func cancelTasks() {
        playbackTask?.cancel()
        playbackTask = nil
        utteranceTask?.cancel()
        utteranceTask = nil
        ttsTasks.forEach { $0.cancel() }
        ttsTasks.removeAll()
    }

    // MARK: - Timer / lifecycle / network

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let startedAt = self.startedAt, self.isActive else { return }
                self.elapsedSeconds = Date().timeIntervalSince(startedAt)
            }
        }
    }

    private func handleAudioLifecycle(_ event: VoiceAudioLifecycleEvent) {
        let result = VoiceAudioLifecycle.reduce(lifecycleState, event: event)
        lifecycleState = result.0
        switch result.1 {
        case .pausePlaybackAndCapture:
            interruptionWasSpeaking = (phase == .speaking)
            stopPlayback()
            if engine.isRunning { engine.pause() }
        case .resume:
            if isActive, !engine.isRunning {
                do { try engine.start() } catch { fail(HermesErrorPresenter.message(for: error)) }
            }
            if interruptionWasSpeaking, phase == .speaking {
                phase = .listening
            }
        case .routeToSpeaker:
            coordinator.routeToSpeaker()
        case .rebuildEngine:
            rebuildEngine()
        case .reconnect:
            Task { [weak self] in
                guard let self else { return }
                await self.model.reconnect()
            }
        case .remainPaused, .none:
            break
        }
    }

    private func startNetworkMonitor() {
        pathMonitor?.cancel()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            Task { @MainActor [weak self] in
                self?.handleAudioLifecycle(.networkPathChanged(satisfied: satisfied))
            }
        }
        monitor.start(queue: pathQueue)
        pathMonitor = monitor
    }

    private func retryOnce<T>(_ operation: () async throws -> T) async throws -> T {
        do {
            return try await operation()
        } catch {
            if Task.isCancelled { throw error }
            try? await Task.sleep(nanoseconds: 300_000_000)
            return try await operation()
        }
    }

    private func fail(_ message: String) {
        errorMessage = message
        phase = VoiceCallStateMachine.transition(phase, event: .failure(message))
        stopPlayback()
        cancelTasks()
        if engine.isRunning { engine.pause() }
    }
}

private extension AVAudioPlayerNode {
    var engineIsAttached: Bool { engine != nil }
}
#endif
