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

private struct NexusDockRailSizeKey:PreferenceKey {
    static var defaultValue:CGSize = .zero
    static func reduce(value:inout CGSize,nextValue:()->CGSize){value=nextValue()}
}

/// A single rail and a single active glass shape. All four items are still
/// ordinary Buttons; the decorative material is never a second tap target.
struct NexusGlassDock: View {
    let selection: NexusDockDestination
    let showsLabels: Bool
    let select: (NexusDockDestination) -> Void

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("nexus.reduceMotion") private var appReduceMotion = false
    @AppStorage("nexus.glassIntensity") private var intensity = 1
    @AppStorage("nexus.navigationMotion") private var navMotion = 1
    @Namespace private var selectionGlass
    @State private var pressedItem:NexusDockDestination?
    @State private var railSize:CGSize = .zero
    @State private var dragAttempt=false
    @State private var dragSession:NexusDockDragSession?
    @State private var dragSlot:CGFloat?
    @State private var dragStretch:CGFloat=0
    @State private var lastDragPoint:CGPoint?
    @State private var lastDragTime:Date?
    @GestureState private var trackingDrag=false
    @State private var suppressTap=false
    @State private var dragToken=UUID()
    private let railSpace="nexus.dock.rail"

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
        // The only hit-test layer remains the real Button rail. High-priority
        // movement recognition arbitrates after 8pt; a stationary touch is still
        // the original native Button. The glass background never receives touches.
        buttonRail
            .background { selectionRail.allowsHitTesting(false).accessibilityHidden(true) }
            .coordinateSpace(name:railSpace)
            .onPreferenceChange(NexusDockRailSizeKey.self){size in
                if dragAttempt && size != railSize {cancelDrag()}
                railSize=size
            }
            .highPriorityGesture(dockDrag,including:voiceOverEnabled ? .none:.all)
            .onChange(of:trackingDrag){active in
                if !active {finishCancelledGesture()}
            }
            .onChange(of:voiceOverEnabled){enabled in if enabled && dragAttempt{cancelDrag()}}
            .onDisappear {cancelDrag()}
            .padding(.horizontal, typeSize.isAccessibilitySize ? 10 : 30)
            .padding(.vertical, 5)
            .background(Color.chatPaper)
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
        return Button {
            guard !suppressTap,!trackingDrag,!dragAttempt else{return}
            select(item)
        } label: {
            itemLabel(item, active: active)
        }
        .buttonStyle(NexusDockPressStyle { pressed in
            if pressed && !trackingDrag && !dragAttempt {
                // A NEW physical press is allowed immediately, even just after a drag.
                suppressTap=false;pressedItem=item
            } else if !pressed && pressedItem==item {pressedItem=nil}
        })
        .accessibilityLabel(item.title)
        .accessibilityIdentifier("dock." + item.rawValue)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var pose:NexusDockMotionPose {
        NexusDockMotionPose.resolve(selection:selection,pressed:dragAttempt ? nil:pressedItem,animated:policy.animated,dragSlot:dragSlot,dragStretch:dragStretch)
    }

    private var dockDrag:some Gesture {
        DragGesture(minimumDistance:8,coordinateSpace:.named(railSpace))
            .updating($trackingDrag){_,active,transaction in
                active=true;transaction.animation=nil
            }
            .onChanged{value in dragMoved(value)}
            .onEnded{value in
                var session=dragSession
                let target=session?.release(value.location,railSize:railSize,selection:selection)
                // The recognizer, not an underlying Button release, owns this route.
                settleGesture()
                if let target {
                    Task { @MainActor in Haptics.tick() }
                    select(target)
                }
            }
    }

