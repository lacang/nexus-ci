#if os(iOS) && canImport(CallKit)
import Foundation
import AVFoundation
@preconcurrency import CallKit
import OSLog

/// Diagnostics contain only a fixed startup stage and sanitized NSError domain/code.
/// No account, key, transcript, audio, server addresses, or userInfo is logged.
struct NexusCallStartupFailure: Error {
    let stage: String
    let domain: String
    let code: Int
    init(_ stage: String, error: Error? = nil, code: Int = 0) {
        self.stage = stage
        let ns = error.map { $0 as NSError }
        let candidate = ns?.domain ?? "NexusCallKit"
        // Native framework domains only. Never log arbitrary provider strings.
        self.domain = candidate.hasPrefix("com.apple.") || ["NSOSStatusErrorDomain","NSCocoaErrorDomain","NexusCallKit","CXErrorDomainRequestTransaction"].contains(candidate)
            ? String(candidate.prefix(100).filter { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }) : "OtherErrorDomain"
        self.code = ns?.code ?? code
    }
    /// App-only audio is a separate, explicit choice, never a substitute for missing microphone permission.
    var allowsAppAudio: Bool {
        !["麦克风权限","系统通话资源占用"].contains(stage)
    }
    var display: String {
        "系统通话启动失败（\(stage) · \(domain) · \(code)）"
    }
}

/// A VoIP app uses exactly one process-wide provider and controller, as required
/// by CallKit. A late callback for an old UUID cannot start or end a new call.
@MainActor
private final class NexusCallKitCoordinator: NSObject, CXProviderDelegate {
    static let shared = NexusCallKitCoordinator()
    private let provider: CXProvider
    private let controller = CXCallController()
    private var owner: NexusSystemCall?
    private var providerReady = false
    private var awaitingDeactivation = false
    private var retiredID: UUID?
    private var retiredRequestPending = false
    private var retirement: Task<Void,Never>?

    private override init() {
        let config = CXProviderConfiguration(localizedName: "天枢 Nexus")
        config.supportedHandleTypes = [.generic]
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        config.supportsVideo = false
        config.includesCallsInRecents = false
        provider = CXProvider(configuration: config)
        super.init()
        provider.setDelegate(self, queue: .main)
    }

