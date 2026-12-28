import SwiftUI
#if os(iOS)
import UIKit
#endif

struct ConversationFiles: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    let sid: String
    var addQuote:((String)->Bool)? = nil
    @State private var quoting:AttachmentItem?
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
        .onChange(of: permitted) { allowed in if !allowed { selected = nil;quoting=nil } }
    }
    private var filesList: some View {
        List {
            let items = model.attachments[model.attachmentsKey("hermes", sid)] ?? []
            if items.isEmpty { Text("暂无附件，或服务器尚未返回数据").foregroundStyle(.secondary) }
            ForEach(items) { item in
                HStack {
                    Button { selected=SelectedAttachment(item:item,agent:"hermes",sid:sid) } label:{ Label(item.name ?? item.id,systemImage:"doc") }
                        .buttonStyle(.borderless)
                    Spacer()
                    if addQuote != nil, item.agent=="hermes", item.session_id==sid {
                        Button("引用") {guard permitted else {return};quoting=item}
                            .buttonStyle(.borderless).accessibilityLabel("引用已上传文件："+(item.name ?? "文件"))
                    }
                }
            }
        }
        .task { if !sid.isEmpty && permitted { await model.loadAttachments("hermes", sid) } }
        .sheet(item: $selected) { if permitted { AttachmentPreviewSheet(model: model, selection: $0) } }
        .sheet(item:$quoting) { item in
            if let addQuote, permitted {
                NexusAttachmentTextQuote(model:model,sid:sid,item:item,append:{ text in
                    guard permitted,quoting?.id==item.id,
                          (model.attachments[model.attachmentsKey("hermes",sid)] ?? []).contains(where:{$0.id==item.id && $0.agent=="hermes" && $0.session_id==sid}) else {return false}
                    guard addQuote(text) else {return false}
                    quoting=nil; dismiss();return true
                })
            }
        }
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
import AudioToolbox
import AVFoundation
import Combine

/// The tap keeps running as recognition requests roll over. Audio buffers
/// and request replacement are synchronized because the tap is not on MainActor.
/// Only loss/reset events invalidate an owner. Ordinary route updates caused
/// by selecting an output, and the OS "may resume" hint, never start a mic.
enum NexusAudioDisruption: Equatable {
    case interrupted, deviceLost, servicesLost, servicesReset
    static func classify(_ notice: Notification) -> Self? {
        switch notice.name {
        case AVAudioSession.interruptionNotification:
            guard let raw = notice.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return nil }
            return .interrupted
        case AVAudioSession.routeChangeNotification:
            guard let raw = notice.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return nil }
            return .deviceLost
        case AVAudioSession.mediaServicesWereLostNotification: return .servicesLost
        case AVAudioSession.mediaServicesWereResetNotification: return .servicesReset
        default: return nil
        }
    }
    static var events: AnyPublisher<Self,Never> {
        let names: [Notification.Name] = [AVAudioSession.interruptionNotification,
            AVAudioSession.routeChangeNotification, AVAudioSession.mediaServicesWereLostNotification,
            AVAudioSession.mediaServicesWereResetNotification]
        return Publishers.MergeMany(names.map { NotificationCenter.default.publisher(for: $0) })
            .compactMap { classify($0) }.receive(on: RunLoop.main).eraseToAnyPublisher()
    }
}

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

/// Invoked synchronously on the input tap's queue, never a main-actor closure.
protocol NexusLivePCMReceiver: AnyObject {
    func receiveLiveBlock(_ block: AVAudioPCMBuffer)
}
extension SFSpeechAudioBufferRecognitionRequest: NexusLivePCMReceiver {
    func receiveLiveBlock(_ block: AVAudioPCMBuffer) { append(block) }
}

final class SpeechRequestRouter: @unchecked Sendable {
    private let lock = NSLock()
    private var receiver: NexusLivePCMReceiver?
    private var generation: UUID?
    private var retainGap = false
    private var gap: [AVAudioPCMBuffer] = []
    private var gapSeconds = 0.0
    private var power = 0.0
    private let maxGap = 0.30

    var level: Double {
        lock.lock()
        defer { lock.unlock() }
        return power
    }

