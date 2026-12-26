import SwiftUI
import AVFoundation

@MainActor final class VoiceQueue: ObservableObject {
    @Published var problem: String?
    @Published private(set) var usage = VoiceSynthesisUsage()
    private var queue = [String]()
    private var player: AVAudioPlayer?
    private var worker: Task<Void, Never>?
    private var epoch = UUID()
    private var paused = false
    private var failed = false
    private struct PendingAudio {
        let text: String
        let task: Task<Data, Error>
    }
    private var prefetch: PendingAudio?
    private var fetching: Task<Data, Error>?
    var playing: Bool { worker != nil }
    private(set) var audibleText = ""
    private(set) var audioLevel = 0.0
    var finished: (() -> Void)?
    /// Optional local synthesis for the unplayed portion when the remote TTS
    /// fails. The normal message reader may choose to show the failure instead.
    var fallback: ((String) -> Void)?
    var unauthorized: (() -> Void)?
    var canPlay: (() -> Bool)?

    func append(_ text: String, client: APIClient) {
        let chunks = DuplexText.ttsChunks(text)
        guard !chunks.isEmpty, canPlay?() != false else { return }
        if failed {
            if let fallback { chunks.forEach { fallback($0) } }
            else { finished?() }
            return
        }
        queue.append(contentsOf: chunks)
        guard worker == nil else { return }
        let token = epoch
        problem = nil
        worker = Task { await run(client: client, token: token) }
    }

    private func prepareNext(client: APIClient) {
        guard !paused, prefetch == nil, !queue.isEmpty, canPlay?() != false else { return }
        let value = queue.removeFirst()
        let task = Task<Data, Error> {
            try Task.checkCancellation()
            guard self.canPlay?() != false else { throw CancellationError() }
            let body = try JSONEncoder().encode(["text": value])
            // Unicode scalar count matches this server's Python len(text)
            // better than Swift grapheme count. This is observed client-side
            // request input, not guaranteed billed characters.
            self.usage.attempted(value.unicodeScalars.count)
            let (data, response) = try await client.raw("api/nexus/speech", method: "POST", body: body, timeout: 22)
            guard response.statusCode == 200, !data.isEmpty, data.count <= 6_000_000,
                  response.mimeType?.lowercased().hasPrefix("audio/") == true else {
                throw URLError(.cannotDecodeContentData)
            }
            self.usage.completed(value.unicodeScalars.count)
            try Task.checkCancellation()
            return data
        }
        prefetch = PendingAudio(text: value, task: task)
    }

    private func run(client: APIClient, token: UUID) async {
        var unplayed = ""
        defer {
            if token == epoch {
                fetching = nil
                prefetch = nil
                player = nil
                audibleText = ""
                audioLevel = 0
                worker = nil
                finished?()
            }
        }
        do {
            while token == epoch {
                guard canPlay?() != false else { stop(); return }
                try Task.checkCancellation()
                while paused { try await Task.sleep(nanoseconds: 60_000_000) }
                prepareNext(client: client)
                guard let job = prefetch else { break }
                prefetch = nil
                unplayed = job.text
                fetching = job.task
                let data = try await job.task.value
                try Task.checkCancellation()
                guard epoch == token else { return }
                guard canPlay?() != false else { stop(); return }
                fetching = nil
                let audio = try AVAudioPlayer(data: data)
                audio.isMeteringEnabled = true
                player = audio
                while paused { try await Task.sleep(nanoseconds: 60_000_000) }
                guard canPlay?() != false else { stop(); return }
                guard audio.play() else { throw URLError(.cannotDecodeContentData) }
                audibleText = job.text
                unplayed = "" // never replay a segment once playback started
                // Only one extra chunk is prepared while audio is playing.
                // This keeps playback smooth without synthesizing unbounded
                // future text the user may cancel.
                while audio.isPlaying || paused {
                    guard canPlay?() != false else { stop(); return }
                    audio.updateMeters()
                    audioLevel = paused ? 0 : pow(10.0, Double(audio.averagePower(forChannel: 0)) / 20.0)
                    prepareNext(client: client)
                    try await Task.sleep(nanoseconds: 35_000_000)
                    guard token == epoch else { return }
                }
                audibleText = ""
                audioLevel = 0
                player = nil
            }
        } catch {
            guard token == epoch, !Task.isCancelled else { return }
            let outstanding = [unplayed, prefetch?.text ?? ""] + queue
            prefetch?.task.cancel()
            prefetch = nil
            queue.removeAll()
            fetching?.cancel()
            fetching = nil
            player?.stop()
            audibleText = ""
            audioLevel = 0
            failed = true
            if let error = error as? APIError, error.statusCode == 401 {
                problem = "登录已失效，已停止朗读。"
                unauthorized?()
                return
            }
            guard canPlay?() != false else { return }
            if let fallback {
                problem = "豆包语音暂不可用，已切换本机朗读。"
                outstanding.filter { !$0.isEmpty }.forEach { fallback($0) }
            } else {
                problem = "豆包朗读失败，请在设置里检查语音服务。"
            }
        }
    }

