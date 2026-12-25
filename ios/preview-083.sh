#!/bin/bash
# Native SwiftUI pixel-copy previews (Hermes official screens + DSH web screens).
set -euo pipefail
OUT="$PWD/previews083"
mkdir -p "$OUT"
WORK=$(mktemp -d)
cp -R App Assets.xcassets NexusCore Modules Widgets project.yml "$WORK/"
cd "$WORK"
python3 - <<'PY'
from pathlib import Path
import re
p=Path('project.yml'); s=p.read_text()
s=re.sub(r'    preBuildScripts:\n(?:      .*\n)+?(?=    info:)', '', s)
assert 'preBuildScripts' not in s
p.write_text(s)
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
        let s = CommandLine.arguments.dropFirst().first ?? "port-hermes-chat-fitness"
        let m = AppModel()
        let c = HermesCapabilitiesModel()
        PortCopyPreviewRoot.configure(model: m, caps: c, scene: s)
        _model = StateObject(wrappedValue: m)
        _caps = StateObject(wrappedValue: c)
        scene = s
    }
    var body: some Scene {
        WindowGroup { PortCopyPreviewRoot(model: model, caps: caps, scene: scene) }
    }
}
SWIFT
xcodegen generate
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
d=json.load(sys.stdin)["devices"]
allp=[x for r,l in d.items() if "iOS-26" in r for x in l if "iPhone" in x["name"]]
for want in ["iPhone 16 Pro","iPhone 16","iPhone 17 Pro","iPhone 16 Pro Max"]:
    for x in allp:
        if x["name"]==want:
            print(x["udid"]); sys.exit(0)
print(allp[0]["udid"] if allp else "")
')
echo "SIM_UDID=$UDID"
xcrun simctl list devices available | grep -E "iPhone 16 Pro|iPhone 17 Pro" | head -5 || true
test -n "$UDID"
xcrun simctl boot "$UDID" || xcrun simctl bootstatus "$UDID"
xcodebuild -project Nexus.xcodeproj -scheme Nexus -configuration Debug \
    -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath sim CODE_SIGNING_ALLOWED=NO STRING_CATALOG_GENERATE_SYMBOLS=NO build
xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" sim/Build/Products/Debug-iphonesimulator/Nexus.app
xcrun simctl status_bar "$UDID" override --time "9:41" --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
SCENES="port-hermes-chat-fitness port-hermes-chat-brief port-hermes-connections port-hermes-providers port-hermes-machines port-hermes-portal port-hermes-sessions port-hermes-settings port-hermes-models port-hermes-automations port-dsh-home port-dsh-sidebar port-dsh-plugins port-dsh-schedule port-dsh-chat port-dsh-settings port-dsh-models port-dsh-model-menu port-dsh-superagent port-dsh-teams port-dsh-more"
for scene in $SCENES; do
    xcrun simctl ui "$UDID" appearance light || true
    case "$scene" in
      port-hermes-*) LANG_ARGS=(-AppleLanguages '(en)' -AppleLocale en_US) ;;
      *) LANG_ARGS=(-AppleLanguages '(zh-Hans)' -AppleLocale zh_CN) ;;
    esac
    xcrun simctl launch --terminate-running-process "$UDID" com.tianshu.nexus "$scene" "${LANG_ARGS[@]}"
    sleep 3
    xcrun simctl io "$UDID" screenshot "$OUT/$scene.png"
    echo "CAPTURED $scene"
done
