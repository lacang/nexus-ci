#if os(iOS)
import Foundation
import Combine
import WebKit
import UIKit
import Network

// MARK: - Weak message proxy

@MainActor
private final class HermesWeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: HermesWebSession?
    init(target: HermesWebSession?) { self.target = target }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

// MARK: - Web session

@MainActor
final class HermesWebSession: NSObject, ObservableObject {
    let baseURL: URL
    let webView: WKWebView
    private let storeID: UUID

    @Published private(set) var connection: HermesWebConnectionState = .idle
    @Published private(set) var loadIssue: HermesWebLoadIssue?
    @Published private(set) var requiresLogin = false
    @Published private(set) var loginError: String?
    @Published private(set) var isAutoLoggingIn = false
    @Published private(set) var title: String = ""
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isLoading = false
    @Published private(set) var currentSessionID: String?
    @Published private(set) var credentials: HermesWebCredentials?
    @Published private(set) var hasLoadedContent = false

    private var hasStarted = false
    private var pendingSessionID: String?
    private var scriptProxy: HermesWeakScriptMessageHandler?
    private var loadTimeoutWork: DispatchWorkItem?
    private var autoRecoveryWork: DispatchWorkItem?
    private var autoLoginTimeoutWork: DispatchWorkItem?
    private var loadStartedAt: Date?
    private var loadFinishedAt: Date?
    private var recoveryCount = 0
    private var pendingAuthFailure = false
    private var filePanel: DSHFilePanel?
    private var isPullRefreshing = false
    private let pathMonitor = NWPathMonitor()
    private let pathQueue = DispatchQueue(label: "com.tianshu.nexus.hermes.web.path")
    private var downloadDirs: [ObjectIdentifier: URL] = [:]
    private var downloadFiles: [ObjectIdentifier: URL] = [:]
    private var addressBarHost: String { webView.url?.host ?? baseURL.host ?? "" }

