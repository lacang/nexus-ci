#if os(iOS)
import Foundation

/// Single navigation/entry point for the DSH tab: console presentation, deep links,
/// and native-session / remote-instance targeting.
@MainActor
public final class DSHCoordinator {
    public static let shared = DSHCoordinator()

    private let store: DSHInstanceStore

    public init(store: DSHInstanceStore? = nil) {
        self.store = store ?? DSHInstanceStore.shared
    }

    /// Open the DSH console for an instance (or the current one), optionally straight
    /// into the instance manager. The only caller-facing way to present the console.
    public func open(instanceID: UUID? = nil, manage: Bool = false) {
        store.openConsole(instanceID: instanceID, manage: manage)
    }

    /// Open the full DSH web shell straight into a native session (native -> web).
    public func openWeb(sessionID: String?) {
        store.pendingOpenSessionID = sessionID
        store.openConsole()
    }

    /// Route a `nexus://dsh…` link. Returns true when the link belongs to DSH.
    @discardableResult
    public func handle(url: URL) -> Bool {
        store.handleDeepLink(url)
    }

    /// Route a DSH chat/notification target: remote instance console by id, otherwise a
    /// native DSH session/task inside the DSH tab; without ids it lands on the DSH hub.
    public func openTarget(sessionID: String?, taskID: String?, model: AppModel? = nil) {
        model?.selectedTab = .dsh
        if let sessionID, !sessionID.isEmpty {
            if let instance = store.matchingInstance(identifier: sessionID) {
                open(instanceID: instance.id)
                return
            }
            model?.pendingNativeSessionID = sessionID
            model?.pendingNativeTaskID = nil
            return
        }
        if let taskID, !taskID.isEmpty {
            model?.pendingNativeTaskID = taskID
        }
    }
}
#endif
