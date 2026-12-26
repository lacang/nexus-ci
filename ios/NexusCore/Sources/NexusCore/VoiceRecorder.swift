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
    @Published private(set) var previewPosition = 0.0
    private var takeWaveform = VoiceTakeWaveform()
    var recordedBars: [Double?] { takeWaveform.bars(duration: elapsed) }
    @Published var problem: String?
    private var draftRevision: UInt64 = 0
    @Published var transcript = "" {
        didSet { if oldValue != transcript { draftRevision &+= 1 } }
    }
    // Recognizer hypotheses are never bound directly to the editable draft.
    @Published private(set) var recognizedCandidate = ""
    @Published private(set) var transcribing = false
    private var speechTask: SFSpeechRecognitionTask?
    private var speechRecognizer: SFSpeechRecognizer?
    private var recorder: AVAudioRecorder?
    private let lease = UUID()
    private var player: AVAudioPlayer?
    // url always denotes the last confirmed, decodable recording. Keep it
    // until its replacement is finalized, not merely until permission starts.
    private var url: URL?
    private var recordingURL: URL?
    private var priorPresentation: (elapsed: Double, samples: [Double], transcript: String, candidate: String, waveform: VoiceTakeWaveform, cursor: Double)?
    private var generation = UUID()
    private let durationLimit = 120.0

    func start() async {
        guard !recording, !starting else { return }
        guard !LiveCallController.ownsAudio else {
            problem = "通话进行中，请先挂断再录制独立语音。"
            return
        }
        cancelTranscription()
        stopPreview()
        problem = nil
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
            recordingURL = file
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 24_000.0,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 64_000,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
            let capture = try AVAudioRecorder(url: file, settings: settings)
            capture.isMeteringEnabled = true
            guard capture.prepareToRecord(), capture.record(forDuration: durationLimit) else {
                throw URLError(.cannotCreateFile)
            }
            priorPresentation = hasRecording ? (elapsed, samples, transcript, recognizedCandidate, takeWaveform, previewPosition) : nil
            takeWaveform = VoiceTakeWaveform(); previewPosition = 0
            elapsed = 0
            level = 0
            samples = []
            transcript = ""
            recognizedCandidate = ""
            hasRecording = false
            recorder = capture
            recording = true
        } catch {
            if let candidate = recordingURL { try? FileManager.default.removeItem(at: candidate) }
            recordingURL = nil
            releaseSession()
            problem = hasRecording ? "未能开始重录，上一份录音仍保留。" : "无法启动语音录制。"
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
            takeWaveform.observe(seconds: elapsed, amplitude: level)
            samples.append(level)
            if samples.count > 40 { samples.removeFirst(samples.count - 40) }
        }
        if let player, player.isPlaying {
            previewPosition = player.currentTime
        } else if player != nil {
            self.player = nil
            playing = false; previewPosition = 0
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
        let candidate = recordingURL
        recordingURL = nil
        if let candidate,
           let length = try? candidate.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           length > 1000, length <= 10_000_000,
           let decoded = try? AVAudioPlayer(contentsOf: candidate),
           decoded.duration.isFinite, decoded.duration > 0, decoded.duration <= durationLimit + 1 {
            // Do not start playback. The media container, not the last meter
            // tick, gives the duration when recording stopped by itself.
            let superseded = url
            url = candidate
            elapsed = decoded.duration
            hasRecording = true
            if let superseded { try? FileManager.default.removeItem(at: superseded) }
        } else {
            if let candidate { try? FileManager.default.removeItem(at: candidate) }
            if let prior = priorPresentation, url != nil {
                elapsed = prior.elapsed; samples = prior.samples; transcript = prior.transcript; recognizedCandidate = prior.candidate
                takeWaveform = prior.waveform; previewPosition = prior.cursor
                hasRecording = true
                problem = "重录没有得到有效音频，已保留上一份录音和转写。"
            } else {
                hasRecording = false; elapsed = 0; samples = []; takeWaveform = VoiceTakeWaveform(); previewPosition = 0
                problem = "未得到有效录音，请重新录制。"
            }
        }
        priorPresentation = nil
        releaseSession()
    }

    /// Cancel just this replacement. Dismissing/explicitly discarding the
    /// recording sheet still calls discard() to remove both private files.
    func cancelTake() {
        guard recording, let prior = priorPresentation, url != nil else { discard(); return }
        cancelTranscription()
        recorder?.stop()
        recorder = nil
        if let candidate = recordingURL { try? FileManager.default.removeItem(at: candidate) }
        recordingURL = nil
        priorPresentation = nil
        elapsed = prior.elapsed; samples = prior.samples; transcript = prior.transcript; recognizedCandidate = prior.candidate
                takeWaveform = prior.waveform; previewPosition = prior.cursor
        hasRecording = true; recording = false; level = 0
        releaseSession()
        problem = nil
    }

    func systemAudioDisrupted() {
        guard recording || starting || playing else { return }
        suspend()
        // finish() preserves a decodable partial take or the prior good take.
        if problem == nil { problem = "系统音频已中断，录音和试听已停止；不会自动重启麦克风。" }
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
            if let player { previewPosition = max(0,min(elapsed,player.currentTime)) }
            player?.stop()
            player = nil
            playing = false
            releaseSession()
        }
    }

    /// Scrub the verified local take; never starts playback or sends an attachment.
    func seekPreview(_ seconds: Double) {
        guard hasRecording, !starting, !recording, seconds.isFinite else { return }
        previewPosition = min(elapsed, max(0, seconds))
        player?.currentTime = previewPosition
    }

    func preview() {
        if playing { stopPreview(); return }
        guard !LiveCallController.ownsAudio else {
            problem = "通话进行中，请先挂断再试听独立录音。"
            return
        }
        guard hasRecording, !starting, !recording, let url else { return }
        guard NexusAudioLease.claim(lease) else { problem = "其他音频正在使用，无法试听。"; return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
            let audio = try AVAudioPlayer(contentsOf: url)
            if previewPosition >= audio.duration - 0.05 { previewPosition = 0 }
            audio.currentTime = max(0, min(previewPosition, audio.duration))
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
        guard hasRecording, !starting, !transcribing, !recording, let url else { return }
        guard !LiveCallController.ownsAudio else { problem = "通话进行中，请先挂断再转写独立录音。"; return }
        stopPreview()
        let token = generation
        transcribing = true
        // A permission failure or an ASR revision must not erase a manually
        // corrected message. Adopt automatically only a final into an empty draft.
        let initialDraft = transcript
        let initialRevision = draftRevision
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
                if let result {
                    let fresh = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !fresh.isEmpty {
                        self.recognizedCandidate = fresh
                        if result.isFinal && error == nil && initialDraft.isEmpty && self.transcript.isEmpty && self.draftRevision == initialRevision {
                            self.transcript = fresh
                            self.recognizedCandidate = ""
                        }
                    }
                }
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

    func appendRecognizedCandidate() {
        guard hasRecording, !recording, !starting, !transcribing else { return }
        let candidate = recognizedCandidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return }
        if transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            transcript = candidate
        } else if transcript.trimmingCharacters(in: .whitespacesAndNewlines) != candidate {
            transcript += (transcript.hasSuffix("\n") ? "" : "\n") + candidate
        }
        recognizedCandidate = ""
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
        if let candidate = recordingURL { try? FileManager.default.removeItem(at: candidate) }
        recordingURL = nil; priorPresentation = nil
        url = nil
        recording = false
        playing = false
        hasRecording = false
        elapsed = 0
        level = 0
        transcript = ""
        recognizedCandidate = ""
        samples.removeAll(keepingCapacity: true)
        takeWaveform = VoiceTakeWaveform(); previewPosition = 0
        problem = nil
        releaseSession()
    }

    private func releaseSession() {
        NexusAudioLease.release(lease)
    }

    deinit {
        if let url { try? FileManager.default.removeItem(at: url) }
        if let candidate = recordingURL { try? FileManager.default.removeItem(at: candidate) }
        let owner = lease
        Task { @MainActor in NexusAudioLease.release(owner) }
    }
}
#endif
