import SwiftUI
#if os(iOS)
import AVFoundation
import Speech
import UniformTypeIdentifiers
import Combine
import UIKit

/// An independent, user-controlled recorder. No network client or background
/// microphone activation. The existing process-wide lease protects live calls.
@MainActor
private final class SmartRecorder: ObservableObject {
    struct Input: Identifiable, Equatable {
        let id: String
        let name: String
        let kind: String
    }
    struct Clip: Identifiable {
        let url: URL
        let name: String
        let date: Date
        let duration: TimeInterval
        var id: URL { url }
    }
    @Published var inputs: [Input] = []
    @Published var selectedInput = ""
    @Published var currentInput = ""
    @Published var clips: [Clip] = []
    @Published var recording = false
    @Published var starting = false
    @Published var elapsed = 0.0
    @Published var playing: URL?
    @Published var selectedClip: Clip?
    @Published var transcript = ""
    @Published var transcribing = false
    @Published var problem: String?
    private let lease = UUID()
    private var capture: AVAudioRecorder?
    private var pending: URL?
    private var player: AVAudioPlayer?
    private var recognizer: SFSpeechRecognizer?
    private var speechTask: SFSpeechRecognitionTask?
    private var generation = UUID()
    private var speechGeneration = UUID()
    private let maxBytes = 256 * 1024 * 1024
    private let maxSeconds = 7200.0

