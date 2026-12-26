import SwiftUI
#if os(iOS)
import UIKit
#endif

struct ConversationFiles: View {
    @ObservedObject var model: AppModel
    let sid: String
    @State private var selected: SelectedAttachment?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        List {
            let items = model.attachments[model.attachmentsKey("hermes", sid)] ?? []
            if items.isEmpty { Text("暂无附件，或服务器尚未返回数据").foregroundStyle(.secondary) }
            ForEach(items) { item in
                Button { selected = SelectedAttachment(item: item, agent: "hermes", sid: sid) } label: {
                    Label(item.name ?? item.id, systemImage: "doc")
                }
            }
        }
        .navigationTitle("已上传文件")
        .task { if !sid.isEmpty { await model.loadAttachments("hermes", sid) } }
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        .sheet(item: $selected) { AttachmentPreviewSheet(model: model, selection: $0) }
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

@MainActor
final class NexusDictation: ObservableObject {
    @Published var text = ""
    @Published var active = false
    @Published var problem: String?
    private var audio: AVAudioEngine?
    private var recognition: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var keepSession = false
    @Published var segment = UUID()
    func start(duplex:Bool = false) async {
        guard !active, audio == nil else { return }
        problem = nil
        let authorized = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in continuation.resume(returning: status == .authorized) }
        }
        guard authorized else { problem = "未授权语音识别。"; return }
        let microphone = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
        }
        guard microphone else { problem = "未授权麦克风。"; return }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            problem = "设备的离线中文语音识别不可用。请使用系统键盘听写。"; return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try Task.checkCancellation()
            keepSession = duplex
            if duplex { try session.setCategory(.playAndRecord,mode:.voiceChat,options:[.defaultToSpeaker,.allowBluetooth]) }
            else { try session.setCategory(.record, mode: .measurement, options: []) }
            try session.setActive(true)
            let engine = AVAudioEngine()
            let buffer = SFSpeechAudioBufferRecognitionRequest()
            buffer.requiresOnDeviceRecognition = true
            buffer.shouldReportPartialResults = true
            let input = engine.inputNode
            if duplex { try input.setVoiceProcessingEnabled(true) }
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                problem = "麦克风不可用"; try? session.setActive(false); return
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { audioBuffer, _ in buffer.append(audioBuffer) }
            audio = engine; request = buffer
            segment = UUID()
            text = ""
            recognition = recognizer.recognitionTask(with: buffer) { [weak self] result, error in
                Task { @MainActor in
                    guard let self, self.request === buffer else { return }
                    if let result { self.text = result.bestTranscription.formattedString }
                    if result?.isFinal == true || error != nil {
                        self.stop(restarting:self.keepSession)
                    }
                }
            }
            engine.prepare()
            try engine.start()
            active = true
        } catch {
            stop()
            problem = "无法启动麦克风。"
        }
    }
    func stop(restarting:Bool = false) {
        if let audio { audio.stop(); audio.inputNode.removeTap(onBus: 0) }
        audio = nil
        request?.endAudio()
        recognition?.cancel()
        request = nil; recognition = nil; active = false
        if !restarting {
            keepSession = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

struct NexusDictationSheet: View {
    @StateObject private var dictation = NexusDictation()
    @Environment(\.dismiss) private var dismiss
    let accept: (String) -> Void
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: dictation.active ? "waveform" : "mic").font(.system(size: 50)).foregroundStyle(Color.nexusAccent)
                TextEditor(text: $dictation.text).frame(minHeight: 140).nexusGlass(radius: 18)
                if let problem = dictation.problem { Text(problem).foregroundStyle(.red) }
                Button(dictation.active ? "停止录入" : "开始语音录入") {
                    if dictation.active { dictation.stop() } else { Task { await dictation.start() } }
                }.buttonStyle(.borderedProminent)
                Button("添加到消息") { dictation.stop(); accept(dictation.text); dismiss() }
                    .disabled(dictation.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Text("在本机识别为文字，确认后才加入草稿，不自动发送。").font(.caption).foregroundStyle(.secondary)
                Spacer()
            }.padding(20).navigationTitle("语音输入")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dictation.stop(); dismiss() } } }
                .onDisappear { dictation.stop() }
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
    override private init() {
        super.init()
        synthesizer.delegate = self
    }
    func toggle(_ message: ChatMessage) {
        if activeID == message.id {
            if cloud.playing { paused.toggle(); cloud.pause(paused); return }
            if paused { synthesizer.continueSpeaking(); paused = false }
            else { synthesizer.pauseSpeaking(at: .immediate); paused = true }
            return
        }
        stop()
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        voiceProblem = nil
        if UserDefaults.standard.bool(forKey:"useDoubaoVoice"), let host {
            activeID = message.id
            cloud.finished = { [weak self] in
                self?.activeID = nil
                self?.voiceProblem = self?.cloud.problem
            }
            cloud.append(message.text,client:host.client)
            return
        }
        let next = AVSpeechUtterance(string: message.text)
        if message.text.unicodeScalars.contains(where: { (0x4e00...0x9fff).contains($0.value) }) { next.voice = AVSpeechSynthesisVoice(language: "zh-CN") }
        utterance = next; activeID = message.id; paused = false
        synthesizer.speak(next)
    }
    func stop() {
        cloud.stop()
        utterance = nil; activeID = nil; paused = false
        synthesizer.stopSpeaking(at: .immediate)
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard self?.utterance === utterance else { return }
            self?.utterance = nil; self?.activeID = nil; self?.paused = false
        }
    }
}

struct NexusReplyReadButton: View {
    let message: ChatMessage
    @ObservedObject private var reader = NexusReplyReader.shared
    var body: some View {
        Button { reader.toggle(message) } label: {
            Image(systemName: reader.activeID == message.id ? (reader.paused ? "play.fill" : "pause.fill") : "speaker.wave.2")
                .frame(width: 36, height: 36)
        }.accessibilityLabel(reader.activeID == message.id ? (reader.paused ? "继续朗读" : "暂停朗读") : "朗读回复")
    }
}
