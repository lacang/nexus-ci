import SwiftUI

/// Native Liquid Glass is a control/chrome layer, not a decoration for every
/// message or Form row. A group combines related surfaces while the native
/// Buttons, Menus, TextFields and accessibility hierarchy retain ownership.
struct NexusGlassControlGroup<Content: View>: View {
    let spacing: CGFloat
    let content: Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("nexus.glassIntensity") private var intensity = 1
    @AppStorage("nexus.reduceMotion") private var appReduceMotion = false

    init(spacing: CGFloat = 8, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        surfaceGroup.transaction { transaction in
            if systemReduceMotion || appReduceMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }

    @ViewBuilder private var surfaceGroup: some View {
        #if compiler(>=6.2) && os(iOS)
        if #available(iOS 26.0, *), !reduceTransparency, intensity != 0 {
            GlassEffectContainer(spacing: spacing) { content }
        } else { content }
        #else
        content
        #endif
    }
}

private struct NexusGlassControlSurface: ViewModifier {
    let radius: CGFloat
    let tint: Color?
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @AppStorage("nexus.glassIntensity") private var intensity = 1
    @AppStorage("nexus.reduceMotion") private var appReduceMotion = false

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
    private var opaque: Bool { reduceTransparency || intensity == 0 }
    private var animateInteraction: Bool { interactive && enabled && !systemReduceMotion && !appReduceMotion }

    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2) && os(iOS)
        if #available(iOS 26.0, *), !opaque {
            // Keep text-bearing controls in Apple's regular variant for
            // contrast, even when the decorative backdrop preference is clear.
            content.glassEffect(.regular.tint(tint).interactive(animateInteraction), in: shape)
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content.background {
            compatibleSurface.allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    @ViewBuilder private var compatibleSurface: some View {
        if opaque {
            shape.fill(Color.nexusSurface)
                .overlay { if let tint { shape.fill(tint.opacity(0.12)) } }
                .overlay { shape.strokeBorder(Color.nexusTextSecondary, lineWidth: 1) }
        } else {
            shape.fill(.regularMaterial)
                .overlay { if let tint { shape.fill(tint.opacity(scheme == .dark ? 0.18 : 0.12)) } }
                .overlay { shape.strokeBorder(Color.nexusSeparator, lineWidth: 0.8) }
        }
    }
}

/// Background for ordinary content. Color layers are not called Liquid Glass.
/// Respect the existing in-app motion toggle as well as OS accessibility
/// preferences without starting a second animated backdrop in reduced mode.
struct NexusSharedBackdrop: View {
    var followPersona = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("nexus.reduceMotion") private var appReduceMotion = false

    var body: some View {
        Group {
            if reduceTransparency || appReduceMotion || systemReduceMotion {
                Color.chatPaper
            } else {
                NexusBackdrop(followPersona: followPersona)
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension View {
    func nexusControlGlass(radius: CGFloat = 22, tint: Color? = nil, interactive: Bool = true) -> some View {
        modifier(NexusGlassControlSurface(radius: radius, tint: tint, interactive: interactive))
    }

    /// Leave data rows and Form backgrounds to the system. Native navigation
    /// bars, toolbar items and menu/sheet transitions need no imitation glass.
    func nexusNavigationSurface() -> some View {
        scrollContentBackground(.hidden).background { NexusSharedBackdrop() }
    }

    /// Custom chat chrome hides only its own bar. Pushed native pages must
    /// restore the platform back button and system toolbar.
    func nexusVisibleNavigationBar() -> some View {
        #if os(iOS)
        toolbar(.visible, for: .navigationBar)
        #else
        self
        #endif
    }
}

/// A single real text field and a real clear button. Shared for native search
/// rather than painting fake search controls. The native glass modifier owns
/// contrast and reduced-transparency fallback; the Button owns touch/VoiceOver.
struct NexusGlassSearchField: View {
    @Binding var text: String
    let prompt: String
    let clearLabel: String
    var disablesAutocorrection = true

    var body: some View {
        HStack(spacing: NexusSpace.sm) {
            NexusGlyph(symbol:"magnifyingglass",size:18)
                .foregroundStyle(Color.nexusTextSecondary).accessibilityHidden(true)
            TextField(prompt,text:$text,prompt:Text(prompt).foregroundColor(Color.nexusTextSecondary))
                .textFieldStyle(.plain).autocorrectionDisabled(disablesAutocorrection)
                .accessibilityLabel(prompt)
                .frame(minHeight:44)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName:"xmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(Color.nexusTextSecondary)
                        .frame(width:44,height:44).contentShape(Rectangle())
                }
                .buttonStyle(NexusPressStyle()).accessibilityLabel(clearLabel)
            }
        }
        .padding(.leading,12).padding(.trailing,4)
        .frame(minHeight:44)
        .nexusControlGlass(radius:24,interactive:false)
    }
}
