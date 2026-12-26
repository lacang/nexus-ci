#if os(iOS)
import SwiftUI
import AVFoundation
import Speech

/// Short voice messages are deliberately independent of the live-call engine.
/// Only an explicit Add action transfers the resulting file into a draft.
@MainActor
final class NexusVoiceRecorder: ObservableObject {
    @Published private(set) var recording = false
    @Published private(set) var starting = false
    @Published private(set) var hasRecording = false
    @Published private(set) var playing = false
    @Published private(set) var elapsed = 0.0
    @Published private(set) var level = 0.0
    @Published private(set) var samples: [Double] = []
    @Published var problem: String?
    @Published var transcript = ""
    @Published private(set) var transcribing = false
    private var speechTask: SFSpeechRecognitionTask?
    private var speechRecognizer: SFSpeechRecognizer?
    private var recorder: AVAudioRecorder?
    private let lease = UUID()
    private var player: AVAudioPlayer?
    private var url: URL?
    private var generation = UUID()
    private let durationLimit = 120.0

    func start() async {
        guard !recording, !starting else { return }
        guard !LiveCallController.ownsAudio else {
            problem = "通话进行中，请先挂断再录制独立语音。"
            return
        }
        discard()
        let token = generation
        starting = true
        defer { if generation == token { starting = false } }
        let authorized = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
        }
        guard generation == token, !Task.isCancelled else { return }
        guard !LiveCallController.ownsAudio else { problem = "通话进行中，请先挂断。"; return }
        guard authorized else { problem = "未授权麦克风。"; return }
        guard NexusAudioLease.claim(lease) else { problem = "其他音频正在使用，无法录音。"; return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default)
            try session.setActive(true)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-voice-\(UUID().uuidString).m4a")
            url = file
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 24_000.0,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 64_000,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
            let capture = try AVAudioRecorder(url: file, settings: settings)
            capture.isMeteringEnabled = true
            capture.prepareToRecord()
            guard capture.record(forDuration: durationLimit) else { throw URLError(.cannotCreateFile) }
            recorder = capture
            recording = true
        } catch {
            discard()
            problem = "无法启动语音录制。"
        }
    }

    /// Read real elapsed audio time and measured signal, not a decorative
    /// waveform. Automatically finalize at the recorder's duration limit.
    func tick() {
        if let recorder {
            if !recorder.isRecording { finish(); return }
            recorder.updateMeters()
            elapsed = recorder.currentTime
            let power = recorder.averagePower(forChannel: 0)
            level = pow(10.0, Double(power) / 20.0)
            samples.append(level)
            if samples.count > 40 { samples.removeFirst(samples.count - 40) }
        }
        if let player, !player.isPlaying {
            self.player = nil
            playing = false
            releaseSession()
        }
    }

    func finish() {
        guard let recorder else { return }
        elapsed = max(elapsed, recorder.currentTime)
        recorder.stop()
        self.recorder = nil
        recording = false
        level = 0
        if let url, let length = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           length > 1000, length <= 10_000_000 {
            hasRecording = true
        } else {
            hasRecording = false
            problem = "未得到有效录音，请重新录制。"
        }
        releaseSession()
    }

    func suspend() {
        // Invalidate a pending permission or file-ASR callback on background.
        cancelTranscription()
        starting = false
        stopPreview()
        finish()
    }

    func stopPreview() {
        if playing {
            player?.stop()
            player = nil
            playing = false
            releaseSession()
        }
    }

    func preview() {
        if playing { stopPreview(); return }
        guard !LiveCallController.ownsAudio else {
            problem = "通话进行中，请先挂断再试听独立录音。"
            return
        }
        guard hasRecording, !recording, let url else { return }
        guard NexusAudioLease.claim(lease) else { problem = "其他音频正在使用，无法试听。"; return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
            let audio = try AVAudioPlayer(contentsOf: url)
            guard audio.play() else { throw URLError(.cannotDecodeContentData) }
            player = audio
            playing = true
        } catch {
            problem = "无法试听录音。"
            releaseSession()
        }
    }

    var exportURL: URL? { hasRecording ? url : nil }

    /// Original audio is kept on-device. A local-only recognizer turns a
    /// recorded file into an editable draft if the owner explicitly requests it.
    func transcribe() async {
        guard hasRecording, !transcribing, !recording, let url else { return }
        guard !LiveCallController.ownsAudio else { problem = "通话进行中，请先挂断再转写独立录音。"; return }
        stopPreview()
        let token = generation
        transcribing = true
        transcript = ""
        problem = nil
        let authorized = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
        guard generation == token else { return }
        guard !Task.isCancelled else { transcribing = false; return }
        guard !LiveCallController.ownsAudio else { transcribing = false; problem = "通话已开始，请结束后再转写。"; return }
        guard authorized, let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            transcribing = false
            problem = "本机离线中文转写不可用；原录音仍在，可试听或导出。"
            return
        }
        speechRecognizer = recognizer
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        speechTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self, self.generation == token, self.transcribing else { return }
                if let result { self.transcript = result.bestTranscription.formattedString }
                if result?.isFinal == true || error != nil {
                    self.transcribing = false
                    self.speechTask = nil
                    self.speechRecognizer = nil
                    if error != nil {
                        self.problem = "转写未全部完成，可编辑现有文字，原录音仍可导出。"
                    }
                }
            }
        }
    }

    func cancelTranscription() {
        generation = UUID()
        speechTask?.cancel()
        speechTask = nil
        speechRecognizer = nil
        transcribing = false
    }

    func data() -> Data? {
        guard hasRecording, !recording, let url,
              let data = try? Data(contentsOf: url), (1001...10_000_000).contains(data.count) else {
            problem = "录音文件无效或超过 10 MB。"
            return nil
        }
        return data
    }

    func discard() {
        cancelTranscription()
        starting = false
        recorder?.stop()
        recorder = nil
        player?.stop()
        player = nil
        if let url { try? FileManager.default.removeItem(at: url) }
        url = nil
        recording = false
        playing = false
        hasRecording = false
        elapsed = 0
        level = 0
        transcript = ""
        samples.removeAll(keepingCapacity: true)
        problem = nil
        releaseSession()
    }

    private func releaseSession() {
        NexusAudioLease.release(lease)
    }

    deinit {
        if let url { try? FileManager.default.removeItem(at: url) }
        let owner = lease
        Task { @MainActor in NexusAudioLease.release(owner) }
    }
}
#endif