    func reserve(_ call: NexusSystemCall) -> Bool {
        guard owner == nil, !awaitingDeactivation else {return false}
        owner = call
        return true
    }
    func submit(_ call: NexusSystemCall, title: String) async {
        // Registration is asynchronous. Prefer the actual provider begin
        // callback; nevertheless let CallKit give its exact error if it never arrives.
        for _ in 0..<20 {
            if providerReady {break}
            guard owner === call, !call.ended, !Task.isCancelled else {return}
            try? await Task.sleep(for:.milliseconds(100))
        }
        guard owner === call, !call.ended, !Task.isCancelled else {return}
        let handle = CXHandle(type:.generic,value:String(title.prefix(80)))
        let id=call.id
        let action = CXStartCallAction(call:id,handle:handle)
        call.requestInFlight=true
        controller.request(CXTransaction(action:action)) { [weak self, weak call] error in
            DispatchQueue.main.async {
                guard let self else {return}
                // A cancelled request may still be accepted by the system.
                // End that UUID only; never let its audio activate a later call.
                guard let call,self.owner === call, !call.ended else {
                    if error == nil {
                        self.provider.reportCall(with:id,endedAt:Date(),reason:.failed)
                    }
                    if self.retiredID == id {self.retiredRequestPending=false}
                    return
                }
                call.requestInFlight=false
                if let error {call.fail(.init("交易请求",error:error))}
                else {call.transactionAccepted()}
            }
        }
    }
    func connecting(_ call: NexusSystemCall) {
        guard owner === call else {return}
        provider.reportOutgoingCall(with:call.id,startedConnectingAt:Date())
    }
    func connected(_ call: NexusSystemCall, at date:Date) {
        guard owner === call else {return}
        provider.reportOutgoingCall(with:call.id,connectedAt:date)
    }
    func mute(_ call:NexusSystemCall, _ muted:Bool, onError:@escaping ()->Void) {
        guard owner === call else {onError();return}
        controller.request(CXTransaction(action:CXSetMutedCallAction(call:call.id,muted:muted))) {error in
            if error != nil {DispatchQueue.main.async {onError()}}
        }
    }
    /// App-only fallback uses the same audio lease, but is not permitted while
    /// CallKit is still handling an older request or another system call.
    var appAudioAvailable: Bool {
        owner==nil && !awaitingDeactivation && controller.callObserver.calls.allSatisfy { $0.hasEnded }
    }
    func retire(_ call:NexusSystemCall, report:Bool, hadActivation:Bool) {
        guard owner === call else {return}
        owner = nil
        // didActivate/didDeactivate carry no UUID. Serialize even cancelled
        // pending transactions until the completion and observer agree.
        if hadActivation || report || call.requestInFlight {
            retiredID=call.id
            retiredRequestPending=call.requestInFlight
            awaitingDeactivation=true
            retirement?.cancel()
            retirement=Task { [weak self] in
                var clearSamples=0
                while !Task.isCancelled {
                    try? await Task.sleep(for:.milliseconds(250))
                    guard !Task.isCancelled,let self,self.owner==nil,self.awaitingDeactivation else {return}
                    let surviving=self.controller.callObserver.calls.contains { $0.uuid==self.retiredID && !$0.hasEnded }
                    if !self.retiredRequestPending && !surviving {
                        clearSamples += 1
                        // Give already queued audio callbacks time to drain.
                        if clearSamples>=4 {
                            self.retiredID=nil;self.awaitingDeactivation=false;self.retirement=nil
                            return
                        }
                    } else {clearSamples=0}
                }
            }
        }
        if report {provider.reportCall(with:call.id,endedAt:Date(),reason:.remoteEnded)}
    }
    nonisolated func providerDidBegin(_ provider:CXProvider) {
        DispatchQueue.main.async { [weak self] in self?.providerReady=true }
    }
    nonisolated func providerDidReset(_ provider:CXProvider) {
        DispatchQueue.main.async { [weak self] in
            guard let self else {return}
            self.retirement?.cancel();self.retirement=nil
            self.awaitingDeactivation=false;self.retiredID=nil;self.retiredRequestPending=false
            self.owner?.reset()
            self.retirement?.cancel();self.retirement=nil
            self.awaitingDeactivation=false;self.retiredID=nil;self.retiredRequestPending=false
        }
    }
    nonisolated func provider(_ provider:CXProvider, perform action: CXStartCallAction) {
        DispatchQueue.main.async { [weak self] in
            guard let self,let call=self.owner,call.id==action.callUUID,!call.ended else {action.fail();return}
            call.performStart(action)
        }
    }
    nonisolated func provider(_ provider:CXProvider, didActivate audioSession: AVAudioSession) {
        DispatchQueue.main.async { [weak self] in
            guard let self,!self.awaitingDeactivation else {return}
            self.owner?.didActivate()
        }
    }
    nonisolated func provider(_ provider:CXProvider,didDeactivate audioSession:AVAudioSession) {
        DispatchQueue.main.async { [weak self] in
            guard let self else {return}
            if self.awaitingDeactivation {return}
            self.owner?.didDeactivate()
        }
    }
    nonisolated func provider(_ provider:CXProvider,perform action:CXEndCallAction) {
        DispatchQueue.main.async { [weak self] in
            guard let call=self?.owner,call.id==action.callUUID,!call.ended else {action.fail();return}
            action.fulfill()
            call.systemEnded()
        }
    }
    nonisolated func provider(_ provider:CXProvider,perform action:CXSetMutedCallAction) {
        DispatchQueue.main.async { [weak self] in
            guard let call=self?.owner,call.id==action.callUUID,!call.ended,call.applyMute(action.isMuted) else {action.fail();return}
            action.fulfill()
        }
    }
    nonisolated func provider(_ provider:CXProvider,timedOutPerforming action:CXAction) {
        DispatchQueue.main.async { [weak self] in
            guard let call=self?.owner,let action=action as? CXCallAction,action.callUUID==call.id else {return}
            call.fail(.init("系统动作超时",code:4))
        }
    }
}