    func pause(_ on: Bool) {
        guard canPlay?() != false else { stop(); return }
        paused = on
        if on { player?.pause() } else { player?.play() }
    }

    func stop() {
        epoch = UUID()
        worker?.cancel()
        fetching?.cancel()
        prefetch?.task.cancel()
        worker = nil
        fetching = nil
        prefetch = nil
        queue.removeAll()
        player?.stop()
        player = nil
        audibleText = ""
        audioLevel = 0
        paused = false
        failed = false
        problem = nil
    }
}

/// Local, on-device synthesis preferences apply to message reading and
/// fallback in calls. Cloud voice selection stays under its existing server
/// authorization rather than exposing provider credentials in the app.
enum NexusLocalSpeech {
    static func utterance(_ text: String) -> AVSpeechUtterance {
        let value = AVSpeechUtterance(string: text)
        let preferences = UserDefaults.standard
        if let identifier = preferences.string(forKey: "nexus.voice.local.id"),
           !identifier.isEmpty, let voice = AVSpeechSynthesisVoice(identifier: identifier) {
            value.voice = voice
        } else if text.unicodeScalars.contains(where: { (0x4e00...0x9fff).contains($0.value) }) {
            value.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        }
        let savedRate = preferences.object(forKey: "nexus.voice.local.rate") as? Double ?? Double(AVSpeechUtteranceDefaultSpeechRate)
        let savedPitch = preferences.object(forKey: "nexus.voice.local.pitch") as? Double ?? 1.0
        value.rate = Float(min(Double(AVSpeechUtteranceMaximumSpeechRate), max(Double(AVSpeechUtteranceMinimumSpeechRate), savedRate)))
        value.pitchMultiplier = Float(min(2.0, max(0.5, savedPitch)))
        return value
    }
}

/// Settings audition owns a distinct lease until actual playback ends.
/// Stale delegate callbacks cannot deactivate another audio owner.
@MainActor private final class VoicePreviewPlayback: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private let lease = UUID()
    private var current: AVSpeechUtterance?
    override init() { super.init(); synth.delegate = self }
    func begin() -> Bool {
        #if os(iOS)
        guard NexusAudioLease.claim(lease) else { return false }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { release(); return false }
        #endif
        return true
    }
    func owns() -> Bool {
        #if os(iOS)
        return NexusAudioLease.owns(lease)
        #else
        return true
        #endif
    }
    func play(_ text: String) {
        let utterance = NexusLocalSpeech.utterance(text)
        current = utterance
        synth.speak(utterance)
    }
    func release() {
        #if os(iOS)
        NexusAudioLease.release(lease)
        #endif
    }
    func stop() {
        current = nil
        synth.stopSpeaking(at: .immediate)
        release()
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { finish(utterance) }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { finish(utterance) }
    nonisolated private func finish(_ utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, self.current === utterance else { return }
            self.current = nil
            self.release()
        }
    }
}

