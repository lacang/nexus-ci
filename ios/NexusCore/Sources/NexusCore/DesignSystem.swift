import SwiftUI
import CryptoKit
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
    static let chatPaper = Color.nexusDynamic(light: 0xFCFCFC, dark: 0x151517)
    static let chatFill = Color.nexusDynamic(light: 0xF1F1F1, dark: 0x28282B)
    static let nexusBackground = Color.nexusDynamic(light: 0xF5F5F5, dark: 0x101012)
    static let nexusSurface = Color.nexusDynamic(light: 0xFFFFFF, dark: 0x1C1C1E)
    static let nexusSurfaceElevated = Color.nexusDynamic(light: 0xFFFFFF, dark: 0x2C2C2E)
    static let nexusGroupedFill = Color.nexusDynamic(light: 0xE5E5EA, dark: 0x2C2C2E)
    static let nexusSeparator = Color.nexusDynamic(light: 0xD1D1D6, dark: 0x38383A)
    static let nexusTextPrimary = Color.nexusDynamic(light: 0x000000, dark: 0xFFFFFF)
    static let nexusTextSecondary = Color.nexusDynamic(light: 0x6C6C70, dark: 0x98989F)
    static let nexusTextTertiary = Color.nexusDynamic(light: 0x73737A, dark: 0xA0A0A7)
    static var nexusAccent: Color {
        let pigment=NexusThemePalette.activePigment
        return .nexusDynamic(light:NexusThemePalette.control(pigment,dark:false),dark:NexusThemePalette.control(pigment,dark:true))
    }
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
    public static let xl: CGFloat = 24
    public static let control: CGFloat = 44
}

public enum NexusFont {
    public static let largeTitle = Font.system(.largeTitle).weight(.bold)
    public static let title = Font.title2.weight(.semibold)
    public static let headline = Font.headline.weight(.semibold)
    public static let body = Font.body.weight(.regular)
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


// MARK: - 复制成功反馈
#if canImport(UIKit) && os(iOS)
/// The one visible, non-blocking confirmation for custom clipboard actions.
/// It contains no copied content and works over sheets as well as native pages.
@MainActor
final class NexusCopyToast {
    static let shared = NexusCopyToast()
    private weak var toast: UIView?
    private var dismissal: Task<Void,Never>?

    func present() {
        dismissal?.cancel()
        toast?.removeFromSuperview()
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let window = scene.windows.first(where: { $0.isKeyWindow }) else { return }

        let container = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        container.translatesAutoresizingMaskIntoConstraints = false
        container.layer.cornerRadius = 20
        container.layer.cornerCurve = .continuous
        container.clipsToBounds = true
        container.isUserInteractionEnabled = false
        container.isAccessibilityElement = true
        container.accessibilityLabel = "已复制"
        container.accessibilityIdentifier = "clipboard.toast"
        container.accessibilityTraits = .staticText

        let icon = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
        icon.tintColor = .label
        icon.contentMode = .scaleAspectFit
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let title = UILabel()
        title.text = "已复制"
        title.font = .preferredFont(forTextStyle: .subheadline)
        title.adjustsFontForContentSizeCategory = true
        title.textColor = .label

        let row = UIStackView(arrangedSubviews: [icon,title])
        row.axis = .horizontal
        row.spacing = 8
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        container.contentView.addSubview(row)
        window.addSubview(container)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant:18),
            icon.heightAnchor.constraint(equalToConstant:18),
            row.leadingAnchor.constraint(equalTo:container.contentView.leadingAnchor,constant:15),
            row.trailingAnchor.constraint(equalTo:container.contentView.trailingAnchor,constant:-15),
            row.topAnchor.constraint(equalTo:container.contentView.topAnchor,constant:10),
            row.bottomAnchor.constraint(equalTo:container.contentView.bottomAnchor,constant:-10),
            container.centerXAnchor.constraint(equalTo:window.safeAreaLayoutGuide.centerXAnchor),
            container.topAnchor.constraint(equalTo:window.safeAreaLayoutGuide.topAnchor,constant:10),
            container.leadingAnchor.constraint(greaterThanOrEqualTo:window.safeAreaLayoutGuide.leadingAnchor,constant:12),
            container.trailingAnchor.constraint(lessThanOrEqualTo:window.safeAreaLayoutGuide.trailingAnchor,constant:-12)
        ])
        toast = container
        let reduce = UIAccessibility.isReduceMotionEnabled || UserDefaults.standard.bool(forKey:"nexus.reduceMotion")
        if !reduce {
            container.alpha = 0
            UIView.animate(withDuration:0.15) { container.alpha = 1 }
        }
        UIAccessibility.post(notification:.announcement, argument:"已复制")
        dismissal = Task { @MainActor [weak self, weak container] in
            do { try await Task.sleep(nanoseconds:2_400_000_000) } catch { return }
            guard let self, let container, self.toast === container else { return }
            if reduce { container.removeFromSuperview() }
            else { UIView.animate(withDuration:0.15,animations:{ container.alpha = 0 },completion:{ _ in container.removeFromSuperview() }) }
            self.toast = nil
        }
    }
}
#endif