    func beginCapture() -> UUID {
        lock.lock(); defer { lock.unlock() }
        let id = UUID()
        generation = id; receiver = nil; power = 0; clearGap()
        return id
    }

    func endCapture() {
        lock.lock(); defer { lock.unlock() }
        generation = nil; receiver = nil; power = 0; clearGap()
    }

    private func clearGap() {
        gap.removeAll(keepingCapacity: false)
        gapSeconds = 0; retainGap = false
    }

    func detach(retainingGap: Bool) {
        lock.lock(); defer { lock.unlock() }
        receiver = nil; power = 0; clearGap()
        retainGap = retainingGap && generation != nil
    }

    func attach(_ sink: NexusLivePCMReceiver) {
        lock.lock(); defer { lock.unlock() }
        guard generation != nil else { return }
        // Drain in order before any newly arriving tap can append to this request.
        for block in gap { sink.receiveLiveBlock(block) }
        clearGap(); receiver = sink
    }

    /// A tap buffer belongs to AVAudioEngine and cannot be retained as-is.
    /// Only a bounded *unconsumed* live rollover interval is cloned in RAM.
    private func copyForGap(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let frames = buffer.frameLength
        guard frames > 0, frames <= 8192, buffer.format.sampleRate > 0,
              buffer.format.channelCount <= 8, Double(frames) / buffer.format.sampleRate <= maxGap,
              let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: frames) else { return nil }
        copy.frameLength = frames
        let from = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffer.audioBufferList))
        let to = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        guard from.count == to.count else { return nil }
        for index in 0..<from.count {
            let bytes = Int(from[index].mDataByteSize)
            guard bytes > 0, bytes <= Int(to[index].mDataByteSize),
                  let source = from[index].mData, let destination = to[index].mData else { return nil }
            destination.copyMemory(from: UnsafeRawPointer(source), byteCount: bytes)
        }
        return copy
    }

    func append(_ buffer: AVAudioPCMBuffer, generation expected: UUID) {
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
        lock.lock(); defer { lock.unlock() }
        guard generation == expected else { return }
        if let receiver { power = rms; receiver.receiveLiveBlock(buffer); return }
        guard retainGap, let copy = copyForGap(buffer) else { return }
        if let previous = gap.last, !previous.format.isEqual(copy.format) {
            gap.removeAll(); gapSeconds = 0
        }
        gap.append(copy); gapSeconds += Double(copy.frameLength) / copy.format.sampleRate
        while gap.count > 16 || gapSeconds > maxGap {
            let removed = gap.removeFirst()
            gapSeconds -= Double(removed.frameLength) / removed.format.sampleRate
        }
    }
}

@MainActor
final class NexusDictation: ObservableObject {
    @Published var text = ""
    @Published var active = false
    @Published var problem: String?
    @Published private(set) var permissionDenied = false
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
    private var composerFinalizing = false
    private var continuousComposer = false
    private var composerSegments = [String]()
    private var composerPartial = ""
    private var composerTokens: [NexusDictationToken] = []
    private var composerStableTokens: [NexusDictationToken] = []
    private var composerText: String { NexusDictationTranscript.join(composerSegments+[composerPartial]) }
    var level: Double { router.level }
    /// The published flag records ownership; it is not evidence that the
    /// system engine still runs after an asynchronous route reconfiguration.
    var captureEngineLost: Bool { active && audio?.isRunning != true }

    func stopIfCaptureLost() {
        guard captureEngineLost else { return }
        stop()
        problem = "系统麦克风已停止，已有文字保留；需要时手动重新开始。"
    }

