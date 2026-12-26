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

check("noninteractive glass background", "decorativeSurface\n                    .allowsHitTesting(false)" in glass)
check("noninteractive outline", "shape.strokeBorder" in glass and glass.count(".allowsHitTesting(false)") >= 2)
check("system reduce transparency and solid fallback", "accessibilityReduceTransparency" in glass and "intensity == 0" in glass)
check("native glass availability", "#available(iOS 26.0, *)" in glass and "glassEffect(.regular" in glass)
check("clear glass contrast substrate", "glassEffect(.clear" in glass and "nexusSurface.opacity(0.40)" in glass)
check("native haptic press style", "NexusPressStyle: ButtonStyle" in design and "Haptics.tick()" in design and "configuration.isPressed" in design)
check("respect reduced motion and quiet taps", "reduceAppMotion" in design and "quietTaps" in design)
check("44-point icon target", "let control: CGFloat = 44" in design and "minWidth: NexusRadius.control" in design)
check("drawer isolates underlying hit area", ".allowsHitTesting(!model.drawerOpen)" in root)
check("four dock routes", all(f'dockButton("{title}"' in root for title in ("首页", "智能体", "DSH", "功能中心")))
check("dock text default off", '@AppStorage("nexus.dockLabels") private var dockLabels = false' in root)
check("keyboard hides dock", "if !keyboardVisible { dock }" in root and "keyboardWillHideNotification" in root)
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
check("dock and reusable 44pt controls use original core glyphs", "NexusGlyph(symbol: symbol" in root and "NexusGlyph(symbol: symbol" in design)
check("audio append must explicitly acknowledge acceptance", "audioReceiver: ((Data) -> Bool)?" in chat and "return false" in chat and "return true" in chat)
print("36 static UI contracts checked; runtime acceptance still requires XCTest and device.")
