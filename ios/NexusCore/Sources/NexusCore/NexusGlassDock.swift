import SwiftUI

/// A single rail and a single active glass shape. All four items are still
/// ordinary Buttons; the decorative material is never a second tap target.
struct NexusGlassDock: View {
    let selection: NexusDockDestination
    let showsLabels: Bool
    let select: (NexusDockDestination) -> Void

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    @AppStorage("nexus.reduceMotion") private var appReduceMotion = false
    @AppStorage("nexus.glassIntensity") private var intensity = 1
    @Namespace private var selectionGlass
    @Namespace private var fallbackSelection

    private var policy: NexusDockGlassPolicy {
        let native: Bool
        #if compiler(>=6.2) && os(iOS)
        if #available(iOS 26.0, *) { native = true } else { native = false }
        #else
        native = false
        #endif
        return NexusDockGlassPolicy.resolve(nativeLiquidGlass: native, intensity: intensity,
            reduceTransparency: reduceTransparency, systemReduceMotion: systemReduceMotion,
            appReduceMotion: appReduceMotion)
    }

    var body: some View {
        rail
            .padding(5)
            // One continuous backing surface. It lives outside the effect
            // container so it does not fuse with the moving selection.
            .nexusGlass(radius: 30)
            .padding(.horizontal, 20)
            .padding(.vertical, 4)
            .animation(policy.animated ? .spring(response: 0.38, dampingFraction: 0.84) : nil, value: selection)
            .transaction { transaction in
                if !policy.animated {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
    }

    @ViewBuilder private var rail: some View {
        #if compiler(>=6.2) && os(iOS)
        if #available(iOS 26.0, *), policy.surface == .liquid {
            liquidRail
        } else {
            fallbackRail
        }
        #else
        fallbackRail
        #endif
    }

    #if compiler(>=6.2) && os(iOS)
    @available(iOS 26.0, *)
    private var liquidRail: some View {
        // Exactly one glass effect at rest. A long spacing allows Apple's
        // matched-geometry transition even when jumping from the first to
        // the last item; no other glass shape is inside this container.
        GlassEffectContainer(spacing: 1024) {
            HStack(spacing: 5) {
                ForEach(NexusDockDestination.allCases) { item in
                    liquidItem(item)
                }
            }
        }
    }

    @available(iOS 26.0, *)
    private func liquidItem(_ item: NexusDockDestination) -> some View {
        let active = item == selection
        return Button { select(item) } label: {
            if active {
                itemLabel(item, active: true)
                    .glassEffect(.regular.tint(Color.nexusTextPrimary.opacity(0.10)).interactive(), in: Capsule())
                    // A single identity follows selection, NOT a unique ID per tab.
                    .glassEffectID("nexus.dock.selection", in: selectionGlass)
                    .glassEffectTransition(policy.animated ? .matchedGeometry : .identity)
            } else {
                itemLabel(item, active: false)
            }
        }
        .buttonStyle(NexusPressStyle())
        .accessibilityLabel(item.title)
        .accessibilityIdentifier("dock." + item.rawValue)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
    #endif

    private var fallbackRail: some View {
        HStack(spacing: 5) {
            ForEach(NexusDockDestination.allCases) { item in
                fallbackItem(item)
            }
        }
    }

    private func fallbackItem(_ item: NexusDockDestination) -> some View {
        let active = item == selection
        return Button { select(item) } label: {
            itemLabel(item, active: active)
                .background {
                    if active {
                        if policy.animated {
                            fallbackGlass
                                .matchedGeometryEffect(id: "nexus.dock.selection", in: fallbackSelection)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        } else {
                            fallbackGlass
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                }
        }
        .buttonStyle(NexusPressStyle())
        .accessibilityLabel(item.title)
        .accessibilityIdentifier("dock." + item.rawValue)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private var fallbackGlass: some View {
        if policy.surface == .opaque {
            Capsule().fill(Color.chatFill)
                .overlay { Capsule().strokeBorder(Color.nexusTextSecondary, lineWidth: 1.5) }
        } else {
            Capsule().fill(.regularMaterial)
                .overlay { Capsule().fill(Color.nexusTextPrimary.opacity(scheme == .dark ? 0.13 : 0.07)) }
                .overlay { Capsule().strokeBorder(Color.nexusSeparator, lineWidth: 0.8) }
        }
    }

    private func itemLabel(_ item: NexusDockDestination, active: Bool) -> some View {
        VStack(spacing: 4) {
            NexusGlyph(symbol: item.rawValue, size: 20, selected: active)
            if showsLabels {
                Text(item.title)
                    .font(NexusFont.caption2.weight(active ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.80)
            }
        }
        .foregroundStyle(active ? Color.nexusTextPrimary : Color.nexusTextSecondary)
        .frame(maxWidth: .infinity, minHeight: showsLabels ? 50 : 44)
        .padding(.vertical, 1)
        .contentShape(Rectangle())
    }
}
