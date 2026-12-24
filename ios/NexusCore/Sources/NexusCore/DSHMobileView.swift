import Foundation

enum DSHMobileSite {
    static let home = URL(string: "https://xuanbo-mbp.tail914eaa.ts.net/")!
    static let pairing = home.appendingPathComponent("mobile-access/pair")

    static func accepts(_ url: URL) -> Bool {
        guard url.user == nil, url.password == nil else { return false }
        return url.scheme?.lowercased() == "https" &&
            url.host?.lowercased() == home.host && (url.port ?? 443) == 443
    }

    static func localBlob(_ url: URL) -> Bool {
        guard url.scheme == "blob", let origin = URL(string: String(url.absoluteString.dropFirst(5))) else { return false }
        return accepts(origin)
    }
}

#if os(iOS)
import SwiftUI
import WebKit
import UIKit

// One retained web view per authenticated app session. WebKit handles the
// original site's pairing, cookies and local storage independently of Nexus.
@MainActor
final class DSHBrowser: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    @Published private(set) var view: WKWebView?
    @Published var failure: String?
    @Published var loading = false
    @Published var canGoBack = false
    @Published var external: URL?
    @Published var exported: URL?
    @Published private(set) var clearing = false
    private var files: [ObjectIdentifier: URL] = [:]
    private var downloads: [ObjectIdentifier: WKDownload] = [:]
    private var folders: Set<URL> = []

    func start() {
        guard view == nil, !clearing else { return }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.keyboardDismissMode = .interactive
        view = web
        load(DSHMobileSite.home)
    }

    func load(_ url: URL) {
        guard DSHMobileSite.accepts(url), let view else { return }
        failure = nil
        loading = true
        view.load(URLRequest(url: url))
    }

    func reset(clearData: Bool = true) {
        view?.stopLoading()
        view?.navigationDelegate = nil
        view?.uiDelegate = nil
        view = nil
        for download in downloads.values { download.cancel { _ in } }
        downloads.removeAll()
        files.removeAll()
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders.removeAll()
        failure = nil
        external = nil
        exported = nil
        canGoBack = false
        loading = false
        guard clearData, !clearing else { return }
        clearing = true
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                modifiedSince: .distantPast) { [weak self] in
            Task { @MainActor in self?.clearing = false }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if url.absoluteString == "about:blank" && action.targetFrame?.isMainFrame == false {
            decisionHandler(.allow)
            return
        }
        guard DSHMobileSite.accepts(url) || DSHMobileSite.localBlob(url) else {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated && url.scheme == "https" &&
                url.user == nil && url.password == nil { external = url }
            return
        }
        if action.shouldPerformDownload {
            decisionHandler(.download)
        } else if action.targetFrame == nil {
            decisionHandler(.cancel)
            webView.load(action.request)
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard let url = response.response.url,
              DSHMobileSite.accepts(url) || DSHMobileSite.localBlob(url) else {
            decisionHandler(.cancel)
            return
        }
        if let http = response.response as? HTTPURLResponse {
            if response.isForMainFrame && http.statusCode >= 400 {
                loading = false
                if http.statusCode == 404 && url.path == DSHMobileSite.pairing.path {
                    failure = "配对入口暂不可用。请在 Mac 的 DSH 中打开 Mobile Access，开启新的配对窗口，再点「重新配对」。"
                } else if [401, 403].contains(http.statusCode) {
                    failure = "DSH 需要验证此设备。请在 Mac 开启 Mobile Access 配对窗口。"
                } else {
                    failure = "DSH 暂时无法打开（HTTP \(http.statusCode)）。请检查 Mac 上的 DSH 和网络。"
                }
                decisionHandler(.cancel)
                return
            }
            if http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") == true {
                decisionHandler(.download)
                return
            }
        }
        decisionHandler(response.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loading = true
        failure = nil
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        canGoBack = webView.canGoBack
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failed(error)
    }
    private func failed(_ error: Error) {
        loading = false
        let e = error as NSError
        if e.code == NSURLErrorCancelled || (e.domain == "WebKitErrorDomain" && e.code == 102) { return }
        failure = "无法连接 DSH。请确认 Mac 在线，手机能打开原网址后重试。"
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loading = false
        failure = "系统已释放网页，正在重新连接。未发送的文字可能需要重新输入。"
        load(DSHMobileSite.home)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        track(download)
    }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        track(download)
    }
    private func track(_ download: WKDownload) {
        loading = false
        downloads[ObjectIdentifier(download)] = download
        download.delegate = self
    }
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        guard let source = response.url,
              DSHMobileSite.accepts(source) || DSHMobileSite.localBlob(source) else {
            completionHandler(nil)
            return
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            folders.insert(folder)
            let name = (suggestedFilename as NSString).lastPathComponent
            let url = folder.appendingPathComponent(["", ".", "..", "/"].contains(name) ? "DSH-file" : name)
            files[ObjectIdentifier(download)] = url
            completionHandler(url)
        } catch {
            failure = "无法保存下载文件，请检查储存空间。"
            completionHandler(nil)
        }
    }
    func downloadDidFinish(_ download: WKDownload) {
        downloads[ObjectIdentifier(download)] = nil
        exported = files.removeValue(forKey: ObjectIdentifier(download))
    }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard downloads.removeValue(forKey: ObjectIdentifier(download)) != nil else { return }
        files[ObjectIdentifier(download)] = nil
        failure = "文件下载失败，请返回后重试。"
    }

    private var presenter: UIViewController? {
        var controller = view?.window?.rootViewController
        while let top = controller?.presentedViewController { controller = top }
        return controller
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        guard let presenter else { completionHandler(); return }
        let dialog = UIAlertController(title: "DSH", message: message, preferredStyle: .alert)
        dialog.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
        presenter.present(dialog, animated: true)
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard let presenter else { completionHandler(false); return }
        let dialog = UIAlertController(title: "DSH", message: message, preferredStyle: .alert)
        dialog.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        dialog.addAction(UIAlertAction(title: "确认", style: .default) { _ in completionHandler(true) })
        presenter.present(dialog, animated: true)
    }
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        guard let presenter else { completionHandler(nil); return }
        let dialog = UIAlertController(title: "DSH", message: prompt, preferredStyle: .alert)
        dialog.addTextField { $0.text = defaultText }
        dialog.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
        dialog.addAction(UIAlertAction(title: "确定", style: .default) { [weak dialog] _ in
            completionHandler(dialog?.textFields?.first?.text)
        })
        presenter.present(dialog, animated: true)
    }
}

