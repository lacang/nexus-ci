#!/usr/bin/env python3
"""Build46 keyboard/layout source regression contracts (not device UI acceptance)."""
from pathlib import Path
import json
import sys

folder = Path(__file__).resolve().parent / "NexusCore" / "Sources" / "NexusCore"
if "--stdin" in sys.argv:
    files = json.load(sys.stdin)
    def src(name): return files[name]
else:
    def src(name): return (folder / (name + ".swift")).read_text(encoding="utf-8")

root = src("RootView")
feed = src("ChatShell")
quick = src("QuickChat")
composer = src("NexusComposerOneGlass")
glass = src("NexusGlassControls")
dock = src("NexusGlassDock")
policy = src("NexusDockPolicy")
design = src("DesignSystem")
chat = src("ChatView")
feature = src("NexusFeatureHub")
shared = src("SharedViews")
web = src("DSHMobileView")
workbench = src("NexusWorkbenchView")
model = src("AppModel")
quick_composer = quick.split("var composer:some View", 1)[1].split("private func appendPhoto", 1)[0]
feed_body = feed.split("struct ConversationFeed: View", 1)[1].split("@MainActor struct ChatInput", 1)[0]
chat_input = feed.split("@MainActor struct ChatInput", 1)[1].split("private struct DotInput", 1)[0]
tile = feature.split("private func tile", 1)[1].split("struct NexusSchedulesView", 1)[0]
router = root.split("private var dock: some View", 1)[1].split("struct LaunchView", 1)[0]

checks = {
    "root inherited native interactive dismissal": root.count(".scrollDismissesKeyboard(.interactively)") >= 3,
    "native third-tab and sidebar share Agent workspace, contextual web cover remains": "case .dsh:\n                model.openNativeWorkbench()" in router and "NexusWorkbenchView(model:model)" in router and 'row("Agent","terminal",active:model.showNativeWorkbench){model.openNativeWorkbench()}' in feed and "model.openDSHWebHub(agent:filterAgent)" in workbench and "openWeb(MobileSite.workbenchSite(agent:agent) ?? MobileWorkspaceLastSite.last)" in model and ".fullScreenCover(item:$model.webSite)" in root,
    "dock stays on native Agent workspace and hides for attached keyboard only": "if !keyboardVisible { dock.transition(.identity) }" in root and "if workbench { return .dsh }" in policy,
    "dock prospective vs settled keyboard frame": "settled:false" in root and "settled:true" in root and "NexusDockKeyboardPolicy.visibility" in root,
    "dock waits for confirmed keyboard dismissal": "keyboardDidHideNotification" in root and "keyboardWillHideNotification" not in root,
    "dock visibility pure state policy": "occludesBottom || (!settled && previous)" in policy,
    "no parallel keyboard animation": "value: keyboardVisible" not in root,
    "chat feed native interactive drag including empty screen": ".scrollDismissesKeyboard(.interactively)" in feed_body and ".scrollBounceBehavior(.always, axes:.vertical)" in feed_body,
    "reading drag suppresses programmatic autoscroll": "readingDragActive" in feed_body and "guard following, !readingDragActive" in feed_body and "if following && !readingDragActive" in feed_body,
    "native feed does not resign first responder": "resignFirstResponder" not in feed_body,
    "editor uses native scroll dismissal": "TextEditor(text: $text)" in chat_input and ".scrollDismissesKeyboard(.interactively)" in chat_input,
    "shared editor preserves focus binding and single send action": ".focused($inputFocused)" in chat_input and "Button(action: sendOrFinish)" in chat_input and "NexusComposerLayout" in chat_input,
    "composer only one real glass": composer.count(".nexusControlGlass(") == 1 and "NexusComposerOneGlass" in chat_input,
    "composer margins not animated by keyboard events": "composerInset(keyboard:false)" in composer and "keyboardWillHideNotification" not in composer and "keyboardWillShowNotification" not in composer,
    "quick chat uses one glass and one compact composer with model selection": ".nexusControlGlass(" not in quick_composer and "composerTools" not in quick_composer and "ChatInput(" in quick_composer and "modelPicker:{picker=true}" in quick_composer and "attachmentTray" in chat_input,
    "quick model and reasoning remain reachable without a permanent technical row": 'accessibilityIdentifier("home.model")' in quick and "ModelPanel(model:model,dot:false,choice:RouteChoice(provider:q.provider,model:q.model,effort:q.effort))" in quick,
    "plain paper across dock and app": "Color.chatPaper.ignoresSafeArea()" in root and ".background(Color.chatPaper)" in dock and "Color.chatPaper" in glass,
    "dock one real native glass with gesture motion": "GlassEffectContainer" in dock and ".glassEffect(.regular" in dock and "NexusDockGlassMotion" in dock,
    "selected dock capsule neutral fallback": "Capsule().fill(selectionColor)" in dock and "selectionWidth" in dock and "selectionHeight" in dock and "nexusAccent.opacity(0.14)" not in dock,
    "drawer is plain surface rather than decorative glass": ".nexusControlGlass(radius: 0" not in root,
    "feature tiles no full-glass card": ".nexusGlass(" not in tile and "contentShape(Rectangle())" in tile,
    "shared surface/List keyboard policy": "scrollDismissesKeyboard(.interactively)" in glass and design.count(".scrollDismissesKeyboard(.interactively)") >= 2,
    "session input lists use interactive mode": chat.count(".scrollDismissesKeyboard(.interactively)") >= 3,
    "feature search and editing input surfaces": feature.count(".scrollDismissesKeyboard(.interactively)") >= 6,
    "password and files input lists dismiss interactively": shared.count(".scrollDismissesKeyboard(.interactively)") >= 2,
    "web shell uses UIKit native interactive mode": "web.scrollView.keyboardDismissMode = .interactive" in web,
}
for name, good in checks.items():
    print(("PASS " if good else "FAIL ") + name)
passed = sum(bool(v) for v in checks.values())
print(f"{passed}/{len(checks)} Build46 source regression checks")
sys.exit(0 if passed == len(checks) else 1)
