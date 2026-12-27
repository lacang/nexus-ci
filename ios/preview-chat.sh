#!/bin/bash
# Debug-only, isolated Apple Simulator harness. No production credentials or API traffic;
# native views are exercised with an explicitly synthetic in-memory fixture.
set -euo pipefail
cd "$(dirname "$0")"
command -v xcodegen >/dev/null
command -v xcodebuild >/dev/null
command -v xcrun >/dev/null
command -v python3 >/dev/null
MODE="${NEXUS_PREVIEW_MODE:-full}"
case "$MODE" in web|smoke|dock-accessibility|full) ;; *) echo "NEXUS_PREVIEW_MODE must be web, smoke, dock-accessibility or full" >&2; exit 2;; esac
RECORD_DOCK="${NEXUS_PREVIEW_RECORD_DOCK:-0}"
case "$RECORD_DOCK" in 0|1) ;; *) echo "NEXUS_PREVIEW_RECORD_DOCK must be 0 or 1" >&2; exit 2;; esac
if [ "$MODE" = full ] && [ "$RECORD_DOCK" = 1 ]; then echo "Record dock only in smoke/dock-accessibility mode" >&2; exit 2; fi
APPEARANCES="${NEXUS_PREVIEW_APPEARANCES:-$(if [ "$MODE" = full ]; then echo light dark; else echo light; fi)}"
case "$APPEARANCES" in light|dark|"light dark"|"dark light") ;; *) echo "Invalid preview appearances" >&2; exit 2;; esac
OUT="${NEXUS_PREVIEW_OUT:-$PWD/previews/$(date +%Y%m%d-%H%M%S)-$$}"
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
SOURCE_SHA=$(git rev-parse HEAD 2>/dev/null || echo unavailable)
WORK=$(mktemp -d)
UDID=""
RECORDER_PID=""
stop_recording() {
    if [ -n "$RECORDER_PID" ]; then
        kill -INT "$RECORDER_PID" >/dev/null 2>&1 || true
        # simctl should finalize on SIGINT. Bound shutdown if the runner hangs.
        for _ in $(seq 1 15); do
            kill -0 "$RECORDER_PID" >/dev/null 2>&1 || break
            sleep 1
        done
        if kill -0 "$RECORDER_PID" >/dev/null 2>&1; then
            kill -TERM "$RECORDER_PID" >/dev/null 2>&1 || true
        fi
        wait "$RECORDER_PID" >/dev/null 2>&1 || true
        RECORDER_PID=""
    fi
}
cleanup() {
    stop_recording
    if [ -n "$UDID" ]; then
        xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true
        xcrun simctl delete "$UDID" >/dev/null 2>&1 || true
    fi
    rm -rf "$WORK"
}
trap cleanup EXIT
cp -R App Assets.xcassets NexusCore project.yml "$WORK/"
cd "$WORK"
# Never install or launch the production bundle, even on a simulator.
python3 - <<'PY'
from pathlib import Path
p = Path("project.yml")
s = p.read_text()
assert "PRODUCT_BUNDLE_IDENTIFIER: com.tianshu.nexus" in s
s = s.replace("com.tianshu.nexus", "com.tianshu.nexus.syntheticpreview").replace("              - nexus\n", "              - nexus-preview\n")
p.write_text(s)
PY
if [ "$MODE" = web ]; then
    # Only the disposable simulator project receives offline HTML in place of a network load.
    python3 - <<'WEBFIX'
from pathlib import Path
p = Path("NexusCore/Sources/NexusCore/DSHMobileView.swift")
s = p.read_text()
assert s.count("        view = web\n        load(home)") == 1
# Render offline data, without DNS, cookies, or a production network delegate.
s=s.replace("        view = web\n        load(home)", r'''        view = web
        web.navigationDelegate = nil
        let html = "<meta name='viewport' content='width=device-width,initial-scale=1'><input id='draft' data-origin='\(site.rawValue)'>"
        activeNavigation = web.loadHTMLString(html, baseURL:home)''')
s=s.replace('    let select: (MobileSite) -> Void', r'''    let select: (MobileSite) -> Void
    @State private var verification = "waiting"
    @MainActor private static var visited: Set<String> = []
    @MainActor private func verifyDraft() async {
        browser.appear()
        browser.start()
        guard let web = browser.view else { verification = "missing page"; return }
        let site = browser.site.rawValue
        for _ in 0..<400 {
            if Task.isCancelled { return }
            if web.window != nil && !web.isLoading,
               let origin = try? await web.evaluateJavaScript("document.getElementById('draft').dataset.origin") as? String {
                guard origin == site else { verification = "wrong origin"; return }
                // Only the first visit can modify the real HTML input. Revisits are read-only.
                let first = !Self.visited.contains(site)
                if first {
                    _ = try? await web.evaluateJavaScript("document.getElementById('draft').value = 'kept-\(site)'")
                    Self.visited.insert(site)
                }
                let result = try? await web.evaluateJavaScript("document.getElementById('draft').value") as? String
                guard result == "kept-"+site else { verification = "draft lost"; return }
                verification = (first ? "seed-" : "retained-") + site
                return
            }
            try? await Task.sleep(nanoseconds:100_000_000)
        }
        verification = "document unavailable"
    }''')
