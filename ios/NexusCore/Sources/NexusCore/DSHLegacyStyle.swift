#if os(iOS)
import SwiftUI

/// DSH 控制台从旧 App 移植的视觉 shim：把旧 Palette/NexusBackground/.nexusCard
/// 映射到基线 NexusCore DesignSystem，避免改 DSHConsoleView 的既有布局。
public struct Palette {
    public let scheme: ColorScheme
    public init(_ scheme: ColorScheme) { self.scheme = scheme }

    public var bg: Color { Color.nexusBackground }
    public var bg2: Color { Color.nexusGroupedFill.opacity(scheme == .dark ? 0.35 : 0.6) }
    public var card: Color { Color.nexusSurface }
    public var border: Color { Color.nexusSeparator.opacity(0.6) }
    public var text: Color { Color.nexusTextPrimary }
    public var muted: Color { Color.nexusTextSecondary }
    public var accent: Color { Color.nexusAgentDsh }
    public var accent2: Color { Color.nexusAccent }
    public var hermes: Color { Color.nexusAgentHermes }
    public var dsh: Color { Color.nexusAgentDsh }
    public var bad: Color { Color.nexusDanger }
    public var warn: Color { Color.nexusWarning }
    public var ok: Color { Color.nexusSuccess }

    public func agentColor(_ id: String) -> Color {
        switch id {
        case "hermes": return hermes
        case "dsh": return dsh
        default: return accent
        }
    }
}

struct NexusBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            Color.nexusBackground
            LinearGradient(colors: [Color.nexusBackground, Color.nexusGroupedFill.opacity(scheme == .dark ? 0.35 : 0.6)], startPoint: .top, endPoint: .bottom)
        }.ignoresSafeArea()
    }
}

extension View {
    func nexusCard(_ p: Palette, radius: CGFloat = 18) -> some View {
        self.padding(14)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(p.card))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(p.border, lineWidth: 1))
    }
}
#endif
