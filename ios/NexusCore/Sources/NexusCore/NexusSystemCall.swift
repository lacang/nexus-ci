#if os(iOS) && canImport(CallKit)
import Foundation
import AVFoundation
import CallKit

/// One outgoing AI VoIP call. Never creates an incoming or carrier call.
/// The capture owner may start its audio only after CallKit activates the session.
@MainActor
final class NexusSystemCall: NSObject, CXProviderDelegate {
    private let id: UUID
    private let provider: CXProvider
    private let controller = CXCallController()
    private var submitted = false
    private var ended = false
    private var activated = false
    private var activationTimeout: Task<Void,Never>?
    private let onActivation: () -> Void
    private let onDeactivate: () -> Void
    private let onEnd: () -> Void
    private let onMute: (Bool) -> Bool
    private let onFailure: () -> Void

    init(id: UUID, title: String, onActivation: @escaping () -> Void,
         onDeactivate: @escaping () -> Void, onEnd: @escaping () -> Void,
         onMute: @escaping (Bool) -> Bool, onFailure: @escaping () -> Void) {
        self.id = id
        self.onActivation = onActivation
        self.onDeactivate = onDeactivate
        self.onEnd = onEnd
        self.onMute = onMute
        self.onFailure = onFailure
        let config = CXProviderConfiguration(localizedName: "天枢 Nexus")
        config.supportedHandleTypes = [.generic]
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        config.supportsVideo = false
        config.includesCallsInRecents = false
        provider = CXProvider(configuration: config)
        super.init()
        provider.setDelegate(self, queue: .main)
        let handle = CXHandle(type: .generic, value: title)
        let action = CXStartCallAction(call: id, handle: handle)
        action.contactIdentifier = title
        controller.request(CXTransaction(action: action)) { [weak self] error in
            Task { @MainActor in
                guard let self, !self.ended else { return }
                if error != nil {
                    self.fail()
                } else {
                    self.submitted = true
                }
            }
        }
        activationTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let self, !self.activated, !self.ended else { return }
            self.fail()
        }
    }

    private func fail() {
        guard !ended else {return}
        end()
        onFailure()
    }

    /// Connected means the app's real capture engine is ready, not merely
    /// that the outgoing CallKit transaction was accepted.
    func connected(at date: Date) {
        guard !ended, activated else {return}
        provider.reportOutgoingCall(with: id, connectedAt: date)
    }

    func requestMute(_ muted: Bool, onError: @escaping () -> Void) {
        guard !ended, activated else {onError();return}
        let action=CXSetMutedCallAction(call:id,muted:muted)
        controller.request(CXTransaction(action:action)) {error in
            if error != nil {Task { @MainActor in onError() }}
        }
    }

    func end() {
        guard !ended else { return }
        ended = true
        activationTimeout?.cancel()
        activationTimeout = nil
        provider.reportCall(with: id, endedAt: Date(), reason: .remoteEnded)
        if !NexusAudioLease.owns(id) { NexusAudioLease.unmarkSystemManaged(id) }
    }

    nonisolated func providerDidReset(_ provider: CXProvider) {
        Task { @MainActor [weak self] in
            guard let self, !self.ended else { return }
            self.end()
            self.onEnd()
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        Task { @MainActor [weak self] in
            guard let self, action.callUUID == self.id, !self.ended else {
                action.fail(); return
            }
            do {
                try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .voiceChat,
                    options: [.defaultToSpeaker, .allowBluetooth])
                self.submitted = true
                self.provider.reportOutgoingCall(with: self.id, startedConnectingAt: Date())
                NexusAudioLease.markSystemManaged(self.id)
                // Activation is owned by CallKit; do not call setActive here.
                action.fulfill()
            } catch {
                action.fail()
                self.fail()
            }
        }
    }

    nonisolated func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        Task { @MainActor [weak self] in
            guard let self, !self.ended, self.submitted else { return }
            self.activationTimeout?.cancel()
            self.activationTimeout = nil
            let first = !self.activated
            self.activated = true
            if first { self.onActivation() }
        }
    }

    nonisolated func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        Task { @MainActor [weak self] in
            guard let self, !self.ended, self.activated else { return }
            self.activated = false
            self.onDeactivate()
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        Task { @MainActor [weak self] in
            guard let self, action.callUUID == self.id else { action.fail(); return }
            self.end()
            action.fulfill()
            self.onEnd()
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        Task { @MainActor [weak self] in
            guard let self, !self.ended, action.callUUID == self.id,
                  self.onMute(action.isMuted) else { action.fail(); return }
            action.fulfill()
        }
    }
}
#endif
