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
    @ObservedObject private var agentHandoff:VoiceAgentHandoff
    @State private var showAgentHandoff=false
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    @State private var showBackgroundTasks = false
    @State private var showActivityObserver = false
    @State private var activityChoices: [LiveCallController.ObservedTaskChoice] = []
    @State private var loadingActivity = false
    @State private var showCapturePath = false
    @State private var showTiming = false
    @State private var showVoiceChoices=false
    @State private var consentCloudVoice:String?
    @State private var capturePathMessage = ""
    @AppStorage("dot.face") private var storedPersona = Data()
    @AppStorage("accentIndex") private var voiceThemeIndex=0
    @AppStorage("nexus.customAccentHex") private var voiceThemeHex=""
    @AppStorage("nexus.theme.followDot") private var voiceThemeFollowsDot=NexusThemePalette.initialFollowDot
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
        self.agentHandoff=call.agentHandoff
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
                if call.mode=="dot" {
                    Button("交给后台") {showAgentHandoff=true}
                }
                Button("音色 · "+call.displayedVoice) {showVoiceChoices=true}
                Menu("高级诊断") {
                Button("通话响应时间") { showTiming = true }
                Button("查看当前音频路径") {
                    capturePathMessage = input.capturePathReadback()
                    showCapturePath = true
                }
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
                )).disabled(call.privacyProtected || call.usingAppAudio || call.systemStartupFailed)
                if call.usingAppAudio || call.systemStartupFailed {
                    Text("非系统通话不会在锁屏或后台继续。")
                } else if call.privacyProtected {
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
        let tint:Color
        if voiceThemeFollowsDot,let hue=backgroundHue,NexusThemePalette.dotPigments.indices.contains(hue){
            tint=NexusThemePalette.color(NexusThemePalette.dotPigments[hue])
        }else if voiceThemeFollowsDot{tint=Color.nexusThemePigment}
        else{tint=NexusThemePalette.orbTint(preset:voiceThemeIndex,customHex:voiceThemeHex,followDot:false,persona:Persona())}
        return NexusPhoneFlowOrb(tint:tint, level:call.speaking ? call.playbackMeter:(input.active && !call.paused ? call.microphoneMeter:0),active:call.connectedAt != nil)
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
            // Initial TTS 3.0 consent used to be hidden behind the overflow
            // menu; without it the microphone intentionally never starts.
            // This button only opens the existing picker and consent dialog.
            if !call.systemStartupFailed && !call.cloudVoiceReady && !call.voiceCatalogLoading {
                if !call.cloudVoices.isEmpty {
                    Text(call.cloudSpeechAllowed ? "请选择本次通话的豆包音色。" : "需选择音色并确认豆包语音合成权限后才能开始语音通话。")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button(call.cloudSpeechAllowed ? "选择通话音色" : "选择音色并授权") {
                        showVoiceChoices=true
                    }.buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("livecall.voiceConsent")
                        .frame(minHeight:44)
                } else if !call.voiceChoicesNote.isEmpty {
                    Text(call.voiceChoicesNote).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("查看豆包语音配置 / 重试") {showVoiceChoices=true}
                        .buttonStyle(.bordered).accessibilityIdentifier("livecall.voiceConfig")
                        .frame(minHeight:44)
                }
            }
            if call.mode=="dot" {
                if agentHandoff.proposal != nil {
                    Button("后台任务待确认 · 继续通话") {showAgentHandoff=true}
                        .accessibilityHint("可说确认后台任务，或点开检查草稿。")
                        .font(.footnote).foregroundStyle(.secondary).frame(minHeight:44)
                } else if !agentHandoff.status.isEmpty {
                    Button(agentHandoff.status) {showAgentHandoff=true}
                        .font(.footnote).foregroundStyle(.secondary).frame(minHeight:44)
                }
            }
            if call.usingAppAudio {
                Label("App 内语音（非系统通话）",systemImage:"waveform").font(.caption).foregroundStyle(.secondary)
            }
            if call.systemStartupFailed {
                if let reason=call.notice {Text(reason).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)}
                if call.canOfferAppAudio {
                    Button("继续 App 内豆包语音（非系统通话）") {call.startAppCallAfterSystemFailure()}
                        .buttonStyle(.bordered).accessibilityIdentifier("livecall.inapp")
                }
            }
            if input.permissionDenied || call.systemMicrophoneDenied, let settings = URL(string: UIApplication.openSettingsURLString) {
                Button("打开系统设置，检查语音权限") { openURL(settings) }.frame(minHeight:44)
            }
            if call.backgroundAllowed {
                Label("允许后台通话", systemImage:"mic.fill").font(.caption).foregroundStyle(.secondary)
            }
            // Recoverable diagnostics stay in the existing detail panel.
            // A failed turn or unresolved voice failure remains reachable
            // without painting technical red strings over the call surface.
            if let issue=call.problem, !issue.isEmpty {
                Button("本轮未完成 · 查看详情") {transcriptExpanded=true}
                    .font(.footnote).foregroundStyle(.secondary).frame(minHeight:44)
            }
            if cloud.problemNeedsAttention {
                Button("朗读未完成 · 查看详情") {transcriptExpanded=true}
                    .font(.footnote).foregroundStyle(.secondary).frame(minHeight:44)
            }
            if !call.provisionalReview.isEmpty || !call.failedPhrase.isEmpty || call.heldForStop {
                Button("有待确认的文字或任务") { transcriptExpanded=true }
                    .font(.footnote).foregroundStyle(.secondary).frame(minHeight:44)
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
                .disabled(call.systemStartupFailed)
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
        .tint(Color.nexusTextPrimary)
        .onChange(of: storedPersona, initial: true) { _, data in
            backgroundHue = Persona.read(data).hue
        }
        .interactiveDismissDisabled(true)
        .sheet(isPresented:$showAgentHandoff) {
            VoiceAgentHandoffPanel(handoff:agentHandoff,offerLast:{call.offerLastPhraseForAgent()},continueAsChat:{call.continueProposalAsChat()})
        }
        .sheet(isPresented:$showVoiceChoices) {
            NavigationStack {
                List {
                    Section("下一轮音色") {
                        Text(call.displayedVoice).font(.headline)
                        Text(call.voiceReadback).font(.footnote).foregroundStyle(.secondary)
                        Text("本轮继续播放；所选模型和音色下轮生效。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Section("豆包语音模型与音色") {
                        ForEach(call.cloudModelChoices) {model in
                            Button {call.chooseCloudModel(model.id)} label: {
                                Label(model.name,systemImage:call.cloudVoiceModel == model.id ? "checkmark.circle.fill":"waveform")
                            }
                        }
                        if !call.cloudSpeechAllowed {Text("选择豆包音色后可在本页确认按量语音合成权限。").font(.footnote).foregroundStyle(.secondary)}
                        ForEach(call.cloudVoices) { voice in
                            Button {if call.cloudSpeechAllowed {call.chooseCloudVoice(voice.id)}else{consentCloudVoice=voice.id}} label: {
                                VStack(alignment:.leading) {
                                    Text(voice.name)
                                    Text(voice.id).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                        if call.cloudVoices.isEmpty {Text("当前服务器未提供可选择的云端音色。").font(.footnote)}
                        Button("重新读取服务器音色") {Task {await call.loadVoiceChoices()}}
                    }
                    if !call.voiceChoicesNote.isEmpty {Text(call.voiceChoicesNote).font(.footnote)}
                }
                .navigationTitle("通话音色")
                .toolbar {ToolbarItem(placement:.confirmationAction){Button("完成"){showVoiceChoices=false}}}
                .task {await call.loadVoiceChoices()}
                .confirmationDialog("允许豆包语音合成？",isPresented:Binding(get:{consentCloudVoice != nil},set:{if !$0{consentCloudVoice=nil}}),titleVisibility:.visible) {
                    Button("允许并选择音色") {if let id=consentCloudVoice {call.grantCloudSpeechConsent(id)};consentCloudVoice=nil}
                    Button("取消",role:.cancel){consentCloudVoice=nil}
                }message:{Text("后续语音回复的文字将经服务器交给豆包合成，可能按量计费。聊天模型保持不变。")}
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

/// A small native gradient mesh, not a pulse, scale or image sequence.
/// The ambient flow is decorative; only measured energy changes its rate.
struct NexusPhoneFlowOrb: View {
    var tint:Color
    var level:Double
    var active=true
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("nexus.reduceMotion") private var appReduceMotion=false
    @State private var lowPower=ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var drive=NexusFluidDrive()
    private var running:Bool {
        active && scenePhase == .active && !systemReduceMotion && !appReduceMotion && !lowPower
    }
    private var dark:Bool {colorScheme == .dark}
    private func update() {
        drive.update(target:level,running:running,at:ProcessInfo.processInfo.systemUptime)
    }
    private func mesh(_ sample:NexusFluidDrive.Sample) -> some View {
        let vertices=NexusFluidField.mesh(sample)
        let points=vertices.map { SIMD2<Float>(Float($0.x), Float($0.y)) }
        // Resolve the user's actual palette once for this small frame, then
        // mix every vertex against an opaque pearl base; no stacked blur
        // surfaces or translucency work. Contrasting bases are theme-aware.
        let color=UIColor(tint).resolvedColor(with:UITraitCollection(userInterfaceStyle:dark ? .dark:.light))
        var r:CGFloat=0.91,g:CGFloat=0.24,b:CGFloat=0.49,alpha:CGFloat=1
        if !color.getRed(&r,green:&g,blue:&b,alpha:&alpha) {
            var white:CGFloat=0
            if color.getWhite(&white,alpha:&alpha){r=white;g=white;b=white}
        }
        let baseR=dark ? 0.23:0.995
        let baseG=dark ? 0.19:0.974
        let baseB=dark ? 0.24:0.966
        let colors=vertices.map { vertex -> Color in
            let m=vertex.pigment*(dark ? 0.78:0.70)*(reduceTransparency ? 0.90:1.0)
            return Color(red:baseR*(1-m)+Double(r)*m,
                         green:baseG*(1-m)+Double(g)*m,
                         blue:baseB*(1-m)+Double(b)*m)
        }
        return MeshGradient(width:NexusFluidField.side,height:NexusFluidField.side,
                            points:points,colors:colors,background:.clear,smoothsColors:true,colorSpace:.perceptual)
    }
    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/30.0,paused:!running)) { _ in
            let snapshot=drive.sample(at:ProcessInfo.processInfo.systemUptime)
            mesh(snapshot)
                .aspectRatio(1,contentMode:.fit)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.055),lineWidth:0.7))
        }
        .onAppear {update()}
        .onChange(of:level,initial:true){_,_ in update()}
        .onChange(of:running,initial:true){_,_ in update()}
        .onReceive(NotificationCenter.default.publisher(for:.NSProcessInfoPowerStateDidChange)){_ in
            lowPower=ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onDisappear { drive.update(target:0,running:false,at:ProcessInfo.processInfo.systemUptime) }
        .accessibilityHidden(true).allowsHitTesting(false)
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
