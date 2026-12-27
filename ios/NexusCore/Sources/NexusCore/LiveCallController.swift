#if os(iOS)
import SwiftUI
import AVFoundation
import Combine

/// Audio and request lifetime are owned by AppModel, not a transient sheet.
/// Only explicit begin creates the microphone task. Minimizing cannot start
/// another engine or duplicate a pending turn.
@MainActor
final class LiveCallController: ObservableObject, Identifiable {
    private static var audioOwner: UUID?
    static var ownsAudio: Bool { audioOwner != nil }
    let id = UUID()
    let model: AppModel
    let q: QuickStore
    let mode: String
    let provider: String
    let cloud = VoiceQueue()
    let input = NexusDictation()
    let backgroundTasks = VoiceBackgroundClient()
    let agentHandoff:VoiceAgentHandoff
    private var pureChatRoute:VoiceRouteIdentity?
    private var usesPureDotLane:Bool {mode == "dot"}
    private var lastPurePhrase=""
    private var bypassTaskIntentOnce=false
    @Published private(set) var pureChatNotice=""
    private var speaker = DuplexLocalSpeaker()
    private var useCloud: Bool
    struct VoiceChoice:Decodable,Identifiable,Equatable {let id:String;let name:String}
    private struct CloudVoices:Decodable {let configured:Bool;let speaker:String;let resource:String?;let voices:[VoiceChoice]?}
    @Published private(set) var cloudVoices=[VoiceChoice]()
    @Published private(set) var defaultCloudVoice=""
    @Published private(set) var nextCloudVoice:String?
    @Published private(set) var nextLocalVoice:String?
    @Published private(set) var voiceChoicesNote=""
    var displayedVoice: String {
        if nextTurnUsesCloud {
            let id=nextCloudVoice ?? defaultCloudVoice
            return "豆包 · " + (cloudVoices.first(where:{$0.id==id})?.name ?? (id.isEmpty ? "服务器音色待核验":id))
        }
        let p=Persona.read(UserDefaults.standard.data(forKey:"dot.face") ?? Data())
        let id=nextLocalVoice ?? p.localVoiceID ?? UserDefaults.standard.string(forKey:"nexus.voice.local.id")
        return "本机 · " + (id.flatMap{AVSpeechSynthesisVoice(identifier:$0)?.name} ?? "系统选择")
    }
    func loadVoiceChoices() async {
        guard active,!model.locked,privacyPermits,cloudSpeechAllowed else {return}
        do {
            let result=try await model.client.decode(CloudVoices.self,path:"api/nexus/speech")
            guard active,!model.locked,privacyPermits,cloudSpeechAllowed,model.serverURL==serverAtStart,model.cookie==credentialAtStart else {return}
            defaultCloudVoice=result.configured ? result.speaker:""
            cloudVoices=result.configured ? result.voices ?? [.init(id:result.speaker,name:"服务器默认音色")]:[]
            voiceChoicesNote=result.configured ? "" : "尚未配置豆包语音"
        } catch {if active {voiceChoicesNote="无法读取服务器音色"}}
    }
    func chooseCloudVoice(_ id:String) {
        guard active,!model.locked,privacyPermits,cloudSpeechAllowed,cloudVoices.contains(where:{$0.id==id}) else {return}
        nextCloudVoice=id;nextTurnUsesCloud=true
        voiceChoicesNote="从下一轮回复起使用，不打断正在播放的语音。"
    }
    func chooseLocalVoice(_ id:String) {
        guard active,!model.locked,privacyPermits,AVSpeechSynthesisVoice(identifier:id) != nil else {return}
        nextLocalVoice=id;nextTurnUsesCloud=false
        speaker.nextVoiceID=id
        voiceChoicesNote="从下一轮回复起使用，不打断正在播放的语音。"
    }
    @Published private(set) var nextTurnUsesCloud: Bool
    var cloudSpeechAllowed: Bool { UserDefaults.standard.bool(forKey: "useDoubaoVoice") }
    func selectNextSpeechOutput(cloud requested: Bool) {
        guard active, !model.locked, !inBackground, privacyPermits, model.authenticated else { return }
        guard !requested || cloudSpeechAllowed else {
            notice = "请先在语音与朗读设置中明确允许豆包按字符合成。"
            return
        }
        nextTurnUsesCloud = requested
        notice = requested ? "下一轮回复将使用豆包朗读；不更换聊天模型。" : "下一轮回复将使用本机朗读。"
    }
    private let modelRouteAtStart: VoiceRouteIdentity
    private let modelLabelAtStart: String
    private var pendingDispatch = VoicePendingDispatch()
    private let serverAtStart: String
    private let credentialAtStart: String?
    private var boundSession: String?
    private let quickThreadAtStart: UUID
    private var subscriptions = Set<AnyCancellable>()
    private var engineTask: Task<Void, Never>?
    private var authorizationTask: Task<Void, Never>?
    private var started = false
    private var startedAt = Date()
    @Published private(set) var connectedAt:Date?
    private var greetingResolved=false
    private var recoveryGeneration: UUID?
    private var activePhrase: String?
    @Published private(set) var canRestorePreviousDraft = false
    var onEnded: ((UUID) -> Void)?

    @Published private(set) var lifecycle = VoiceCallLifecycle()
    var active: Bool { lifecycle.active }
    var inBackground: Bool { lifecycle.inBackground }
    var backgroundAllowed: Bool { lifecycle.backgroundAllowed }
    @Published var saveTranscript = false {
        didSet {
            if saveTranscript && privacyProtected {
                saveTranscript = false
                notice = "受保护会话不会另存到普通通话记录。"
            }
            if !saveTranscript { transcript.removeAll() }
        }
    }
    private var privacyScope: String {
        if mode == "dot" { return "hermes" }
        if mode == "provider" { return "provider:" + provider }
        return "quick"
    }
    private var privacySession: String? {
        mode == "quick" ? quickThreadAtStart.uuidString : boundSession
    }
    var privacyProtected: Bool { model.chatPrivacyProtected(privacyScope, privacySession) }
    private var privacyPermits: Bool { model.chatPrivacyPermits(privacyScope, privacySession) }
    private var transcript: [LocalCallTranscript] = []
    private var toolFeedback = VoiceToolFeedbackGate()
    private var completedTurns = 0
    private var interruptions = 0
    @Published private(set) var timing = VoiceResponseTiming()
    private var clockNow: Double { ProcessInfo.processInfo.systemUptime }

    @Published private var capture = DuplexCaptureBuffer()
    var capturedPhrase: String { capture.phrase }
    private var enqueued = ""
    private var replyRevision = VoiceReplyRevisionGate()
    @Published private(set) var paused = false
    private var audioSuspended = false
    @Published private(set) var reply = ""
    @Published private(set) var queuedPhrase = ""
    private var queuedManually = false
    private var queuedFinalForVoice=false
    private var nextPhraseWasFinal=false
    @Published var typedDraft = ""
    // Interrupted microphone hypotheses are short-lived and never enter the
    // recovery vault, transcript/history or a model request without approval.
    @Published private(set) var provisionalReview = ""
    @Published private(set) var dispatching = false
    @Published private(set) var cancelPending = false
    @Published private(set) var heldForStop = false
    private var pendingDotStop: (sid: String, request: UUID)?
    @Published private var verificationTask: Task<Void, Never>?
    var requiresVerification: Bool { pendingDotStop != nil }
    var verifying: Bool { verificationTask != nil }
    @Published private(set) var failedPhrase = ""
    private var turn = UUID()
    private var requestTask: Task<Void, Never>?
    private var endpointTask: Task<Void, Never>?
    private var cancellationTask: Task<Void, Never>?
    private var bargedThisCapture = false
    @Published private(set) var speaking = false
    @Published private(set) var observedSession: String?
    @Published private(set) var observedActivityStatus = ""
    private var activityObservation: VoiceActivityObservation?
    private var activityAnnouncement: String?
    @Published var notice: String?
    @Published private(set) var route = NexusDuplexRoute.automatic
    @Published private(set) var microphoneMeter = 0.0
    @Published private(set) var playbackMeter = 0.0
    @Published private(set) var currentRoute = ""
    @Published private(set) var cloudPlaybackTime = ""
    @Published private(set) var currentSpokenWord = ""
    @Published private var phaseSnapshot = ""
    var canInterrupt: Bool { dispatching || speaker.playing || cloud.playing }
    var modelLabel: String { modelLabelAtStart }

