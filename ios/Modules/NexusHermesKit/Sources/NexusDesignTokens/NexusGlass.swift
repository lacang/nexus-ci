import Foundation

// MARK: - Pure 0.6.1 parameters (testable without SwiftUI)

/// 0.6.1(11)/e4ce311 glass baseline constants. This file deliberately mirrors the
/// 0.6.1 primitives (`NexusBackdrop`, `nexusGlass(radius:)`, system material) and
/// does not invent tint/highlight/shadow layers.
public enum NexusGlassSpec {
    // Backdrop: two very faint radial glows over chatPaper.
    public static let backdropAccentOpacity: Double = 0.065
    public static let backdropIndigoOpacity: Double = 0.045
    public static let backdropAccentEndRadius: CGFloat = 440
    public static let backdropIndigoEndRadius: CGFloat = 360
    public static let backdropDriftDuration: Double = 14
    // Classic fallback material border.
    public static let glassBorderOpacity: Double = 0.09
    public static let glassBorderWidth: CGFloat = 0.75
    // Visible colour field behind the glass. A material over a flat white paper
    // blurs nothing and reads as plain white; real frosted glass needs colour
    // and light behind it to refract.
    public static let backdropBlobBlur: CGFloat = 90
    public static let backdropTintOpacityLight: Double = 0.62
    public static let backdropTintOpacityDark: Double = 0.34
    public static let backdropIndigoBlobLight: Double = 0.52
    public static let backdropIndigoBlobDark: Double = 0.30
    public static let backdropTealBlobLight: Double = 0.42
    public static let backdropTealBlobDark: Double = 0.22
    public static let backdropWarmBlobLight: Double = 0.30
    public static let backdropWarmBlobDark: Double = 0.14
    public static let glassHighlightOpacity: Double = 0.55
    // 0.6.1 radii in use: 16/18/19/22/24/26/28/29/30/31.
    public static let glassDefaultRadius: CGFloat = 24
    public static let cardRadius: CGFloat = 18
    public static let popoverRadius: CGFloat = 18
    public static let bannerRadius: CGFloat = 18
    public static let tileRadius: CGFloat = 18
    public static let barRadius: CGFloat = 29
    public static let dockRadius: CGFloat = 30
    public static let composerRadius: CGFloat = 22
    public static let composerWideRadius: CGFloat = 28
    public static let smallControlRadius: CGFloat = 16
    public static let glassButtonRadius: CGFloat = 31
    public static let minimumRadius: CGFloat = 16
    // Component values.
    public static let tileMinHeight: CGFloat = 105
    public static let tilePadding: CGFloat = 16
    public static let statusPillOpacity: Double = 0.14
    public static let statusPillHorizontalPadding: CGFloat = 7
    public static let statusPillVerticalPadding: CGFloat = 3
    public static let statusDotSize: CGFloat = 8
    public static let buttonCornerRadius: CGFloat = 12
    public static let errorBannerOpacity: Double = 0.10
    public static let activeDockOpacity: Double = 0.08
    public static let dockButtonHeight: CGFloat = 44
    public static let dockButtonRadius: CGFloat = 17
    public static let maxLayersPerScreen: Int = 2

    // MARK: Physical material (Liquid Glass style)
    // Tinted, frosted surface with grain, specular rim, chromatic dispersion
    // edge and a floating shadow. Legacy 0.6.1 constants above stay untouched.
    public static let glassPhysicalTintLight: Double = 0.14
    public static let glassPhysicalTintDark: Double = 0.10
    public static let glassGrainOpacityLight: Double = 0.72
    public static let glassGrainOpacityDark: Double = 0.86
    public static let glassGrainDensity: Double = 520
    public static let glassSpecularOpacityLight: Double = 0.58
    public static let glassSpecularOpacityDark: Double = 0.30
    public static let glassSheenOpacityLight: Double = 0.20
    public static let glassSheenOpacityDark: Double = 0.11
    public static let glassEdgeHighlightLight: Double = 0.94
    public static let glassEdgeHighlightDark: Double = 0.62
    public static let glassDispersionOpacityLight: Double = 0.50
    public static let glassDispersionOpacityDark: Double = 0.38
    public static let glassInnerShadeLight: Double = 0.12
    public static let glassInnerShadeDark: Double = 0.34
    public static let glassPhysicalShadowLight: Double = 0.16
    public static let glassPhysicalShadowDark: Double = 0.42
    public static let glassPhysicalShadowRadius: CGFloat = 16
    public static let glassPhysicalShadowY: CGFloat = 8
    public static let glassEdgeWidth: CGFloat = 1.1
    public static let glassDispersionWidth: CGFloat = 2.6
    // Stronger colour field behind the glass so light mode reads as glass on
    // colour, not as a white card.
    public static let backdropFieldBlur: CGFloat = 76
    public static let backdropFieldTintLight: Double = 0.86
    public static let backdropFieldTintDark: Double = 0.46
    public static let backdropFieldIndigoLight: Double = 0.72
    public static let backdropFieldIndigoDark: Double = 0.40
    public static let backdropFieldTealLight: Double = 0.62
    public static let backdropFieldTealDark: Double = 0.34
    public static let backdropFieldWarmLight: Double = 0.50
    public static let backdropFieldWarmDark: Double = 0.24
    public static let backdropFieldSaturation: Double = 1.26
}

