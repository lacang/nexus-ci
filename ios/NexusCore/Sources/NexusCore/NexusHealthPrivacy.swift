import SwiftUI

/// The health domain owns its scene-privacy gate. No health content is drawn
/// into the local overlay when inactive; OS snapshot timing remains a platform
/// constraint. The saved scope is only the already requested types, never samples.
private struct NexusHealthPrivacyModifier:ViewModifier {
    @ObservedObject var data:NexusHealthDashboardModel
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    func body(content:Content)->some View {
        content
            .accessibilityHidden(phase != .active)
            .allowsHitTesting(phase == .active)
            .overlay {
                if phase != .active{
                    ZStack {
                        (scheme == .dark ? Color(white:0.09):Color(white:0.97)).ignoresSafeArea()
                        Label("健康资料已隐藏",systemImage:"lock.shield.fill")
                            .font(.headline).foregroundStyle(.secondary)
                    }.accessibilityElement(children:.combine)
                }
            }
            .onChange(of:phase){value in
                if value != .active{data.clearMemory()}
                else if data.requested && !data.requesting{Task{await data.ensureLoaded()}}
            }
    }
}
extension View {
    func nexusHealthPrivacy(_ data:NexusHealthDashboardModel)->some View {
        modifier(NexusHealthPrivacyModifier(data:data))
    }
}
