import SwiftUI

struct PortCopyNavBarModifier: ViewModifier {
    let title: String
    let dark: Bool
    let hide: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        #if os(iOS)
        if hide {
            content.toolbar(.hidden, for: .navigationBar)
        } else {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(dark ? Color(red: 0/255, green: 0/255, blue: 34/255) : Color.white, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarColorScheme(dark ? .dark : .light, for: .navigationBar)
        }
        #else
        content.navigationTitle(title)
        #endif
    }
}

extension View {
    func portCopyNav(title: String, dark: Bool = true, hide: Bool = false) -> some View {
        modifier(PortCopyNavBarModifier(title: title, dark: dark, hide: hide))
    }
}
