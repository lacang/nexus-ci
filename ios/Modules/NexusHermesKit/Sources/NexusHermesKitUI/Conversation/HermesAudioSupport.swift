#if canImport(AVFoundation) && canImport(SwiftUI)
import Foundation
import AVFoundation
import Combine
import NexusHermesKit

/// 听写：AVAudioRecorder → 服务端 `/api/audio/transcribe`。每步都反映真实状态，不伪造转写结果。
@MainActor
public final class HermesVoiceController: ObservableObject {
    @Published public private(set) var phase: HermesVoicePhase = .idle
    @Published public private(set) var errorMessage: String?
    @Published public private(set) var transcript: String?
    @Published public private(set) var permissionDenied = false

    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?

    public init() {}

    public var isRecording: Bool { phase == .recording }
    public var isTranscribing: Bool { phase == .transcribing }

    public func startRecording() async -> Bool {
        guard HermesVoiceStateMachine.canStartRecording(phase) else { return false }
        errorMessage = nil
        permissionDenied = false
        let granted = await requestRecordPermission()
        guard granted else {
            permissionDenied = true
            let message = L10n.string("voice.permission.denied")
            errorMessage = message
            phase = .failed(message)
            return false
        }
        do {
            #if os(iOS)
            try AudioSessionCoordinator.shared.activateForDictation()
            #endif
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("hermes-dictation-\(UUID().uuidString).m4a")
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
            ]
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            guard recorder.prepareToRecord(), recorder.record() else {
                let message = L10n.string("voice.recording.failed")
                errorMessage = message
                phase = .failed(message)
                return false
            }
            self.recorder = recorder
            self.recordingURL = url
            phase = HermesVoiceStateMachine.afterStartRecording(phase)
            return true
        } catch {
            let message = HermesErrorPresenter.message(for: error)
            errorMessage = message
            phase = .failed(message)
            return false
        }
    }

    /// 停止录音并调用服务端转写；失败时返回 nil，保留 errorMessage，不把空白/错误当转写结果。
    public func stopAndTranscribe(http: HTTPClient?) async -> String? {
        guard phase == .recording else { return nil }
        errorMessage = nil
        recorder?.stop()
        recorder = nil
        phase = HermesVoiceStateMachine.afterStopRecording(phase)
        let url = recordingURL
        recordingURL = nil
        let data: Data? = await { () async -> Data? in
            guard let url else { return nil }
            defer { try? FileManager.default.removeItem(at: url) }
            return await Task.detached(priority: .userInitiated) {
                try? Data(contentsOf: url)
            }.value
        }()
        guard let http else {
            let message = L10n.string("error.notConnected")
            errorMessage = message
            phase = HermesVoiceStateMachine.afterTranscription(phase, success: false, error: message)
            return nil
        }
        guard let data, !data.isEmpty else {
            let message = L10n.string("voice.recording.empty")
            errorMessage = message
            phase = HermesVoiceStateMachine.afterTranscription(phase, success: false, error: message)
            return nil
        }
        guard data.count <= 25 * 1024 * 1024 else {
            let message = L10n.string("voice.recording.tooLarge")
            errorMessage = message
            phase = HermesVoiceStateMachine.afterTranscription(phase, success: false, error: message)
            return nil
        }
        do {
            let result = try await HermesVoiceService(http: http).transcribe(audio: data, mimeType: "audio/mp4")
            let text = result.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                let message = L10n.string("voice.transcription.empty")
                errorMessage = message
                phase = HermesVoiceStateMachine.afterTranscription(phase, success: false, error: message)
                return nil
            }
            transcript = text
            phase = HermesVoiceStateMachine.afterTranscription(phase, success: true)
            return text
        } catch {
            let message = HermesErrorPresenter.message(for: error)
            errorMessage = message
            phase = HermesVoiceStateMachine.afterTranscription(phase, success: false, error: message)
            return nil
        }
    }

    public func cancel() {
        recorder?.stop()
        recorder = nil
        if let url = recordingURL { try? FileManager.default.removeItem(at: url) }
        recordingURL = nil
        phase = .idle
    }

    public func clearError() {
        errorMessage = nil
        permissionDenied = false
        if case .failed = phase { phase = .idle }
    }

    /// Called when the app returns to foreground after the user visited Settings.
    public func refreshPermissionAfterReturn() {
        #if os(iOS)
        if AVAudioSession.sharedInstance().recordPermission == .granted {
            permissionDenied = false
            if case .failed = phase { phase = .idle }
            if errorMessage == L10n.string("voice.permission.denied") { errorMessage = nil }
        }
        #endif
    }

    private func requestRecordPermission() async -> Bool {
        #if os(iOS)
        return await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
        #else
        return await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                continuation.resume(returning: granted)
            }
        }
        #endif
    }
}

