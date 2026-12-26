#if os(iOS)
import Foundation
import Combine

/// Volatile recovery storage for the same authenticated app instance only.
/// Never persists to disk, logs, transcript history, or an upstream service.
@MainActor
final class VoiceRecoveryVault {
    static let shared = VoiceRecoveryVault()
    private weak var model: AppModel?
    private var subscriptions = Set<AnyCancellable>()
    private var generation = UUID()
    private var buffer = VoiceRecoveryBuffer()

    func bind(_ model: AppModel) -> UUID {
        if self.model !== model {
            reset()
            subscriptions.removeAll()
            self.model = model
            model.$authenticated.dropFirst().sink { [weak self] authenticated in
                if !authenticated { self?.reset() }
            }.store(in: &subscriptions)
            model.$cookie.dropFirst().sink { [weak self] _ in self?.reset() }.store(in: &subscriptions)
            model.$serverURL.dropFirst().sink { [weak self] _ in self?.reset() }.store(in: &subscriptions)
            NexusChatPrivacy.shared.$policy.dropFirst().sink { [weak self, weak model] policy in
                guard let self, let model else { return }
                // Use the emitted policy (Published emits before assignment).
                // A revoked grant must never leave a recoverable hidden draft.
                self.buffer.remove { item in
                    guard let key = model.chatPrivacyKey(item.scope, item.session) else { return true }
                    return !policy.permits(key)
                }
            }.store(in: &subscriptions)
        }
        return generation
    }

    private func reset() {
        generation = UUID()
        buffer.clear()
    }

    private func permits(_ key: VoiceRecoveryBinding, model: AppModel, requireUnlocked: Bool = false) -> Bool {
        self.model === model && VoiceRecoveryAccess.permits(binding: key, generation: generation,
            server: model.serverURL, authenticated: model.authenticated, hasCredential: model.cookie != nil,
            privacyAllowed: model.chatPrivacyPermits(key.scope, key.session), locked: model.locked, requireUnlocked: requireUnlocked)
    }

    func retain(_ value: VoiceRecoverySnapshot, binding: VoiceRecoveryBinding, model: AppModel) {
        guard permits(binding, model: model) else { return }
        buffer.retain(value, binding: binding)
    }

    func has(_ binding: VoiceRecoveryBinding, model: AppModel) -> Bool {
        permits(binding, model: model, requireUnlocked: true) && buffer.has(binding)
    }

    func take(_ binding: VoiceRecoveryBinding, model: AppModel) -> VoiceRecoverySnapshot? {
        guard permits(binding, model: model, requireUnlocked: true) else { return nil }
        return buffer.take(binding)
    }
}
#endif
