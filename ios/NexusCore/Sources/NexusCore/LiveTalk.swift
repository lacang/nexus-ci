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

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var transcriptExpanded = false
    @State private var confirmSaveDraft = false

    private var header: some View {
        HStack(spacing: 8) {
            Button { model.minimizeLiveCall() } label: {
                Label("最小化", systemImage: "chevron.down")
                    .lineLimit(1).frame(minWidth: 44, minHeight: 44)
            }.buttonStyle(.plain).accessibilityLabel("最小化通话，不挂断")
            Spacer(minLength: 2)
            Text(call.modelLabel).font(.title3.bold()).lineLimit(1)
                .accessibilityLabel(call.modelLabel)
            Spacer(minLength: 2)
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
                    .frame(width: 44, height: 44)
            }.accessibilityLabel("本次通话权限与记录")
        }
    }

    private func avatarRegion(_ layout: VoiceCallLayout) -> some View {
        DotFace(active: call.streaming || call.speaking || !call.capturedPhrase.isEmpty, mood: call.avatarMood,
                speechLevel: call.speaking && !cloud.audibleText.isEmpty ? call.playbackMeter : nil,
                listeningLevel: input.active && !call.paused ? call.microphoneMeter : nil)
            .frame(height: CGFloat(layout.avatarHeight))
            .frame(maxWidth: .infinity)
            .scaleEffect(avatarScale)
            .animation(reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled ? nil : .easeOut(duration: 0.10), value: avatarScale)
    }

    private var statusRegion: some View {
        VStack(spacing: 6) {
            Text(call.phase).font(.headline).foregroundStyle(.secondary)
            if call.backgroundAllowed {
                Label("本次允许后台/锁屏 · 可说“挂断通话”", systemImage: "mic.fill")
                    .font(.caption).foregroundStyle(.orange)
            } else {
                Text("离开应用时结束通话").font(.caption).foregroundStyle(.secondary)
            }
            if input.active && !call.paused {
                ProgressView(value: call.microphoneMeter).padding(.horizontal, 48)
                    .accessibilityLabel("麦克风实测音量")
            }
            if call.speaking && !cloud.audibleText.isEmpty {
                ProgressView(value: call.playbackMeter).padding(.horizontal, 48)
                    .accessibilityLabel("豆包音频实测音量")
            }
            if !call.currentRoute.isEmpty {
                Text(call.currentRoute).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }.frame(maxWidth: .infinity)
    }

    private var transcriptRegion: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                if reduceMotion { transcriptExpanded.toggle() }
                else { withAnimation(.easeInOut(duration: 0.18)) { transcriptExpanded.toggle() } }
            } label: {
                HStack {
                    Text(transcriptExpanded ? "收起文字，扩大角色" : "展开实时字幕")
                    Spacer()
                    Image(systemName: transcriptExpanded ? "chevron.up" : "chevron.down")
                }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }.buttonStyle(.plain)
            let heard = call.capturedPhrase.isEmpty ? call.queuedPhrase : call.capturedPhrase
            let answer = call.output.isEmpty ? call.reply : call.output
            if !heard.isEmpty {
                Text(heard).foregroundStyle(.secondary)
                    .lineLimit(transcriptExpanded ? nil : 2)
                    .accessibilityLabel("识别文字：" + heard)
            }
            if !answer.isEmpty {
                Text(answer).lineLimit(transcriptExpanded ? nil : 3)
            }
            if let notice = call.notice { Text(notice).foregroundStyle(.secondary) }
            if let issue = cloud.problem { Text(issue).foregroundStyle(.secondary) }
            if let error = call.problem { Text(error).foregroundStyle(.red) }
            if !call.failedPhrase.isEmpty {
                Text("未确认的语音：" + call.failedPhrase).font(.caption)
                    .lineLimit(transcriptExpanded ? nil : 3)
                Button { call.restoreFailedPhrase() } label: {
                    Text("恢复为待编辑文字，不自动发送").frame(minHeight: 44)
                }.buttonStyle(.bordered)
            }
            if call.heldForStop {
                if call.requiresVerification {
                    Button { call.verifyStop() } label: {
                        Text("重新核验上一轮").frame(minHeight: 44)
                    }.disabled(call.verifying)
                } else if !call.queuedPhrase.isEmpty {
                    Button { call.confirmNewSpeechAfterUnconfirmedStop() } label: {
                        Text("确认发送已保留的新话语").frame(minHeight: 44)
                    }
                }
            }
        }.padding(12).nexusGlass(radius: 18)
    }

    private var inputRegion: some View {
        VStack(alignment: .leading, spacing: 8) {
            if call.canRestorePreviousDraft {
                Button { call.restorePreviousDraft() } label: {
                    Label("恢复上次未发或未确认的文字", systemImage: "arrow.uturn.backward")
                        .frame(minHeight: 44)
                }.buttonStyle(.bordered)
                Text("仅本次登录进程内、同一会话有效；退出、重启或隐私撤权后清除，不自动发送。")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                TextField("也可打字聊天", text: $call.typedDraft, axis: .vertical)
                    .lineLimit(1...3).submitLabel(.send).onSubmit { call.submitTyped() }
                    .frame(minHeight: 44)
                Button { call.submitTyped() } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                        .frame(width: 44, height: 44)
                }.disabled(call.typedDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("发送文字")
            }.padding(.horizontal, 9).nexusGlass(radius: 18)
            if call.canSaveConversationDraft {
                Button { confirmSaveDraft = true } label: {
                    Label("加入原聊天草稿，不发送", systemImage: "square.and.arrow.down")
                        .frame(minHeight: 44)
                }.buttonStyle(.bordered)
            }
            if cloud.usage.attemptedRequests > 0 {
                Text("豆包已尝试 \(cloud.usage.attemptedCharacters) 字符 · 已收到 \(cloud.usage.observedCompletedCharacters) 字符的音频 · 实付未知")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func controls(_ layout: VoiceCallLayout) -> some View {
        let size = CGFloat(layout.controlSize)
        let columns = Array(repeating: GridItem(.flexible(minimum: 44), spacing: 12), count: layout.controlColumns)
        return LazyVGrid(columns: columns, spacing: 8) {
            Menu {
                ForEach(NexusDuplexRoute.allCases) { choice in
                    Button { call.changeRoute(choice) } label: {
                        Label(choice.name, systemImage: call.route == choice ? "checkmark" : "speaker.wave.2")
                    }
                }
                Text("切换路线会停止当前回复")
            } label: {
                Image(systemName: "speaker.wave.2").frame(width: size, height: size).nexusGlass(radius: size / 2)
            }.accessibilityLabel("音频路线")
            Button { call.toggleMicrophone() } label: {
                Image(systemName: call.paused ? "mic.slash.fill" : "mic.fill")
                    .frame(width: size, height: size).nexusGlass(radius: size / 2)
            }.accessibilityLabel(call.paused ? "打开麦克风" : "关闭麦克风")
            Button { call.interruptTurn() } label: {
                Image(systemName: "stop.fill").frame(width: size, height: size).nexusGlass(radius: size / 2)
            }.accessibilityLabel("停止本轮回复").disabled(!call.canInterrupt)
            Button { model.endLiveCall() } label: {
                Image(systemName: "phone.down.fill").foregroundStyle(.white)
                    .frame(width: size, height: size).background(.red, in: Circle())
            }.accessibilityLabel("挂断")
        }.font(.title2).buttonStyle(.plain)
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = VoiceCallLayout.resolve(width: Double(max(0, geometry.size.width - 32)),
                height: Double(max(0, geometry.size.height - 24)), expanded: transcriptExpanded,
                accessibility: dynamicTypeSize.isAccessibilitySize)
            VStack(spacing: 12) {
                header
                // Geometry follows safe-area/keyboard changes. The avatar
                // expands on larger displays and yields to scrollable captions
                // and typed input instead of covering the fixed call controls.
                ScrollView {
                    VStack(spacing: 12) {
                        avatarRegion(layout)
                        statusRegion
                        transcriptRegion
                        inputRegion
                    }.frame(maxWidth: .infinity)
                }.scrollDismissesKeyboard(.interactively)
                controls(layout)
            }.padding(.horizontal, 16).padding(.vertical, 6)
        }.background {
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
        .confirmationDialog("把未发文字加入原聊天草稿？", isPresented: $confirmSaveDraft, titleVisibility: .visible) {
            Button("加入草稿") { call.saveToConversationDraft() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("保留原草稿与附件，不会发送消息。尚未确认是否送达的语音需先核对历史，再手动恢复。")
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
                }.frame(minHeight: 44)
            }.buttonStyle(.plain).accessibilityLabel("返回正在进行的语音通话")
            Spacer(minLength: 0)
            Button { model.endLiveCall() } label: {
                Image(systemName: "phone.down.fill").foregroundStyle(.white)
                    .frame(width: 44, height: 44).background(.red, in: Circle())
            }.buttonStyle(.plain).accessibilityLabel("挂断通话")
        }.padding(10).nexusGlass(radius: 18)
    }
}
#endif