    private static func modelRoute(model: AppModel, mode: String, provider: String) -> VoiceRouteIdentity {
        switch mode {
        case "dot":
            let choice = model.dotRoute
            return VoiceRouteIdentity(provider: choice.provider, model: choice.model, effort: choice.effort, endpoint: model.provider(choice.provider)?.base_url ?? "")
        case "quick":
            let q = model.quickStore
            return VoiceRouteIdentity(provider: q.provider, model: q.model, effort: q.effort, endpoint: model.provider(q.provider)?.base_url ?? "")
        default:
            let configured = model.provider(provider)
            let selected = model.providerCurrentSessionInfo(provider)?.model ?? configured?.selected_model ?? configured?.models?.first ?? ""
            return VoiceRouteIdentity(provider: provider, model: selected, effort: "", endpoint: configured?.base_url ?? "")
        }
    }

    private var modelRouteMatches: Bool {
        Self.modelRoute(model: model, mode: mode, provider: provider) == modelRouteAtStart
    }

    init(model: AppModel, mode: String = "dot", provider: String = "") {
        self.model = model
        let chat = mode == "dot" ? QuickStore():model.quickStore
        self.q=chat
        self.agentHandoff=VoiceAgentHandoff(model:model,target:model.dotSessionId)
        self.mode = mode
        self.provider = provider
        let allowsCloud = UserDefaults.standard.bool(forKey: "useDoubaoVoice")
        self.useCloud = allowsCloud
        self.nextTurnUsesCloud = allowsCloud
        self.modelRouteAtStart = Self.modelRoute(model: model, mode: mode, provider: provider)
        self.modelLabelAtStart = mode == "dot" ? "Dot · " + model.dotRoute.label : (mode == "quick" ? shortModel(model.quickStore.model) : model.providerName(provider))
        self.serverAtStart = model.serverURL
        self.credentialAtStart = model.cookie
        self.quickThreadAtStart = chat.current.id
        self.boundSession = mode == "dot" ? model.dotSessionId : model.providerCurrentSession[provider]
        if mode == "dot" {
            q.current.temporary=true
            q.caps=model.quickStore.caps
            configurePureProvider(self.modelRouteAtStart.provider,self.modelRouteAtStart.model)
        }
    }

    private func configurePureProvider(_ provider:String,_ selected:String) {
        guard usesPureDotLane,let remote=model.provider(provider),remote.isConfigured,remote.isEnabled,
              !selected.isEmpty,(remote.models ?? []).contains(selected),let base=remote.base_url else {
            pureChatRoute=nil
            pureChatNotice="尚未选择可直连的纯聊模型；请在通话菜单明确选用现有短对话模型。"
            return
        }
        q.provider=provider;q.model=selected
        let declared=q.caps[provider]?[selected] ?? []
        q.effort=declared.contains("none") ? "none":(declared.contains("no_think") ? "no_think":"")
        pureChatRoute=VoiceRouteIdentity(provider:provider,model:selected,effort:q.effort,endpoint:base)
        pureChatNotice=""
    }
    var pureProviderReady:Bool {
        guard let p=pureChatRoute,let remote=model.provider(p.provider),remote.isConfigured,remote.isEnabled else {return false}
        return (remote.models ?? []).contains(p.model) && remote.base_url==p.endpoint &&
            q.provider==p.provider && q.model==p.model && q.effort==p.effort
    }
    var pureChatLabel:String {pureProviderReady ? "纯聊 · "+q.model:"纯聊模型未选择"}
    func chooseQuickVoiceProvider() {
        guard usesPureDotLane,active,!inBackground,!model.locked,privacyPermits,!dispatching,!q.busy,q.current.rows.isEmpty else {return}
        q.caps=model.quickStore.caps
        configurePureProvider(model.quickStore.provider,model.quickStore.model)
    }
    func continueProposalAsChat() {
        guard usesPureDotLane,active,!inBackground,!model.locked,privacyPermits,let draft=agentHandoff.proposal else {return}
        agentHandoff.discard();bypassTaskIntentOnce=true
        queuedPhrase = [queuedPhrase,draft.text].filter{!$0.isEmpty}.joined(separator:" ")
        queuedManually=true
    }
    func offerLastPhraseForAgent() {
        guard usesPureDotLane,active,!inBackground,!model.locked,privacyPermits,!lastPurePhrase.isEmpty else {return}
        agentHandoff.propose(lastPurePhrase)
    }

