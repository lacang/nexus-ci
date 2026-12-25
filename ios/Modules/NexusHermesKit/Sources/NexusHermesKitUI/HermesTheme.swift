#if canImport(SwiftUI)
import SwiftUI
import NexusHermesKit
import NexusDesignTokens

#if canImport(UIKit) && os(iOS)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// HermesKitUI 颜色别名：唯一来源是 `NexusDesignTokens.NexusTokens`（R2-F-15）。
/// 不再在此重复定义色值；`NexusCore.DesignSystem` 的 `Color.nexus*` 同样引用该来源。
public enum HermesPalette {
    public static let chatPaper = NexusTokens.chatPaper
    public static let chatFill = NexusTokens.chatFill
    public static let background = NexusTokens.background
    public static let surface = NexusTokens.surface
    public static let surfaceElevated = NexusTokens.surfaceElevated
    public static let groupedFill = NexusTokens.groupedFill
    public static let separator = NexusTokens.separator
    public static let textPrimary = NexusTokens.textPrimary
    public static let textSecondary = NexusTokens.textSecondary
    public static let textTertiary = NexusTokens.textTertiary
    /// 0.6.1: dynamic theme color from `accentIndex` (default pink).
    public static var accent: Color { NexusBackdrop.tint(NexusAccentStore.currentAccentIndex) }
    public static let success = NexusTokens.success
    public static let warning = NexusTokens.warning
    public static let danger = NexusTokens.danger
    public static let info = NexusTokens.info
    public static let codeBackground = NexusTokens.codeBackground
    public static let hermes = NexusTokens.agentHermes

    public static let groupedBackground = background

    // 状态 tint 白名单（R2-F-14）：0.14 不透明度，配 1pt 实色语义描边。
    public static var stateTintAccent: Color { accent.opacity(0.14) }
    public static let stateTintInfo = NexusTokens.stateTintInfo
    public static let stateTintWarning = NexusTokens.stateTintWarning
    public static let stateTintDanger = NexusTokens.stateTintDanger
    public static let stateTintSuccess = NexusTokens.stateTintSuccess
    public static let stateTintText = NexusTokens.stateTintText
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
    // 0.6.1 used Font.caption2 (11pt); 12pt is the one documented readability deviation.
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

    /// 状态底色只能取白名单 tint（0.14）；容器须加 1pt 实色描边。
    public var tint: Color {
        switch self {
        case .neutral: return HermesPalette.stateTintText
        case .accent: return HermesPalette.stateTintAccent
        case .success: return HermesPalette.stateTintSuccess
        case .warning: return HermesPalette.stateTintWarning
        case .danger: return HermesPalette.stateTintDanger
        case .info: return HermesPalette.stateTintInfo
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
            .background(Capsule().fill(tone.tint))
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
        // 0.6.1 ErrorBanner: danger 0.10 fill, no 1pt outline.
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
        VStack(spacing: HermesSpace.md) {
            Image(systemName: systemImage)
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(HermesPalette.accent)
                .symbolRenderingMode(.hierarchical)
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(HermesPalette.textPrimary)
                .multilineTextAlignment(.center)
            Text(description)
                .font(HermesFont.body)
                .foregroundStyle(HermesPalette.textSecondary)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(HermesFont.body.weight(.semibold))
                        .foregroundStyle(HermesPalette.chatPaper)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(HermesPalette.accent))
                }
                .buttonStyle(.plain)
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
            .fill(tone.tint))
        .overlay(RoundedRectangle(cornerRadius: HermesRadius.md, style: .continuous)
            .stroke(tone.color, lineWidth: 1))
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
