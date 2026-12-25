import Foundation

// MARK: - Pure spec (testable on Linux/macOS/iOS without SwiftUI)

/// Shared glass specification for the whole app (0.8.3 Liquid Glass base).
/// Pages must consume these constants instead of inventing a third material/radius.
public enum NexusGlassSpec {
    /// Card radius default; must stay >= 16.
    public static let cardCornerRadius: CGFloat = 20
    public static let minCardCornerRadius: CGFloat = 16
    public static let popoverCornerRadius: CGFloat = 20
    public static let bannerCornerRadius: CGFloat = 18
    /// Card tint opacity (18–30%); applied above material, never below.
    public static let cardTintOpacity: Double = 0.24
    /// Bar tint opacity (30%); applied above material.
    public static let barTintOpacity: Double = 0.30
    public static let shadowOpacity: Double = 0.12
    public static let shadowRadius: CGFloat = 18
    public static let shadowY: CGFloat = 6
    public static let borderWidth: CGFloat = 1
    public static let hairlineWidth: CGFloat = 0.5
    /// Maximum glass layers on one screen (container + bar/banner); do not stack cards on bars.
    public static let maxLayersPerScreen: Int = 2
    public static let highlightTopLight: Double = 0.35
    public static let highlightBottomLight: Double = 0.08
    public static let highlightTopDark: Double = 0.22
    public static let highlightBottomDark: Double = 0.06
    public static let backdropGlowBlueOpacity: Double = 0.52
    public static let backdropGlowCyanOpacity: Double = 0.38
    public static let backdropGlowGoldOpacity: Double = 0.24
}

public enum NexusGlassMaterial: String, CaseIterable, Sendable {
    case regular
    case thick
    case ultraThin
}

public enum NexusGlassIconBadgeStyle: String, CaseIterable, Sendable {
    case gradient
    case glass
}

/// Motion parameters for restrained spring feedback (page enter / card expand / status change).
public enum NexusMotionSpec {
    public static let springResponse: Double = 0.38
    public static let springDamping: Double = 0.84
    public static let pageEnterResponse: Double = 0.38
    public static let pageEnterDamping: Double = 0.85
    public static let cardExpandResponse: Double = 0.36
    public static let cardExpandDamping: Double = 0.82
    public static let statusChangeResponse: Double = 0.35
    public static let statusChangeDamping: Double = 0.86
}

/// Shared semantic tones for status dots/pills/badges.
public enum NexusStatusTone: String, CaseIterable, Sendable {
    case online
    case unconfigured
    case offline
    case info
    case warning
    case danger
}

#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit) && os(iOS)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

extension NexusGlassMaterial {
    /// Maps to SwiftUI Material. `regular` for cards/bars, `thick` for popovers/alerts,
    /// `ultraThin` only for a light-weight top bar with strong tint; never stack a
    /// second material on top of this one.
    public var material: Material {
        switch self {
        case .regular: return .regularMaterial
        case .thick: return .thickMaterial
        case .ultraThin: return .ultraThinMaterial
        }
    }
}

/// Adaptive glass palette. Backgrounds are never pure white/black so material has
/// content/colour to refract; highlights/shadow follow the skill's parameter ranges.
public enum NexusGlassPalette {
    public static let cardTint = dynamic(light: 0xFFFFFF, dark: 0x24314A)
    public static let barTint = dynamic(light: 0xF4F8FF, dark: 0x101827)
    public static let rowTint = dynamic(light: 0xFFFFFF, dark: 0x1A2233)

    public static let backdropLight = [
        color(0xE9F2FF), color(0xF7F3EC), color(0xE6F6F2)
    ]
    public static let backdropDark = [
        color(0x070C16), color(0x101827), color(0x091721)
    ]

    public static let glowBlue = dynamic(light: 0x5B8DEF, dark: 0x4C7DFF)
    public static let glowCyan = dynamic(light: 0x4FC8D8, dark: 0x2BC4D9)
    public static let glowGold = dynamic(light: 0xE8B86B, dark: 0xD7A04A)

    public static func highlightTop(for scheme: ColorScheme) -> Color {
        Color.white.opacity(scheme == .dark ? NexusGlassSpec.highlightTopDark : NexusGlassSpec.highlightTopLight)
    }