s=s.replace('            if let file = browser.exported {','            Text(verification).task { await verifyDraft() }\n            if let file = browser.exported {')
p.write_text(s)
WEBFIX
fi
cat > NexusCore/Sources/NexusCore/PreviewOnly.swift <<'SWIFT'
import SwiftUI

/// Generated in a disposable checkout only; never linked into distribution.
@MainActor public struct StudioPreview: View {
    public init() {}
    public var body: some View { NavigationStack { FaceStudio() } }
}
@MainActor public struct GalleryPreview: View {
    public init() {}
    public var body: some View { NavigationStack { NexusImagesView() } }
}
@MainActor public struct PreviewLogin: View {
    @ObservedObject var model: AppModel
    public init(model: AppModel) { self.model = model }
    public var body: some View { LoginView(model: model) }
}
extension AppModel {
    public func prepareSyntheticPreview(_ scene: String) {
        // Authentication stays false. Do not run RootView, its startup/foreground
        // polling or any real account authorization. Calls from navigated views
        // can fail on the closed fixture loopback origin, visibly and safely.
        selectedTab = .dot
        dotLoaded = true
        chatSessions["hermes"] = []
        if scene == "quick" { quick = true }
        if scene == "harness" { openDSHWebHub() }
        if scene == "webfixture" {
            openDSHWebHub()
        }
        if scene == "hub" { showFeatureHub = true }
        if scene == "projects" { selectedTab = .projects }
        if scene == "tasks" { selectedTab = .tasks }
        if scene == "devices" { selectedTab = .devices }
        if scene == "drawer" { drawerOpen = true }
        if scene == "message" || scene == "long" {
            dotSessionId = "synthetic-preview-scroll"
            if scene == "message" {
                dotMessages = [
                    ChatMessage(role: "user", text: "合成示例：展示标题、列表、表格和代码排版。"),
                    ChatMessage(role: "assistant", text: "## 排版示例（非真实回复）\n\n这段内容仅用于 **原生界面检查**。\n\n- 第一层\n  - 嵌套项目\n- 第二项\n\n| 项目 | 状态 |\n| --- | --- |\n| 字号 | 示例 |\n| 行距 | 示例 |\n\n~~~swift\nlet fixture = true\n~~~\n\n> 离线合成内容，没有执行任何业务。")
                ]
            } else {
                dotMessages = (0..<40).map { i in
                    ChatMessage(role: "assistant", text: "FixtureAnchor " + String(i) + " — " + String(repeating: "合成测试段落，不是用户数据。", count: 8), ts: i + 1)
                }
            }
        }
    }
}
SWIFT
cat > App/NexusApp.swift <<'SWIFT'
import SwiftUI
import NexusCore

