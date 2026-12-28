import SwiftUI
import AVFoundation


/// One catalogue for settings, calls and message reading. A configured key alone
/// is not proof of premium TTS; require an advertised model and an authorized voice.
struct NexusPremiumVoiceCatalog: Decodable {
    struct Voice: Decodable, Identifiable, Equatable { let id: String; let name: String }
    struct Resource: Decodable, Identifiable, Equatable {
        let id: String; let name: String; let speaker: String; let voices: [Voice]
    }
    let configured: Bool
    let premium_call_ready: Bool?
    let provider: String?
    let resources: [Resource]?
    static let modelIDs = ["seed-tts-3.0", "doubao-seed-tts-3.0"]
    static let preferenceKey = "nexus.premium.voice.choice"
    static var replyReadingAllowed: Bool {
        UserDefaults.standard.object(forKey: "useDoubaoVoice") as? Bool ?? true
    }
    var premium: [Resource] {
        guard provider == "doubao", configured || premium_call_ready == true else { return [] }
        return (resources ?? []).filter { Self.modelIDs.contains($0.id) && !$0.voices.isEmpty }
    }
    func selection(preferred: String?) -> (resource: Resource, voice: Voice)? {
        if let preferred, let resource = premium.first(where: { $0.voices.contains(where: { $0.id == preferred }) }),
           let voice = resource.voices.first(where: { $0.id == preferred }) { return (resource, voice) }
        guard let resource = premium.first,
              let voice = resource.voices.first(where: { $0.id == resource.speaker }) ?? resource.voices.first else { return nil }
        return (resource, voice)
    }
}


enum NexusSpeechFailure: Error, Equatable {
    case login, forbidden, route, providerAuth, providerVoice, providerModel, credits, rate, request
    case network, timeout, upstream, incomplete, invalidAudio, receiptMismatch, playback, unknown
    var message: String {
        switch self {
        case .login: return "登录已失效，已停止朗读。"
        case .forbidden: return "服务器拒绝语音请求，需要管理员检查。"
        case .route: return "服务器语音授权已变化，正在核对原音色。"
        case .providerAuth: return "豆包语音授权校验失败，需要服务器处理。"
        case .providerVoice: return "豆包拒绝当前音色的授权，需要服务器处理。"
        case .providerModel: return "豆包拒绝当前语音模型的授权，需要服务器处理。"
        case .credits: return "豆包语音额度不足，需要服务器处理。"
        case .rate: return "语音服务暂时繁忙，未重复请求。"
        case .request: return "豆包拒绝合成请求，需检查服务端协议。"
        case .network: return "语音连接中断，未重复请求。"
        case .timeout: return "语音请求超时，未重复请求。"
        case .upstream: return "豆包语音服务暂不可用，未重复请求。"
        case .incomplete: return "服务器未返回完整音频，未重复请求。"
        case .invalidAudio: return "返回的音频无法解码，未重复合成。"
        case .receiptMismatch: return "服务器的音色回执不匹配，已停止播放。"
        case .playback: return "本机音频设备无法播放，未重复合成。"
        case .unknown: return "语音未能完成，原回复文字仍在。"
        }
    }
    var allowsNewTurnAfterCatalogue: Bool {
        [Self.network,.timeout,.rate].contains(self)
    }
    static func classify(_ error: Error) -> Self {
        if let failure=error as? Self { return failure }
        if let api=error as? APIError {
            switch api {
            case .http(let status,let detail):
                if status==401 {return .login}
                // Fixed local gateway messages only; never branch on arbitrary provider prose.
                switch detail {
                case "当前豆包语音模型或音色未获授权","所选音色未在当前语音资源中授权": return .route
                case "服务器尚未接通豆包语音授权","尚未配置豆包语音合成授权","豆包语音授权校验失败": return .providerAuth
                case "豆包拒绝当前音色授权": return .providerVoice
                case "豆包拒绝当前语音模型授权": return .providerModel
                case "豆包语音额度不足": return .credits
                case "豆包语音服务暂时限流","朗读过于频繁，稍后再试": return .rate
                case "豆包拒绝语音请求参数": return .request
                case "豆包语音服务响应超时": return .timeout
                case "豆包未返回完整音频": return .incomplete
                default:
                    switch status {
                    case 400: return .request
                    case 402: return .credits
                    case 403: return .forbidden
                    case 409: return .route
                    case 429: return .rate
                    case 504: return .timeout
                    case 500...599: return .upstream
                    default: return .unknown
                    }
                }
            case .noCredential: return .login
            case .invalidResponse,.decoding: return .incomplete
            }
        }
        if let url=error as? URLError {return url.code == .timedOut ? .timeout : .network}
        return .unknown
    }
}