/// Kept for source compatibility with earlier 0.8.3 base previews. 0.6.1 uses
/// `.ultraThinMaterial` as the classic fallback and Liquid Glass on iOS 26;
/// `thick` popover material is intentionally removed.
public enum NexusGlassMaterial: String, CaseIterable, Sendable {
    case ultraThin
    case regular
}

public enum NexusMotionSpec {
    /// 0.6.1 only animates the drawer with easeOut 0.2; no spring library.
    public static let easeOutDuration: Double = 0.2
    public static let backdropDriftDuration: Double = 14
}

/// Shared semantic tones for status dots/pills. Colors match 0.6.1: online green,
/// unconfigured orange, offline gray, plus info/warning/danger.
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

// MARK: - Backdrop (0.6.1 Identity.swift:9-23)

/// 0.6.1 backdrop: `chatPaper` + two extremely faint radial glows (accent 0.065,
/// indigo 0.045), switching corners over a 14s easeInOut drift. No LinearGradient,
/// no strong blue/cyan/gold halos, no GeometryReader, no blur.
public struct NexusBackdrop: View {
    @AppStorage("accentIndex") private var hue = 0
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @State private var drift = false

    /// 0.6.1 theme palette: pink is the default.
    public static let colors: [Color] = [.pink, .indigo, .blue, .teal, .orange, .purple, .primary]

    public static func tint(_ accentIndex: Int) -> Color {
        colors.indices.contains(accentIndex) ? colors[accentIndex] : .pink
    }

    public init() {}

    private var isDark: Bool { colorScheme == .dark }

    public var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let blur = NexusGlassSpec.backdropFieldBlur
            ZStack {
                NexusTokens.chatPaper
                // Base colour wash so every corner has something for the glass to refract.
                LinearGradient(
                    colors: [
                        Self.tint(hue).opacity(isDark ? 0.22 : 0.26),
                        Color.indigo.opacity(isDark ? 0.20 : 0.22),
                        Color.teal.opacity(isDark ? 0.20 : 0.24)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                // Colour field: four saturated blobs that the glass surfaces blur and refract.
                Circle()
                    .fill(Self.tint(hue).opacity(isDark ? NexusGlassSpec.backdropFieldTintDark : NexusGlassSpec.backdropFieldTintLight))
                    .frame(width: w * 1.15, height: w * 1.15)
                    .blur(radius: blur)
                    .offset(x: drift ? w * 0.22 : -w * 0.34, y: drift ? -h * 0.30 : -h * 0.40)
                Circle()
                    .fill(Color.indigo.opacity(isDark ? NexusGlassSpec.backdropFieldIndigoDark : NexusGlassSpec.backdropFieldIndigoLight))
                    .frame(width: w * 1.0, height: w * 1.0)
                    .blur(radius: blur)
                    .offset(x: drift ? -w * 0.32 : w * 0.36, y: drift ? h * 0.16 : h * 0.02)
                Circle()
                    .fill(Color.teal.opacity(isDark ? NexusGlassSpec.backdropFieldTealDark : NexusGlassSpec.backdropFieldTealLight))
                    .frame(width: w * 0.95, height: w * 0.95)
                    .blur(radius: blur)
                    .offset(x: drift ? w * 0.18 : -w * 0.26, y: drift ? h * 0.46 : h * 0.36)
                Circle()
                    .fill(Color.orange.opacity(isDark ? NexusGlassSpec.backdropFieldWarmDark : NexusGlassSpec.backdropFieldWarmLight))
                    .frame(width: w * 0.7, height: w * 0.7)
                    .blur(radius: blur)
                    .offset(x: drift ? -w * 0.36 : w * 0.34, y: drift ? -h * 0.12 : h * 0.18)
            }
            .frame(width: w, height: h)
            .saturation(NexusGlassSpec.backdropFieldSaturation)
            .contrast(1.04)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear {
            guard !reducedMotion else { return }
            withAnimation(.easeInOut(duration: NexusGlassSpec.backdropDriftDuration).repeatForever(autoreverses: true)) {
                drift = true
            }
        }
    }
}

/// Compatibility alias for the 0.8.3 base preview.
public typealias NexusGlassBackdrop = NexusBackdrop

/// Shared accent/appearance defaults. `@AppStorage` keys are the 0.6.1 keys:
/// `accentIndex` (0…6) and `appearance` (0 system / 1 light / 2 dark).
public struct NexusAccentStore {
    @AppStorage("accentIndex") public var accentIndex: Int = 0
    @AppStorage("appearance") public var appearance: Int = 0

