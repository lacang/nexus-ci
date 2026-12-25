#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
dir=NexusCore/Sources/DSHm
test ! -e "$dir" || exit 0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
rev=18242deccc7e0ddeac479d425b462391d339d0d4
curl -fsSL --retry 2 "https://codeload.github.com/SuperAllenYao/dsh-m/tar.gz/$rev" | tar -xz -C "$tmp" --strip-components=1
cd "$tmp/apps/ios/DSHm"
find . -name '*.swift' -exec grep -h '^import ' {} + | sort -u
find . -name '*.swift' | wc -l
find . -type f ! -name '*.swift' | head -25 || true
rm DSHmApp.swift
if [ -f "$tmp/LICENSE" ]; then cp "$tmp/LICENSE" .; fi
cat > NexusEntry.swift <<'SWIFT'
import SwiftUI
public struct HarnessWorkspace:View {
    @StateObject private var state = AppModel()
    public init() {}
    public var body:some View {
        RootView().environmentObject(state)
    }
}
SWIFT
cd - >/dev/null
cp -R "$tmp/apps/ios/DSHm" "$dir"

python3 "$(dirname "$0")/patch-dshm-probe.py"