    public static func highlightBottom(for scheme: ColorScheme) -> Color {
        Color.white.opacity(scheme == .dark ? NexusGlassSpec.highlightBottomDark : NexusGlassSpec.highlightBottomLight)
    }

    public static func backdropColors(for scheme: ColorScheme) -> [Color] {
        scheme == .dark ? backdropDark : backdropLight
    }

    public static func glowBlueOpacity(for scheme: ColorScheme) -> Double {
        scheme == .dark ? 0.40 : NexusGlassSpec.backdropGlowBlueOpacity
    }

    public static func glowCyanOpacity(for scheme: ColorScheme) -> Double {
        scheme == .dark ? 0.30 : NexusGlassSpec.backdropGlowCyanOpacity
    }

    public static func glowGoldOpacity(for scheme: ColorScheme) -> Double {
        scheme == .dark ? 0.18 : NexusGlassSpec.backdropGlowGoldOpacity
    }

    private static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255.0,
              green: Double((hex >> 8) & 0xFF) / 255.0,
              blue: Double(hex & 0xFF) / 255.0)
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        #if canImport(UIKit) && os(iOS)
        return Color(UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((value >> 16) & 0xFF) / 255.0,
                           green: CGFloat((value >> 8) & 0xFF) / 255.0,
                           blue: CGFloat(value & 0xFF) / 255.0,
                           alpha: 1)
        })
        #elseif canImport(AppKit)
        return Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let value = isDark ? dark : light
            return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255.0,
                           green: CGFloat((value >> 8) & 0xFF) / 255.0,
                           blue: CGFloat(value & 0xFF) / 255.0,
                           alpha: 1)
        })
        #else
        return color(light)
        #endif
    }
}

// MARK: - Backdrop

/// Soft page backdrop: a light-to-colour gradient plus 2–3 radial glows. It is
/// deliberately NOT `.blur` — the glows are gradients, and content/scroll views
/// above it give the material real colour to refract. Put it behind page content
/// and inside `.ignoresSafeArea()`.
public struct NexusGlassBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    public let accent: Color

    public init(accent: Color = NexusTokens.accent) {
        self.accent = accent
    }

    public var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let height = max(proxy.size.height, 1)
            let glowSize = min(width, height) * 0.95
            ZStack {
                LinearGradient(
                    colors: NexusGlassPalette.backdropColors(for: scheme),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [NexusGlassPalette.glowBlue.opacity(NexusGlassPalette.glowBlueOpacity(for: scheme)), .clear],
                    center: .center,
                    startRadius: 0,
                    endRadius: glowSize * 0.62
                )
                .frame(width: glowSize * 1.25, height: glowSize * 1.25)
                .position(x: width * 0.16, y: height * 0.15)

                RadialGradient(
                    colors: [NexusGlassPalette.glowCyan.opacity(NexusGlassPalette.glowCyanOpacity(for: scheme)), .clear],
                    center: .center,
                    startRadius: 0,
                    endRadius: glowSize * 0.58
                )
                .frame(width: glowSize * 1.15, height: glowSize * 1.15)
                .position(x: width * 0.90, y: height * 0.40)

                RadialGradient(
                    colors: [NexusGlassPalette.glowGold.opacity(NexusGlassPalette.glowGoldOpacity(for: scheme)), .clear],
                    center: .center,
                    startRadius: 0,
                    endRadius: glowSize * 0.55
                )
                .frame(width: glowSize, height: glowSize)
                .position(x: width * 0.35, y: height * 0.95)

                RadialGradient(
                    colors: [accent.opacity(scheme == .dark ? 0.18 : 0.10), .clear],
                    center: .center,
                    startRadius: 0,
                    endRadius: glowSize * 0.45
                )
                .frame(width: glowSize * 0.9, height: glowSize * 0.9)
                .position(x: width * 0.78, y: height * 0.10)
            }
            .frame(width: width, height: height)
        }
        .ignoresSafeArea()
    }
}

/// Page-level helper: put backdrop behind content, then place glass cards/bars above it.
public struct NexusGlassPage<Content: View>: View {
    private let accent: Color
    private let content: Content

