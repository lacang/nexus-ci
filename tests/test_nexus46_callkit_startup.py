"""Build46 voice startup source contracts, not iOS runtime/device certification."""
import unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
R=ROOT/"ios/NexusCore/Sources/NexusCore"
def read(f):return (R/f).read_text()

class CallKitStartup(unittest.TestCase):
    def test_manifest_has_both_required_background_modes(self):
        y=(ROOT/"ios/project.yml").read_text()
        modes=y.split("UIBackgroundModes:",1)[1].split("NSMicrophoneUsageDescription:",1)[0]
        self.assertIn("- audio",modes)
        self.assertIn("- voip",modes)
        self.assertIn("NSMicrophoneUsageDescription:",y)
        self.assertIn("com.apple.developer.healthkit: true",y)
    def test_one_global_provider_and_registration_gate(self):
        s=read("NexusSystemCall.swift")
        self.assertEqual(s.count("CXProvider(configuration:"),1)
        self.assertEqual(s.count("CXCallController()"),1)
        self.assertIn("static let shared = NexusCallKitCoordinator()",s)
        self.assertIn("guard owner == nil, !awaitingDeactivation",s)
        self.assertIn("providerDidBegin",s)
        self.assertNotIn("setActive(true)",s)
    def test_permission_denial_and_cancellation_never_dial(self):
        s=read("NexusSystemCall.swift")
        begin=s.split("func begin()",1)[1].split("fileprivate func fail",1)[0]
        steps=["guard !started,!ended","object(forInfoDictionaryKey:","requestRecordPermission()","guard !Task.isCancelled,!self.ended","guard granted","shared.reserve(self)","shared.submit(self"]
        offsets=[begin.index(t) for t in steps]
        self.assertEqual(offsets,sorted(offsets))
        self.assertIn('self.fail(.init("麦克风权限",code:1))',begin)
        self.assertIn("startup?.cancel()",s)
        self.assertIn("activationTimeout?.cancel()",s)
    def test_failures_keep_real_codes_without_secrets(self):
        s=read("NexusSystemCall.swift")
        for text in ('"交易请求",error:error','"音频会话配置",error:error','"系统音频激活超时",code:3','"系统动作超时",code:4','"系统通话服务重置",code:5'):
            self.assertIn(text,s)
        for field in ("failure.stage","failure.domain","failure.code"):
            self.assertIn(field,s)
        self.assertNotIn(".localizedDescription",s)
        self.assertNotIn(".userInfo",s)
        self.assertIn("failure.display",read("LiveCallController.swift"))
        self.assertIn("failure.display",read("NexusRealtimeVoice.swift"))
    def test_repeated_dial_and_stale_action_are_rejected(self):
        s=read("NexusSystemCall.swift")
        self.assertIn("guard !started,!ended",s)
        self.assertIn("self.owner === call, !call.ended",s)
        self.assertIn("call.id==action.callUUID,!call.ended",s)
        self.assertIn("guard !ended,actionAccepted,NexusAudioLease.owns(id),!activated",s)
        self.assertIn("if hadActivation || report || call.requestInFlight",s)
        self.assertIn("self.controller.callObserver.calls.contains",s)
        self.assertIn("if self.awaitingDeactivation {return}",s)
        self.assertIn("call.requestInFlight=true",s)
        self.assertIn("self.retiredRequestPending=false",s)
        self.assertIn("self.provider.reportCall(with:id",s)
    def test_system_entry_points_start_only_after_owner_stored(self):
        for f in ("LiveCallController.swift","NexusRealtimeVoice.swift"):
            s=read(f)
            self.assertLess(s.index("NexusSystemCall(id:id"),s.index("systemCall?.begin()"))
            self.assertIn("systemCall?.connected(at:connectedAt)",s)
            self.assertLess(s.rindex("systemCall?.end()"),s.rindex("NexusAudioLease.release(id)"))
        l=read("LiveCallController.swift")
        self.assertIn("systemAudioActive && cloudVoiceReady",l)
        self.assertIn("await model.sendDot(phrase, requestID: request, consumeComposer: false",l)
        self.assertNotIn("AVSpeechSynthesizer",l)
        r=read("NexusRealtimeVoice.swift")
        self.assertIn('guard self.acceptedRoute != nil',r)
        self.assertIn("server",r)
        self.assertIn("try engine.start()",r)
        self.assertNotIn("AVSpeechSynthesizer",r)
    def test_explicit_non_system_call_only_after_system_failure(self):
        r=read("NexusRealtimeVoice.swift")
        self.assertIn("useSystemCall:Bool=true",r)
        self.assertEqual(r.count("useSystemCall:false"),1)
        self.assertIn("if phone.systemStartupFailed",r)
        self.assertIn('Button("继续 App 内豆包全双工（非系统通话）")',r)
        failure=r.split("onFailure:{[weak self] failure",1)[1].split("systemCall?.begin()",1)[0]
        self.assertIn("self.stop(failure.display)",failure)
        self.assertIn("failure.allowsAppAudio",failure)
        self.assertIn("guard NexusSystemCall.appAudioAvailable",r)
        self.assertNotIn("connect(",failure)
    def test_audio_capture_checks_route_and_format_before_tap(self):
        r=read("NexusRealtimeVoice.swift")
        capture=r.split("private func capture(",1)[1].split("func toggleSpeaker()",1)[0]
        self.assertLess(capture.index("session.isInputAvailable"),capture.index("engine.inputNode"))
        self.assertLess(capture.index("hardwareFormat.sampleRate.isFinite"),capture.index("input.setVoiceProcessingEnabled"))
        self.assertLess(capture.index("VoicePacketizer(format,sink)"),capture.index("processor.install"))
        c=read("ConversationTools.swift")
        self.assertIn("hardwareFormat.sampleRate.isFinite",c)
        self.assertIn("format.sampleRate.isFinite",c)
        self.assertIn("session.inputNumberOfChannels>0",c)
    def test_background_policy_not_misrepresented(self):
        r=read("NexusRealtimeVoice.swift")
        self.assertIn("系统通话接通后可切换应用或锁屏继续收音",r)
        self.assertIn("App 内备用语音仅前台使用",r)
        self.assertIn("if !allowsBackgroundContinuation {close()}",r)
        l=read("LiveCallController.swift")
        self.assertIn("if !self.privacyProtected { self.allowBackground(true) }",l)

    def test_traditional_explicit_retry_keeps_original_session_and_never_falls_back_automatically(self):
        c=read("LiveCallController.swift")
        f=c.split("onFailure: { [weak self] failure",1)[1].split("systemCall?.begin()",1)[0]
        self.assertIn("self.systemStartupFailed=true",f)
        self.assertIn("self.paused=true",f)
        self.assertNotIn("startAppCallAfterSystemFailure()",f)
        b=c.split("func startAppCallAfterSystemFailure()",1)[1].split("private func monitorAuthorization()",1)[0]
        for condition in ("canOfferAppAudio", "privacyPermits", "modelRouteMatches", "NexusAudioLease.appAudioAvailable".replace("NexusAudioLease","NexusSystemCall"), "NexusAudioLease.unmarkSystemManaged(id)","await self.runCall()"):
            self.assertIn(condition,b)
        self.assertIn('Button("继续 App 内豆包语音（非系统通话）")',read("LiveTalk.swift"))
        self.assertIn("!usingAppAudio && systemAudioActive",c)

    def test_cloud_speech_routes_never_conflate_tts_and_duplex(self):
        c=read("LiveCallController.swift")
        self.assertIn('let premium=["seed-tts-3.0","doubao-seed-tts-3.0"]',c)
        self.assertIn("cloud.fallback = nil",c)
        self.assertIn("cloud.explicitSpeaker=selected",c)
        self.assertIn("cloud.requiredResource=cloudVoiceModel",c)
        r=read("NexusRealtimeVoice.swift")
        self.assertIn('$0.id=="1.2.6.1" && !$0.voices.isEmpty',r)
        self.assertIn('nextModel=="1.2.6.1"',r)
        self.assertIn("guard self.acceptedRoute != nil",r)
        self.assertIn('route.provider=="doubao"',r)
        self.assertIn('"X-Nexus-Voice-Model"',r)
        self.assertIn('"X-Nexus-Voice"',r)
        self.assertIn('case .string("configured"):',r)
        self.assertIn('probe = .unavailable;voiceChoices=[];nextVoice=nil;modelChoices=[];nextModel=nil',r)

    def test_both_dictation_editors_have_interactive_dismissal(self):
        c=read("ConversationTools.swift")
        for name in ("dictation.text","recorder.transcript"):
            self.assertIn(f"TextEditor(text: ${name}).scrollDismissesKeyboard(.interactively)",c)

    def test_first_use_voice_consent_opens_the_existing_picker_only(self):
        v=read("LiveTalk.swift")
        block=v.split("if !call.systemStartupFailed && !call.cloudVoiceReady && !call.voiceCatalogLoading",1)[1].split('if call.mode=="dot"',1)[0]
        self.assertIn('Button(call.cloudSpeechAllowed ? "选择通话音色" : "选择音色并授权")',block)
        self.assertIn("showVoiceChoices=true",block)
        self.assertIn('Button("查看豆包语音配置 / 重试")',block)
        self.assertNotIn("grantCloudSpeechConsent",block)
        self.assertNotIn("startAppCallAfterSystemFailure",block)
        self.assertIn('Button("允许并选择音色")',v)
        self.assertIn("call.grantCloudSpeechConsent(id)",v)

    def test_only_live_authorized_unprotected_system_duplex_continues_background(self):
        r=read("NexusRealtimeVoice.swift")
        gate=r.split("var canContinueSystemInBackground: Bool",1)[1].split("private var session:",1)[0]
        for condition in ("busy,ready,!usingAppAudio","systemCall != nil","acceptedRoute != nil","engine?.isRunning==true","socket != nil","reader != nil","writer != nil","NexusAudioLease.owns(token)"):
            self.assertIn(condition,gate)
        policy=r.split("private var allowsBackgroundContinuation:Bool",1)[1].split("@Environment",1)[0]
        for condition in ("permitted","!model.biometricEnabled",'!(classicCall != nil && model.chatPrivacyProtected("hermes",origin))',"phone.canContinueSystemInBackground"):
            self.assertIn(condition,policy)
        self.assertIn('guard phase == .active,turn>=0,phone.ready,agentHandoff.permitted',r)
        self.assertIn("agentHandoff.closeDraft();showAgentHandoff=false;showCaptions=false",r)
        self.assertIn(".onChange(of:allowsBackgroundContinuation)",r)
        self.assertIn("if phase == .background && !allowed {close()}",r)
        self.assertIn(".onChange(of:model.locked) { _,value in if value { close() } }",r)
        self.assertIn(".onDisappear { agentHandoff.closeDraft();phone.cancelCheck(); phone.stop() }",r)
