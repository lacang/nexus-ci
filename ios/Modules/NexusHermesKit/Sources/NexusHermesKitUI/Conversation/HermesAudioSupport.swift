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

    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?

    public init() {}

    public var isRecording: Bool { phase == .recording }
    public var isTranscribing: Bool { phase == .transcribing }

    public func startRecording() async -> Bool {
        guard HermesVoiceStateMachine.canStartRecording(phase) else { return false }
        errorMessage = nil
        let granted = await requestRecordPermission()
        guard granted else {
            let message = L10n.string("voice.permission.denied")
            errorMessage = message
            phase = .failed(message)
            return false
        }
        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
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
        let data: Data? = {
            guard let url else { return nil }
            defer { try? FileManager.default.removeItem(at: url) }
            return try? Data(contentsOf: url)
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
        if case .failed = phase { phase = .idle }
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

/// 朗读：服务端 `/api/audio/speak` 返回 data URL → AVAudioPlayer 播放。停止按钮会真实停止播放。
@MainActor
public final class HermesSpeechPlayer: ObservableObject {
    @Published public private(set) var isSpeaking = false
    @Published public private(set) var errorMessage: String?
    public private(set) var lastText: String?

    private var player: AVAudioPlayer?
    private var pollTimer: Timer?

    public init() {}

    public func speak(text: String, http: HTTPClient?) async {
        stop()
        lastText = text
        errorMessage = nil
        guard let http else {
            errorMessage = L10n.string("error.notConnected")
            return
        }
        do {
            let result = try await HermesVoiceService(http: http).speak(text: text)
            let payload = try AttachmentDataURL.decode(result.dataURL)
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
            #endif
            let player = try AVAudioPlayer(data: payload.data)
            guard player.prepareToPlay(), player.play() else {
                errorMessage = L10n.string("voice.speak.failed")
                return
            }
            self.player = player
            isSpeaking = true
            startPolling()
        } catch {
            errorMessage = HermesErrorPresenter.message(for: error)
            isSpeaking = false
        }
    }

    public func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        player?.stop()
        player = nil
        isSpeaking = false
    }

    public func clearError() {
        errorMessage = nil
    }

    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.player?.isPlaying != true {
                    self.stop()
                }
            }
        }
    }
}
#endif
