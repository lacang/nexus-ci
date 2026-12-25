#if os(iOS)
import Foundation
import Combine
import WebKit
import UIKit
import SafariServices
import AVFoundation
import UniformTypeIdentifiers
import Network

// MARK: - Load issues

struct DSHLoadIssue: Equatable {
    enum Kind: Equatable {
        case tls
        case network
        case http(Int)
        case webContent
        case other
    }

    let kind: Kind
    let title: String
    let message: String
    let guidance: String

    var badge: String {
        switch kind {
        case .tls: return "证书不受信任"
        case .network: return "无法连接"
        case .http(let status):
            if status == 401 || status == 403 { return "需要重新配对" }
            if (500...599).contains(status) { return "服务不可用" }
            return "无法加载"
        case .webContent: return "页面已停止"
        case .other: return "加载失败"
        }
    }
}

enum DSHLoadError {
    private static let tlsCodes: Set<Int> = [
        NSURLErrorSecureConnectionFailed,
        NSURLErrorServerCertificateHasBadDate,
        NSURLErrorServerCertificateUntrusted,
        NSURLErrorServerCertificateHasUnknownRoot,
        NSURLErrorServerCertificateNotYetValid,
        NSURLErrorClientCertificateRejected,
        NSURLErrorClientCertificateRequired,
    ]

    private static let networkCodes: Set<Int> = [
        NSURLErrorCannotFindHost,
        NSURLErrorCannotConnectToHost,
        NSURLErrorDNSLookupFailed,
        NSURLErrorNotConnectedToInternet,
        NSURLErrorTimedOut,
        NSURLErrorNetworkConnectionLost,
        NSURLErrorResourceUnavailable,
        NSURLErrorInternationalRoamingOff,
        NSURLErrorCallIsActive,
        NSURLErrorDataNotAllowed,
    ]

    static let tlsGuidance = "Nexus 不会跳过或绕过证书校验。公网证书（Tailscale Funnel、Cloudflare、cpolar、自建公网反代等）应自动受信任；局域网自签 CA 请在电脑端导出 CA 证书，经 Safari/文件安装到 iPhone，再到「设置 → 通用 → 关于本机 → 证书信任设置」开启完全信任后重试。"

    static let networkGuidance = "请确认实例地址无误、电脑端 DSH 正在运行、手机网络（或 Tailscale/VPN）可达该地址。切换网络后点“重试”即可。"

    static func issue(for error: Error) -> DSHLoadIssue {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            if tlsCodes.contains(ns.code) {
                return DSHLoadIssue(kind: .tls, title: "无法建立受信任的 HTTPS 连接", message: "服务器证书不受信任、已过期或与地址不匹配。", guidance: tlsGuidance)
            }
            if ns.code == NSURLErrorAppTransportSecurityRequiresSecureConnection {
                return DSHLoadIssue(kind: .tls, title: "只允许 HTTPS 连接", message: "系统拒绝了非 HTTPS 请求。", guidance: "请使用 https:// 开头的实例地址。")
            }
            if networkCodes.contains(ns.code) {
                return DSHLoadIssue(kind: .network, title: "无法连接到 DSH 实例", message: ns.code == NSURLErrorTimedOut ? "连接超时。" : "请检查网络、电脑端 DSH 与实例地址。", guidance: networkGuidance)
            }
        }
        return DSHLoadIssue(kind: .other, title: "无法加载此页面", message: "DSH 页面没有加载完成。", guidance: "点“重试”会重新加载一次；如果问题持续存在，请检查电脑端 DSH 与网关状态。")
    }

    static func http(status: Int, url: URL?, origin: DSHOrigin) -> DSHLoadIssue {
        let path = url?.path ?? ""
        if status == 404 && path.hasPrefix("/mobile-access/pair") {
            return DSHLoadIssue(kind: .http(status), title: "配对窗口未打开", message: "电脑端 DSH 的配对窗口已关闭或不存在。", guidance: "请在电脑端 DSH「移动访问」中点击生成配对二维码（窗口保持打开），然后点“重试”。")
        }
        if status == 401 || status == 403 {
            return DSHLoadIssue(kind: .http(status), title: "配对已失效或没有权限", message: "需要重新配对，或当前设备没有访问权限。", guidance: "请点“重新配对”：在电脑端 DSH「移动访问」打开配对窗口，用 Nexus 扫描二维码，或在实例的配对页面输入新的 43 位配对码。")
        }
        if status == 409 {
            return DSHLoadIssue(kind: .http(status), title: "设备数量已达上限", message: "这台电脑上已配对的设备数量已达上限。", guidance: "请在电脑端 DSH「移动访问」的设备列表中撤销一台旧设备后重试。")
        }
        if status == 429 {
            return DSHLoadIssue(kind: .http(status), title: "配对尝试过于频繁", message: "请稍等片刻再重试。", guidance: "请等待约 1 分钟后重试。")
        }
        if (500...599).contains(status) {
            return DSHLoadIssue(kind: .http(status), title: "DSH 暂时不可用", message: "电脑端 DSH 或网关暂时没有响应。", guidance: "请检查电脑端 DSH、dsh-mobile 网关与反向代理（或 Tailscale Funnel）状态后重试。")
        }
        return DSHLoadIssue(kind: .http(status), title: "无法加载此 DSH 页面", message: "DSH 网关未能完成这次请求。", guidance: "请检查电脑端 DSH 与网关状态后重试。")
    }
}

// MARK: - UI helpers

