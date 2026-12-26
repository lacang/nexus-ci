import Foundation

enum DSHMobileSite {
    static let home = URL(string:(Bundle.main.object(forInfoDictionaryKey:"NexusMac") as? String) ?? "https://mac.example.invalid/")!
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

enum MobileSite:String,CaseIterable,Identifiable {
    case mac, server, hermes
    var id:String { rawValue }
    var name:String { switch self { case .mac: return "家中 Mac"; case .server: return "服务器"; case .hermes: return "Hermes" } }
    var key:String { "nexus.mobile.site." + rawValue }
    var storeID:UUID {
        switch self {
        case .mac: return UUID(uuidString:"0D1E561D-E401-4F0D-9E4D-0BC6A04A5101")!
        case .server: return UUID(uuidString:"0D1E561D-E401-4F0D-9E4D-0BC6A04A5102")!
        case .hermes: return UUID(uuidString:"0D1E561D-E401-4F0D-9E4D-0BC6A04A5103")!
        }
    }
    static func parse(_ raw:String) -> URL? {
        let value = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.contains("\\"), !value.contains(" "), let url = URL(string:value),
              url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              (1...65535).contains(url.port ?? 443),
              !url.path.lowercased().contains("/m/api"), !url.path.contains("mobile-access/pair") else { return nil }
        return url
    }
    static func permits(_ url:URL, home:URL) -> Bool {
        if url.scheme == "blob" {
            guard let inner = URL(string:String(url.absoluteString.dropFirst(5))), inner.scheme=="https" else { return false }
            return permits(inner,home:home)
        }
        return url.scheme?.lowercased()=="https" && url.user==nil && url.password==nil &&
            url.host?.lowercased()==home.host?.lowercased() && (url.port ?? 443)==(home.port ?? 443)
    }
}

#if os(iOS)
import SwiftUI
import WebKit
import UIKit

// One retained web view per authenticated app session. WebKit handles the
// original site's pairing, cookies and local storage independently of Nexus.
@MainActor
final class MobileBrowser: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    let site:MobileSite
    @Published private(set) var home:URL?
    private lazy var store = WKWebsiteDataStore(forIdentifier:site.storeID)
    init(_ site:MobileSite) {
        self.site = site
        home = MobileSite.parse(UserDefaults.standard.string(forKey:site.key) ?? "") ?? (site == .mac ? DSHMobileSite.home:nil)
        super.init()
    }
    func configure(_ url:URL) {
        guard home != url else { start(); return }
        UserDefaults.standard.set(url.absoluteString,forKey:site.key)
        let changed = home.map { !MobileSite.permits(url,home:$0) } ?? false
        home = url
        if changed { reset() } else if view != nil { load(url) } else { start() }
    }
    private func permits(_ url:URL) -> Bool { home.map { MobileSite.permits(url,home:$0) } ?? false }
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
        guard let home, view == nil, !clearing else { return }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        config.defaultWebpagePreferences.preferredContentMode = .mobile
        config.allowsInlineMediaPlayback = true
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.keyboardDismissMode = .interactive
        view = web
        load(home)
    }

    func load(_ url: URL) {
        guard permits(url), let view else { return }
        failure = nil
        loading = true
        view.load(URLRequest(url: url))
    }

    func reset() {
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
        guard !clearing else { return }
        clearing = true
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                                                modifiedSince: .distantPast) { [weak self] in
            self?.clearing = false
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if url.absoluteString == "about:blank" && action.targetFrame?.isMainFrame == false {
            decisionHandler(.allow)
            return
        }
        guard permits(url) else {
            decisionHandler(.cancel)
            if action.targetFrame?.isMainFrame != false && url.scheme == "https" &&
                url.user == nil && url.password == nil { loading = false; external = url }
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
              permits(url) else {
            decisionHandler(.cancel)
            return
        }
        if let http = response.response as? HTTPURLResponse {
            if response.isForMainFrame && http.statusCode >= 400 && !response.canShowMIMEType {
                loading = false
                failure = "网页请求失败（HTTP \(http.statusCode)）"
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
        failure = "网页加载失败 · \(error.localizedDescription)"
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loading = false
        failure = "系统已释放网页。请重新打开网页，未发送的文字可能需要重新输入。"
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
              permits(source) else {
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

@MainActor final class MobileLibrary {
    let pages = Dictionary(uniqueKeysWithValues:MobileSite.allCases.map { ($0,MobileBrowser($0)) })
    func clear() { for browser in pages.values { browser.reset() } }
}

struct MobileWorkspace: View {
    @ObservedObject var model:AppModel
    @State private var editor:MobileSite?
    @State private var additionalNodes = false
    var body:some View {
        VStack(spacing:0) {
            HStack {
                DrawerButton(model:model)
                Spacer()
                Text("DSH").font(.headline)
                Spacer()
                Menu {
                    Button("服务器网址") { editor = .server }
                    Button("家中 Mac 网址") { editor = .mac }
                } label: { Image(systemName:"ellipsis").frame(width:44,height:44).nexusGlass() }
                .accessibilityIdentifier("dsh.connections")
            }.padding(.horizontal)
            ScrollView {
                VStack(spacing:14) {
                    ForEach([MobileSite.server,.mac]) { site in
                        Button { model.openWeb(site) } label: {
                            HStack(spacing:17) {
                                Image(systemName:site == .mac ? "laptopcomputer":"server.rack")
                                    .font(.system(size:25,weight:.medium)).frame(width:56,height:56)
                                    .background(Color.accentColor.opacity(0.09),in:RoundedRectangle(cornerRadius:17))
                                    .foregroundStyle(Color.accentColor)
                                VStack(alignment:.leading,spacing:4) {
                                    Text(site.name).font(.title3.weight(.semibold))
                                    Text("DSH 手机版").font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName:"chevron.right").foregroundStyle(.secondary)
                            }.padding(20).nexusGlass(radius:28)
                        }.buttonStyle(.plain).accessibilityIdentifier("web."+site.rawValue)
                    }
                    Button { additionalNodes = true } label: {
                        HStack(spacing: NexusSpace.md) {
                            Image(systemName: "network").font(.system(size: 25, weight: .medium))
                                .frame(width:56,height:56).foregroundStyle(Color.nexusAccent)
                            VStack(alignment: .leading) {
                                Text("其他 DSH 节点").font(NexusFont.headline)
                                Text("服务器登记 · 独立登录").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Color.nexusTextSecondary)
                        }.padding(20).nexusGlass(radius:28)
                    }.buttonStyle(NexusPressStyle()).accessibilityIdentifier("dsh.dynamicNodes")
                }.padding(22)
            }
        }.sheet(isPresented: $additionalNodes) {
            NavigationStack { NexusDSHNodesView(model: model).toolbar { Button("完成") { additionalNodes = false } } }
        }.sheet(item:$editor) { site in
            if let page = model.mobile.pages[site] { WebAddress(browser:page) }
        }
    }
}

struct WebAddress:View {
    @ObservedObject var browser:MobileBrowser
    @Environment(\.dismiss) var dismiss
    @State private var value = ""
    var body:some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://",text:$value,axis:.vertical)
                        .autocorrectionDisabled().textInputAutocapitalization(.never).keyboardType(.URL)
                        .accessibilityIdentifier("web.address")
                } header: { Text(browser.site.name + " · 手机网页") } footer: { Text("填写 Safari 中的 HTTPS 首页地址，可带端口和路径。不要填写口令、配对链接或 API 地址。更换站点会清除这个入口的登录数据。") }
            }.navigationTitle("网页地址").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("保存") {
                        if let url = MobileSite.parse(value) { browser.configure(url); Haptics.success(); dismiss() }
                    }.disabled(MobileSite.parse(value)==nil)
                }
            }
        }.onAppear { value = browser.home?.absoluteString ?? "" }
    }
}

