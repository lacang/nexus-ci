import SwiftUI
import NexusDesignTokens
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - 设计令牌
public extension Color {
    init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: h).scanHexInt64(&int)
        let r, g, b: UInt64
        switch h.count {
        case 3: (r, g, b) = ((int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: (r, g, b) = (int >> 16, int >> 8 & 0xFF, int & 0xFF)
        default: (r, g, b) = (0, 0, 0)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: 1)
    }

}

public extension Color {
    // 唯一来源：NexusDesignTokens.NexusTokens（R2-F-15）；此处仅命名别名。
    static let chatPaper = NexusTokens.chatPaper
    static let chatFill = NexusTokens.chatFill
    static let nexusBackground = NexusTokens.background
    static let nexusChatPaper = NexusTokens.chatPaper
    static let nexusChatFill = NexusTokens.chatFill
    static let nexusSurface = NexusTokens.surface
    static let nexusSurfaceElevated = NexusTokens.surfaceElevated
    static let nexusGroupedFill = NexusTokens.groupedFill
    static let nexusSeparator = NexusTokens.separator
    static let nexusTextPrimary = NexusTokens.textPrimary
    static let nexusTextSecondary = NexusTokens.textSecondary
    static let nexusTextTertiary = NexusTokens.textTertiary
    /// 0.6.1: user-selectable theme color via `accentIndex` (default pink).
    static var nexusAccent: Color { NexusBackdrop.tint(NexusAccentStore.currentAccentIndex) }
    static let nexusSuccess = NexusTokens.success
    static let nexusWarning = NexusTokens.warning
    static let nexusDanger = NexusTokens.danger
    static let nexusInfo = NexusTokens.info
    static let nexusCodeBackground = NexusTokens.codeBackground
    static let nexusAgentHermes = NexusTokens.agentHermes
    static let nexusAgentDsh = NexusTokens.agentDsh
    static let nexusAgentDshMac = NexusTokens.agentDshMac
    static let nexusAgentCodex = NexusTokens.agentCodex
    static let nexusAgentZero = NexusTokens.agentZero
    static let nexusAgentNeutral = NexusTokens.agentNeutral
    static func nexusAgent(_ id: String) -> Color {
        switch id {
        case "hermes", "dot": return .nexusAgentHermes
        case "dsh": return .nexusAgentDsh
        case "dsh-mac", "dshmac": return .nexusAgentDshMac
        case "codex": return .nexusAgentCodex
        case "zero": return .nexusAgentZero
        default: return .nexusAgentNeutral
        }
    }
}

/// 状态 tint 白名单（R2-F-14）：仅这些 0.14 状态底色可出现在卡片/图例/提示中。
/// 每个 tint 容器必须配 1pt 实色语义描边；其余非材质底一律实色 token（禁止 <0.14 的半透明底）。
public enum NexusStateTint {
    public static var accent: Color { Color.nexusAccent.opacity(0.14) }
    public static let info = NexusTokens.stateTintInfo
    public static let warning = NexusTokens.stateTintWarning
    public static let danger = NexusTokens.stateTintDanger
    public static let success = NexusTokens.stateTintSuccess
    public static let text = NexusTokens.stateTintText
}

public enum NexusTone: String, CaseIterable {
    case neutral, accent, success, warning, danger, info
    public var color: Color {
        switch self {
        case .neutral: return .nexusTextSecondary
        case .accent: return .nexusAccent
        case .success: return .nexusSuccess
        case .warning: return .nexusWarning
        case .danger: return .nexusDanger
        case .info: return .nexusInfo
        }
    }
    public static func severity(_ value: String?) -> NexusTone {
        switch (value ?? "").lowercased() {
        case "critical", "high", "error", "failed", "fault", "danger": return .danger
        case "warning", "warn", "medium": return .warning
        case "info", "low": return .info
        case "online", "ok", "success", "resolved", "active": return .success
        default: return .neutral
        }
    }
    public static func status(_ value: String?) -> NexusTone {
        switch (value ?? "").lowercased() {
        case "online", "running", "active", "completed", "done", "success", "resolved", "ok": return .success
        case "queued", "pending", "scheduled", "waiting": return .accent
        case "failed", "error", "fault", "critical": return .danger
        case "stopped", "cancelled", "offline", "disabled": return .neutral
        default: return .warning
        }
    }
}

public enum NexusSpace {
    public static let xxs: CGFloat = 2
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
    public static let xl: CGFloat = 24
    public static let xxl: CGFloat = 32
}

public enum NexusRadius {
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 12
    public static let lg: CGFloat = 16
}

