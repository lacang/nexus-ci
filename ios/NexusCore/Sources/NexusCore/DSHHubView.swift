#if os(iOS)
import SwiftUI
import NexusDesignTokens

/// DSH 中心页：一级入口「DSH」，包含三类入口：
/// 本机 DSH（原生）、Mac 工作台（原生）、远程桌面（DSH 控制台 / WKWebView）。
struct DSHHubView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var store = DSHInstanceStore.shared

    var body: some View {
        DSHCopyWorkspaceView(model: model)
    }
}

/// 仅 iOS 17+ 呈现 DSH 控制台；最低部署目标 17.0，无旧系统分支。
struct DSHConsolePresenter: ViewModifier {
    @ObservedObject var store: DSHInstanceStore
    @ObservedObject var model: AppModel

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: $store.consolePresented, onDismiss: {
            store.consoleDidDismiss()
        }) {
            DSHCopyWorkspaceView(model: model, onClose: {
                store.consolePresented = false
            })
        }
    }
}
#endif
