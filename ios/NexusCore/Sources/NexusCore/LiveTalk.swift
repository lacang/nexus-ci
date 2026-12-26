#if os(iOS)
import SwiftUI
import AVFoundation
import Combine

struct LiveTalk: View {
    @ObservedObject var model: AppModel
    @ObservedObject var q: QuickStore
    let mode: String
    let provider: String
    init(model: AppModel, mode: String = "dot", provider: String = "") {
        self.model = model; self.q = model.quickStore; self.mode = mode; self.provider = provider
    }
    private var streaming: Bool {
        if mode == "quick" { return q.busy }
        if mode == "provider" { return model.providerStreaming[provider] == true }
        return model.dotStreaming || model.dotPreparing
    }
    private var output: String {
        if mode == "quick" { return q.pending }
        if mode == "provider" { return model.providerPendingText[provider] ?? "" }
        return model.dotPendingText
    }
    private var problem: String? {
        if mode == "quick" { return q.error }
        if mode == "provider" { return model.providerError }
        return model.dotError
    }
    private var rows: [ChatMessage] {
        if mode == "quick" { return q.current.rows }
        if mode == "provider" { return model.providerMessages[provider] ?? [] }
        return model.dotMessages
    }
    private var phase: String {
        if let issue = input.problem { return issue }
        if cancelPending { return "正在停止上一轮 · " + (paused ? "麦克风已关闭" : "仍可说话") }
        if heldForStop { return "等待服务器确认停止 · 语音已保留" }
        if speaking { return paused ? "讲解中 · 麦克风已关闭" : "讲解中 · 可以插话" }
        if dispatching || streaming { return paused ? "正在思考 · 麦克风已关闭" : "正在思考 · 可以插话" }
        if speaker.playing || cloud.playing { return "准备朗读" }
        if paused { return "麦克风已关闭" }
        return input.active ? "在听" : "准备麦克风"
    }
    private var avatarMood: DotMood {
        if speaking { return .speaking }
        if cancelPending || heldForStop { return .thinking }
        if let issue = input.problem, !issue.isEmpty { return .error }
        if dispatching || streaming {
            let state = mode == "quick" ? q.status :
                (mode == "provider" ? model.providerPendingStatus[provider] : model.dotPendingStatus)
            return DotMood.resolve(active: true, status: state)
        }
        if speaker.playing || cloud.playing { return .thinking }
        if input.active && !paused { return .listening }
        if let problem, !problem.isEmpty { return .error }
        return .idle
    }
    private var avatarScale: CGFloat {
        let amplitude = speaking ? playbackMeter : (input.active && !paused ? microphoneMeter : 0)
        let reduced = reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled
        return CGFloat(DuplexMeter.avatarScale(level: amplitude, reduceMotion: reduced))
    }

    @StateObject private var cloud = VoiceQueue()
    @AppStorage("useDoubaoVoice") private var useCloud = false
    @StateObject private var input = NexusDictation()
    @StateObject private var speaker = DuplexLocalSpeaker()
    @State private var capture = DuplexCaptureBuffer()
    @State private var enqueued = ""
    @State private var paused = false
    @State private var audioSuspended = false
    @State private var reply = ""
    @State private var queuedPhrase = ""
    @State private var queuedManually = false
    @State private var typedDraft = ""
    @State private var active = true
    @State private var dispatching = false
    @State private var cancelPending = false
    @State private var heldForStop = false
    @State private var pendingDotStop: (sid: String, request: UUID)?
    @State private var verificationTask: Task<Void, Never>?
    @State private var failedPhrase = ""
    @State private var turn = UUID()
    @State private var requestTask: Task<Void, Never>?
    @State private var endpointTask: Task<Void, Never>?
    @State private var cancellationTask: Task<Void, Never>?
    @State private var bargedThisCapture = false
    @State private var speaking = false
    @State private var notice: String?
    @State private var route = NexusDuplexRoute.automatic
    @State private var microphoneMeter = 0.0
    @State private var playbackMeter = 0.0
    @State private var currentRoute = ""
    @AppStorage("dot.face") private var storedPersona = Data()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene

    var body: some View {
        VStack(spacing: 24) {
            Text(mode == "dot" ? "Dot" : (mode == "quick" ? shortModel(q.model) : model.providerName(provider)))
                .font(.title2.bold())
            Spacer()
            DotFace(active: streaming || speaking || !capture.phrase.isEmpty, mood: avatarMood)
                .frame(maxHeight: 300)
                .scaleEffect(avatarScale)
                .animation(reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled ? nil : .easeOut(duration: 0.10), value: avatarScale)
            Text(phase).foregroundStyle(.secondary)
            if input.active && !paused {
                ProgressView(value: microphoneMeter).padding(.horizontal, 64)
                    .accessibilityLabel("麦克风实测音量")
            }
            if speaking && !cloud.audibleText.isEmpty {
                ProgressView(value: playbackMeter).padding(.horizontal, 64)
                    .accessibilityLabel("豆包音频实测音量")
            }
            if !currentRoute.isEmpty { Text(currentRoute).font(.caption).foregroundStyle(.secondary) }
            ScrollView {
                Text(capture.phrase.isEmpty ? queuedPhrase : capture.phrase).foregroundStyle(.secondary)
                Text(output.isEmpty ? reply : output)
                if let notice { Text(notice).foregroundStyle(.secondary) }
                if let issue = cloud.problem { Text(issue).foregroundStyle(.secondary) }
                if let error = problem { Text(error).foregroundStyle(.red) }
                if !failedPhrase.isEmpty { Text("未确认的语音：" + failedPhrase).font(.caption) }
                if heldForStop {
                    if pendingDotStop != nil {
                        Button("重新核验上一轮") { verifyStop() }.disabled(verificationTask != nil)
                    } else if !queuedPhrase.isEmpty {
                        Button("确认发送已保留的新话语") { heldForStop = false; notice = nil }
                    }
                }
            }.frame(maxHeight: 220)
            HStack(spacing: 8) {
                TextField("也可打字聊天", text: $typedDraft, axis: .vertical)
                    .lineLimit(1...3).submitLabel(.send).onSubmit { submitTyped() }
                Button { submitTyped() } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                }.disabled(typedDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("发送文字")
            }.padding(10).nexusGlass(radius: 18)
            Spacer()
            HStack(spacing: 20) {
                Menu {
                    ForEach(NexusDuplexRoute.allCases) { choice in
                        Button {
                            changeRoute(choice)
                        } label: {
                            Label(choice.name, systemImage: route == choice ? "checkmark" : "speaker.wave.2")
                        }
                    }
                    Text("切换路线会停止当前回复")
                } label: {
                    Image(systemName: "speaker.wave.2").frame(width: 46, height: 46).nexusGlass(radius: 23)
                }.accessibilityLabel("音频路线")
                Button { toggleMicrophone() } label: {
                    Image(systemName: paused ? "mic.slash.fill" : "mic.fill").frame(width: 62, height: 62).nexusGlass(radius: 31)
                }
                .accessibilityLabel(paused ? "打开麦克风" : "关闭麦克风")
                Button { interruptTurn() } label: {
                    Image(systemName: "stop.fill").frame(width: 54, height: 54).nexusGlass(radius: 27)
                }
                .accessibilityLabel("停止本轮回复")
                .disabled(!(dispatching || streaming || speaker.playing || cloud.playing))
                Button { close(); dismiss() } label: {
                    Image(systemName: "phone.down.fill").foregroundStyle(.white).frame(width: 62, height: 62).background(.red, in: Circle())
                }.accessibilityLabel("挂断")
            }.font(.title2).buttonStyle(.plain)
        }.padding().background {
            NexusBackdrop().overlay {
                RadialGradient(
                    colors: [Persona.palette[Persona.read(storedPersona).hue].opacity(0.18), .clear],
                    center: .center, startRadius: 30, endRadius: 430
                ).allowsHitTesting(false)
            }.ignoresSafeArea()
        }
            .onDisappear { close() }
            .onChange(of: scene) { if $0 == .background { close(); dismiss() } }
            .onReceive(input.$event) { event in
                if let event { receive(event) }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
                guard let reason = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      AVAudioSession.InterruptionType(rawValue: reason) == .began else { return }
                pauseForAudioLoss()
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { notification in
                guard let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      AVAudioSession.RouteChangeReason(rawValue: reason) == .oldDeviceUnavailable else { return }
                pauseForAudioLoss()
            }
            .task { await runCall() }
    }

    private func runCall() async {
        NexusReplyReader.shared.stop()
        // A TTS failure falls back to Apple synthesis only for the not-yet-played
        // text. Recognition stays local and no second billable API is requested.
        cloud.fallback = { value in
            guard active else { return }
            speakLocally(value)
        }
        while active && !Task.isCancelled {
            if !paused && !input.active && input.problem == nil {
                await input.start(duplex: true, route: route)
                if !active || paused { input.stop(keepSession: active); continue }
            }
            // A queued TTS HTTP request is not yet audible. The local system
            // synth reports real start/finish only; no fake output amplitude.
            speaking = (speaker.playing && !speaker.audibleText.isEmpty) || !cloud.audibleText.isEmpty
            microphoneMeter = DuplexMeter.normalized(paused ? 0 : input.level, gain: 5)
            playbackMeter = DuplexMeter.normalized(cloud.audibleText.isEmpty ? 0 : cloud.audioLevel, gain: 3)
            let outputs = AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portName }
            currentRoute = outputs.joined(separator: " / ")
            if dispatching && streaming { speak(output, final: false) }
            if !queuedPhrase.isEmpty && !audioSuspended && (!paused || queuedManually) && capture.phrase.isEmpty && !streaming && !dispatching && !cancelPending && !heldForStop {
                let phrase = queuedPhrase
                let manual = queuedManually
                queuedPhrase = ""
                queuedManually = false
                beginTurn(phrase, manual: manual)
            }
            do { try await Task.sleep(nanoseconds: 100_000_000) } catch { break }
        }
    }