    public init(accent: Color = NexusTokens.accent, @ViewBuilder content: () -> Content) {
        self.accent = accent
        self.content = content()
    }

    public var body: some View {
        ZStack {
            NexusGlassBackdrop(accent: accent)
            content
        }
    }
}

// MARK: - Card / popover / banner

private struct NexusGlassCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let cornerRadius: CGFloat
    let tint: Color?
    let material: NexusGlassMaterial
    let shadow: Bool
    let interactive: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: max(cornerRadius, NexusGlassSpec.minCardCornerRadius), style: .continuous)
        content
            .background {
                // Material below, tint above: the 24% tint must colour the glass,
                // not be hidden behind it.
                ZStack {
                    shape.fill(material.material)
                    shape.fill((tint ?? NexusGlassPalette.cardTint).opacity(NexusGlassSpec.cardTintOpacity))
                    if interactive {
                        shape.fill(Color.white.opacity(scheme == .dark ? 0.035 : 0.06))
                    }
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [NexusGlassPalette.highlightTop(for: scheme), NexusGlassPalette.highlightBottom(for: scheme)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: NexusGlassSpec.borderWidth
                )
            }
            .overlay(alignment: .top) {
                // Inner top refraction highlight (1pt, fades into the glass).
                shape
                    .inset(by: NexusGlassSpec.borderWidth)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(scheme == .dark ? 0.18 : 0.28), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                    .frame(height: 18)
                    .clipped()
            }
            .shadow(
                color: shadow ? Color.black.opacity(NexusGlassSpec.shadowOpacity) : .clear,
                radius: shadow ? NexusGlassSpec.shadowRadius : 0,
                x: 0,
                y: shadow ? NexusGlassSpec.shadowY : 0
            )
    }
}

public extension View {
    /// Standard glass card. Default radius 20 (>=16), material below, tint above,
    /// inner top highlight + 1pt gradient refraction border + shadow 0.12/18/6.
    func nexusGlassCard(
        cornerRadius: CGFloat = NexusGlassSpec.cardCornerRadius,
        tint: Color? = nil,
        material: NexusGlassMaterial = .regular,
        shadow: Bool = true,
        interactive: Bool = false
    ) -> some View {
        modifier(NexusGlassCardModifier(
            cornerRadius: cornerRadius,
            tint: tint,
            material: material,
            shadow: shadow,
            interactive: interactive
        ))
    }

    /// Notification banner / floating surface: regular or thick material, 16–20 radius,
    /// 0.12/18/6 shadow and the same 1pt refraction border.
    func nexusGlassBanner(
        cornerRadius: CGFloat = NexusGlassSpec.bannerCornerRadius,
        material: NexusGlassMaterial = .regular
    ) -> some View {
        nexusGlassCard(cornerRadius: cornerRadius, material: material, shadow: true)
    }

    /// Sheet presentation background. Uses `.presentationBackground(.regularMaterial)`
    /// on iOS 16.4+/macOS 13.3+ (the app minimum is iOS 17); no extra material sits on top.
    @ViewBuilder
    func nexusGlassSheet() -> some View {
        if #available(iOS 16.4, macOS 13.3, *) {
            presentationBackground(.regularMaterial)
        } else {
            self
        }
    }

    /// Optional internal glass surface for sheet content when the page wants a card-like
    /// inner layer; this is the one glass layer inside the sheet, not a second material.
    func nexusGlassSheetSurface(cornerRadius: CGFloat = 24) -> some View {
        self
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(NexusGlassMaterial.regular.material)
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(NexusGlassPalette.cardTint.opacity(NexusGlassSpec.cardTintOpacity))
                    }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// Floating popover/menu surface: thick material + radius 20 + shadow + border.
public struct NexusGlassPopover<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .padding(16)
            .nexusGlassCard(
                cornerRadius: NexusGlassSpec.popoverCornerRadius,
                material: .thick,
                shadow: true
            )
    }
}

// MARK: - Bar / composer

