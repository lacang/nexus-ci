import SwiftUI

/// Give the actual hit targets and their glass backdrop exactly the same slots.
private struct NexusDockEqualRail: Layout {
    let spacing: CGFloat
    private func slotWidth(_ width: CGFloat, count: Int) -> CGFloat {
        NexusDockRailGeometry.slotWidth(width,count:count,spacing:spacing)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let count = subviews.count
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let idealWidth = ideal * CGFloat(count) + spacing * CGFloat(count - 1)
        let width = proposal.width.map { $0.isFinite ? max(0,$0) : idealWidth } ?? idealWidth
        let slot = slotWidth(width, count: count)
        let measured = subviews.map { $0.sizeThatFits(ProposedViewSize(width:slot,height:nil)).height }.max() ?? 0
        return CGSize(width:width,height:measured)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let slot = slotWidth(bounds.width,count:subviews.count)
        for (index,subview) in subviews.enumerated() {
            subview.place(at:CGPoint(x:bounds.minX + NexusDockRailGeometry.offset(CGFloat(index),width:bounds.width,count:subviews.count,spacing:spacing),y:bounds.minY),
                anchor:.topLeading,proposal:ProposedViewSize(width:slot,height:bounds.height))
        }
    }
}

/// Interpolate the coordinates of one persistent rendered surface, not a
/// transition between newly inserted per-tab views. Spring animation can
/// supply fractional slots (including interruption/re-targeting mid-flight).
private struct NexusDockGlassMotion:AnimatableModifier {
    var slot:CGFloat
    var scaleX:CGFloat
    var scaleY:CGFloat
    let railWidth:CGFloat
    let count:Int
    let spacing:CGFloat
    var animatableData:AnimatablePair<CGFloat,AnimatablePair<CGFloat,CGFloat>> {
        get { AnimatablePair(slot,AnimatablePair(scaleX,scaleY)) }
        set { slot=newValue.first;scaleX=newValue.second.first;scaleY=newValue.second.second }
    }
    func body(content:Content)->some View {
        content.scaleEffect(x:scaleX,y:scaleY,anchor:.center)
            .offset(x:NexusDockRailGeometry.offset(slot,width:railWidth,count:count,spacing:spacing))
    }
}

/// A regular ButtonStyle observes Apple's own pressed state; it never adds
/// a gesture or changes which Button receives a touch/release/accessibility action.
private struct NexusDockPressStyle:ButtonStyle {
    let change:(Bool)->Void
    func makeBody(configuration:Configuration)->some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.76:1)
            .onChange(of:configuration.isPressed){pressed in change(pressed)}
            .onDisappear {change(false)}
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
    @State private var pressedItem:NexusDockDestination?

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
        .buttonStyle(NexusDockPressStyle { pressed in
            if pressed {pressedItem=item}
            else if pressedItem==item {pressedItem=nil}
        })
        .accessibilityLabel(item.title)
        .accessibilityIdentifier("dock." + item.rawValue)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var pose:NexusDockMotionPose {
        NexusDockMotionPose.resolve(selection:selection,pressed:pressedItem,animated:policy.animated)
    }

    // GeometryReader is the button rail's background, so its dimensions match
    // exactly. One shape is mounted once for the current glass policy.
    private var selectionRail:some View {
        GeometryReader { geometry in
            let count=NexusDockDestination.allCases.count
            let spacing:CGFloat=5
            let width=NexusDockRailGeometry.slotWidth(geometry.size.width,count:count,spacing:spacing)
            let motion=NexusDockGlassMotion(slot:pose.slot,scaleX:pose.scaleX,scaleY:pose.scaleY,
                railWidth:geometry.size.width,count:count,spacing:spacing)
            ZStack(alignment:.topLeading) {
                selectionSurface
                    .frame(width:width,height:geometry.size.height)
                    .modifier(motion)
                    .animation(policy.animated ? .spring(response:NexusAppearanceValues.dockSeconds(navMotion),
                        dampingFraction:NexusAppearanceValues.dockDamping(navMotion)) : nil,value:pose)
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        }
    }

    @ViewBuilder private var selectionSurface:some View {
        #if compiler(>=6.2) && os(iOS)
        if #available(iOS 26.0,*),policy.surface == .liquid {
            GlassEffectContainer(spacing:5) {
                Color.clear
                    .glassEffect(.regular.tint(Color.nexusTextPrimary.opacity(0.10)),in:Capsule())
                    .glassEffectID("nexus.dock.selection",in:selectionGlass)
            }
        } else {
            fallbackGlass
        }
        #else
        fallbackGlass
        #endif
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
