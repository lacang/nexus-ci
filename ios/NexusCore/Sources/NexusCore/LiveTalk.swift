#if os(iOS)
import SwiftUI
import AVFoundation

struct LiveTalk: View {
    @ObservedObject var model: AppModel
    @StateObject private var input = NexusDictation()
    @State private var speaker = AVSpeechSynthesizer()
    @State private var paused = false
    @State private var reply = ""
    @State private var waiting = ""
    @State private var active = true
    @State private var generation = UUID()
    @State private var lastHeard = ""
    @State private var speaking = false
    @State private var partial = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    var body: some View {
        VStack(spacing:24) {
            Text("Dot").font(.title2.bold())
            Spacer()
            DotFace(active:model.dotStreaming || speaking || !partial.isEmpty).frame(maxHeight:260)
            Text(paused ? "麦克风已关闭" : (input.problem ?? (model.dotStreaming ? activityLabel(model.dotPendingStatus) : (speaking ? "讲解中 · 可以插话" : (input.active ? "在听" : "准备中"))))).foregroundStyle(.secondary)
            ScrollView {
                Text(partial.isEmpty ? waiting : partial).foregroundStyle(.secondary)
                Text(model.dotPendingText.isEmpty ? reply : model.dotPendingText)
                if let error = model.dotError { Text(error).foregroundStyle(.red) }
            }.frame(maxHeight:220)
            Spacer()
            HStack(spacing:28) {
                Button { paused.toggle(); input.stop(); partial = ""; lastHeard = ""; waiting = "" } label: {
                    Image(systemName:paused ? "mic.slash.fill" : "mic.fill").frame(width:62,height:62).nexusGlass(radius:31)
                }.accessibilityLabel("麦克风")
                Button { close(); dismiss() } label: {
                    Image(systemName:"phone.down.fill").foregroundStyle(.white).frame(width:62,height:62).background(.red,in:Circle())
                }.accessibilityLabel("挂断")
            }.font(.title2).buttonStyle(.plain)
        }.padding().background(NexusBackdrop())
        .onDisappear { close() }
        .onChange(of:scene) { if $0 == .background { close(); dismiss() } }
        .onChange(of:input.text) { value in
            guard active, !paused, !value.isEmpty else { return }
            let fresh = value.hasPrefix(lastHeard) ? String(value.dropFirst(lastHeard.count)) : value
            partial = fresh.trimmingCharacters(in:.whitespacesAndNewlines)
            if !partial.isEmpty {
                if speaker.isSpeaking { speaker.stopSpeaking(at:.immediate) }
                generation = UUID()
            }
        }
        .task(id:partial) {
            guard !partial.isEmpty else { return }
            do { try await Task.sleep(nanoseconds:950_000_000) } catch { return }
            guard active, !paused else { return }
            waiting += partial
            lastHeard = input.text
            partial = ""
        }
        .task {
            NexusReplyReader.shared.stop()
            speaker.usesApplicationAudioSession = true
            while active && !Task.isCancelled {
                if !paused && !input.active && input.problem == nil {
                    lastHeard = ""
                    await input.start(duplex:true)
                    if !active || paused { input.stop(); return }
                }
                speaking = speaker.isSpeaking
                if !waiting.isEmpty && !paused && partial.isEmpty && !model.dotStreaming && !model.dotPreparing {
                    let phrase = waiting
                    waiting = ""
                    reply = ""
                    let id = generation
                    let previous = model.dotMessages.last?.id
                    Task {
                        await model.sendDot(phrase)
                        guard active, generation == id, !paused, let row = model.dotMessages.last, row.role == "assistant", row.id != previous, !row.interrupted else { return }
                        reply = row.text
                        let utterance = AVSpeechUtterance(string:row.text)
                        utterance.voice = AVSpeechSynthesisVoice(language:"zh-CN")
                        speaker.speak(utterance)
                    }
                }
                try? await Task.sleep(nanoseconds:200_000_000)
            }
        }
    }
    private func close() {
        active = false; generation = UUID()
        speaker.stopSpeaking(at:.immediate)
        input.stop()
    }
}
#endif