// MARK: - 触控样式
// Decorative glass does not own any gesture. Apply this style to controls instead:
// one selection feedback on touch-down, accessible 44-point targets at call sites,
// and no spring motion when Reduce Motion is enabled.
struct NexusPressStyle: ButtonStyle {
    var hapticOnPress = true
    func makeBody(configuration: Configuration) -> some View {
        PressedLabel(configuration: configuration, hapticOnPress: hapticOnPress)
    }
    private struct PressedLabel: View {
        let configuration: ButtonStyle.Configuration
        let hapticOnPress: Bool
        @Environment(\.accessibilityReduceMotion) private var reducedMotion
        @AppStorage("nexus.reduceMotion") private var reduceAppMotion = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .opacity(!enabled ? 0.56 : configuration.isPressed ? 0.72 : 1)
                .scaleEffect(configuration.isPressed && enabled && !(reducedMotion || reduceAppMotion) ? 0.96 : 1)
                .animation((reducedMotion || reduceAppMotion) ? nil : .easeOut(duration: 0.13), value: configuration.isPressed)
                .onChange(of: configuration.isPressed) { pressed in
                    if pressed && enabled && hapticOnPress { Task { @MainActor in Haptics.tick() } }
                }
        }
    }
}

// Standard icon, with a larger tappable rectangle than the symbol itself.
struct NexusControlIcon: View {
    let symbol: String
    var size: CGFloat = 20
    var body: some View {
        NexusGlyph(symbol: symbol, size: size)
            .frame(minWidth: NexusRadius.control, minHeight: NexusRadius.control)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
    }
}

