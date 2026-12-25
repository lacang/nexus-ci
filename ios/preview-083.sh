#!/bin/bash
# 0.8.3 synthetic-state simulator preview; never contacts Nexus/Hermes/DSH servers.
set -euo pipefail
OUT="$PWD/previews083"
mkdir -p "$OUT"
WORK=$(mktemp -d)
cp -R App Assets.xcassets NexusCore Modules Widgets project.yml "$WORK/"
cd "$WORK"
# --- preview-only patches in temp copy (never committed) ---
python3 - <<'PY'
from pathlib import Path
import re
# expose preview-only state setters
p=Path('NexusCore/Sources/NexusCore/DSH/DSHInstanceStore.swift'); s=p.read_text()
for f in ('instances','activeID','statuses','issues'):
    s=s.replace(f'@Published public private(set) var {f}', f'@Published public var {f}')
    s=s.replace(f'@Published private(set) var {f}', f'@Published public var {f}')
p.write_text(s)
p=Path('Modules/NexusHermesKit/Sources/NexusHermesKitUI/State/HermesWorkspaceModel.swift'); s=p.read_text()
old='    public var hasClient: Bool { client != nil }'
assert old in s
s=s.replace(old,'    @Published public var previewForceClient = false\n    public var hasClient: Bool { client != nil || previewForceClient }')
p.write_text(s)
# disable network tasks for preview
patches=[
 ('NexusCore/Sources/NexusCore/ChatView.swift', '.task { await model.onChatAppear() }', '.task { }'),
 ('Modules/NexusHermesKit/Sources/NexusHermesKitUI/HermesWorkspaceView.swift', '.task {\n                await model.configure(defaultServerURL: defaultServerURL)\n                await model.consumePendingDeepLink(from: deepLinkRouter)\n            }', '.task { }'),
 ('Modules/NexusHermesKit/Sources/NexusHermesKitUI/Sessions/HermesSessionsView.swift', 'await model.refreshSessions()', '()'),
 ('Modules/NexusHermesKit/Sources/NexusHermesKitUI/Conversation/HermesConversationView.swift', '.task {\n            guard !didOpen else { return }\n            didOpen = true\n            await model.openSession(sessionID)\n        }', '.task { }'),
 ('NexusCore/Sources/NexusCore/DSH/DSHConsoleView.swift', '.task(id: sessionKey) {\n            updateSession()\n        }', '.task { }'),
 ('Modules/NexusHermesKit/Sources/NexusHermesKitUI/Conversation/VoiceCallView.swift', '.onAppear { Task { await controller.start() } }', '.onAppear { }'),
 ('NexusCore/Sources/NexusCore/TasksView.swift', '.task { await model.refreshTasksV2() }', '.task { }'),
 ('NexusCore/Sources/NexusCore/DSHHubView.swift', '.task(id: store.activeID) {\n                prewarmActiveInstanceIfNeeded()\n            }', '.task { }'),
]
for rel,old,new in patches:
    p=Path(rel); s=p.read_text(); assert old in s, (rel, old[:40]); p.write_text(s.replace(old,new))
# remove preBuildScripts (NexusSelfTest) from preview project
p=Path('project.yml'); s=p.read_text()
s=re.sub(r'    preBuildScripts:\n(?:      .*\n)+?(?=    info:)', '', s)
assert 'preBuildScripts' not in s
p.write_text(s)
PY
cat > NexusCore/Sources/NexusCore/PreviewOnly083.swift <<'SWIFT'
import SwiftUI
import NexusHermesKit
import NexusHermesKitUI
import NexusDesignTokens

public struct Preview083Root: View {
    @ObservedObject var model: AppModel
    let scene: String
    public init(model: AppModel, scene: String) { self.model = model; self.scene = scene }

    public var body: some View {
        Group {
            switch scene {
            case "chat-disconnected": ChatRootView(model: model)
            case "chat-connected": HermesConversationView(model: HermesWorkspaceModel.shared, sessionID: "preview-s1")
            case "dsh-hub": DSHHubView(model: model)
            case "briefing": DotView(model: model)
            case "tasks": TasksView(model: model)
            case "resources": ResourceHubView(model: model)
            case "settings": SettingsView(model: model)
            case "onboarding": OnboardingView(onDone: {}, onConnectHermes: {}, onPairDSH: {})
            case "dsh-console": DSHConsoleView(store: DSHInstanceStore.shared)
            case "voice-call": VoiceCallView(model: HermesWorkspaceModel.shared, sessionID: "preview-s1")
            case "sheet": HermesConnectionSheet(model: HermesWorkspaceModel.shared)
            case "dark": HermesConversationView(model: HermesWorkspaceModel.shared, sessionID: "preview-s1")
            default: ChatRootView(model: model)
            }
        }
    }