    public init() {}

    public var tint: Color { NexusBackdrop.tint(accentIndex) }

    public var preferredColorScheme: ColorScheme? {
        switch appearance {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }

    public static var currentAccentIndex: Int {
        UserDefaults.standard.integer(forKey: "accentIndex")
    }

    public static var currentTint: Color {
        NexusBackdrop.tint(currentAccentIndex)
    }

    public static var currentColorScheme: ColorScheme? {
        switch UserDefaults.standard.integer(forKey: "appearance") {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }
}

// MARK: - Glass primitive (0.6.1 NexusFeatureHub.swift:5-19)

public extension View {
    /// Physical glass primitive.
    /// - iOS 26 / Swift 6.2+: Liquid Glass `glassEffect(.regular.tint(...).interactive())`
    ///   plus grain, specular sheen, bright rim, chromatic edge dispersion and shadow.
    /// - older SDK/runtime: `.ultraThinMaterial` + the same physical surface overlay.
    func nexusGlass(radius: CGFloat = NexusGlassSpec.glassDefaultRadius) -> some View {
        modifier(NexusGlassSurfaceModifier(radius: radius))
    }
}

/// Applies the physical glass surface: native Liquid Glass (or material fallback),
/// grain, top specular highlight, bright edge, lens dispersion rim and shadow.
public struct NexusGlassSurfaceModifier: ViewModifier {
    public let radius: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("accentIndex") private var accentIndex = 0

    public init(radius: CGFloat) {
        self.radius = radius
    }

    private var isDark: Bool { colorScheme == .dark }
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: max(radius, 0), style: .continuous)
    }
    private var tintColor: Color {
        NexusBackdrop.tint(accentIndex).opacity(isDark ? NexusGlassSpec.glassPhysicalTintDark : NexusGlassSpec.glassPhysicalTintLight)
    }
    private var shadowColor: Color {
        Color.black.opacity(isDark ? NexusGlassSpec.glassPhysicalShadowDark : NexusGlassSpec.glassPhysicalShadowLight)
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        #if compiler(>=6.2) && os(iOS)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.tint(tintColor).interactive(), in: shape)
                .overlay { NexusGlassSurfaceOverlay(cornerRadius: radius) }
                .shadow(color: shadowColor, radius: NexusGlassSpec.glassPhysicalShadowRadius, x: 0, y: NexusGlassSpec.glassPhysicalShadowY)
        } else {
            classic(content)
        }
        #else
        classic(content)
        #endif
    }

    private func classic<Content: View>(_ content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDark ? 0.05 : 0.16),
                                tintColor.opacity(0.10),
                                Color.white.opacity(0.04)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            }
            .overlay { NexusGlassSurfaceOverlay(cornerRadius: radius) }
            .shadow(color: shadowColor, radius: NexusGlassSpec.glassPhysicalShadowRadius, x: 0, y: NexusGlassSpec.glassPhysicalShadowY)
    }
}

/// Drawn surface details that turn a material into physical thick glass:
/// frosted grain, top specular gradient, diagonal sheen, bright rim,
/// chromatic dispersion edge and inner bottom shade.
public struct NexusGlassSurfaceOverlay: View {
    public let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    public init(cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
    }