    private func receive(_ event: DuplexRecognitionEvent) {
        guard active, !paused else { return }
        // Use only currently audible text as the residual echo reference,
        // never the unspoken SSE tail. The voice-processing input is primary.
        let reference = speaker.audibleText + cloud.audibleText
        let updated = capture.ingest(event, playback: reference)
        guard updated || event.final, !capture.phrase.isEmpty else { return }
        if !bargedThisCapture && DuplexText.qualifiesForBargeIn(capture.phrase) &&
            (dispatching || streaming || speaker.playing || cloud.playing) {
            bargedThisCapture = true
            interruptTurn()
        }

        endpointTask?.cancel()
        endpointTask = Task {
            // A quiet hypothesis or final segment is an utterance boundary.
            // Revisions replace the pending text; cumulative ASR is never sent
            // twice. Recognition immediately gets a fresh request after commit.
            do {
                try await Task.sleep(nanoseconds: event.final ? 320_000_000 : 720_000_000)
            } catch { return }
            guard active, !paused, !Task.isCancelled else { return }
            let phrase = capture.take()
            guard !phrase.isEmpty else { return }
            queuedPhrase = [queuedPhrase, phrase].filter { !$0.isEmpty }.joined(separator: " ")
            endpointTask = nil
            input.rotateSegment(ifCurrent: event.segment)
        }
    }

    private func submitTyped() {
        let phrase = typedDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard active, !phrase.isEmpty else { return }
        typedDraft = ""
        endpointTask?.cancel()
        endpointTask = nil
        capture.clear()
        input.resetRecognitionForNewPhrase()
        queuedPhrase = [queuedPhrase, phrase].filter { !$0.isEmpty }.joined(separator: " ")
        queuedManually = true
        interruptTurn()
    }

    private func beginTurn(_ phrase: String, manual: Bool = false) {
        guard active, !audioSuspended, (!paused || manual), !cancelPending, !heldForStop else { return }
        stopPlayback()
        notice = nil
        failedPhrase = ""
        reply = ""
        enqueued = ""
        turn = UUID()
        let request = turn
        let previous = rows.last?.id
        bargedThisCapture = false
        dispatching = true
        requestTask = Task {
            defer {
                if turn == request {
                    requestTask = nil
                    dispatching = false
                }
            }
            guard active, !audioSuspended, (!paused || manual), turn == request, !Task.isCancelled else { return }
            if mode == "quick" {
                let draft = q.current.draft
                let photos = q.images
                let thread = q.current.id
                q.current.draft = phrase
                q.images = []
                await q.send(model)
                if q.current.id == thread && q.current.draft.isEmpty { q.current.draft = draft; q.images = photos }
            } else if mode == "provider" {
                await model.sendProvider(provider, text: phrase)
            } else {
                await model.sendDot(phrase)
            }
            guard active, turn == request, !Task.isCancelled else { return }
            guard let row = rows.last, row.role == "assistant", row.id != previous, !row.interrupted else {
                failedPhrase = phrase
                notice = "未确认本轮完整回复。已保留识别文字，请先核对会话历史，不会自动重复发送。"
                return
            }
            reply = row.text
            speak(reply, final: true)
        }
    }

    private func speak(_ value: String, final: Bool) {
        guard active, dispatching, value.hasPrefix(enqueued) else { return }
        // Drain all complete streaming boundaries or all final text in order.
        // The prefix cursor makes repeated SSE snapshots idempotent.
        while true {
            let chunk = DuplexText.nextSpeechChunk(value, after: enqueued, final: final)
            if chunk.isEmpty { break }
            enqueued += chunk
            if useCloud { cloud.append(chunk, client: model.client) }
            else { speakLocally(chunk) }
        }
    }

    private func speakLocally(_ text: String) {
        speaker.append(text)
    }

    private func stopPlayback() {
        cloud.stop()
        speaker.stop()
        speaking = false
    }

