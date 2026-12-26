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
case "$MODE" in smoke|full) ;; *) echo "NEXUS_PREVIEW_MODE must be smoke or full" >&2; exit 2;; esac
APPEARANCES="${NEXUS_PREVIEW_APPEARANCES:-$(if [ "$MODE" = smoke ]; then echo light; else echo light dark; fi)}"
case "$APPEARANCES" in light|dark|"light dark"|"dark light") ;; *) echo "Invalid preview appearances" >&2; exit 2;; esac
OUT="${NEXUS_PREVIEW_OUT:-$PWD/previews/$(date +%Y%m%d-%H%M%S)-$}"
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
SOURCE_SHA=$(git rev-parse HEAD 2>/dev/null || echo unavailable)
WORK=$(mktemp -d)
UDID=""
cleanup() {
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
        let allowed = Set(["login", "lock", "harness", "quick", "empty", "message", "long", "drawer", "studio", "gallery", "hub", "projects", "tasks", "devices"])
        scene = CommandLine.arguments.first(where: { allowed.contains($0) }) ?? "empty"
        let prefs = UserDefaults.standard
        // Assign before AppModel initializes or any retained WebKit object exists.
        prefs.set("https://127.0.0.1:9/nexus", forKey: "nexus.serverURL")
        prefs.set("合成资料：仅供界面验证，未读真实用户信息。", forKey: "personal.bio")
        prefs.set(false, forKey: "nexus.biometric")
        prefs.set(0, forKey: "appearance")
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
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "SYNTHETIC-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    @MainActor private func openScene(_ scene: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [scene, "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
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
    @MainActor func testCriticalRoutes() {
        let app = openScene("quick")
        assertRoute(app, "home.history", "quick-cold")
        shot(app, "01-quick-cold")
        tapVisible(app, "dock.terminal")
        assertRoute(app, "web.server", "harness-from-quick")
        assertRoute(app, "web.mac", "harness-mac")
        shot(app, "01-harness-from-quick")
        tapVisible(app, "dock.house")
        assertRoute(app, "home.history", "quick-return")
        shot(app, "01-quick-return")
        app.terminate()
        let harness = openScene("harness")
        assertRoute(harness, "web.server", "harness-cold")
        assertRoute(harness, "web.mac", "harness-cold-mac")
        shot(harness, "01-harness-cold")
        tapVisible(harness, "dock.person.2")
        assertRoute(harness, "chat.drawer", "dot-from-harness")
        shot(harness, "01-dot-from-harness")
        tapVisible(harness, "dock.circle.grid.2x2.fill")
        assertRoute(harness, "hub.arrange", "hub-from-dot")
        shot(harness, "01-hub-from-dot")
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
        tap("dock.circle.grid.2x2.fill")
        XCTAssertTrue(app.buttons["hub.arrange"].waitForExistence(timeout:5))
        tap("dock.house")
        tap("dock.person.2")
        tap("dot.model")
        tap("取消")
        tap("dock.terminal")
        tap("web.server")
        XCTAssertTrue(app.buttons["web.close"].waitForExistence(timeout:6))
        shot(app, "02-dsh-server-web-offline")
        tap("web.close")
        tap("web.mac")
        XCTAssertTrue(app.buttons["web.close"].waitForExistence(timeout:6))
        shot(app, "02-dsh-mac-web-offline")
        tap("web.close")
        tap("dock.circle.grid.2x2.fill")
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
        app.buttons["dock.circle.grid.2x2.fill"].tap()
        app.buttons["dock.person.2"].tap()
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
        tap("chat.engine")
        shot(app, "02-engine-picker")
        tap("关闭")
        tap("chat.more")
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
            tap("dock.circle.grid.2x2.fill")
            tap("dock.person.2")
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
        xcodebuild -quiet -project Nexus.xcodeproj -scheme Nexus -configuration Debug \
            -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath sim \
            -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO -resultBundlePath "$result" \
            "$@" test-without-building
    }
    if [ "$MODE" = smoke ]; then
        filter="-only-testing:ControlTests/TapTests/testCriticalRoutes"
    else
        filter=""
    fi
    run_selected() { if [ -n "$filter" ]; then run_tests "$filter"; else run_tests; fi; }
    if run_selected; then
        echo "$appearance: passed" >> "$OUT/results.txt"
    else
        echo "$appearance: failed" >> "$OUT/results.txt"
        failed=1
    fi
    if ! xcrun xcresulttool export attachments --path "$result" --output-path "$OUT/$appearance"; then
        echo "$appearance: screenshot export failed" >> "$OUT/results.txt"
        failed=1
    fi
done
echo "Synthetic preview results: $OUT"
exit "$failed"
