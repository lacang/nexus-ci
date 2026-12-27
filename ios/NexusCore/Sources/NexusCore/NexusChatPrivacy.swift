import SwiftUI
import LocalAuthentication

/// LocalAuthentication-backed shared native conversation gate. The OS context
/// is never reused; cancellation, denial, background and logout fail closed.
@MainActor final class NexusChatPrivacy: ObservableObject {
    static let shared = NexusChatPrivacy()
    private static let storageKey = "nexus.chatPrivacy.protected.v1"
    @Published private(set) var policy: NexusChatPrivacyPolicy
    @Published private(set) var validating = false
    @Published private(set) var lastError: String?
    private let defaults: UserDefaults
    private var context: LAContext?
    struct Draft {
        var text = ""
        var photos: [Data] = []
        var files: [PendingAttachment] = []
        var populated: Bool { !text.isEmpty || !photos.isEmpty || !files.isEmpty }
    }
    private var drafts: [String: Draft] = [:]
    struct PickerDraft {
        var images: [PendingImage] = []
        var photos: [Data] = []
        var files: [PendingAttachment] = []
        var populated: Bool { !images.isEmpty || !photos.isEmpty || !files.isEmpty }
    }
    private var pickerDrafts: [String: PickerDraft] = [:]
    func stashPicker(_ draft: PickerDraft, key: String) { if draft.populated { pickerDrafts[key] = draft } }
    func takePicker(_ key: String) -> PickerDraft? {
        guard permits(key) else { return nil }; return pickerDrafts.removeValue(forKey: key)
    }
    func stash(_ draft: Draft, key: String) {
        if draft.populated { drafts[key] = draft }
    }
    func takeDraft(_ key: String, requiringAccess: Bool = true) -> Draft? {
        guard !requiringAccess || permits(key) else { return nil }
        return drafts.removeValue(forKey: key)
    }
    func discardDraft(_ key:String){drafts.removeValue(forKey:key)}
    func clearDrafts() { drafts.removeAll(); pickerDrafts.removeAll() }


    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        policy = NexusChatPrivacyPolicy(protected: Set(defaults.stringArray(forKey: Self.storageKey) ?? []))
    }

    func isProtected(_ key: String) -> Bool { policy.isProtected(key) }
    func permits(_ key: String) -> Bool { policy.permits(key) }
    var biometricAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    @discardableResult func protect(_ key: String) -> Bool {
        guard biometricAvailable else { lastError = "当前设备没有可用面容/指纹验证，无法启用会话隐私锁。"; return false }
        cancelEvaluation()
        policy.protect(key); persist()
        lastError = nil
        return true
    }

    /// Grant access until background, logout, or explicit lock.
    func unlock(_ key: String) async -> Bool {
        if policy.permits(key) { return true }
        return await evaluate(key, removing: false)
    }

    /// Disabling protection always needs a fresh OS prompt, even when the
    /// current session has an in-memory grant.
    func disableProtection(_ key: String) async -> Bool {
        guard policy.isProtected(key) else { return true }
        return await evaluate(key, removing: true)
    }

    func relockAll() {
        cancelEvaluation()
        policy.relock()
        lastError = nil
    }

    private func cancelEvaluation() {
        context?.invalidate()
        context = nil
        validating = false
    }
    private func persist() {
        defaults.set(Array(policy.protected).sorted(), forKey: Self.storageKey)
    }

    private func evaluate(_ key: String, removing: Bool) async -> Bool {
        guard !validating, policy.isProtected(key) else { return false }
        let ctx = LAContext()
        ctx.localizedCancelTitle = "取消"
        ctx.localizedFallbackTitle = ""
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            lastError = "系统面容/指纹验证不可用，会话仍受保护。"
            return false
        }
        let epoch = policy.epoch
        context = ctx; validating = true; lastError = nil
        let ok = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                               localizedReason: removing ? "取消本机会话隐私保护" : "查看受保护会话") { success, _ in
                cont.resume(returning: success)
            }
        }
        // Background or logout may have invalidated the context; never let a
        // late success restore a grant or alter the newly selected session.
        guard context === ctx else { return false }
        context = nil; validating = false
        guard !Task.isCancelled, ok else {
            lastError = "未通过系统验证，会话保持锁定。"
            return false
        }
        let allowed = removing
            ? policy.removeProtection(key, epoch: epoch, verified: true)
            : policy.authorize(key, epoch: epoch, verified: true)
        if removing && allowed { persist() }
        return allowed
    }
}