    private static let userScriptSource = #"""
    (function () {
      if (window.__nexusHermesBridge) return;
      window.__nexusHermesBridge = true;
      function post() {
        try {
          window.webkit.messageHandlers.nexusHermes.postMessage({ type: 'url', href: location.href });
        } catch (e) {}
      }
      var push = history.pushState;
      var replace = history.replaceState;
      history.pushState = function () { var r = push.apply(this, arguments); post(); return r; };
      history.replaceState = function () { var r = replace.apply(this, arguments); post(); return r; };
      window.addEventListener('popstate', post);
      window.addEventListener('hashchange', post);
      post();
    })();
    """#

    init(baseURL: URL, initialSessionID: String?, credentials: HermesWebCredentials?) {
        self.baseURL = baseURL
        self.credentials = credentials
        self.pendingSessionID = initialSessionID
        self.currentSessionID = initialSessionID

        // One persistent, isolated website data store for the Hermes full web shell so
        // cookies (hermes_session_at/rt/provider) survive app restarts.
        let defaultsKey = "nexus.hermes.webStoreID"
        let storeID: UUID
        if let raw = UserDefaults.standard.string(forKey: defaultsKey), let saved = UUID(uuidString: raw) {
            storeID = saved
        } else {
            storeID = UUID()
            UserDefaults.standard.set(storeID.uuidString, forKey: defaultsKey)
        }
        self.storeID = storeID

        let proxy = HermesWeakScriptMessageHandler(target: nil)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore(forIdentifier: storeID)
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let controller = WKUserContentController()
        controller.add(proxy, name: "nexusHermes")
        controller.addUserScript(WKUserScript(source: Self.userScriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: config)
        self.webView = webView
        self.scriptProxy = proxy
        super.init()
        proxy.target = self

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsLinkPreview = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.keyboardDismissMode = .interactive
        webView.scrollView.backgroundColor = .systemBackground
        webView.backgroundColor = .systemBackground
        webView.isOpaque = true
        webView.isInspectable = false

        let refresh = UIRefreshControl()
        refresh.tintColor = UIColor.systemTeal
        refresh.addTarget(self, action: #selector(handleRefreshControl), for: .valueChanged)
        webView.scrollView.refreshControl = refresh

        pathMonitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self else { return }
                if path.status == .satisfied, let issue = self.loadIssue, issue.kind == .network {
                    self.retry()
                }
            }
        }
        pathMonitor.start(queue: pathQueue)
    }

    // MARK: Lifecycle

    func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true
        loadEntry()
    }

    func loadEntry() {
        let url = HermesWebEndpoint.entryURL(base: baseURL, sessionID: pendingSessionID)
        load(url: url)
    }

    func load(url: URL) {
        requiresLogin = false
        loginError = nil
        loadIssue = nil
        beginLoading()
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        webView.load(request)
    }

    func reload() {
        if let current = webView.url, HermesWebEndpoint.isInternal(url: current, base: baseURL),
           !HermesWebEndpoint.loginPath(in: current, base: baseURL) {
            load(url: current)
        } else {
            loadEntry()
        }
    }

    func retry() {
        recoveryCount = 0
        cancelAutoRecovery()
        if let current = webView.url, HermesWebEndpoint.isInternal(url: current, base: baseURL),
           !HermesWebEndpoint.loginPath(in: current, base: baseURL) {
            load(url: current)
        } else {
            loadEntry()
        }
    }

    func goBack() { if webView.canGoBack { webView.goBack() } }
    func goForward() { if webView.canGoForward { webView.goForward() } }

    func openSession(_ sessionID: String?) {
        pendingSessionID = sessionID
        currentSessionID = sessionID
        loadEntry()
    }

    /// Session id from the current page URL (or the last known one) for native hand-off.
    func resolveCurrentSessionID(_ completion: @escaping (String?) -> Void) {
        webView.evaluateJavaScript("location.href") { [weak self] result, _ in
            guard let self else { DispatchQueue.main.async { completion(nil) }; return }
            let href = result as? String
            let parsed = href.flatMap { URL(string: $0) }.flatMap { HermesWebEndpoint.sessionID(from: $0) }
            let value = parsed ?? self.currentSessionID ?? self.pendingSessionID
            DispatchQueue.main.async { completion(value) }
        }
    }

    func updateCredentials(_ credentials: HermesWebCredentials) {
        self.credentials = credentials
        loginError = nil
        if requiresLogin {
            attemptAutoLogin()
        } else if loadIssue != nil {
            retry()
        } else {
            reload()
        }
    }

    func destroy() {
        pathMonitor.cancel()
        cancelLoadTimeout()
        cancelAutoRecovery()
        autoLoginTimeoutWork?.cancel()
        autoLoginTimeoutWork = nil
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "nexusHermes")
        filePanel?.cancel()
        filePanel = nil
        for dir in downloadDirs.values { try? FileManager.default.removeItem(at: dir) }
        downloadDirs.removeAll()
        downloadFiles.removeAll()
        webView.removeFromSuperview()
        scriptProxy?.target = nil
        scriptProxy = nil
    }

    // MARK: Refresh control

    @objc private func handleRefreshControl() {
        isPullRefreshing = true
        if let current = webView.url, HermesWebEndpoint.isInternal(url: current, base: baseURL),
           !HermesWebEndpoint.loginPath(in: current, base: baseURL) {
            load(url: current)
        } else {
            loadEntry()
        }
    }

    private func endPullRefresh() {
        guard isPullRefreshing else { return }
        isPullRefreshing = false
        webView.scrollView.refreshControl?.endRefreshing()
    }

    // MARK: Load state helpers

    private func beginLoading() {
        cancelLoadTimeout()
        cancelAutoRecovery()
        loadStartedAt = Date()
        loadFinishedAt = nil
        isLoading = true
        if !connection.isOnline { setConnection(.connecting) }
        let work = DispatchWorkItem { [weak self] in self?.handleLoadTimeout() }
        loadTimeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 45, execute: work)
    }

    private func finishLoading() {
        loadFinishedAt = Date()
        isLoading = false
        cancelLoadTimeout()
        endPullRefresh()
    }

    private func cancelLoadTimeout() {
        loadTimeoutWork?.cancel()
        loadTimeoutWork = nil
    }

    private func cancelAutoRecovery() {
        autoRecoveryWork?.cancel()
        autoRecoveryWork = nil
    }

    private func handleLoadTimeout() {
        guard loadFinishedAt == nil, let started = loadStartedAt,
              Date().timeIntervalSince(started) >= 40 else { return }
        loadFinishedAt = Date()
        webView.stopLoading()
        fail(HermesWebLoadIssue(kind: .other, title: "加载超时", message: "Hermes 网页版超过 45 秒仍未加载完成。", guidance: "请检查网络与 Hermes 服务后点“重试”。"))
    }

    private func setConnection(_ state: HermesWebConnectionState) {
        if connection != state { connection = state }
    }

    private func fail(_ issue: HermesWebLoadIssue) {
        loadIssue = issue
        isLoading = false
        finishLoading()
        cancelAutoRecovery()
        setConnection(.offline(issue.badge))
    }

    private func syncNavigationState() {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        if let webTitle = webView.title, !webTitle.isEmpty { title = webTitle }
        if let url = webView.url, HermesWebEndpoint.isInternal(url: url, base: baseURL) {
            let sid = HermesWebEndpoint.sessionID(from: url)
            if sid != currentSessionID { currentSessionID = sid }
        }
    }

    // MARK: Login flow

    private var basePathPrefix: String { HermesWebEndpoint.pathPrefix(of: baseURL) }

    private func jsLiteral(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: []),
              let array = String(data: data, encoding: .utf8), array.count >= 2 else {
            return "\"\""
        }
        return String(array.dropFirst().dropLast())
    }

    private func handleLoginPage() {
        requiresLogin = true
        setConnection(.online)
        if let creds = credentials, creds.hasDashboardLogin {
            attemptAutoLogin()
        } else {
            isAutoLoggingIn = false
            loginError = nil
        }
    }

    func attemptAutoLogin() {
        guard !isAutoLoggingIn else { return }
        guard let creds = credentials, creds.hasDashboardLogin else {
            requiresLogin = true
            return
        }
        isAutoLoggingIn = true
        loginError = nil
        autoLoginTimeoutWork?.cancel()
        let timeoutWork = DispatchWorkItem { [weak self] in
            guard let self, self.requiresLogin, self.isAutoLoggingIn else { return }
            self.isAutoLoggingIn = false
            self.loginError = "自动登录超时，请检查网页账号密码与入口地址"
        }
        autoLoginTimeoutWork = timeoutWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: timeoutWork)

        let prefix = basePathPrefix
        let body: [String: Any] = [
            "username": creds.username,
            "password": creds.password,
            "provider": "basic",
        ]
        let bodyString: String
        if let data = try? JSONSerialization.data(withJSONObject: body, options: []),
           let text = String(data: data, encoding: .utf8) {
            bodyString = text
        } else {
            bodyString = "{}"
        }
        let targetURL = HermesWebEndpoint.entryURL(base: baseURL, sessionID: pendingSessionID)
        let target = targetURL.absoluteString
        var authHeader = ""
        if creds.hasBasicAuth, let raw = "\(creds.basicUsername):\(creds.basicPassword)".data(using: .utf8) {
            authHeader = "Basic " + raw.base64EncodedString()
        }
        let script = """
        const base = (window.location.origin || '') + (prefix || '');
        const headers = { 'Content-Type': 'application/json' };
        if (auth) headers['Authorization'] = auth;
        let status = 0;
        try {
            const r = await fetch(base + '/auth/password-login', {
                method: 'POST',
                credentials: 'include',
                headers: headers,
                body: payload
            });
            status = r.status;
            await r.text();
        } catch (e) {
            return '0|' + (e && e.message ? e.message : String(e));
        }
        if (status >= 200 && status < 400) {
            try { window.location.replace(targetUrl); } catch (e) {}
            return status + '|ok';
        }
        return status + '|fail';
        """
        webView.callAsyncJavaScript(script, arguments: ["prefix": prefix, "payload": bodyString, "auth": authHeader, "targetUrl": target], in: nil, in: .page) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.autoLoginTimeoutWork?.cancel()
                self.autoLoginTimeoutWork = nil
                self.isAutoLoggingIn = false
                switch result {
                case .failure(let error):
                    self.loginError = "自动登录失败：\(error.localizedDescription)"
                    self.requiresLogin = true
                    self.setConnection(.online)
                case .success(let value):
                    let text = (value as? String) ?? ""
                    let status = Int(text.split(separator: "|", maxSplits: 1).first.map(String.init) ?? "") ?? 0
                    if status >= 200 && status < 400 {
                        self.loginError = nil
                        self.requiresLogin = false
                        // JS navigated via window.location.replace; as a fallback, load the
                        // entry once more natively if navigation did not change the URL.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                            guard let self else { return }
                            let stillOnLogin = self.webView.url.map { HermesWebEndpoint.loginPath(in: $0, base: self.baseURL) } ?? true
                            if stillOnLogin || !self.hasLoadedContent { self.loadEntry() }
                        }
                    } else if status == 401 {
                        self.loginError = "网页登录失败：用户名或密码不正确（或入口认证未通过）"
                        self.requiresLogin = true
                        self.setConnection(.online)
                    } else {
                        self.loginError = "网页登录失败（HTTP \(status)）"
                        self.requiresLogin = true
                        self.setConnection(.online)
                    }
                }
            }
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "nexusHermes",
              let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }
        if type == "url", let href = body["href"] as? String, let url = URL(string: href) {
            if HermesWebEndpoint.isInternal(url: url, base: baseURL) {
                let sid = HermesWebEndpoint.sessionID(from: url)
                if sid != currentSessionID { currentSessionID = sid }
            }
        }
    }

    // MARK: Download helpers

    private func makeTempDirectory(prefix: String) -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

// MARK: - WKNavigationDelegate

extension HermesWebSession: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""

        if navigationAction.targetFrame == nil {
            decisionHandler(.cancel)
            handleNewWindow(url)
            return
        }
        guard navigationAction.targetFrame?.isMainFrame == true else {
            decisionHandler(.allow)
            return
        }

        if scheme == "about" || scheme == "blob" || scheme == "data" {
            decisionHandler(.allow)
            return
        }
        if scheme == "http" || scheme == "https" {
            if HermesWebEndpoint.isInternal(url: url, base: baseURL) {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
                DSHUI.openExternal(url)
            }
            return
        }
        decisionHandler(.cancel)
        if scheme == "nexus" || scheme == "nexus-hermes" {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        } else {
            DSHUI.openExternal(url)
        }
    }

    private func handleNewWindow(_ url: URL) {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "about" { return }
        if scheme == "blob" || scheme == "data" {
            webView.load(URLRequest(url: url))
            return
        }
        if scheme == "http" || scheme == "https" {
            if HermesWebEndpoint.isInternal(url: url, base: baseURL) {
                webView.load(URLRequest(url: url))
            } else {
                DSHUI.openExternal(url)
            }
            return
        }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard navigationResponse.isForMainFrame else {
            decisionHandler(.allow)
            return
        }
        if let http = navigationResponse.response as? HTTPURLResponse {
            if http.statusCode == 401 || http.statusCode == 403 {
                decisionHandler(.cancel)
                requiresLogin = true
                fail(HermesWebLoadError.http(status: http.statusCode, base: baseURL))
                return
            }
            if http.statusCode >= 400, let url = navigationResponse.response.url,
               HermesWebEndpoint.isInternal(url: url, base: baseURL) {
                decisionHandler(.cancel)
                fail(HermesWebLoadError.http(status: http.statusCode, base: baseURL))
                return
            }
        }
        if !navigationResponse.canShowMIMEType {
            decisionHandler(.download)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if loadStartedAt == nil || loadFinishedAt != nil {
            beginLoading()
        }
        loadIssue = nil
        if !connection.isOnline { setConnection(.connecting) }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        syncNavigationState()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishLoading()
        syncNavigationState()
        guard let url = webView.url, HermesWebEndpoint.isInternal(url: url, base: baseURL) else { return }
        if HermesWebEndpoint.loginPath(in: url, base: baseURL) {
            handleLoginPage()
            return
        }
        requiresLogin = false
        loginError = nil
        isAutoLoggingIn = false
        autoLoginTimeoutWork?.cancel()
        autoLoginTimeoutWork = nil
        recoveryCount = 0
        loadIssue = nil
        hasLoadedContent = true
        setConnection(.online)
        let sid = HermesWebEndpoint.sessionID(from: url)
        if sid != currentSessionID { currentSessionID = sid }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleFailure(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleFailure(error)
    }

    private func handleFailure(_ error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        if ns.domain == "WebKitErrorDomain" && (ns.code == 102 || ns.code == 101) { return }
        if ns.domain == NSURLErrorDomain && (ns.code == NSURLErrorUserAuthenticationRequired || ns.code == NSURLErrorUserCancelledAuthentication) {
            requiresLogin = true
            fail(HermesWebLoadIssue(kind: .auth, title: "需要入口认证", message: "Hermes 网页入口要求 Basic Auth 认证。", guidance: "点“登录”填写入口用户名与密码；保存后会持久化到 Keychain，之后自动带入。"))
            return
        }
        if pendingAuthFailure {
            pendingAuthFailure = false
            requiresLogin = true
            fail(HermesWebLoadIssue(kind: .auth, title: "需要入口认证", message: "Hermes 网页入口要求 Basic Auth 认证。", guidance: "点“登录”填写入口用户名与密码；保存后会持久化到 Keychain，之后自动带入。"))
            return
        }
        fail(HermesWebLoadError.issue(for: error))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finishLoading()
        syncNavigationState()
        recoveryCount += 1
        if recoveryCount <= 1 {
            loadIssue = nil
            setConnection(.reconnecting)
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if let current = self.webView.url, HermesWebEndpoint.isInternal(url: current, base: self.baseURL) {
                    self.load(url: current)
                } else {
                    self.loadEntry()
                }
            }
            autoRecoveryWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
            return
        }
        fail(HermesWebLoadIssue(kind: .webContent, title: "网页内容已停止运行", message: "页面内容进程被系统终止，自动恢复未成功。", guidance: "点“重试”重新加载；如果反复出现，请关闭其他占用内存的应用后再试。"))
    }

    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let method = challenge.protectionSpace.authenticationMethod
        let host = challenge.protectionSpace.host.lowercased()
        if method == NSURLAuthenticationMethodHTTPBasic || method == NSURLAuthenticationMethodDefault || method == NSURLAuthenticationMethodHTTPDigest {
            if let creds = credentials, creds.hasBasicAuth, host == (baseURL.host?.lowercased() ?? "") {
                let credential = URLCredential(user: creds.basicUsername, password: creds.basicPassword, persistence: .forSession)
                completionHandler(.useCredential, credential)
            } else {
                pendingAuthFailure = true
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }

    // MARK: Downloads

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
        downloadDirs[ObjectIdentifier(download)] = makeTempDirectory(prefix: "hermes-download")
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
        downloadDirs[ObjectIdentifier(download)] = makeTempDirectory(prefix: "hermes-download")
    }
}

// MARK: - WKDownloadDelegate

extension HermesWebSession: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let key = ObjectIdentifier(download)
        let dir = downloadDirs[key] ?? makeTempDirectory(prefix: "hermes-download")
        let name = DSHSanitize.filename(suggestedFilename)
        let destination = dir.appendingPathComponent(name)
        downloadDirs[key] = dir
        downloadFiles[key] = destination
        completionHandler(destination)
    }

    func downloadDidFinish(_ download: WKDownload) {
        let key = ObjectIdentifier(download)
        guard let file = downloadFiles.removeValue(forKey: key) else { return }
        let dir = downloadDirs.removeValue(forKey: key)
        guard let top = DSHUI.topViewController(), !(top is UIAlertController) else {
            if let dir { try? FileManager.default.removeItem(at: dir) }
            return
        }
        let activity = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = top.view
        activity.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
        activity.completionWithItemsHandler = { _, _, _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                if let dir { try? FileManager.default.removeItem(at: dir) }
            }
        }
        top.present(activity, animated: true)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let key = ObjectIdentifier(download)
        if let dir = downloadDirs.removeValue(forKey: key) { try? FileManager.default.removeItem(at: dir) }
        downloadFiles.removeValue(forKey: key)
        let alert = UIAlertController(title: "下载失败", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        DSHUI.present(alert)
    }

    func download(_ download: WKDownload, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        completionHandler(.performDefaultHandling, nil)
    }
}

// MARK: - WKUIDelegate

extension HermesWebSession: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            handleNewWindow(url)
        }
        return nil
    }

    @available(iOS 18.4, *)
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        guard let url = frame.request.url, HermesWebEndpoint.isInternal(url: url, base: baseURL) else {
            completionHandler(nil)
            return
        }
        filePanel?.cancel()
        let panel = DSHFilePanel()
        filePanel = panel
        panel.present(allowsMultipleSelection: parameters.allowsMultipleSelection,
                      allowsDirectories: parameters.allowsDirectories) { [weak self] urls in
            self?.filePanel = nil
            completionHandler(urls)
        }
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        let sameHost = origin.host.lowercased() == (baseURL.host?.lowercased() ?? "")
        let schemeOK = origin.protocol.lowercased() == (baseURL.scheme?.lowercased() ?? "")
        decisionHandler(sameHost && schemeOK ? .grant : .deny)
    }

    func webView(_ webView: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: webView.title ?? "Hermes", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
        guard let top = DSHUI.topViewController(), !(top is UIAlertController) else {
            completionHandler()
            return
        }
        top.present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: webView.title ?? "Hermes", message: message, preferredStyle: .alert)
        var completed = false
        let finish: (Bool) -> Void = { value in
            if !completed { completed = true; completionHandler(value) }
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in finish(false) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in finish(true) })
        guard let top = DSHUI.topViewController(), !(top is UIAlertController) else {
            finish(false)
            return
        }
        top.present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let alert = UIAlertController(title: webView.title ?? "Hermes", message: prompt, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = defaultText
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
        }
        var completed = false
        let finish: (String?) -> Void = { value in
            if !completed { completed = true; completionHandler(value) }
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in finish(nil) })
        alert.addAction(UIAlertAction(title: "确定", style: .default) { [weak alert] _ in finish(alert?.textFields?.first?.text ?? "") })
        guard let top = DSHUI.topViewController(), !(top is UIAlertController) else {
            finish(nil)
            return
        }
        top.present(alert, animated: true)
    }
}
#endif