struct NexusMetricTile: View {
    let label: String
    let value: Int?
    let symbol: String
    let tone: NexusTone
    var body: some View {
        VStack(alignment: .leading, spacing: NexusSpace.xs) {
            Label(label, systemImage: symbol)
                .font(NexusFont.caption.weight(.medium))
                .foregroundStyle(Color.nexusTextSecondary)
            if let value {
                Text(value.formatted()).font(NexusFont.numeric).monospacedDigit().foregroundStyle(tone.color)
            } else {
                Text("未获取").font(NexusFont.caption.weight(.medium)).foregroundStyle(Color.nexusTextTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(NexusSpace.md)
        .background(Color.nexusGroupedFill.opacity(0.42), in: RoundedRectangle(cornerRadius: NexusRadius.md, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// The iOS grouped presentation is not an available macOS ListStyle.
// Retain native visual design on iPhone and a supported native list on Mac.
extension View {
    @ViewBuilder func nexusGroupedList() -> some View {
        #if os(iOS)
        self.listStyle(.insetGrouped).scrollDismissesKeyboard(.interactively)
        #else
        self.listStyle(.plain).scrollDismissesKeyboard(.interactively)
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
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(tone.color.opacity(0.14)))
            .lineLimit(1)
            .accessibilityLabel(text)
    }
}

public struct ErrorBanner: View {
    public let message: String
    public var retry: (() -> Void)?
    public var retrying: Bool
    public var retryLabel: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    public init(_ message: String, retrying:Bool = false, retryLabel:String = "重试", retry: (() -> Void)? = nil) {
        self.message = message; self.retrying = retrying; self.retryLabel = retryLabel; self.retry = retry
    }
    private var messageContent: some View {
        HStack(alignment:.top,spacing:NexusSpace.sm) {
            Image(systemName:"exclamationmark.triangle.fill").font(.footnote).accessibilityHidden(true)
            Text(message).font(NexusFont.footnote).multilineTextAlignment(.leading)
                .fixedSize(horizontal:false,vertical:true)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    @ViewBuilder private var retryControl: some View {
        if let retry {
            Button(action:retry) {
                Group {
                    if retrying { Label("正在重试",systemImage:"hourglass") }
                    else { Label(retryLabel,systemImage:"arrow.clockwise") }
                }.font(NexusFont.footnote.weight(.semibold))
                    .padding(.horizontal,8).frame(minWidth:44,minHeight:44)
                    .contentShape(Rectangle())
                    .nexusControlGlass(radius:20,interactive:!retrying)
            }
            .buttonStyle(NexusPressStyle())
            .disabled(retrying)
            .accessibilityLabel(retrying ? "正在重试" : retryLabel)
        }
    }
    private var stacked: some View {
        VStack(alignment:.leading,spacing:NexusSpace.sm) {
            messageContent
            retryControl
        }
    }
    public var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                stacked
            } else {
                ViewThatFits(in:.horizontal) {
                    HStack(alignment:.center,spacing:NexusSpace.sm) {
                        messageContent
                        retryControl.fixedSize(horizontal:true,vertical:false)
                    }
                    stacked
                }
            }
        }
        .foregroundStyle(Color.nexusDanger)
        .padding(NexusSpace.md)
        .background {
            RoundedRectangle(cornerRadius:NexusRadius.md,style:.continuous)
                .fill(reduceTransparency ? Color.nexusSurface : Color.nexusDanger.opacity(0.10))
        }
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
        } label: {
            Label(label, systemImage: "doc.on.doc").font(NexusFont.caption)
        }
        .buttonStyle(NexusPressStyle(hapticOnPress:false))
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
    public let workbenchCompact: Bool
    @AppStorage("nexus.readingSize") private var readingSize = 0
    @AppStorage("nexus.readingSpacing") private var readingSpacing = 1
    @Environment(\.nexusChatGeometry) private var conversationGeometry
    public init(_ text: String, workbenchCompact:Bool=false) { self.text = text; self.workbenchCompact = workbenchCompact }
    public var body: some View {
        let blocks = parseMarkdownBlocks(text)
        VStack(alignment: .leading, spacing: NexusSpace.sm) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .prose(let s):
                    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        NexusMarkdownProse(text: trimmed, font: readingSize < 0 ? NexusFont.callout : readingSize > 0 ? .title3 : (workbenchCompact ? .callout : NexusFont.body),
                                           lineSpacing: readingSpacing == 0 ? 2 : readingSpacing == 2 ? 8 : (conversationGeometry?.bodyLineSpacing ?? (workbenchCompact ? 3 : 5)))
                    }
                case .code(let lang, let code):
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(lang.isEmpty ? "代码" : lang).font(NexusFont.caption2).foregroundStyle(Color.nexusTextSecondary)
                            Spacer()
                            Button("复制") { NexusPlatform.copy(code) }.font(NexusFont.caption2).buttonStyle(NexusPressStyle(hapticOnPress:false))
                        }
                        .padding(.horizontal, NexusSpace.md)
                        .padding(.vertical, NexusSpace.xs)
                        .background(Color.nexusGroupedFill.opacity(0.6))
                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(NexusCodeHighlight.attributed(code, language: lang))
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

// Block formatting uses native text selection and AttributedString links; no
// arbitrary HTML, remote WebView, or third party renderer is introduced.
private struct NexusMarkdownProse: View {
    let text: String
    let font: Font
    let lineSpacing: CGFloat
    @ScaledMetric(relativeTo: .body) private var tableColumnWidth: CGFloat = 140
    private enum Block {
        case paragraph(String)
        case heading(Int, String)
        case list([NexusMarkdownStructure.ListItem])
        case quote([String])
        case table([String], [[String]], [NexusMarkdownStructure.ColumnAlignment])
    }
    private func inline(_ value: String) -> Text {
        Text((try? AttributedString(markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(value))
    }
    private func heading(_ line: String) -> (Int, String)? {
        let count = line.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(count), line.dropFirst(count).first == " " else { return nil }
        return (count, String(line.dropFirst(count + 1)))
    }
    private func isList(_ line: String) -> Bool { NexusMarkdownStructure.listItem(line) != nil }
    private func quoteText(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix(">") else { return nil }
        return String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
    }
    private func cells(_ line: String) -> [String]? { NexusMarkdownStructure.cells(line) }
    private func separator(_ parts: [String]) -> Bool { NexusMarkdownStructure.alignments(parts) != nil }
    private var blocks: [Block] {
        let lines = text.components(separatedBy: .newlines)
        var result: [Block] = []
        var i = 0
        while i < lines.count {
            let line = lines[i]
            if line.trimmingCharacters(in: .whitespaces).isEmpty { i += 1; continue }
            if let (level, title) = heading(line) {
                result.append(.heading(level, title)); i += 1
            } else if i + 1 < lines.count, let header = cells(line), let delim = cells(lines[i + 1]), delim.count == header.count, let align = NexusMarkdownStructure.alignments(delim) {
                var rows: [[String]] = []; i += 2
                while i < lines.count, let row = cells(lines[i]), row.count == header.count {
                    rows.append(row); i += 1
                }
                result.append(.table(header, rows, align))
            } else if isList(line) {
                var rows: [NexusMarkdownStructure.ListItem] = []
                while i < lines.count {
                    if let row = NexusMarkdownStructure.listItem(lines[i]) { rows.append(row); i += 1; continue }
                    guard let last = rows.last, !lines[i].trimmingCharacters(in: .whitespaces).isEmpty,
                          NexusMarkdownStructure.indentation(lines[i]) > last.indent else { break }
                    rows[rows.count - 1].text += "\n" + lines[i].trimmingCharacters(in: .whitespaces)
                    i += 1
                }
                result.append(.list(rows))
            } else if quoteText(line) != nil {
                var rows: [String] = []
                while i < lines.count, let value = quoteText(lines[i]) { rows.append(value); i += 1 }
                result.append(.quote(rows))
            } else {
                var rows = [line]; i += 1
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).isEmpty
                    && heading(lines[i]) == nil && !isList(lines[i]) && quoteText(lines[i]) == nil {
                    // Preserve a table header for the following outer iteration.
                    if i + 1 < lines.count, let header = cells(lines[i]), let delim = cells(lines[i + 1]), header.count == delim.count, separator(delim) { break }
                    rows.append(lines[i]); i += 1
                }
                result.append(.paragraph(rows.joined(separator: "\n")))
            }
        }
        return result
    }
    var body: some View {
        VStack(alignment: .leading, spacing: NexusSpace.md) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let value):
                    inline(value).font(font).lineSpacing(lineSpacing)
                case .heading(let level, let value):
                    inline(value).font(level == 1 ? NexusFont.title : NexusFont.headline)
                        .accessibilityAddTraits(.isHeader)
                case .list(let rows):
                    VStack(alignment: .leading, spacing: NexusSpace.xs) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                            HStack(alignment: .firstTextBaseline, spacing: NexusSpace.xs) {
                                if let checked = row.checked {
                                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(checked ? Color.nexusSuccess : Color.nexusTextSecondary)
                                        .accessibilityLabel(checked ? "已完成" : "未完成")
                                } else {
                                    Text(row.marker).foregroundStyle(Color.nexusTextSecondary)
                                        .frame(minWidth: 18, alignment: .trailing)
                                }
                                inline(row.text).lineSpacing(lineSpacing)
                            }
                            .font(font).padding(.leading, min(64, CGFloat(row.indent) * 5))
                            .accessibilityElement(children: .combine)
                        }
                    }
                case .quote(let rows):
                    HStack(alignment: .top, spacing: NexusSpace.sm) {
                        Rectangle().fill(Color.nexusSeparator).frame(width: 3).accessibilityHidden(true)
                        inline(rows.joined(separator: "\n")).font(font).foregroundStyle(Color.nexusTextSecondary)
                    }.fixedSize(horizontal: false, vertical: true)
                case .table(let header, let rows, let align):
                    ScrollView(.horizontal, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 0) {
                            tableRow(header, header: true, alignments: align)
                            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                                Divider()
                                tableRow(row, header: false, alignments: align)
                            }
                        }.background(Color.nexusSurface, in: RoundedRectangle(cornerRadius: 12))
                            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.nexusSeparator, lineWidth: 0.5).allowsHitTesting(false) }
                    }
                }
            }
        }
        .foregroundStyle(Color.nexusTextPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }
    private func tableRow(_ cells: [String], header: Bool, alignments: [NexusMarkdownStructure.ColumnAlignment]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { index, cell in
                let column = alignments.indices.contains(index) ? alignments[index] : .leading
                let textAlignment: TextAlignment = column == .trailing ? .trailing : column == .center ? .center : .leading
                let frameAlignment: Alignment = column == .trailing ? .trailing : column == .center ? .center : .leading
                inline(cell).font(header ? NexusFont.caption.weight(.semibold) : NexusFont.footnote)
                    .multilineTextAlignment(textAlignment)
                    .frame(width: min(280, max(120, tableColumnWidth)), alignment: frameAlignment)
                    .padding(NexusSpace.sm)
            }
        }.background(header ? Color.nexusGroupedFill.opacity(0.56) : Color.clear)
    }
}

