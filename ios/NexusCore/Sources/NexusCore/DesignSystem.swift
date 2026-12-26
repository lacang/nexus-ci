import SwiftUI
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

    /// 统一动态色：浅色 / 深色各一个 sRGB 值。
    static func nexusDynamic(light: UInt32, dark: UInt32) -> Color {
        #if canImport(UIKit) && os(iOS)
        return Color(UIColor { traits in
            nexusUIColor(traits.userInterfaceStyle == .dark ? dark : light)
        })
        #elseif canImport(AppKit)
        return Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return nexusNSColor(isDark ? dark : light)
        })
        #else
        return Color(hex: String(format: "#%06x", light))
        #endif
    }
}

#if canImport(UIKit) && os(iOS)
private func nexusUIColor(_ hex: UInt32) -> UIColor {
    UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0, alpha: 1)
}
#elseif canImport(AppKit)
private func nexusNSColor(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0, alpha: 1)
}
#endif

public extension Color {
    static let chatPaper = Color.nexusDynamic(light: 0xFFFFFF, dark: 0x101012)
    static let chatFill = Color.nexusDynamic(light: 0xF6EDF2, dark: 0x30272D)
    static let nexusBackground = Color.nexusDynamic(light: 0xF2F2F7, dark: 0x000000)
    static let nexusSurface = Color.nexusDynamic(light: 0xFFFFFF, dark: 0x1C1C1E)
    static let nexusSurfaceElevated = Color.nexusDynamic(light: 0xFFFFFF, dark: 0x2C2C2E)
    static let nexusGroupedFill = Color.nexusDynamic(light: 0xE5E5EA, dark: 0x2C2C2E)
    static let nexusSeparator = Color.nexusDynamic(light: 0xD1D1D6, dark: 0x38383A)
    static let nexusTextPrimary = Color.nexusDynamic(light: 0x000000, dark: 0xFFFFFF)
    static let nexusTextSecondary = Color.nexusDynamic(light: 0x6C6C70, dark: 0x98989F)
    static let nexusTextTertiary = Color.nexusDynamic(light: 0x8E8E93, dark: 0x636366)
    static var nexusAccent: Color { NexusBackdrop.tint(UserDefaults.standard.integer(forKey:"accentIndex")) }
    static let nexusSuccess = Color.nexusDynamic(light: 0x248A3D, dark: 0x30D158)
    static let nexusWarning = Color.nexusDynamic(light: 0xB2500E, dark: 0xFFD60A)
    static let nexusDanger = Color.nexusDynamic(light: 0xC9271E, dark: 0xFF453A)
    static let nexusInfo = Color.nexusDynamic(light: 0x4340C9, dark: 0x7D7AFF)
    static let nexusCodeBackground = Color.nexusDynamic(light: 0xF5F5F7, dark: 0x1C1C1E)
    static let nexusAgentHermes = Color.nexusDynamic(light: 0xB2500E, dark: 0xFF9F0A)
    static let nexusAgentDsh = Color.nexusDynamic(light: 0x0B6E7F, dark: 0x40C8E0)
    static let nexusAgentDshMac = Color.nexusDynamic(light: 0x4340C9, dark: 0x7D7AFF)
    static let nexusAgentCodex = Color.nexusDynamic(light: 0x8944AB, dark: 0xDA8FFF)
    static let nexusAgentZero = Color.nexusDynamic(light: 0x2C7A5B, dark: 0x5FD3A2)
    static let nexusAgentNeutral = Color.nexusDynamic(light: 0x6C6C70, dark: 0x98989F)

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
    public static let caption2 = Font.caption2
    public static let mono = Font.system(.footnote, design: .monospaced)
    public static let monoSmall = Font.system(.caption, design: .monospaced)
    public static let numeric = Font.system(.title3, design: .rounded).weight(.semibold)
}

