import Foundation
import NexusHermesKitUI

/// Single entry point route table for every inbound URL:
/// `nexus://…` (tabs / targets / DSH pair|open), `nexus-hermes://…`, and `dsh` pair links.
public enum AppRoute: Equatable {
    case dsh(DSHDeepLink)
    case hermes(HermesDeepLink)
    case nexus(NexusDeepLink)
    case unknown
}

public enum AppRouteParser {
    public static func parse(_ url: URL) -> AppRoute {
        if let dsh = DSHDeepLink.parse(url) { return .dsh(dsh) }
        if let hermes = HermesDeepLink.parse(url) { return .hermes(hermes) }
        if let nexus = parseNexusDeepLink(url) { return .nexus(nexus) }
        return .unknown
    }
}