@main @MainActor
struct PreviewApp: App {
    @StateObject private var model: AppModel
    let scene: String
    init() {
        let allowed = Set(["login", "lock", "harness", "webfixture", "quick", "empty", "message", "long", "drawer", "studio", "gallery", "hub", "projects", "tasks", "devices"])
        scene = CommandLine.arguments.first(where: { allowed.contains($0) }) ?? "empty"
        let prefs = UserDefaults.standard
        // Assign before AppModel initializes or any retained WebKit object exists.
        prefs.set("https://127.0.0.1:9/nexus", forKey: "nexus.serverURL")
        prefs.set("合成资料：仅供界面验证，未读真实用户信息。", forKey: "personal.bio")
        prefs.set(false, forKey: "nexus.biometric")
        prefs.set(0, forKey: "appearance")
        // These are explicit app-level accessibility preferences, not claims
        // that the simulator system-wide accessibility setting was changed.
        let fallback = CommandLine.arguments.contains("preview-dock-accessibility")
        prefs.set(fallback ? 0 : 1, forKey: "nexus.glassIntensity")
        prefs.set(fallback, forKey: "nexus.reduceMotion")
        prefs.set(fallback, forKey: "nexus.dockLabels")
        for site in ["mac", "server", "hermes"] {
            prefs.set("https://127.0.0.1:9/", forKey: "nexus.mobile.site." + site)
        }
        let fixture = AppModel()
        fixture.prepareSyntheticPreview(scene)
        _model = StateObject(wrappedValue: fixture)
    }
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 0) {
                Text("合成界面预览 · 无真实业务")
                    .font(.caption.weight(.semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 4)
                    .background(Color.orange.opacity(0.9))
                    .accessibilityIdentifier("preview.synthetic")
                switch scene {
                case "studio": StudioPreview()
                case "gallery": GalleryPreview()
                case "login": PreviewLogin(model: model)
                case "lock": LockPreview()
                default: MainTabs(model: model)
                }
            }
        }
    }
}
SWIFT
mkdir -p ControlTests
cat >ControlTests/TapTests.swift <<'SWIFT'
import XCTest
final class TapTests:XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }
    @MainActor private func shot(_ app: XCUIApplication, _ name: String) {
        // Real interactions are the primary gate. Screenshot capture can
        // independently time out on the simulator (Build31 before first tap).
        // These four functional tests still record real simctl video when
        // requested; full mode has a separate visual snapshot test.
        if ["testCriticalRoutes", "testDrawerMotion", "testDockAccessibilityFallback", "testDrawerAccessibilityFallback"].contains(where: { self.name.contains($0) }) {
            print("NEXUS_VISUAL_CHECKPOINT " + name)
            return
        }
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "SYNTHETIC-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    @MainActor private func openScene(_ scene: String, dockAccessibility: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [scene, "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        if dockAccessibility { app.launchArguments += ["preview-dock-accessibility"] }
        app.launch()
        let ready = app.staticTexts["preview.synthetic"].waitForExistence(timeout: 20)
        if !ready { shot(app, "failed-launch-" + scene) }
        XCTAssertTrue(ready, "Fixture watermark missing: " + scene)
        return app
    }
    @MainActor private func tapVisible(_ app: XCUIApplication, _ title: String) {
        let el = app.descendants(matching: .any).matching(identifier: title).firstMatch
        XCTAssertTrue(el.waitForExistence(timeout: 8), title)
        if !el.isHittable { app.swipeUp() }
        XCTAssertTrue(el.isHittable, title)
        el.tap()
    }
    @MainActor private func assertRoute(_ app: XCUIApplication, _ marker: String, _ label: String) {
        let button = app.buttons[marker].firstMatch
        let ready = button.waitForExistence(timeout: 20) && button.isHittable
        if !ready { shot(app, "failed-route-" + label) }
        XCTAssertTrue(ready, "Missing or non-interactive route: " + label + " / " + marker)
    }
    @MainActor private func dockFailure(_ app: XCUIApplication, _ identifier: String, _ reason: String) {
        shot(app, "failed-dock-" + identifier)
        let button = app.buttons.matching(identifier: "dock." + identifier).firstMatch
        let exists = button.exists
        let detail = [
            "Reason: " + reason,
            "Button exists: " + String(exists),
            "Button frame: " + (exists ? String(describing: button.frame) : "missing"),
            "Button enabled: " + (exists ? String(button.isEnabled) : "missing"),
            "Button hittable: " + (exists ? String(button.isHittable) : "missing"),
            "Keyboard visible: " + String(app.keyboards.firstMatch.exists),
            "Synthetic accessibility hierarchy:", app.debugDescription
        ].joined(separator: "\n")
        // The job log is the first diagnostic transport. Full XCResult/video
        // can exceed connector limits, so never hide the hit-test facts in it.
        print("NEXUS_DOCK_DIAGNOSTIC_BEGIN")
        print(detail)
        for id in ["house", "person.2", "terminal", "circle.grid.2x2.fill"] {
            let item = app.buttons.matching(identifier: "dock." + id).firstMatch
            if item.exists {
                print("DOCK " + id + " frame=" + String(describing: item.frame)
                    + " enabled=" + String(item.isEnabled)
                    + " hittable=" + String(item.isHittable)
                    + " selected=" + String(item.isSelected))
            } else { print("DOCK " + id + " missing") }
        }
        print("NEXUS_DOCK_DIAGNOSTIC_END")
        let attachment = XCTAttachment(string: detail)
        attachment.name = "SYNTHETIC-dock-diagnostic-" + identifier
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor private func dockButton(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let query = app.buttons.matching(identifier: "dock." + id)
        let button = query.firstMatch
        let exists = button.waitForExistence(timeout: 20)
        if !exists { dockFailure(app, id, "Button not found") }
        XCTAssertTrue(exists, "Missing dock Button: " + id)
        if query.count != 1 { dockFailure(app, id, "Identifier not unique: " + String(query.count)) }
        XCTAssertEqual(query.count, 1, "Ambiguous dock Button: " + id)
        let hittable = NSPredicate { _, _ in button.exists && button.isEnabled && button.isHittable }
        let waited = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: hittable, object: nil)], timeout: 12)
        if waited != .completed { dockFailure(app, id, "Button remained non-interactive") }
        XCTAssertEqual(waited, .completed, "Dock Button never became interactive: " + id)
        XCTAssertTrue(button.isEnabled && button.isHittable, "Dock Button not tappable: " + id)
        return button
    }

    @MainActor private func tapDock(_ app: XCUIApplication, _ id: String) {
        // Do not scroll, coordinate-tap, programmatically set the route or
        // try alternate elements. The user must be able to tap this Button.
        let button = dockButton(app, id)
        button.tap()
    }

    @MainActor private func assertDockSelection(_ app: XCUIApplication, _ expected: String) {
        let ids = ["house", "person.2", "terminal", "circle.grid.2x2.fill"]
        var selected = [String]()
        for id in ids {
            let button = dockButton(app, id)
            if button.isSelected { selected.append(id) }
        }
        if selected != [expected] { dockFailure(app, expected, "Incorrect selected traits: " + selected.joined(separator: ",")) }
        XCTAssertEqual(selected, [expected], "One and only one selected dock item")
    }
    @MainActor func testCriticalRoutes() {
        let app = openScene("quick")
        assertRoute(app, "home.history", "quick-cold")
        assertDockSelection(app, "house")
        shot(app, "01-quick-cold")
        tapDock(app, "terminal")
        assertRoute(app, "web.server", "harness-from-quick")
        assertRoute(app, "web.mac", "harness-mac")
        assertDockSelection(app, "terminal")
        shot(app, "01-harness-from-quick")
        tapDock(app, "house")
        assertRoute(app, "home.history", "quick-return")
        assertDockSelection(app, "house")
        shot(app, "01-quick-return")
        // Jump from the first to the last item: a non-adjacent movement is
        // recorded by simctl when NEXUS_PREVIEW_RECORD_DOCK=1.
        tapDock(app, "circle.grid.2x2.fill")
        assertRoute(app, "hub.arrange", "hub-from-quick")
        assertDockSelection(app, "circle.grid.2x2.fill")
        tapDock(app, "house")
        assertRoute(app, "home.history", "quick-from-hub")
        assertDockSelection(app, "house")
        app.terminate()
        let harness = openScene("harness")
        assertRoute(harness, "web.server", "harness-cold")
        assertRoute(harness, "web.mac", "harness-cold-mac")
        assertDockSelection(harness, "terminal")
        shot(harness, "01-harness-cold")
        tapDock(harness, "person.2")
        assertRoute(harness, "chat.drawer", "dot-from-harness")
        assertDockSelection(harness, "person.2")
        shot(harness, "01-dot-from-harness")
        tapDock(harness, "circle.grid.2x2.fill")
        assertRoute(harness, "hub.arrange", "hub-from-dot")
        assertDockSelection(harness, "circle.grid.2x2.fill")
        shot(harness, "01-hub-from-dot")
    }
    @MainActor func testDockAccessibilityFallback() {
        let app = openScene("quick", dockAccessibility: true)
        assertRoute(app, "home.history", "opaque-home")
        assertDockSelection(app, "house")
        shot(app, "01-dock-opaque-home")
        tapDock(app, "circle.grid.2x2.fill")
        assertRoute(app, "hub.arrange", "opaque-hub")
        assertDockSelection(app, "circle.grid.2x2.fill")
        shot(app, "01-dock-opaque-hub")
        tapDock(app, "terminal")
        assertRoute(app, "web.server", "opaque-dsh")
        assertDockSelection(app, "terminal")
        tapDock(app, "person.2")
        assertRoute(app, "chat.drawer", "opaque-agent")
        assertDockSelection(app, "person.2")
        shot(app, "01-dock-opaque-agent")
    }
    @MainActor private func assertDrawerOpen(_ app: XCUIApplication, _ label: String) {
        assertRoute(app, "drawer.close", label)
        let menu = app.buttons["自由对话"].firstMatch
        let reachable = menu.waitForExistence(timeout: 8) && menu.isHittable
        if !reachable { shot(app, "failed-drawer-menu-" + label) }
        XCTAssertTrue(reachable, "Drawer menu must be genuinely hittable: " + label)
    }

    @MainActor private func assertDrawerClosed(_ app: XCUIApplication, _ label: String) {
        let close = app.buttons["drawer.close"].firstMatch
        let gone = NSPredicate { _, _ in !close.exists || !close.isHittable }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: gone, object: nil)], timeout: 8)
        if result != .completed { shot(app, "failed-drawer-close-" + label) }
        XCTAssertEqual(result, .completed, "Drawer must close: " + label)
        // Verify there is no invisible drawer scrim blocking the dock.
        assertDockSelection(app, "person.2")
        assertRoute(app, "chat.drawer", "drawer-return-" + label)
        XCTAssertFalse(app.buttons["projects.github"].exists, "A drawer drag must not open engineering")
    }

    @MainActor private func drawerButton(_ app: XCUIApplication, _ id: String) {
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 8), id)
        XCTAssertTrue(button.isHittable && button.isEnabled, id)
        button.tap()
    }

    @MainActor private func edgeDrag(_ app: XCUIApplication, to fraction: CGFloat) {
        // Coordinate gesture is the real leading-edge drag itself; never
        // used to bypass a Button or a failing dock hit-test.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.035, dy: 0.46))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: fraction, dy: 0.46))
        start.press(forDuration: 0.10, thenDragTo: end)
    }

    @MainActor func testDrawerMotion() {
        let app = openScene("empty")
        assertRoute(app, "chat.drawer", "drawer-start")
        assertDockSelection(app, "person.2")
        drawerButton(app, "chat.drawer")
        assertDrawerOpen(app, "drawer-button-open")
        shot(app, "02-drawer-button-open")
        drawerButton(app, "drawer.close")
        assertDrawerClosed(app, "button-close")
        edgeDrag(app, to: 0.13)
        assertDrawerClosed(app, "short-edge-cancel")
        edgeDrag(app, to: 0.65)
        assertDrawerOpen(app, "edge-open")
        shot(app, "02-drawer-edge-open")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.46))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.10, dy: 0.46))
        start.press(forDuration: 0.10, thenDragTo: end)
        assertDrawerClosed(app, "left-swipe-close")
        shot(app, "02-drawer-left-swipe-closed")
        drawerButton(app, "chat.drawer")
        assertDrawerOpen(app, "reopen")
        drawerButton(app, "自由对话")
        assertRoute(app, "home.history", "drawer-menu-quick")
        assertDockSelection(app, "house")
        shot(app, "02-drawer-menu-routed")
    }

    @MainActor func testDrawerAccessibilityFallback() {
        let app = openScene("empty", dockAccessibility: true)
        edgeDrag(app, to: 0.65)
        assertDrawerOpen(app, "opaque-edge-open")
        shot(app, "02-drawer-opaque-open")
        drawerButton(app, "drawer.close")
        assertDrawerClosed(app, "opaque-close")
    }
    // Explicit visual gate, run with full mode; screenshot failure is
    // reported separately from real dock/drawer functional test results.
    @MainActor func testDockDrawerVisualSnapshots() {
        let app = openScene("quick")
        assertRoute(app, "home.history", "visual-home")
        assertDockSelection(app, "house")
        shot(app, "01-quick-native-glass")
        tapDock(app, "person.2")
        assertRoute(app, "chat.drawer", "visual-dot")
        assertDockSelection(app, "person.2")
        shot(app, "01-dot-native-glass")
        drawerButton(app, "chat.drawer")
        assertDrawerOpen(app, "visual-drawer")
        shot(app, "02-drawer-native-glass")
    }
    @MainActor func testActivityEntryUnauthenticated() {
        let app = openScene("empty")
        let more = app.buttons["chat.more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 8) && more.isHittable)
        more.tap()
        let activity = app.buttons["活动"].firstMatch
        XCTAssertTrue(activity.waitForExistence(timeout: 8) && activity.isHittable)
        activity.tap()
        XCTAssertTrue(app.navigationBars["活动"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["dot.activity.signin"].waitForExistence(timeout: 8)
            || app.descendants(matching: .any)["dot.activity.signin"].firstMatch.exists,
            "Synthetic fixture must explicitly show the login-required state, not fabricated activity")
        let addGoal = app.buttons["dot.activity.newGoal"].firstMatch
        XCTAssertTrue(addGoal.waitForExistence(timeout:8) && !addGoal.isEnabled, "Unauthenticated fixture must not create or dispatch goals")
        shot(app, "02-dot-activity-unauthenticated")
    }
    @MainActor func testFirstLevelScreens() {
        for (scene, id) in [
            ("login", "服务器地址"), ("lock", "天枢已锁定"), ("quick", "home.history"),
            ("empty", "chat.drawer"), ("message", "chat.drawer"), ("long", "chat.drawer"),
            ("hub", "hub.arrange"), ("projects", "工程"), ("tasks", "任务"),
            ("devices", "设备"), ("harness", "web.server")
        ] {
            let app = openScene(scene)
            let marker = app.descendants(matching: .any).matching(identifier: id).firstMatch
            let ready = marker.waitForExistence(timeout: 20)
            if !ready { shot(app, "failed-route-" + scene) }
            XCTAssertTrue(ready, scene + ": " + id)
            shot(app, "01-" + scene)
            app.terminate()
        }
    }
    @MainActor func testSecondAndThirdLevelNavigation() {
        let app = openScene("hub")
        tapVisible(app, "hub.arrange")
        XCTAssertTrue(app.navigationBars["排列工具"].waitForExistence(timeout: 8))
        shot(app, "02-hub-arrange")
        tapVisible(app, "完成")
        tapVisible(app, "hub.settings")
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 8))
        shot(app, "02-settings")
        tapVisible(app, "Dot 形象与名称")
        XCTAssertTrue(app.navigationBars["形象"].waitForExistence(timeout: 8))
        shot(app, "03-settings-face-studio")
        // A new isolated launch avoids assumptions about navigation bar labels.
        app.terminate()
        let nested = openScene("hub")
        tapVisible(nested, "模型连接")
        XCTAssertTrue(nested.navigationBars["模型供应商"].waitForExistence(timeout: 8))
        shot(nested, "02-providers")
        tapVisible(nested, "新增自定义供应商")
        XCTAssertTrue(nested.navigationBars["新增供应商"].waitForExistence(timeout: 8))
        shot(nested, "03-create-provider-unsaved")
        // Do not enter credentials, save, test providers, or call any model.
        nested.terminate()
        let gallery = openScene("hub")
        tapVisible(gallery, "图像工坊")
        XCTAssertTrue(gallery.navigationBars["图像工坊"].waitForExistence(timeout: 8))
        shot(gallery, "02-image-gallery")
        tapVisible(gallery, "插画")
        let card = gallery.buttons["image.template.12-02"].firstMatch
        let prompt = gallery.descendants(matching: .any)["image.composer.prompt"].firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 8))
        for _ in 0..<12 {
            if card.exists && card.isHittable && card.frame.maxY <= prompt.frame.minY + 4 { break }
            gallery.swipeUp()
        }
        XCTAssertTrue(card.exists && card.isHittable, "Last filtered template must be reachable")
        XCTAssertLessThanOrEqual(card.frame.maxY, prompt.frame.minY + 4, "Last card must not be covered by the input")
        shot(gallery, "02-image-gallery-last-card")
        tapVisible(gallery, "配置图像服务")
        XCTAssertTrue(gallery.navigationBars["图像服务"].waitForExistence(timeout: 8))
        shot(gallery, "03-image-service-unsaved")
    }

    @MainActor func testWebRetention() {
        let app = openScene("webfixture")
        func press(_ id:String) {
            let button=app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout:40), id)
            button.tap()
        }
        func confirm(_ expected:String) {
            let marker=app.staticTexts[expected].firstMatch
            let found=marker.waitForExistence(timeout:60)
            if !found { print("OFFLINE STATE: "+app.debugDescription) }
            XCTAssertTrue(found,expected)
        }
        press("web.server")
        let opened = app.buttons["web.close"].firstMatch.waitForExistence(timeout:30)
        if !opened { print("OPEN FAILED "+app.debugDescription) }
        XCTAssertTrue(opened)
        confirm("seed-server")
        for site in ["hermes","mac"] {
            press("web.switch."+site)
            confirm("seed-"+site)
        }
        for site in ["server","hermes","mac","server"] {
            press("web.switch."+site)
            confirm("retained-"+site)
        }
        press("web.close")
        press("web.server")
        confirm("retained-server")
        print("NEXUS_WEB_RETAINED_THREE_DRAFTS")
    }
    @MainActor func testDuplexEntry() {
        let app = openScene("quick")
        let more=app.buttons["home.more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout:15))
        more.tap()
        let entry=app.buttons.matching(NSPredicate(format:"identifier == %@ OR label == %@", "home.duplex", "豆包全双工通话")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout:12))
        entry.tap()
        let start=app.buttons["duplex.start"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout:15))
        XCTAssertFalse(start.isEnabled)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        let close=app.buttons["关闭通话"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout:8))
        close.tap()
        XCTAssertTrue(more.waitForExistence(timeout:8))
        print("NEXUS_DUPLEX_INACTIVE_ENTRY_SAFE")
    }
    @MainActor func testPrimaryControls() {
        let app = openScene("quick")
        for id in ["home.history", "home.new", "home.more", "home.voice", "home.model"] {
            assertRoute(app, id, id)
        }
        app.buttons["home.model"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["选择模型"].waitForExistence(timeout:10))
        app.buttons["取消"].firstMatch.tap()
        tapDock(app, "circle.grid.2x2.fill")
        assertRoute(app, "hub.arrange", "hub")
        app.buttons["web.hermes"].firstMatch.tap()
        assertRoute(app, "web.close", "hermes")
    }
    @MainActor func testHome() {
        let app = openScene("quick")
        func tap(_ id:String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout:6),id)
            XCTAssertTrue(button.isHittable,id)
            button.tap()
        }
        tap("home.history")
        shot(app, "02-quick-history")
        tap("关闭")
        tap("home.more")
        shot(app, "02-quick-more")
        tap("重命名")
        tap("完成")
        tap("home.new")
        tap("取消")
        tap("home.model")
        shot(app, "02-quick-model")
        tap("取消")
        tapDock(app, "circle.grid.2x2.fill")
        XCTAssertTrue(app.buttons["hub.arrange"].waitForExistence(timeout:5))
        tapDock(app, "house")
        tapDock(app, "person.2")
        tap("dot.model")
        XCTAssertTrue(app.navigationBars["Dot 使用的模型"].waitForExistence(timeout:8))
        tap("跟随 Hermes 会话")
        shot(app, "02-dot-model-glass")
        tap("取消")
        tapDock(app, "terminal")
        tap("web.server")
        XCTAssertTrue(app.buttons["web.close"].waitForExistence(timeout:6))
        shot(app, "02-dsh-server-web-offline")
        tap("web.close")
        tap("web.mac")
        XCTAssertTrue(app.buttons["web.close"].waitForExistence(timeout:6))
        shot(app, "02-dsh-mac-web-offline")
        tap("web.close")
        tapDock(app, "circle.grid.2x2.fill")
        tap("web.hermes")
        XCTAssertTrue(app.buttons["web.close"].waitForExistence(timeout:6))
        shot(app, "02-hermes-web-offline")
        tap("web.close")
    }
    @MainActor func testScrollPositionSurvivesTabSwitch() {
        let app = openScene("long")
        let feed = app.scrollViews.firstMatch
        XCTAssertTrue(feed.waitForExistence(timeout:6))
        feed.swipeDown()
        feed.swipeDown()
        feed.swipeDown()
        let candidates = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "FixtureAnchor ")).allElementsBoundByIndex.filter { $0.isHittable }.map(\.label)
        XCTAssertFalse(candidates.isEmpty)
        shot(app, "02-long-scroll-before")
        tapDock(app, "circle.grid.2x2.fill")
        tapDock(app, "person.2")
        let expectation = NSPredicate { _, _ in candidates.contains { app.staticTexts[$0].firstMatch.isHittable } }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: expectation, object: nil)], timeout: 6)
        XCTAssertEqual(result, .completed, "Tab switch should restore a previously visible anchor rather than jump to bottom")
        shot(app, "02-long-scroll-restored")
    }
    @MainActor func testDotControlsAndDraft() {
        let app = openScene("empty")
        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout:6), id)
            XCTAssertTrue(button.isHittable, id)
            button.tap()
        }
        tap("chat.drawer")
        XCTAssertTrue(app.buttons["Hermes 原版网页，不受本机隐私锁保护"].waitForExistence(timeout:8), "The independent web privacy warning must be available")
        shot(app, "02-dot-drawer")
        tap("drawer.close")
        tap("chat.avatar")
        XCTAssertTrue(app.navigationBars["形象"].waitForExistence(timeout:8), "Top avatar must open FaceStudio directly")
        XCTAssertTrue(app.buttons["avatar.save"].waitForExistence(timeout:8))
        shot(app, "02-dot-avatar-direct")
        let cancelAvatar = app.navigationBars["形象"].buttons.firstMatch
        XCTAssertTrue(cancelAvatar.isHittable && cancelAvatar.identifier != "avatar.save", "Avatar has independent cancel")
        cancelAvatar.tap()
        tap("chat.engine")
        shot(app, "02-engine-picker")
        tap("关闭")
        tap("chat.more")
        XCTAssertTrue(app.buttons["简报与记忆"].waitForExistence(timeout:8), "Briefing remains a separate menu entry")
        shot(app, "02-dot-more")
        tap("设置")
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout:6))
        tap("关闭")
        tap("composer.attach")
        shot(app, "02-composer-attachments")
        tap("展开编辑器")
        let editor = app.textViews["composer.expandedText"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout:6))
        editor.tap()
        editor.typeText("unsent draft")
        shot(app, "03-expanded-editor")
        tap("完成")
        let composer = app.descendants(matching: .any)["composer.text"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout:6))
        XCTAssertTrue((composer.value as? String ?? "").contains("unsent draft"))
        shot(app, "02-composer-draft")
        // Navigation and glass must not discard the unsent draft. If the keyboard
        // is up, dismiss it through an existing non-editable header before switching.
        if app.keyboards.firstMatch.exists { app.buttons["chat.engine"].tap(); tap("关闭") }
        XCTAssertTrue(app.buttons["dock.circle.grid.2x2.fill"].isHittable, "Dock must be accessible when keyboard is dismissed")
        do {
            tapDock(app, "circle.grid.2x2.fill")
            tapDock(app, "person.2")
            XCTAssertTrue((composer.value as? String ?? "").contains("unsent draft"))
        }
    }
}
SWIFT
cat >>project.yml <<'YAML'
  ControlTests:
    type: bundle.ui-testing
    platform: iOS
    sources: [ControlTests]
    settings:
      base:
        GENERATE_INFOPLIST_FILE: YES
        PRODUCT_BUNDLE_IDENTIFIER: com.tianshu.nexus.syntheticpreview.controltests
        TEST_TARGET_NAME: Nexus
    dependencies:
      - target: Nexus