    private func directory() throws -> URL {
        var root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("PrivateRecordings", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try root.setResourceValues(flags)
        return root
    }
    private func protect(_ url: URL) throws {
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
    }
    private func makeClip(_ url: URL) -> Clip? {
        guard let audio = try? AVAudioPlayer(contentsOf: url),
              audio.duration.isFinite, audio.duration > 0 else { return nil }
        let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return Clip(url: url, name: url.deletingPathExtension().lastPathComponent,
                    date: values?.creationDate ?? values?.contentModificationDate ?? .distantPast,
                    duration: audio.duration)
    }
    func reload() {
        do {
            clips = try FileManager.default.contentsOfDirectory(at: directory(), includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
                .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
                .compactMap { makeClip($0) }.sorted { $0.date > $1.date }
        } catch { problem = "无法读取本机录音。请确认手机已解锁。" }
    }
    private func kind(_ port: AVAudioSession.Port) -> String {
        switch port {
        case .builtInMic: return "内置麦克风"
        case .usbAudio: return "USB 音频"
        case .bluetoothHFP, .bluetoothLE: return "蓝牙音频"
        case .headsetMic: return "有线耳麦"
        default: return "外部音频"
        }
    }
    func refreshInputs() {
        let session = AVAudioSession.sharedInstance()
        inputs = (session.availableInputs ?? []).map { Input(id: $0.uid, name: $0.portName, kind: kind($0.portType)) }
        currentInput = session.currentRoute.inputs.first.map { "\($0.portName) · \(kind($0.portType))" } ?? ""
    }

    func start() async {
        guard !starting, !recording else { return }
        guard !LiveCallController.ownsAudio else { problem = "通话中不能开始独立录音。"; return }
        stopPlayback()
        cancelSpeech()
        problem = nil
        starting = true
        let token = generation
        let allowed = await withCheckedContinuation { (next: CheckedContinuation<Bool, Never>) in
            AVAudioSession.sharedInstance().requestRecordPermission { next.resume(returning: $0) }
        }
        guard token == generation, !Task.isCancelled else { return }
        starting = false
        guard allowed else { problem = "未获麦克风权限，可在系统设置中开启。"; return }
        guard !LiveCallController.ownsAudio, NexusAudioLease.claim(lease) else { problem = "其他音频正在使用，未开始录音。"; return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetooth])
            try session.setActive(true)
            if !selectedInput.isEmpty {
                guard let input = session.availableInputs?.first(where: { $0.uid == selectedInput }) else {
                    throw NSError(domain: "NexusRecorderInput", code: 1)
                }
                try session.setPreferredInput(input)
            } else { try session.setPreferredInput(nil) }
            refreshInputs()
            guard let actual = session.currentRoute.inputs.first,
                  selectedInput.isEmpty || actual.uid == selectedInput else {
                throw NSError(domain: "NexusRecorderInput", code: 2)
            }
            let file = try directory().appendingPathComponent(".\(UUID().uuidString).m4a")
            pending = file
            let recorder = try AVAudioRecorder(url: file, settings: [AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 48000.0, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96000])
            guard recorder.prepareToRecord() else { throw URLError(.cannotCreateFile) }
            try protect(file)
            guard recorder.record(forDuration: maxSeconds) else { throw URLError(.cannotCreateFile) }
            capture = recorder
            elapsed = 0
            recording = true
        } catch {
            if let pending { try? FileManager.default.removeItem(at: pending) }
            pending = nil
            NexusAudioLease.release(lease)
            problem = "无法使用所选输入开始录音，请确认设备已连接后重试。"
            refreshInputs()
        }
    }
    func tick() {
        if let capture {
            if capture.isRecording {
                elapsed = capture.currentTime
            } else { stopRecording() }
        }
        if let player, !player.isPlaying { stopPlayback() }
    }
    func stopRecording() {
        generation = UUID()
        starting = false
        guard let capture else { return }
        capture.stop()
        self.capture = nil
        recording = false
        defer { NexusAudioLease.release(lease); refreshInputs() }
        guard let pending else { return }
        self.pending = nil
        do {
            guard let audio = makeClip(pending) else { throw URLError(.cannotDecodeContentData) }
            let time = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let file = try directory().appendingPathComponent("录音-" + time + "-" + String(UUID().uuidString.prefix(8))).appendingPathExtension("m4a")
            try FileManager.default.moveItem(at: pending, to: file)
            elapsed = audio.duration
            reload()
        } catch {
            // A corrupt or empty capture is never listed as a valid recording.
            // A decodable take that could not be renamed remains on-device.
            if makeClip(pending) == nil { try? FileManager.default.removeItem(at: pending) }
            problem = "录音未能完成保存。请检查剩余存储空间。"
        }
    }
    func importFile(_ source: URL) {
        guard !recording, !starting else { return }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        do {
            guard let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size > 0, size <= maxBytes else {
                problem = "文件为空或超过 256 MB，本次没有导入。"; return
            }
            let basename = String(source.deletingPathExtension().lastPathComponent.prefix(60))
            let safe = basename.replacingOccurrences(of: "/", with: "_")
            let destination = try directory().appendingPathComponent(safe + "-" + String(UUID().uuidString.prefix(8))).appendingPathExtension(source.pathExtension)
            try FileManager.default.copyItem(at: source, to: destination)
            do {
                try protect(destination)
                guard makeClip(destination) != nil else { throw URLError(.cannotDecodeContentData) }
            } catch {
                try? FileManager.default.removeItem(at: destination)
                throw error
            }
            problem = nil
            reload()
        } catch { problem = "无法导入该音频，请在文件 App 中确认可访问、可播放。" }
    }
    func preview(_ clip: Clip) {
        if playing == clip.url { stopPlayback(); return }
        guard !recording, !starting, !LiveCallController.ownsAudio else { problem = "其他录音或通话正在进行。"; return }
        stopPlayback()
        cancelSpeech()
        guard NexusAudioLease.claim(lease) else { problem = "其他音频正在使用。"; return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
            let audio = try AVAudioPlayer(contentsOf: clip.url)
            guard audio.play() else { throw URLError(.cannotDecodeContentData) }
            player = audio
            playing = clip.url
        } catch { NexusAudioLease.release(lease); problem = "无法播放该录音。" }
    }
    func stopPlayback() {
        guard player != nil else { return }
        player?.stop()
        player = nil
        playing = nil
        NexusAudioLease.release(lease)
    }
    func cancelSpeech() {
        speechGeneration = UUID()
        speechTask?.cancel()
        speechTask = nil
        recognizer = nil
        transcribing = false
    }
    func transcribe(_ clip: Clip) async {
        guard !recording, !starting, !transcribing else { return }
        stopPlayback()
        cancelSpeech()
        transcript = ""
        selectedClip = clip
        transcribing = true
        problem = nil
        let token = speechGeneration
        let allowed = await withCheckedContinuation { (next: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { next.resume(returning: $0 == .authorized) }
        }
        guard token == speechGeneration, !Task.isCancelled else { return }
        guard allowed, let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            transcribing = false
            problem = "本机离线中文转写不可用；原录音仍可播放和导出。"
            return
        }
        self.recognizer = recognizer
        let request = SFSpeechURLRecognitionRequest(url: clip.url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        speechTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self, self.speechGeneration == token, self.transcribing else { return }
                if let result { self.transcript = result.bestTranscription.formattedString }
                if result?.isFinal == true || error != nil {
                    self.transcribing = false
                    self.speechTask = nil
                    self.recognizer = nil
                    if error != nil { self.problem = "转写未完整结束；现有文字与原录音仍可使用。" }
                }
            }
        }
    }
    func remove(_ clip: Clip) {
        if playing == clip.url { stopPlayback() }
        if selectedClip?.url == clip.url { cancelSpeech(); selectedClip = nil; transcript = "" }
        do { try FileManager.default.removeItem(at: clip.url); reload() }
        catch { problem = "未能删除本机录音。" }
    }
    deinit {
        let owner = lease
        Task { @MainActor in NexusAudioLease.release(owner) }
    }
    func suspend(interrupted: Bool = false) {
        let active = recording || starting || playing != nil
        stopRecording()
        stopPlayback()
        cancelSpeech()
        if interrupted && active { problem = "系统音频中断，已停止录音或播放，不会自动重启麦克风。" }
    }
}