    private func dragMoved(_ value:DragGesture.Value) {
        if !dragAttempt {
            dragAttempt=true;dragToken=UUID();suppressTap=true
            dragSession=NexusDockDragPolicy.begin(selection:selection,start:value.startLocation,current:value.location,size:railSize)
            pressedItem=nil
        }
        guard var session=dragSession else{return}
        guard selection==session.origin else{cancelDrag();return}
        let slot=session.update(value.location,railSize:railSize)
        dragSession=session
        // While the finger is down, every event directly applies its coordinate.
        // Do not start a spring for successive samples (that causes visible lag).
        if let slot {
            var transaction=Transaction(animation:nil);transaction.disablesAnimations=true
            withTransaction(transaction){
                if let old=lastDragPoint, let stamp=lastDragTime {
                    let dt=max(0.008,value.time.timeIntervalSince(stamp))
                    let speed=abs(value.location.x-old.x)/CGFloat(dt)
                    dragStretch=min(0.20,speed/2400)
                }
                lastDragPoint=value.location; lastDragTime=value.time
                dragSlot=slot
            }
        } else {
            dragSlot=nil
        }
    }

    private func cancelDrag() {
        guard dragAttempt else{return}
        dragSession?.cancel()
        // Do not reopen Button routing until the recognised gesture ends.
        dragSlot=nil;pressedItem=nil;dragStretch=0;lastDragPoint=nil;lastDragTime=nil
    }

    private func finishCancelledGesture() {
        guard dragAttempt else{return}
        let token=dragToken
        // SwiftUI may reset GestureState before delivering onEnded. Defer the
        // cancellation briefly, and only for this exact gesture.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds:20_000_000)
            if dragAttempt && !trackingDrag && dragToken==token {settleGesture()}
        }
    }

    private func settleGesture() {
        let token=UUID()
        dragToken=token;dragAttempt=false;dragSession=nil;dragSlot=nil;pressedItem=nil;dragStretch=0;lastDragPoint=nil;lastDragTime=nil
        suppressTap=true
        // A high-priority recognised drag already cancels the child Button.
        // This brief guard also defeats late release callbacks. New presses
        // clear it immediately, preserving rapid subsequent real taps.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds:120_000_000)
            if dragToken==token && !dragAttempt {suppressTap=false}
        }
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
                    .frame(width:NexusDockRailGeometry.selectionWidth(width, showsLabels:showsLabels, accessibility:typeSize.isAccessibilitySize),
                           height:NexusDockRailGeometry.selectionHeight(geometry.size.height, showsLabels:showsLabels))
                    .frame(width:width,height:geometry.size.height,alignment:.center)
                    .modifier(motion)
                    .animation(policy.animated && dragSlot==nil ? .spring(response:NexusAppearanceValues.dockSeconds(navMotion),
                        dampingFraction:NexusAppearanceValues.dockDamping(navMotion)) : nil,value:pose)
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            .preference(key:NexusDockRailSizeKey.self,value:geometry.size)
        }
    }

    @ViewBuilder private var selectionSurface:some View {
        #if compiler(>=6.2) && os(iOS)
        if #available(iOS 26.0,*),policy.surface == .liquid {
            GlassEffectContainer(spacing:5) {
                Capsule().fill(selectionColor)
                    .glassEffect(.regular.tint(Color.nexusTextPrimary.opacity(0.035)),in:Capsule())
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
            Capsule().fill(selectionColor)
                .overlay { Capsule().strokeBorder(Color.nexusTextSecondary.opacity(reduceTransparency ? 0.45 : 0),lineWidth:1) }
        } else {
            Capsule().fill(selectionColor)
        }
    }

    private var selectionColor: Color {
        scheme == .dark ? Color.white.opacity(0.13) : Color(red:233/255,green:232/255,blue:233/255)
    }

    private func itemLabel(_ item: NexusDockDestination, active: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: item.rawValue).font(.system(size: 19, weight: active ? .semibold : .medium))
                .scaleEffect(policy.animated && pressedItem == item ? 0.88 : 1)
                .animation(policy.animated ? .spring(response:0.25,dampingFraction:0.66) : nil,value:pressedItem)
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
