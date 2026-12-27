#if os(iOS)
import SwiftUI
import UIKit
import AVFoundation

/// This sheet presents a model-owned call. Its disappearance/minimization
/// never owns microphone or network task lifetime.
struct LiveTalk: View {
    @ObservedObject var call: LiveCallController
    @ObservedObject private var model: AppModel
    @ObservedObject private var q: QuickStore
    @ObservedObject private var input: NexusDictation
    @ObservedObject private var cloud: VoiceQueue
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    @State private var showBackgroundTasks = false
    @State private var showActivityObserver = false
    @State private var activityChoices: [LiveCallController.ObservedTaskChoice] = []
    @State private var loadingActivity = false
    @State private var showCapturePath = false
    @State private var showTiming = false
    @State private var showVoiceChoices=false
    @State private var capturePathMessage = ""
    @AppStorage("dot.face") private var storedPersona = Data()
    // Meter updates redraw the call several times per second; decoding the
    // complete persona (including assets/voice preferences) is not audio work.
    @State private var backgroundHue: Int?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(call: LiveCallController) {
        self.call = call
        self.model = call.model
        self.q = call.q
        self.input = call.input
        self.cloud = call.cloud
    }

    @Environment(\.openURL) private var openURL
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
                Button("音色 · "+call.displayedVoice) {showVoiceChoices=true}
                Menu("下一轮回复的朗读方式") {
                    Button { call.selectNextSpeechOutput(cloud: false) } label: {
                        Label("本机系统朗读", systemImage: !call.nextTurnUsesCloud ? "checkmark" : "iphone")
                    }
                    Button { call.selectNextSpeechOutput(cloud: true) } label: {
                        Label("豆包云朗读（按字符计费）", systemImage: call.nextTurnUsesCloud ? "checkmark" : "cloud")
                    }.disabled(!call.cloudSpeechAllowed)
                    Text("只改下一轮声音，不重播当前回复，也不切换聊天模型。")
                }
                Button("通话响应时间") { showTiming = true }
                Button("查看当前音频路径") {
                    capturePathMessage = input.capturePathReadback()
                    showCapturePath = true
                }
                Button("观察已运行的任务（只读）") { showActivityObserver = true }
                    .disabled(!call.canObserveActivity)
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
                .alert("当前音频路径（打开时读取）", isPresented: $showCapturePath) {
                    Button("好", role: .cancel) {}
                } message: { Text(capturePathMessage) }
        }
    }

    private var avatarRegion: some View {
        let tint = backgroundHue.flatMap { Persona.palette.indices.contains($0) ? Persona.palette[$0]:nil } ?? Color.nexusAccent
        return NexusPhoneFlowOrb(tint:tint, level:call.speaking ? call.playbackMeter:(input.active && !call.paused ? call.microphoneMeter:0))
            .frame(maxWidth:230).aspectRatio(1,contentMode:.fit)
    }

    private var activityObserverPanel: some View {
        NavigationStack {
            List {
                Section {
                    Text("只观察已运行的 DSH 会话，下次收到明确终态时用本机语音提示，不会派发或取消任务。其他来源不作推断。")
                    if !call.observedActivityStatus.isEmpty {
                        Text(call.observedActivityStatus)
                        Button("停止观察") { call.clearActivityObservation() }
                    }
                }
                Section("当前可观察的会话") {
                    if loadingActivity { ProgressView("读取现有任务") }
                    else if activityChoices.isEmpty { Text("暂无可核实的运行中 DSH 会话") }
                    ForEach(activityChoices) { choice in
                        if model.chatPrivacyPermits("dsh", choice.id) && !model.chatPrivacyProtected("dsh", choice.id) {
                        Button {
                            call.observeExistingTask(choice)
                            showActivityObserver = false
                        } label: {
                            Label(choice.title, systemImage: "eye").frame(minHeight: 44)
                        }.disabled(!model.eventConnected || !call.canObserveActivity)
                        }
                    }
                    Button("刷新") {
                        Task { await loadActivityChoices() }
                    }.disabled(loadingActivity)
                }
            }.navigationTitle("观察任务")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showActivityObserver = false } } }
                .task { await loadActivityChoices() }
        }
    }

    private func loadActivityChoices() async {
        loadingActivity = true
        let choices = await call.observedTaskChoices()
        if !Task.isCancelled && call.canObserveActivity { activityChoices = choices }
        else { activityChoices = [] }
        loadingActivity = false
    }

    private var timingPanel: some View {
        let sample = call.timing
        return NavigationStack {
            List {
                Section("最近一次") {
                    LabeledContent("识别更新到收句", value: milliseconds(sample.lastEndpointMS))
                    LabeledContent("发起本轮到首次播放", value: milliseconds(sample.firstOutputMS))
                    LabeledContent("识别插话到调用停播", value: milliseconds(sample.lastStopMS))
                }
                Section("本次通话") {
                    LabeledContent("有播放回执的轮次", value:String(sample.starts))
                    LabeledContent("语音打断次数", value:String(sample.interruptions))
                    LabeledContent("最慢首次播放", value: milliseconds(sample.slowestStartMS))
                }
                Section {
                    Text("首次播放包含工具调用的语音提示。插话从收到识别文字算起，止于本机发出停播指令。麦克风识别前的等待、扬声器实际静音时间和服务器取消耗时都不在内。")
                    Text("计时只在本次通话内保留，挂断后清除。")
                }.font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("通话响应时间").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("完成") { showTiming = false } } }
        }
    }
    private func milliseconds(_ value: Int?) -> String {
        value.map { $0 == 0 ? "小于 1 毫秒" : String($0) + " 毫秒" } ?? "暂无记录"
    }

    private var statusRegion: some View {
        VStack(spacing: 6) {
            if let start=call.connectedAt { Text(start,style:.timer).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
            Text(call.phase).font(.footnote).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if input.permissionDenied, let settings = URL(string: UIApplication.openSettingsURLString) {
                Button("打开系统设置，检查语音权限") { openURL(settings) }.frame(minHeight:44)
            }
            if call.backgroundAllowed {
                Label("允许后台通话", systemImage:"mic.fill").font(.caption).foregroundStyle(.orange)
            }
            if let issue=call.problem { Text(issue).font(.footnote).foregroundStyle(.red) }
            if let issue=cloud.problem { Text(issue).font(.footnote).foregroundStyle(.red) }
            if !call.provisionalReview.isEmpty || !call.failedPhrase.isEmpty || call.heldForStop || call.canRestorePreviousDraft {
                Button("有待确认的文字或任务") { transcriptExpanded=true }
                    .font(.footnote).frame(minHeight:44)
            }
        }.frame(maxWidth:.infinity)
    }

    private var transcriptRegion: some View {
        VStack(alignment: .leading, spacing: 8) {
            let heard = call.capturedPhrase.isEmpty ? call.queuedPhrase : call.capturedPhrase
            let answer = call.output.isEmpty ? call.reply : call.output
            if !heard.isEmpty {
                Text(heard).foregroundStyle(.secondary)
                    .lineLimit(transcriptExpanded ? nil : 2)
                    .accessibilityLabel("识别文字：" + heard)
            }
            if !answer.isEmpty {
                Text(transcriptExpanded ? answer : String(answer.suffix(200))).lineLimit(transcriptExpanded ? nil : 3).truncationMode(.head)
            }
            if !call.observedActivityStatus.isEmpty {
                Text(call.observedActivityStatus).font(.caption).foregroundStyle(.secondary)
            }
            if let notice = call.notice { Text(notice).foregroundStyle(.secondary) }
            if let issue = cloud.problem { Text(issue).foregroundStyle(.secondary) }
            if let error = call.problem { Text(error).foregroundStyle(.red) }
            if !call.provisionalReview.isEmpty {
                Text("识别中断，未发送：" + call.provisionalReview).font(.caption)
                    .lineLimit(transcriptExpanded ? nil : 3)
                HStack {
                    Button("放入文字草稿") { call.reviewInterruptedInput(adopt: true) }.frame(minHeight: 44)
                    Button("丢弃片段") { call.reviewInterruptedInput(adopt: false) }.frame(minHeight: 44)
                }
            }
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
            if transcriptExpanded && cloud.usage.attemptedRequests > 0 {
                Text("豆包已尝试 \(cloud.usage.attemptedCharacters) 字符 · 已收到 \(cloud.usage.observedCompletedCharacters) 字符的音频 · 实付未知")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func controls(_ layout: VoiceCallLayout) -> some View {
        let size = CGFloat(layout.controlSize)
        let columns = Array(repeating: GridItem(.flexible(minimum: 44), spacing: 12), count: 3)
        return LazyVGrid(columns: columns, spacing: 8) {
            Menu {
                ForEach(NexusDuplexRoute.allCases) { choice in
                    Button { call.changeRoute(choice) } label: {
                        Label(choice.name, systemImage: call.route == choice ? "checkmark" : "speaker.wave.2")
                    }
                }
                Text(call.paused ? "麦克风保持关闭；下次打开时使用所选路线" : "切换路线会停止当前回复")
            } label: {
                Image(systemName: "speaker.wave.2").frame(width: size, height: size).nexusControlGlass(radius: size / 2).contentShape(Rectangle())
            }.accessibilityLabel("音频路线").accessibilityValue(call.route.name)
            Button { call.toggleMicrophone() } label: {
                Image(systemName: call.paused ? "mic.slash.fill" : "mic.fill")
                    .frame(width: size, height: size).nexusControlGlass(radius: size / 2).contentShape(Rectangle())
            }.accessibilityLabel(call.paused ? "打开麦克风" : "关闭麦克风")
                .accessibilityValue(input.active && !call.paused ? "正在收音" : "未收音")
            Button { model.endLiveCall() } label: {
                Image(systemName: "phone.down.fill").foregroundStyle(.white)
                    .frame(width: size, height: size).background(.red, in: Circle()).contentShape(Rectangle())
            }.accessibilityLabel("挂断")
        }.font(.title2).buttonStyle(NexusPressStyle())
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = VoiceCallLayout.resolve(width: Double(max(0, geometry.size.width - 32)),
                height: Double(max(0, geometry.size.height - 24)), expanded: transcriptExpanded,
                accessibility: dynamicTypeSize.isAccessibilitySize)
            VStack(spacing: 12) {
                header
                ScrollView {
                    VStack(spacing:16) {
                        statusRegion
                        if transcriptExpanded {
                            transcriptRegion
                            inputRegion
                        } else {
                            Spacer(minLength:20)
                            avatarRegion.padding(.vertical,16)
                            Spacer(minLength:24)
                        }
                    }.frame(maxWidth:.infinity,minHeight:transcriptExpanded ? 0:max(0,geometry.size.height-210))
                }.scrollDismissesKeyboard(.interactively)
                HStack {
                    if call.canInterrupt {
                        Button { call.interruptTurn() } label: {
                            Label("停止回复",systemImage:"stop.fill").font(.subheadline)
                                .frame(minHeight:44).padding(.horizontal,12)
                        }.buttonStyle(NexusPressStyle())
                    }
                    Spacer()
                    Button { transcriptExpanded.toggle() } label: {
                        Image(systemName:transcriptExpanded ? "chevron.down":"keyboard")
                            .font(.title3).frame(width:44,height:44)
                            .nexusControlGlass(radius:22,interactive:true)
                    }.buttonStyle(NexusPressStyle()).accessibilityLabel(transcriptExpanded ? "收起文字与详情":"文字与详情")
                }
                controls(layout)
            }.padding(.horizontal, 16).padding(.vertical, 6)
        }.background { Color.chatPaper.ignoresSafeArea() }
        .onChange(of: storedPersona, initial: true) { _, data in
            backgroundHue = Persona.read(data).hue
        }
        .interactiveDismissDisabled(true)
        .sheet(isPresented:$showVoiceChoices) {
            NavigationStack {
                List {
                    Section("下一轮音色") {
                        Text(call.displayedVoice).font(.headline)
                        Text("本轮继续播放；换音色不清空对话，不关闭麦克风。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Section("已授权豆包音色") {
                        ForEach(call.cloudVoices) { voice in
                            Button {call.chooseCloudVoice(voice.id)} label: {
                                VStack(alignment:.leading) {
                                    Text(voice.name)
                                    Text(voice.id).font(.caption2).foregroundStyle(.secondary)
                                }
                            }.disabled(!call.cloudSpeechAllowed)
                        }
                        if call.cloudVoices.isEmpty {Text("当前服务器未提供可选择的云端音色。").font(.footnote)}
                        Button("重新读取服务器音色") {Task {await call.loadVoiceChoices()}}
                            .disabled(!call.cloudSpeechAllowed)
                    }
                    Section("本机声音（明确切换）") {
                        ForEach(AVSpeechSynthesisVoice.speechVoices().filter{$0.language.hasPrefix("zh")}.sorted{$0.name<$1.name},id:\.identifier) {voice in
                            Button(voice.name) {call.chooseLocalVoice(voice.identifier)}
                        }
                    }
                    if !call.voiceChoicesNote.isEmpty {Text(call.voiceChoicesNote).font(.footnote)}
                }
                .navigationTitle("通话音色")
                .toolbar {ToolbarItem(placement:.confirmationAction){Button("完成"){showVoiceChoices=false}}}
                .task {await call.loadVoiceChoices()}
            }
        }
        .sheet(isPresented: $showTiming) { timingPanel.presentationDetents([.medium,.large]) }
        .sheet(isPresented: $showActivityObserver) { activityObserverPanel }
        .onChange(of: model.eventHistoryGeneration) { _, _ in showActivityObserver = false; activityChoices = [] }
        .onChange(of: call.canObserveActivity) { _, allowed in
            if !allowed { showActivityObserver = false; activityChoices = [] }
        }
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

/// A native fluid-color orb; no face, procedural fake waveform or synthetic
/// peak values. With no actual amplitude it is a still, quiet illustration.
struct NexusPhoneFlowOrb: View {
    var tint:Color
    var level:Double
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage("nexus.reduceMotion") private var appReduceMotion=false
    private var energy:CGFloat {
        guard level.isFinite,!systemReduceMotion,!appReduceMotion,!ProcessInfo.processInfo.isLowPowerModeEnabled else {return 0}
        return CGFloat(min(1,max(0,level)))
    }
    var body:some View {
        GeometryReader { g in
            let s=min(g.size.width,g.size.height)
            ZStack {
                Circle().fill(tint.opacity(reduceTransparency ? 0.60:0.33))
                Circle().fill(RadialGradient(colors:[tint,.white.opacity(0.85),.clear],
                    center:UnitPoint(x:0.12+Double(energy)*0.18,y:0.08),startRadius:0,endRadius:s*0.9))
                Ellipse().fill(.white.opacity(0.78))
                    .frame(width:s*1.34,height:s*0.45)
                    .rotationEffect(.degrees(-20+Double(energy)*14)).offset(y:s*(0.22-energy*0.16))
                    .blur(radius:reduceTransparency ? 0:s*0.08)
                Ellipse().fill(tint.opacity(0.6)).frame(width:s*1.1,height:s*0.30)
                    .rotationEffect(.degrees(-26-Double(energy)*12)).offset(x:s*0.14,y:s*(-0.16+energy*0.10))
                    .blur(radius:reduceTransparency ? 0:s*0.10)
            }.frame(width:s,height:s).clipShape(Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.38),lineWidth:1))
                .scaleEffect(1+energy*0.025)
                .animation(systemReduceMotion || appReduceMotion ? nil:.easeOut(duration:0.16),value:energy)
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        }.accessibilityHidden(true).allowsHitTesting(false)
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
                .accessibilityValue(call.phase)
                .contextMenu {
                    if call.canInterrupt {
                        Button { call.interruptTurn() } label: {
                            Label("停止本轮回复，不挂断", systemImage: "stop.fill")
                        }
                    }
                }
            Spacer(minLength: 0)
            // Keep the microphone privacy control reachable without opening
            // a full-screen call over the page the user is working on.
            Button { call.toggleMicrophone() } label: {
                Image(systemName: call.paused ? "mic.slash.fill" : "mic.fill")
                    .frame(width: 44, height: 44)
            }.buttonStyle(.plain)
                .accessibilityLabel(call.paused ? "打开通话麦克风" : "关闭通话麦克风")
                .accessibilityHint("保留本次通话和当前页面")
                .disabled(!call.active || call.inBackground || model.locked || !model.authenticated)
            Button { model.endLiveCall() } label: {
                Image(systemName: "phone.down.fill").foregroundStyle(.white)
                    .frame(width: 44, height: 44).background(.red, in: Circle())
            }.buttonStyle(.plain).accessibilityLabel("挂断通话")
        }.padding(10).nexusGlass(radius: 18)
    }
}
#endif