    func start() {
        guard !started, Self.audioOwner == nil, model.authenticated, model.cookie != nil, !model.locked, privacyPermits, modelRouteMatches else { return }
        NexusReplyReader.shared.stop()
        guard NexusAudioLease.claim(id) else {
            let error = "其他录音、听写或试听正在使用音频，请先结束。"
            if mode == "quick" { q.error = error }
            else if mode == "provider" { model.providerError = error }
            else { model.dotError = error }
            return
        }
        guard lifecycle.begin() else { NexusAudioLease.release(id); return }
        Self.audioOwner = id
        recoveryGeneration = VoiceRecoveryVault.shared.bind(model)
        refreshRecoveryAvailability()
        started = true
        startedAt = Date()
        if usesPureDotLane {
            q.$pending.dropFirst().sink { [weak self] value in
                guard let self,self.active,self.dispatching,self.q.run==self.turn,!value.isEmpty else {return}
                self.speak(value,final:false)
            }.store(in:&subscriptions)
        }
        input.$event.sink { [weak self] event in
            if let event { self?.receive(event) }
        }.store(in: &subscriptions)
        model.$authenticated.dropFirst().sink { [weak self] loggedIn in
            if !loggedIn { self?.end(reason: "认证失效", stopRemote: false) }
        }.store(in: &subscriptions)
        model.$locked.dropFirst().sink { [weak self] locked in
            if locked { self?.provisionalReview = ""; self?.clearActivityObservation() }
        }.store(in: &subscriptions)
        model.$eventHistoryGeneration.dropFirst().sink { [weak self] _ in
            self?.clearActivityObservation()
        }.store(in: &subscriptions)
        model.$events.dropFirst().sink { [weak self] events in
            self?.observeActivity(events)
        }.store(in: &subscriptions)
        model.$cookie.dropFirst().sink { [weak self] value in
            guard let self, value != self.credentialAtStart else { return }
            self.end(reason: "登录凭据已变化", stopRemote: false)
        }.store(in: &subscriptions)
        model.$serverURL.dropFirst().sink { [weak self] value in
            guard let self, value != self.serverAtStart else { return }
            self.end(reason: "服务器地址变化", stopRemote: false)
        }.store(in: &subscriptions)
        if mode == "dot" {
            model.$dotSessionId.sink { [weak self] sid in self?.bindSession(sid) }.store(in: &subscriptions)
        } else if mode == "provider" {
            model.$providerCurrentSession.sink { [weak self] sessions in
                guard let self else { return }
                self.bindSession(sessions[self.provider])
            }.store(in: &subscriptions)
        } else {
            q.$current.sink { [weak self] thread in
                guard let self, thread.id != self.quickThreadAtStart else { return }
                self.end(reason: "切换原会话", stopRemote: false)
            }.store(in: &subscriptions)
        }
        NexusChatPrivacy.shared.$policy.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self, self.active else { return }
            if !self.activityObservationPermitted { self.clearActivityObservation() }
            if !self.privacyPermits { self.end(reason: "会话已锁定") }
            else if self.privacyProtected { self.enforceProtectedPolicy() }
            self.refreshRecoveryAvailability()
        }.store(in: &subscriptions)
        NexusAudioDisruption.events.sink { [weak self] reason in
            guard let self, self.active else { return }
            if self.inBackground { self.end(reason: "后台音频中断或设备不可用"); return }
            if !self.audioSuspended { self.pauseForAudioLoss() }
            if reason == .servicesReset {
                // Apple invalidates pre-reset audio objects. Do not silently
                // reopen the mic: fresh capture starts only on manual resume.
                self.speaker = DuplexLocalSpeaker()
                self.notice = "系统音频已重置。可继续打字；要收音请手动打开麦克风。"
            }
        }.store(in: &subscriptions)
        authorizationTask = Task { [weak self] in
            guard let self else { return }
            await self.monitorAuthorization()
        }
        engineTask = Task { [weak self] in
            guard let self else { return }
            await self.runCall()
        }
    }

    /// A valid long-running SSE connection alone does not prove that the
    /// server login has not since expired/revoked. Lightweight status only,
    /// no paid model call, independent from the audio loop.
    private func monitorAuthorization() async {
        while active && !Task.isCancelled {
            do {
                try await Task.sleep(nanoseconds: 60_000_000_000)
                guard active, !Task.isCancelled, model.serverURL == serverAtStart,
                      model.cookie == credentialAtStart else { return }
                let (data, _) = try await model.client.raw("api/me", timeout: 3)
                guard active, !Task.isCancelled, model.cookie == credentialAtStart else { return }
                if try JSONDecoder().decode(MeResponse.self, from: data).authenticated == false {
                    model.handleUnauthorized(); return
                }
            } catch let error as APIError where error.statusCode == 401 {
                if active, !Task.isCancelled, model.cookie == credentialAtStart { model.handleUnauthorized() }
                return
            } catch {
                if Task.isCancelled { return }
                // Connectivity loss is not proof of authentication revocation.
            }
        }
    }

    private func bindSession(_ sid: String?) {
        guard active else { return }
        if let boundSession, sid != boundSession {
            // Never send stop to a different user-selected session.
            end(reason: "切换原会话", stopRemote: false)
            return
        } else if boundSession == nil, let sid { boundSession = sid }
        if !privacyPermits { end(reason: "会话已锁定") }
        else if privacyProtected { enforceProtectedPolicy() }
        refreshRecoveryAvailability()
    }

    var backgroundTasksAvailable: Bool {
        VoiceBackgroundPolicy.permits(active: active, inBackground: inBackground, authenticated: model.authenticated, locked: model.locked, privacyPermits: privacyPermits, protected: privacyProtected, mode: mode, hasSession: privacySession != nil)
    }

    func openBackgroundTasks() async {
        guard backgroundTasksAvailable, let sid = privacySession else { return }
        await backgroundTasks.open(model: model, scope: privacyScope, session: sid, call: id, willSubmit: { [weak self] in
            guard let self, self.backgroundTasksAvailable, self.privacySession == sid,
                  !self.audioSuspended, !self.dispatching, !self.streaming, !self.cancelPending,
                  !self.speaker.playing, !self.cloud.playing, self.capture.phrase.isEmpty,
                  self.queuedPhrase.isEmpty, self.microphoneMeter < 0.20 else { return }
            // Local, content-free and no paid TTS. Never interrupt the user's
            // sentence or another answer in order to acknowledge dispatch.
            self.speakLocally("收到，我来提交这项后台任务。")
        }) { [weak self] in
            guard let self else { return false }
            return self.backgroundTasksAvailable && self.privacySession == sid
        }
    }

    private func enforceProtectedPolicy() {
        if backgroundTasks.hasBinding { backgroundTasks.close() }
        if lifecycle.backgroundAllowed { allowBackground(false) }
        if saveTranscript { saveTranscript = false }
        transcript.removeAll()
    }

    func minimize() { lifecycle.minimize() }
    func resume() {
        guard privacyPermits else { end(reason: "会话已锁定"); return }
        lifecycle.resume()
    }
    var canObserveActivity: Bool {
        active && model.authenticated && !model.locked && !inBackground && !privacyProtected && privacyPermits &&
            modelRouteMatches && model.serverURL == serverAtStart && model.cookie == credentialAtStart
    }
    private var activityObservationPermitted: Bool {
        guard canObserveActivity, let sid = observedSession else { return false }
        return model.chatPrivacyPermits("dsh", sid) && !model.chatPrivacyProtected("dsh", sid)
    }

    func clearActivityObservation() {
        activityObservation = nil
        activityAnnouncement = nil
        observedSession = nil
        observedActivityStatus = ""
    }

    struct ObservedTaskChoice: Identifiable {
        let id: String
        let title: String
        let fetchedAt: Int
        let eventGeneration: UUID
    }

    /// Read the existing authenticated task inventory only. Select only DSH
    /// running conversation rows with exact event-store identity and explicit
    /// terminal evidence. Other sources' job semantics are not interchangeable.
    func observedTaskChoices() async -> [ObservedTaskChoice] {
        guard canObserveActivity else { return [] }
        let generation = model.eventHistoryGeneration
        let result = await model.fetchTasksV2()
        guard canObserveActivity, generation == model.eventHistoryGeneration, !Task.isCancelled, let data = result.value,
              let fetched = data.fetched_at, fetched > 0, data.errors?["dsh"] == nil else { return [] }
        return (data.tasks ?? []).filter {
            $0.agent == "dsh" && $0.kind == "session" && $0.status == "running" &&
            $0.session_agent == "dsh" && $0.session_id == $0.id && !$0.id.isEmpty &&
            model.chatPrivacyPermits("dsh", $0.id) && !model.chatPrivacyProtected("dsh", $0.id)
        }.prefix(20).map { .init(id: $0.id, title: $0.title ?? "DSH 会话", fetchedAt: fetched, eventGeneration: generation) }
    }

    func observeExistingTask(_ choice: ObservedTaskChoice) {
        guard canObserveActivity, model.eventConnected, choice.eventGeneration == model.eventHistoryGeneration,
              model.chatPrivacyPermits("dsh", choice.id),
              !model.chatPrivacyProtected("dsh", choice.id) else { return }
        clearActivityObservation()
        observedSession = choice.id
        observedActivityStatus = "等待所选 DSH 会话的新终态回执"
        activityObservation = VoiceActivityObservation(agent: "dsh", id: choice.id,
            afterSequence: model.lastEventSeq, afterTimestamp: choice.fetchedAt)
    }

    private func observeActivity(_ events: [TaskEvent]) {
        guard activityObservationPermitted, var watching = activityObservation else { return }
        for ev in events {
            if watching.observe(agent: ev.agent, id: ev.task_id, sequence: ev.seq, timestamp: ev.ts,
                type: ev.type, evidence: ev.data?.objectValue?["evidence"]?.stringValue,
                reason: ev.data?.objectValue?["reason"]?.stringValue), let label = watching.terminal {
                let neutral = "所选 DSH 会话" + label + "，可查看活动详情。"
                observedActivityStatus = neutral
                activityAnnouncement = neutral
                break
            }
        }
        activityObservation = watching
    }

    func allowBackground(_ allowed: Bool) {
        guard !allowed || !privacyProtected else {
            notice = "受保护会话不允许后台或锁屏通话。"
            return
        }
        lifecycle.allowBackground(allowed)
        if !allowed && inBackground { end(reason: "后台通话已撤权") }
    }

    func sceneChanged(_ phase: ScenePhase) {
        guard active else { return }
        if phase == .background {
            clearActivityObservation()
            provisionalReview = ""
            if privacyProtected {
                end(reason: "受保护会话离开前台")
                return
            }
            if !lifecycle.enterBackground() { end(reason: "未允许后台通话") }
            else if (!input.active && !paused) || input.captureEngineLost { end(reason: "后台麦克风未运行") }
        } else if phase == .active {
            lifecycle.enterForeground()
            refreshRecoveryAvailability()
        }
    }

    func confirmNewSpeechAfterUnconfirmedStop() {
        guard heldForStop, pendingDotStop == nil else { return }
        heldForStop = false
        notice = nil
    }

    private func remember(_ role: String, _ text: String) {
        guard saveTranscript, !privacyProtected else { return }
        transcript.append(LocalCallTranscript(role: role, text: text))
        if transcript.count > 100 { transcript.removeFirst(transcript.count - 100) }
    }

    var streaming: Bool {
        if mode == "quick" || usesPureDotLane { return q.busy }
        if mode == "provider" { return model.providerStreaming[provider] == true }
        return model.dotStreaming || model.dotPreparing
    }
    var output: String {
        // A chat text request can outlive or replace ours. Its stream must not
        // become an unrelated live caption or be read aloud by this call.
        guard dispatching, modelRouteMatches, ownsModelRequest(turn) else { return "" }
        if mode == "quick" || usesPureDotLane { return q.pending }
        if mode == "provider" { return model.providerPendingText[provider] ?? "" }
        return model.dotPendingText
    }
    var problem: String? {
        if mode == "quick" || usesPureDotLane { return q.error }
        if mode == "provider" { return model.providerError }
        return model.dotError
    }
    private var rows: [ChatMessage] {
        if mode == "quick" || usesPureDotLane { return q.current.rows }
        if mode == "provider" { return model.providerMessages[provider] ?? [] }
        return model.dotMessages
    }
    var phase: String {
        if let issue = input.problem { return issue }
        if cancelPending { return "正在停止上一轮 · " + (paused ? "麦克风已关闭" : "仍可说话") }
        if heldForStop { return "等待服务器确认停止 · 语音已保留" }
        if speaking { return paused ? "讲解中 · 麦克风已关闭" : "讲解中 · 可以插话" }
        if dispatching || streaming { return paused ? "正在思考 · 麦克风已关闭" : "正在思考 · 可以插话" }
        if speaker.playing || cloud.playing { return "准备朗读" }
        if paused { return "麦克风已关闭" }
        return input.active ? "在听" : "准备麦克风"
    }
    var avatarMood: DotMood {
        if speaking { return .speaking }
        if cancelPending || heldForStop { return .thinking }
        if let issue = input.problem, !issue.isEmpty { return .error }
        if dispatching || streaming {
            let state = mode == "quick" || usesPureDotLane ? q.status :
                (mode == "provider" ? model.providerPendingStatus[provider] : model.dotPendingStatus)
            return DotMood.resolve(active: true, status: state)
        }
        if speaker.playing || cloud.playing { return .thinking }
        if input.active && !paused { return .listening }
        if let problem, !problem.isEmpty { return .error }
        return .idle
    }
    private func runCall() async {
        NexusReplyReader.shared.stop()
        // A TTS failure falls back to Apple synthesis only for the not-yet-played
        // text. Recognition stays local and no second billable API is requested.
        cloud.unauthorized = { [weak self] in self?.model.handleUnauthorized() }
        cloud.canPlay = { [weak self] in
            guard let self else { return false }
            return self.active && self.modelRouteMatches && self.cloudSpeechAllowed && !self.audioSuspended && self.model.authenticated && self.privacyPermits && NexusAudioLease.owns(self.id) && (!self.inBackground || !self.privacyProtected)
        }
        cloud.fallback = { [weak self] value in
            guard let self, self.active else { return }
            self.speakLocally(value)
        }
        while active && !Task.isCancelled {
            guard model.authenticated, model.serverURL == serverAtStart, model.cookie == credentialAtStart else {
                end(reason: "认证或服务器发生变化", stopRemote: false)
                return
            }
            guard privacyPermits else {
                end(reason: "会话已锁定")
                return
            }
            guard modelRouteMatches else {
                end(reason: "模型路线已变化，未发送的文字仍属于原路线")
                return
            }
            if usesPureDotLane,pureChatRoute != nil,!pureProviderReady {
                end(reason:"纯聊供应商或地址已变化，未向新路线派发")
                return
            }
            if !cloudSpeechAllowed && (useCloud || nextTurnUsesCloud) {
                cloud.stop()
                useCloud = false
                nextTurnUsesCloud = false
                notice = "豆包朗读授权已关闭；后续文字使用本机朗读。"
            }
            refreshRecoveryAvailability()
            if privacyProtected {
                if inBackground { end(reason: "受保护会话不在前台"); return }
                enforceProtectedPolicy()
            }
            if (inBackground || model.locked) && !paused && !input.active {
                // Never start a new microphone session or permission prompt
                // when hidden/locked. A lost session must end the call.
                end(reason: "后台麦克风已释放")
                return
            }
            // AVAudioEngine may stop after a route/system reconfiguration
            // without the speech task terminating. Do not confuse its cached
            // active flag with real microphone capture or reopen it in a loop.
            if input.captureEngineLost {
                if inBackground || model.locked { end(reason: "后台音频采集已中断"); return }
                pauseForAudioLoss()
                notice = "系统麦克风已停止，待审阅文字仍保留；请手动重新打开麦克风。"
                continue
            }
            if !paused && !input.active && input.problem == nil {
                await input.start(duplex: true, route: route, ownerID: id)
                if !active || paused { input.stop(keepSession: active); continue }
            }
            if !input.active && input.problem != nil && !paused {
                // A rejected permission or a stopped recognizer is not live input.
                // Do not loop permission prompts; one explicit unmute is one retry.
                // Leave chat/response output alone on capture-only failures.
                paused = true
                parkInputForReview()
            }
            // The microphone engine's actual readiness, not sheet appearance,
            // resolves greeting eligibility exactly once for this call identity.
            if !greetingResolved && input.active && !input.captureEngineLost && !paused {
                greetingResolved = true
                connectedAt = Date()
                if !audioSuspended && !inBackground && !model.locked && !dispatching && !streaming && !cancelPending && !heldForStop &&
                    capture.phrase.isEmpty && queuedPhrase.isEmpty && !speaker.playing && !cloud.playing {
                    speaker.captureTurnProfile()
                    useCloud = VoiceTurnSpeechOutput.cloudForNextTurn(requested: nextTurnUsesCloud, globallyAllowed: cloudSpeechAllowed)
        cloud.explicitSpeaker = useCloud ? nextCloudVoice:nil
                    let greeting = "你好，我在呢。"
                    if useCloud { cloud.append(greeting, client:model.client) }
                    else { speakLocally(greeting) }
                }
            }
            // A queued TTS HTTP request is not yet audible. The local system
            // synth reports real start/finish only; no fake output amplitude.
            let audible = (speaker.playing && !speaker.audibleText.isEmpty) || !cloud.audibleText.isEmpty
            if speaking != audible { speaking = audible }
            let word = audible && !inBackground && !model.locked ? speaker.spoken.current : ""
            if currentSpokenWord != word { currentSpokenWord = word }
            let mic = DuplexMeter.normalized(paused ? 0 : input.level, gain: 5)
            let clock = !inBackground && !model.locked ? cloud.playbackClock : nil
            let time = clock.map { "\($0.elapsed)/\($0.duration) 秒" } ?? ""
            if cloudPlaybackTime != time { cloudPlaybackTime = time }
            let playback = DuplexMeter.normalized(cloud.audibleText.isEmpty ? 0 : cloud.audioLevel, gain: 3)
            if microphoneMeter != mic { microphoneMeter = mic }
            if playbackMeter != playback { playbackMeter = playback }
            let outputs = AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portName }.joined(separator: " / ")
            if currentRoute != outputs { currentRoute = outputs }
            if phaseSnapshot != phase { phaseSnapshot = phase }
            if dispatching && streaming && !usesPureDotLane { speak(output, final: false) }
            if backgroundTasksAvailable { backgroundTasks.resumePolling() }
            if backgroundTasksAvailable && !dispatching && !streaming && !cancelPending &&
                !speaker.playing && !cloud.playing && capture.phrase.isEmpty && queuedPhrase.isEmpty,
                let notice = backgroundTasks.takeAnnouncement() {
                // A verified terminal receipt is announced only in an idle
                // foreground call. It never interrupts conversation or reads data.
                // Out-of-band task notices must not become the first response of a silent turn.
                speaker.playbackBegan = nil
                cloud.playbackBegan = nil
                timing.discardPending()
                if useCloud { cloud.append(notice, client: model.client) }
                else { speakLocally(notice) }
            }
            if observedSession != nil && !activityObservationPermitted { clearActivityObservation() }
            if activityObservationPermitted && !audioSuspended && !dispatching && !streaming && !cancelPending && !heldForStop &&
                !speaker.playing && !cloud.playing && capture.phrase.isEmpty && queuedPhrase.isEmpty,
                let neutral = activityAnnouncement {
                activityAnnouncement = nil
                speaker.playbackBegan = nil
                cloud.playbackBegan = nil
                timing.discardPending()
                // An opt-in read-only observer is outside the model request
                // and TTS billing. A spoken interruption can still stop it.
                speakLocally(neutral)
            }
            if !queuedPhrase.isEmpty && VoiceTurnIOPolicy.permitsDispatch(typed: queuedManually, muted: paused, suspended: audioSuspended) && capture.phrase.isEmpty && !streaming && !dispatching && !cancelPending && !heldForStop {
                let phrase = queuedPhrase
                let manual = queuedManually
                nextPhraseWasFinal=queuedFinalForVoice && !manual
                queuedPhrase = ""
                queuedManually = false
                queuedFinalForVoice=false
                beginTurn(phrase, manual: manual)
            }
            do { try await Task.sleep(nanoseconds: 100_000_000) } catch { break }
        }
    }

    private func receive(_ event: DuplexRecognitionEvent) {
        guard active, !paused, !input.captureEngineLost, modelRouteMatches else { return }
        // Use only currently audible text as the residual echo reference,
        // never the unspoken SSE tail. The voice-processing input is primary.
        // Native TTS has real word ranges. The cloud returns only audio and
        // a whole chunk label: latter may contain a user's NEW interruption
        // many seconds before the AI audibly reaches those words. Hardware
        // voice processing remains active for both sources.
        let reference = speaker.spoken.echo
        if event.failed {
            if let retired = capture.retireFailure(event, playback: reference) {
                endpointTask?.cancel(); endpointTask = nil
                if !inBackground, !model.locked, privacyPermits {
                    if !retired.confirmed.isEmpty { typedDraft = VoiceRecoveryDraft.merge(typedDraft, retired.confirmed) }
                    provisionalReview = String(VoiceRecoveryDraft.merge(provisionalReview, retired.uncertain).suffix(2000))
                    notice = "本机识别中断；未确认片段没有发送。"
                }
                bargedThisCapture = false
            }
            return
        }
        // A late final from the previous segment cannot shorten the timer
        // of the current partial or rotate a newer recognizer.
        guard capture.accepts(event) else { return }
        let recognizedAt = clockNow
        let updated = capture.ingest(event, playback: reference)
        guard updated || event.final else { return }
        endpointTask?.cancel()
        endpointTask = nil
        guard !capture.phrase.isEmpty else { return }
        if !bargedThisCapture && DuplexText.qualifiesForBargeIn(capture.phrase) &&
            (dispatching || streaming || speaker.playing || cloud.playing) {
            bargedThisCapture = true
            interruptTurn()
            timing.cutOff(detected: recognizedAt, stopped: clockNow)
        }

        let wait = VoiceResponseTiming.quietTime(capture.phrase, final: event.final)
        endpointTask = Task {
            // A quiet hypothesis or final segment is an utterance boundary.
            // Revisions replace the pending text; cumulative ASR is never sent
            // twice. Recognition immediately gets a fresh request after commit.
            do {
                try await Task.sleep(nanoseconds: wait)
            } catch { return }
            guard active, !paused, !Task.isCancelled, input.active, !input.captureEngineLost, modelRouteMatches else { return }
            timing.endpoint(recognized: recognizedAt, committed: clockNow)
            let phrase = capture.take()
            endpointTask = nil
            let interrupted = bargedThisCapture
            bargedThisCapture = false
            guard !phrase.isEmpty else { return }
            if DuplexText.localStop(phrase, interrupted: interrupted) {
                input.rotateSegment(ifCurrent: event.segment)
                return
            }
            if VoiceCallLifecycle.localHangup(phrase) {
                end(reason: "语音挂断")
                return
            }
            if usesPureDotLane,event.final,!interrupted,agentHandoff.proposal != nil,!agentHandoff.editorOpen,
               !speaker.playing,!cloud.playing,!dispatching,!streaming {
                switch VoiceTaskIntent.confirmation(phrase) {
                case .confirm:
                    agentHandoff.submitCurrent()
                    input.rotateSegment(ifCurrent:event.segment);return
                case .cancel:
                    agentHandoff.discard()
                    input.rotateSegment(ifCurrent:event.segment);return
                case .none:break
                }
            }
            queuedFinalForVoice=event.final && (queuedPhrase.isEmpty || queuedFinalForVoice) && !queuedManually
            queuedPhrase = [queuedPhrase, phrase].filter { !$0.isEmpty }.joined(separator: " ")
            input.rotateSegment(ifCurrent: event.segment)
        }
    }

    private var recoveryBinding: VoiceRecoveryBinding? {
        guard let generation = recoveryGeneration,
              let sid = privacySession, !sid.isEmpty else { return nil }
        return VoiceRecoveryBinding(generation: generation, server: serverAtStart, scope: privacyScope, session: sid, route: modelRouteAtStart)
    }

    private var currentConversationMatches: Bool {
        guard let sid = privacySession, !sid.isEmpty else { return false }
        if mode == "quick" { return q.current.id.uuidString == sid }
        if mode == "provider" { return model.providerCurrentSession[provider] == sid }
        return model.dotSessionId == sid
    }

    private var recoveryAccess: Bool {
        active && model.authenticated && !model.locked && model.serverURL == serverAtStart &&
            model.cookie == credentialAtStart && privacyPermits && currentConversationMatches && modelRouteMatches
    }

    private func refreshRecoveryAvailability() {
        let available: Bool
        if recoveryAccess, let key = recoveryBinding { available = VoiceRecoveryVault.shared.has(key, model: model) }
        else { available = false }
        if canRestorePreviousDraft != available { canRestorePreviousDraft = available }
    }

    private func retainRecoveryBeforeHangup() {
        guard model.authenticated, model.serverURL == serverAtStart,
              model.cookie == credentialAtStart, privacyPermits, let key = recoveryBinding else { return }
        let pending = dispatching ? pendingDispatch.recover(activePhrase ?? "") : VoiceRecoverySnapshot()
        let confirmed = capture.takeConfirmedOnly()
        // Never save an unfinished microphone hypothesis, assistant answer,
        // audio, or private transcript. The vault is memory-only for this login.
        let snapshot = VoiceRecoverySnapshot(typed: VoiceRecoveryDraft.merge(typedDraft, pending.typed),
            queued: VoiceRecoveryDraft.merge(queuedPhrase, confirmed),
            uncertain: VoiceRecoveryDraft.merge(failedPhrase, pending.uncertain))
        VoiceRecoveryVault.shared.retain(snapshot, binding: key, model: model)
    }

    func restorePreviousDraft() {
        guard recoveryAccess, let key = recoveryBinding,
              let snapshot = VoiceRecoveryVault.shared.take(key, model: model) else { refreshRecoveryAvailability(); return }
        typedDraft = VoiceRecoveryDraft.merge(typedDraft, snapshot.editable)
        failedPhrase = VoiceRecoveryDraft.merge(failedPhrase, snapshot.uncertain)
        refreshRecoveryAvailability()
        notice = snapshot.uncertain.isEmpty ? "已恢复上次未发文字，未自动发送。" : "已恢复上次未发文字与未确认语音；原请求可能已执行，请先核对会话。"
    }

    private var unsentDraft: String { VoiceRecoveryDraft.merge(typedDraft, queuedPhrase) }

    var canSaveConversationDraft: Bool {
        recoveryAccess && !dispatching && !streaming && !cancelPending && capture.phrase.isEmpty && !unsentDraft.isEmpty
    }

    func saveToConversationDraft() {
        guard canSaveConversationDraft else { notice = "会话或运行状态已变化，原文字仍保留，未加入草稿。"; return }
        let draft = unsentDraft
        // Explicit move only, never attach to a different session or overwrite
        // existing text/attachments. Uncertain delivery is excluded until the
        // user explicitly restores it into the editable draft.
        if mode == "quick" { q.current.draft = VoiceRecoveryDraft.merge(q.current.draft, draft) }
        else if mode == "provider" {
            model.setProviderDraft(VoiceRecoveryDraft.merge(model.providerDraft(for: provider), draft), for: provider)
        } else {
            model.dotDraft = VoiceRecoveryDraft.merge(model.dotDraft, draft)
        }
        typedDraft = ""
        queuedPhrase = ""
        queuedManually = false
        notice = "已加入原会话的聊天草稿，保留已有文字和附件；没有发送消息。"
    }

    /// Unconfirmed does not mean undelivered. Restore as editable text only;
    /// never silently retry, overwrite a typed draft, or switch conversation.
    func reviewInterruptedInput(adopt: Bool) {
        guard active, !inBackground, !model.locked, privacyPermits else { return }
        if adopt { typedDraft = VoiceRecoveryDraft.merge(typedDraft, provisionalReview) }
        provisionalReview = ""
    }

    func restoreFailedPhrase() {
        guard active, model.authenticated, privacyPermits, !failedPhrase.isEmpty else { return }
        typedDraft = VoiceRecoveryDraft.merge(typedDraft, failedPhrase)
        failedPhrase = ""
        notice = "已恢复为待编辑文字。原请求可能已执行，请先核对会话记录再手动发送。"
    }

    func submitTyped() {
        guard !inBackground, model.authenticated, !model.locked, privacyPermits, modelRouteMatches else { return }
        let phrase = typedDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard active, !phrase.isEmpty else { return }
        typedDraft = ""
        // A typed message is explicit consent only for that particular text,
        // not any still-changing recognition hypothesis. Offer both durations
        // of speech separately for review rather than silently throwing away
        // what the person had already said.
        typedDraft = VoiceRecoveryDraft.merge(typedDraft, retireCaptureForReview())
        bargedThisCapture = false
        input.resetRecognitionForNewPhrase()
        queuedPhrase = [queuedPhrase, phrase].filter { !$0.isEmpty }.joined(separator: " ")
        queuedManually = true
        queuedFinalForVoice=false
        interruptTurn()
    }

    private func beginTurn(_ phrase: String, manual: Bool = false) {
        let recognizedFinal=nextPhraseWasFinal;nextPhraseWasFinal=false
        guard active, privacyPermits else { return }
        guard modelRouteMatches, VoiceTurnIOPolicy.permitsDispatch(typed: manual, muted: paused, suspended: audioSuspended), !cancelPending, !heldForStop else {
            typedDraft = VoiceRecoveryDraft.merge(typedDraft, phrase)
            return
        }
        if usesPureDotLane {
            if VoiceTaskIntent.confirmation(phrase) != .none,agentHandoff.proposal != nil {
                notice="请在任务草稿中确认或取消，未派发。";return
            }
            lastPurePhrase=phrase
            let bypass=bypassTaskIntentOnce;bypassTaskIntentOnce=false
            if !bypass,let task=VoiceTaskIntent.draft(phrase) {
                let hadProposal=agentHandoff.proposal != nil
                if !agentHandoff.propose(task,voiceConfirmable:recognizedFinal) {typedDraft=VoiceRecoveryDraft.merge(typedDraft,task)}
                else if !hadProposal && !speaker.playing && !cloud.playing && !audioSuspended && !inBackground {
                    // Acknowledge the draft only, not remote execution, in the selected voice.
                    speaker.captureTurnProfile()
                    useCloud=VoiceTurnSpeechOutput.cloudForNextTurn(requested:nextTurnUsesCloud,globallyAllowed:cloudSpeechAllowed)
                    cloud.explicitSpeaker=useCloud ? nextCloudVoice:nil
                    let line="任务草稿已记下，你确认后我再交给后台。"
                    if useCloud {cloud.append(line,client:model.client)} else {speakLocally(line)}
                }
                return
            }
            if !pureProviderReady {
                typedDraft=VoiceRecoveryDraft.merge(typedDraft,phrase)
                pureChatNotice="纯聊需要已确认的直连模型；原文字已保留。"
                return
            }
        }
        stopPlayback()
        speaker.nextVoiceID=nextLocalVoice
        speaker.captureTurnProfile()
        useCloud = VoiceTurnSpeechOutput.cloudForNextTurn(requested: nextTurnUsesCloud, globallyAllowed: cloudSpeechAllowed)
        cloud.explicitSpeaker = useCloud ? nextCloudVoice:nil
        notice = nil
        reply = ""
        enqueued = ""
        replyRevision = VoiceReplyRevisionGate()
        turn = UUID()
        let request = turn
        timing.begin(request, at: clockNow)
        let observeStart: () -> Void = { [weak self] in
            guard let self, self.active, self.turn == request else { return }
            let stamp = self.clockNow
            self.timing.started(request, at: stamp)
            self.speaker.playbackBegan = nil
            self.cloud.playbackBegan = nil
        }
        speaker.playbackBegan = observeStart
        cloud.playbackBegan = observeStart
        let previous = rows.last?.id
        bargedThisCapture = false
        dispatching = true
        activePhrase = phrase
        pendingDispatch.begin()
        requestTask = Task {
            defer {
                if turn == request {
                    requestTask = nil
                    dispatching = false
                    activePhrase = nil
                }
            }
            guard active, privacyPermits, turn == request, !Task.isCancelled else { return }
            guard modelRouteMatches, VoiceTurnIOPolicy.permitsDispatch(typed: manual, muted: paused, suspended: audioSuspended) else {
                typedDraft = VoiceRecoveryDraft.merge(typedDraft, phrase)
                notice = "本轮未派发，已保留文字。"
                return
            }
            if mode == "provider", boundSession == nil {
                // Create the empty conversation with the pinned model first.
                // Otherwise sendProviderWithReceipt can await session creation
                // and resolve its model after a concurrent UI selection.
                let selected = modelRouteAtStart.model
                let created = await model.newProviderSession(provider, model: selected.isEmpty ? nil : selected)
                guard active, turn == request, !Task.isCancelled else { return }
                guard let created, created == boundSession, modelRouteMatches, privacyPermits,
                      model.providerCurrentSession[provider] == created,
                      VoiceTurnIOPolicy.permitsDispatch(typed: manual, muted: paused, suspended: audioSuspended) else {
                    typedDraft = VoiceRecoveryDraft.merge(typedDraft, phrase)
                    notice = "原模型的会话未就绪，未发送语音文字。"
                    return
                }
            }
            pendingDispatch.invoke()
            remember("user", phrase)
            let onToolDispatch: (String) -> Void = { [weak self] _ in
                guard let self else { return }
                let eligible = self.active && self.modelRouteMatches && self.privacyPermits && !self.privacyProtected && !self.audioSuspended && !self.cancelPending && self.dispatching && self.ownsModelRequest(request)
                guard let sentence = self.toolFeedback.consume(request: request, current: self.turn, eligible: eligible) else { return }
                // Use the same queue as the answer to avoid simultaneous local
                // and remote playback. This is a genuine event acknowledgement,
                // not proof that the remote tool waited until speech completed.
                if self.useCloud { self.cloud.append(sentence, client: self.model.client) }
                else { self.speakLocally(sentence) }
            }
            if mode == "quick" || usesPureDotLane {
                let grant = usesPureDotLane ? q.recipient(model,regenerating:false).map { NexusQuickHistoryGrant(recipient:$0,includeRecent:true) }:nil
                if usesPureDotLane && (!pureProviderReady || grant==nil) {
                    typedDraft=VoiceRecoveryDraft.merge(typedDraft,phrase);return
                }
                await q.send(model, historyGrant:grant,onToolDispatch: nil, requestID: request, standaloneText: phrase,voiceChatOnly:true)
            } else if mode == "provider" {
                let outcome = await model.sendProviderWithReceipt(provider, text: phrase, onToolDispatch: onToolDispatch, requestID: request, expectedSession: boundSession, consumeComposer: false)
                guard active, turn == request, !Task.isCancelled else { return }
                if outcome == .notDispatched {
                    typedDraft = VoiceRecoveryDraft.merge(typedDraft, phrase)
                    notice = "本轮未派发，文字已留在通话编辑区，不会自动发送。"
                    return
                }
                if outcome != .completed || model.providerTurns[provider] != request {
                    failedPhrase = VoiceRecoveryDraft.merge(failedPhrase, phrase)
                    notice = "无法确认本轮完整回复；请先核对会话，未重复发送。"
                    return
                }
            }
            guard active, turn == request, !Task.isCancelled else { return }
            // Browsing/refresh or another composer can replace the latest row
            // without completing this call's own request. Recheck after await;
            // streaming ownership alone cannot be used once busy becomes false.
            guard ownsFinishedRequest(request), let row = rows.last,
                  row.role == "assistant", row.id != previous, !row.interrupted,
                  let question = rows.dropLast().last, question.role == "user",
                  question.text.trimmingCharacters(in: .whitespacesAndNewlines) == phrase else {
                failedPhrase = VoiceRecoveryDraft.merge(failedPhrase, phrase)
                notice = "未确认本轮完整回复。已保留识别文字，请先核对会话历史，不会自动重复发送。"
                return
            }
            reply = row.text
            completedTurns += 1
            remember("assistant", row.text)
            speak(reply, final: true)
        }
    }

    private func speak(_ value: String, final: Bool) {
        guard active, dispatching, modelRouteMatches else { return }
        switch replyRevision.observe(value, queued: enqueued, final: final) {
        case .wait: return
        case .stopStale:
            stopPlayback() // clears local audio, remote synthesis and prefetched chunks, not the chat turn
            return
        case .announce(let stopFirst):
            if stopFirst { stopPlayback() }
            let correction = "这条回复有更正，请以最终文字为准。"
            notice = correction
            if !audioSuspended { speakLocally(correction) } // never issue a second paid request
            return
        case .append: break
        }
        // Do not replay the text-only part later if the owner resumes audio.
        if audioSuspended { enqueued = value; return }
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
        guard active, modelRouteMatches, !audioSuspended, model.authenticated, model.serverURL == serverAtStart,
              model.cookie == credentialAtStart, privacyPermits, NexusAudioLease.owns(id), !inBackground || !privacyProtected else { return }
        speaker.append(text)
    }

    private func stopPlayback() {
        speaker.playbackBegan = nil
        cloud.playbackBegan = nil
        timing.discardPending()
        cloud.stop()
        speaker.stop()
        cloudPlaybackTime = ""
        playbackMeter = 0
        currentSpokenWord = ""
        speaking = false
    }

    private func ownsFinishedRequest(_ expected: UUID) -> Bool {
        guard model.authenticated, model.serverURL == serverAtStart,
              model.cookie == credentialAtStart, privacyPermits, currentConversationMatches, modelRouteMatches else { return false }
        switch mode {
        case "quick","dot": return q.run == expected && q.error == nil
        case "provider": return model.providerTurns[provider] == expected
        default: return false
        }
    }

    private func ownsModelRequest(_ expected: UUID) -> Bool {
        guard model.authenticated, model.serverURL == serverAtStart, model.cookie == credentialAtStart else { return false }
        if mode == "quick" || usesPureDotLane { return q.current.id == quickThreadAtStart && q.run == expected && q.busy }
        if mode == "provider" {
            return model.providerTurns[provider] == expected && model.providerStreaming[provider] == true &&
                model.providerCurrentSession[provider] == boundSession
        }
        return false
    }

    func interruptTurn(record: Bool = true) {
        if record, canInterrupt { interruptions += 1 }
        stopPlayback()
        guard !cancelPending, dispatching || requestTask != nil else { return }
        let oldTask = requestTask
        let oldRequest = turn
        let interruptedPhrase = activePhrase
        let interruptedRecovery = pendingDispatch.recover(interruptedPhrase ?? "")
        activePhrase = nil
        let hadOwnedRequest = ownsModelRequest(oldRequest)
        let stoppedDot = !usesPureDotLane && mode == "dot" && hadOwnedRequest && model.dotStreaming
            ? model.dotSessionId.map { (sid: $0, request: oldRequest) } : nil
        turn = UUID()
        requestTask = nil
        dispatching = false
        // If a provider session is still being prepared, no remote request has
        // been created with our UUID yet. Cancel locally immediately and do
        // not call a generic stop on a subsequently-started user request.
        guard hadOwnedRequest else {
            oldTask?.cancel()
            if active, privacyPermits {
                typedDraft = VoiceRecoveryDraft.merge(typedDraft, interruptedRecovery.typed)
                failedPhrase = VoiceRecoveryDraft.merge(failedPhrase, interruptedRecovery.uncertain)
            }
            return
        }
        cancelPending = true
        Haptics.tick()
        cancellationTask = Task {
            // The Task can be scheduled after a hangup or conversation change.
            // Only the exact voice request may be stopped, never a new turn.
            let stillOwned = ownsModelRequest(oldRequest)
            if stillOwned {
                if mode == "quick" || usesPureDotLane { await q.cancel(model) }
                else if mode == "provider" { await model.stopProvider(provider) }
                // A different agent request in the original text session is never stopped here.
            }
            oldTask?.cancel()
            cancellationTask = nil
            cancelPending = false
            if active, !stillOwned {
                notice = "上一轮状态已变化；不会停止新的请求，请先核对会话。"
                heldForStop = true
                pendingDotStop = nil
                if let interruptedPhrase { failedPhrase = VoiceRecoveryDraft.merge(failedPhrase, interruptedPhrase) }
                return
            }
            if active, let error = problem,
               error.contains("未确认取消") || error.contains("未确认停止") || error.contains("取消尚未确认") {
                heldForStop = true
                if let interruptedPhrase { failedPhrase = VoiceRecoveryDraft.merge(failedPhrase, interruptedPhrase) }
                pendingDotStop = stoppedDot
                notice = "上一轮服务器未确认停止；新话语已保留，不会自动重发旧消息。"
                if pendingDotStop != nil { verifyStop() }
            }
        }
    }

    /// The first bounded stop check runs in AppModel. If it is still pending,
    /// poll the same request's receipt without starting a model request.
    func verifyStop() {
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
                } catch let error as APIError where error.statusCode == 401 {
                    if active && !Task.isCancelled { model.handleUnauthorized() }
                    return
                } catch {
                    if Task.isCancelled { return }
                }
            }
        }
    }

    /// Closing capture is not consent to send or discard a completed phrase.
    /// Keep it editable, never restart capture or resend automatically.
    private func retireCaptureForReview() -> String {
        endpointTask?.cancel()
        endpointTask = nil
        if !inBackground, !model.locked, model.authenticated, privacyPermits, !capture.partial.isEmpty {
            // Unfinalized ASR is explicitly labelled for review. Never place
            // it in a model request, persistent history or the hangup vault.
            provisionalReview = String(VoiceRecoveryDraft.merge(provisionalReview, capture.partial).suffix(2000))
        }
        return capture.takeConfirmedOnly()
    }

    private func parkInputForReview() {
        let confirmed = retireCaptureForReview()
        let pending = VoiceRecoveryDraft.merge(queuedPhrase, confirmed)
        if !pending.isEmpty { typedDraft = VoiceRecoveryDraft.merge(typedDraft, pending) }
        queuedPhrase = ""
        queuedManually = false
        bargedThisCapture = false
    }

    func toggleMicrophone() {
        guard active, !inBackground, model.authenticated, !model.locked, privacyPermits else { return }
        Haptics.tick()
        if paused {
            audioSuspended = false
            paused = false
            input.problem = nil
            notice = nil
        } else {
            paused = true
            parkInputForReview()
            // Muting input must not tear down the ongoing reply's audio session.
            input.stop(keepSession: true)
        }
    }

    func changeRoute(_ choice: NexusDuplexRoute) {
        guard active, !inBackground, model.authenticated, !model.locked, privacyPermits,
              choice != route || input.problem != nil else { return }
        // Route selection is never consent to unmute, including after an
        // unplug or system interruption. Apply it on the next explicit resume.
        if paused {
            route = choice
            notice = "已选择音频路线；麦克风保持关闭。下次打开麦克风时生效。"
            return
        }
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
        parkInputForReview()
        interruptTurn()
        input.stop()
        notice = "音频路线发生变化，已暂停收音和朗读。可继续打字，或手动重新打开麦克风。"
    }

    func end(reason: String = "用户挂断", stopRemote: Bool = true) {
        guard active else { return }
        if let proposal=agentHandoff.proposal {typedDraft=VoiceRecoveryDraft.merge(typedDraft,proposal.text)}
        retainRecoveryBeforeHangup()
        lifecycle.end()
        // Hanging up only closes the local receipt lane, never claims a
        // remote task is cancelled. Explicit task cancellation is separate.
        backgroundTasks.close()
        agentHandoff.closeDraft()
        clearActivityObservation()
        engineTask?.cancel()
        engineTask = nil
        authorizationTask?.cancel()
        authorizationTask = nil
        verificationTask?.cancel()
        verificationTask = nil
        endpointTask?.cancel()
        endpointTask = nil
        capture.clear()
        queuedPhrase = ""
        queuedManually = false
        if stopRemote {
            interruptTurn(record: false)
        } else {
            // The independent voice request never owns model.dotJob.
            turn = UUID()
            requestTask?.cancel()
            requestTask = nil
            dispatching = false
            stopPlayback()
        }
        timing = VoiceResponseTiming()
        cloud.fallback = nil
        cloud.unauthorized = nil
        cloud.canPlay = nil
        input.stop() // release the microphone synchronously before saving history
        if Self.audioOwner == id { Self.audioOwner = nil }
        NexusAudioLease.release(id)
        subscriptions.removeAll()
        if !privacyProtected, let session = privacySession {
            let record = LocalVoiceCallRecord(id: id, started: startedAt, ended: Date(),
                scope: privacyScope, sessionID: session, modelLabel: modelLabel, endReason: reason,
                completedTurns: completedTurns, interruptions: interruptions, usage: cloud.usage,
                transcript: saveTranscript ? transcript : nil)
            LocalVoiceCallHistory.save(record, server: serverAtStart)
        }
        transcript.removeAll()
        provisionalReview = ""
        activePhrase = nil
        failedPhrase = ""
        typedDraft = ""
        canRestorePreviousDraft = false
        onEnded?(id)
        onEnded = nil
    }
}
/// Assign the residual echo reference to the system utterance that actually
/// started speaking, not future queued text. Ignore callbacks from old epochs.
@MainActor
private final class DuplexLocalSpeaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private var owned: Set<ObjectIdentifier> = []
    private var current: ObjectIdentifier?
    var nextVoiceID:String?
    private var turnProfile = Persona.read(UserDefaults.standard.data(forKey: "dot.face") ?? Data())
    @Published private(set) var audibleText = ""
    private(set) var spoken = VoiceSpokenWindow()
    var playbackBegan: (() -> Void)?
    var playing: Bool { !owned.isEmpty || synth.isSpeaking }

    override init() {
        super.init()
        synth.delegate = self
        synth.usesApplicationAudioSession = true
    }

    func captureTurnProfile() {
        turnProfile = Persona.read(UserDefaults.standard.data(forKey: "dot.face") ?? Data())
        if let nextVoiceID {turnProfile.localVoiceID=nextVoiceID}
    }

    func append(_ text: String) {
        let utterance = NexusLocalSpeech.utterance(text, persona: turnProfile)
        owned.insert(ObjectIdentifier(utterance))
        synth.speak(utterance)
    }

    func stop() {
        owned.removeAll()
        current = nil
        spoken = VoiceSpokenWindow()
        audibleText = ""
        synth.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        let text = utterance.speechString
        Task { @MainActor [weak self] in
            guard let self, self.owned.contains(id) else { return }
            self.current = id
            self.spoken = VoiceSpokenWindow()
            self.audibleText = text
            self.playbackBegan?()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange, utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        let text = utterance.speechString
        Task { @MainActor [weak self] in
            guard let self, self.current == id, self.owned.contains(id) else { return }
            self.spoken.advance(in: text, range: range)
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
            spoken = VoiceSpokenWindow()
            audibleText = ""
        }
    }
}


#endif