public enum NexusFont {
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

// MARK: - 触觉
public enum Haptics {
    @MainActor
    public static func impact() {
        #if canImport(UIKit) && os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }
    @MainActor
    public static func success() {
        #if canImport(UIKit) && os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }
    @MainActor
    public static func warning() {
        #if canImport(UIKit) && os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        #endif
    }
}

// MARK: - 基础组件
public struct StatusPill: View {
    public let text: String
    public let tone: NexusTone
    public init(_ text: String, tone: NexusTone = .neutral) {
        self.text = text; self.tone = tone
    }
    public var body: some View {
        Text(text)
            .font(NexusFont.caption2.weight(.medium))
            .foregroundStyle(tone.color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(tone.color.opacity(0.14)))
            .lineLimit(1)
    }
}

public struct ErrorBanner: View {
    public let message: String
    public var retry: (() -> Void)?
    public init(_ message: String, retry: (() -> Void)? = nil) {
        self.message = message; self.retry = retry
    }
    public var body: some View {
        HStack(alignment: .top, spacing: NexusSpace.sm) {
            Image(systemName: "exclamationmark.triangle.fill").font(.footnote)
            Text(message).font(NexusFont.footnote).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if let retry {
                Button(CoreL10n.string("重试"), action: retry).font(NexusFont.footnote.weight(.medium))
            }
        }
        .foregroundStyle(Color.nexusDanger)
        .padding(NexusSpace.md)
        // 0.6.1 ErrorBanner: danger 0.10 fill, no 1pt outline.
        .background(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous).fill(Color.nexusDanger.opacity(0.10)))
    }
}

public struct LoadingRow: View {
    public let text: String
    public init(_ text: String = CoreL10n.string("加载中…")) { self.text = text }
    public var body: some View {
        HStack(spacing: NexusSpace.sm) {
            ProgressView().controlSize(.small)
            Text(text).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, NexusSpace.sm)
    }
}

public struct EmptyStateView: View {
    public let title: String
    public let systemImage: String
    public let description: String
    public init(_ title: String, systemImage: String, description: String) {
        self.title = title; self.systemImage = systemImage; self.description = description
    }
    public var body: some View {
        // 0.6.1: system ContentUnavailableView on iOS 17+/macOS 14+; keep 0.6.1 fallback.
        if #available(iOS 17.0, macOS 14.0, *) {
            ContentUnavailableView(title, systemImage: systemImage, description: Text(description))
        } else {
            VStack(spacing: NexusSpace.sm) {
                Image(systemName: systemImage).font(.system(size: 30)).foregroundStyle(Color.nexusTextTertiary)
                Text(title).font(NexusFont.headline).foregroundStyle(Color.nexusTextPrimary)
                Text(description).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .padding(.horizontal, NexusSpace.lg)
        }
    }
}

public struct KeyValueRow: View {
    public let label: String
    public let value: String
    public let missingIfEmpty: Bool
    public init(_ label: String, _ value: String?, missingIfEmpty: Bool = true) {
        self.label = label
        let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.value = (missingIfEmpty && trimmed.isEmpty) ? CoreL10n.string("未获取到") : trimmed
        self.missingIfEmpty = missingIfEmpty
    }
    public var body: some View {
        HStack(alignment: .top, spacing: NexusSpace.md) {
            Text(label).font(NexusFont.footnote).foregroundStyle(Color.nexusTextSecondary)
                .frame(width: 76, alignment: .leading)
            Text(value).font(NexusFont.footnote).foregroundStyle(Color.nexusTextPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .multilineTextAlignment(.leading)
        }
    }
}

public struct CopyButton: View {
    public let text: String
    public var label: String = CoreL10n.string("复制")
    public init(_ text: String, label: String = CoreL10n.string("复制")) { self.text = text; self.label = label }
    public var body: some View {
        Button {
            NexusPlatform.copy(text)
            Haptics.impact()
        } label: {
            Label(label, systemImage: "doc.on.doc").font(NexusFont.caption)
        }
        .buttonStyle(.borderless)
    }
}

public struct CopyablePathRow: View {
    public let label: String?
    public let path: String
    public init(label: String? = nil, path: String) {
        self.label = label; self.path = path
    }
    public var body: some View {
        HStack(alignment: .top, spacing: NexusSpace.sm) {
            VStack(alignment: .leading, spacing: NexusSpace.xxs) {
                if let label, !label.isEmpty {
                    Text(label).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                }
                Text(path).font(NexusFont.monoSmall).foregroundStyle(Color.nexusTextPrimary)
                    .textSelection(.enabled)
                    .lineLimit(4)
            }
            Spacer(minLength: 0)
            CopyButton(path)
        }
    }
}

public struct SectionTitle: View {
    public let title: String
    public var trailing: String?
    public init(_ title: String, trailing: String? = nil) { self.title = title; self.trailing = trailing }
    public var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(NexusFont.headline).foregroundStyle(Color.nexusTextPrimary)
            Spacer()
            if let trailing, !trailing.isEmpty {
                Text(trailing).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
            }
        }
    }
}

public struct RowChevron: View {
    public init() {}
    public var body: some View {
        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.nexusTextTertiary)
    }
}