    private var isDark: Bool { colorScheme == .dark }
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: max(cornerRadius, 0), style: .continuous)
    }

    public var body: some View {
        ZStack {
            NexusGlassGrain(density: NexusGlassSpec.glassGrainDensity)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(isDark ? NexusGlassSpec.glassGrainOpacityDark : NexusGlassSpec.glassGrainOpacityLight)
                .blendMode(.overlay)
                .clipShape(shape)

            // Top specular highlight: light pools along the top edge.
            shape.fill(
                LinearGradient(
                    stops: [
                        .init(color: Color.white.opacity(isDark ? NexusGlassSpec.glassSpecularOpacityDark : NexusGlassSpec.glassSpecularOpacityLight), location: 0.0),
                        .init(color: Color.white.opacity(isDark ? 0.06 : 0.12), location: 0.22),
                        .init(color: Color.clear, location: 0.52)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            // Diagonal light sweep across the surface.
            shape.fill(
                LinearGradient(
                    colors: [
                        Color.clear,
                        Color.white.opacity(isDark ? NexusGlassSpec.glassSheenOpacityDark : NexusGlassSpec.glassSheenOpacityLight),
                        Color.clear
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )

            // Bright top/left rim (thick polished glass edge).
            shape.strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(isDark ? NexusGlassSpec.glassEdgeHighlightDark : NexusGlassSpec.glassEdgeHighlightLight),
                        Color.white.opacity(isDark ? 0.22 : 0.42),
                        Color.white.opacity(isDark ? 0.06 : 0.12),
                        Color.white.opacity(isDark ? 0.36 : 0.52)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: NexusGlassSpec.glassEdgeWidth
            )

            // Chromatic dispersion rim: cyan/magenta/indigo lens edge.
            shape.strokeBorder(
                AngularGradient(
                    colors: [
                        Color.cyan.opacity(0.42),
                        Color.white.opacity(0.06),
                        Color.pink.opacity(0.38),
                        Color.indigo.opacity(0.32),
                        Color.white.opacity(0.05),
                        Color.cyan.opacity(0.42)
                    ],
                    center: .center
                ),
                lineWidth: NexusGlassSpec.glassDispersionWidth
            )
            .blur(radius: 0.8)
            .opacity(isDark ? NexusGlassSpec.glassDispersionOpacityDark : NexusGlassSpec.glassDispersionOpacityLight)

            // Inner bottom shade for thickness.
            shape.strokeBorder(
                LinearGradient(
                    colors: [
                        Color.clear,
                        Color.black.opacity(isDark ? NexusGlassSpec.glassInnerShadeDark : NexusGlassSpec.glassInnerShadeLight)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1.3
            )
        }
        .clipShape(shape)
        .allowsHitTesting(false)
    }
}

/// Deterministic frosted grain drawn as tiny soft white/black specks.
struct NexusGlassGrain: View {
    let density: Double

    var body: some View {
        Canvas { context, size in
            let area = Double(size.width * size.height)
            let count = Int(min(density, max(48.0, area / 48.0)))
            var rng = NexusGlassRandom(seed: 0x9E3779B97F4A7C15)
            for _ in 0..<count {
                let x = rng.nextUnit() * size.width
                let y = rng.nextUnit() * size.height
                let diameter = 0.55 + rng.nextUnit() * 1.15
                let alpha = 0.08 + rng.nextUnit() * 0.42
                let bright = rng.nextUnit() > 0.44
                let color = bright ? Color.white.opacity(alpha) : Color.black.opacity(alpha * 0.9)
                context.fill(
                    Path(ellipseIn: CGRect(x: x, y: y, width: diameter, height: diameter)),
                    with: .color(color)
                )
            }
        }
        .allowsHitTesting(false)
    }
}

private struct NexusGlassRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func nextUnit() -> CGFloat {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z = z ^ (z >> 31)
        return CGFloat(Double((z >> 11) & 0x1FFFFFFFFFFFFF) / Double(0x1FFFFFFFFFFFFF))
    }
}

// MARK: - Page / card / popover / bar / row

/// Page backdrop wrapper: only `NexusBackdrop` behind the content. Pages are
/// responsible for transparent lists (`scrollContentBackground(.hidden)`), not for
/// adding another glass container.
public struct NexusGlassPage<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        ZStack {
            NexusBackdrop()
            content
        }
    }
}

public extension View {
    /// 0.6.1 card/tile glass: radius 18, single material, no tint/highlight/shadow.
    /// Extra parameters are retained only for source compatibility and intentionally ignored.
    func nexusGlassCard(
        cornerRadius: CGFloat = NexusGlassSpec.cardRadius,
        tint: Color? = nil,
        material: NexusGlassMaterial = .ultraThin,
        shadow: Bool = true,
        interactive: Bool = false
    ) -> some View {
        _ = (tint, material, shadow, interactive)
        return nexusGlass(radius: max(cornerRadius, NexusGlassSpec.minimumRadius))
    }

    /// 0.6.1 floating banner/popover surface: radius 18, single material. No shadow,
    /// no thick material, no 0.35 warning border.
    func nexusGlassBanner(
        cornerRadius: CGFloat = NexusGlassSpec.bannerRadius,
        material: NexusGlassMaterial = .ultraThin
    ) -> some View {
        _ = material
        return nexusGlass(radius: max(cornerRadius, NexusGlassSpec.minimumRadius))
    }

    /// 0.6.1 sheets use the system sheet material; this is intentionally a no-op
    /// (do not force `.presentationBackground(.regularMaterial)`).
    func nexusGlassSheet() -> some View {
        self
    }

    /// Optional inner surface for a genuinely floating overlay card; single material.
    func nexusGlassSheetSurface(cornerRadius: CGFloat = NexusGlassSpec.popoverRadius) -> some View {
        nexusGlass(radius: cornerRadius)
    }

    /// Self-drawn top/bottom bar: 0.6.1 uses radius 29 glass for top bars; no tint
    /// overlay, no hairline, no shadow. Extra arguments are compatibility no-ops.
    func nexusGlassBar(
        edge: VerticalEdge = .top,
        tintOpacity: Double = NexusGlassSpec.statusPillOpacity,
        material: NexusGlassMaterial = .ultraThin,
        shadow: Bool = true
    ) -> some View {
        _ = (edge, tintOpacity, material, shadow)
        return nexusGlass(radius: NexusGlassSpec.barRadius)
    }

    /// Composer bar (0.6.1 ChatInput/QuickChat): default radius 22, optional wide 28.
    /// No 30% tint and no 0.5pt line; content must scroll underneath the safeAreaInset.
    func nexusGlassComposerBar(radius: CGFloat = NexusGlassSpec.composerRadius) -> some View {
        nexusGlass(radius: radius)
    }

    /// 0.6.1 lists are transparent over `NexusBackdrop`; no per-row material or tint.
    func nexusGlassListRow() -> some View {
        listRowBackground(Color.clear)
    }
}

/// 0.6.1 floating popover: radius 18 single material, no thick material/shadow.
public struct NexusGlassPopover<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .padding(NexusGlassSpec.tilePadding)
            .nexusGlass(radius: NexusGlassSpec.popoverRadius)
    }
}