private struct NexusGlassBarModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let edge: VerticalEdge
    let tintOpacity: Double
    let material: NexusGlassMaterial
    let shadow: Bool

    func body(content: Content) -> some View {
        content
            .background {
                // Material first, 30% background tint above it; no third material layer.
                ZStack {
                    Rectangle().fill(material.material)
                    Rectangle().fill(NexusGlassPalette.barTint.opacity(tintOpacity))
                }
            }
            .overlay(alignment: edge == .top ? Alignment.top : Alignment.bottom) {
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [
                                NexusGlassPalette.highlightTop(for: scheme).opacity(0.9),
                                NexusGlassPalette.highlightBottom(for: scheme).opacity(0.55)
                            ],
                            startPoint: edge == .top ? .top : .bottom,
                            endPoint: edge == .top ? .bottom : .top
                        )
                    )
                    .frame(height: NexusGlassSpec.hairlineWidth)
            }
            .shadow(
                color: shadow ? Color.black.opacity(NexusGlassSpec.shadowOpacity) : .clear,
                radius: shadow ? 12 : 0,
                x: 0,
                y: shadow ? (edge == .top ? 2 : -2) : 0
            )
    }
}

public extension View {
    /// Self-drawn top/bottom glass bar: material below, 30% tint above, 0.5pt hairline
    /// on the content edge. Scroll content must pass underneath (do not clip the
    /// scroll view to the bar). Use `.ultraThinMaterial` only for a light top bar
    /// with strong tint; default `.regular` for bars.
    func nexusGlassBar(
        edge: VerticalEdge = .top,
        tintOpacity: Double = NexusGlassSpec.barTintOpacity,
        material: NexusGlassMaterial = .regular,
        shadow: Bool = true
    ) -> some View {
        modifier(NexusGlassBarModifier(
            edge: edge,
            tintOpacity: tintOpacity,
            material: material,
            shadow: shadow
        ))
    }

    /// Composer bar for `.safeAreaInset(edge: .bottom)`: material below, 30% tint above,
    /// top 0.5pt hairline, no third material. The scroll view content must scroll
    /// underneath the inset so the material has real content to refract.
    func nexusGlassComposerBar() -> some View {
        nexusGlassBar(edge: .top, tintOpacity: NexusGlassSpec.barTintOpacity, material: .regular, shadow: false)
    }
}

/// Generic bar container (optional convenience): `NexusGlassBar(edge: .top) { ... }`.
public struct NexusGlassBar<Content: View>: View {
    private let edge: VerticalEdge
    private let tintOpacity: Double
    private let material: NexusGlassMaterial
    private let content: Content

    public init(
        edge: VerticalEdge = .top,
        tintOpacity: Double = NexusGlassSpec.barTintOpacity,
        material: NexusGlassMaterial = .regular,
        @ViewBuilder content: () -> Content
    ) {
        self.edge = edge
        self.tintOpacity = tintOpacity
        self.material = material
        self.content = content()
    }

    public var body: some View {
        content.nexusGlassBar(edge: edge, tintOpacity: tintOpacity, material: material, shadow: true)
    }
}

// MARK: - List rows

/// Light row background: no per-cell material/blur (performance redline). Grouped lists
/// should prefer a card container (`nexusGlassCard`) around the whole group instead.
public struct NexusGlassRowBackground: View {
    @Environment(\.colorScheme) private var scheme

    public init() {}

    public var body: some View {
        ZStack {
            Rectangle().fill(NexusGlassPalette.rowTint.opacity(scheme == .dark ? 0.10 : 0.28))
            Rectangle().fill(Color.clear)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(NexusGlassPalette.highlightBottom(for: scheme).opacity(0.55))
                .frame(height: NexusGlassSpec.hairlineWidth)
        }
    }
}

public extension View {
    /// Transparent/light list row background (no material, no blur). For grouped lists
    /// use a single glass card around the group; do not put glass on every cell.
    func nexusGlassListRow() -> some View {
        listRowBackground(NexusGlassRowBackground())
    }
}

// MARK: - Motion

