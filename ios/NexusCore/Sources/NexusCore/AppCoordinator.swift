#if os(iOS)
import Foundation
import NexusHermesKitUI

/// Single deep-link / notification router for the whole app:
/// `nexus://…` (tabs, targets, DSH pair/open), `nexus-hermes://…`, and DSH links.
/// Replaces the previous split between `NexusApp` (Hermes sheet), `RootView` (DSH)
/// and `AppModel` (nexus://) URL handling.
@MainActor
public final class AppCoordinator {
    public static let shared = AppCoordinator()

    public weak var model: AppModel?

    public init() {
        // Local notification taps and App Intents go through HermesDeepLinkRouter; route
        // them through the same coordinator path so the tab/engine switch is shared.
        HermesDeepLinkRouter.shared.onRoute = { [weak self] link in
            self?.routeHermes(link, publishPending: false)
        }
    }

    /// Entry point for `onOpenURL`. Returns true when the URL was claimed.
    @discardableResult
    public func handle(_ url: URL, model: AppModel) -> Bool {
        self.model = model
        switch AppRouteParser.parse(url) {
        case .dsh:
            let claimed = DSHCoordinator.shared.handle(url: url)
            if claimed { model.selectedTab = .dsh }
            return claimed
        case .hermes(let link):
            routeHermes(link, publishPending: true)
            return true
        case .nexus(let link):
            model.applyDeepLink(link)
            return true
        case .unknown:
            return false
        }
    }

    /// Hermes links always switch to the chat tab on the Hermes engine; the workspace
    /// consumes the pending link (no sheet, no duplicate presentation).
    public func routeHermes(_ link: HermesDeepLink, publishPending: Bool) {
        guard let model else { return }
        model.selectTab(.chat)
        Task { @MainActor in
            if model.selectedEngine != .hermes {
                await model.selectEngine(.hermes)
            }
            if publishPending {
                // URLs parsed by AppCoordinator are not yet in the router; publish once.
                HermesDeepLinkRouter.shared.pending = nil
                HermesDeepLinkRouter.shared.pending = link
            }
        }
    }
}
#endif