@MainActor
enum DSHUI {
    private static var activeWindow: UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return active?.windows.first(where: { $0.isKeyWindow }) ?? active?.windows.first
    }

    static func topViewController(from root: UIViewController? = nil) -> UIViewController? {
        guard let root = root ?? activeWindow?.rootViewController else { return nil }
        if let presented = root.presentedViewController {
            return topViewController(from: presented)
        }
        if let tab = root as? UITabBarController, let selected = tab.selectedViewController {
            return topViewController(from: selected)
        }
        if let nav = root as? UINavigationController, let visible = nav.visibleViewController {
            return topViewController(from: visible)
        }
        return root
    }

    static func present(_ controller: UIViewController, animated: Bool = true, completion: (() -> Void)? = nil) {
        guard let top = topViewController(), !(top is UIAlertController) else {
            completion?()
            return
        }
        top.present(controller, animated: animated, completion: completion)
    }

    static func openExternal(_ url: URL) {
        guard url.user == nil, url.password == nil else { return }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "http" || scheme == "https" {
            // External links leave the shell and open in the system browser (Safari),
            // never in an embedded controller.
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        } else {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
    }

    static func rotate(_ orientations: UIInterfaceOrientationMask) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations)) { _ in }
        scene.windows.forEach { $0.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
    }

    static var isLandscape: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let orientation = scene?.interfaceOrientation else { return false }
        return orientation.isLandscape
    }

    static func toggleLandscape() {
        rotate(isLandscape ? .portrait : .landscapeRight)
    }
}

// MARK: - Injected page script

