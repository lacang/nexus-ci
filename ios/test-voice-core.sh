#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
command -v swiftc >/dev/null || { echo "Swift toolchain required; this is a standalone pure Swift test, not an iOS device test." >&2; exit 69; }
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
cat > "$temp/main.swift" <<'SWIFT'
import Foundation
var failures = 0
var total = 0
runVoiceDuplexChecks { condition, label in
    total += 1
    if !condition { failures += 1; print("FAIL: \(label)") }
}
print("VoiceDuplexChecks: \(total - failures)/\(total), failures=\(failures)")
exit(failures == 0 ? 0 : 1)
SWIFT
swiftc NexusCore/Sources/NexusCore/DuplexSpeechCore.swift NexusCore/Tests/NexusSelfTest/VoiceDuplexChecks.swift "$temp/main.swift" -o "$temp/voice-check"
"$temp/voice-check"