private struct MobilePage: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct DSHMobileView: View {
    @ObservedObject var browser: DSHBrowser
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var confirmReset = false
    @State private var showPairLink = false
    @State private var pairLink = ""
    @State private var pairError: String?
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: {
                    Label("天枢", systemImage: "chevron.left").frame(minHeight: 44)
                }
                Spacer()
                if browser.loading || browser.clearing { ProgressView().controlSize(.small) }
                Menu {
                    Button("后退") { browser.view?.goBack() }.disabled(!browser.canGoBack)
                    Button("回到 DSH 首页") { browser.load(DSHMobileSite.home) }
                    Button("刷新") { browser.view?.reload() }
                    Button("粘贴 Mac 配对链接") { showPairLink = true }
                    Button("重新配对") { browser.load(DSHMobileSite.pairing) }
                    Button("清除此设备的配对数据", role: .destructive) { confirmReset = true }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44)
                }.accessibilityLabel("DSH 网页选项")
            }.padding(.horizontal, 14).foregroundStyle(Color.primary)
            if let file = browser.exported {
                HStack {
                    ShareLink(item: file) { Label("保存或分享 " + file.lastPathComponent, systemImage: "square.and.arrow.up").lineLimit(1) }
                    Spacer()
                    Button("关闭") { browser.exported = nil }
                }.padding(.horizontal).padding(.bottom, 8)
            }
            ZStack {
                if let web = browser.view { MobilePage(web: web).id(ObjectIdentifier(web)) }
                if let error = browser.failure {
                    VStack(spacing: 18) {
                        Text(error).multilineTextAlignment(.center)
                        Button("重新打开") { browser.load(DSHMobileSite.home) }.buttonStyle(.borderedProminent)
                        Button("粘贴 Mac 配对链接") { showPairLink = true }
                        Button("重新配对") { browser.load(DSHMobileSite.pairing) }
                        Button("返回网页") { browser.failure = nil }.disabled(browser.view?.url == nil)
                    }
                    .padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.chatPaper)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.chatPaper)
        .onAppear { browser.start() }
        .sheet(isPresented: $showPairLink, onDismiss: { pairLink = ""; pairError = nil }) {
            NavigationStack {
                Form {
                    Text("在 Mac 的 DSH Mobile Access 中复制新的完整配对链接。仅接受已配置的 DSH HTTPS 域名，不记录链接或口令。")
                    SecureField("完整配对链接", text: $pairLink).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("从剪贴板粘贴") { pairLink = UIPasteboard.general.string ?? "" }
                    if let pairError { Text(pairError).foregroundStyle(.red) }
                    Button("连接") {
                        guard let url = URL(string: pairLink.trimmingCharacters(in: .whitespacesAndNewlines)), DSHMobileSite.accepts(url) else {
                            pairError = "链接必须属于你的 DSH HTTPS 地址。"; return
                        }
                        browser.load(url); pairLink = ""; showPairLink = false
                    }
                }.navigationTitle("DSH 配对").toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { showPairLink = false } } }
            }
        }
        .onChange(of: browser.clearing) { clearing in if !clearing { browser.start() } }
        .confirmationDialog("清除本机 DSH 网页数据？下次需要重新配对。", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("清除", role: .destructive) { browser.reset() }
        }
        .alert("在浏览器打开外部链接？", isPresented: Binding(get: { browser.external != nil },
               set: { if !$0 { browser.external = nil } }), presenting: browser.external) { url in
            Button("打开") { openURL(url) }
            Button("取消", role: .cancel) {}
        } message: { url in Text(url.host ?? "") }
    }
}
#endif
