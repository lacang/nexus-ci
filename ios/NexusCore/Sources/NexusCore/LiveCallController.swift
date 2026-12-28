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
    private var lastSpokenPhrase=""
    struct VoiceChoice: Decodable,Identifiable,Equatable {let id:String;let name:String}
    struct VoiceModelChoice: Decodable,Identifiable,Equatable {
        let id:String;let name:String;let speaker:String;let voices:[VoiceChoice]
    }
    private struct CloudVoices:Decodable {
        let configured:Bool;let speaker:String;let resource:String?;let voices:[VoiceChoice]?
        let provider:String?;let premium_call_ready:Bool?
        let resources:[VoiceModelChoice]?
    }
    @Published private(set) var cloudModelChoices=[VoiceModelChoice]()
    @Published private(set) var cloudVoices=[VoiceChoice]()
    @Published private(set) var defaultCloudVoice=""
    @Published private(set) var cloudVoiceModel=""
    @Published private(set) var nextCloudVoice:String?
    @Published private(set) var voiceChoicesNote=""
    @Published private(set) var voiceCatalogLoading=false
    @Published private(set) var speechFailure: NexusSpeechFailure?
    @Published private(set) var speechRecoveryNote=""
    private var speechRecoveryTask: Task<Void,Never>?
    private var speechRetryReady=false
    // Every call starts from an explicit dial action. Consent is scoped to
    // that call; no global settings or preview are prerequisites.
    var cloudSpeechAllowed:Bool { started && active }
    var cloudVoiceReady:Bool {
        cloudSpeechAllowed && !cloudVoiceModel.isEmpty && nextCloudVoice.map{ id in cloudVoices.contains(where:{$0.id==id})} == true
    }
    var displayedVoice:String {
        guard let selected=nextCloudVoice,!cloudVoiceModel.isEmpty else {return "豆包语音尚未接通"}
        return "豆包 · "+(cloudVoices.first(where:{$0.id==selected})?.name ?? selected)
    }
    var voiceReadback:String {
        if let verified=cloud.verifiedVoice {
            return "\(verified.model) · \(verified.speaker) · 已播放真实音频"
        }
        return cloudVoiceReady ? "模型与音色已配置，等待真实音频回执":"需要配置或授权豆包语音"
    }
    func loadVoiceChoices() async {
        guard active,!model.locked,privacyPermits,!voiceCatalogLoading else{return}
        voiceCatalogLoading=true
        defer {voiceCatalogLoading=false}
        do {
            let result=try await model.client.decode(CloudVoices.self,path:"api/nexus/speech")
            guard active,!Task.isCancelled,!model.locked,privacyPermits,model.serverURL==serverAtStart,model.cookie==credentialAtStart else{return}
            // Hermes and model-bound calls have a distinct TTS 3.0 route.
            // An older TTS resource is not a silent compatibility fallback.
            let premium=["seed-tts-3.0","doubao-seed-tts-3.0"]
            cloudModelChoices=(result.provider=="doubao" && (result.configured || result.premium_call_ready == true)) ? (result.resources ?? []).filter{premium.contains($0.id) && !$0.voices.isEmpty} : []
            // A server must disclose explicit premium model + speaker pairing.
            // Do not guess an old server's authorization or use system speech.
            if let choice=cloudModelChoices.first(where:{$0.id==cloudVoiceModel}) ?? cloudModelChoices.first {
                let prior = nextCloudVoice ?? UserDefaults.standard.string(forKey:NexusPremiumVoiceCatalog.preferenceKey)
                configureVoiceModel(choice)
                if let prior,choice.voices.contains(where:{$0.id==prior}) {nextCloudVoice=prior}
                if notice == voiceChoicesNote {notice=nil}
                voiceChoicesNote=""
                dialAfterVoiceConfiguration()
            } else {
                cloudVoiceModel="";cloudVoices=[];nextCloudVoice=nil
                voiceChoicesNote="服务器尚未提供已授权的豆包语音合成 3.0，请由服务器管理员接通。不会使用系统音色。"
            }
        } catch {
            if active && !Task.isCancelled {cloudModelChoices=[];cloudVoiceModel="";cloudVoices=[];nextCloudVoice=nil;voiceChoicesNote="无法读取服务器语音配置。请检查连接。"}
        }
    }
    private func configureVoiceModel(_ choice:VoiceModelChoice) {
        cloudVoiceModel=choice.id
        cloudVoices=choice.voices
        defaultCloudVoice=choice.speaker
        nextCloudVoice=choice.voices.first(where:{$0.id==choice.speaker})?.id ?? choice.voices.first?.id
    }
    func chooseCloudModel(_ id:String) {
        guard active,!model.locked,privacyPermits,let choice=cloudModelChoices.first(where:{$0.id==id}) else{return}
        // Turn-local queue retains its previous model until next dispatch.
        configureVoiceModel(choice)
        if !cloud.playing {cloud.stop()}
        voiceChoicesNote="下轮使用所选模型。"
    }
    func grantCloudSpeechConsent(_ id:String) {
        guard active,!model.locked,!inBackground,privacyPermits,cloudVoices.contains(where:{$0.id==id}) else{return}
        chooseCloudVoice(id)
    }
    func chooseCloudVoice(_ id:String) {
        guard active,!model.locked,privacyPermits,cloudSpeechAllowed,cloudVoices.contains(where:{$0.id==id}) else{return}
        nextCloudVoice=id
        UserDefaults.standard.set(id,forKey:NexusPremiumVoiceCatalog.preferenceKey)
        if !cloud.playing {cloud.stop()}
        voiceChoicesNote="下轮使用所选音色。"
        notice=nil
    }
    @discardableResult private func configurePremiumSpeech() -> Bool {
        guard speechFailure == nil,cloudVoiceReady,let selected=nextCloudVoice else{return false}
        cloud.explicitSpeaker=selected
        cloud.requiredResource=cloudVoiceModel
        cloud.voiceContext=id.uuidString.lowercased()
        return true
    }
    /// Only a read-only catalogue refresh, once per failed synthesis episode.
    /// Preserve exact resource and voice. No speech POST, old reply replay or
    /// automatic switch to a different speaker is allowed here.
    private func handleSpeechFailure(_ failure: NexusSpeechFailure) {
        guard active, speechFailure == nil else {return}
        speechFailure=failure
        speechRetryReady=false
        speechRecoveryNote="原回复文字保留，仍可继续对话。"
        guard let resource=cloud.requiredResource,let voice=cloud.explicitSpeaker,
              !inBackground,!model.locked,privacyPermits else {return}
        speechRecoveryTask?.cancel()
        speechRecoveryTask=Task { [weak self] in
            guard let self else {return}
            do {
                let config=try await self.model.client.decode(NexusPremiumVoiceCatalog.self,path:"api/nexus/speech")
                guard self.active,!Task.isCancelled,self.model.authenticated,!self.model.locked,
                      self.privacyPermits,self.model.serverURL==self.serverAtStart,self.model.cookie==self.credentialAtStart,
                      self.speechFailure==failure else {return}
                let same=config.premium.contains{entry in entry.id==resource && entry.voices.contains{$0.id==voice}}
                self.speechRetryReady=same && failure.allowsNewTurnAfterCatalogue &&
                    self.cloudVoiceModel==resource && self.nextCloudVoice==voice
                self.speechRecoveryNote=self.speechRetryReady
                    ? "已核对原音色；下一次新回复可再尝试朗读。本次不会重复合成。"
                    : (same ? "原音色仍在服务器目录，需服务器排查实际语音服务；不会重复合成。" :
                              "服务器已不再报告原音色授权，需服务器处理；没有切换音色。")
            } catch {
                guard self.active,!Task.isCancelled,self.speechFailure==failure else {return}
                if let api=error as? APIError,api.statusCode==401 {self.model.handleUnauthorized();return}
                self.speechRecoveryNote="暂时无法核对语音服务，原回复文字保留；不会重复合成。"
            }
        }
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
    private var voiceCatalogTask: Task<Void,Never>?
    private var systemCall: NexusSystemCall?
    // For CallKit, audio can start only from the system activation callback.
    // An explicit app-only alternative can separately set this start gate.
    private var systemAudioActive = false
    @Published private(set) var systemStartupFailed=false
    @Published private(set) var canOfferAppAudio=false
    @Published private(set) var systemMicrophoneDenied=false
    @Published private(set) var usingAppAudio=false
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
    var canInterrupt: Bool { dispatching || cloud.playing }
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
        self.modelRouteAtStart = Self.modelRoute(model: model, mode: mode, provider: provider)
        self.modelLabelAtStart = mode == "dot" ? "Dot · " + model.dotRoute.label : (mode == "quick" ? shortModel(model.quickStore.model) : model.providerName(provider))
        self.serverAtStart = model.serverURL
        self.credentialAtStart = model.cookie
        self.quickThreadAtStart = chat.current.id
        self.boundSession = mode == "dot" ? model.dotSessionId : model.providerCurrentSession[provider]
    }

    func continueProposalAsChat() {
        guard active,!inBackground,!model.locked,privacyPermits,let draft=agentHandoff.proposal else {return}
        agentHandoff.discard()
        queuedPhrase = [queuedPhrase,draft.text].filter{!$0.isEmpty}.joined(separator:" ")
        queuedManually=true
    }
    func offerLastPhraseForAgent() {
        guard active,!inBackground,!model.locked,privacyPermits,!lastSpokenPhrase.isEmpty else {return}
        agentHandoff.propose(lastSpokenPhrase)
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
                self.notice = "系统音频已重置。可继续打字；要收音请手动打开麦克风。"
            }
        }.store(in: &subscriptions)
        authorizationTask = Task { [weak self] in
            guard let self else { return }
            await self.monitorAuthorization()
        }
        systemCall = NexusSystemCall(id:id, title: mode == "dot" ? "Hermes" : modelLabel,
            onActivation: { [weak self] in
                guard let self, self.active else { return }
                self.systemAudioActive = true
                if self.engineTask == nil {
                    // Only the explicitly initiated call may continue while the
                    // device is locked; protected conversations remain foreground-only.
                    if !self.privacyProtected { self.allowBackground(true) }
                    self.engineTask = Task { [weak self] in
                        guard let self else { return }
                        await self.runCall()
                    }
                }
            },
            onDeactivate: { [weak self] in
                guard let self, self.active else { return }
                self.systemAudioActive = false
                self.pauseForAudioLoss()
            },
            onEnd: { [weak self] in self?.end(reason:"系统挂断") },
            onMute: { [weak self] muted in
                self?.applySystemMute(muted) ?? false
            },
            onFailure: { [weak self] failure in
                guard let self else {return}
                let text=failure.display
                if self.mode == "quick" {self.q.error=text}
                else if self.mode == "provider" {self.model.providerError=text}
                else {self.model.dotError=text}
                // Keep the failed-start screen reachable; no synthetic speech
                // or automatic downgrade. A connected call is ended instead.
                guard self.engineTask == nil, self.active else {
                    self.end(reason:text,stopRemote:false);return
                }
                self.systemCall=nil;self.systemAudioActive=false
                self.systemStartupFailed=true
                self.canOfferAppAudio=failure.allowsAppAudio
                self.systemMicrophoneDenied=failure.stage=="麦克风权限"
                self.paused=true
                self.notice=text
            })
        // Do not ask for microphone permission or dial CallKit until an
        // authenticated catalogue actually advertises a usable premium route.
        voiceCatalogTask=Task { [weak self] in
            guard let self else {return}
            await self.loadVoiceChoices()
        }
    }

    private func dialAfterVoiceConfiguration() {
        guard active,cloudVoiceReady,!inBackground,!model.locked,privacyPermits,modelRouteMatches,
              !systemStartupFailed,!usingAppAudio,NexusAudioLease.owns(id) else {return}
        systemCall?.begin()
    }

    /// Only an explicit button press can leave the failed CallKit path.
    /// The same authenticated model and cloud TTS route are preserved.
    func startAppCallAfterSystemFailure() {
        guard active,systemStartupFailed,canOfferAppAudio,engineTask==nil,
              !inBackground,!model.locked,model.authenticated,privacyPermits,modelRouteMatches,
              NexusAudioLease.owns(id) else {return}
        guard NexusSystemCall.appAudioAvailable else {
            notice="系统通话仍在释放，稍后再试。";return
        }
        NexusAudioLease.unmarkSystemManaged(id)
        systemStartupFailed=false;canOfferAppAudio=false;usingAppAudio=true
        systemMicrophoneDenied=false
        systemAudioActive=true;paused=false;audioSuspended=false
        notice=nil
        if mode == "quick" {q.error=nil}
        else if mode == "provider" {model.providerError=nil}
        else {model.dotError=nil}
        engineTask=Task { [weak self] in
            guard let self else {return}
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
                  !self.cloud.playing, self.capture.phrase.isEmpty,
                  self.queuedPhrase.isEmpty, self.microphoneMeter < 0.20 else { return }
            // Local, content-free and no paid TTS. Never interrupt the user's
            // sentence or another answer in order to acknowledge dispatch.
            self.notice="收到，正在提交后台任务。"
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
        guard !allowed || (!privacyProtected && !usingAppAudio && systemAudioActive) else {
            notice = "只有已连接、未受保护的系统通话允许后台或锁屏。"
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
        if mode == "quick" { return q.busy }
        if mode == "provider" { return model.providerStreaming[provider] == true }
        return model.dotStreaming || model.dotPreparing
    }
    var output: String {
        // A chat text request can outlive or replace ours. Its stream must not
        // become an unrelated live caption or be read aloud by this call.
        guard dispatching, modelRouteMatches, ownsModelRequest(turn) else { return "" }
        if mode == "quick" { return q.pending }
        if mode == "provider" { return model.providerPendingText[provider] ?? "" }
        return model.dotPendingText
    }
    var problem: String? {
        if mode == "quick" { return q.error }
        if mode == "provider" { return model.providerError }
        return model.dotError
    }
    private var rows: [ChatMessage] {
        if mode == "quick" { return q.current.rows }
        if mode == "provider" { return model.providerMessages[provider] ?? [] }
        return model.dotMessages
    }
    var phase: String {
        if systemStartupFailed {return "系统通话未启动"}
        if !systemAudioActive {return "正在启动系统通话"}
        if let issue = speechFailure {return issue.message}
        if let issue = cloud.problem {return issue}
        if !cloudVoiceReady {return voiceCatalogLoading ? "正在读取豆包语音配置":"豆包语音尚未接通"}
        if let issue = input.problem { return issue }
        if cancelPending { return "正在停止上一轮 · " + (paused ? "麦克风已关闭" : "仍可说话") }
        if heldForStop { return "等待服务器确认停止 · 语音已保留" }
        if speaking { return paused ? "讲解中 · 麦克风已关闭" : "讲解中 · 可以插话" }
        if dispatching || streaming { return paused ? "正在思考 · 麦克风已关闭" : "正在思考 · 可以插话" }
        if cloud.playing { return "准备朗读" }
        if paused { return "麦克风已关闭" }
        return input.active ? "在听" : "准备麦克风"
    }
    var avatarMood: DotMood {
        if speaking { return .speaking }
        if cancelPending || heldForStop { return .thinking }
        if let issue = input.problem, !issue.isEmpty { return .error }
        if dispatching || streaming {
            let state = mode == "quick" ? q.status :
                (mode == "provider" ? model.providerPendingStatus[provider] : model.dotPendingStatus)
            return DotMood.resolve(active: true, status: state)
        }
        if cloud.playing { return .thinking }
        if input.active && !paused { return .listening }
        if let problem, !problem.isEmpty { return .error }
        return .idle
    }
    private func runCall() async {
        NexusReplyReader.shared.stop()
        // No Apple synthesis fallback. Recognition stays local and only
        // cloud audio with the chosen TTS 3.0 route may play.
        cloud.unauthorized = { [weak self] in self?.model.handleUnauthorized() }
        cloud.canPlay = { [weak self] in
            guard let self else { return false }
            return self.active && self.modelRouteMatches && self.cloudSpeechAllowed && self.cloudVoiceReady && self.speechFailure == nil && self.cloud.requiredResource != nil && self.cloud.explicitSpeaker != nil && !self.audioSuspended && self.model.authenticated && self.privacyPermits && NexusAudioLease.owns(self.id) && (!self.inBackground || !self.privacyProtected)
        }
        // Only validated cloud audio may play in calls. No local fallback.
        cloud.fallback = nil
        cloud.failureObserved = { [weak self] failure in self?.handleSpeechFailure(failure) }
        if !cloudVoiceReady {await loadVoiceChoices()}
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
            if !cloudVoiceReady {
                if cloud.playing {cloud.stop()}
                if input.active {input.stop(keepSession: true);parkInputForReview()}
                let missing=voiceChoicesNote.isEmpty ? "正在接通豆包语音服务。":voiceChoicesNote
                if notice != missing {notice=missing}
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
            if !paused && !input.active && input.problem == nil && systemAudioActive && cloudVoiceReady {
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
                if let connectedAt {systemCall?.connected(at:connectedAt)}
                if !audioSuspended && !inBackground && !model.locked && !dispatching && !streaming && !cancelPending && !heldForStop &&
                    capture.phrase.isEmpty && queuedPhrase.isEmpty && !cloud.playing {
                    if configurePremiumSpeech() {
                        let greeting = "你好，我在呢。"
                        cloud.append(greeting,client:model.client)
                    }
                }
            }
            // Only actual cloud audio identifies a speaker as speaking. No
            // word timing can be inferred from an unaligned audio chunk.
            let audible = !cloud.audibleText.isEmpty
            if speaking != audible { speaking = audible }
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
            if dispatching && streaming { speak(output, final: false) }
            if backgroundTasksAvailable { backgroundTasks.resumePolling() }
            if backgroundTasksAvailable && speechFailure == nil && !dispatching && !streaming && !cancelPending &&
                !cloud.playing && capture.phrase.isEmpty && queuedPhrase.isEmpty,
                let notice = backgroundTasks.takeAnnouncement() {
                // A verified terminal receipt is announced only in an idle
                // foreground call. It never interrupts conversation or reads data.
                // Out-of-band task notices must not become the first response of a silent turn.
                cloud.playbackBegan = nil
                timing.discardPending()
                if configurePremiumSpeech() {cloud.append(notice, client:model.client)}
            }
            if observedSession != nil && !activityObservationPermitted { clearActivityObservation() }
            if activityObservationPermitted && !audioSuspended && !dispatching && !streaming && !cancelPending && !heldForStop &&
                !cloud.playing && capture.phrase.isEmpty && queuedPhrase.isEmpty,
                let neutral = activityAnnouncement {
                activityAnnouncement = nil
                cloud.playbackBegan = nil
                timing.discardPending()
                // No extra paid speech or system audio for a task status.
                notice=neutral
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
        // Cloud audio is not word aligned. Never compare against unsounded
        // future words. AVAudioEngine voice processing supplies echo cancellation.
        let reference = ""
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
            (dispatching || streaming || cloud.playing) {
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
            if event.final,!interrupted,agentHandoff.proposal != nil,!agentHandoff.editorOpen,
               !cloud.playing,!dispatching,!streaming {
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
        // A fresh user utterance may proceed as text while speech is down.
        // Only a distinct new turn can rearm a transient failure after exact
        // catalogue confirmation. Never replay or resend the failed reply.
        if speechRetryReady,cloud.requiredResource==cloudVoiceModel,cloud.explicitSpeaker==nextCloudVoice {
            speechRetryReady=false;speechFailure=nil;speechRecoveryNote=""
        }
        lastSpokenPhrase = phrase
        stopPlayback()
        _ = configurePremiumSpeech()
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
            self.cloud.playbackBegan = nil
        }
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
                let eligible = self.active && self.cloudVoiceReady && self.speechFailure == nil && self.modelRouteMatches && self.privacyPermits && !self.privacyProtected && !self.audioSuspended && !self.cancelPending && self.dispatching && self.ownsModelRequest(request)
                guard let sentence = self.toolFeedback.consume(request: request, current: self.turn, eligible: eligible) else { return }
                // Use the same queue as the answer to avoid simultaneous local
                // and remote playback. This is a genuine event acknowledgement,
                // not proof that the remote tool waited until speech completed.
                self.cloud.append(sentence, client:self.model.client)
            }
            if mode == "quick" {
                // Standalone speech shares this short conversation, never the unsent composer.
                await q.send(model, onToolDispatch: onToolDispatch, requestID: request, standaloneText: phrase)
            } else if mode == "dot" {
                // Use the identical Hermes session and request lifecycle as text.
                guard model.dotSessionId == boundSession, !model.dotStreaming, !model.dotPreparing else {
                    typedDraft = VoiceRecoveryDraft.merge(typedDraft, phrase)
                    notice = "当前 Hermes 正在处理另一轮，文字已保留。"
                    return
                }
                await model.sendDot(phrase, requestID: request, consumeComposer: false, onToolDispatch: onToolDispatch)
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
        if speechFailure != nil || !cloudVoiceReady {enqueued=value;return}
        switch replyRevision.observe(value, queued: enqueued, final: final) {
        case .wait: return
        case .stopStale:
            stopPlayback() // clears local audio, remote synthesis and prefetched chunks, not the chat turn
            return
        case .announce(let stopFirst):
            if stopFirst { stopPlayback() }
            let correction = "这条回复有更正，请以最终文字为准。"
            notice = correction
            // Text correction only: never replay, bill or substitute a system voice.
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
            cloud.append(chunk, client: model.client)
        }
    }

    private func stopPlayback() {
        cloud.playbackBegan = nil
        timing.discardPending()
        cloud.stop()
        cloudPlaybackTime = ""
        playbackMeter = 0
        currentSpokenWord = ""
        speaking = false
    }

    private func ownsFinishedRequest(_ expected: UUID) -> Bool {
        guard model.authenticated, model.serverURL == serverAtStart,
              model.cookie == credentialAtStart, privacyPermits, currentConversationMatches, modelRouteMatches else { return false }
        switch mode {
        case "quick": return q.run == expected && q.error == nil
        case "dot": return model.dotRun == expected && model.dotError == nil && model.dotCompletionStamp != nil && !model.dotStreaming && !model.dotPreparing && model.dotSessionId == boundSession
        case "provider": return model.providerTurns[provider] == expected
        default: return false
        }
    }

    private func ownsModelRequest(_ expected: UUID) -> Bool {
        guard model.authenticated, model.serverURL == serverAtStart, model.cookie == credentialAtStart else { return false }
        if mode == "quick" { return q.current.id == quickThreadAtStart && q.run == expected && q.busy }
        if mode == "provider" {
            return model.providerTurns[provider] == expected && model.providerStreaming[provider] == true &&
                model.providerCurrentSession[provider] == boundSession
        }
        if mode == "dot" {
            return model.dotRun == expected && (model.dotStreaming || model.dotPreparing) && model.dotSessionId == boundSession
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
        let stoppedDot = mode == "dot" && hadOwnedRequest && model.dotStreaming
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
                if mode == "quick" { await q.cancel(model) }
                else if mode == "provider" { await model.stopProvider(provider) }
                else if mode == "dot" { await model.stopDot() }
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
        guard active,systemAudioActive,!systemStartupFailed,!inBackground, model.authenticated, !model.locked, privacyPermits else { return }
        Haptics.tick()
        if let systemCall {
            systemCall.requestMute(!paused) { [weak self] in self?.notice="系统未能切换麦克风，请重试。" }
        } else {
            _ = applySystemMute(!paused)
        }
    }

    private func applySystemMute(_ muted: Bool) -> Bool {
        guard active, model.authenticated, privacyPermits else {return false}
        if muted == paused {return true}
        if muted {
            paused=true
            parkInputForReview()
            input.stop(keepSession: true)
            return true
        }
        guard !inBackground, !model.locked, systemAudioActive else {return false}
        audioSuspended = false
        paused = false
        input.problem = nil
        notice = nil
        return true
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
        voiceCatalogTask?.cancel();voiceCatalogTask=nil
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
            // A cancelled local receipt never stops a different session or a new turn.
            turn = UUID()
            requestTask?.cancel()
            requestTask = nil
            dispatching = false
            stopPlayback()
        }
        timing = VoiceResponseTiming()
        speechRecoveryTask?.cancel();speechRecoveryTask=nil
        speechRetryReady=false; speechFailure=nil; speechRecoveryNote=""
        cloud.failureObserved=nil
        cloud.fallback = nil
        cloud.unauthorized = nil
        cloud.canPlay = nil
        input.stop() // release the microphone synchronously before saving history
        if Self.audioOwner == id { Self.audioOwner = nil }
        systemCall?.end();systemCall=nil;systemAudioActive=false
        systemStartupFailed=false;canOfferAppAudio=false;systemMicrophoneDenied=false;usingAppAudio=false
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
#endif