@MainActor
struct NexusSmartRecorderView: View {
    var onUseTranscript: ((String) -> Void)? = nil
    @StateObject private var recorder = SmartRecorder()
    @Environment(\.scenePhase) private var phase
    @State private var importing = false
    @State private var deviceFiles = false
    @State private var deletion: SmartRecorder.Clip?
    private let timer = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()

    private func duration(_ seconds: Double) -> String {
        let s = Int(max(0,seconds))
        return String(format: "%02d:%02d:%02d", s/3600, s/60%60, s%60)
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(spacing: 14) {
                    Image(systemName: "microphone.fill").font(.system(size: 42, weight: .medium))
                        .frame(width: 100, height: 100).background(Color.nexusSurface, in: Circle())
                    Text(recorder.currentInput.isEmpty ? "录音设备" : recorder.currentInput)
                        .font(.headline).multilineTextAlignment(.center)
                    Text(recorder.recording ? "录音中 · 当前系统音频输入" : "连接 DJI Mic 2、USB 或蓝牙麦克风")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Picker("输入设备", selection: $recorder.selectedInput) {
                        Text("系统自动选择").tag("")
                        if !recorder.selectedInput.isEmpty && !recorder.inputs.contains(where: { $0.id == recorder.selectedInput }) {
                            Text("已选择的设备 · 当前未检测到").tag(recorder.selectedInput)
                        }
                        ForEach(recorder.inputs) { input in Text(input.name + " · " + input.kind).tag(input.id) }
                    }.disabled(recorder.recording || recorder.starting)
                    Button { recorder.refreshInputs() } label: { Label("刷新设备", systemImage: "arrow.clockwise") }
                    Text("设备电量及机内文件未接入厂商协议，不提供虚假读数。")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity).padding(20).background(Color.nexusSurface, in: RoundedRectangle(cornerRadius: 24))
                VStack(spacing: 12) {
                    Text(duration(recorder.elapsed)).font(.system(.title, design: .monospaced))
                    Button {
                        if recorder.recording { recorder.stopRecording() }
                        else { Task { await recorder.start() } }
                    } label: {
                        Image(systemName: recorder.recording ? "stop.fill" : "mic.fill")
                            .font(.system(size: 32)).frame(width: 76, height: 76)
                            .foregroundStyle(.white).background(.red, in: Circle())
                    }.disabled(recorder.starting).accessibilityLabel(recorder.recording ? "停止并保存录音" : "开始录音")
                    Text("最长单次 2 小时；进入后台即结束并保存。录音不会自动上传。")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity)
                if let problem = recorder.problem { Label(problem, systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(.secondary) }
                Picker("录音来源", selection: $deviceFiles) {
                    Text("我的录音").tag(false)
                    Text("设备文件").tag(true)
                }.pickerStyle(.segmented)
                if deviceFiles {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("DJI Mic 2 机内录音").font(.headline)
                        Text("先将发射器内的 WAV 导出至文件 App，再从这里导入。当前未接入厂商的机内文件浏览。")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button { importing = true } label: { Label("导入音频文件", systemImage: "square.and.arrow.down") }
                            .disabled(recorder.recording || recorder.starting)
                    }.padding().frame(maxWidth: .infinity, alignment: .leading).background(Color.nexusSurface, in: RoundedRectangle(cornerRadius: 20))
                } else {
                    HStack {
                        Text("本机录音 · \(recorder.clips.count)").font(.headline)
                        Spacer()
                        Button { importing = true } label: { Label("导入", systemImage: "plus") }
                            .disabled(recorder.recording || recorder.starting)
                    }
                    if recorder.clips.isEmpty {
                        Text("暂无录音。点击麦克风开始，或导入已有音频。").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 20)
                    }
                    ForEach(recorder.clips) { clip in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(clip.name).font(.headline).lineLimit(2)
                            Text(clip.date.formatted(date: .abbreviated, time: .shortened) + " · " + duration(clip.duration)).font(.caption).foregroundStyle(.secondary)
                            HStack {
                                Button { recorder.preview(clip) } label: { Label(recorder.playing == clip.url ? "停止" : "试听", systemImage: recorder.playing == clip.url ? "stop.fill" : "play.fill") }
                                    .disabled(recorder.recording || recorder.starting)
                                Button { Task { await recorder.transcribe(clip) } } label: { Label("离线转写", systemImage: "text.bubble") }
                                    .disabled(recorder.recording || recorder.starting || recorder.transcribing)
                                Spacer()
                                ShareLink(item: clip.url) { Image(systemName: "square.and.arrow.up").accessibilityLabel("导出录音") }
                                Button(role: .destructive) { deletion = clip } label: { Image(systemName: "trash").accessibilityLabel("删除录音") }
                            }.font(.subheadline)
                        }.padding().frame(maxWidth: .infinity, alignment: .leading).background(Color.nexusSurface, in: RoundedRectangle(cornerRadius: 20))
                    }
                }
                if let clip = recorder.selectedClip {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("转写 · " + clip.name).font(.headline)
                        if recorder.transcribing { ProgressView("正在本机离线转写…"); Button("停止转写") { recorder.cancelSpeech() } }
                        TextEditor(text: $recorder.transcript).frame(minHeight: 100).disabled(recorder.transcribing)
                        if let onUseTranscript { Button("添加到当前对话草稿") { onUseTranscript(recorder.transcript) }.buttonStyle(.borderedProminent).disabled(recorder.transcribing || recorder.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                        else { Button("复制转写文字") { NexusPlatform.copy(recorder.transcript) }.buttonStyle(NexusPressStyle(hapticOnPress:false)).disabled(recorder.transcribing || recorder.transcript.isEmpty) }
                        Text("长录音的系统转写可能不完整；文字不会自动发送。").font(.caption).foregroundStyle(.secondary)
                    }.padding().background(Color.nexusSurface, in: RoundedRectangle(cornerRadius: 20))
                }
            }.padding(20)
        }
        .navigationTitle("录音笔")
        .onAppear { recorder.reload(); recorder.refreshInputs() }
        .onDisappear { recorder.suspend() }
        .onReceive(timer) { _ in recorder.tick() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in recorder.refreshInputs() }
        .onReceive(NexusAudioDisruption.events) { _ in recorder.suspend(interrupted: true) }
        .onChange(of: phase) { value in if value == .background { recorder.suspend() } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { outcome in
            switch outcome {
            case .success(let url): recorder.importFile(url); deviceFiles = false
            case .failure: recorder.problem = "未能打开录音文件。"
            }
        }
        .confirmationDialog("永久删除本机录音？", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), titleVisibility: .visible) {
            Button("删除录音", role: .destructive) { if let clip = deletion { recorder.remove(clip) }; deletion = nil }
            Button("取消", role: .cancel) { deletion = nil }
        }
    }
}
#else
struct NexusSmartRecorderView: View {
    var body: some View { Text("录音笔目前仅支持 iPhone 与 iPad。").navigationTitle("录音笔") }
}
#endif
