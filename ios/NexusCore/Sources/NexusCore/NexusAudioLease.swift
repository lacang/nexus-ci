#if os(iOS)
import Foundation
import AVFoundation

/// One process-wide audio-session owner. A late callback from an old recorder
/// cannot deactivate a new call's AVAudioSession.
@MainActor
enum NexusAudioLease {
    private static var state = VoiceAudioOwnership()
    static func claim(_ id: UUID) -> Bool { state.claim(id) }
    static func owns(_ id: UUID) -> Bool { state.owns(id) }
    static func release(_ id: UUID) {
        guard state.release(id) else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
#endif