// MARK: - Markdown / 代码块
public struct MarkdownText: View {
    public let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        let blocks = parseMarkdownBlocks(text)
        VStack(alignment: .leading, spacing: NexusSpace.sm) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .prose(let s):
                    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        let attr = (try? AttributedString(markdown: trimmed)) ?? AttributedString(trimmed)
                        Text(attr)
                            .font(NexusFont.body)
                            .foregroundStyle(Color.nexusTextPrimary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                case .code(let lang, let code):
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(lang.isEmpty ? CoreL10n.string("代码") : lang).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                            Spacer()
                            Button(CoreL10n.string("复制")) { NexusPlatform.copy(code) }.font(NexusFont.caption2).buttonStyle(.borderless)
                        }
                        .padding(.horizontal, NexusSpace.md)
                        .padding(.vertical, NexusSpace.xs)
                        .background(Color.nexusGroupedFill)
                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(code)
                                .font(NexusFont.monoSmall)
                                .foregroundStyle(Color.nexusTextPrimary)
                                .textSelection(.enabled)
                                .padding(NexusSpace.md)
                        }
                    }
                    .background(Color.nexusCodeBackground)
                    .clipShape(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous).stroke(Color.nexusSeparator, lineWidth: 1))
                }
            }
        }
    }
}

// MARK: - 消息气泡
public struct ChatMessageBubble: View {
    public let message: ChatMessage
    public var onAttachment: ((AttachmentItem) -> Void)?
    public init(message: ChatMessage, onAttachment: ((AttachmentItem) -> Void)? = nil) {
        self.message = message; self.onAttachment = onAttachment
    }
    public var body: some View {
        if message.role == "user" {
            HStack {
                Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: NexusSpace.xs) {
                    if !message.localImages.isEmpty {
                        ForEach(Array(message.localImages.enumerated()), id: \.offset) { _, data in
                            if let img = nexusImageFromData(data) {
                                img.resizable().scaledToFit().frame(maxWidth: 180, maxHeight: 180)
                                    .clipShape(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous))
                            }
                        }
                    }
                    if !message.text.isEmpty {
                        Text(message.text)
                            .font(NexusFont.body)
                            .foregroundStyle(Color.nexusTextPrimary)
                            .padding(.horizontal, NexusSpace.md)
                            .padding(.vertical, NexusSpace.sm)
                            .background(RoundedRectangle(cornerRadius: NexusRadius.lg, style: .continuous).fill(NexusStateTint.accent))
                            .overlay(RoundedRectangle(cornerRadius: NexusRadius.lg, style: .continuous).stroke(Color.nexusSeparator, lineWidth: 1))
                            .textSelection(.enabled)
                    }
                    ForEach(message.attachments) { a in
                        Button { onAttachment?(a) } label: {
                            Label(a.name ?? CoreL10n.string("附件"), systemImage: "paperclip")
                                .font(NexusFont.caption2).foregroundStyle(Color.nexusAccent).lineLimit(1)
                                .padding(.horizontal, NexusSpace.sm).padding(.vertical, NexusSpace.xs)
                                .background(RoundedRectangle(cornerRadius: NexusRadius.sm, style: .continuous).fill(Color.nexusGroupedFill))
                        }.buttonStyle(.plain)
                    }
                    Text(nexusClock(message.ts)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                }
            }
        } else if message.role == "system" {
            Text(message.text).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: NexusSpace.xs) {
                MarkdownText(message.text)
                HStack(spacing: NexusSpace.md) {
                    Text(nexusClock(message.ts)).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                    if let model = message.model, !model.isEmpty {
                        Text(model).font(NexusFont.caption2).foregroundStyle(Color.nexusTextTertiary)
                    }
                    if message.interrupted {
                        Text(CoreL10n.string("已中断")).font(NexusFont.caption2).foregroundStyle(Color.nexusWarning)
                    }
                    if !message.text.isEmpty {
                        Button(CoreL10n.string("复制")) { NexusPlatform.copy(message.text) }
                            .font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary).buttonStyle(.borderless)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, NexusSpace.xxs)
        }
    }
}

public struct StreamingBubble: View {
    public let text: String
    public let status: String
    public init(text: String, status: String) {
        self.text = text; self.status = status
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: NexusSpace.sm) {
            if !text.isEmpty {
                MarkdownText(text)
            }
            if !status.isEmpty {
                HStack(spacing: NexusSpace.xs) {
                    ProgressView().controlSize(.small)
                    Text(status).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, NexusSpace.xxs)
    }
}

public func nexusImageFromData(_ data: Data) -> Image? {
    #if canImport(UIKit) && os(iOS)
    if let ui = UIImage(data: data) { return Image(uiImage: ui) }
    #elseif canImport(AppKit)
    if let ns = NSImage(data: data) { return Image(nsImage: ns) }
    #endif
    return nil
}

// MARK: - 通用行样式
public struct NexusListRow<Content: View>: View {
    public let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        content.padding(.vertical, NexusSpace.xs)
    }
}

public struct InlineMessage: View {
    public let text: String
    public let tone: NexusTone
    public init(_ text: String, tone: NexusTone = .danger) { self.text = text; self.tone = tone }
    public var body: some View {
        Text(text).font(NexusFont.footnote).foregroundStyle(tone.color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, NexusSpace.xxs)
    }
}
