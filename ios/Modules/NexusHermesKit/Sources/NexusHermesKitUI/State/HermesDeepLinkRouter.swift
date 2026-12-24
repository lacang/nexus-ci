#if canImport(SwiftUI)
import Foundation
import SwiftUI
import Combine

/// App 级深链/Intent 路由。冷启动由 `NexusApp.onOpenURL` 写入，工作区出现后消费。
@MainActor
public final class HermesDeepLinkRouter: ObservableObject {
    public static let shared = HermesDeepLinkRouter()

    @Published public var pending: HermesDeepLink?
    @Published public var presentWorkspace = false

    public init() {}

    @discardableResult
    public func handle(_ url: URL) -> Bool {
        guard let link = HermesDeepLink.parse(url) else { return false }
        handle(link)
        return true
    }

    public func handle(_ link: HermesDeepLink) {
        pending = link
        presentWorkspace = true
    }

    public func consume() -> HermesDeepLink? {
        let link = pending
        pending = nil
        return link
    }

    public func dismissWorkspace() {
        presentWorkspace = false
    }
}
#endif