/// 0.6.1 glass bar container: text/icons only, `nexusGlass(radius: 29)`.
public struct NexusGlassBar<Content: View>: View {
    private let content: Content

    public init(
        edge: VerticalEdge = .top,
        tintOpacity: Double = NexusGlassSpec.statusPillOpacity,
        material: NexusGlassMaterial = .ultraThin,
        @ViewBuilder content: () -> Content
    ) {
        _ = (edge, tintOpacity, material)
        self.content = content()
    }

    public var body: some View {
        content.nexusGlass(radius: NexusGlassSpec.barRadius)
    }
}

/// 0.6.1 list rows are transparent; this type exists for explicit row backgrounds.
public struct NexusGlassRowBackground: View {
    public init() {}
    public var body: some View { Color.clear }
}

/// Compatibility alias for earlier preview code; 0.6.1 uses a subtle easeOut only.
public enum NexusMotion {
    public static var spring: Animation { .easeOut(duration: NexusMotionSpec.easeOutDuration) }
    public static var pageEnter: Animation { .easeOut(duration: NexusMotionSpec.easeOutDuration) }
    public static var cardExpand: Animation { .easeOut(duration: NexusMotionSpec.easeOutDuration) }
    public static var statusChange: Animation { .easeOut(duration: NexusMotionSpec.easeOutDuration) }

    @discardableResult
    public static func withSpring<Result>(_ body: () throws -> Result) rethrows -> Result {
        try withAnimation(.easeOut(duration: NexusMotionSpec.easeOutDuration), body)
    }

    @discardableResult
    public static func withPageEnter<Result>(_ body: () throws -> Result) rethrows -> Result {
        try withSpring(body)
    }

    @discardableResult
    public static func withStatusChange<Result>(_ body: () throws -> Result) rethrows -> Result {
        try withSpring(body)
    }
}

