#if os(iOS)
import Foundation
import AVFoundation

/// One process-wide audio-session owner. A late callback from an old recorder
/// cannot deactivate a new call's AVAudioSession.
@MainActor
enum NexusAudioLease {
    private static var state = VoiceAudioOwnership()
    private static var systemManaged: UUID?
    static func markSystemManaged(_ id: UUID) {if owns(id) {systemManaged=id}}
    static func unmarkSystemManaged(_ id: UUID) {if systemManaged == id {systemManaged=nil}}
    static func isSystemManaged(_ id: UUID) -> Bool {systemManaged == id && owns(id)}
    static func claim(_ id: UUID) -> Bool { state.claim(id) }
    static func owns(_ id: UUID) -> Bool { state.owns(id) }
    static func release(_ id: UUID) {
        guard state.release(id) else { return }
        if systemManaged == id {systemManaged=nil;return}
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
#endif