schemes:
  Nexus:
    build:
      targets:
        Nexus: all
    test:
      targets: [ControlTests]
YAML
xcodegen generate
# Pick a runtime/device type from the installed available templates, but create
# our own emulator (fresh Keychain, sandbox, preferences, WebKit stores).
read -r RUNTIME TYPE < <(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
choices = [(r,d) for r,ds in devices.items() if "iOS-26" in r for d in ds if "iPhone" in d["name"] and d.get("deviceTypeIdentifier")]
if not choices: raise SystemExit("No iOS 26 iPhone template installed")
r,d = next(((r,d) for r,d in choices if "Pro Max" in d["name"]),choices[0])
print(r,d["deviceTypeIdentifier"])
')
UDID=$(xcrun simctl create "Nexus Synthetic Preview $$" "$TYPE" "$RUNTIME")
xcrun simctl boot "$UDID"
xcrun simctl bootstatus "$UDID" -b
xcrun simctl status_bar "$UDID" override --time "9:41" --batteryLevel 100 --cellularBars 4 --wifiBars 3
{
    echo "fixture=synthetic only; no real account or backend"
    echo "simulator=$UDID"
    echo "runtime=$RUNTIME"
    echo "device_type=$TYPE"
    echo "source=$SOURCE_SHA"
    echo "mode=$MODE"
    echo "appearances=$APPEARANCES"
    xcodebuild -version
} > "$OUT/environment.txt"
xcodebuild -quiet -project Nexus.xcodeproj -scheme Nexus -configuration Debug \
    -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath sim \
    -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO build-for-testing
failed=0
for appearance in $APPEARANCES; do
    xcrun simctl ui "$UDID" appearance "$appearance"
    result="$OUT/$appearance.xcresult"
    mkdir -p "$OUT/$appearance"
    # Artifacts even when assertions fail. An image alone is not a test pass.
    run_tests() {
        xcodebuild -project Nexus.xcodeproj -scheme Nexus -configuration Debug \
            -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath sim \
            -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO -resultBundlePath "$result" \
            "$@" test-without-building
    }
    if [ "$RECORD_DOCK" = 1 ]; then
        xcrun simctl io "$UDID" recordVideo --codec=h264 "$OUT/dock-$appearance.mov" &
        RECORDER_PID=$!
        sleep 2
    fi
    run_selected() {
        case "$MODE" in
            web) run_tests -only-testing:ControlTests/TapTests/testDuplexEntry;;
            smoke) run_tests -only-testing:ControlTests/TapTests/testCriticalRoutes -only-testing:ControlTests/TapTests/testDrawerMotion;;
            dock-accessibility) run_tests -only-testing:ControlTests/TapTests/testDockAccessibilityFallback -only-testing:ControlTests/TapTests/testDrawerAccessibilityFallback;;
            *) run_tests;;
        esac
    }
    if run_selected 2>&1 | tee "$OUT/$appearance-test.log"; then
        echo "$appearance: passed" >> "$OUT/results.txt"
    else
        echo "$appearance: failed" >> "$OUT/results.txt"
        failed=1
    fi
    if [ "$RECORD_DOCK" = 1 ]; then
        stop_recording
        if [ ! -s "$OUT/dock-$appearance.mov" ]; then
            echo "$appearance: dock motion recording missing" >> "$OUT/results.txt"
            failed=1
        fi
    fi
    # Xcode 16+ structured result commands; preserve each separately even
    # when XCTest failed. These include exact failed test IDs and issues.
    for kind in summary tests; do
        if ! xcrun xcresulttool get test-results "$kind" --path "$result" > "$OUT/$appearance-test-$kind.json" 2> "$OUT/$appearance-test-$kind.stderr"; then
            echo "$appearance: xcresult $kind export failed" >> "$OUT/results.txt"
            failed=1
        fi
    done
    # Optional detailed activity report for the one selected smoke run;
    # summary/tests remain mandatory and retain the original test status.
    case "$MODE" in
        smoke) test_names="testCriticalRoutes testDrawerMotion";;
        dock-accessibility) test_names="testDockAccessibilityFallback testDrawerAccessibilityFallback";;
        *) test_names="";;
    esac
    for name in $test_names; do
        if ! xcrun xcresulttool get test-results activities --path "$result" --test-id "TapTests/$name()" > "$OUT/$appearance-$name-activities.json" 2> "$OUT/$appearance-$name-activities.stderr"; then
            echo "$appearance: optional activities export unavailable for $name" >> "$OUT/results.txt"
        fi
    done
    if ! xcrun xcresulttool export attachments --path "$result" --output-path "$OUT/$appearance"; then
        echo "$appearance: screenshot export failed" >> "$OUT/results.txt"
        failed=1
    fi
done
# Small evidence independent of the potentially hundreds-of-MB video and
# XCResult. Only explicitly synthetic diagnostics, no account or production.
python3 - "$OUT" <<'PYDIAG'
import pathlib, shutil, sys
root = pathlib.Path(sys.argv[1])
target = root / "diagnostics-small"
target.mkdir(exist_ok=True)
budget = 8 * 1024 * 1024
seen = []
candidates = []
for pattern in ("environment.txt", "results.txt", "*-test-summary.json", "*-test-tests.json",
                "*/manifest.json", "*/*.txt", "*/*.png"):
    candidates.extend(sorted(root.glob(pattern)))
for src in candidates:
    if not src.is_file() or target in src.parents:
        continue
    rel = src.relative_to(root)
    dest = target / rel
    if dest.exists():
        continue
    size = src.stat().st_size
    if size > budget or size > 2 * 1024 * 1024:
        seen.append(f"omitted size {size}: {rel}")
        continue
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(src, dest)
    budget -= size
    seen.append(f"included {size}: {rel}")
(target / "files.txt").write_text("\n".join(seen) + "\n")
PYDIAG
echo "Synthetic preview results: $OUT"
exit "$failed"
