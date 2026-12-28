#!/usr/bin/env bash
# Creates a disposable simulator if no explicitly fresh simulator UDID is supplied.
# Does not deploy, publish, or contact real production services.
set -euo pipefail
cd "$(dirname "$0")"
command -v xcodegen >/dev/null
command -v xcodebuild >/dev/null
command -v xcrun >/dev/null
OUT="${NEXUS_SIM_RESULTS:-$PWD/simulator-smoke.xcresult}"
UDID="${NEXUS_SIM_UDID:-}"
CREATED=0
cleanup() {
  if [[ "$CREATED" == 1 && -n "$UDID" ]]; then
    xcrun simctl shutdown "$UDID" || true
    xcrun simctl delete "$UDID" || true
  fi
}
trap cleanup EXIT
if [[ -z "$UDID" ]]; then
  RUNTIME="$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; r=[r for r in json.load(sys.stdin)["runtimes"] if r.get("isAvailable") and r.get("identifier","").startswith("com.apple.CoreSimulator.SimRuntime.iOS-")]; r.sort(key=lambda x:tuple(int(y) for y in x["version"].split("."))); print(r[-1]["identifier"] if r else "")')"
  [[ -n "$RUNTIME" ]] || { echo "No available iOS simulator runtime" >&2; exit 2; }
  DEVICE="${NEXUS_SIM_DEVICE_TYPE:-com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro}"
  UDID="$(xcrun simctl create "Nexus-Smoke-$$" "$DEVICE" "$RUNTIME")"
  CREATED=1
fi
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b
xcodegen generate
xcodebuild -project Nexus.xcodeproj -scheme Nexus -configuration Debug \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath build-simulator \
  -parallel-testing-enabled NO -resultBundlePath "$OUT" \
  -only-testing:NexusUITests test
echo "Simulator XCTest evidence: $OUT"