// MARK: - 触觉
public enum Haptics {
    @MainActor static func tick() {
        #if os(iOS)
        if !UserDefaults.standard.bool(forKey:"quietTaps") { UISelectionFeedbackGenerator().selectionChanged() }
        #endif
    }
    @MainActor
    public static func impact() {
        #if canImport(UIKit) && os(iOS)
        guard !UserDefaults.standard.bool(forKey:"quietTaps") else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }
    @MainActor
    public static func success() {
        #if canImport(UIKit) && os(iOS)
        guard !UserDefaults.standard.bool(forKey:"quietTaps") else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }
    @MainActor
    public static func warning() {
        #if canImport(UIKit) && os(iOS)
        guard !UserDefaults.standard.bool(forKey:"quietTaps") else { return }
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
                Button("重试", action: retry).font(NexusFont.footnote.weight(.medium))
            }
        }
        .foregroundStyle(Color.nexusDanger)
        .padding(NexusSpace.md)
        .background(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous).fill(Color.nexusDanger.opacity(0.10)))
    }
}

public struct LoadingRow: View {
    public let text: String
    public init(_ text: String = "加载中…") { self.text = text }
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
        self.value = (missingIfEmpty && trimmed.isEmpty) ? "未获取到" : trimmed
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
    public var label: String = "复制"
    public init(_ text: String, label: String = "复制") { self.text = text; self.label = label }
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
                        let attr = (try? AttributedString(markdown: trimmed, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(trimmed)
                        Text(attr)
                            .lineSpacing(5)
                            .font(NexusFont.body)
                            .foregroundStyle(Color.nexusTextPrimary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                case .code(let lang, let code):
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(lang.isEmpty ? "代码" : lang).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                            Spacer()
                            Button("复制") { NexusPlatform.copy(code) }.font(NexusFont.caption2).buttonStyle(.borderless)
                        }
                        .padding(.horizontal, NexusSpace.md)
                        .padding(.vertical, NexusSpace.xs)
                        .background(Color.nexusGroupedFill.opacity(0.6))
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
                    .overlay(RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous).stroke(Color.nexusSeparator.opacity(0.6), lineWidth: 1))
                }
            }
        }
    }
}

// MARK: - 消息气泡
public struct ChatMessageBubble: View {
    public let message: ChatMessage
    @State private var localRating = 0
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
                            .background(RoundedRectangle(cornerRadius: NexusRadius.lg, style: .continuous).fill(Color.chatFill))
                            .textSelection(.enabled)
                    }
                    ForEach(message.attachments) { a in
                        Button { onAttachment?(a) } label: {
                            Label(a.name ?? "附件", systemImage: "paperclip")
                                .font(NexusFont.caption2).foregroundStyle(Color.nexusAccent).lineLimit(1)
                                .padding(.horizontal, NexusSpace.sm).padding(.vertical, NexusSpace.xs)
                                .background(RoundedRectangle(cornerRadius: NexusRadius.sm, style: .continuous).fill(Color.nexusGroupedFill))
                        }.buttonStyle(.plain)
                    }
                }
            }
        } else if message.role == "system" {
            Text(message.text).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: NexusSpace.xs) {
                MarkdownText(message.text)
                HStack(spacing: 2) {
                    if message.interrupted {
                        Text("已中断").font(NexusFont.caption2).foregroundStyle(Color.nexusWarning)
                    }
                    if !message.text.isEmpty {
                        Button { NexusPlatform.copy(message.text) } label: {
                            Image(systemName: "doc.on.doc").frame(width: 36, height: 36)
                        }.accessibilityLabel("复制回复")
                        Button { localRating = localRating == 1 ? 0 : 1 } label: {
                            Image(systemName: localRating == 1 ? "hand.thumbsup.fill" : "hand.thumbsup").frame(width: 32, height: 36)
                        }.accessibilityLabel("本机评价：赞")
                        Button { localRating = localRating == -1 ? 0 : -1 } label: {
                            Image(systemName: localRating == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown").frame(width: 32, height: 36)
                        }.accessibilityLabel("本机评价：不赞")
                        NexusReplyReadButton(message: message)
                        ShareLink(item: message.text) {
                            Image(systemName: "square.and.arrow.up").frame(width: 36, height: 36)
                        }.accessibilityLabel("分享回复")
                        Menu {
                            Text(nexusClock(message.ts))
                            if let name = message.model { Text(name) }
                        } label: {
                            Image(systemName: "ellipsis").frame(width: 36, height: 36)
                        }.accessibilityLabel("回复信息")
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .font(.subheadline)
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