    private func interruptTurn() {
        // Immediate local barge-in. The next user phrase is retained but is
        // never sent while cancellation of the old request is outstanding.
        stopPlayback()
        guard !cancelPending, dispatching || streaming else { return }
        let oldTask = requestTask
        let stoppedDot = mode == "dot" && model.dotStreaming
            ? model.dotSessionId.map { (sid: $0, request: model.dotRun) } : nil
        turn = UUID()
        requestTask = nil
        dispatching = false
        cancelPending = true
        Haptics.tick()
        cancellationTask = Task {
            if mode == "quick" { await q.cancel(model) }
            else if mode == "provider" { await model.stopProvider(provider) }
            else { await model.stopDot() }
            oldTask?.cancel()
            cancellationTask = nil
            cancelPending = false
            if active, let error = problem,
               error.contains("未确认取消") || error.contains("未确认停止") || error.contains("取消尚未确认") {
                heldForStop = true
                pendingDotStop = stoppedDot
                notice = "上一轮服务器未确认停止；新话语已保留，不会自动重发旧消息。"
                if pendingDotStop != nil { verifyStop() }
            }
        }
    }

    /// The first bounded stop check runs in AppModel. If it is still pending,
    /// poll the same request's receipt without starting a model request.
    private func verifyStop() {
        guard active, heldForStop, verificationTask == nil, let expected = pendingDotStop else { return }
        verificationTask = Task {
            defer { verificationTask = nil }
            for _ in 0..<3 {
                do {
                    try await Task.sleep(nanoseconds: 500_000_000)
                    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
                    guard let sid = expected.sid.addingPercentEncoding(withAllowedCharacters: allowed) else { return }
                    let path = "api/agents/hermes/sessions/\(sid)/turn-status?request_id=\(expected.request.uuidString)"
                    let (data, _) = try await model.client.raw(path, timeout: 1.5)
                    guard active, !Task.isCancelled, model.dotSessionId == expected.sid,
                          pendingDotStop?.request == expected.request else { return }
                    let receipt = (try JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
                    if receipt["terminal"] as? Bool == true {
                        let status = receipt["status"] as? String ?? ""
                        guard ["cancelled", "completed", "failed"].contains(status) else { continue }
                        pendingDotStop = nil
                        heldForStop = false
                        model.dotError = nil
                        notice = status == "cancelled" ? "上一轮已确认取消。" : "上一轮已结束，可继续对话。"
                        return
                    }
                } catch {
                    if Task.isCancelled { return }
                }
            }
        }
    }

    private func toggleMicrophone() {
        Haptics.tick()
        if paused {
            audioSuspended = false
            paused = false
            input.problem = nil
            notice = nil
        } else {
            paused = true
            endpointTask?.cancel()
            endpointTask = nil
            capture.clear()
            if !queuedManually { queuedPhrase = "" }
            bargedThisCapture = false
            // Muting input must not tear down the ongoing reply's audio session.
            input.stop(keepSession: true)
        }
    }

    private func changeRoute(_ choice: NexusDuplexRoute) {
        guard active, choice != route || input.problem != nil else { return }
        pauseForAudioLoss()
        route = choice
        audioSuspended = false
        input.problem = nil
        notice = nil
        paused = false
    }

    private func pauseForAudioLoss() {
        guard active else { return }
        audioSuspended = true
        paused = true
        endpointTask?.cancel()
        endpointTask = nil
        capture.clear()
        if !queuedManually { queuedPhrase = "" }
        bargedThisCapture = false
        interruptTurn()
        input.stop()
        notice = "音频路线发生变化，已暂停麦克风。确认后可重新打开。"
    }

    private func close() {
        guard active else { return }
        active = false
        verificationTask?.cancel()
        verificationTask = nil
        endpointTask?.cancel()
        endpointTask = nil
        capture.clear()
        queuedPhrase = ""
        queuedManually = false
        interruptTurn()
        cloud.fallback = nil
        input.stop()
    }
}
/// Assign the residual echo reference to the system utterance that actually
/// started speaking, not future queued text. Ignore callbacks from old epochs.
@MainActor
private final class DuplexLocalSpeaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private var owned: Set<ObjectIdentifier> = []
    private var current: ObjectIdentifier?
    @Published private(set) var audibleText = ""
    var playing: Bool { synth.isSpeaking }

    override init() {
        super.init()
        synth.delegate = self
        synth.usesApplicationAudioSession = true
    }

    func append(_ text: String) {
        let utterance = NexusLocalSpeech.utterance(text)
        owned.insert(ObjectIdentifier(utterance))
        synth.speak(utterance)
    }

    func stop() {
        owned.removeAll()
        current = nil
        audibleText = ""
        synth.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        let text = utterance.speechString
        Task { @MainActor [weak self] in
            guard let self, self.owned.contains(id) else { return }
            self.current = id
            self.audibleText = text
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.finish(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.finish(id) }
    }

    private func finish(_ id: ObjectIdentifier) {
        owned.remove(id)
        if current == id {
            current = nil
            audibleText = ""
        }
    }
}

#endif
