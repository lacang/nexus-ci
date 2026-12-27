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
    var tabTitle: String {
        switch self {
        case .hermes: return "Hermes"
        case .server: return "云端 DSH"
        case .mac: return "Mac DSH"
        }
    }

    static func configuredHome(_ raw: String) -> URL? {
        guard let url = parse(raw), let host = url.host?.lowercased(),
              !host.hasSuffix(".invalid") else { return nil }
        return url
    }

    static func parse(_ raw:String) -> URL? {
        let value = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.contains("\\"), !value.contains(" "), let url = URL(string:value),
              url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              (1...65535).contains(url.port ?? 443),
              !url.path.lowercased().contains("/m/api"), !url.path.lowercased().contains("mobile-access/pair") else { return nil }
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
        home = MobileSite.configuredHome(UserDefaults.standard.string(forKey:site.key) ?? "")

        super.init()
    }
    func configure(_ url:URL) {
        guard home != url else { if visible { start() }; return }
        UserDefaults.standard.set(url.absoluteString,forKey:site.key)
        let changed = home.map { !MobileSite.permits(url,home:$0) } ?? false
        home = url
        if changed { reset() } else if view != nil { load(url) } else if visible { start() }
    }
    func clearRegisteredHome() {
        UserDefaults.standard.removeObject(forKey:site.key)
        home=nil
        reset()
    }
    private func permits(_ url:URL) -> Bool { home.map { MobileSite.permits(url,home:$0) } ?? false }
    @Published private(set) var view: WKWebView?
    @Published var failure: String?
    @Published var loginNotice: String?
    @Published var loading = false
    @Published private(set) var hasPage = false
    private var activeNavigation: WKNavigation?
    private var visible = false

    func appear() { visible = true }

    func leave() {
        guard visible else { return }
        visible = false
        releaseMedia()
    }

    private func releaseMedia() {
        view?.endEditing(true)
        view?.pauseAllMediaPlayback(completionHandler:nil)
        view?.setMicrophoneCaptureState(.none,completionHandler:nil)
        view?.setCameraCaptureState(.none,completionHandler:nil)
    }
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
        web.isOpaque = false
        web.backgroundColor = .systemBackground
        web.scrollView.backgroundColor = .systemBackground
        web.underPageBackgroundColor = .systemBackground
        view = web
        load(home)
    }

    func load(_ url: URL) {
        guard permits(url), let view else { return }
        failure = nil
        loginNotice = nil
        loading = true
        activeNavigation = view.load(URLRequest(url: url, timeoutInterval: 28))
    }

    // Never ask WebKit to replay its previous request (which may be a POST).
    // URLs with query/fragment or pairing paths may contain one-time credentials.
    func refreshWithoutReplay() {
        guard let home else { return }
        let current = view?.url
        if let current, current.scheme?.lowercased() == "https",
           permits(current), current.query == nil, current.fragment == nil,
           !current.path.lowercased().contains("mobile-access/pair") {
            load(current)
        } else {
            load(home)
        }
    }

    func reset() {
        activeNavigation = nil
        releaseMedia()
        view?.stopLoading()
        view?.navigationDelegate = nil
        view?.uiDelegate = nil
        view = nil
        let abandoned = Array(downloads.values)
        downloads.removeAll()
        for download in abandoned {
            download.delegate = nil
            download.cancel { _ in }
        }
        files.removeAll()
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders.removeAll()
        failure = nil
        loginNotice = nil
        external = nil
        exported = nil
        hasPage = false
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
        guard webView === view, let url = action.request.url else { decisionHandler(.cancel); return }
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
        guard webView === view, let url = response.response.url,
              permits(url) else {
            decisionHandler(.cancel)
            return
        }
        if let http = response.response as? HTTPURLResponse {
            if response.isForMainFrame {
                loginNotice = http.statusCode == 401 ? "原站要求登录。Nexus 登录不代表原站已登录，请使用原站自己的登录或设备配对流程。" :
                    (http.statusCode == 403 ? "原站拒绝访问。请核对该站账号、权限和地址。" : nil)
            }
            if response.isForMainFrame && (http.statusCode >= 500 || (http.statusCode >= 400 && !response.canShowMIMEType)) {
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
        guard webView === view else { return }
        activeNavigation = navigation
        loading = true
        failure = nil
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard webView === view, activeNavigation === navigation else { return }
        hasPage = true
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === view, activeNavigation === navigation else { return }
        loading = false
        hasPage = true
        activeNavigation = nil
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard webView === view, activeNavigation === navigation else { return }
        activeNavigation = nil
        failed(error)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard webView === view, activeNavigation === navigation else { return }
        activeNavigation = nil
        failed(error)
    }
    private func failed(_ error: Error) {
        loading = false
        let e = error as NSError
        if e.code == NSURLErrorCancelled || (e.domain == "WebKitErrorDomain" && e.code == 102) { return }
        switch (e.domain, e.code) {
        case (NSURLErrorDomain, NSURLErrorNotConnectedToInternet), (NSURLErrorDomain, NSURLErrorNetworkConnectionLost):
            failure = "网络已断开，连接恢复后可重试。"
        case (NSURLErrorDomain, NSURLErrorTimedOut):
            failure = "站点响应超时，请检查网络后重试。"
        default:
            failure = "网页加载失败 · \(error.localizedDescription)"
        }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === view else { return }
        activeNavigation = nil
        hasPage = false
        loading = false
        failure = "系统已回收网页。重新打开首页可能需要重新输入草稿。"
        // Never replay a form submission or a one-time pairing URL.
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        track(download, from: webView)
    }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        track(download, from: webView)
    }
    private func track(_ download: WKDownload, from sender: WKWebView) {
        guard sender === view, !clearing else {
            download.cancel { _ in }
            return
        }
        loading = false
        downloads[ObjectIdentifier(download)] = download
        download.delegate = self
    }
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        guard downloads[ObjectIdentifier(download)] === download,
              let source = response.url, permits(source) else {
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
        let key = ObjectIdentifier(download)
        guard downloads.removeValue(forKey: key) === download,
              let file = files.removeValue(forKey: key) else { return }
        exported = file
    }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard downloads.removeValue(forKey: ObjectIdentifier(download)) != nil else { return }
        if let partial = files.removeValue(forKey: ObjectIdentifier(download)) {
            let folder = partial.deletingLastPathComponent()
            if folders.remove(folder) != nil { try? FileManager.default.removeItem(at: folder) }
        }
        failure = "文件下载失败，请返回后重试。"
    }

    private var presenter: UIViewController? {
        guard visible else { return nil }
        var controller = view?.window?.rootViewController
        while let top = controller?.presentedViewController { controller = top }
        return controller
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        guard webView === view, let presenter else { completionHandler(); return }
        let dialog = UIAlertController(title: site.tabTitle, message: message, preferredStyle: .alert)
        dialog.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
        presenter.present(dialog, animated: true)
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard webView === view, let presenter else { completionHandler(false); return }
        let dialog = UIAlertController(title: site.tabTitle, message: message, preferredStyle: .alert)
        dialog.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) })
        dialog.addAction(UIAlertAction(title: "确认", style: .default) { [weak self, weak webView] _ in
            completionHandler(self?.visible == true && webView != nil && self?.view === webView)
        })
        presenter.present(dialog, animated: true)
    }
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        guard webView === view, let presenter else { completionHandler(nil); return }
        let dialog = UIAlertController(title: site.tabTitle, message: prompt, preferredStyle: .alert)
        dialog.addTextField { $0.text = defaultText }
        dialog.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(nil) })
        dialog.addAction(UIAlertAction(title: "确定", style: .default) { [weak self, weak webView, weak dialog] _ in
            guard self?.visible == true, webView != nil, self?.view === webView else { completionHandler(nil); return }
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
    private var pending: Task<[String:String],Error>?
    private var source: URL?
    private var login: String?
    private var generation = UUID()
    private var entries = [String:String]()
    private var until = Date.distantPast

    func home(_ site:MobileSite, using client:APIClient) async throws -> URL? {
        guard let credential = client.cookie, !credential.isEmpty else { return nil }
        if source != client.baseURL || login != credential {
            forget()
            source = client.baseURL; login = credential
        }
        if Date() < until, let raw = entries[site.rawValue] { return MobileSite.configuredHome(raw) }
        if pending == nil {
            generation = UUID()
            pending = Task {
                let reply = try await client.raw("mobile-sites.json",timeout:5)
                try Task.checkCancellation()
                guard (200..<300).contains(reply.1.statusCode) else { throw URLError(.badServerResponse) }
                let value = try JSONDecoder().decode([String:String].self,from:reply.0)
                return value.filter { MobileSite(rawValue:$0.key) != nil && MobileSite.configuredHome($0.value) != nil }
            }
        }
        let ticket = generation
        guard let job = pending else { throw CancellationError() }
        let values: [String:String]
        do { values = try await job.value } catch {
            if ticket == generation { pending = nil }
            throw error
        }
        guard ticket == generation else { throw CancellationError() }
        pending = nil; entries = values; until = Date().addingTimeInterval(30)
        guard !Task.isCancelled, let raw = values[site.rawValue] else { return nil }
        return MobileSite.configuredHome(raw)
    }
    func refreshRegistration() { forget() }
    private func forget() {
        generation = UUID()
        pending?.cancel(); pending = nil
        entries.removeAll(); source = nil; login = nil; until = .distantPast
    }
    func clear() { forget(); for browser in pages.values { browser.reset() } }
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
                } label: { NexusGlyph(symbol:"ellipsis", size: 20).frame(width:44,height:44).nexusGlass().contentShape(Rectangle()) }
                .accessibilityIdentifier("dsh.connections")
            }.padding(.horizontal)
            ScrollView {
                VStack(spacing:14) {
                    ForEach([MobileSite.server,.mac]) { site in
                        Button { model.openWeb(site) } label: {
                            HStack(spacing:17) {
                                NexusGlyph(symbol:site == .mac ? "laptopcomputer":"server.rack", size: 25).frame(width:56,height:56)
                                    .background(Color.accentColor.opacity(0.09),in:RoundedRectangle(cornerRadius:17))
                                    .foregroundStyle(Color.accentColor)
                                VStack(alignment:.leading,spacing:4) {
                                    Text(site.name).font(.title3.weight(.semibold))
                                    if let page = model.mobile.pages[site] { WebPageHint(browser: page) }
                                }
                                Spacer()
                                NexusGlyph(symbol:"chevron.right", size: 16).foregroundStyle(.secondary)
                            }.padding(20).frame(maxWidth:.infinity).nexusGlass(radius:28).contentShape(Rectangle())
                        }.buttonStyle(NexusPressStyle()).accessibilityIdentifier("web."+site.rawValue)
                    }
                    Button { additionalNodes = true } label: {
                        HStack(spacing: NexusSpace.md) {
                            NexusGlyph(symbol: "network", size: 25)
                                .frame(width:56,height:56).foregroundStyle(Color.nexusAccent)
                            VStack(alignment: .leading) {
                                Text("其他 DSH 节点").font(NexusFont.headline)
                                Text("服务器登记 · 独立登录").font(NexusFont.caption).foregroundStyle(Color.nexusTextSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Color.nexusTextSecondary)
                        }.padding(20).frame(maxWidth:.infinity).nexusGlass(radius:28).contentShape(Rectangle())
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
                } header: { Text(browser.site.name + " · 手机网页") } footer: { Text("填写原站 HTTPS 首页地址，可带端口和路径。原站必须单独登录；不要填写口令、配对链接或 API 地址。换站点会清除该入口的登录数据。") }
            }.navigationTitle("网页地址").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) {
                    Button("保存") {
                        if let url = MobileSite.configuredHome(value) { browser.configure(url); Haptics.success(); dismiss() }
                    }.disabled(MobileSite.configuredHome(value)==nil)
                }
            }
        }.onAppear { value = browser.home?.absoluteString ?? "" }
    }
}


