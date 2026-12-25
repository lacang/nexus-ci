#!/bin/bash
set -uo pipefail
ROOT="$PWD"
OUT="$ROOT/previews083"
mkdir -p "$OUT"
BUILD_LOG="$ROOT/build-shell.log"
FIXTURE_LOG="$ROOT/fixture.log"
rm -f "$OUT"/*.png "$FIXTURE_LOG" "$ROOT/toolchain.txt"
WORK=$(mktemp -d)
cp -R App Assets.xcassets NexusCore Modules Widgets UITests project.yml "$WORK/"
cp PreviewOnlyShell.swift "$WORK/NexusCore/Sources/NexusCore/PreviewOnlyShell.swift"
cp preview_fixture.py "$WORK/preview_fixture.py"
cd "$WORK"

python3 - <<'PY'
from pathlib import Path
import re

# --- temp-copy preview patches (never committed to the app repo) ---
# 1) remove CI prebuild self-test script from generated project
p=Path('project.yml'); s=p.read_text()
s=re.sub(r'    preBuildScripts:\n(?:      .*\n)+?(?=    info:)', '', s)
assert 'preBuildScripts' not in s
p.write_text(s)

# 2) expose preview-only state
p=Path('NexusCore/Sources/NexusCore/DSH/DSHInstanceStore.swift'); s=p.read_text()
for f in ('instances','activeID','statuses','issues'):
    s=s.replace(f'@Published public private(set) var {f}', f'@Published public var {f}')
    s=s.replace(f'@Published private(set) var {f}', f'@Published public var {f}')
# keychain -> UserDefaults for simulator preview determinism
start=s.index('public enum DSHKeychain {')
end=s.index('// MARK: - Website data isolation')
s=s[:start]+'''public enum DSHKeychain {
    private static let prefix = "preview.dsh.pair."
    @discardableResult
    public static func savePairURL(_ url: URL, for instanceID: UUID) -> Bool {
        UserDefaults.standard.set(url.absoluteString, forKey: prefix + instanceID.uuidString)
        return true
    }
    public static func pairURL(for instanceID: UUID) -> URL? {
        UserDefaults.standard.string(forKey: prefix + instanceID.uuidString).flatMap(URL.init(string:))
    }
    public static func delete(for instanceID: UUID) {
        UserDefaults.standard.removeObject(forKey: prefix + instanceID.uuidString)
    }
    public static func deleteAll() {}
}

'''+s[end:]
# preview: avoid WKWebsiteDataStore.remove during App.init (needs WebKit runloop)
s=s.replace('''    public static func remove(storeID: UUID) {
        WKWebsiteDataStore.remove(forIdentifier: storeID) { _ in }
    }''','''    public static func remove(storeID: UUID) {
        // preview: no-op to avoid WebKit WebsiteDataStoreIO crash before runloop init
    }''')
p.write_text(s)

p=Path('Modules/NexusHermesKit/Sources/NexusHermesKitUI/State/HermesWorkspaceModel.swift'); s=p.read_text()
old='    public var hasClient: Bool { client != nil }'
assert old in s
s=s.replace(old,'    @Published public var previewForceClient = false\n    public var hasClient: Bool { client != nil || previewForceClient }')
p.write_text(s)

# 3) disable network tasks in preview
patches=[
 ('NexusCore/Sources/NexusCore/ChatView.swift', '.task { await model.onChatAppear() }', '.task { }'),
 ('Modules/NexusHermesKit/Sources/NexusHermesKitUI/HermesWorkspaceView.swift', '.task {\n                await model.configure(defaultServerURL: defaultServerURL)\n                await model.consumePendingDeepLink(from: deepLinkRouter)\n            }', '.task { }'),
 ('Modules/NexusHermesKit/Sources/NexusHermesKitUI/Conversation/HermesConversationView.swift', '.task {\n            guard !didOpen else { return }\n            didOpen = true\n            await model.openSession(sessionID)\n        }', '.task { }'),
 ('NexusCore/Sources/NexusCore/DSHHubView.swift', '.task(id: store.activeID) {\n                prewarmActiveInstanceIfNeeded()\n            }', '.task { }'),
 ('Modules/NexusHermesKit/Sources/NexusHermesKitUI/Settings/HermesAutomationsView.swift', '.task { await caps.loadAutomations() }', '.task { }'),
 ('Modules/NexusHermesKit/Sources/NexusHermesKitUI/Settings/HermesModelSettingsView.swift', '.task {\n            await caps.loadModels()\n            initializeSelection()\n        }', '.task { initializeSelection() }'),
 ('Modules/NexusHermesKit/Sources/NexusHermesKitUI/Settings/HermesSettingsView.swift', '.task {\n                caps.configure(http: workspace.currentHTTPClient)\n            }', '.task { }'),
]
for rel,old,new in patches:
    p=Path(rel); s=p.read_text()
    if old in s:
        p.write_text(s.replace(old,new))
    elif rel.endswith('HermesAutomationsView.swift'):
        s=s.replace('await caps.loadAutomations()', '')
        p.write_text(s)
    else:
        print('WARN patch not found', rel, old[:40])

# HermesSessionsView refresh -> no-op
p=Path('Modules/NexusHermesKit/Sources/NexusHermesKitUI/Sessions/HermesSessionsView.swift'); s=p.read_text()
s=s.replace('await model.refreshSessions()', '')
p.write_text(s)

# DSHServerView preview tasks
p=Path('NexusCore/Sources/NexusCore/DSHViews.swift'); s=p.read_text()
s=s.replace('''        .task {
            await consumePendingNativeRoute()
            if model.dshStatus == nil { await model.refreshDshServer() }
            if model.chatSessions[agent] == nil { await model.loadSessions(agent) }
            if let s = model.currentSessionId[agent] { await model.refreshDshSessionExtras(s) }
        }''', '''        .task {
            await consumePendingNativeRoute()
        }''')
p.write_text(s)

# 4) HermesWebCredentialStore -> UserDefaults in preview
p=Path('NexusCore/Sources/NexusCore/HermesWeb/HermesWebSupport.swift'); s=p.read_text()
start=s.index('public enum HermesWebCredentialStore {')
end=s.index('public enum HermesWebEndpoint {')
s=s[:start]+'''public enum HermesWebCredentialStore {
    private static let key = "preview.hermes.web.credentials"
    public static func load() -> HermesWebCredentials? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(HermesWebCredentials.self, from: data)
    }
    @discardableResult
    public static func save(_ credentials: HermesWebCredentials) -> Bool {
        guard let data = try? JSONEncoder().encode(credentials) else { return false }
        UserDefaults.standard.set(data, forKey: key)
        return true
    }
    public static func delete() { UserDefaults.standard.removeObject(forKey: key) }
}

'''+s[end:]
p.write_text(s)

# 5) WKOpenPanel -> auto staged file in preview (exercises real input->delegate->page upload)
p=Path('NexusCore/Sources/NexusCore/HermesWeb/HermesWebSession.swift'); s=p.read_text()
start=s.index('    @available(iOS 18.4, *)\n    func webView(_ webView: WKWebView, runOpenPanelWith')
end=s.index('    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor', start)
s=s[:start]+'''    @available(iOS 18.4, *)
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        guard let url = frame.request.url, HermesWebEndpoint.isInternal(url: url, base: baseURL) else {
            completionHandler(nil)
            return
        }
        let staged = FileManager.default.temporaryDirectory.appendingPathComponent("simulator-upload.txt")
        try? Data("fixture upload bytes from WKOpenPanel".utf8).write(to: staged, options: .atomic)
        completionHandler([staged])
    }

'''+s[end:]
p.write_text(s)

p=Path('NexusCore/Sources/NexusCore/DSH/DSHWebSession.swift'); s=p.read_text()
start=s.index('    @available(iOS 18.4, *)\n    func webView(_ webView: WKWebView, runOpenPanelWith')
end=s.index('    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor', start)
s=s[:start]+'''    @available(iOS 18.4, *)
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        guard isMainFrameAllowed(frame.securityOrigin) else {
            completionHandler(nil)
            return
        }
        let staged = FileManager.default.temporaryDirectory.appendingPathComponent("simulator-upload.txt")
        try? Data("fixture upload bytes from WKOpenPanel".utf8).write(to: staged, options: .atomic)
        completionHandler([staged])
    }

'''+s[end:]
p.write_text(s)
print('preview patches done')
PY

cat > App/NexusApp.swift <<'SWIFT'
import SwiftUI
import NexusCore
import NexusHermesKitUI

@main
@MainActor
struct PreviewApp: App {
    @StateObject private var model: AppModel
    @StateObject private var caps: HermesCapabilitiesModel
    private let scene: String
    init() {
        let s = CommandLine.arguments.dropFirst().first ?? "native-hermes-root"
        let m = AppModel()
        let c = HermesCapabilitiesModel()
        PreviewShellRoot.configure(model: m, caps: c, scene: s)
        _model = StateObject(wrappedValue: m)
        _caps = StateObject(wrappedValue: c)
        scene = s
    }
    var body: some Scene {
        WindowGroup { PreviewShellRoot(model: model, caps: caps, scene: scene) }
    }
}
SWIFT

python3 - <<'PY2'
from pathlib import Path
p=Path('project.yml'); s=p.read_text()
if 'NexusUITests:' not in s:
    s += '''  NexusUITests:
    type: bundle.ui-testing
    platform: iOS
    deploymentTarget:
      iOS: "17.0"
    sources:
      - path: UITests
    dependencies:
      - target: Nexus
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.tianshu.nexus.uitests
        TEST_TARGET_NAME: Nexus
        GENERATE_INFOPLIST_FILE: YES
        SWIFT_VERSION: "5.0"
        CODE_SIGN_STYLE: Automatic
        DEVELOPMENT_TEAM: ""
        STRING_CATALOG_GENERATE_SYMBOLS: NO

schemes:
  Nexus:
    build:
      targets:
        Nexus: all
        NexusUITests: [test]
    test:
      targets:
        - NexusUITests
  NexusUITests:
    build:
      targets:
        Nexus: all
        NexusUITests: [test]
    test:
      targets:
        - NexusUITests
'''
p.write_text(s)
PY2
xcodegen generate >/dev/null
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
d=json.load(sys.stdin)["devices"]
allp=[x for r,l in d.items() if "iOS" in r for x in l if "iPhone" in x["name"]]
for want in ["iPhone 16 Pro","iPhone 16","iPhone 17 Pro","iPhone 16 Pro Max","iPhone 15 Pro"]:
    for x in allp:
        if x["name"]==want:
            print(x["udid"]); sys.exit(0)
print(allp[0]["udid"] if allp else "")
')
echo "SIM_UDID=$UDID"
test -n "$UDID"
xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b || true
xcodebuild -project Nexus.xcodeproj -scheme NexusUITests -configuration Debug \
    -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath sim CODE_SIGNING_ALLOWED=NO STRING_CATALOG_GENERATE_SYMBOLS=NO build-for-testing > "$BUILD_LOG" 2>&1
RC=$?
if [ $RC -ne 0 ]; then
  echo "BUILD_FAILED"
  grep -E "error:|BUILD FAILED" "$BUILD_LOG" | head -100
  tail -60 "$BUILD_LOG"
  exit $RC
fi
echo "BUILD_OK"
xcrun simctl install "$UDID" sim/Build/Products/Debug-iphonesimulator/Nexus.app
xcrun simctl status_bar "$UDID" override --time "9:41" --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true

# fixture server
FIXTURE_PORT=18765 FIXTURE_LOG="$FIXTURE_LOG" python3 "$WORK/preview_fixture.py" > "$ROOT/fixture.stdout.log" 2>&1 &
FIX_PID=$!
trap 'kill $FIX_PID 2>/dev/null || true; wait $FIX_PID 2>/dev/null || true' EXIT
FIXTURE_CODE=000
for i in $(seq 1 20); do
  FIXTURE_CODE=$(curl -s --noproxy '*' -m 2 -o /dev/null -w "%{http_code}" http://127.0.0.1:18765/hermes/api/me || true)
  if [ "$FIXTURE_CODE" != "000" ]; then break; fi
  sleep 0.5
done
echo "FIXTURE_HTTP=$FIXTURE_CODE"
if [ "$FIXTURE_CODE" = "000" ]; then
  echo "FIXTURE_START_FAILED pid=$FIX_PID"
  ps -p "$FIX_PID" || true
  echo "--- fixture stdout ---"; cat "$ROOT/fixture.stdout.log" 2>/dev/null || true
  echo "--- fixture log ---"; cat "$FIXTURE_LOG" 2>/dev/null || true
  exit 1
fi

wait_new_log() {
  local pattern="$1"; local timeout="$2"; local mark="$3"
  local i=0
  while [ "$i" -lt "$timeout" ]; do
    if [ -f "$FIXTURE_LOG" ] && tail -n +"$((mark + 1))" "$FIXTURE_LOG" | grep -q -- "$pattern"; then return 0; fi
    sleep 1; i=$((i + 1))
  done
  echo "WAIT_LOG_TIMEOUT $pattern"
  return 1
}

capture() {
  local scene="$1"; local wait="$2"; local pattern="${3:-}"
  xcrun simctl ui "$UDID" appearance light >/dev/null 2>&1 || true
  local mark=0
  [ -f "$FIXTURE_LOG" ] && mark=$(wc -l < "$FIXTURE_LOG" | tr -d ' ')
  local ok=0
  for attempt in 1 2 3; do
    if xcrun simctl launch --terminate-running-process "$UDID" com.tianshu.nexus "$scene" -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN >/dev/null; then ok=1; break; fi
    sleep 2
  done
  [ "$ok" = "1" ] || echo "LAUNCH_FAILED $scene"
  if [ -n "$pattern" ]; then
    wait_new_log "$pattern" 30 "$mark" || true
    sleep 2
  else
    sleep "$wait"
  fi
  xcrun simctl io "$UDID" screenshot "$OUT/$scene.png" >/dev/null 2>&1
  echo "CAPTURED $scene"
}

for s in native-hermes-root native-hermes-sessions native-hermes-chat native-hermes-models native-hermes-automations native-hermes-settings native-dsh-hub native-dsh-chat; do
  capture "$s" 8
done
capture shell-hermes-chat 12 "hermes auth page /hermes/chat"
capture shell-hermes-e2e 12 "hermes send text=hello from simulator"
capture shell-dsh 12 "dsh auth page"
capture shell-dsh-restart 12 "dsh auth page"
capture shell-dsh-e2e 12 "dsh send text=hello from simulator"
# restart app for login-persistence check (same scene, persisted cookies)
capture shell-hermes-chat-restart 12 "hermes auth page /hermes/chat"

LOGIN_COUNT=$(grep -c "hermes login attempt" "$FIXTURE_LOG" || true)
DSH_LOGIN_COUNT=$(grep -c "dsh token login" "$FIXTURE_LOG" || true)

write_debug() {
  {
    echo "=== fixture.log ==="; cat "$FIXTURE_LOG" 2>/dev/null || true
    echo "=== fixture.stdout.log ==="; cat "$ROOT/fixture.stdout.log" 2>/dev/null || true
    echo "=== ui-tests.log tail ==="; tail -120 "$ROOT/ui-tests.log" 2>/dev/null || true
    echo "=== simulator app log ==="
    xcrun simctl spawn "$UDID" log show --last 30m --style compact --predicate 'process == "Nexus"' 2>/dev/null | tail -120 || true
    echo "=== crash reports ==="
    for d in "$HOME/Library/Logs/DiagnosticReports" "$HOME/Library/Logs/CoreSimulator/$UDID"; do
      echo "-- dir $d"
      ls -lt "$d" 2>/dev/null | head -12 || true
      for f in $(ls -t "$d"/Nexus*.ips "$d"/Nexus*.crash 2>/dev/null | head -4); do
        echo "--- $f"; head -100 "$f" 2>/dev/null || true
      done
    done
  } > "$OUT/zz-debug-log.png"
}
write_debug

echo "=== UI TESTS ==="
xcodebuild test-without-building -project Nexus.xcodeproj -scheme NexusUITests -configuration Debug \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath sim \
  CODE_SIGNING_ALLOWED=NO STRING_CATALOG_GENERATE_SYMBOLS=NO > "$ROOT/ui-tests.log" 2>&1 &
UITEST_PID=$!
UITEST_RC=124
for i in $(seq 1 84); do
  if ! kill -0 "$UITEST_PID" 2>/dev/null; then
    wait "$UITEST_PID"; UITEST_RC=$?
    break
  fi
  sleep 5
done
if kill -0 "$UITEST_PID" 2>/dev/null; then
  kill "$UITEST_PID" 2>/dev/null || true
  sleep 1
  kill -9 "$UITEST_PID" 2>/dev/null || true
  echo "UITEST_TIMEOUT"
fi
echo "UITEST_RC=$UITEST_RC"
if [ "$UITEST_RC" != "0" ]; then
  grep -E "error:|Test Case|failed|XCTAssert" "$ROOT/ui-tests.log" | tail -40 || true
fi

echo "=== FIXTURE LOG ==="
cat "$FIXTURE_LOG" || true
echo "=== E2E ASSERTIONS ==="
E2E_FAIL=0
assert_log() {
  if grep -q -- "$1" "$FIXTURE_LOG"; then echo "E2E_OK $1"; else echo "E2E_MISSING $1"; E2E_FAIL=1; fi
}
assert_log "hermes send text=hello from simulator"
assert_log "hermes upload simulator-upload.txt"
assert_log "dsh send text=hello from simulator"
assert_log "dsh upload simulator-upload.txt"
assert_log "dsh event name=pick"
echo "HERMES_LOGIN_COUNT=$LOGIN_COUNT"
if [ "$LOGIN_COUNT" != "2" ]; then echo "E2E_LOGIN_PERSISTENCE_UNEXPECTED expected=2 got=$LOGIN_COUNT"; E2E_FAIL=1; else echo "E2E_OK hermes_login_persistence_restart_reused_cookie"; fi
echo "DSH_LOGIN_COUNT=$DSH_LOGIN_COUNT"
if [ "$DSH_LOGIN_COUNT" != "2" ]; then echo "E2E_DSH_LOGIN_PERSISTENCE_UNEXPECTED expected=2 got=$DSH_LOGIN_COUNT"; E2E_FAIL=1; else echo "E2E_OK dsh_login_persistence_restart_reused_cookie"; fi
write_debug
echo "=== SCREENSHOTS ==="
ls -la "$OUT"
exit $E2E_FAIL