// Conservative, bounded native token highlighting. Unknown syntaxes still show
// the original code, and copy always uses the unchanged source string.
private enum NexusCodeHighlight {
    static func attributed(_ code: String, language: String) -> AttributedString {
        guard code.utf16.count <= 40_000 else { return AttributedString(code) }
        let keywords = "let|var|const|func|def|class|struct|enum|protocol|extension|import|from|return|if|else|elif|guard|switch|case|for|while|try|catch|except|throw|async|await|yield|in|do|break|continue|public|private|mutating|static|new|true|false|null|nil|None|True|False"
        let comment = ["python","py","bash","sh","shell","yaml","yml","ruby","rb"].contains(language.lowercased()) ? #"#[^\n]*"# : #"//[^\n]*|/\*[\s\S]*?\*/"#
        let pattern = "(" + comment + #")|("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')|\b("# + keywords + #")\b|\b([0-9]+(?:\.[0-9]+)?)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return AttributedString(code) }
        let original = code as NSString
        var output = AttributedString()
        var cursor = 0
        for match in regex.matches(in: code, range: NSRange(location: 0, length: original.length)) {
            if match.range.location > cursor {
                output.append(AttributedString(original.substring(with: NSRange(location: cursor, length: match.range.location - cursor))))
            }
            var segment = AttributedString(original.substring(with: match.range))
            if match.range(at: 1).location != NSNotFound { segment.foregroundColor = Color.nexusTextTertiary }
            else if match.range(at: 2).location != NSNotFound { segment.foregroundColor = Color.nexusSuccess }
            else if match.range(at: 3).location != NSNotFound { segment.foregroundColor = Color.nexusInfo }
            else { segment.foregroundColor = Color.nexusWarning }
            output.append(segment)
            cursor = NSMaxRange(match.range)
        }
        if cursor < original.length { output.append(AttributedString(original.substring(from: cursor))) }
        return output
    }
}