    /// Sample only when explicitly requested, against the running input node.
    /// This reads the system flags, not a measured claim about noise removal.
    func capturePathReadback() -> String {
        let session = AVAudioSession.sharedInstance()
        let path = session.currentRoute
        let ins = path.inputs.map { $0.portName }.joined(separator: "、")
        let outs = path.outputs.map { $0.portName }.joined(separator: "、")
        let route = "输入：" + (ins.isEmpty ? "无" : ins) + "\n输出：" + (outs.isEmpty ? "无" : outs)
        guard active, let engine = audio, engine.isRunning else {
            return route + "\n麦克风未运行，没有可核实的语音处理或增益状态。"
        }
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        let vpio = input.isVoiceProcessingEnabled
        let bypassed = vpio && input.isVoiceProcessingBypassed
        let processing = vpio && !bypassed
        let agc = processing && input.isVoiceProcessingAGCEnabled
        let routeMode = processing ? "已启用" : (bypassed ? "系统旁路" : "未启用")
        let gain = processing ? (agc ? "已启用" : "未启用") : "不适用"
        let tap = fmt.sampleRate.isFinite && fmt.sampleRate > 0
            ? String(format: "%.0f Hz · %u 声道", fmt.sampleRate, fmt.channelCount) : "未知"
        return route + "\n采集格式：" + tap + "\n系统语音处理：" + routeMode + "\n自动增益：" + gain +
            "\n这是系统当前路径的读数，不是降噪量或插话延迟测量。"
    }

