import Foundation

/// Visual density changes spacing, never hit targets. System accessibility
/// text sizes always prefer the readable layout even if compact is selected.
enum NexusDisplayDensity: Int {
    case compact = 0, standard = 1, comfortable = 2
    static func resolve(_ raw: Int, accessibility: Bool) -> Self {
        accessibility ? .comfortable : (Self(rawValue: raw) ?? .standard)
    }
    var conversationSpacing: CGFloat {
        switch self { case .compact: return 14; case .standard: return 20; case .comfortable: return 26 }
    }
    var conversationInset: CGFloat {
        switch self { case .compact: return 12; case .standard: return 20; case .comfortable: return 16 }
    }
    var rowHeight: CGFloat {
        switch self { case .compact: return 44; case .standard: return 48; case .comfortable: return 54 }
    }
    var rowPadding: CGFloat {
        switch self { case .compact: return 4; case .standard: return 8; case .comfortable: return 12 }
    }
    var composerInset: CGFloat {
        switch self { case .compact: return 8; case .standard: return 14; case .comfortable: return 12 }
    }
}