public extension Animation {
    /// Restrained spring used for page enter / card expand (response 0.35–0.40, damping 0.82–0.86).
    static var nexusSpring: Animation {
        .spring(response: NexusMotionSpec.springResponse, dampingFraction: NexusMotionSpec.springDamping)
    }
    static var nexusPageEnter: Animation {
        .spring(response: NexusMotionSpec.pageEnterResponse, dampingFraction: NexusMotionSpec.pageEnterDamping)
    }
    static var nexusCardExpand: Animation {
        .spring(response: NexusMotionSpec.cardExpandResponse, dampingFraction: NexusMotionSpec.cardExpandDamping)
    }
    static var nexusStatusChange: Animation {
        .spring(response: NexusMotionSpec.statusChangeResponse, dampingFraction: NexusMotionSpec.statusChangeDamping)
    }
}

public enum NexusMotion {
    public static var spring: Animation { .nexusSpring }
    public static var pageEnter: Animation { .nexusPageEnter }
    public static var cardExpand: Animation { .nexusCardExpand }
    public static var statusChange: Animation { .nexusStatusChange }

    /// `NexusMotion.withSpring { ... }` is equivalent to `withAnimation(.nexusSpring) { ... }`.
    @discardableResult
    public static func withSpring<Result>(_ body: () throws -> Result) rethrows -> Result {
        try withAnimation(.nexusSpring, body)
    }

    @discardableResult
    public static func withPageEnter<Result>(_ body: () throws -> Result) rethrows -> Result {
        try withAnimation(.nexusPageEnter, body)
    }

    @discardableResult
    public static func withStatusChange<Result>(_ body: () throws -> Result) rethrows -> Result {
        try withAnimation(.nexusStatusChange, body)
    }
}

public extension View {
    /// Entrance transition for page sections/cards: subtle opacity + 0.98 scale, never bounce.
    func nexusPageEnterTransition() -> some View {
        transition(.asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.98)),
            removal: .opacity
        ))
    }
}

// MARK: - Status dot / pill

public extension NexusStatusTone {
    var color: Color {
        switch self {
        case .online: return NexusTokens.success
        case .unconfigured: return NexusTokens.warning
        case .offline: return NexusTokens.textSecondary
        case .info: return NexusTokens.info
        case .warning: return NexusTokens.warning
        case .danger: return NexusTokens.danger
        }
    }

    /// A slightly stronger fill for pill text/icon lets the status read at a glance.
    var emphasis: Color {
        switch self {
        case .online: return NexusTokens.success
        case .unconfigured: return NexusTokens.warning
        case .offline: return NexusTokens.textSecondary
        case .info: return NexusTokens.info
        case .warning: return NexusTokens.warning
        case .danger: return NexusTokens.danger
        }
    }
}

/// Colored status dot with a subtle ring; use in rows/cards next to a status title.
public struct NexusStatusDot: View {
    public let tone: NexusStatusTone
    public let size: CGFloat

    public init(tone: NexusStatusTone, size: CGFloat = 9) {
        self.tone = tone
        self.size = size
    }

    public var body: some View {
        Circle()
            .fill(tone.color)
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 1))
            .shadow(color: tone.color.opacity(0.35), radius: 3, x: 0, y: 1)
            .accessibilityHidden(true)
    }
}

/// Status capsule: dot + label, tinted surface + 1pt border. Does not add another material layer.
public struct NexusStatusPill: View {
    public let title: String
    public let tone: NexusStatusTone
    public let showsDot: Bool
    public let systemImage: String?

    public init(_ title: String, tone: NexusStatusTone, showsDot: Bool = true, systemImage: String? = nil) {
        self.title = title
        self.tone = tone
        self.showsDot = showsDot
        self.systemImage = systemImage
    }

    public var body: some View {
        HStack(spacing: 5) {
            if showsDot {
                NexusStatusDot(tone: tone, size: 7)
            } else if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tone.emphasis)
            }
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tone.emphasis)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Capsule(style: .continuous).fill(tone.color.opacity(0.14)))
        .overlay(Capsule(style: .continuous).strokeBorder(tone.color.opacity(0.34), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(title))
    }
}

// MARK: - Icon badge

/// Icon badge with a tinted gradient/glass rounded-square surface and inner highlight.
/// Prefer `gradient` (no material) inside cards/lists; use `glass` when it is the page's
/// single hero subject. Size is the badge's outer edge; default 56.
public struct NexusGlassIconBadge: View {
    @Environment(\.colorScheme) private var scheme
    public let systemImage: String
    public let size: CGFloat
    public let tint: Color?
    public let style: NexusGlassIconBadgeStyle

