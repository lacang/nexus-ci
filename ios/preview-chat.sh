#!/bin/bash
# Run in a temporary project. The preview never launches the production
# app, reads a real user session, or contacts the Nexus/DSH servers.
set -euo pipefail
OUT="$PWD/previews"
mkdir -p "$OUT"
WORK=$(mktemp -d)
cp -R App Assets.xcassets NexusCore project.yml "$WORK/"
cd "$WORK"
cat > NexusCore/Sources/NexusCore/PreviewOnly.swift <<'SWIFT'
import SwiftUI
public struct StudioPreview: View {
    public init() {}
    public var body:some View { NavigationStack { FaceStudio() } }
}
public struct GalleryPreview: View {
    public init() {}
    public var body:some View { NavigationStack { NexusImagesView() } }
}
extension AppModel {
    public func openPreviewDrawer() { drawerOpen = true }
}
SWIFT
cat > App/NexusApp.swift <<'SWIFT'
import SwiftUI
import NexusCore

@main
struct PreviewApp: App {
    // The fixture uses a fresh simulator container, never production web origins.
    init() {
        for site in ["mac", "server", "hermes"] {
            UserDefaults.standard.set("https://127.0.0.1:9/", forKey: "nexus.mobile.site." + site)
        }
    }
    @StateObject var model = AppModel()
    var body: some Scene {
        WindowGroup {
            if CommandLine.arguments.contains("studio") { StudioPreview() }
            else if CommandLine.arguments.contains("gallery") { GalleryPreview() }
            else if CommandLine.arguments.contains("lock") { LockPreview() }
            else { MainTabs(model: model)
                .onAppear {
                    if !CommandLine.arguments.contains("quick") { model.selectedTab = .dot }; model.dotLoaded = true
                    if CommandLine.arguments.contains("harness") { model.openDSHWebHub() }
                    model.chatSessions["hermes"] = []
                    if CommandLine.arguments.contains("message") {
                        model.dotMessages = [
                            ChatMessage(role: "user", text: "这包曼特宁，36 克豆子怎么冲？"),
                            ChatMessage(role: "assistant", text: "先试试 **87°C、540 克水**。你的聪明杯一次放不下，分两次冲，每次用 18 克粉。\n\n**第一步，磨豆**\nC40 先用 22 格。滤纸冲洗好，关上底阀。\n\n**第二步，浸泡**\n加 270 克水，轻轻搅拌，让粉全部浸湿。等 3 分钟，打开底阀放液。\n\n**第三步，试味**\n两杯混合后先尝一口。觉得太浓，再每次加 20 克水，尝到喜欢的浓度就停。")
                        ]
                    }
                    if CommandLine.arguments.contains("long") {
                        model.dotSessionId = "fixture-scroll"
                        model.dotMessages = (0..<40).map { i in ChatMessage(role: "assistant", text: "FixtureAnchor " + String(i) + " — " + String(repeating: "synthetic paragraph ", count: 9), ts: i + 1) }
                    }
                    if CommandLine.arguments.contains("drawer") { model.openPreviewDrawer() }
                } }
        }
    }
}
SWIFT
mkdir -p ControlTests
cat >ControlTests/TapTests.swift <<'SWIFT'
import XCTest
final class TapTests:XCTestCase {
    @MainActor func testHome() {
        let app = XCUIApplication()
        app.launchArguments = ["quick","-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN"]
        app.launch()
        func tap(_ id:String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout:6),id)
            XCTAssertTrue(button.isHittable,id)
            button.tap()
        }
        tap("home.history")
        tap("关闭")
        tap("home.more")
        tap("重命名")
        tap("完成")
        tap("home.new")
        tap("取消")
        tap("home.model")
        tap("取消")
        tap("dock.circle.grid.2x2.fill")
        XCTAssertTrue(app.buttons["hub.arrange"].waitForExistence(timeout:5))
        tap("dock.house")
        tap("dock.person.2")
        tap("dot.model")
        tap("取消")
        tap("dock.terminal")
        tap("web.server")
        tap("web.close")
        tap("web.mac")
        tap("web.close")
        tap("dock.circle.grid.2x2.fill")
        tap("web.hermes")
        tap("web.close")
    }
    @MainActor func testScrollPositionSurvivesTabSwitch() {
        let app = XCUIApplication()
        app.launchArguments = ["long","-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN"]
        app.launch()
        let feed = app.scrollViews.firstMatch
        XCTAssertTrue(feed.waitForExistence(timeout:6))
        feed.swipeDown()
        feed.swipeDown()
        feed.swipeDown()
        let candidates = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "FixtureAnchor ")).allElementsBoundByIndex.filter { $0.isHittable }.map(\.label)
        XCTAssertFalse(candidates.isEmpty)
        app.buttons["dock.circle.grid.2x2.fill"].tap()
        app.buttons["dock.person.2"].tap()
        let expectation = NSPredicate { _, _ in candidates.contains { app.staticTexts[$0].firstMatch.isHittable } }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: expectation, object: nil)], timeout: 6)
        XCTAssertEqual(result, .completed, "Tab switch should restore a previously visible anchor rather than jump to bottom")
    }
    @MainActor func testDotControlsAndDraft() {
        let app = XCUIApplication()
        app.launchArguments = ["empty","-AppleLanguages","(zh-Hans)","-AppleLocale","zh_CN"]
        app.launch()
        func tap(_ id: String) {
            let button = app.buttons[id].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout:6), id)
            XCTAssertTrue(button.isHittable, id)
            button.tap()
        }
        tap("chat.drawer")
        tap("drawer.close")
        tap("chat.engine")
        tap("关闭")
        tap("chat.more")
        tap("设置")
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout:6))
        tap("关闭")
        tap("composer.attach")
        tap("展开编辑器")
        let editor = app.textViews["composer.expandedText"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout:6))
        editor.tap()
        editor.typeText("unsent draft")
        tap("完成")
        let composer = app.descendants(matching: .any)["composer.text"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout:6))
        XCTAssertTrue((composer.value as? String ?? "").contains("unsent draft"))
        // Navigation and the glass layer must not discard the unsent draft.
        if app.buttons["dock.circle.grid.2x2.fill"].isHittable {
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
        PRODUCT_BUNDLE_IDENTIFIER: com.tianshu.nexus.controltests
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
UDID=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; ds=[d for r,l in json.load(sys.stdin)["devices"].items() if "iOS-26" in r for d in l if "iPhone" in d["name"]]; print(next((d for d in ds if "Pro Max" in d["name"]),ds[0])["udid"])')
xcrun simctl boot "$UDID" || xcrun simctl bootstatus "$UDID"
xcodebuild -quiet -project Nexus.xcodeproj -scheme Nexus -configuration Debug \
    -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath sim CODE_SIGNING_ALLOWED=NO build
xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" sim/Build/Products/Debug-iphonesimulator/Nexus.app
xcrun simctl status_bar "$UDID" override --time "9:41" --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
for scene in lock harness quick empty message drawer studio gallery dark; do
    if [ "$scene" = dark ]; then xcrun simctl ui "$UDID" appearance dark; fi
    xcrun simctl launch --terminate-running-process "$UDID" com.tianshu.nexus "$scene" -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN
    sleep 4
    xcrun simctl io "$UDID" screenshot "$OUT/$scene.png"
done
xcrun simctl ui "$UDID" appearance light
xcodebuild -quiet -project Nexus.xcodeproj -scheme Nexus -configuration Debug -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath sim -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test