    @MainActor public static func configure(model: AppModel, scene: String) {
        model.booting = false
        model.authenticated = true
        model.locked = false
        model.selectedEngine = .hermes
        model.selectedTab = .chat
        model.dotLoaded = true
        let hermes = HermesWorkspaceModel.shared
        hermes.previewForceClient = (scene != "chat-disconnected" && scene != "sheet")
        hermes.serverURL = "https://hermes.preview.invalid"
        hermes.defaultServerURL = "https://hermes.preview.invalid"
        hermes.sessions = [
            SessionSummary(id: "preview-s1", title: "周末咖啡计划", source: "hermes", model: "deepseek-chat", messageCount: 4, preview: "手冲参数与器具建议"),
            SessionSummary(id: "preview-s2", title: "发布检查清单", source: "hermes", messageCount: 2, preview: "构建、校验与回滚")
        ]
        hermes.messagesBySession = [
            "preview-s1": [
                NexusHermesKit.ChatMessage(role: .user, text: "这包曼特宁，36 克豆子怎么冲？"),
                NexusHermesKit.ChatMessage(role: .assistant, text: "先试试 **87°C、540 克水**。你的聪明杯一次放不下，分两次冲，每次用 18 克粉。\n\n**第一步，磨豆**\nC40 先用 22 格。\n\n**第二步，浸泡**\n加 270 克水，轻轻搅拌，让粉全部浸湿。等 3 分钟，打开底阀放液。")
            ]
        ]
        hermes.activeSessionID = "preview-s1"
        hermes.draftsBySession = ["preview-s1": "再给我一个更快的方案"]
        let store = DSHInstanceStore.shared
        let i1 = DSHInstance(name: "家里的 Mac", origin: "https://mac.preview.invalid:443", needsPairing: false)
        let i2 = DSHInstance(name: "办公室 DSH", origin: "https://office.preview.invalid:443", needsPairing: true)
        store.instances = [i1, i2]
        store.activeID = i1.id
        store.statuses = [i1.id: .online, i2.id: .idle]
    }
}
SWIFT
cat > App/NexusApp.swift <<'SWIFT'
import SwiftUI
import NexusCore

@main
@MainActor
struct PreviewApp: App {
    @StateObject private var model: AppModel
    private let scene: String
    init() {
        let s = CommandLine.arguments.dropFirst().first ?? "chat-disconnected"
        let m = AppModel()
        Preview083Root.configure(model: m, scene: s)
        _model = StateObject(wrappedValue: m)
        scene = s
    }
    var body: some Scene {
        WindowGroup { Preview083Root(model: model, scene: scene) }
    }
}
SWIFT
xcodegen generate
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
d=json.load(sys.stdin)["devices"]
def pick(runtime_contains):
    ds=[x for r,l in d.items() if runtime_contains in r for x in l if "iPhone" in x["name"]]
    return next((x for x in ds if "Pro Max" in x["name"]), ds[0] if ds else None)
x=pick("iOS-26-2") or pick("iOS-26") or next((x for l in d.values() for x in l if "iPhone" in x["name"]), None)
print(x["udid"] if x else "")
')
test -n "$UDID"
xcrun simctl boot "$UDID" || xcrun simctl bootstatus "$UDID"
xcodebuild -project Nexus.xcodeproj -scheme Nexus -configuration Debug \
    -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath sim CODE_SIGNING_ALLOWED=NO STRING_CATALOG_GENERATE_SYMBOLS=NO build
xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" sim/Build/Products/Debug-iphonesimulator/Nexus.app
xcrun simctl status_bar "$UDID" override --time "9:41" --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
xcrun simctl ui "$UDID" appearance light || true
for scene in chat-disconnected chat-connected dsh-hub briefing tasks resources settings onboarding dsh-console voice-call sheet dark; do
    if [ "$scene" = "dark" ]; then xcrun simctl ui "$UDID" appearance dark; else xcrun simctl ui "$UDID" appearance light; fi
    xcrun simctl launch --terminate-running-process "$UDID" com.tianshu.nexus "$scene" -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN
    sleep 4
    xcrun simctl io "$UDID" screenshot "$OUT/$scene.png"
done
