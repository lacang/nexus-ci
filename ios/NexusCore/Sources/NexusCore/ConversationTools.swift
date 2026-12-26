import SwiftUI
#if os(iOS)
import UIKit
#endif

struct ConversationFiles: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    let sid: String
    @State private var selected: SelectedAttachment?
    @Environment(\.dismiss) private var dismiss
    private var permitted: Bool { model.chatPrivacyPermits("hermes", sid) }
    var body: some View {
        Group {
            if permitted { filesList }
            else if let key = model.chatPrivacyKey("hermes", sid) {
                NexusChatPrivacyGate(key: key) { Task { await model.loadAttachments("hermes", sid) } }
            }
        }
        .navigationTitle("已上传文件")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        .onChange(of: permitted) { allowed in if !allowed { selected = nil } }
    }
    private var filesList: some View {
        List {
            let items = model.attachments[model.attachmentsKey("hermes", sid)] ?? []
            if items.isEmpty { Text("暂无附件，或服务器尚未返回数据").foregroundStyle(.secondary) }
            ForEach(items) { item in
                Button { selected = SelectedAttachment(item: item, agent: "hermes", sid: sid) } label: {
                    Label(item.name ?? item.id, systemImage: "doc")
                }
            }
        }
        .task { if !sid.isEmpty && permitted { await model.loadAttachments("hermes", sid) } }
        .sheet(item: $selected) { if permitted { AttachmentPreviewSheet(model: model, selection: $0) } }
    }
}

#if os(iOS)
struct NexusCameraPicker: UIViewControllerRepresentable {
    @Environment(\.dismiss) var dismiss
    var received: (UIImage) -> Void
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: NexusCameraPicker
        init(parent: NexusCameraPicker) { self.parent = parent }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.received(image) }
            parent.dismiss()
        }
    }
}
#endif

#if os(iOS)
import Speech
import AVFoundation

/// The tap keeps running as recognition requests roll over. Audio buffers
/// and request replacement are synchronized because the tap is not on MainActor.
enum NexusDuplexRoute: String, CaseIterable, Identifiable {
    case automatic, speaker, receiver, bluetooth
    var id: String { rawValue }
    var name: String {
        switch self {
        case .automatic: return "系统自动"
        case .speaker: return "扬声器"
        case .receiver: return "听筒"
        case .bluetooth: return "蓝牙通话设备"
        }
    }
}

private final class SpeechRequestRouter: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var power = 0.0

    var level: Double {
        lock.lock()
        defer { lock.unlock() }
        return power
    }

    func replace(_ value: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        request = value
        if value == nil { power = 0 }
        lock.unlock()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        var rms = 0.0
        if let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 {
            let length = Int(buffer.frameLength)
            let step = max(1, length / 128)
            var energy = 0.0, count = 0
            for i in stride(from: 0, to: length, by: step) {
                let value = Double(channel[i])
                energy += value * value
                count += 1
            }
            if count > 0 { rms = sqrt(energy / Double(count)) }
        }
        lock.lock()
        if request != nil { power = rms }
        request?.append(buffer)
        lock.unlock()
    }
}

@MainActor
final class NexusDictation: ObservableObject {
    @Published var text = ""
    @Published var active = false
    @Published var problem: String?
    @Published private(set) var event: DuplexRecognitionEvent?
    private var audio: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private var recognition: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private let router = SpeechRequestRouter()
    private var duplex = false
    private var ownsSession = false
    private let standaloneOwner = UUID()
    private var boundAudioOwner: UUID?
    private var starting = false
    private var lifecycle = UUID()
    private var segment = UUID()
    private var retry: Task<Void, Never>?
    private var consecutiveFailures = 0
    var level: Double { router.level }