struct MobileWebScreen:View {
    @ObservedObject var model:AppModel
    @ObservedObject var browser:MobileBrowser
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var editing = false
    @State private var reset = false
    @State private var resolving = false
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:6) {
                Button { dismiss() } label: { Image(systemName:"xmark").frame(width:44,height:44).nexusGlass() }
                    .accessibilityIdentifier("web.close")
                Spacer()
                VStack(spacing:2) {
                    Text(browser.site == .hermes ? "Hermes" : "DSH · " + browser.site.name).font(.headline)
                    if let host = browser.home?.host { Text(host).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                Menu {
                    Button("后退") { browser.view?.goBack() }.disabled(browser.view?.canGoBack != true)
                    Button("前进") { browser.view?.goForward() }.disabled(browser.view?.canGoForward != true)
                    Button("刷新") { browser.view?.reload() }
                    if let home = browser.home {
                        Button("回到首页") { browser.load(home) }
                        if browser.site != .hermes {
                            Button("重新配对") { browser.load(home.appendingPathComponent("mobile-access/pair")) }
                        }
                        Button("在 Safari 中打开首页") { openURL(home) }
                    }
                    Button("编辑网址") { editing = true }
                    Button("清除本站登录数据",role:.destructive) { reset = true }
                } label: { Image(systemName:"ellipsis").frame(width:44,height:44).nexusGlass() }
                .accessibilityIdentifier("web.options")
            }.padding(.horizontal,14).padding(.vertical,4)
            if let file = browser.exported {
                HStack {
                    ShareLink(item:file) { Label(file.lastPathComponent,systemImage:"square.and.arrow.up").lineLimit(1) }
                    Spacer()
                    Button("关闭") { browser.exported = nil }
                }.padding()
            }
            ZStack(alignment:.top) {
                if let web = browser.view {
                    MobilePage(web:web).id(ObjectIdentifier(web))
                }
                if browser.loading || browser.clearing || resolving {
                    ProgressView().controlSize(.small).padding(10).background(.regularMaterial,in:Capsule()).allowsHitTesting(false)
                }
                if let error = browser.failure {
                    ContentUnavailableView {
                        Label("暂时无法打开",systemImage:"globe")
                    } description: { Text(error) } actions: {
                        Button("重试") { if let home = browser.home { browser.load(home) } }
                        Button("编辑网址") { editing = true }
                    }.background(Color.chatPaper)
                } else if browser.home == nil && !resolving {
                    ContentUnavailableView {
                        Label("添加手机版网址",systemImage:"globe")
                    } description: { Text("填一次地址，以后直接打开原网页。") } actions: { Button("填写网址") { editing = true }.buttonStyle(.borderedProminent) }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }.background(Color.chatPaper)
        .sheet(isPresented:$editing) { WebAddress(browser:browser) }
        .task {
            if browser.home == nil && model.authenticated {
                resolving = true
                defer { resolving = false }
                if let reply = try? await model.client.raw("mobile-sites.json",timeout:5),
                   let entries = try? JSONDecoder().decode([String:String].self,from:reply.0),
                   let raw = entries[browser.site.rawValue], let url = MobileSite.parse(raw),
                   !Task.isCancelled, model.authenticated, browser.home == nil {
                    browser.configure(url)
                }
            }
            if model.authenticated && !Task.isCancelled { browser.start() }
        }
        .onDisappear {
            browser.view?.pauseAllMediaPlayback(completionHandler:nil)
            browser.view?.setMicrophoneCaptureState(.none,completionHandler:nil)
            browser.view?.setCameraCaptureState(.none,completionHandler:nil)
        }
        .onChange(of:browser.clearing) { if !$0 && model.authenticated && !model.locked { browser.start() } }
        .confirmationDialog("清除这个入口的网页数据？下次需重新登录。",isPresented:$reset,titleVisibility:.visible) {
            Button("清除",role:.destructive) { browser.reset() }
        }
        .alert("在 Safari 中打开外部链接？",isPresented:Binding(get:{browser.external != nil},set:{if !$0 { browser.external = nil }}),presenting:browser.external) { url in
            Button("打开") { openURL(url) }
            Button("取消",role:.cancel) {}
        } message: { url in Text(url.host ?? "") }
    }
}
#endif
