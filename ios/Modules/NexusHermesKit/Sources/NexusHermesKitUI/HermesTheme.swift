#if canImport(SwiftUI)
import SwiftUI
import NexusHermesKit

#if canImport(UIKit) && os(iOS)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// 与 `NexusCore.DesignSystem` 对齐的本地 token 镜像。
/// UI 包不依赖 NexusCore；后续抽 `NexusDesignSystem` 时，这里应改为共享依赖。
public enum HermesPalette {
    public static let background = dynamic(light: 0xF2F2F7, dark: 0x000000)
    public static let surface = dynamic(light: 0xFFFFFF, dark: 0x1C1C1E)
    public static let surfaceElevated = dynamic(light: 0xFFFFFF, dark: 0x2C2C2E)
    public static let groupedFill = dynamic(light: 0xE5E5EA, dark: 0x2C2C2E)
    public static let separator = dynamic(light: 0xD1D1D6, dark: 0x38383A)
    public static let textPrimary = dynamic(light: 0x000000, dark: 0xFFFFFF)
    public static let textSecondary = dynamic(light: 0x6C6C70, dark: 0x98989F)
    public static let textTertiary = dynamic(light: 0x6C6C70, dark: 0x98989F)
    public static let accent = dynamic(light: 0x007AFF, dark: 0x0A84FF)
    public static let success = dynamic(light: 0x248A3D, dark: 0x30D158)
    public static let warning = dynamic(light: 0xB2500E, dark: 0xFFD60A)
    public static let danger = dynamic(light: 0xC9271E, dark: 0xFF453A)
    public static let info = dynamic(light: 0x4340C9, dark: 0x7D7AFF)
    public static let codeBackground = dynamic(light: 0xF5F5F7, dark: 0x1C1C1E)
    public static let hermes = dynamic(light: 0xB2500E, dark: 0xFF9F0A)

    public static let groupedBackground = background

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        #if canImport(UIKit) && os(iOS)
        return Color(UIColor { traits in
            Self.uiColor(traits.userInterfaceStyle == .dark ? dark : light)
        })
        #elseif canImport(AppKit)
        return Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return Self.nsColor(isDark ? dark : light)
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

public enum HermesSpace {
    public static let xxs: CGFloat = 2
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 32
}

public enum HermesRadius {
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
}

public enum HermesFont {
    public static let largeTitle = Font.system(.largeTitle).weight(.bold)
    public static let title = Font.title2.weight(.semibold)
    public static let headline = Font.headline
    public static let body = Font.body
    public static let callout = Font.callout
    public static let footnote = Font.footnote
    public static let caption = Font.caption
    public static let caption2 = Font.system(size: 12)
    public static let mono = Font.system(.footnote, design: .monospaced)
    public static let monoSmall = Font.system(.caption, design: .monospaced)
    public static let numeric = Font.system(.title3, design: .rounded).weight(.semibold)
}

public enum HermesTone: Equatable {
    case neutral, accent, success, warning, danger, info

    public var color: Color {
        switch self {
        case .neutral: return HermesPalette.textSecondary
        case .accent: return HermesPalette.accent
        case .success: return HermesPalette.success
        case .warning: return HermesPalette.warning
        case .danger: return HermesPalette.danger
        case .info: return HermesPalette.info
        }
    }
}

public struct HermesStatusPill: View {
    public let text: String
    public let tone: HermesTone

    public init(_ text: String, tone: HermesTone = .neutral) {
        self.text = text
        self.tone = tone
    }

    public var body: some View {
        Text(text)
            .font(HermesFont.caption2.weight(.medium))
            .foregroundStyle(tone.color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(tone.color.opacity(0.14)))
            .lineLimit(1)
    }
}

public struct HermesErrorBanner: View {
    public let message: String
    public var retry: (() -> Void)?
    public var retryTitle: String

    public init(_ message: String, retry: (() -> Void)? = nil, retryTitle: String? = nil) {
        self.message = message
        self.retry = retry
        self.retryTitle = retryTitle ?? L10n.string("common.retry")
    }

    public var body: some View {
        HStack(alignment: .top, spacing: HermesSpace.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.footnote)
            Text(message)
                .font(HermesFont.footnote)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if let retry {
                Button(action: retry) {
                    Text(retryTitle)
                        .font(HermesFont.footnote.weight(.medium))
                }
                .buttonStyle(.borderless)
            }
        }
        .foregroundStyle(HermesPalette.danger)
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
            .fill(HermesPalette.danger.opacity(0.10)))
    }
}

public struct HermesLoadingRow: View {
    public let text: String

    public init(_ text: String = L10n.string("common.loading")) {
        self.text = text
    }

    public var body: some View {
        HStack(spacing: HermesSpace.sm) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(HermesFont.footnote)
                .foregroundStyle(HermesPalette.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, HermesSpace.sm)
    }
}

public struct HermesEmptyState: View {
    public let title: String
    public let systemImage: String
    public let description: String
    public var actionTitle: String?
    public var action: (() -> Void)?

    public init(_ title: String, systemImage: String, description: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: HermesSpace.sm) {
            Image(systemName: systemImage)
                .font(.system(size: 30))
                .foregroundStyle(HermesPalette.textTertiary)
            Text(title)
                .font(HermesFont.headline)
                .foregroundStyle(HermesPalette.textPrimary)
            Text(description)
                .font(HermesFont.footnote)
                .foregroundStyle(HermesPalette.textSecondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(HermesFont.footnote.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, HermesSpace.xs)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, HermesSpace.xl)
        .padding(.horizontal, HermesSpace.lg)
    }
}

public struct HermesInlineMessage: View {
    public let text: String
    public let tone: HermesTone

    public init(_ text: String, tone: HermesTone = .info) {
        self.text = text
        self.tone = tone
    }

    public var body: some View {
        HStack(alignment: .top, spacing: HermesSpace.sm) {
            Image(systemName: tone == .danger ? "exclamationmark.circle.fill" : "info.circle.fill")
                .font(.footnote)
            Text(text)
                .font(HermesFont.footnote)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .foregroundStyle(tone.color)
        .padding(HermesSpace.md)
        .background(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
            .fill(tone.color.opacity(0.09)))
    }
}

public struct HermesSectionTitle: View {
    public let title: String
    public var trailing: String?

    public init(_ title: String, trailing: String? = nil) {
        self.title = title
        self.trailing = trailing
    }

    public var body: some View {
        HStack {
            Text(title)
                .font(HermesFont.caption.weight(.semibold))
                .foregroundStyle(HermesPalette.textSecondary)
                .textCase(.uppercase)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(HermesFont.caption2)
                    .foregroundStyle(HermesPalette.textTertiary)
            }
        }
        .padding(.horizontal, HermesSpace.xs)
    }
}

public struct HermesCopyButton: View {
    public let text: String
    public var label: String?
    @State private var copied = false

    public init(_ text: String, label: String? = nil) {
        self.text = text
        self.label = label
    }

    public var body: some View {
        Button {
            copyToPasteboard(text)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                Text(copied ? L10n.string("common.copied") : (label ?? L10n.string("common.copy")))
            }
            .font(HermesFont.caption2)
        }
        .buttonStyle(.borderless)
    }
}

private func copyToPasteboard(_ text: String) {
    #if canImport(UIKit) && os(iOS)
    UIPasteboard.general.string = text
    #elseif canImport(AppKit)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #endif
}

public enum HermesHaptics {
    public static func success() {
        #if canImport(UIKit) && os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }

    public static func warning() {
        #if canImport(UIKit) && os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        #endif
    }
}
#endif
