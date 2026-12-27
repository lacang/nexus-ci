#!/usr/bin/env bash
# Keep the requested capabilities in the Mach-O signature that SideStore reads.
# This is an ad-hoc capability template, NOT an Apple provisioning signature.
set -euo pipefail
APP="${1:?usage: prepare_sidestore_app.sh path/to/Nexus.app path/to/Nexus.entitlements}"
ENT="${2:?provide source entitlements plist}"
test -d "$APP"
test -f "$ENT"
test -f "$APP/Info.plist"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")" = com.tianshu.nexus
test -n "$(/usr/libexec/PlistBuddy -c 'Print :NSHealthShareUsageDescription' "$APP/Info.plist")"
test "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.developer.healthkit' "$ENT")" = true
# The existing Nexus target has no extensions; fail rather than mishandle nested signatures.
if find "$APP" -mindepth 1 -type d \( -name '*.appex' -o -name '*.framework' -o -name '*.app' \) -print -quit | grep -q .; then
  echo "Nested code requires explicit signing order" >&2
  exit 1
fi
codesign --force --sign - --entitlements "$ENT" --generate-entitlement-der "$APP"
codesign --verify --strict "$APP"
CHECK="$(mktemp)"
trap 'rm -f "$CHECK"' EXIT
codesign -d --entitlements :- "$APP" > "$CHECK"
test "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.developer.healthkit' "$CHECK")" = true
echo 'HEALTHKIT_CAPABILITY_TEMPLATE_VERIFIED (SideStore must still provision and sign)'
