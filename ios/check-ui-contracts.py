#!/usr/bin/env python3
"""Static UI contract checks (not a substitute for XCTest/real-device validation).
Run from repository root: python3 ios/check-ui-contracts.py
"""
from pathlib import Path

BASE = Path(__file__).resolve().parent / "NexusCore" / "Sources" / "NexusCore"
def source(name):
    return (BASE / name).read_text(encoding="utf-8")

def check(label, condition):
    if not condition:
        raise AssertionError(label)
    print("PASS", label)

glass = source("NexusFeatureHub.swift")
design = source("DesignSystem.swift")
root = source("RootView.swift")
chat = source("ChatShell.swift")
settings = source("SettingsView.swift")
project = source("ProjectsView.swift")
models = source("ModelPanel.swift")
shared = source("SharedViews.swift")
glyph = source("NexusGlyph.swift")
dock = source("NexusGlassDock.swift")
route = source("NexusDockPolicy.swift")
model = source("AppModel.swift")
appearance = source("NexusAppearanceValues.swift")
backdrop = source("Identity.swift")
web = source("DSHMobileView.swift")
global_search = source("NexusGlobalSearchView.swift")
workbench = source("NexusWorkbenchView.swift")

check("noninteractive glass background", "decorativeSurface\n                    .allowsHitTesting(false)" in glass)
check("noninteractive outline", "shape.strokeBorder" in glass and glass.count(".allowsHitTesting(false)") >= 2)
check("system reduce transparency and solid fallback", "accessibilityReduceTransparency" in glass and "intensity == 0" in glass)
check("native glass availability", "#available(iOS 26.0, *)" in glass and "glassEffect(.regular" in glass)
check("clear glass contrast substrate", "glassEffect(.clear" in glass and "nexusSurface.opacity(0.40)" in glass)
check("native haptic press style", "NexusPressStyle: ButtonStyle" in design and "Haptics.tick()" in design and "configuration.isPressed" in design)
check("respect reduced motion and quiet taps", "reduceAppMotion" in design and "quietTaps" in design)
check("44-point icon target", "let control: CGFloat = 44" in design and "minWidth: NexusRadius.control" in design)
check("drawer isolates underlying hit area", ".allowsHitTesting(!model.drawerOpen)" in root)
# Follow the native Button -> enum -> root switch, not the removed inline labels.
dock_routes = root.split("private var dock: some View",1)[1].split("private var pages: some View",1)[0]
def action(case):
    return dock_routes.split("case ."+case+":",1)[1].split("case .",1)[0]
check("four dock routes in approved order",
      all(f'case .{k}: return "{v}"' in route for k,v in
          (("agent","Dot"),("home","短会话"),("dsh","智能体工作台"),("features","功能中心"))) and
      route.index("case agent =") < route.index("case home =") < route.index("case dsh =") < route.index("case features =") and
      "ForEach(NexusDockDestination.allCases)" in dock and "return Button {" in dock and "select(item)" in dock and
      "NexusGlassDock(selection: dockSelection" in dock_routes and
      "model.openShortConversation()" in action("home") and "selectedTab = .dot; quick = true" in model and
      "model.selectedTab = .dot" in action("agent") and
      "didSet { quick = false; showNativeWorkbench = false }" in model and
      "model.openNativeWorkbench()" in action("dsh") and "model.openDSHWebHub()" not in action("dsh") and
      "model.openFeatureHub()" in action("features") and "workbench: model.showNativeWorkbench" in root)
check("one selected glass and integrated rail", "Color.clear.nexusControlGlass(radius: 30" not in dock and
      "NexusDockGlassMotion" in dock and "dragStretch" in dock)
check("short-only drawer and global search",
      all(f'row("{label}"' in chat for label in ("首页","Dot","Agent","更多")) and
      "model.chatSessions[" not in chat.split("struct ChatDrawer: View",1)[1].split("/// Native detail screens",1)[0] and
      "NexusGlobalSearchNavigation.shared.presented=true" in chat and "NexusGlobalSearchView(model:model)" in root)
check("dock text default off", '@AppStorage("nexus.dockLabels") private var dockLabels = false' in root)
check("keyboard hides dock while native Agent workspace retains it",
      "if !keyboardVisible { dock.transition(.identity) }" in root and "if workbench { return .dsh }" in route and
      "keyboardDidHideNotification" in root and "settled:false" in root and "settled:true" in root and
      "NexusDockKeyboardPolicy.visibility" in root and "keyboardWillHideNotification" not in root)
check("third tab opens native Agent workspace and contextual control opens original web cover",
      "MobileWorkspace(model:model)" not in root and ".fullScreenCover(item:$model.webSite)" in root and
      "NexusWorkbenchView(model:model)" in root and "MobileWebScreen(model:model,browser:page)" in root and
      "model.openDSHWebHub(agent:filterAgent)" in workbench and "workbench.web" in workbench and
      "openWeb(MobileSite.workbenchSite(agent:agent) ?? MobileWorkspaceLastSite.last)" in model and
      "guard webSite==nil else{return}" in model and "if model.showNativeWorkbench && model.webSite != nil {return}" in workbench)
check("original three-web tab switching and prior-site restoration preserved",
      "ForEach([MobileSite.hermes,.server,.mac])" in web and "MobileWorkspaceLastSite.remember($0)" in web and
      "model.mobile.pages[selected ?? browser.site]" in web and "Button { dismiss() }" in web and
      'Button("其他 DSH 节点")' in web)
