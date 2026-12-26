#if os(iOS)
import SwiftUI
import AVFoundation

struct LiveTalk: View {
    @ObservedObject var model: AppModel
    @ObservedObject var q:QuickStore
    let mode:String
    let provider:String
    init(model:AppModel,mode:String="dot",provider:String="") {
        self.model=model; self.q=model.quickStore; self.mode=mode; self.provider=provider
    }
    private var streaming:Bool {
        if mode=="quick" { return q.busy }
        if mode=="provider" { return model.providerStreaming[provider] == true }
        return model.dotStreaming || model.dotPreparing
    }
    private var output:String {
        if mode=="quick" { return q.pending }
        if mode=="provider" { return model.providerPendingText[provider] ?? "" }
        return model.dotPendingText
    }
    private var problem:String? {
        if mode=="quick" { return q.error }
        if mode=="provider" { return model.providerError }
        return model.dotError
    }
    private var rows:[ChatMessage] {
        if mode=="quick" { return q.current.rows }
        if mode=="provider" { return model.providerMessages[provider] ?? [] }
        return model.dotMessages
    }
    @StateObject private var cloud = VoiceQueue()
    @AppStorage("useDoubaoVoice") var useCloud = false
    @State private var enqueued = ""
    @State private var turn:UUID?
    @State private var dispatching = false
    private func speak(_ value:String,final:Bool) {
        guard active, !paused, turn == generation, value.hasPrefix(enqueued) else { return }
        let rest = value.dropFirst(enqueued.count)
        var chunk = String(rest)
        if !final {
            guard let boundary = rest.lastIndex(where:{"。！？!?；\n".contains($0)}) else { return }
            chunk = String(rest[...boundary])
        }
        guard !chunk.isEmpty else { return }
        enqueued += chunk
        echo = String(enqueued.suffix(240))
        if useCloud { cloud.append(chunk,client:model.client); return }
        let utterance = AVSpeechUtterance(string:chunk)
        utterance.voice = AVSpeechSynthesisVoice(language:"zh-CN")
        speaker.speak(utterance)
    }
    @StateObject private var input = NexusDictation()
    @State private var speaker = AVSpeechSynthesizer()
    @State private var paused = false
    @State private var reply = ""
    @State private var waiting = ""
    @State private var active = true
    @State private var generation = UUID()
    @State private var lastHeard = ""
    @State private var speaking = false
    @State private var requestTask: Task<Void,Never>?
    @State private var heardSegment = UUID()
    @State private var echo = ""
    @State private var retryAt = Date.distantPast
    @State private var partial = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    var body: some View {
        VStack(spacing:24) {
            Text(mode == "dot" ? "Dot":(mode == "quick" ? shortModel(q.model):model.providerName(provider))).font(.title2.bold())
            Spacer()
            DotFace(active:streaming || speaking || !partial.isEmpty).frame(maxHeight:260)
            if input.problem != nil {
                Button("重新开启麦克风") { input.stop(); input.problem = nil }
            }
            Text(paused ? "麦克风已关闭" : (input.problem ?? (streaming ? activityLabel(mode == "dot" ? model.dotPendingStatus : (mode == "quick" ? q.status : nil)) : (speaking ? "讲解中 · 可以插话" : (input.active ? "在听" : "准备中"))))).foregroundStyle(.secondary)
            ScrollView {
                Text(partial.isEmpty ? waiting : partial).foregroundStyle(.secondary)
                Text(output.isEmpty ? reply : output)
                if let notice = cloud.problem { Text(notice).foregroundStyle(.red) }
                if let error = problem { Text(error).foregroundStyle(.red) }
            }.frame(maxHeight:220)
            Spacer()
            HStack(spacing:28) {
                Button { Haptics.tick(); interruptTurn(); paused.toggle(); cloud.stop(); generation = UUID(); speaker.stopSpeaking(at:.immediate); input.stop(); partial = ""; lastHeard = ""; waiting = "" } label: {
                    Image(systemName:paused ? "mic.slash.fill" : "mic.fill").frame(width:62,height:62).nexusGlass(radius:31)
                }.accessibilityLabel("麦克风")
                Button { close(); dismiss() } label: {
                    Image(systemName:"phone.down.fill").foregroundStyle(.white).frame(width:62,height:62).background(.red,in:Circle())
                }.accessibilityLabel("挂断")
            }.font(.title2).buttonStyle(.plain)
        }.padding().background(NexusBackdrop())
        .onDisappear { close() }
        .onChange(of:scene) { if $0 == .background { close(); dismiss() } }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)) { note in
            guard let kind = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  kind == AVAudioSession.InterruptionType.began.rawValue else { return }
            interruptTurn(); paused = true; generation = UUID()
            cloud.stop(); speaker.stopSpeaking(at:.immediate); input.stop()
            partial = ""; waiting = ""
        }
        .onChange(of:input.text) { value in
            guard active, !paused, !value.isEmpty else { return }
            if heardSegment != input.segment { lastHeard = ""; heardSegment = input.segment }
            let fresh = DuplexText.tail(value,after:lastHeard)
            if (speaker.isSpeaking || cloud.playing) && DuplexText.echoes(fresh,in:echo) {
                lastHeard = value
                return
            }
            partial = fresh.trimmingCharacters(in:.whitespacesAndNewlines)
            if !partial.isEmpty {
                if dispatching && turn == generation { interruptTurn() }
                cloud.stop()
                if speaker.isSpeaking { speaker.stopSpeaking(at:.immediate) }
                generation = UUID()
            }
        }
        .task(id:partial) {
            guard !partial.isEmpty else { return }
            do { try await Task.sleep(nanoseconds:670_000_000) } catch { return }
            guard active, !paused else { return }
            waiting += partial
            lastHeard = heardSegment == input.segment ? input.text : ""
            partial = ""
        }
        .task {
            NexusReplyReader.shared.stop()
            speaker.usesApplicationAudioSession = true
            while active && !Task.isCancelled {
                if !paused && !input.active && input.problem == nil && Date() >= retryAt && partial.isEmpty {
                    retryAt = Date().addingTimeInterval(0.8)
                    await input.start(duplex:true)
                    if !active || paused { input.stop(); continue }
                }
                speaking = speaker.isSpeaking || cloud.playing
                if streaming && dispatching { speak(output,final:false) }
                if !waiting.isEmpty && !paused && partial.isEmpty && !streaming && !dispatching {
                    let phrase = waiting
                    waiting = ""
                    reply = ""
                    turn = generation; enqueued = ""; dispatching = true
                    let previous = rows.last?.id
                    let request = generation
                    requestTask = Task {
                        defer { if turn == request { dispatching = false } }
                        guard active, generation == request else { return }
                        guard active, !paused else { return }
                        if mode == "quick" {
                            let draft = q.current.draft, photos = q.images
                            q.current.draft = phrase; q.images = []
                            await q.send(model)
                            if q.current.draft.isEmpty { q.current.draft = draft; q.images = photos }
                        } else if mode == "provider" {
                            await model.sendProvider(provider,text:phrase)
                        } else { await model.sendDot(phrase) }
                        guard active, generation == request, let row = rows.last, row.role == "assistant", row.id != previous, !row.interrupted else { return }
                        reply = row.text
                        speak(reply,final:true)
                    }
                }
                try? await Task.sleep(nanoseconds:85_000_000)
            }
        }
    }
    private func interruptTurn() {
        guard dispatching else { return }
        requestTask?.cancel(); requestTask = nil
        turn = nil
        dispatching = false
        Haptics.tick()
        Task {
            if mode == "quick" { await q.cancel(model) }
            else if mode == "provider" { await model.stopProvider(provider) }
            else { await model.stopDot() }
        }
    }
    private func close() {
        guard active else { return }
        interruptTurn()
        active = false; cloud.stop(); generation = UUID()
        speaker.stopSpeaking(at:.immediate)
        input.stop()
    }
}
#endif