    func start(duplex: Bool = false, route: NexusDuplexRoute = .automatic, ownerID: UUID? = nil) async {
        guard !starting, !active, audio == nil else { return }
        if duplex {
            guard let ownerID, NexusAudioLease.owns(ownerID) else { problem = "通话音频权限已失效。"; return }
        }
        guard duplex || !LiveCallController.ownsAudio else {
            problem = "已有进行中的通话，请先挂断再使用独立语音输入。"
            return
        }
        starting = true
        lifecycle = UUID()
        let token = lifecycle
        defer { if lifecycle == token { starting = false } }
        problem = nil
        let authorized = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in continuation.resume(returning: status == .authorized) }
        }
        guard lifecycle == token, !Task.isCancelled else { return }
        guard authorized else { problem = "未授权语音识别。"; return }
        let microphone = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
        }
        guard lifecycle == token, !Task.isCancelled else { return }
        guard duplex || !LiveCallController.ownsAudio else {
            problem = "已有进行中的通话，请先挂断再使用独立语音输入。"
            return
        }
        guard microphone else { problem = "未授权麦克风。"; return }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            problem = "设备的离线中文语音识别不可用。请使用系统键盘听写。"; return
        }
        if duplex {
            guard let ownerID, NexusAudioLease.owns(ownerID) else { problem = "通话音频权限已失效。"; return }
            boundAudioOwner = ownerID
        } else {
            guard NexusAudioLease.claim(standaloneOwner) else { problem = "当前有其他录音或播放，请先停止。"; return }
            boundAudioOwner = standaloneOwner
        }
        self.duplex = duplex
        self.recognizer = recognizer
        do {
            let session = AVAudioSession.sharedInstance()
            try Task.checkCancellation()
            guard let boundAudioOwner, NexusAudioLease.owns(boundAudioOwner) else { throw URLError(.cancelled) }
            if duplex {
                // Keep a single voice-chat session through ASR rollovers and
                // pauses; VPIO performs hardware/OS acoustic echo cancellation.
                let options: AVAudioSession.CategoryOptions = route == .speaker || route == .automatic
                    ? [.defaultToSpeaker, .allowBluetooth] : [.allowBluetooth]
                if session.category != .playAndRecord || session.mode != .voiceChat || session.categoryOptions != options {
                    try session.setCategory(.playAndRecord, mode: .voiceChat, options: options)
                }
            } else {
                try session.setCategory(.record, mode: .measurement, options: [])
            }
            try session.setActive(true)
            ownsSession = true
            if duplex { try configureRoute(route, session: session) }
            let engine = AVAudioEngine()
            let input = engine.inputNode
            if duplex {
                try input.setVoiceProcessingEnabled(true)
                input.isVoiceProcessingAGCEnabled = true
            }
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                throw URLError(.cannotDecodeContentData)
            }
            let target = router
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { audioBuffer, _ in
                target.append(audioBuffer)
            }
            audio = engine
            consecutiveFailures = 0
            beginSegment()
            engine.prepare()
            try engine.start()
            active = true
        } catch {
            stop()
            problem = duplex && route == .bluetooth ? "蓝牙通话路线不可用。请连接耳机或切换到系统自动。" :
                (duplex ? "无法启动全双工麦克风与回声处理。" : "无法启动麦克风。")
        }
    }

    private func configureRoute(_ route: NexusDuplexRoute, session: AVAudioSession) throws {
        switch route {
        case .automatic:
            try session.setPreferredInput(nil)
            try session.overrideOutputAudioPort(.none)
        case .speaker, .receiver:
            if let builtIn = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
                try session.setPreferredInput(builtIn)
            }
            try session.overrideOutputAudioPort(route == .speaker ? .speaker : .none)
        case .bluetooth:
            guard let headset = session.availableInputs?.first(where: { $0.portType == .bluetoothHFP }) else {
                throw URLError(.resourceUnavailable)
            }
            try session.overrideOutputAudioPort(.none)
            try session.setPreferredInput(headset)
        }
    }

    /// Start a fresh on-device recognition request while the AVAudioEngine
    /// and playAndRecord session stay active. Stale callback tokens are rejected.
    func resetRecognitionForNewPhrase() {
        rotateSegment(ifCurrent: segment)
    }

    func rotateSegment(ifCurrent expected: UUID) {
        guard duplex, audio != nil, active, segment == expected else { return }
        retry?.cancel()
        retry = nil
        retireSegment()
        beginSegment()
    }

    private func beginSegment() {
        guard let recognizer else { return }
        segment = UUID()
        let id = segment
        let buffer = SFSpeechAudioBufferRecognitionRequest()
        buffer.requiresOnDeviceRecognition = true
        buffer.shouldReportPartialResults = true
        request = buffer
        router.replace(buffer)
        text = ""
        recognition = recognizer.recognitionTask(with: buffer) { [weak self] result, error in
            Task { @MainActor in
                guard let self, self.segment == id, self.request === buffer else { return }
                if let result {
                    self.text = result.bestTranscription.formattedString
                    self.consecutiveFailures = 0
                }
                let final = result?.isFinal == true || error != nil
                if self.duplex {
                    // Publish the latest hypothesis before rotating the request.
                    if result != nil || final {
                        self.event = DuplexRecognitionEvent(segment: id, text: self.text, final: final)
                    }
                    guard final else { return }
                    self.retireSegment()
                    let emptyFailure = error != nil && self.text.isEmpty
                    if emptyFailure { self.consecutiveFailures += 1 }
                    let speechMissing = error.map { ($0 as NSError).code } == 1110
                    if emptyFailure && !speechMissing && self.consecutiveFailures >= 4 {
                        self.stop(keepSession: true)
                        self.problem = "本机语音识别连续失败。请关闭后重新打开麦克风。"
                        return
                    }
                    // Apple's local recognizer may end after a pause or request
                    // limit. Leave the audio session running during restart.
                    let life = self.lifecycle
                    self.retry = Task {
                        do {
                            if error != nil { try await Task.sleep(nanoseconds: 220_000_000) }
                            try Task.checkCancellation()
                        } catch { return }
                        guard self.lifecycle == life, self.active, self.duplex else { return }
                        self.retry = nil
                        self.beginSegment()
                    }
                } else if final {
                    self.stop()
                }
            }
        }
    }

    private func retireSegment() {
        segment = UUID()
        router.replace(nil)
        let old = request
        request = nil
        old?.endAudio()
        recognition?.cancel()
        recognition = nil
    }

    func stop(keepSession: Bool = false) {
        lifecycle = UUID()
        starting = false
        retry?.cancel()
        retry = nil
        retireSegment()
        if let audio { audio.stop(); audio.inputNode.removeTap(onBus: 0) }
        audio = nil
        recognizer = nil
        active = false
        if !keepSession || !duplex {
            if let owner = boundAudioOwner, NexusAudioLease.owns(owner) {
                if duplex {
                    // The call owns the lease; only its matching dictation
                    // session may deactivate the engine. Call end releases lease.
                    if ownsSession { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
                } else { NexusAudioLease.release(owner) }
            }
            ownsSession = false; boundAudioOwner = nil
        }
    }
}