// Persist ratings locally only. The digest distinguishes replies by session,
// position and text without saving their plaintext. Logout removes the ledger;
// this is not feedback sent to any model provider.
enum NexusLocalRatings {
    private static let storage = "nexus.localReplyRatings.v1"
    static func key(session: String?, index: Int, message: ChatMessage) -> String? {
        guard let session, message.role == "assistant", !message.text.isEmpty else { return nil }
        let digest = SHA256.hash(data: Data((session + "\u{001F}" + String(index) + "\u{001F}" + message.text).utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
    static func read(_ key: String?) -> Int {
        guard let key else { return 0 }
        return (UserDefaults.standard.dictionary(forKey: storage)?[key] as? Int) ?? 0
    }
    static func store(_ value: Int, key: String?) {
        guard let key else { return }
        var ratings = UserDefaults.standard.dictionary(forKey: storage) as? [String: Int] ?? [:]
        if value == 0 { ratings.removeValue(forKey: key) }
        else {
            if ratings.count >= 1000, ratings[key] == nil, let first = ratings.keys.sorted().first { ratings.removeValue(forKey: first) }
            ratings[key] = value
        }
        UserDefaults.standard.set(ratings, forKey: storage)
    }
    static func clear() { UserDefaults.standard.removeObject(forKey: storage) }
}

// MARK: - 消息气泡
public struct ChatMessageBubble: View {
    public let message: ChatMessage
    @State private var localRating = 0
    @Environment(\.nexusChatGeometry) private var conversationGeometry
    @Environment(\.colorSchemeContrast) private var chatContrast
    private var referencePink:Bool { conversationGeometry != nil && NexusDotSurface.usesReferencePink(pigment:NexusThemePalette.activePigment,increasedContrast:chatContrast == .increased) }
    public var onAttachment: ((AttachmentItem) -> Void)?
    public var onEditUserMessage: ((String) -> Void)?
    public var ratingKey: String?
    public var onSaveReply: ((String) -> Void)?
    public init(message: ChatMessage, onAttachment: ((AttachmentItem) -> Void)? = nil,
                onEditUserMessage: ((String) -> Void)? = nil, ratingKey: String? = nil, onSaveReply: ((String) -> Void)? = nil) {
        self.message = message; self.onAttachment = onAttachment; self.onEditUserMessage = onEditUserMessage; self.ratingKey = ratingKey; self.onSaveReply = onSaveReply
    }
    private func rate(_ value: Int) {
        localRating = localRating == value ? 0 : value
        NexusLocalRatings.store(localRating, key: ratingKey)
    }
    private var replyActions: some View {
        HStack(spacing: conversationGeometry != nil ? 1:2) {
            if message.interrupted {
                Text("已中断").font(NexusFont.caption2).foregroundStyle(Color.nexusWarning)
            }
            if !message.text.isEmpty {
                Button { NexusPlatform.copy(message.text) } label: {
                    NexusGlyph(symbol: "doc.on.doc", size: conversationGeometry != nil ? 14:19).frame(width: conversationGeometry != nil ? 29:44, height: 44).contentShape(Rectangle())
                }.buttonStyle(NexusPressStyle(hapticOnPress:false)).accessibilityLabel("复制回复")
                if conversationGeometry != nil { NexusReplyReadButton(message: message) }
                Button { rate(1) } label: {
                    Image(systemName: localRating == 1 ? "hand.thumbsup.fill" : "hand.thumbsup").frame(width: conversationGeometry != nil ? 29:44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("本机评价：赞").accessibilityValue(localRating == 1 ? "已选" : "未选")
                Button { rate(-1) } label: {
                    Image(systemName: localRating == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown").frame(width: conversationGeometry != nil ? 29:44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("本机评价：不赞").accessibilityValue(localRating == -1 ? "已选" : "未选")
                if conversationGeometry == nil { NexusReplyReadButton(message: message) }
                ShareLink(item: message.text) {
                    NexusGlyph(symbol: "square.and.arrow.up", size: conversationGeometry != nil ? 14:19).frame(width: conversationGeometry != nil ? 29:44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("分享回复")
                Menu {
                    if message.role == "assistant", let save = onSaveReply {
                        Button { save(message.text) } label: {
                            Label("保存到本机资料空间", systemImage: "bookmark")
                        }
                    }
                    Text(nexusClock(message.ts))
                    if let name = message.model { Text(name) }
                } label: {
                    NexusGlyph(symbol: "ellipsis", size: conversationGeometry != nil ? 14:19).frame(width: conversationGeometry != nil ? 29:44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("回复信息")
            }
        }
        .buttonStyle(NexusPressStyle())
        .foregroundStyle(Color.nexusTextSecondary)
        .font(conversationGeometry != nil ? .caption:.subheadline)
    }
    // Use the platform's context menu; its material and lift animation are
    // native. Only completed/presented assistant text gets these actions.
    @ViewBuilder private var replyText: some View {
        if message.role == "assistant", !message.text.isEmpty {
            MarkdownText(conversationGeometry != nil && NexusDotFailureNotice.matches(message.text) ? NexusDotFailureNotice.localized:message.text)
                .contextMenu {
                    Button { NexusPlatform.copy(message.text) } label: {
                        Label("复制回复",systemImage:"doc.on.doc")
                    }
                    if let save=onSaveReply {
                        Button { save(message.text) } label: {
                            Label("保存到本机资料空间",systemImage:"bookmark")
                        }
                    }
                }
                .accessibilityAction(named:Text("复制回复")) {
                    NexusPlatform.copy(message.text)
                }
        } else {
            MarkdownText(message.text)
        }
    }
    @ViewBuilder private var styledUserText:some View{
        let content=Text(message.text).font(NexusFont.body).foregroundStyle(referencePink ? Color.white:Color.nexusOnAccent)
            .lineSpacing(conversationGeometry?.bodyLineSpacing ?? 3)
        if let conversationGeometry{content.nexusDotMessageSurface(user:true,geometry:conversationGeometry,pinkReference:referencePink)}
        else{content.padding(.horizontal,NexusSpace.lg).padding(.vertical,11)
                .background(Color.nexusUserBubble,in:RoundedRectangle(cornerRadius:21,style:.continuous))}
    }
    @ViewBuilder private var styledReplyText:some View{
        if let conversationGeometry,!message.text.isEmpty{
            replyText.nexusDotMessageSurface(user:false,geometry:conversationGeometry)
        }else{replyText}
    }
    public var body: some View {
        if message.role == "user" {
            HStack {
                Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: NexusSpace.xs) {
                    if !message.text.isEmpty {
                        styledUserText
                            .textSelection(.enabled)
                            .contextMenu {
                                Button { NexusPlatform.copy(message.text) } label: { Label("复制", systemImage: "doc.on.doc") }
                                if let edit = onEditUserMessage {
                                    Button { edit(message.text) } label: { Label("复制文字到草稿", systemImage: "square.and.pencil") }
                                }
                            }
                    }
                    NexusMessageMedia(message:message,onAttachment:onAttachment)
                }
            }
        } else if message.role == "system" {
            Text(message.text).font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: NexusSpace.xs) {
                if !message.interrupted,let receipt=message.publicReceipt,NexusProviderReplyReceipt.summary(receipt) != nil {NexusProviderReplyReceipt(receipt:receipt)}
                styledReplyText
                NexusMessageMedia(message:message,onAttachment:onAttachment)
                ViewThatFits(in: .horizontal) {
                    replyActions.fixedSize(horizontal: true, vertical: false)
                    ScrollView(.horizontal, showsIndicators: true) {
                        replyActions.fixedSize(horizontal: true, vertical: false)
                    }.accessibilityElement(children: .contain)
                        .accessibilityHint("横向滑动查看更多回复操作")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
.padding(.horizontal, conversationGeometry==nil ? NexusSpace.xxs:0)
            .onAppear { localRating = NexusLocalRatings.read(ratingKey) }
            .onChange(of: ratingKey) { key in localRating = NexusLocalRatings.read(key) }
        }
    }
}

/// Render observed events directly in the conversation, with a readable
/// action and a semantic icon. The original status is available on tap.
struct NexusLiveToolLog {
    var session:String?=nil
    var records:[String]=[]
    var offsets:[Int]=[]
    var events:[ProviderPublicReceipt.ToolEvent]=[]
    func rows(for session:String?)->[String] { self.session != nil && self.session==session ? records:[] }
    func positions(for session:String?)->[Int] { self.session != nil && self.session==session ? offsets:[] }
    mutating func record(_ label:String, textCount:Int, name:String?=nil, phase:String?=nil) {
        if let name,!name.isEmpty{events.append(.init(name:name,phase:phase ?? "unknown"))}
        // Only join adjacent phases for an identical name with no intervening
        // visible text; otherwise retain each observed event in order.
        let terminalPrefixes=["工具完成 · ","工具失败 · ","本机调用已中断 · ","待你确认 · "]
        if let prefix=terminalPrefixes.first(where:{label.hasPrefix($0)}),
           let last=records.last,let offset=offsets.last,offset==textCount,
           last=="正在调用 "+String(label.dropFirst(prefix.count)) {
            records[records.count-1]=label
        } else {records.append(label);offsets.append(textCount)}
    }
}
struct NexusToolTimeline {
    static func phase(_ name:String,_ phase:String?)->String {
        switch phase {
        case "started": return "正在调用 "+name
        case "completed": return "工具完成 · "+name
        case "failed": return "工具失败 · "+name
        case "interrupted": return "本机调用已中断 · "+name
        case "pending_confirmation": return "待你确认 · "+name
        case "submitted": return "任务已提交，等待执行 · "+name
        default: return "工具状态未确认 · "+name
        }
    }
    static func endedTitle(_ phases:[String])->String {
        if phases.contains("failed") || phases.contains("interrupted") {return "已结束 · 有未完成操作"}
        if phases.contains("pending_confirmation") || phases.contains("submitted") {return "已结束 · 有待处理操作"}
        let starts=phases.filter{$0=="started"}.count
        let finishes=phases.filter{$0=="completed"}.count
        if starts>finishes || phases.contains("unknown") {return "已结束 · 有未确认操作"}
        return "已完成"
    }
    static func receipt(_ original:ProviderPublicReceipt?,events:[ProviderPublicReceipt.ToolEvent])->ProviderPublicReceipt? {
        guard !events.isEmpty else{return original}
        var result=original ?? ProviderPublicReceipt()
        if result.tool_events?.isEmpty != false {result.tool_events=events}
        return result
    }
    static func split(_ text:String, offsets:[Int], count:Int)->(parts:[String],tail:String) {
        let chars=Array(text)
        var previous=0,parts=[String]()
        for index in 0..<count {
            let position=index<offsets.count ? offsets[index]:previous
            let next=max(previous,min(chars.count,position))
            parts.append(String(chars[previous..<next]))
            previous=next
        }
        return (parts,String(chars[previous...]))
    }
    static func presentation(_ original:String)->(label:String,icon:String) {
        let phases:[(String,String)]=[("待你确认 · ","待你确认："),("正在调用 ","正在"),("工具完成 · ","已完成："),("工具失败 · ","未完成："),("本机调用已中断 · ","已中断："),("任务已提交，等待执行 · ","已提交："),("工具状态未确认 · ","待核实：")]
        let phase=phases.first{original.hasPrefix($0.0)}
        let name=phase.map{String(original.dropFirst($0.0.count))} ?? original
        let lower=name.lowercased()
        let action:(String,String)
        if lower.contains("github"){action=(lower.contains("设置") ? "GitHub 仓库设置" : lower.contains("写入") ? "GitHub 写入" : "查看 GitHub","chevron.left.forwardslash.chevron.right")}
        else if lower.contains("web_search") || lower.contains("web.search") || lower.contains("search_web") || lower.contains("联网搜索"){action=("联网搜索","globe")}
        else if lower.contains("search") || lower.contains("检索") || lower.contains("搜索"){action=("检索资料","magnifyingglass")}
        else if lower.contains("memory") || lower.contains("记忆"){action=("读取记忆","book")}
        else if lower.contains("read_file") || lower.contains("读取文件"){action=("读取文件","doc.text")}
        else if lower.contains("write_file") || lower.contains("edit_file") || lower.contains("写入文件") || lower.contains("修改文件"){action=("修改文件","doc.text")}
        else if lower.contains("file") || lower.contains("文件"){action=("处理文件","doc")}
        else if lower.contains("terminal") || lower.contains("command") || lower.contains("exec") || lower.contains("命令"){action=("执行命令","terminal")}
        else if lower.contains("docker") || lower.contains("容器"){action=("容器操作","shippingbox")}
        else if lower.contains("image") || lower.contains("图片"){action=("处理图像","photo")}
        else if lower.contains("browser") || lower.contains("浏览"){action=("访问网页","globe")}
        else {action=(name.isEmpty ? "工具":name,"wrench.and.screwdriver")}
        let readable=name.unicodeScalars.contains{(0x4E00...0x9FFF).contains(Int($0.value))}
        let title=readable && !name.isEmpty ? name:action.0
        guard let phase else{return (title,action.1)}
        return (phase.1+title,action.1)
    }
}

struct NexusLiveToolTrace: View {
    let records:[String]
    let currentStatus:String
    var textChunks:[String]=[]
    @State private var expanded=Set<Int>()
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            ForEach(Array(records.enumerated()),id:\.offset) { row in
                if textChunks.indices.contains(row.offset),!textChunks[row.offset].isEmpty {
                    MarkdownText(textChunks[row.offset])
                }
                let info=NexusToolTimeline.presentation(row.element)
                VStack(alignment:.leading,spacing:4) {
                    Button {
                        if expanded.contains(row.offset){expanded.remove(row.offset)}
                        else{expanded.insert(row.offset)}
                    } label:{
                        HStack(alignment:.top,spacing:10) {
                            Image(systemName:info.icon).font(.system(size:17))
                                .frame(width:22,alignment:.center).accessibilityHidden(true)
                            Text(info.label).font(NexusFont.callout)
                                .fixedSize(horizontal:false,vertical:true)
                                .frame(maxWidth:.infinity,alignment:.leading)
                        }
                        .foregroundStyle(Color.nexusTextSecondary)
                        .frame(minHeight:44,alignment:.leading)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .accessibilityLabel(info.label)
                    .accessibilityIdentifier("chat.toolTrace.row.\(row.offset)")
                    .accessibilityHint("点按查看原始工具回执")
                    if expanded.contains(row.offset) {
                        Text(row.element).font(NexusFont.caption)
                            .foregroundStyle(Color.nexusTextSecondary)
                            .textSelection(.enabled).padding(.leading,32)
                    }
                }
            }
        } // Keep individual row accessibility identifiers; a parent identifier propagates to descendants.
    }
}

public struct StreamingBubble: View {
    public let text: String
    public let status: String
    public let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("nexus.reduceMotion") private var reduceAppMotion = false
    public init(text: String, status: String, active:Bool = true) {
        self.text = text; self.status = status; self.active = active
    }
    /// Never invent a step or progress percentage. The fallback says only
    /// what the current local operation state actually knows.
    private var visibleStatus:String? {
        if !status.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { return status }
        if active && text.isEmpty { return "等待回复…" }
        return nil
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: NexusSpace.sm) {
            if !text.isEmpty {
                MarkdownText(text)
            }
            if let label=visibleStatus {
                HStack(alignment:.top,spacing:NexusSpace.xs) {
                    Group {
                        if active && !reduceMotion && !reduceAppMotion {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName:active ? "hourglass" : "info.circle").font(.caption)
                        }
                    }.foregroundStyle(Color.nexusTextSecondary).accessibilityHidden(true)
                    Text(label).font(NexusFont.callout).foregroundStyle(Color.nexusTextSecondary)
                        .fixedSize(horizontal:false,vertical:true)
                        .contentTransition(.opacity)
                        .animation(reduceMotion || reduceAppMotion ? nil : .easeInOut(duration:0.16),value:label)
                }
                .accessibilityIdentifier("chat.liveStatus")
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
