#!/usr/bin/env bash
set -euo pipefail
command -v swiftc >/dev/null || { echo "Swift compiler unavailable; run on Apple CI (CryptoKit required)" >&2; exit 2; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/ios/NexusCore/Sources/NexusCore"
TEST="$ROOT/ios/contracts"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/nexus-ui-contracts.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
swiftc "$SRC/NexusMarkdownStructure.swift" "$TEST/markdown/main.swift" -o "$TMP/markdown"
"$TMP/markdown"
swiftc "$SRC/NexusChatPrivacyPolicy.swift" "$TEST/privacy/main.swift" -o "$TMP/privacy"
"$TMP/privacy"
swiftc "$SRC/NexusProjectImageContract.swift" "$SRC/NexusDSHNode.swift" "$TEST/interfaces/main.swift" -o "$TMP/interfaces"
"$TMP/interfaces"

swiftc "$SRC/NexusStartupDestination.swift" "$SRC/NexusDisplayDensity.swift" "$TEST/navigation/main.swift" -o "$TMP/navigation"
"$TMP/navigation"