struct NexusDictationSheet: View {
    @StateObject private var dictation = NexusDictation()
    @StateObject private var recorder = NexusVoiceRecorder()
    @State private var rawMode = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let acceptAudio: ((Data) -> Bool)?
    let accept: (String) -> Void

    init(acceptAudio: ((Data) -> Bool)? = nil, accept: @escaping (String) -> Void) {
        self.acceptAudio = acceptAudio
        self.accept = accept
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Picker("语音模式", selection: $rawMode) {
                    Text("语音转文字").tag(false)
                    Text("原始录音").tag(true)
                }.pickerStyle(.segmented)
                    .disabled(dictation.active || recorder.recording || recorder.starting || recorder.transcribing)
                    .onChange(of: rawMode) { next in
                        if next { dictation.stop() }
                        else { recorder.stopPreview() }
                    }
                if rawMode {
                    recordingControls
                } else {
                    Image(systemName: dictation.active ? "waveform" : "mic").font(.system(size: 50)).foregroundStyle(Color.nexusAccent)
                    TextEditor(text: $dictation.text).frame(minHeight: 140).nexusGlass(radius: 18)
                    if let problem = dictation.problem { Text(problem).foregroundStyle(.red) }
                    Button(dictation.active ? "停止录入" : "开始语音录入") {
                        if dictation.active { dictation.stop() } else { Task { await dictation.start() } }
                    }.buttonStyle(.borderedProminent)
                    Button("添加到消息") { dictation.stop(); accept(dictation.text); dismiss() }
                        .disabled(dictation.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Text("在本机识别为文字，确认后才加入草稿，不自动发送。").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }.padding(20).navigationTitle("语音输入")
                .toolbar { ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dictation.stop(); recorder.discard(); dismiss() }
                } }
                .task {
                    while !Task.isCancelled {
                        recorder.tick()
                        do { try await Task.sleep(nanoseconds: 100_000_000) } catch { break }
                    }
                }
                .onChange(of: scenePhase) { phase in
                    if phase == .background { dictation.stop(); recorder.suspend() }
                }
                .onDisappear { dictation.stop(); recorder.discard() }
        }
    }

    private func addRecording(_ append: (Data) -> Bool, includeTranscript: Bool) {
        guard let data = recorder.data() else { return }
        let transcript = recorder.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !includeTranscript || !transcript.isEmpty else { return }
        guard append(data) else {
            recorder.problem = "当前会话已变化或不支持录音附件，原录音仍保留，可转写或导出。"
            return
        }
        if includeTranscript { accept(transcript) }
        recorder.discard()
        dismiss()
    }

    private var recordingControls: some View {
        VStack(spacing: 16) {
            Image(systemName: recorder.recording ? "waveform.circle.fill" : "mic.circle").font(.system(size: 56))
                .foregroundStyle(Color.nexusAccent)
            Text(String(format: "%02d:%02d", Int(recorder.elapsed) / 60, Int(recorder.elapsed) % 60))
                .font(.title.monospacedDigit())
            HStack(alignment: .center, spacing: 3) {
                ForEach(Array(recorder.samples.enumerated()), id: \.offset) { _, sample in
                    Capsule().fill(Color.nexusAccent)
                        .frame(width: 4, height: CGFloat(max(2, min(52, sample * 220))))
                }
            }.frame(height: 56)
                .accessibilityLabel("实测录音波形")
            ProgressView(value: min(1.0, max(0, recorder.level * 5)))
                .accessibilityLabel("麦克风实时音量")
            if let problem = recorder.problem { Text(problem).foregroundStyle(.red) }
            if recorder.starting {
                ProgressView("准备麦克风")
            } else if recorder.recording {
                Button("结束录音") { recorder.finish() }.buttonStyle(.borderedProminent)
                Button("取消录音") { recorder.discard() }.buttonStyle(.bordered)
            } else if recorder.hasRecording {
                Button(recorder.playing ? "停止试听" : "试听录音") { recorder.preview() }.buttonStyle(.borderedProminent)
                Button("重新录制") { Task { await recorder.start() } }.buttonStyle(.bordered)
                if recorder.transcribing {
                    ProgressView("正在本机转写")
                    Button("停止转写") { recorder.cancelTranscription() }.buttonStyle(.bordered)
                } else {
                    Button("本机转写录音") { Task { await recorder.transcribe() } }.buttonStyle(.bordered)
                }
                if !recorder.transcript.isEmpty {
                    TextEditor(text: $recorder.transcript).frame(minHeight: 105).nexusGlass(radius: 18)
                    Button("添加确认后的转写") { accept(recorder.transcript); dismiss() }
                        .disabled(recorder.transcribing)
                }
                if let file = recorder.exportURL {
                    ShareLink(item: file) { Label("导出原始录音", systemImage: "square.and.arrow.up") }
                }
                if let acceptAudio {
                    if !recorder.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !recorder.transcribing {
                        Button("添加录音及确认后的转写") {
                            addRecording(acceptAudio, includeTranscript: true)
                        }.buttonStyle(.borderedProminent)
                    }
                    Button("仅添加原始录音附件") {
                        addRecording(acceptAudio, includeTranscript: false)
                    }.buttonStyle(.bordered)
                        .disabled(recorder.transcribing)
                    Text("原文件作为附件归档，不代表模型已理解音频；建议先本机转写并确认文字，再与录音一起加入。")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("当前服务器尚未支持原始语音附件。可转写后确认发送，或者导出原文件。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Button("开始录制") { Task { await recorder.start() } }.buttonStyle(.borderedProminent)
            }
            Text("最长 2 分钟，AAC 文件。录音和转写均在本机完成，不自动上传。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

#endif

import AVFoundation

@MainActor
final class NexusReplyReader: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = NexusReplyReader()
    @Published private(set) var activeID: UUID?
    @Published private(set) var paused = false
    weak var host:AppModel?
    private let cloud = VoiceQueue()
    @Published var voiceProblem:String?
    private let synthesizer = AVSpeechSynthesizer()
    private var utterance: AVSpeechUtterance?
    private let leaseID = UUID()
    private var playGeneration = UUID()
    override private init() {
        super.init()
        synthesizer.delegate = self
    }
    func toggle(_ message: ChatMessage) {
        #if os(iOS)
        guard !LiveCallController.ownsAudio else {
            voiceProblem = "通话中不能启动另一条朗读。请先挂断通话。"
            return
        }
        #endif
        if activeID == message.id {
            #if os(iOS)
            guard NexusAudioLease.owns(leaseID) else { stop(); voiceProblem = "朗读资源已释放。"; return }
            #endif
            if cloud.playing { paused.toggle(); cloud.pause(paused); return }
            if paused { synthesizer.continueSpeaking(); paused = false }
            else { synthesizer.pauseSpeaking(at: .immediate); paused = true }
            return
        }
        stop()
        #if os(iOS)
        guard NexusAudioLease.claim(leaseID) else { voiceProblem = "其他录音或播放正在使用音频，请先停止。"; return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            releaseAudioLease()
            voiceProblem = "无法启动朗读音频。"
            return
        }
        #endif
        playGeneration = UUID()
        let generation = playGeneration
        voiceProblem = nil
        if UserDefaults.standard.bool(forKey:"useDoubaoVoice"), let host {
            activeID = message.id
            cloud.unauthorized = { [weak host] in host?.handleUnauthorized() }
            cloud.finished = { [weak self] in
                guard let self, self.playGeneration == generation else { return }
                self.activeID = nil; self.paused = false
                self.voiceProblem = self.cloud.problem
                self.releaseAudioLease()
            }
            cloud.append(message.text,client:host.client)
            return
        }
        let next = NexusLocalSpeech.utterance(message.text)
        utterance = next; activeID = message.id; paused = false
        synthesizer.speak(next)
    }
    private func releaseAudioLease() {
        #if os(iOS)
        NexusAudioLease.release(leaseID)
        #endif
    }
    func stop() {
        playGeneration = UUID()
        utterance = nil; activeID = nil; paused = false
        cloud.unauthorized = nil
        cloud.finished = nil
        cloud.stop()
        synthesizer.stopSpeaking(at: .immediate)
        releaseAudioLease()
    }
    private func finishUtterance(_ value: AVSpeechUtterance) {
        guard utterance === value else { return }
        utterance = nil; activeID = nil; paused = false
        releaseAudioLease()
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.finishUtterance(utterance) }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.finishUtterance(utterance) }
    }
}

struct NexusReplyReadButton: View {
    let message: ChatMessage
    @ObservedObject private var reader = NexusReplyReader.shared
    var body: some View {
        HStack(spacing: 0) {
            Button { reader.toggle(message) } label: {
                Image(systemName: reader.activeID == message.id ? (reader.paused ? "play.fill" : "pause.fill") : "speaker.wave.2")
                    .frame(width: 36, height: 36)
            }.accessibilityLabel(reader.activeID == message.id ? (reader.paused ? "继续朗读" : "暂停朗读") : "朗读回复")
            if reader.activeID == message.id {
                Button { reader.stop() } label: {
                    Image(systemName: "stop.fill").frame(width: 36, height: 36)
                }.accessibilityLabel("停止朗读")
            }
        }
    }
}