/// Outgoing AI VoIP call with explicit permission and activation gates.
@MainActor
final class NexusSystemCall {
    fileprivate let id: UUID
    private let title: String
    private var submitted=false
    fileprivate var requestInFlight=false
    static var appAudioAvailable: Bool {NexusCallKitCoordinator.shared.appAudioAvailable}
    private var actionAccepted=false
    fileprivate private(set) var ended=false
    private var activated=false
    private var started=false
    private var reserved=false
    private var startup:Task<Void,Never>?
    private var activationTimeout:Task<Void,Never>?
    private let onActivation: ()->Void
    private let onDeactivate: ()->Void
    private let onEnd: ()->Void
    private let onMute: (Bool)->Bool
    private let onFailure: (NexusCallStartupFailure)->Void
    private static let log=Logger(subsystem:"com.tianshu.nexus",category:"CallKit")
    init(id:UUID,title:String,onActivation:@escaping ()->Void,
         onDeactivate:@escaping ()->Void,onEnd:@escaping ()->Void,
         onMute:@escaping (Bool)->Bool,onFailure:@escaping (NexusCallStartupFailure)->Void) {
        self.id=id;self.title=title
        self.onActivation=onActivation;self.onDeactivate=onDeactivate;self.onEnd=onEnd
        self.onMute=onMute;self.onFailure=onFailure
    }
    /// Called after storing the call object. No constructor callbacks.
    func begin() {
        guard !started,!ended else {return}
        started=true
        // Apple's CallKit transaction error 'unentitled' most often means
        // this Info.plist value is missing, including in a re-signed build.
        guard (Bundle.main.object(forInfoDictionaryKey:"UIBackgroundModes") as? [String])?.contains("voip")==true else {
            fail(.init("应用缺少 VoIP 通话声明",code:6));return
        }
        // Mark before async permission. The system, not an old owner, controls activation.
        NexusAudioLease.markSystemManaged(id)
        startup=Task { [weak self] in
            guard let self,!self.ended,NexusAudioLease.owns(self.id) else {return}
            let granted=await AVAudioApplication.requestRecordPermission()
            guard !Task.isCancelled,!self.ended,NexusAudioLease.owns(self.id) else {return}
            guard granted else {self.fail(.init("麦克风权限",code:1));return}
            guard NexusCallKitCoordinator.shared.reserve(self) else {self.fail(.init("系统通话资源占用",code:2));return}
            self.reserved=true
            self.activationTimeout=Task { [weak self] in
                try? await Task.sleep(for:.seconds(20))
                guard !Task.isCancelled,let self,!self.ended,!self.activated else {return}
                self.fail(.init("系统音频激活超时",code:3))
            }
            await NexusCallKitCoordinator.shared.submit(self,title:self.title)
        }
    }
    fileprivate func fail(_ failure:NexusCallStartupFailure) {
        guard !ended else {return}
        Self.log.error("Call failure stage=\(failure.stage,privacy:.public) domain=\(failure.domain,privacy:.public) code=\(failure.code,privacy:.public)")
        end()
        onFailure(failure)
    }
    fileprivate func transactionAccepted() {submitted=true}
    fileprivate func performStart(_ action:CXStartCallAction) {
        guard !ended,!actionAccepted,NexusAudioLease.owns(id) else {action.fail();return}
        submitted=true
        do {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord,mode:.voiceChat,
                options:[.defaultToSpeaker,.allowBluetooth])
            // Category errors happen before activation. Record the transaction
            // as accepted when this callback is delivered, even if configure fails.
            actionAccepted=true
            NexusCallKitCoordinator.shared.connecting(self)
            // Activation belongs exclusively to CallKit.
            action.fulfill()
        } catch {
            action.fail();fail(.init("音频会话配置",error:error))
        }
    }
    fileprivate func didActivate() {
        guard !ended,actionAccepted,NexusAudioLease.owns(id),!activated else {return}
        activated=true
        activationTimeout?.cancel();activationTimeout=nil
        onActivation()
    }
    fileprivate func didDeactivate() {
        guard !ended,activated else {return}
        activated=false;onDeactivate()
    }
    fileprivate func systemEnded() {finish(report:false);onEnd()}
    fileprivate func reset() {
        if activated {systemEnded()}
        else {fail(.init("系统通话服务重置",code:5))}
    }
    fileprivate func applyMute(_ muted:Bool)->Bool {activated && onMute(muted)}
    func connected(at date:Date) {
        guard !ended,activated else {return}
        NexusCallKitCoordinator.shared.connected(self,at:date)
    }
    func requestMute(_ muted:Bool,onError:@escaping ()->Void) {
        guard !ended,activated else {onError();return}
        NexusCallKitCoordinator.shared.mute(self,muted,onError:onError)
    }
    func end() {finish(report:submitted)}
    private func finish(report:Bool) {
        guard !ended else {return}
        ended=true
        startup?.cancel();startup=nil
        activationTimeout?.cancel();activationTimeout=nil
        if reserved {NexusCallKitCoordinator.shared.retire(self,report:report,hadActivation:activated);reserved=false}
        activated=false
        if !NexusAudioLease.owns(id) {NexusAudioLease.unmarkSystemManaged(id)}
    }
}
#endif
