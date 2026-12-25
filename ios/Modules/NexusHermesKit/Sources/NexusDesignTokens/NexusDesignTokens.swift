#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit) && os(iOS)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// 全局唯一设计 token 来源（R2-F-15）。
///
/// `ios/NexusCore/Sources/NexusCore/DesignSystem.swift` 的 `Color.nexus*`
/// 与 `NexusHermesKitUI/HermesTheme.swift` 的 `HermesPalette.*` 只保留别名，
/// 不得再重复定义色值；跨 target 通过本 SwiftPM target 共享。
public enum NexusTokens {
    // 基础动态色（浅色 / 深色各一个 sRGB hex）
    public static let chatPaper = dynamic(light: 0xFFFFFF, dark: 0x101012)
    public static let chatFill = dynamic(light: 0xF6EDF2, dark: 0x30272D)
    public static let background = dynamic(light: 0xF2F2F7, dark: 0x000000)
    public static let surface = dynamic(light: 0xFFFFFF, dark: 0x1C1C1E)
    public static let surfaceElevated = dynamic(light: 0xFFFFFF, dark: 0x2C2C2E)
    public static let groupedFill = dynamic(light: 0xE5E5EA, dark: 0x2C2C2E)
    public static let separator = dynamic(light: 0xD1D1D6, dark: 0x38383A)
    public static let textPrimary = dynamic(light: 0x000000, dark: 0xFFFFFF)
    // 0.6.1 used #6C6C70/#98989F and #8E8E93/#636366; 0.8.1 raised readability
    // to #5E5E62/#A0A0A7 for both secondary/tertiary. Kept as the single documented
    // readability deviation from the 0.6.1 visual baseline.
    public static let textSecondary = dynamic(light: 0x5E5E62, dark: 0xA0A0A7)
    public static let textTertiary = dynamic(light: 0x5E5E62, dark: 0xA0A0A7)
    /// Fixed blue semantic/accent constant; user-selectable app tint lives in
    /// `NexusBackdrop.tint(accentIndex)` (`Color.nexusAccent` / `HermesPalette.accent`).
    public static let accent = dynamic(light: 0x007AFF, dark: 0x0A84FF)
    public static let success = dynamic(light: 0x248A3D, dark: 0x30D158)
    public static let warning = dynamic(light: 0xB2500E, dark: 0xFFD60A)
    public static let danger = dynamic(light: 0xC9271E, dark: 0xFF453A)
    public static let info = dynamic(light: 0x4340C9, dark: 0x7D7AFF)
    public static let codeBackground = dynamic(light: 0xF5F5F7, dark: 0x1C1C1E)
    public static let agentHermes = dynamic(light: 0xB2500E, dark: 0xFF9F0A)
    public static let agentDsh = dynamic(light: 0x0B6E7F, dark: 0x40C8E0)
    public static let agentDshMac = dynamic(light: 0x4340C9, dark: 0x7D7AFF)
    public static let agentCodex = dynamic(light: 0x8944AB, dark: 0xDA8FFF)
    public static let agentZero = dynamic(light: 0x2C7A5B, dark: 0x5FD3A2)
    public static let agentNeutral = dynamic(light: 0x5E5E62, dark: 0xA0A0A7)

    // 状态 tint 白名单（R2-F-14）：只允许这组 0.14 不透明度底色，其余非材质底一律实色。
    // 每个状态 tint 容器必须配 1pt 实色语义描边（NexusTokens.separator 或对应状态色）。
    public static let stateTintAccent = accent.opacity(0.14)
    public static let stateTintInfo = info.opacity(0.14)
    public static let stateTintWarning = warning.opacity(0.14)
    public static let stateTintDanger = danger.opacity(0.14)
    public static let stateTintSuccess = success.opacity(0.14)
    public static let stateTintText = textSecondary.opacity(0.14)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        #if canImport(UIKit) && os(iOS)
        return Color(UIColor { traits in
            uiColor(traits.userInterfaceStyle == .dark ? dark : light)
        })
        #elseif canImport(AppKit)
        return Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return nsColor(isDark ? dark : light)
        })
        #else
        return Color(red: Double((light >> 16) & 0xFF) / 255.0,
                     green: Double((light >> 8) & 0xFF) / 255.0,
                     blue: Double(light & 0xFF) / 255.0)
        #endif
    }

    #if canImport(UIKit) && os(iOS)
    private static func uiColor(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: 1)
    }
    #endif

    #if canImport(AppKit)
    private static func nsColor(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: 1)
    }
    #endif
}
#endif