/// Render only this safe placeholder while denied. Never overlay a live
/// plaintext conversation: screenshots/accessibility/search must not see it.
@MainActor struct NexusChatPrivacyGate: View {
    let key: String
    let onUnlocked: () -> Void
    @ObservedObject private var privacy = NexusChatPrivacy.shared
    var body: some View {
        VStack(spacing: NexusSpace.md) {
            Image(systemName: "lock.shield").font(.system(size: 44)).accessibilityHidden(true)
            Text("会话已锁定").font(NexusFont.title)
            Text("此保护仅适用于本机天枢原生会话；原版网页和服务端访问权限不受此锁影响。")
                .font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                .multilineTextAlignment(.center)
            Button {
                Task { if await privacy.unlock(key) { onUnlocked() } }
            } label: {
                HStack(spacing: NexusSpace.xs) {
                    if privacy.validating { ProgressView().controlSize(.small) }
                    Text("使用面容 / 指纹解锁")
                }
                .frame(minHeight: 44)
            }.buttonStyle(.borderedProminent).disabled(privacy.validating)
            if let error = privacy.lastError { InlineMessage(error) }
        }
        .padding(NexusSpace.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("conversation.privacy.locked")
    }
}

@MainActor extension AppModel {
    func chatPrivacyKey(_ scope: String, _ sid: String?) -> String? {
        guard let sid, !sid.isEmpty else { return nil }
        let normalized = (scope == "dot" || scope == "hermes") ? "hermes" : (providers.contains(where: { $0.id == scope }) ? "provider:" + scope : scope)
        return NexusChatPrivacyKey.make(server: serverURL, scope: normalized, session: sid)
    }
    func chatPrivacyPermits(_ scope: String, _ sid: String?) -> Bool {
        guard let sid, !sid.isEmpty else { return true }
        guard let key = chatPrivacyKey(scope, sid) else { return false }
        return NexusChatPrivacy.shared.permits(key)
    }
    func chatPrivacyProtected(_ scope: String, _ sid: String?) -> Bool {
        guard let key = chatPrivacyKey(scope, sid) else { return false }
        return NexusChatPrivacy.shared.isProtected(key)
    }
    func chatPrivacyTargetPermits(_ target: NexusTarget?) -> Bool {
        guard let target, ["session", "chat"].contains(target.type) else { return true }
        return chatPrivacyPermits(target.agent ?? "hermes", target.id)
    }
    private func composerDraftKey(_ scope:String,_ sid:String?,dot:Bool=false)->String? {
        guard let key=chatPrivacyKey(scope,sid),let cookie,!cookie.isEmpty else{return nil}
        return key + (dot ? ":dot":"") + ":owner:" + NexusQuickRecipient.hash(cookie)
    }
    private func persistentComposerKey(_ agent:String,_ sid:String?)->String? {
        guard let key=composerDraftKey(agent,sid) else{return nil}
        return "nexus.draft.scoped."+NexusQuickRecipient.hash(key)
    }
    func persistLegacyDraft(_ agent:String,_ text:String) {
        guard let key=persistentComposerKey(agent,currentSessionId[agent]) else{return}
        if chatPrivacyProtected(agent,currentSessionId[agent]) || text.isEmpty {UserDefaults.standard.removeObject(forKey:key)}
        else {UserDefaults.standard.set(text,forKey:key)}
    }
    func recoverLegacyUnconfirmedDraft(_ agent:String) {
        guard authenticated,!locked,chatPrivacyPermits(agent,currentSessionId[agent]),draft(for:agent).isEmpty,
              let old=legacyUnconfirmedDrafts.removeValue(forKey:agent) else{return}
        UserDefaults.standard.removeObject(forKey:"nexus.draft."+agent)
        setDraft(old,for:agent)
    }
    func stashHermesDraft(_ agent: String, _ sid: String?,switching:Bool=false) {
        guard let key=composerDraftKey(agent,sid),switching || chatPrivacyProtected(agent,sid) else{return}
        let live=NexusChatPrivacy.Draft(text:drafts[agent] ?? "")
        if live.populated {NexusChatPrivacy.shared.stash(live,key:key)}
        else if legacyDraftScopes[agent]==key {NexusChatPrivacy.shared.discardDraft(key)}
        if chatPrivacyProtected(agent,sid),let durable=persistentComposerKey(agent,sid){UserDefaults.standard.removeObject(forKey:durable)}
        drafts[agent]="";legacyDraftScopes.removeValue(forKey:agent)
    }
    func restoreHermesDraft(_ agent: String, _ sid: String) {
        guard chatPrivacyPermits(agent,sid),let key=composerDraftKey(agent,sid),legacyDraftScopes[agent] != key else{return}
        legacyDraftScopes[agent]=key
        if let saved=NexusChatPrivacy.shared.takeDraft(key,requiringAccess:false) {
            if (drafts[agent] ?? "").isEmpty {drafts[agent]=saved.text}
            else {NexusChatPrivacy.shared.stash(saved,key:key)}
        } else if (drafts[agent] ?? "").isEmpty,!chatPrivacyProtected(agent,sid),let durable=persistentComposerKey(agent,sid),let saved=UserDefaults.standard.string(forKey:durable){drafts[agent]=saved}
    }
    func discardStoredHermesDraft(_ agent:String,_ sid:String) {
        if let key=composerDraftKey(agent,sid) {NexusChatPrivacy.shared.discardDraft(key);legacyDraftScopes[agent]=key}
        if let durable=persistentComposerKey(agent,sid),(drafts[agent] ?? "").isEmpty{UserDefaults.standard.removeObject(forKey:durable)}
    }
    func stashDotDraft(_ sid:String?,switching:Bool=false) {
        guard let key=composerDraftKey("hermes",sid,dot:true),switching || chatPrivacyProtected("hermes",sid) else{return}
        let live=NexusChatPrivacy.Draft(text:dotDraft,photos:dotPhotos,files:dotFiles)
        if live.populated {NexusChatPrivacy.shared.stash(live,key:key)}
        else if dotDraftScope==key {NexusChatPrivacy.shared.discardDraft(key)}
        dotDraft="";dotPhotos=[];dotFiles=[];dotDraftScope=nil
    }
    func restoreDotDraft(_ sid:String) {
        guard chatPrivacyPermits("hermes",sid),let key=composerDraftKey("hermes",sid,dot:true),dotDraftScope != key else{return}
        dotDraftScope=key
        guard let saved=NexusChatPrivacy.shared.takeDraft(key,requiringAccess:false) else{return}
        if dotDraft.isEmpty && dotPhotos.isEmpty && dotFiles.isEmpty {
            dotDraft=saved.text;dotPhotos=saved.photos;dotFiles=saved.files
        } else {NexusChatPrivacy.shared.stash(saved,key:key)}
    }
    func discardStoredDotDraft(_ sid:String) {
        if let key=composerDraftKey("hermes",sid,dot:true){NexusChatPrivacy.shared.discardDraft(key);dotDraftScope=key}
    }
    func stashProviderDraft(_ id: String, _ sid: String?) {
        guard let key = chatPrivacyKey("provider:" + id, sid), NexusChatPrivacy.shared.isProtected(key) else { return }
        NexusChatPrivacy.shared.stash(.init(text: providerDrafts[id] ?? ""), key: key)
        providerDrafts[id] = ""
    }
    func restoreProviderDraft(_ id: String, _ sid: String) {
        guard let key = chatPrivacyKey("provider:" + id, sid), let saved = NexusChatPrivacy.shared.takeDraft(key) else { return }
        providerDrafts[id] = saved.text
    }
    func relockNativeChats() {
        stashHermesDraft("hermes", currentSessionId["hermes"])
        stashDotDraft(dotSessionId)
        for (id,sid) in providerCurrentSession { stashProviderDraft(id, sid) }
        let hadGrant = !NexusChatPrivacy.shared.policy.grants.isEmpty
        NexusChatPrivacy.shared.relockAll()
        if hadGrant { NexusReplyReader.shared.stop() }
    }
}