check("sidebar and third dock reach same native workspace; exact global search preserved",
      'row("Agent","terminal",active:model.showNativeWorkbench){model.openNativeWorkbench()}' in chat and
      "model.openNativeWorkbench()" in action("dsh") and "selectedTab = .chat\n        nativeWorkbenchInitialAgent=agent\n        showNativeWorkbench=true" in model and
      "model.openNativeWorkbench()" in global_search and "applyInitialAgent();applySearchTarget()" in workbench)
check("removed feature hub web duplicate and saved unavailable registry entries",
      'case .hermes:' not in glass and 'model.openWeb(.hermes)' not in glass and
      "available.contains($0)" in glass)
check("DSH and Codex startup open the native filtered workspace; explicit deep link wins",
      'case .dsh: selectedEngine = .dsh;openNativeWorkbench(agent:"dsh")' in model and
      'case .dshMac: selectedEngine = .dshmac;openNativeWorkbench(agent:"dsh-mac")' in model and
      'case .codex: selectedEngine = .codex;openNativeWorkbench(agent:"codex")' in model and
      "applyInitialAgent();applySearchTarget()" in workbench and
      "showDSHWebHub=false // a valid explicit launch route wins" in model)
check("native biometric unlock", "model.unlockWithBiometrics()" in root and '"unlock.faceid"' in root)
check("stable chat editor identity", ".id(streaming)" not in chat and '"composer.text"' in chat)
check("send and stop differentiated", '"composer.stop" : "composer.send"' in chat and 'streaming ? "stop.fill" : "arrow.up"' in chat)
check("explicit long editor entry", '"展开编辑器"' in chat and 'TextEditor(text: $text)' in chat)
check("explicit image paste entry", "UIPasteboard.general.image" in chat and 'Label("粘贴图片"' in chat)
check("empty draft guard before editing past message", "if model.dotDraft.isEmpty { model.dotDraft = text }" in chat)
check("scroll user control", "following = false" in chat and '"chat.latest"' in chat)
check("model choices based on capabilities", "levels[choice.provider]?[choice.model]" in models and "levelsProblem" in models)
check("no fake count for unknown project data", "p.capabilities?.count" in project and 'Text("未获取")' in design)
check("feature favorites persist", 'nexus.favoriteTools' in glass and "toggleFavorite" in glass)
check("feature ordering persists", "nexus.toolOrder" in glass and "swapAt" in glass)
check("display controls connected", all(f'nexus.{name}' in settings for name in ("glassIntensity", "reduceMotion", "readingSize", "readingSpacing", "dockLabels")))
check("conversation anchors are RAM-only", "enum ConversationScrollMemory" in chat and "private static var anchors" in chat)
check("restore stable position on history refresh", "anchor.resolve(in: messages)" in chat and "visualID(index)" in chat)
check("manual reading does not auto-follow server UUID changes", "messages.count > previousCount" in chat and "if !following" in chat)
check("position metadata and rating ledger cleared on logout", "ConversationScrollMemory.clear(); NexusLocalRatings.clear()" in root)
check("local rating stores digest not transcript", "SHA256.hash" in design and "nexus.localReplyRatings.v1" in design and "dictionary(forKey: storage)" in design)
check("bounded token highlighting", "NexusCodeHighlight" in design and "code.utf16.count <= 40_000" in design)
check("attachment animation honors Reduce Motion", ".animation((reduceMotion || reduceAppMotion) ? nil" in chat and "value: model.dotPhotos.count" in chat)
check("raw audio requires authenticated same-session server whitelist", "allowed_extensions?.contains" in chat and '$0.lowercased() == ".m4a"' in chat and "audioAllowedSession == sid" in chat)
check("audio preview user-initiated and bounded", 'case "audio":' in shared and "AVAudioPlayer(data: data)" in shared and "size <= 10_000_000" in shared and "stopPlayback()" in shared)
check("original core glyphs use normalized geometry", "NexusGlyphPath: Shape" in glyph and "min(rect.width, rect.height) / 24" in glyph and "lineCap: .round" in glyph)
check("dock uses measured native symbols and reusable 44pt controls retain normalized glyphs", "Image(systemName: item.rawValue)" in dock and "NexusDockRailGeometry.selectionWidth" in dock and "NexusGlyph(symbol: symbol" in design and "minWidth: NexusRadius.control" in design)
check("audio append must explicitly acknowledge acceptance", "audioReceiver: ((Data) -> Bool)?" in chat and "return false" in chat and "return true" in chat)
check("custom theme is validated and reversible", "text.utf8.count == 6" in appearance and
      "color(hex) ?? NexusThemePalette.preset(preset).color" in appearance and "save(\"\")" in appearance and
      "NexusThemePalette.controlAccent(preset:accentIndex,customHex:customAccent" in root and "hex:customAccent" in backdrop)
check("motion intensity affects true dock and drawer controls", "NexusAppearanceValues.dockSeconds(navMotion)" in dock and
      "policy.animated ?" in dock and "drawerMotionEnabled ?" in root and
      "NexusAppearanceValues.drawerSeconds(navMotion) + 0.06" in root and ".disabled(reduceMotion || systemReducedMotion)" in settings)
print("45 static UI contracts checked; runtime acceptance still requires XCTest and device.")
