import SwiftUI
import NexusCore
import NexusHermesKitUI

@main
@MainActor
struct NexusApp: App {
    @StateObject private var deepLinkRouter = HermesDeepLinkRouter.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .onOpenURL { url in
                    #if os(iOS)
                    if DSHInstanceStore.shared.handleDeepLink(url) { return }
                    #endif
                    _ = deepLinkRouter.handle(url)
                }
                .sheet(
                    isPresented: $deepLinkRouter.presentWorkspace,
                    onDismiss: { deepLinkRouter.dismissWorkspace() }
                ) {
                    HermesRootView()
                }
        }
    }
}