private struct WebPageHint:View {
    @ObservedObject var browser:MobileBrowser
    var body:some View {
        Text(browser.hasPage ? "继续浏览" : (browser.home?.host ?? "打开手机版"))
            .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
    }
}

private struct WebProgress:View {
    let web: WKWebView
    @State private var progress = 0.0
    var body:some View {
        ProgressView(value:progress).progressViewStyle(.linear)
            .onReceive(web.publisher(for:\.estimatedProgress)) { progress = $0 }
    }
}

struct MobileWebScreen:View {
    let model:AppModel
    let browser:MobileBrowser
    @State private var selected:MobileSite?
    var body:some View {
        let page = model.mobile.pages[selected ?? browser.site] ?? browser
        ActiveMobilePage(model:model, browser:page, select:{ selected = $0 }).id(page.site)
    }
}

private struct MobileDiscoveryIdentity: Equatable {
    let server: String
    let cookie: String?
    let authenticated: Bool
    let locked: Bool
    let attempt: Int
}

private struct ActiveMobilePage:View {
    @ObservedObject var model:AppModel
    @ObservedObject var browser:MobileBrowser
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var editing = false
    @State private var reset = false
    @State private var discoveryToken: UUID?
    @State private var discoveryAttempt = 0
    @State private var discoveryMessage: String?
    private var resolving: Bool { discoveryToken != nil }
    @State private var confirmHome = false
    @State private var confirmRefresh = false
    @State private var confirmPair = false
    @State private var confirmRegistration = false
    let select: (MobileSite) -> Void
    private func siteButton(_ site:MobileSite) -> some View {
        let current = browser.site == site
        return Button {
            guard !current else { return }
            browser.leave()
            Haptics.tick()
            select(site)
        } label: {
            Text(site.tabTitle).font(.subheadline.weight(current ? .semibold : .regular))
                .lineLimit(1).minimumScaleFactor(0.68).frame(maxWidth:.infinity,minHeight:38)
                .background(current ? Color.primary.opacity(0.1) : Color.clear,in:Capsule())
                .frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("web.switch."+site.rawValue)
            .accessibilityAddTraits(current ? .isSelected : [])
    }
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:6) {
                Button { dismiss() } label: { NexusGlyph(symbol:"xmark", size: 20).frame(width:44,height:44).nexusGlass().contentShape(Rectangle()) }
                    .accessibilityLabel("关闭网页").accessibilityIdentifier("web.close")
                HStack(spacing:0) {
                    ForEach([MobileSite.hermes,.server,.mac]) { site in
                        siteButton(site)
                    }
                }.padding(.horizontal,3).nexusControlGlass(radius:24,interactive:false)
                Menu {
                    Text("原站独立登录 · 不共用 Nexus 会话")
                    if let host = browser.home?.host { Text(host) }
                    Button("收起键盘") { browser.view?.endEditing(true) }
                    Button("后退") { browser.view?.goBack() }.disabled(browser.view?.canGoBack != true)
                    Button("前进") { browser.view?.goForward() }.disabled(browser.view?.canGoForward != true)
                    Button("刷新") { confirmRefresh = true }.disabled(browser.view == nil)
                    if let home = browser.home {
                        Button("回到首页") { confirmHome = true }
                        if browser.site != .hermes {
                            Button("重新配对") { confirmPair = true }
                        }
                        Button("在 Safari 中打开首页") { openURL(home) }
                    }
                    Button("编辑网址") { editing = true }
                    Button("重新读取服务器登记") { confirmRegistration = true }
                    Button("清除本站登录数据",role:.destructive) { reset = true }
                } label: { NexusGlyph(symbol:"ellipsis", size: 20).frame(width:44,height:44).nexusGlass().contentShape(Rectangle()) }
                .accessibilityLabel("网页选项").accessibilityIdentifier("web.options")
            }.padding(.horizontal,10).padding(.vertical,4)
            if let notice=browser.loginNotice {
                HStack {
                    Text(notice).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("关闭提示") { browser.loginNotice=nil }.font(.caption)
                }.padding(.horizontal,12).padding(.vertical,6)
            }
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
                if browser.hasPage && browser.loading, let web = browser.view {
                    WebProgress(web:web).allowsHitTesting(false)
                } else if browser.loading || browser.clearing || resolving {
                    ProgressView().controlSize(.small).padding(10).background(.regularMaterial,in:Capsule()).allowsHitTesting(false)
                }
                if let error = browser.failure, browser.hasPage {
                    HStack {
                        Image(systemName:"exclamationmark.triangle").foregroundStyle(.orange)
                        Text(error).font(.footnote).lineLimit(2)
                        Spacer()
                        if browser.home != nil {
                            Button("回首页") { confirmHome = true }
                                .accessibilityIdentifier("web.error.home")
                        }
                        Button { browser.failure = nil } label: { Image(systemName:"xmark").frame(width:44,height:44) }.accessibilityLabel("忽略提示")
                    }.padding(.leading,12).background(.regularMaterial,in:RoundedRectangle(cornerRadius:16)).padding(8)
                } else if let error = browser.failure {
                    ContentUnavailableView {
                        Label("暂时无法打开",systemImage:"globe")
                    } description: { Text(error) } actions: {
                        Button("重新打开首页") { if let home = browser.home { browser.load(home) } }
                        Button("编辑网址") { editing = true }
                    }.background(Color.chatPaper)
                } else if browser.home == nil && !resolving {
                    ContentUnavailableView {
                        Label("添加手机版网址",systemImage:"globe")
                    } description: {
                        Text(discoveryMessage ?? "可从服务器登记获取，也可以手动填写原版 HTTPS 首页。")
                    } actions: {
                        Button("重新获取网址") { discoveryAttempt += 1; model.mobile.refreshRegistration() }
                            .buttonStyle(.borderedProminent).accessibilityIdentifier("web.address.retry")
                        Button("填写网址") { editing = true }
                    }
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }.background(Color.chatPaper)
        .sheet(isPresented:$editing) { WebAddress(browser:browser) }
        .task(id: MobileDiscoveryIdentity(server: model.serverURL, cookie: model.cookie,
                authenticated: model.authenticated, locked: model.locked, attempt: discoveryAttempt)) {
            guard !Task.isCancelled, model.authenticated, !model.locked else {
                discoveryToken = nil
                browser.leave()
                return
            }
            if scenePhase == .active { browser.appear() }
            let server = model.serverURL, cookie = model.cookie
            if browser.home == nil {
                let token = UUID()
                discoveryToken = token
                discoveryMessage = nil
                defer { if discoveryToken == token { discoveryToken = nil } }
                do {
                    let url = try await model.mobile.home(browser.site, using: model.client)
                    guard discoveryToken == token, !Task.isCancelled,
                          model.authenticated, !model.locked,
                          model.serverURL == server, model.cookie == cookie,
                          browser.home == nil else { return }
                    if let url {
                        browser.configure(url)
                    } else {
                        discoveryMessage = "服务器尚未登记这个网页的有效地址。可手动填写，或登记完成后重新获取。"
                    }
                } catch {
                    guard discoveryToken == token, !Task.isCancelled,
                          model.authenticated, !model.locked,
                          model.serverURL == server, model.cookie == cookie,
                          browser.home == nil else { return }
                    discoveryMessage = "暂时无法读取服务器登记的网址，请检查网络后重新获取。"
                }
            }
            if model.authenticated && !model.locked && model.cookie == cookie && model.serverURL == server && !Task.isCancelled && scenePhase == .active { browser.start() }
        }
        .onDisappear { browser.leave() }
        .onChange(of:scenePhase) { phase in
            if phase == .background {
                browser.leave()
            } else if phase == .active && model.authenticated && !model.locked {
                browser.appear()
                browser.start() // no-op when a retained view already exists
            }
        }
        .onChange(of:browser.clearing) {
            if !$0 && model.authenticated && !model.locked && scenePhase == .active { browser.start() }
        }
        .confirmationDialog("重新配对？当前页面未提交的内容可能丢失。",isPresented:$confirmPair,titleVisibility:.visible) {
            Button("重新配对") {
                guard model.authenticated, !model.locked, let home = browser.home else { return }
                browser.load(home.appendingPathComponent("mobile-access/pair"))
            }
            Button("留在当前页",role:.cancel) {}
        }
        .confirmationDialog("重新读取服务器登记？当前站点登录数据将清除，需重新登录。",isPresented:$confirmRegistration,titleVisibility:.visible) {
            Button("读取登记",role:.destructive) {
                guard model.authenticated,!model.locked else{return}
                browser.clearRegisteredHome()
                model.mobile.refreshRegistration()
                discoveryAttempt += 1
            }
            Button("留在当前页",role:.cancel) {}
        }
        .confirmationDialog("清除这个入口的网页数据？下次需重新登录。",isPresented:$reset,titleVisibility:.visible) {
            Button("清除",role:.destructive) { browser.reset() }
        }
        .confirmationDialog("离开当前网页并打开首页？未提交的输入可能丢失。",isPresented:$confirmHome,titleVisibility:.visible) {
            Button("打开首页") { if let home = browser.home { browser.load(home) } }
            Button("留在当前页",role:.cancel) {}
        }
        .confirmationDialog("重新加载网页？未提交的输入可能丢失；配对地址将回首页。",isPresented:$confirmRefresh,titleVisibility:.visible) {
            Button("重新加载") { browser.refreshWithoutReplay() }
            Button("留在当前页",role:.cancel) {}
        }
        .alert("在 Safari 中打开外部链接？",isPresented:Binding(get:{browser.external != nil},set:{if !$0 { browser.external = nil }}),presenting:browser.external) { url in
            Button("打开") { openURL(url) }
            Button("取消",role:.cancel) {}
        } message: { url in Text(url.host ?? "") }
    }
}
#endif
