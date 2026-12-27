import SwiftUI

/// Give the actual hit targets and their glass backdrop exactly the same slots.
private struct NexusDockEqualRail: Layout {
    let spacing: CGFloat
    var fillsHeight = false

    private func slotWidth(_ width: CGFloat, count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        return max(0, (width - CGFloat(count - 1) * spacing) / CGFloat(count))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let count = subviews.count
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let idealWidth = ideal * CGFloat(count) + spacing * CGFloat(count - 1)
        let width = proposal.width.map { $0.isFinite ? max(0,$0) : idealWidth } ?? idealWidth
        let slot = slotWidth(width, count: count)
        let measured = subviews.map { $0.sizeThatFits(ProposedViewSize(width:slot,height:nil)).height }.max() ?? 0
        let height = proposal.height.map { $0.isFinite ? max(0,$0) : measured } ?? measured
        return CGSize(width:width,height:fillsHeight ? height : measured)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let slot = slotWidth(bounds.width,count:subviews.count)
        for (index,subview) in subviews.enumerated() {
            subview.place(at:CGPoint(x:bounds.minX + CGFloat(index) * (slot + spacing),y:bounds.minY),
                anchor:.topLeading,proposal:ProposedViewSize(width:slot,height:bounds.height))
        }
    }
}

/// A single rail and a single active glass shape. All four items are still
/// ordinary Buttons; the decorative material is never a second tap target.
struct NexusGlassDock: View {
    let selection: NexusDockDestination
    let showsLabels: Bool
    let select: (NexusDockDestination) -> Void

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("nexus.reduceMotion") private var appReduceMotion = false
    @AppStorage("nexus.glassIntensity") private var intensity = 1
    @AppStorage("nexus.navigationMotion") private var navMotion = 1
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
        // The only interactive layer is this stable row of ordinary Buttons.
        // No Button or its label is inside a GlassEffectContainer and neither
        // glass surface owns accessibility or receives touches.
        buttonRail
            .background { selectionRail.allowsHitTesting(false).accessibilityHidden(true) }
            .padding(5)
            .background {
                Color.clear.nexusControlGlass(radius: 30, interactive: false)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .padding(.horizontal, typeSize.isAccessibilitySize ? 10 : 20)
            .padding(.vertical, 4)
            .animation(policy.animated ? .spring(response:NexusAppearanceValues.dockSeconds(navMotion), dampingFraction:NexusAppearanceValues.dockDamping(navMotion)) : nil, value: selection)
            .transaction { transaction in
                if !policy.animated {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
    }

    private var buttonRail: some View {
        NexusDockEqualRail(spacing: 5) {
            ForEach(NexusDockDestination.allCases) { item in
                dockButton(item)
            }
        }
    }

    private func dockButton(_ item: NexusDockDestination) -> some View {
        let active = item == selection
        return Button { select(item) } label: {
            itemLabel(item, active: active)
        }
        .buttonStyle(NexusPressStyle())
        .accessibilityLabel(item.title)
        .accessibilityIdentifier("dock." + item.rawValue)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private var selectionRail: some View {
        #if compiler(>=6.2) && os(iOS)
        if #available(iOS 26.0, *), policy.surface == .liquid {
            liquidSelection
        } else {
            fallbackSelectionRail
        }
        #else
        fallbackSelectionRail
        #endif
    }

    #if compiler(>=6.2) && os(iOS)
    @available(iOS 26.0, *)
    private var liquidSelection: some View {
        // Exactly one effect at rest; its stable ID moves between the
        // four layout slots. The entire group is behind the Button row
        // and hit testing is explicitly disabled by its parent.
        GlassEffectContainer(spacing: 1024) {
            NexusDockEqualRail(spacing: 5, fillsHeight: true) {
                ForEach(NexusDockDestination.allCases) { item in
                    Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            if item == selection {
                                Color.clear
                                    .glassEffect(.regular.tint(Color.nexusTextPrimary.opacity(0.10)), in: Capsule())
                                    .glassEffectID("nexus.dock.selection", in: selectionGlass)
                                    .glassEffectTransition(policy.animated ? .matchedGeometry : .identity)
                                    .allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                }
            }
        }
    }
    #endif

    private var fallbackSelectionRail: some View {
        NexusDockEqualRail(spacing: 5, fillsHeight: true) {
            ForEach(NexusDockDestination.allCases) { item in
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background {
                        if item == selection {
                            if policy.animated {
                                fallbackGlass
                                    .matchedGeometryEffect(id: "nexus.dock.selection", in: fallbackSelection)
                            } else {
                                fallbackGlass
                            }
                        }
                    }
            }
        }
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
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.80)
                    .multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(active ? Color.nexusTextPrimary : Color.nexusTextSecondary)
        .frame(minWidth:0,maxWidth:.infinity,minHeight:showsLabels ? 50 : 44,maxHeight:.infinity)
        .padding(.vertical, 1)
        .contentShape(Rectangle())
    }
}