    public init(
        systemImage: String,
        size: CGFloat = 56,
        tint: Color? = nil,
        style: NexusGlassIconBadgeStyle = .gradient
    ) {
        self.systemImage = systemImage
        self.size = size
        self.tint = tint
        self.style = style
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: max(12, size * 0.28), style: .continuous)
        let color = tint ?? NexusTokens.accent
        ZStack {
            background(shape: shape, color: color)
            Image(systemName: systemImage)
                .font(.system(size: size * 0.40, weight: .semibold))
                .foregroundStyle(color)
                .symbolRenderingMode(.hierarchical)
        }
        .frame(width: size, height: size)
        .overlay {
            shape.strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(scheme == .dark ? 0.28 : 0.55), Color.white.opacity(0.04)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1
            )
        }
        .shadow(color: Color.black.opacity(0.10), radius: 10, x: 0, y: 4)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func background(shape: RoundedRectangle, color: Color) -> some View {
        switch style {
        case .gradient:
            ZStack {
                shape.fill(LinearGradient(
                    colors: [color.opacity(scheme == .dark ? 0.34 : 0.26), color.opacity(0.08)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
                shape.fill(Color.white.opacity(scheme == .dark ? 0.04 : 0.12))
            }
        case .glass:
            ZStack {
                shape.fill(NexusGlassMaterial.regular.material)
                shape.fill(color.opacity(NexusGlassSpec.cardTintOpacity))
            }
        }
    }
}

// MARK: - Section header / entry card / empty state

/// Short main title (title2/title3 bold) + one subdued subtitle line. Do not stack
/// multiple grey explanatory paragraphs; put longer help in Help/About.
public struct NexusGlassSectionHeader: View {
    public enum Style: String, Sendable {
        case large
        case compact
    }

    public let title: String
    public let subtitle: String?
    public let style: Style

    public init(_ title: String, subtitle: String? = nil, style: Style = .large) {
        self.title = title
        self.subtitle = subtitle
        self.style = style
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(style == .large ? Font.title2.weight(.bold) : Font.title3.weight(.bold))
                .foregroundStyle(NexusTokens.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.subheadline)
                    .fontWeight(.regular)
                    .foregroundStyle(NexusTokens.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Tappable entry card: icon badge + bold title + one subtitle line + chevron on a
/// glass card. Replaces system Form rows for primary entries.
public struct NexusGlassEntryCard: View {
    public let systemImage: String
    public let title: String
    public let subtitle: String?
    public let tint: Color?
    public let action: () -> Void

    public init(
        systemImage: String,
        title: String,
        subtitle: String? = nil,
        tint: Color? = nil,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.title = title
        self.subtitle = subtitle
        self.tint = tint
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                NexusGlassIconBadge(systemImage: systemImage, size: 44, tint: tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(NexusTokens.textPrimary)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(NexusTokens.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(NexusTokens.textTertiary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .nexusGlassCard(cornerRadius: NexusGlassSpec.cardCornerRadius, material: .regular, interactive: true)
    }
}

/// Empty/error state with a clear visual subject: large gradient icon badge, bold title,
/// one explanatory sentence and one primary button, all inside a glass card.
public struct NexusGlassEmptyState: View {
    public let systemImage: String
    public let title: String
    public let message: String
    public let actionTitle: String
    public let action: () -> Void
    public let tint: Color?

    public init(
        systemImage: String,
        title: String,
        message: String,
        actionTitle: String,
        tint: Color? = nil,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.tint = tint
        self.action = action
    }

    public var body: some View {
        VStack(spacing: 14) {
            NexusGlassIconBadge(systemImage: systemImage, size: 72, tint: tint ?? NexusTokens.accent, style: .gradient)
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(NexusTokens.textPrimary)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.body)
                .foregroundStyle(NexusTokens.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
            Button(action: action) {
                Text(actionTitle)
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .nexusGlassCard(cornerRadius: NexusGlassSpec.cardCornerRadius, material: .regular, shadow: true)
    }
}
#endif