/// 朗读：服务端 `/api/audio/speak` 返回 data URL。按句流水请求、LRU 缓存、可取消；
/// 播放结束用 AVAudioPlayerDelegate 回调，不再 0.25s Timer 轮询。
@MainActor
public final class HermesSpeechPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published public private(set) var isSpeaking = false
    @Published public private(set) var errorMessage: String?
    public private(set) var lastText: String?

    private struct SpeechChunk: Sendable {
        let data: Data
        let mimeType: String
    }

    private var player: AVAudioPlayer?
    private var speakTask: Task<Void, Never>?
    private var chunkTasks: [Task<SpeechChunk?, Never>] = []
    private var cache = VoiceTTSCache(maxEntries: 24)
    private var playbackContinuation: CheckedContinuation<Void, Never>?
    private var leaseID = ""
    private var leaseHTTP: HTTPClient?

    public override init() {
        super.init()
    }

    public func speak(text: String, http: HTTPClient?) async {
        stop()
        lastText = text
        errorMessage = nil
        guard let http else {
            errorMessage = L10n.string("error.notConnected")
            return
        }
        let chunks = VoiceTTSChunker.split(text)
        guard !chunks.isEmpty else { return }
        leaseHTTP = http
        leaseID = VoiceTTSLease.identifier(prefix: VoiceTTSLease.readPrefix)
        _ = try? await HermesVoiceService(http: http).ttsLease(lease: leaseID, active: true)
        let tasks = chunks.map { chunk in
            Task<SpeechChunk?, Never> { [weak self] in
                await self?.fetchSpeech(chunk, http: http)
            }
        }
        chunkTasks = tasks
        speakTask = Task { [weak self] in
            guard let self else { return }
            for task in tasks {
                let chunk = await task.value
                if Task.isCancelled { break }
                guard let chunk else { continue }
                await self.play(data: chunk.data, mimeType: chunk.mimeType)
            }
            guard !Task.isCancelled else { return }
            self.isSpeaking = false
            await self.releaseLease()
        }
        await speakTask?.value
    }

    private func fetchSpeech(_ text: String, http: HTTPClient) async -> SpeechChunk? {
        let key = VoiceTTSCache.makeKey(text: text, voice: "default")
        if let cached = cache.get(key) {
            return SpeechChunk(data: cached, mimeType: "audio/mpeg")
        }
        do {
            let result = try await HermesVoiceService(http: http).speak(text: text)
            #if canImport(os) && (os(iOS) || os(macOS))
            HermesSignposts.emit("hermes.tts_first_byte")
            #endif
            let payload = try AttachmentDataURL.decode(result.dataURL)
            cache.put(key, data: payload.data)
            return SpeechChunk(data: payload.data, mimeType: payload.mimeType)
        } catch {
            if !Task.isCancelled {
                errorMessage = HermesErrorPresenter.message(for: error)
            }
            return nil
        }
    }

    private func play(data: Data, mimeType: String) async {
        #if os(iOS)
        try? AudioSessionCoordinator.shared.activateForPlayback()
        #endif
        guard let audio = try? AVAudioPlayer(data: data) else {
            errorMessage = L10n.string("voice.speak.failed")
            return
        }
        audio.delegate = self
        guard audio.prepareToPlay(), audio.play() else {
            errorMessage = L10n.string("voice.speak.failed")
            return
        }
        player = audio
        isSpeaking = true
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            playbackContinuation = continuation
        }
    }

    public func stop() {
        speakTask?.cancel()
        speakTask = nil
        chunkTasks.forEach { $0.cancel() }
        chunkTasks.removeAll()
        player?.stop()
        player = nil
        resumePlayback()
        isSpeaking = false
        if !leaseID.isEmpty {
            let lease = leaseID
            let http = leaseHTTP
            leaseID = ""
            if let http {
                Task { _ = try? await HermesVoiceService(http: http).ttsLease(lease: lease, active: false) }
            }
        }
    }

    private func releaseLease() async {
        guard !leaseID.isEmpty, let http = leaseHTTP else { return }
        let lease = leaseID
        leaseID = ""
        _ = try? await HermesVoiceService(http: http).ttsLease(lease: lease, active: false)
    }

    private func resumePlayback() {
        if let continuation = playbackContinuation {
            playbackContinuation = nil
            continuation.resume()
        }
    }

    nonisolated public func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in self?.resumePlayback() }
    }

    nonisolated public func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor [weak self] in
            self?.errorMessage = L10n.string("voice.speak.failed")
            self?.resumePlayback()
        }
    }

    public func clearError() {
        errorMessage = nil
    }
}
#endif
