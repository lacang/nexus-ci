#if canImport(SwiftUI)
import SwiftUI

public struct HermesMemoryView: View {
    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HermesSpace.lg) {
                HermesEmptyState(
                    L10n.string("memory.unavailable.title"),
                    systemImage: "brain.head.profile",
                    description: L10n.string("memory.unavailable.description")
                )
                HermesInlineMessage(L10n.string("memory.note"))
            }
            .padding(HermesSpace.md)
        }
        .background(HermesPalette.background.ignoresSafeArea())
        .navigationTitle(Text(L10n.string("settings.memory")))
    }
}
#endif
