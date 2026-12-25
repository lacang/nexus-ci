#if os(iOS) && canImport(AVFoundation)
import Foundation
import AVFoundation

/// Single owner of the iOS audio session for live calls. Only this type calls
/// `setCategory`/`setActive`; dictation/TTS use it through the call controller.
@MainActor
public final class AudioSessionCoordinator: NSObject {
    public static let shared = AudioSessionCoordinator()

    public var onEvent: ((VoiceAudioLifecycleEvent) -> Void)?
    public private(set) var state = VoiceAudioLifecycleState()
    private var observing = false

    public override init() { super.init() }

    public func activateForCall() throws {
        try configure(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth])
        startObserving()
    }

    public func activateForDictation() throws {
        try configure(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth])
    }

    public func activateForPlayback() throws {
        try configure(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth])
    }

    private func configure(_ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(category, mode: mode, options: options)
        try session.setActive(true)
    }

    public func deactivate() {
        stopObserving()
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: [.notifyOthersOnDeactivation])
    }

    public func routeToSpeaker() {
        try? AVAudioSession.sharedInstance().overrideOutputAudioPort(.speaker)
    }

    public func apply(_ event: VoiceAudioLifecycleEvent) -> VoiceAudioLifecycleAction {
        let result = VoiceAudioLifecycle.reduce(state, event: event)
        state = result.0
        return result.1
    }

    private func startObserving() {
        guard !observing else { return }
        observing = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(handleInterruption(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(handleRouteChange(_:)), name: AVAudioSession.routeChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(handleMediaReset(_:)), name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
    }

    private func stopObserving() {
        guard observing else { return }
        observing = false
        NotificationCenter.default.removeObserver(self, name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: AVAudioSession.routeChangeNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            _ = apply(.interruptionBegan)
            onEvent?(.interruptionBegan)
        case .ended:
            let optionRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionRaw).contains(.shouldResume)
            _ = apply(.interruptionEnded(shouldResume: shouldResume))
            onEvent?(.interruptionEnded(shouldResume: shouldResume))
        @unknown default:
            break
        }
    }

    @objc private func handleRouteChange(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
        let oldDeviceUnavailable = reason == .oldDeviceUnavailable
        _ = apply(.routeChanged(oldDeviceUnavailable: oldDeviceUnavailable))
        if oldDeviceUnavailable {
            routeToSpeaker()
        }
        onEvent?(.routeChanged(oldDeviceUnavailable: oldDeviceUnavailable))
    }

    @objc private func handleMediaReset(_ note: Notification) {
        _ = apply(.mediaServicesReset)
        onEvent?(.mediaServicesReset)
    }
}
#endif
