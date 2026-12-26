#if os(iOS)
import SwiftUI

/// This sheet presents a model-owned call. Its disappearance/minimization
/// never owns microphone or network task lifetime.
struct LiveTalk: View {
    @ObservedObject var call: LiveCallController
    @ObservedObject private var model: AppModel
    @ObservedObject private var q: QuickStore
    @ObservedObject private var input: NexusDictation
    @ObservedObject private var cloud: VoiceQueue
    @State private var showBackgroundTasks = false
    @AppStorage("dot.face") private var storedPersona = Data()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(call: LiveCallController) {
        self.call = call
        self.model = call.model
        self.q = call.q
        self.input = call.input
        self.cloud = call.cloud
    }

    private var avatarScale: CGFloat {
        let amplitude = call.speaking ? call.playbackMeter :
            (input.active && !call.paused ? call.microphoneMeter : 0)
        return CGFloat(DuplexMeter.avatarScale(level: amplitude,
            reduceMotion: reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled))
    }

    var body: some View {
        VStack(spacing: 15) {
            HStack {
                Button { model.minimizeLiveCall() } label: {
                    Label("最小化", systemImage: "chevron.down")
                }.buttonStyle(.plain).accessibilityLabel("最小化通话，不挂断")
                Spacer()
                Text(call.modelLabel).font(.title3.bold()).lineLimit(1)
                Spacer()
                Menu {
                    Button("独立后台任务") { showBackgroundTasks = true }
                        .disabled(!call.backgroundTasksAvailable)
                    Toggle("本次保存文字记录", isOn: $call.saveTranscript)
                        .disabled(call.privacyProtected)
                    Toggle("本次允许后台、锁屏通话", isOn: Binding(
                        get: { call.backgroundAllowed },
                        set: { call.allowBackground($0) }
                    )).disabled(call.privacyProtected)
                    if call.privacyProtected {
                        Text("受保护会话：不允许后台通话或另存普通文字记录。")
                    } else {
                        Text("仅本次已启动的通话。关闭时离开应用会挂断；开启后麦克风可能保持工作，系统显示麦克风指示，可说“挂断通话”。")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title2)
                }.accessibilityLabel("本次通话权限与记录")
            }
            Spacer(minLength: 0)
            DotFace(active: call.streaming || call.speaking || !call.capturedPhrase.isEmpty, mood: call.avatarMood,
                    speechLevel: call.speaking && !cloud.audibleText.isEmpty ? call.playbackMeter : nil,
                    listeningLevel: input.active && !call.paused ? call.microphoneMeter : nil)
                .frame(maxHeight: 260)
                .scaleEffect(avatarScale)
                .animation(reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled ? nil : .easeOut(duration: 0.10), value: avatarScale)
            Text(call.phase).foregroundStyle(.secondary)
            if call.backgroundAllowed {
                Label("本次允许后台/锁屏 · 可说“挂断通话”", systemImage: "mic.fill")
                    .font(.caption).foregroundStyle(.orange)
            } else {
                Text("离开应用时结束通话").font(.caption).foregroundStyle(.secondary)
            }
            if input.active && !call.paused {
                ProgressView(value: call.microphoneMeter).padding(.horizontal, 64)
                    .accessibilityLabel("麦克风实测音量")
            }
            if call.speaking && !cloud.audibleText.isEmpty {
                ProgressView(value: call.playbackMeter).padding(.horizontal, 64)
                    .accessibilityLabel("豆包音频实测音量")
            }
            if !call.currentRoute.isEmpty {
                Text(call.currentRoute).font(.caption).foregroundStyle(.secondary)
            }
            ScrollView {
                Text(call.capturedPhrase.isEmpty ? call.queuedPhrase : call.capturedPhrase).foregroundStyle(.secondary)
                Text(call.output.isEmpty ? call.reply : call.output)
                if let notice = call.notice { Text(notice).foregroundStyle(.secondary) }
                if let issue = cloud.problem { Text(issue).foregroundStyle(.secondary) }
                if let error = call.problem { Text(error).foregroundStyle(.red) }
                if !call.failedPhrase.isEmpty {
                    Text("未确认的语音：" + call.failedPhrase).font(.caption)
                    Button("恢复为待编辑文字，不自动发送") { call.restoreFailedPhrase() }
                        .buttonStyle(.bordered)
                }
                if call.heldForStop {
                    if call.requiresVerification {
                        Button("重新核验上一轮") { call.verifyStop() }.disabled(call.verifying)
                    } else if !call.queuedPhrase.isEmpty {
                        Button("确认发送已保留的新话语") { call.confirmNewSpeechAfterUnconfirmedStop() }
                    }
                }
            }.frame(maxHeight: 190)
            HStack(spacing: 8) {
                TextField("也可打字聊天", text: $call.typedDraft, axis: .vertical)
                    .lineLimit(1...3).submitLabel(.send).onSubmit { call.submitTyped() }
                Button { call.submitTyped() } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                }.disabled(call.typedDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("发送文字")
            }.padding(9).nexusGlass(radius: 18)
            if cloud.usage.attemptedRequests > 0 {
                Text("豆包已尝试 \(cloud.usage.attemptedCharacters) 字符 · 已收到 \(cloud.usage.observedCompletedCharacters) 字符的音频 · 实付未知")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            HStack(spacing: 20) {
                Menu {
                    ForEach(NexusDuplexRoute.allCases) { choice in
                        Button { call.changeRoute(choice) } label: {
                            Label(choice.name, systemImage: call.route == choice ? "checkmark" : "speaker.wave.2")
                        }
                    }
                    Text("切换路线会停止当前回复")
                } label: {
                    Image(systemName: "speaker.wave.2").frame(width: 46, height: 46).nexusGlass(radius: 23)
                }.accessibilityLabel("音频路线")
                Button { call.toggleMicrophone() } label: {
                    Image(systemName: call.paused ? "mic.slash.fill" : "mic.fill")
                        .frame(width: 62, height: 62).nexusGlass(radius: 31)
                }.accessibilityLabel(call.paused ? "打开麦克风" : "关闭麦克风")
                Button { call.interruptTurn() } label: {
                    Image(systemName: "stop.fill").frame(width: 54, height: 54).nexusGlass(radius: 27)
                }.accessibilityLabel("停止本轮回复").disabled(!call.canInterrupt)
                Button { model.endLiveCall() } label: {
                    Image(systemName: "phone.down.fill").foregroundStyle(.white)
                        .frame(width: 62, height: 62).background(.red, in: Circle())
                }.accessibilityLabel("挂断")
            }.font(.title2).buttonStyle(.plain)
        }.padding().background {
            NexusBackdrop().overlay {
                RadialGradient(colors: [Persona.palette[Persona.read(storedPersona).hue].opacity(0.18), .clear],
                               center: .center, startRadius: 30, endRadius: 430)
                    .allowsHitTesting(false)
            }.ignoresSafeArea()
        }
        .interactiveDismissDisabled(true)
        .sheet(isPresented: $showBackgroundTasks) {
            VoiceBackgroundSheet(call: call, client: call.backgroundTasks)
        }
        .onChange(of: call.backgroundTasksAvailable) { _, allowed in
            if !allowed { showBackgroundTasks = false }
        }
    }
}

/// Root-level affordance shown only while authenticated and unlocked. No
/// transcript, private chat title or audio recording is exposed on the pill.
struct LiveCallPill: View {
    @ObservedObject var model: AppModel
    @ObservedObject var call: LiveCallController
    var body: some View {
        HStack(spacing: 12) {
            Button { model.resumeLiveCall() } label: {
                HStack(spacing: 8) {
                    Image(systemName: call.paused ? "mic.slash.fill" : "waveform")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("通话中").font(.caption.bold())
                        Text(call.phase).font(.caption2).lineLimit(1)
                    }
                }
            }.buttonStyle(.plain).accessibilityLabel("返回正在进行的语音通话")
            Spacer(minLength: 0)
            Button { model.endLiveCall() } label: {
                Image(systemName: "phone.down.fill").foregroundStyle(.white)
                    .frame(width: 42, height: 42).background(.red, in: Circle())
            }.buttonStyle(.plain).accessibilityLabel("挂断通话")
        }.padding(10).nexusGlass(radius: 18)
    }
}
#endif