public extension Animation {
    /// 0.6.1 only used easeOut 0.2 (drawer); no spring elasticity is invented.
    static var nexusSpring: Animation { .easeOut(duration: NexusMotionSpec.easeOutDuration) }
    static var nexusPageEnter: Animation { nexusSpring }
    static var nexusCardExpand: Animation { nexusSpring }
    static var nexusStatusChange: Animation { nexusSpring }
}

// MARK: - Status (0.6.1 StatusPill)

public extension NexusStatusTone {
    var color: Color {
        switch self {
        case .online: return NexusTokens.success
        case .unconfigured: return NexusTokens.warning
        case .offline: return NexusTokens.agentNeutral
        case .info: return NexusTokens.info
        case .warning: return NexusTokens.warning
        case .danger: return NexusTokens.danger
        }
    }
}

/// Plain colored status dot (8pt); no ring/glow/shadow.
public struct NexusStatusDot: View {
    public let tone: NexusStatusTone
    public let size: CGFloat

    public init(tone: NexusStatusTone, size: CGFloat = NexusGlassSpec.statusDotSize) {
        self.tone = tone
        self.size = size
    }

    public var body: some View {
        Circle()
            .fill(tone.color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// 0.6.1 StatusPill form: caption2 medium, tone foreground, padding 7/3,
/// Capsule fill 0.14. No border, no gradient, no shadow. Dot is optional.
public struct NexusStatusPill: View {
    public let title: String
    public let tone: NexusStatusTone
    public let showsDot: Bool

    public init(_ title: String, tone: NexusStatusTone, showsDot: Bool = false) {
        self.title = title
        self.tone = tone
        self.showsDot = showsDot
    }

    public var body: some View {
        HStack(spacing: 4) {
            if showsDot { NexusStatusDot(tone: tone, size: 6) }
            Text(title)
                .font(.system(size: 12, weight: .medium)) // caption2; 12pt is the documented readability deviation from 0.6.1 11pt
                .foregroundStyle(tone.color)
                .lineLimit(1)
        }
        .padding(.horizontal, NexusGlassSpec.statusPillHorizontalPadding)
        .padding(.vertical, NexusGlassSpec.statusPillVerticalPadding)
        .background(Capsule().fill(tone.color.opacity(NexusGlassSpec.statusPillOpacity)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(title))
    }
}

// MARK: - Shared components (0.6.1 visual language)

/// Plain 0.6.1-style icon anchor (no gradient/glass/shadow); kept as a shared API.
public struct NexusGlassIconBadge: View {
    public let systemImage: String
    public let size: CGFloat
    public let tint: Color?

    public init(systemImage: String, size: CGFloat = 44, tint: Color? = nil) {
        self.systemImage = systemImage
        self.size = size
        self.tint = tint
    }

    public var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.56, weight: .semibold))
            .foregroundStyle(tint ?? NexusAccentStore.currentTint)
            .symbolRenderingMode(.hierarchical)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// 0.6.1 header: short title2/title3 bold + one footnote subtitle.
public struct NexusGlassSectionHeader: View {
    public enum Style: String, Sendable { case large, compact }

    public let title: String
    public let subtitle: String?
    public let style: Style

    public init(_ title: String, subtitle: String? = nil, style: Style = .large) {
        self.title = title
        self.subtitle = subtitle
        self.style = style
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(style == .large ? Font.title2.weight(.bold) : Font.title3.weight(.bold))
                .foregroundStyle(NexusTokens.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(NexusTokens.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 0.6.1 feature tile / entry card: minHeight 105, padding 16, radius 18,
/// `.title2` accent icon, headline title, caption subtitle, no gradient/shadow.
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
                Image(systemName: systemImage)
                    .font(.title2)
                    .foregroundStyle(tint ?? NexusAccentStore.currentTint)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(NexusTokens.textPrimary)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(NexusTokens.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(NexusTokens.textTertiary)
            }
            .padding(NexusGlassSpec.tilePadding)
            .frame(maxWidth: .infinity, minHeight: NexusGlassSpec.tileMinHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .nexusGlass(radius: NexusGlassSpec.tileRadius)
    }
}

/// 0.6.1-style empty state: icon + title + one sentence + one solid accent button
/// (radius 12; no system form/borderedProminent, no gradient/shadow).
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
        let accent = tint ?? NexusAccentStore.currentTint
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(accent)
                .symbolRenderingMode(.hierarchical)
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
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: NexusGlassSpec.buttonCornerRadius, style: .continuous).fill(accent))
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}
#endif