@MainActor final class VoiceQueue: ObservableObject {
    @Published var problem: String?
    @Published private(set) var failure: NexusSpeechFailure?
    @Published private(set) var unplayedText = ""
    var failureObserved: ((NexusSpeechFailure) -> Void)?
    @Published private(set) var automaticFallback=false
    var problemNeedsAttention:Bool { problem?.isEmpty == false && !automaticFallback }
    @Published private(set) var usage = VoiceSynthesisUsage()
    private var queue = [String]()
    private var player: AVAudioPlayer?
    private var worker: Task<Void, Never>?
    private var epoch = UUID()
    private var paused = false
    // Only resume a player this control actually paused. A decoded-but-not-
    // started or naturally finished segment must never be restarted here.
    private var pausedPlayer: AVAudioPlayer?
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
    /// The speech endpoint supplies audio, not aligned words. Expose only
    /// what the decoder/player actually knows; never infer spoken text.
    var playbackClock: (elapsed: Int, duration: Int)? {
        guard let player, !paused, player.isPlaying, !audibleText.isEmpty,
              player.currentTime.isFinite, player.duration.isFinite, player.duration > 0,
              player.duration <= 86_400 else { return nil }
        let total = Int(ceil(player.duration))
        let elapsed = Int(floor(max(0, min(Double(total), player.currentTime))))
        return (elapsed, total)
    }

    var playbackBegan: (() -> Void)?
    var finished: (() -> Void)?
    /// Optional local synthesis for the unplayed portion when the remote TTS
    /// fails. The normal message reader may choose to show the failure instead.
    var fallback: ((String) -> Void)?
    var unauthorized: (() -> Void)?
    var canPlay: (() -> Bool)?
    // Immutable for a started turn, selected explicitly by its owning call.
    var explicitSpeaker:String?
    // Non-nil for every premium request; a changed/old server must fail closed.
    var requiredResource:String?
    var voiceContext:String?
    struct VerifiedVoice:Equatable {let model:String;let speaker:String}
    @Published private(set) var verifiedVoice:VerifiedVoice?

    func append(_ text: String, client: APIClient) {
        let chunks = DuplexText.ttsChunks(text)
        guard !chunks.isEmpty, canPlay?() != false else { return }
        if failed {
            if let fallback, explicitSpeaker == nil, requiredResource == nil { chunks.forEach { fallback($0) } }
            else { retainUnplayed(chunks) }
            return
        }
        queue.append(contentsOf: chunks)
        guard worker == nil else { return }
        let token = epoch
        problem = nil;failure=nil;unplayedText=""
        automaticFallback=false
        worker = Task { await run(client: client, token: token) }
    }

    private func prepareNext(client: APIClient) {
        guard !paused, prefetch == nil, !queue.isEmpty, canPlay?() != false else { return }
        let value = queue.removeFirst()
        let boundResource=requiredResource,boundSpeaker=explicitSpeaker,boundContext=voiceContext
        let task = Task<Data, Error> {
            try Task.checkCancellation()
            guard self.canPlay?() != false else { throw CancellationError() }
            var speechRequest=["text":value]
            if let speaker=boundSpeaker {speechRequest["speaker"]=speaker}
            if let resource=boundResource {
                guard boundSpeaker != nil else {throw NexusSpeechFailure.route}
                speechRequest["resource"]=resource
                if let context=boundContext {speechRequest["voice_context"]=context}
            }
            let body = try JSONEncoder().encode(speechRequest)
            // Unicode scalar count matches this server's Python len(text)
            // better than Swift grapheme count. This is observed client-side
            // request input, not guaranteed billed characters.
            self.usage.attempted(value.unicodeScalars.count)
            let (data, response) = try await client.raw("api/nexus/speech", method: "POST", body: body, timeout: 22)
            guard response.statusCode == 200, !data.isEmpty, data.count <= 6_000_000,
                  response.mimeType?.lowercased().hasPrefix("audio/") == true else {
                throw NexusSpeechFailure.invalidAudio
            }
            if let model=boundResource {
                guard response.value(forHTTPHeaderField:"X-Nexus-Voice-Provider")=="doubao",
                      response.value(forHTTPHeaderField:"X-Nexus-Voice-Model")==model,
                      response.value(forHTTPHeaderField:"X-Nexus-Voice")==boundSpeaker,
                      self.requiredResource==model,self.explicitSpeaker==boundSpeaker else {
                    throw NexusSpeechFailure.receiptMismatch
                }
            }
            // HTTP/MIME alone does not prove the body contains playable audio.
            try Task.checkCancellation()
            return data
        }
        prefetch = PendingAudio(text: value, task: task)
    }