enum DSHClientScript {
    /// Runs before page scripts. It:
    /// 1. sets the layout viewport: desktop 1280px (default, stock desktop layout) or
    ///    fit-screen (`width=device-width`) selectable from the console menu;
    /// 2. installs native share + clipboard fallbacks that talk to `dshNative`.
    static func source(mode: DSHViewportMode = .desktop) -> String { #"""
    (function () {
      if (window.__nexusDSHShim) return;
      window.__nexusDSHShim = true;

      // 1. Desktop viewport. The gateway's stock entry (/?frontend=stock) is the desktop
      //    frontend; forcing a >768px layout viewport keeps dsh-mobile's phone-only
      //    adaptation (scoped to max-width:768px) off while the stock desktop layout runs.
      //    Keep the gateway's own pairing/login/renew pages on their mobile viewport.
      if (location.pathname.indexOf('/mobile-access/') !== 0) {
      var DESKTOP_WIDTH = 1280;
      window.__nexusDSHViewportMode = '\#(mode.rawValue)';
      function viewportContent() {
        if (window.__nexusDSHViewportMode === 'fit') {
          return 'width=device-width, initial-scale=1, minimum-scale=1, maximum-scale=5, user-scalable=yes, viewport-fit=cover';
        }
        return 'width=' + DESKTOP_WIDTH + ', minimum-scale=0.2, maximum-scale=5, user-scalable=yes, viewport-fit=cover';
      }
      function fixViewport() {
        if (document.documentElement.dataset.nexusDsh === 'true' || window.__NEXUS_DSH_INSTALLED__) return;
        var content = viewportContent();
        var metas = document.querySelectorAll('meta[name="viewport"]');
        if (!metas.length) {
          if (document.head) {
            var m = document.createElement('meta');
            m.name = 'viewport';
            m.content = content;
            m.setAttribute('data-nexus-desktop', '1');
            document.head.appendChild(m);
          }
          return;
        }
        for (var i = 0; i < metas.length; i++) {
          var meta = metas[i];
          meta.setAttribute('content', content);
          meta.setAttribute('data-nexus-desktop', '1');
        }
      }
      window.__nexusDSHSetViewportMode = function (nextMode) {
        window.__nexusDSHViewportMode = nextMode === 'fit' ? 'fit' : 'desktop';
        fixViewport();
        return window.__nexusDSHViewportMode;
      };
      function watchViewport() {
        fixViewport();
        try {
          new MutationObserver(function (records) {
            for (var i = 0; i < records.length; i++) {
              var added = records[i].addedNodes;
              for (var j = 0; j < added.length; j++) {
                var n = added[j];
                if (n.nodeType !== 1) continue;
                if (n.tagName === 'META' || (n.querySelector && n.querySelector('meta[name="viewport"]'))) {
                  fixViewport();
                  return;
                }
              }
            }
          }).observe(document, { childList: true, subtree: true });
        } catch (e) {}
      }
      if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', watchViewport);
        fixViewport();
      } else {
        watchViewport();
      }
      }

      // 2. Native bridge for clipboard + Web Share.
      var pending = {};
      var seq = 0;
      window.__dshNativeResolve = function (payload) {
        try {
          var p = typeof payload === 'string' ? JSON.parse(payload) : payload;
          var entry = pending[p.id];
          if (!entry) return;
          delete pending[p.id];
          if (p.ok) entry.resolve(p.value !== undefined ? p.value : true);
          else entry.reject(new Error(p.error || 'native_error'));
        } catch (e) {}
      };
      function call(action, payload) {
        return new Promise(function (resolve, reject) {
          if (!window.webkit || !window.webkit.messageHandlers || !window.webkit.messageHandlers.dshNative) {
            reject(new Error('native_unavailable'));
            return;
          }
          var id = 'r' + (++seq);
          pending[id] = { resolve: resolve, reject: reject };
          setTimeout(function () {
            if (pending[id]) { delete pending[id]; reject(new Error('native_timeout')); }
          }, 45000);
          try {
            payload = payload || {};
            payload.action = action;
            payload.reqId = id;
            window.webkit.messageHandlers.dshNative.postMessage(payload);
          } catch (e) { delete pending[id]; reject(e); }
        });
      }
      function readBlob(file) {
        return new Promise(function (resolve, reject) {
          var reader = new FileReader();
          reader.onload = function () { resolve(String(reader.result).split(',')[1] || ''); };
          reader.onerror = function () { reject(reader.error || new Error('read_failed')); };
          reader.readAsDataURL(file);
        });
      }
      try {
        var clipboard = navigator.clipboard;
        if (!clipboard || typeof clipboard.writeText !== 'function') {
          var shim = {
            writeText: function (text) { return call('copy', { text: String(text) }).then(function () { return undefined; }); },
            readText: function () { return call('readClipboard', {}); }
          };
          Object.defineProperty(navigator, 'clipboard', { value: shim, configurable: true });
        } else {
          var originalWrite = clipboard.writeText.bind(clipboard);
          clipboard.writeText = function (text) {
            return originalWrite(text).catch(function () { return call('copy', { text: String(text) }).then(function () { return undefined; }); });
          };
          var originalRead = typeof clipboard.readText === 'function' ? clipboard.readText.bind(clipboard) : null;
          clipboard.readText = function () {
            if (originalRead) return originalRead().catch(function () { return call('readClipboard', {}); });
            return call('readClipboard', {});
          };
        }
      } catch (e) {}
      try {
        navigator.share = function (data) {
          data = data || {};
          var files = data.files ? Array.prototype.slice.call(data.files) : [];
          return Promise.all(files.map(function (file) {
            return readBlob(file).then(function (b64) {
              return { name: file.name || 'file', mime: file.type || 'application/octet-stream', base64: b64 };
            });
          })).then(function (encoded) {
            return call('share', {
              title: data.title ? String(data.title) : '',
              text: data.text ? String(data.text) : '',
              url: data.url ? String(data.url) : '',
              files: encoded
            });
          }).then(function () { return undefined; });
        };
        navigator.canShare = function (data) {
          if (!data) return false;
          if (data.files && data.files.length) return true;
          return !!(data.text || data.url || data.title);
        };
      } catch (e) {}
    })();
    """# }
}

// MARK: - Weak script handler proxy

@MainActor
private final class DSHWeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: DSHWebSession?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

// MARK: - Web session

@MainActor
final class DSHWebSession: NSObject, ObservableObject {
    let instanceID: UUID
    let origin: DSHOrigin
    let webView: WKWebView
    private let store: DSHInstanceStore
    private let storeID: UUID

    @Published private(set) var connection: DSHConnectionState = .idle
    @Published private(set) var loadIssue: DSHLoadIssue?
    @Published private(set) var title: String = ""
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var currentSessionID: String?

    @Published private(set) var pluginMetadata: DSHPluginMetadata?
    private var pendingOpenSessionID: String?
    private var isPullRefreshing = false
    private let pathMonitor = NWPathMonitor()
    private let pathQueue = DispatchQueue(label: "com.tianshu.nexus.dsh.web.path")

    private var hasStarted = false
    private var scriptProxy: DSHWeakScriptMessageHandler?
    private var loadStartedAt: Date?
    private var loadFinishedAt: Date?
    private var loadTimeoutWork: DispatchWorkItem?
    private var autoRecoveryWork: DispatchWorkItem?
    private var recovery = DSHContentProcessRecovery()
    private var sawUnauthorized = false
    private var viewportMode: DSHViewportMode
    private var inspectionGeneration = 0
    private var filePanel: DSHFilePanel?
    private var saveManager = DSHSaveManager()
    private var pendingRequestIDs: Set<String> = []
    private var exportContexts: [ObjectIdentifier: DSHExportContext] = [:]
    private var exportBySaveID: [String: ObjectIdentifier] = [:]

    private final class DSHExportContext {
        let requestId: String
        let saveID: String
        let fileURL: URL
        let picker: UIDocumentPickerViewController

        init(requestId: String, saveID: String, fileURL: URL, picker: UIDocumentPickerViewController) {
            self.requestId = requestId
            self.saveID = saveID
            self.fileURL = fileURL
            self.picker = picker
        }
    }
    private var downloadDirs: [ObjectIdentifier: URL] = [:]
    private var downloadFiles: [ObjectIdentifier: URL] = [:]
    private var incomingDir: URL?

    private static let desktopUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    var stockEntryURL: URL? {
        URL(string: "\(origin.serialized)/?frontend=stock")
    }

    var isDirectWebEntry: Bool {
        origin.scheme == "http" || !origin.pathPrefix.isEmpty
    }

    var pairPageURL: URL? {
        URL(string: "\(origin.serialized)/mobile-access/pair")
    }

    init?(instance: DSHInstance, store: DSHInstanceStore, viewportMode: DSHViewportMode = .desktop) {
        guard let origin = DSHOrigin(input: instance.origin) ?? DSHOrigin(webURLInput: instance.origin) else { return nil }
        let proxy = DSHWeakScriptMessageHandler()
        let config = WKWebViewConfiguration()
        // Minimum deployment target is iOS 17.0: isolated per-instance data store only.
        config.websiteDataStore = WKWebsiteDataStore(forIdentifier: instance.storeID)
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let controller = WKUserContentController()
        controller.add(proxy, name: DSHBridge.legacyHandlerName)
        controller.add(proxy, name: DSHBridge.handlerName)
        controller.addUserScript(WKUserScript(source: DSHBridge.preludeScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: DSHClientScript.source(mode: viewportMode), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: config)
        self.instanceID = instance.id
        self.storeID = instance.storeID
        self.origin = origin
        self.store = store
        self.webView = webView
        self.scriptProxy = proxy
        self.viewportMode = viewportMode
        super.init()

        proxy.target = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.customUserAgent = DSHBridge.userAgent(base: Self.desktopUserAgent)
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsLinkPreview = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.keyboardDismissMode = .interactive
        webView.scrollView.backgroundColor = .systemBackground
        webView.backgroundColor = .systemBackground
        webView.isOpaque = true
        webView.isInspectable = false
        if let cached = store.cachedMetadata(for: instance.id) {
            pluginMetadata = cached
        }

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

    // MARK: Pull to refresh

    @objc private func handleRefreshControl() {
        isPullRefreshing = true
        reload()
    }

    private func endPullRefresh() {
        guard isPullRefreshing else { return }
        isPullRefreshing = false
        webView.scrollView.refreshControl?.endRefreshing()
    }

    // MARK: Viewport

    /// Switches between desktop-1280 and fit-screen without reloading the page.
    func applyViewportMode(_ mode: DSHViewportMode) {
        viewportMode = mode
        let js = "window.__nexusDSHSetViewportMode && window.__nexusDSHSetViewportMode('\(mode.rawValue)');"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    // MARK: Load deadline / recovery helpers

    private func beginLoading() {
        cancelLoadTimeout()
        cancelAutoRecovery()
        inspectionGeneration += 1
        loadStartedAt = Date()
        loadFinishedAt = nil
        sawUnauthorized = false
        let work = DispatchWorkItem { [weak self] in self?.handleLoadTimeout() }
        loadTimeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + DSHLoadTimeoutPolicy.timeout, execute: work)
    }

    private func finishLoading() {
        loadFinishedAt = Date()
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
        guard DSHLoadTimeoutPolicy.timedOut(startedAt: loadStartedAt, finishedAt: loadFinishedAt, now: Date()) else { return }
        loadFinishedAt = Date()
        webView.stopLoading()
        fail(DSHLoadIssue(
            kind: .other,
            title: "加载超时",
            message: "DSH 页面超过 \(Int(DSHLoadTimeoutPolicy.timeout)) 秒仍未加载完成。",
            guidance: "请确认电脑端 DSH 与网关在线、手机网络（或 Tailscale/VPN）可达该地址；点“重试”会重新加载。"
        ))
    }

    // MARK: Loading

    func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true
        loadInitial()
    }

    /// First load: pending pair credential → pair page; unpaired → pair page; paired → stock desktop entry.
    private func initialURL() -> URL? {
        if let pending = store.pairURL(for: instanceID) {
            return pending
        }
        if store.instance(id: instanceID)?.needsPairing ?? true {
            return pairPageURL
        }
        return stockEntryURL
    }

    func loadInitial() {
        guard let url = initialURL() else { return }
        load(url: url)
    }

    func load(url: URL) {
        loadIssue = nil
        beginLoading()
        webView.load(URLRequest(url: url))
    }

    func reload() {
        if connection.isOnline, let current = webView.url, origin.admits(current) {
            loadIssue = nil
            beginLoading()
            webView.reload()
        } else {
            loadInitial()
        }
    }

    func retry() {
        recovery = DSHContentProcessRecovery()
        cancelAutoRecovery()
        if let current = webView.url, origin.admits(current) {
            load(url: current)
        } else {
            loadInitial()
        }
    }

    func openPairPage() {
        guard let pairPageURL else { return }
        load(url: pairPageURL)
    }

    /// Drops an expired/consumed pairing token and opens the empty pairing form.
    func clearPendingPairingAndOpenPairPage() {
        store.markPairingConsumed(id: instanceID)
        openPairPage()
    }

    func goBack() {
        if webView.canGoBack { webView.goBack() }
    }

    func goForward() {
        if webView.canGoForward { webView.goForward() }
    }

    // MARK: Session deep link / native hand-off

    /// Ask the DSH web UI to open a specific session once its DOM is ready.
    func openSession(_ sessionID: String) {
        guard !sessionID.isEmpty else { return }
        pendingOpenSessionID = sessionID
        currentSessionID = sessionID
        if connection.isOnline {
            attemptOpenPendingSession()
        }
    }

    private func attemptOpenPendingSession() {
        guard let sessionID = pendingOpenSessionID, !sessionID.isEmpty else { return }
        pendingOpenSessionID = nil
        guard let literal = DSHBridge.jsStringLiteral(sessionID) else { return }
        let script = """
        (function () {
          var id = \(literal);
          var tries = 0;
          var timer = setInterval(function () {
            tries += 1;
            var el = document.querySelector('[data-row-key="session:' + id + '"]');
            if (!el && window.CSS && CSS.escape) {
              el = document.querySelector('[data-row-key="session:' + CSS.escape(id) + '"]');
            }
            if (el) {
              clearInterval(timer);
              el.click();
            } else if (tries > 60) {
              clearInterval(timer);
            }
          }, 250);
        })();
        """
        webView.evaluateJavaScript(script, completionHandler: nil)
        let read = """
        (function () {
          var raw = null;
          try { raw = localStorage.getItem('dsh.sessions.current'); } catch (e) {}
          return raw || '';
        })();
        """
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.webView.evaluateJavaScript(read) { result, _ in
                if let text = result as? String, !text.isEmpty {
                    let regex = try? NSRegularExpression(pattern: #""sessionId"\s*:\s*"([^"]+)""#)
                    if let match = regex?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                       let range = Range(match.range(at: 1), in: text) {
                        let value = String(text[range])
                        DispatchQueue.main.async { self?.currentSessionID = value }
                    }
                }
            }
        }
    }

    /// Read the active DSH session id from page storage for the "切回原生" hand-off.
    func resolveCurrentSessionID(_ completion: @escaping (String?) -> Void) {
        let pending = pendingOpenSessionID ?? currentSessionID
        let script = """
        (function () {
          var raw = null;
          try { raw = localStorage.getItem('dsh.sessions.current'); } catch (e) {}
          return raw || '';
        })();
        """
        webView.evaluateJavaScript(script) { [weak self] result, _ in
            var found: String?
            if let text = result as? String, !text.isEmpty {
                let regex = try? NSRegularExpression(pattern: #""sessionId"\s*:\s*"([^"]+)""#)
                if let match = regex?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                   let range = Range(match.range(at: 1), in: text) {
                    found = String(text[range])
                }
            }
            let value = found ?? pending
            DispatchQueue.main.async { completion(value) }
        }
    }

    private func isBareEntryURL(_ url: URL) -> Bool {
        guard url.query == nil else { return false }
        let path = url.path
        if origin.pathPrefix.isEmpty { return path == "/" }
        return path == origin.pathPrefix || path == origin.pathPrefix + "/"
    }

    func destroy() {
        pathMonitor.cancel()
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: DSHBridge.legacyHandlerName)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: DSHBridge.handlerName)
        for context in Array(exportContexts.values) {
            context.picker.dismiss(animated: false)
            saveManager.removeExport(at: context.fileURL)
        }
        exportContexts.removeAll()
        exportBySaveID.removeAll()
        saveManager.cleanupAll()
        webView.removeFromSuperview()
        scriptProxy?.target = nil
        scriptProxy = nil
    }

    // MARK: State

    private func setConnection(_ state: DSHConnectionState) {
        if connection != state { connection = state }
        store.report(state: state, for: instanceID)
    }

    private func fail(_ issue: DSHLoadIssue) {
        loadIssue = issue
        finishLoading()
        cancelAutoRecovery()
        setConnection(.offline(issue.badge))
    }

    private func repairIssue() -> DSHLoadIssue {
        DSHLoadIssue(
            kind: .webContent,
            title: "需要重新配对",
            message: "DSH 登录已失效或配对尚未完成。",
            guidance: "请点“重新配对”：在电脑端 DSH「移动访问」重新生成配对二维码，再扫码或粘贴新的配对链接。"
        )
    }

    private func syncNavigationState() {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        if let webTitle = webView.title, !webTitle.isEmpty { title = webTitle }
    }

    private func isMainFrameAllowed(_ origin: WKSecurityOrigin) -> Bool {
        self.origin.admits(scheme: origin.protocol, host: origin.host, port: origin.port)
    }

    // MARK: Native bridge

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == DSHBridge.handlerName {
            handleNexusDshMessage(message)
        } else if message.name == DSHBridge.legacyHandlerName {
            handleLegacyDshNativeMessage(message)
        }
    }

    private func handleLegacyDshNativeMessage(_ message: WKScriptMessage) {
        let frame = message.frameInfo
        guard frame.isMainFrame, isMainFrameAllowed(frame.securityOrigin) else { return }
        guard let body = message.body as? [String: Any],
              let action = body["action"] as? String,
              let reqId = body["reqId"] as? String else { return }

        switch action {
        case "copy":
            let text = (body["text"] as? String) ?? ""
            UIPasteboard.general.string = text
            respond(reqId, value: "ok")
        case "readClipboard":
            respond(reqId, value: UIPasteboard.general.string ?? "")
        case "share":
            handleShare(body, reqId: reqId)
        default:
            respond(reqId, ok: false, error: "unsupported_action")
        }
    }

    // MARK: nexusDsh plugin bridge (dsh-mobile-nexus v0.1.0)

    private func handleNexusDshMessage(_ message: WKScriptMessage) {
        let frame = message.frameInfo
        guard frame.isMainFrame, isMainFrameAllowed(frame.securityOrigin) else { return }
        guard let body = message.body as? [String: Any] else { return }
        let requestIdHint = body["requestId"] as? String
        guard DSHBridge.messageByteSize(body) <= DSHBridge.maxMessageBytes else {
            if let requestIdHint { replyBridge(requestIdHint, ok: false, code: "bad_message", message: "消息过大") }
            return
        }
        switch DSHBridge.parse(body) {
        case .event(let name, let requestId, _):
            if name == "request.cancel", let requestId { cancelBridgeRequest(requestId) }
            if name == "metadata" {
                if let metadata = DSHPluginMetadata.parse(capabilities: body["capabilities"], instance: body["instance"]) {
                    pluginMetadata = metadata
                    store.storeMetadata(metadata, for: instanceID)
                }
            }
        case .invalid(let error):
            if let requestIdHint, !requestIdHint.isEmpty {
                replyBridge(requestIdHint, ok: false, code: error.code, message: error.message)
            }
        case .request(let request):
            guard !pendingRequestIDs.contains(request.requestId) else {
                replyBridge(request.requestId, ok: false, code: "bad_message", message: "重复 requestId")
                return
            }
            guard pendingRequestIDs.count < DSHBridge.maxPendingRequests else {
                replyBridge(request.requestId, ok: false, code: "busy", message: "请求过多")
                return
            }
            pendingRequestIDs.insert(request.requestId)
            handleBridgeRequest(request)
        }
    }

    private func handleBridgeRequest(_ request: DSHBridgeRequest) {
        switch request.action {
        case "files.save.begin":
            switch DSHBridgeInput.saveBegin(request.input) {
            case .success(let input):
                switch saveManager.begin(name: input.name, mime: input.mime, bytes: input.bytes) {
                case .success(let id):
                    replyBridge(request.requestId, ok: true, value: ["ok": true, "id": id])
                case .failure(let error):
                    replyBridge(request.requestId, ok: false, code: error.code, message: error.message)
                }
            case .failure(let error):
                replyBridge(request.requestId, ok: false, code: error.code, message: error.message)
            }
        case "files.save.append":
            switch DSHBridgeInput.saveAppend(request.input) {
            case .success(let input):
                switch saveManager.append(id: input.id, offset: input.offset, data: input.data) {
                case .success(let nextOffset):
                    replyBridge(request.requestId, ok: true, value: ["ok": true, "nextOffset": nextOffset])
                case .failure(let error):
                    replyBridge(request.requestId, ok: false, code: error.code, message: error.message)
                }
            case .failure(let error):
                replyBridge(request.requestId, ok: false, code: error.code, message: error.message)
            }
        case "files.save.finish":
            switch DSHBridgeInput.saveID(request.input) {
            case .success(let id):
                handleSaveFinish(id: id, requestId: request.requestId)
            case .failure(let error):
                replyBridge(request.requestId, ok: false, code: error.code, message: error.message)
            }
        case "files.save.cancel":
            switch DSHBridgeInput.saveID(request.input) {
            case .success(let id):
                cancelExportIfNeeded(saveID: id)
                saveManager.cancel(id: id)
                replyBridge(request.requestId, ok: true, value: ["ok": true])
            case .failure:
                // cancel is idempotent: even an unknown/malformed id must not block the page.
                replyBridge(request.requestId, ok: true, value: ["ok": true])
            }
        default:
            replyBridge(request.requestId, ok: false, code: "unsupported_action", message: "未实现的原生动作")
        }
    }

    private func handleSaveFinish(id: String, requestId: String) {
        switch saveManager.finish(id: id) {
        case .failure(let error):
            replyBridge(requestId, ok: false, code: error.code, message: error.message)
        case .success(let fileURL):
            guard let top = DSHUI.topViewController(), !(top is UIAlertController) else {
                saveManager.removeExport(at: fileURL)
                replyBridge(requestId, ok: false, code: "presenter_unavailable", message: "无法打开文件保存面板")
                return
            }
            let picker = UIDocumentPickerViewController(forExporting: [fileURL], asCopy: true)
            picker.delegate = self
            let key = ObjectIdentifier(picker)
            let context = DSHExportContext(requestId: requestId, saveID: id, fileURL: fileURL, picker: picker)
            exportContexts[key] = context
            exportBySaveID[id] = key
            top.present(picker, animated: true)
        }
    }

    private func cancelExportIfNeeded(saveID: String) {
        guard let key = exportBySaveID[saveID], let context = exportContexts[key] else { return }
        exportContexts[key] = nil
        exportBySaveID[saveID] = nil
        context.picker.dismiss(animated: false)
        saveManager.removeExport(at: context.fileURL)
        replyBridge(context.requestId, ok: false, code: "cancelled", message: "用户取消保存")
    }

    private func cancelBridgeRequest(_ requestId: String) {
        pendingRequestIDs.remove(requestId)
        for (key, context) in exportContexts where context.requestId == requestId {
            exportContexts[key] = nil
            exportBySaveID[context.saveID] = nil
            context.picker.dismiss(animated: false)
            saveManager.removeExport(at: context.fileURL)
        }
    }

    private func replyBridge(_ requestId: String, ok: Bool, value: Any? = nil, code: String? = nil, message: String? = nil) {
        pendingRequestIDs.remove(requestId)
        guard let script = DSHBridge.receiveScript(requestId: requestId, ok: ok, value: value, code: code, message: message) else { return }
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private func refreshPluginMetadata() {
        // Metadata is cached for 60s in the store; skip the network round-trip when fresh.
        if store.cachedMetadata(for: instanceID) != nil { return }
        let script = """
        (function () {
          try {
            Promise.all([
              fetch('/api/nexus-dsh/capabilities', { credentials: 'include', headers: { Accept: 'application/json' } })
                .then(function (r) { return r.ok ? r.json() : null; }).catch(function () { return null; }),
              fetch('/api/nexus-dsh/instance', { credentials: 'include', headers: { Accept: 'application/json' } })
                .then(function (r) { return r.ok ? r.json() : null; }).catch(function () { return null; })
            ]).then(function (pair) {
              if (!pair[0] && !pair[1]) return;
              if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.nexusDsh) {
                window.webkit.messageHandlers.nexusDsh.postMessage({ version: 1, event: 'metadata', capabilities: pair[0], instance: pair[1] });
              }
            }).catch(function () {});
          } catch (e) {}
        })();
        """
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private func respond(_ reqId: String, ok: Bool = true, error: String? = nil, value: String? = nil) {
        var payload: [String: Any] = ["id": reqId, "ok": ok]
        if let error { payload["error"] = error }
        if let value { payload["value"] = value }
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
              let json = String(data: data, encoding: .utf8) else { return }
        let script = "window.__dshNativeResolve && window.__dshNativeResolve(\(json));"
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private func handleShare(_ body: [String: Any], reqId: String) {
        var items: [Any] = []
        let title = (body["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let text = (body["text"] as? String) ?? ""
        let urlString = (body["url"] as? String) ?? ""
        if !title.isEmpty { items.append(title) }
        if !text.isEmpty { items.append(text) }
        if let url = URL(string: urlString), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" {
            items.append(url)
        }

        let files = body["files"] as? [[String: Any]] ?? []
        if !files.isEmpty {
            var total = 0
            let dir = makeTempDirectory(prefix: "dsh-share")
            for (index, file) in files.enumerated() {
                guard let base64 = file["base64"] as? String else { continue }
                // Base64 is 4/3 of the binary size; check before decoding to keep memory bounded.
                guard base64.utf8.count <= 64 * 1024 * 1024 else {
                    try? FileManager.default.removeItem(at: dir)
                    respond(reqId, ok: false, error: "file_too_large")
                    return
                }
                total += base64.utf8.count
                guard total <= 64 * 1024 * 1024, let data = Data(base64Encoded: base64) else {
                    try? FileManager.default.removeItem(at: dir)
                    respond(reqId, ok: false, error: "file_too_large")
                    return
                }
                let name = DSHSanitize.filename(file["name"] as? String, fallback: "file-\(index + 1)")
                let dest = dir.appendingPathComponent(name)
                do {
                    try data.write(to: dest, options: .atomic)
                    items.append(dest)
                } catch {
                    try? FileManager.default.removeItem(at: dir)
                    respond(reqId, ok: false, error: "write_failed")
                    return
                }
            }
            incomingDir = dir
        }

        guard !items.isEmpty else {
            respond(reqId, ok: false, error: "nothing_to_share")
            return
        }
        guard let top = DSHUI.topViewController(), !(top is UIAlertController) else {
            respond(reqId, ok: false, error: "presenter_unavailable")
            return
        }
        let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = top.view
        activity.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
        let dir = incomingDir
        activity.completionWithItemsHandler = { [weak self] _, _, _, _ in
            if let dir { try? FileManager.default.removeItem(at: dir) }
            self?.incomingDir = nil
        }
        top.present(activity, animated: true) { [weak self] in
            self?.respond(reqId, value: "ok")
        }
    }

    private func makeTempDirectory(prefix: String) -> URL {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("nexus-dsh", isDirectory: true)
        let dir = base.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

// MARK: - WKNavigationDelegate

extension DSHWebSession: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""

        // New windows (target=_blank / window.open): load same-origin in place, external in system browser.
        if navigationAction.targetFrame == nil {
            decisionHandler(.cancel)
            handleNewWindow(url)
            return
        }
        guard navigationAction.targetFrame?.isMainFrame == true else {
            decisionHandler(.allow)
            return
        }

        if navigationAction.shouldPerformDownload {
            if scheme == "blob" || scheme == "data" || origin.admits(url) {
                decisionHandler(.download)
                return
            }
            if scheme == "http" || scheme == "https" {
                decisionHandler(.cancel)
                DSHUI.openExternal(url)
                return
            }
        }

        // Keep the stock desktop entry for every bare-origin navigation. This is what turns
        // the pairing/login page's post-auth redirect to "/" into the full desktop frontend.
        if scheme == origin.scheme, origin.admits(url), isBareEntryURL(url),
           navigationAction.request.httpMethod?.uppercased() != "POST" {
            decisionHandler(.cancel)
            if let stock = stockEntryURL {
                load(url: stock)
            }
            return
        }

        if scheme == origin.scheme {
            if origin.admits(url) {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
                DSHUI.openExternal(url)
            }
            return
        }
        if scheme == "http" || scheme == "https" {
            decisionHandler(.cancel)
            DSHUI.openExternal(url)
            return
        }
        if scheme == "about" || scheme == "blob" || scheme == "data" {
            decisionHandler(.allow)
            return
        }
        decisionHandler(.cancel)
        if scheme == "nexus" {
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
            if scheme == origin.scheme, origin.admits(url) {
                if isBareEntryURL(url), let stock = stockEntryURL {
                    load(url: stock)
                } else {
                    webView.load(URLRequest(url: url))
                }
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
            if http.statusCode == 401 { sawUnauthorized = true }
            if http.statusCode >= 400 {
                if let url = navigationResponse.response.url, origin.admits(url) {
                    decisionHandler(.cancel)
                    fail(DSHLoadError.http(status: http.statusCode, url: url, origin: origin))
                } else {
                    decisionHandler(.allow)
                }
                return
            }
            if let disposition = http.value(forHTTPHeaderField: "Content-Disposition")?
                .split(separator: ";", maxSplits: 1).first?
                .trimmingCharacters(in: .whitespaces).lowercased(), disposition == "attachment" {
                decisionHandler(.download)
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
        if !connection.isOnline {
            setConnection(.connecting)
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        syncNavigationState()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishLoading()
        syncNavigationState()
        guard let url = webView.url, origin.admits(url) else { return }
        let path = url.path
        let generation = inspectionGeneration
        if DSHLoginRoute.isPairRoute(path: path) {
            // Still on the pairing form: reachable, keep any pending token, never mark paired.
            loadIssue = nil
            setConnection(.online)
            return
        }
        if DSHLoginRoute.isMobileAccessRoute(path: path) {
            // Login/renew page is part of the auth dance, not proof of a complete pairing.
            fail(repairIssue())
            return
        }
        // The desktop frontend reported didFinish; verify the DOM and the session cookie
        // before declaring the instance paired/online (blank page / login redirect cases).
        Task { @MainActor [weak self] in
            guard let self, self.inspectionGeneration == generation else { return }
            let probe = await self.inspectPage()
            let cookies = await self.sessionCookies()
            guard self.inspectionGeneration == generation else { return }
            let input = DSHDidFinishInput(
                path: path,
                readyState: probe.readyState,
                hasRootNode: probe.hasRootNode,
                keyNodeCount: probe.keyNodeCount,
                bodyTextLength: probe.bodyTextLength,
                hasSessionCookie: DSHSessionCookiePolicy.hasSessionCookie(host: self.origin.host, cookies: cookies),
                sawUnauthorized: self.sawUnauthorized
            )
            switch DSHDidFinishPolicy.decide(input) {
            case .pairingPage:
                break
            case .needsRepair:
                self.fail(self.repairIssue())
            case .blank:
                self.fail(DSHLoadIssue(
                    kind: .webContent,
                    title: "页面内容为空",
                    message: "DSH 页面加载完成，但没有渲染出可用内容。",
                    guidance: "点“重试”重新加载；如果反复出现，请重新配对或在电脑端检查 DSH 与网关状态。"
                ))
            case .ready:
                self.recovery.recordSuccess()
                self.loadIssue = nil
                self.setConnection(.online)
                self.store.markPairingConsumed(id: self.instanceID)
                self.store.markPaired(id: self.instanceID)
                self.refreshPluginMetadata()
                self.attemptOpenPendingSession()
            }
        }
    }

    private struct DSHPageProbe {
        let readyState: String
        let hasRootNode: Bool
        let keyNodeCount: Int
        let bodyTextLength: Int
    }

    private func inspectPage() async -> DSHPageProbe {
        let script = """
        (function () {
          try {
            var rootSelectors = ['#root', '#app', '#__next', '[data-reactroot]', '#nexus-dsh', 'main'];
            var hasRoot = false;
            for (var i = 0; i < rootSelectors.length; i++) {
              if (document.querySelector(rootSelectors[i])) { hasRoot = true; break; }
            }
            if (!hasRoot && document.body && document.body.children.length > 0) { hasRoot = true; }
            var keySelectors = ['[role="main"]', 'header', 'nav', 'button', 'input', 'textarea', '[contenteditable]'];
            var nodes = 0;
            for (var j = 0; j < keySelectors.length; j++) {
              nodes += document.querySelectorAll(keySelectors[j]).length;
            }
            var text = (document.body && typeof document.body.innerText === 'string') ? document.body.innerText.length : 0;
            return JSON.stringify({ readyState: document.readyState || '', hasRootNode: hasRoot, keyNodeCount: nodes, bodyTextLength: text });
          } catch (e) {
            return JSON.stringify({ readyState: 'error', hasRootNode: false, keyNodeCount: 0, bodyTextLength: 0 });
          }
        })();
        """
        guard let result = await evaluateJavaScriptString(script),
              let data = result.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return DSHPageProbe(readyState: "", hasRootNode: false, keyNodeCount: 0, bodyTextLength: 0)
        }
        return DSHPageProbe(
            readyState: obj["readyState"] as? String ?? "",
            hasRootNode: obj["hasRootNode"] as? Bool ?? false,
            keyNodeCount: obj["keyNodeCount"] as? Int ?? 0,
            bodyTextLength: obj["bodyTextLength"] as? Int ?? 0
        )
    }

    /// Bridges the completion-handler WebKit API into async. The iOS 18 SDK async
    /// `evaluateJavaScript(_:in:in:)` overload returns Void here, so use the
    /// completionHandler variant explicitly and surface String results only.
    private func evaluateJavaScriptString(_ script: String) async -> String? {
        await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            webView.evaluateJavaScript(script) { result, _ in
                continuation.resume(returning: result as? String)
            }
        }
    }

    private func sessionCookies() async -> [DSHSessionCookie] {
        let cookieStore = webView.configuration.websiteDataStore.httpCookieStore
        let all: [HTTPCookie] = await withCheckedContinuation { continuation in
            cookieStore.getAllCookies { cookies in continuation.resume(returning: cookies) }
        }
        let now = Date()
        return all.map { cookie in
            let expired = cookie.expiresDate.map { $0 < now } ?? false
            return DSHSessionCookie(name: cookie.name, domain: cookie.domain, expired: expired)
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleFailure(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleFailure(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finishLoading()
        syncNavigationState()
        if recovery.recordTermination() {
            // One automatic reload with a short backoff; the next termination shows the manual overlay.
            loadIssue = nil
            setConnection(.reconnecting)
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if let current = self.webView.url, self.origin.admits(current) {
                    self.load(url: current)
                } else {
                    self.loadInitial()
                }
            }
            autoRecoveryWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + DSHContentProcessRecovery.retryDelay, execute: work)
            return
        }
        fail(DSHLoadIssue(
            kind: .webContent,
            title: "DSH 页面已停止运行",
            message: "页面内容进程被系统终止，自动恢复未成功。",
            guidance: "点“重试”重新加载；如果反复出现，请关闭其他占用内存的应用后再试。页面内尚未发送的草稿可能丢失。"
        ))
    }

    private func handleFailure(_ error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        if ns.domain == "WebKitErrorDomain" && (ns.code == 102 || ns.code == 101) { return }
        fail(DSHLoadError.issue(for: error))
    }

    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        // System default trust evaluation only. Never bypass TLS or certificate checks.
        completionHandler(.performDefaultHandling, nil)
    }

    // MARK: Downloads

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        register(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        register(download)
    }

    private func register(_ download: WKDownload) {
        download.delegate = self
        downloadDirs[ObjectIdentifier(download)] = makeTempDirectory(prefix: "dsh-download")
    }
}

// MARK: - WKDownloadDelegate

extension DSHWebSession: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let key = ObjectIdentifier(download)
        let dir = downloadDirs[key] ?? makeTempDirectory(prefix: "dsh-download")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = DSHSanitize.filename(suggestedFilename)
        var destination = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: destination.path) {
            let base = destination.deletingPathExtension().lastPathComponent
            let ext = destination.pathExtension
            var index = 1
            repeat {
                destination = dir.appendingPathComponent(ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)")
                index += 1
            } while FileManager.default.fileExists(atPath: destination.path)
        }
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

extension DSHWebSession: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            handleNewWindow(url)
        }
        return nil
    }

    @available(iOS 18.4, *)
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        guard isMainFrameAllowed(frame.securityOrigin) else {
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
        // Grant WebKit's page-level capture permission only for this instance's registered
        // origin; the system camera/microphone prompt and Info.plist reasons still apply.
        decisionHandler(isMainFrameAllowed(origin) ? .grant : .deny)
    }

    func webView(_ webView: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: webView.title ?? "DSH", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() })
        guard let top = DSHUI.topViewController(), !(top is UIAlertController) else {
            completionHandler()
            return
        }
        top.present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: webView.title ?? "DSH", message: message, preferredStyle: .alert)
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
        let alert = UIAlertController(title: webView.title ?? "DSH", message: prompt, preferredStyle: .alert)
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

// MARK: - UIDocumentPickerDelegate (files.save export)

extension DSHWebSession: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        completeExport(controller, success: true)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        completeExport(controller, success: false)
    }

    private func completeExport(_ controller: UIDocumentPickerViewController, success: Bool) {
        let key = ObjectIdentifier(controller)
        guard let context = exportContexts[key] else { return }
        exportContexts[key] = nil
        exportBySaveID[context.saveID] = nil
        saveManager.removeExport(at: context.fileURL)
        if success {
            replyBridge(context.requestId, ok: true, value: ["ok": true])
        } else {
            replyBridge(context.requestId, ok: false, code: "cancelled", message: "用户取消保存")
        }
    }
}

// MARK: - Session pool

@MainActor
final class DSHWebSessionPool: NSObject, ObservableObject {
    static let shared = DSHWebSessionPool()

    private var sessions: [UUID: DSHWebSession] = [:]
    private var order: [UUID] = []
    private let maxWarmSessions = DSHMemoryPressurePolicy.maxWarmSessions
    private var activeID: UUID?

    override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMemoryWarning),
            name: UIApplication.didReceiveMemoryWarningNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// Memory pressure: keep at most the active WebView, drop all other warm sessions.
    @objc private func handleMemoryWarning() {
        let victims = DSHMemoryPressurePolicy.victims(order: order, active: activeID)
        for victim in victims { discard(victim) }
    }

    func session(for instance: DSHInstance, store: DSHInstanceStore) -> DSHWebSession? {
        if let existing = sessions[instance.id], existing.origin.serialized == instance.origin {
            touch(instance.id)
            activeID = instance.id
            existing.startIfNeeded()
            return existing
        }
        if let existing = sessions[instance.id] {
            existing.destroy()
            sessions[instance.id] = nil
            order.removeAll { $0 == instance.id }
        }
        guard let session = DSHWebSession(instance: instance, store: store, viewportMode: store.viewportMode) else { return nil }
        sessions[instance.id] = session
        order.append(instance.id)
        activeID = instance.id
        evictIfNeeded(keeping: instance.id)
        session.startIfNeeded()
        return session
    }

    /// Background warm-up for the active instance while the DSH hub is visible.
    func prewarm(instance: DSHInstance, store: DSHInstanceStore) {
        if let existing = sessions[instance.id], existing.origin.serialized == instance.origin {
            activeID = instance.id
            touch(instance.id)
            return
        }
        _ = session(for: instance, store: store)
    }

    func session(for id: UUID) -> DSHWebSession? {
        sessions[id]
    }

    func setActive(_ id: UUID?) {
        activeID = id
    }

    func discard(_ id: UUID) {
        sessions[id]?.destroy()
        sessions[id] = nil
        order.removeAll { $0 == id }
        if activeID == id { activeID = nil }
    }

    func discardAll() {
        for (_, session) in sessions { session.destroy() }
        sessions.removeAll()
        order.removeAll()
        activeID = nil
    }

    func discardAllExceptActive() {
        let victims = DSHMemoryPressurePolicy.victims(order: order, active: activeID)
        for victim in victims { discard(victim) }
    }

    private func touch(_ id: UUID) {
        order.removeAll { $0 == id }
        order.append(id)
    }

    private func evictIfNeeded(keeping id: UUID) {
        while sessions.count > maxWarmSessions {
            guard let victim = order.first(where: { $0 != id && sessions[$0] != nil }) else { break }
            sessions[victim]?.destroy()
            sessions[victim] = nil
            order.removeAll { $0 == victim }
        }
    }
}
#endif