struct VoicePreferences:View {
    @ObservedObject var model:AppModel
    @AppStorage("useDoubaoVoice") var enabled = false
    @State var note = ""
    @StateObject var voice = VoiceQueue()
    @AppStorage("nexus.voice.local.id") private var localVoice = ""
    @AppStorage("nexus.voice.local.rate") private var localRate = Double(AVSpeechUtteranceDefaultSpeechRate)
    @AppStorage("nexus.voice.local.pitch") private var localPitch = 1.0
    @StateObject private var localPreview = VoicePreviewPlayback()
    @Environment(\.scenePhase) private var scenePhase
    private var availableVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("zh") || $0.identifier == localVoice }
            .sorted { ($0.language + $0.name) < ($1.language + $1.name) }
    }
    struct Config:Decodable { let configured:Bool; let speaker:String }
    var body:some View {
        Form {
            Section("回复朗读和通话") {
                Toggle("豆包语音合成 · 1.0 字符版",isOn:$enabled)
                Text("开启后只把待朗读的文字交给豆包合成，按字符计费。麦克风在本机识别，对话继续使用你选择的文字模型。关闭后使用系统朗读。").font(.footnote).foregroundStyle(.secondary)
                Text(note).font(.callout)
                if let problem = voice.problem { Text(problem).foregroundStyle(.red) }
                Button("试听豆包女声") {
                    #if os(iOS)
                    guard !LiveCallController.ownsAudio else { note = "通话中不能单独试听；请先挂断。"; return }
                    #endif
                    voice.stop()
                    localPreview.stop()
                    guard localPreview.begin() else { note = "其他音频正在使用，无法试听。"; return }
                    voice.canPlay = { [weak owner = localPreview] in owner?.owns() == true }
                    voice.finished = { [weak owner = localPreview] in owner?.release() }
                    voice.unauthorized = { [weak host = model] in host?.handleUnauthorized() }
                    voice.append("你好，我是天枢。现在可以边听边聊了。",client:model.client)
                }
            }
            Section("系统本机朗读") {
                Picker("音色", selection: $localVoice) {
                    Text("系统自动").tag("")
                    ForEach(availableVoices, id: \.identifier) { voice in
                        Text(voice.name + " · " + voice.language).tag(voice.identifier)
                    }
                }
                Text("语速")
                Slider(value: $localRate, in: Double(AVSpeechUtteranceMinimumSpeechRate)...Double(AVSpeechUtteranceMaximumSpeechRate))
                Text("语调")
                Slider(value: $localPitch, in: 0.5...2.0)
                Button("试听本机音色") {
                    #if os(iOS)
                    guard !LiveCallController.ownsAudio else { note = "通话中不能单独试听；请先挂断。"; return }
                    #endif
                    voice.stop()
                    localPreview.stop()
                    guard localPreview.begin() else { note = "其他音频正在使用，无法试听。"; return }
                    localPreview.play("你好，我是天枢。可以选择你喜欢的本机声音。")
                }
                Text("这里的音色、语速和语调用于系统朗读；豆包云音色由已授权服务器配置。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.navigationTitle("语音与朗读").onDisappear {
            voice.stop()
            localPreview.stop()
            voice.canPlay = nil
            voice.finished = nil
            voice.unauthorized = nil
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background { voice.stop(); localPreview.stop() }
        }
        .onChange(of: model.authenticated) { authenticated in
            if !authenticated { voice.stop(); localPreview.stop() }
        }
        .onChange(of: model.locked) { locked in
            if locked { voice.stop(); localPreview.stop() }
        }
        .task {
            do {
                let config = try await model.client.decode(Config.self,path:"api/nexus/speech")
                note = config.configured ? "服务器已配置 · "+config.speaker : "服务端尚未配置豆包语音密钥"
            } catch { note = "无法读取语音配置，请核对服务端版本和连接。" }
        }
    }
}