    private func waitForPlaybackPermission(token: UUID) async throws -> Bool {
        while epoch == token {
            try Task.checkCancellation()
            guard canPlay?() != false else { endWorker(); return false }
            if !paused { return true }
            try await Task.sleep(nanoseconds: 60_000_000)
        }
        return false
    }

    private func run(client: APIClient, token: UUID) async {
        var unplayed = ""
        defer {
            if token == epoch {
                fetching = nil
                prefetch = nil
                pausedPlayer = nil
                player = nil
                audibleText = ""
                audioLevel = 0
                worker = nil
                finished?()
            }
        }
        do {
            while token == epoch {
                guard canPlay?() != false else { endWorker(); return }
                try Task.checkCancellation()
                guard try await waitForPlaybackPermission(token: token) else { return }
                prepareNext(client: client)
                guard let job = prefetch else { break }
                prefetch = nil
                unplayed = job.text
                fetching = job.task
                let data = try await job.task.value
                try Task.checkCancellation()
                guard epoch == token else { return }
                guard canPlay?() != false else { endWorker(); return }
                fetching = nil
                let audio: AVAudioPlayer
                do {audio = try AVAudioPlayer(data: data)} catch {throw NexusSpeechFailure.invalidAudio}
                guard audio.duration.isFinite, audio.duration > 0, audio.prepareToPlay() else {
                    throw NexusSpeechFailure.invalidAudio
                }
                usage.completed(job.text.unicodeScalars.count)
                audio.isMeteringEnabled = true
                player = audio
                guard try await waitForPlaybackPermission(token: token) else { return }
                guard canPlay?() != false else { endWorker(); return }
                guard audio.play() else { throw NexusSpeechFailure.playback }
                if let model=requiredResource,let speaker=explicitSpeaker {verifiedVoice = .init(model:model,speaker:speaker)}
                audibleText = job.text
                playbackBegan?()
                unplayed = "" // never replay a segment once playback started
                // Only one extra chunk is prepared while audio is playing.
                // This keeps playback smooth without synthesizing unbounded
                // future text the user may cancel.
                while audio.isPlaying || paused {
                    guard canPlay?() != false else { endWorker(); return }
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
            retainUnplayed(outstanding)
            let kind=NexusSpeechFailure.classify(error)
            failure=kind;problem=kind.message
            if kind == .login { unauthorized?();return }
            guard canPlay?() != false else { return }
            if let fallback, explicitSpeaker == nil, requiredResource == nil {
                automaticFallback=true
                problem = "豆包语音暂不可用，已切换本机朗读。"
                outstanding.filter { !$0.isEmpty }.forEach { fallback($0) }
            } else {
                failureObserved?(kind)
            }
        }
    }

    private func retainUnplayed(_ chunks: [String]) {
        // In-memory only, bounded and never automatically submitted again.
        let text=chunks.filter{!$0.isEmpty}.joined(separator:"\n")
        if !text.isEmpty {unplayedText=String((unplayedText+"\n"+text).suffix(16000))}
    }

    func pause(_ on: Bool) {
        guard canPlay?() != false else { endWorker(); return }
        guard paused != on else { return }
        paused = on
        if on {
            if let audio = player, audio.isPlaying {
                pausedPlayer = audio
                audio.pause()
                audioLevel = 0
            }
        } else if let audio = pausedPlayer {
            pausedPlayer = nil
            if player === audio && !audio.play() {
                failure = .playback;problem = NexusSpeechFailure.playback.message
                failureObserved?(.playback)
                endWorker(retainingProblem: true)
            }
        }
    }

    private func endWorker(retainingProblem: Bool = false) {
        let notify = worker != nil
        stop(retainingProblem: retainingProblem)
        if notify { finished?() }
    }

    func stop() { stop(retainingProblem: false) }

    private func stop(retainingProblem: Bool) {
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
        pausedPlayer = nil
        paused = false
        failed = false
        if !retainingProblem { problem = nil;automaticFallback=false;verifiedVoice=nil;failure=nil;unplayedText="" }
    }
}

/// Local, on-device synthesis preferences apply to explicit local auditions only.
/// Cloud voice selection stays under its existing server
/// authorization rather than exposing provider credentials in the app.
enum NexusLocalSpeech {
    static func utterance(_ text: String, persona: Persona? = nil) -> AVSpeechUtterance {
        let value = AVSpeechUtterance(string: text)
        let preferences = UserDefaults.standard
        let local = persona?.normalized
        let role = local?.hasLocalSpeechProfile == true
        let globalID = preferences.string(forKey: "nexus.voice.local.id")
        let chosenID = role ? local?.localVoiceID : globalID
        if let id = chosenID, !id.isEmpty, let voice = AVSpeechSynthesisVoice(identifier: id) {
            value.voice = voice
        } else if role, chosenID != nil, let id = globalID, !id.isEmpty, let fallback = AVSpeechSynthesisVoice(identifier: id) {
            value.voice = fallback
        } else if text.unicodeScalars.contains(where: { (0x4e00...0x9fff).contains($0.value) }) {
            value.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        }
        let savedRate = local?.localRate ?? (preferences.object(forKey: "nexus.voice.local.rate") as? Double) ?? Double(AVSpeechUtteranceDefaultSpeechRate)
        let savedPitch = local?.localPitch ?? (preferences.object(forKey: "nexus.voice.local.pitch") as? Double) ?? 1.0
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
    func play(_ text: String, persona: Persona? = nil) {
        let utterance = NexusLocalSpeech.utterance(text, persona: persona)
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

/// Edits the avatar editor's draft, not the active profile or a server account.
/// Its enclosing Save/Undo/Cancel actions also control these local settings.
struct PersonaNativeVoiceSection: View {
    let profile: Persona
    let onChange: (Persona) -> Void
    init(profile: Persona, onChange: @escaping (Persona) -> Void) {
        self.profile = profile
        self.onChange = onChange
    }
    @Environment(\.scenePhase) private var phase
    @StateObject private var preview = VoicePreviewPlayback()
    @State private var note = ""
    @AppStorage("nexus.voice.local.id") private var globalID = ""
    @AppStorage("nexus.voice.local.rate") private var globalRate = Double(AVSpeechUtteranceDefaultSpeechRate)
    @AppStorage("nexus.voice.local.pitch") private var globalPitch = 1.0
    private var choices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.hasPrefix("zh") || $0.identifier == profile.localVoiceID || $0.identifier == globalID
        }.sorted { ($0.language + $0.name) < ($1.language + $1.name) }
    }
    private func edit(_ modify: (inout Persona) -> Void) {
        var next = profile
        modify(&next)
        onChange(next.normalized)
    }
    var body: some View {
        Section("角色的本机声音") {
            Toggle("使用这个形象自己的音色", isOn: Binding(get: { profile.hasLocalSpeechProfile }, set: { yes in
                preview.stop()
                edit { p in
                    p.localVoiceID = yes && !globalID.isEmpty ? globalID : nil
                    p.localRate = yes ? globalRate : nil
                    p.localPitch = yes ? globalPitch : nil
                }
            }))
            if profile.hasLocalSpeechProfile {
                Picker("本机音色", selection: Binding(get: { profile.localVoiceID ?? "" }, set: { id in edit { $0.localVoiceID = id.isEmpty ? nil : id } })) {
                    Text("系统自动选择").tag("")
                    if let id = profile.localVoiceID, !choices.contains(where: { $0.identifier == id }) {
                        Text("原音色在本机不可用").tag(id)
                    }
                    ForEach(choices, id: \.identifier) { v in Text(v.name + " · " + v.language).tag(v.identifier) }
                }
                Text("角色语速")
                Slider(value: Binding(get: { profile.localRate ?? globalRate }, set: { rate in edit { $0.localRate = rate } }),
                    in: Double(AVSpeechUtteranceMinimumSpeechRate)...Double(AVSpeechUtteranceMaximumSpeechRate))
                Text("角色语调")
                Slider(value: Binding(get: { profile.localPitch ?? globalPitch }, set: { pitch in edit { $0.localPitch = pitch } }), in: 0.5...2.0)
            }
            Button("试听这个形象（仅本机）") {
                guard phase == .active else { return }
                #if os(iOS)
                guard !LiveCallController.ownsAudio else { note = "通话进行中，请先挂断再试听。"; return }
                #endif
                preview.stop()
                guard preview.begin() else { note = "其他音频正在使用；没有打断当前播放。"; return }
                note = ""
                preview.play("你好，我是" + profile.name + "。", persona: profile)
            }
            if !note.isEmpty { Text(note).font(.caption) }
            Text("仅用于此处主动试听；通话和普通回复朗读不会使用系统音色。声音偏好只留在本机，不随 JSON 或服务器同步，不开启云语音。")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .onChange(of: phase) { p in if p != .active { preview.stop() } }
        .onDisappear { preview.stop() }
    }
}

struct VoicePreferences:View {
    @ObservedObject var model:AppModel
    @AppStorage("useDoubaoVoice") var enabled = true
    @State var note = ""
    @State private var verifiedPreview: PreviewBinding?
    @State private var premiumCatalog: NexusPremiumVoiceCatalog?
    @AppStorage(NexusPremiumVoiceCatalog.preferenceKey) private var preferredVoice = ""
    @State private var showLocalAudition = false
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
    /// In-memory identity only; neither the login cookie nor a fingerprint is persisted.
    private struct PreviewBinding: Equatable {
        let server: String
        let cookie: String
    }
    private var currentBinding: PreviewBinding? {
        guard scenePhase == .active, model.authenticated, !model.locked, let cookie = model.cookie, !cookie.isEmpty else { return nil }
        return PreviewBinding(server: model.serverURL, cookie: cookie)
    }
    private var canPreviewCloud: Bool {
        enabled && currentBinding != nil && currentBinding == verifiedPreview && premiumCatalog?.selection(preferred: preferredVoice) != nil
    }
    var body:some View {
        Form {
            Section("回复朗读和通话") {
                Toggle("豆包语音合成 3.0 · 回复朗读",isOn:$enabled)
                Text("开启后只把待朗读的文字交给豆包合成，按字符计费。麦克风在本机识别，对话继续使用你选择的文字模型。关闭仅停用消息朗读。主动拨打通话使用已授权的豆包音色，不会退回系统音色。").font(.footnote).foregroundStyle(.secondary)
                Text(note).font(.callout)
                if let resource = premiumCatalog?.selection(preferred: preferredVoice)?.resource {
                    Picker("音色", selection: $preferredVoice) {
                        ForEach(resource.voices) { voice in Text(voice.name).tag(voice.id) }
                    }
                    .onChange(of: preferredVoice) { _ in voice.stop(); localPreview.stop() }
                }
                if voice.verifiedVoice != nil { Label("已播放所选豆包音色", systemImage: "checkmark.circle").foregroundStyle(.green) }
                if let problem = voice.problem { Text(problem).foregroundStyle(.red) }
                Button("试听已配置的云端音色（按字符计费）") {
                    guard canPreviewCloud, let binding = currentBinding, let selected = premiumCatalog?.selection(preferred: preferredVoice) else { note = "请先开启云朗读并核对当前服务器的配置。"; return }
                    #if os(iOS)
                    guard !LiveCallController.ownsAudio else { note = "通话中不能单独试听；请先挂断。"; return }
                    #endif
                    voice.stop()
                    localPreview.stop()
                    guard localPreview.begin() else { note = "其他音频正在使用，无法试听。"; return }
                    voice.canPlay = { [weak owner = localPreview, weak host = model] in
                        guard let host else { return false }
                        return owner?.owns() == true && host.authenticated && !host.locked &&
                            host.serverURL == binding.server && host.cookie == binding.cookie &&
                            NexusPremiumVoiceCatalog.replyReadingAllowed
                    }
                    voice.finished = { [weak owner = localPreview] in owner?.release() }
                    voice.unauthorized = { [weak host = model] in host?.handleUnauthorized() }
                    voice.explicitSpeaker = selected.voice.id
                    voice.requiredResource = selected.resource.id
                    voice.voiceContext = UUID().uuidString.lowercased()
                    voice.append("你好，我是天枢。",client:model.client)
                }.disabled(!canPreviewCloud)
            }
            Section {
                DisclosureGroup("高级 · 本机音色试听（不用于通话或回复）", isExpanded: $showLocalAudition) {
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
                Text("这里仅用于主动试听，不应用到通话或回复朗读。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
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
        .onChange(of: enabled) { allowed in
            if !allowed && voice.playing { voice.stop(); localPreview.release() }
        }
        .task(id: currentBinding) {
            verifiedPreview = nil
            premiumCatalog = nil
            if voice.playing { voice.stop(); localPreview.release() }
            guard let binding = currentBinding else { note = "前台解锁并登录后可核验云语音配置。"; return }
            note = "正在核验当前服务器的语音配置…"
            do {
                let config = try await model.client.decode(NexusPremiumVoiceCatalog.self,path:"api/nexus/speech")
                guard !Task.isCancelled, binding == currentBinding else { return }
                premiumCatalog = config
                if let selected = config.selection(preferred: preferredVoice) {
                    preferredVoice = selected.voice.id
                    verifiedPreview = binding
                    note = "豆包 3.0 · 可试听授权音色，尚未播放"
                } else { note = "服务器尚未提供豆包 3.0 与授权音色。" }
            } catch {
                guard !Task.isCancelled, binding == currentBinding else { return }
                note = "无法读取语音配置，请核对服务端版本和连接。"
            }
        }
    }
}
