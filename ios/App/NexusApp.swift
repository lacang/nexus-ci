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
                    // DSH 深链统一由 RootView 消费，避免两个入口重复 preflight/add；这里只处理 Hermes 深链。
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