    func start(duplex: Bool = false, route: NexusDuplexRoute = .automatic, ownerID: UUID? = nil, continuousComposer:Bool = false) async {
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
        event = nil
        text = ""
        composerFinalizing = false
        self.continuousComposer = continuousComposer && !duplex
        composerSegments=[];composerPartial="";composerTokens=[];composerStableTokens=[]
        permissionDenied = false
        let authorization = await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in continuation.resume(returning: status) }
        }
        guard lifecycle == token, !Task.isCancelled else { return }
        guard authorization == .authorized else {
            permissionDenied = authorization == .denied
            problem = authorization == .restricted ? "系统限制了语音识别，可继续打字。" : "未授权语音识别，可继续打字。"
            return
        }
        let microphone = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
        }
        guard lifecycle == token, !Task.isCancelled else { return }
        guard duplex || !LiveCallController.ownsAudio else {
            problem = "已有进行中的通话，请先挂断再使用独立语音输入。"
            return
        }
        guard microphone else {
            permissionDenied = true; problem = "未授权麦克风，可继续打字。"; return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            problem = "设备的离线中文语音识别不可用。可继续打字；不会改用云端听写。"; return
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
                let options: AVAudioSession.CategoryOptions = route == .speaker
                    ? [.defaultToSpeaker, .allowBluetooth] : [.allowBluetooth]
                if session.category != .playAndRecord || session.mode != .voiceChat || session.categoryOptions != options {
                    try session.setCategory(.playAndRecord, mode: .voiceChat, options: options)
                }
            } else {
                try session.setCategory(.record, mode: .measurement, options: [])
            }
            if !NexusAudioLease.isSystemManaged(boundAudioOwner) { try session.setActive(true) }
            ownsSession = true
            guard session.isInputAvailable,session.sampleRate.isFinite,session.sampleRate>0,session.inputNumberOfChannels>0 else {throw URLError(.cannotDecodeContentData)}
            if duplex { try configureRoute(route, session: session) }
            let engine = AVAudioEngine()
            let input = engine.inputNode
            if duplex {
                let hardwareFormat=input.inputFormat(forBus:0)
                guard hardwareFormat.sampleRate.isFinite,hardwareFormat.sampleRate>0,hardwareFormat.channelCount>0 else {throw URLError(.cannotDecodeContentData)}
                try input.setVoiceProcessingEnabled(true)
                input.isVoiceProcessingAGCEnabled = true
            }
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate.isFinite, format.sampleRate > 0, format.channelCount > 0 else {
                throw URLError(.cannotDecodeContentData)
            }
            let target = router
            let tapGeneration = target.beginCapture()
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { audioBuffer, _ in
                target.append(audioBuffer, generation: tapGeneration)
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
        retireSegment(retainingGap: true)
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
        router.attach(buffer)
        composerPartial=""; composerTokens=[]; composerStableTokens=[]
        text = continuousComposer ? composerText : ""
        recognition = recognizer.recognitionTask(with: buffer) { [weak self] result, error in
            Task { @MainActor in
                guard let self, self.segment == id, self.request === buffer else { return }
                if let result {
                    let phrase=result.bestTranscription.formattedString
                    if self.continuousComposer {
                        let segments=result.bestTranscription.segments.map{NexusDictationToken(text:$0.substring,start:$0.timestamp,duration:$0.duration)}
                        if let oldest=segments.first?.start,let previous=self.composerTokens.first?.start,oldest>previous+0.15 {
                            self.composerStableTokens.append(contentsOf:self.composerTokens.filter{$0.start+$0.duration<=oldest+0.03})
                        } else if let oldest=segments.first?.start {
                            self.composerStableTokens.removeAll{$0.start>=oldest-0.03}
                        }
                        self.composerTokens=segments
                        let prefix=NexusDictationTranscript.join(self.composerStableTokens.map(\.text))
                        self.composerPartial=NexusDictationTranscript.join([prefix,phrase])
                        self.text=self.composerText
                    }else{self.text=phrase}
                    self.consecutiveFailures = 0
                }
                // An error carrying only Apple's last hypothesis is not a
                // final transcript. It must not trigger normal timed dispatch.
                let final = result?.isFinal == true && error == nil
                let terminal = final || error != nil
                if self.duplex {
                    // Publish the latest hypothesis before rotating the request.
                    if result != nil || terminal {
                        self.event = DuplexRecognitionEvent(segment: id, text: self.text, final: final, failed: error != nil)
                    }
                    guard terminal else { return }
                    guard self.segment == id, self.request === buffer else { return }
                    self.retireSegment(retainingGap: true)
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
                } else if self.continuousComposer && !self.composerFinalizing {
                    // Apple's task may end on pause or chunk limit. Preserve the
                    // accumulated stable utterance, roll the recognition request,
                    // and keep capturing microphone audio until the user stops.
                    guard terminal else{return}
                    if !self.composerPartial.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                        self.composerSegments.append(self.composerPartial)
                    }
                    self.composerPartial="";self.text=self.composerText
                    let emptyFailure=error != nil && result==nil
                    if emptyFailure{self.consecutiveFailures += 1}
                    if self.consecutiveFailures>=4 {
                        self.event=DuplexRecognitionEvent(segment:id,text:self.text,final:false,failed:true)
                        self.stop();return
                    }
                    self.retireSegment(retainingGap:true)
                    self.beginSegment()
                } else {
                    if result != nil || terminal {
                        self.event = DuplexRecognitionEvent(segment:id,text:self.text,final:final,failed:error != nil)
                    }
                    if terminal {
                        self.stop()
                        if error != nil { self.problem = "本机听写中断，已有文字请先核对。" }
                    }
                }
            }
        }
    }

    /// Stop capturing new audio, but preserve the exact recognizer/request
    /// generation until Apple reports an actual final result. Cancellation
    /// still calls stop(), which invalidates both old tap and callbacks.
    func finishComposerAudio() -> Bool {
        guard !duplex,active,!composerFinalizing,let current=request else{return false}
        composerFinalizing=true
        router.endCapture()
        if let audio {audio.stop();audio.inputNode.removeTap(onBus:0)}
        audio=nil;active=false
        current.endAudio()
        return true
    }

    private func retireSegment(retainingGap: Bool = false) {
        segment = UUID()
        router.detach(retainingGap: retainingGap)
        let old = request
        request = nil
        old?.endAudio()
        recognition?.cancel()
        recognition = nil
    }

    func stop(keepSession: Bool = false) {
        router.endCapture() // retire old taps before releasing anything or changing generation
        lifecycle = UUID()
        starting = false
        composerFinalizing = false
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
                    if ownsSession && !NexusAudioLease.isSystemManaged(owner) { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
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

    init(acceptAudio: ((Data) -> Bool)? = nil,startInRawMode:Bool=false, accept: @escaping (String) -> Void) {
        _rawMode=State(initialValue:startInRawMode)
        self.acceptAudio = acceptAudio
        self.accept = accept
    }

    var body: some View {
        NavigationStack {
            ScrollView {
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
                    TextEditor(text: $dictation.text).scrollDismissesKeyboard(.interactively).frame(minHeight: 140).nexusGlass(radius: 18)
                    if let problem = dictation.problem { Text(problem).foregroundStyle(.red) }
                    Button(dictation.active ? "停止录入" : "开始语音录入") {
                        if dictation.active { dictation.stop() } else { Task { await dictation.start() } }
                    }.buttonStyle(.borderedProminent)
                    Button("添加到消息") { dictation.stop(); accept(dictation.text); dismiss() }
                        .disabled(dictation.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Text("在本机识别为文字，确认后才加入草稿，不自动发送。").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength:12)
            }.padding(20)
            }.scrollDismissesKeyboard(.interactively).navigationTitle("语音输入")
                .toolbar { ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dictation.stop(); recorder.discard(); dismiss() }
                } }
                .task {
                    while !Task.isCancelled {
                        recorder.tick()
                        dictation.stopIfCaptureLost()
                        do { try await Task.sleep(nanoseconds: 100_000_000) } catch { break }
                    }
                }
                .onChange(of: scenePhase) { phase in
                    if phase == .background { dictation.stop(); recorder.suspend() }
                }
                .onReceive(NexusAudioDisruption.events) { _ in
                    // Invalidates pending permission and callbacks as well as active taps.
                    dictation.stop()
                    recorder.systemAudioDisrupted()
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
                ForEach(Array((recorder.hasRecording ? recorder.recordedBars : recorder.samples.map { Optional($0) }).enumerated()), id: \.offset) { _, sample in
                    if let sample {
                        Capsule().fill(Color.nexusAccent)
                            .frame(width: 4, height: CGFloat(max(2, min(52, sample * 220))))
                    } else { Color.clear.frame(width: 4, height: 2) }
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
                Button("取消本次录音") { recorder.cancelTake() }.buttonStyle(.bordered)
            } else if recorder.hasRecording {
                Slider(value: Binding(get: { recorder.previewPosition }, set: { recorder.seekPreview($0) }),
                       in: 0...max(0.001, recorder.elapsed))
                    .accessibilityLabel("原录音试听位置")
                    .accessibilityValue("\(Int(recorder.previewPosition)) 秒，共 \(Int(recorder.elapsed)) 秒")
                Text(String(format: "试听 %.1f / %.1f 秒", recorder.previewPosition, recorder.elapsed))
                    .font(.caption.monospacedDigit())
                Button(recorder.playing ? "暂停试听" : "试听录音") { recorder.preview() }.buttonStyle(.borderedProminent)
                Button("重新录制") { Task { await recorder.start() } }.buttonStyle(.bordered)
                if recorder.transcribing {
                    ProgressView("正在本机转写")
                    Button("停止转写") { recorder.cancelTranscription() }.buttonStyle(.bordered)
                } else {
                    Button("本机转写录音") { Task { await recorder.transcribe() } }.buttonStyle(.bordered)
                }
                if !recorder.recognizedCandidate.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(recorder.transcribing ? "实时转写预览" : "本次识别结果").font(.caption).foregroundStyle(.secondary)
                        Text(recorder.recognizedCandidate)
                        if !recorder.transcribing {
                            Button(recorder.transcript.isEmpty ? "采用本次转写" : "追加到已有文字") {
                                recorder.appendRecognizedCandidate()
                            }.buttonStyle(.bordered)
                        }
                    }
                }
                if !recorder.transcript.isEmpty {
                    TextEditor(text: $recorder.transcript).scrollDismissesKeyboard(.interactively).frame(minHeight: 105).nexusGlass(radius: 18)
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
final class NexusReplyReader: NSObject, ObservableObject {
    static let shared = NexusReplyReader()
    @Published private(set) var activeID: UUID?
    @Published private(set) var paused = false
    weak var host:AppModel?
    private let cloud = VoiceQueue()
    @Published var voiceProblem:String?
    #if os(iOS)
    private var disruptionToken: AnyCancellable?
    #endif
    private let leaseID = UUID()
    private var playGeneration = UUID()
    private var catalogueTask: Task<Void,Never>?
    override private init() {
        super.init()
        #if os(iOS)
        disruptionToken = NexusAudioDisruption.events.sink { [weak self] _ in
            guard let self, self.activeID != nil else { return }
            self.stop()
            self.voiceProblem = "系统音频中断，朗读已停止。需要时请手动重新播放。"
        }
        #endif
    }
    func toggle(_ message: ChatMessage) {
        #if os(iOS)
        guard !LiveCallController.ownsAudio else {
            voiceProblem = "通话中不能启动另一条朗读。请先挂断通话。"
            return
        }
        #endif
        if activeID == message.id {
            if catalogueTask != nil { stop(); return }
            #if os(iOS)
            guard NexusAudioLease.owns(leaseID) else { stop(); voiceProblem = "朗读资源已释放。"; return }
            #endif
            if cloud.playing { paused.toggle(); cloud.pause(paused); return }
            stop(); return
        }
        stop()
        guard NexusPremiumVoiceCatalog.replyReadingAllowed else {
            voiceProblem = "请在语音与朗读设置中开启豆包 3.0；不会使用系统音色。"; return
        }
        guard let host, host.authenticated,!host.locked,let cookie=host.cookie,!cookie.isEmpty else {
            voiceProblem = "请登录并解锁后再朗读。";return
        }
        guard !DuplexText.ttsChunks(message.text).isEmpty else {voiceProblem="这条消息没有可朗读文字。";return}
        let server=host.serverURL
        let generation=playGeneration
        activeID = message.id
        voiceProblem=nil
        // No lease or mic while checking the catalogue; only real playback
        // claims audio. A pending check may be cancelled by tapping again.
        catalogueTask=Task { [weak self, weak host] in
            guard let self, let host else {return}
            defer { if self.playGeneration==generation {self.catalogueTask=nil} }
            do {
                let catalogue=try await host.client.decode(NexusPremiumVoiceCatalog.self,path:"api/nexus/speech")
                guard self.playGeneration==generation,!Task.isCancelled else {return}
                guard host.authenticated,!host.locked,host.serverURL==server,host.cookie==cookie,
                      NexusPremiumVoiceCatalog.replyReadingAllowed else {self.stop();return}
                let preferred=UserDefaults.standard.string(forKey:NexusPremiumVoiceCatalog.preferenceKey)
                guard let selected=catalogue.selection(preferred:preferred) else {
                    self.stop();self.voiceProblem="服务器未提供豆包 3.0 授权音色。";return
                }
                #if os(iOS)
                guard !LiveCallController.ownsAudio,NexusAudioLease.claim(self.leaseID) else {
                    self.stop();self.voiceProblem="其他录音或播放正在使用音频，请先停止。";return
                }
                do {
                    try AVAudioSession.sharedInstance().setCategory(.playback,mode:.spokenAudio,options:[])
                    try AVAudioSession.sharedInstance().setActive(true)
                } catch {
                    self.stop();self.voiceProblem="无法启动朗读音频。";return
                }
                #endif
                self.cloud.explicitSpeaker=selected.voice.id
                self.cloud.requiredResource=selected.resource.id
                self.cloud.voiceContext=generation.uuidString.lowercased()
                self.cloud.fallback=nil
                self.cloud.canPlay={ [weak self, weak host] in
                    guard let self,let host,self.playGeneration==generation,host.authenticated,!host.locked,
                          host.serverURL==server,host.cookie==cookie,NexusPremiumVoiceCatalog.replyReadingAllowed else {return false}
                    #if os(iOS)
                    return NexusAudioLease.owns(self.leaseID)
                    #else
                    return true
                    #endif
                }
                self.cloud.unauthorized={ [weak host] in host?.handleUnauthorized() }
                self.cloud.finished={ [weak self] in
                    guard let self,self.playGeneration==generation else {return}
                    self.activeID=nil;self.paused=false
                    self.voiceProblem=self.cloud.problem
                    self.releaseAudioLease()
                }
                self.cloud.append(message.text,client:host.client)
            } catch {
                guard self.playGeneration==generation,!Task.isCancelled else {return}
                self.stop();self.voiceProblem="无法读取豆包语音配置，请稍后重试。"
                if let error=error as? APIError,error.statusCode==401 {host.handleUnauthorized()}
            }
        }
    }
    private func releaseAudioLease() {
        #if os(iOS)
        NexusAudioLease.release(leaseID)
        #endif
    }
    func stop() {
        playGeneration=UUID()
        catalogueTask?.cancel();catalogueTask=nil
        activeID=nil;paused=false
        cloud.unauthorized=nil;cloud.finished=nil;cloud.canPlay=nil
        cloud.stop()
        releaseAudioLease()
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
