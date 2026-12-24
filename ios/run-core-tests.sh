#!/usr/bin/env bash
# CI/本地统一的 NexusCore 自测入口；当前用 SwiftPM 可执行目标 NexusSelfTest。
# 用法：ios/run-core-tests.sh（在任意目录执行均可）
set -euo pipefail
cd "$(dirname "$0")"
unset SDKROOT IPHONEOS_DEPLOYMENT_TARGET TARGETED_DEVICE_FAMILY ARCHS PLATFORM_NAME SWIFT_PLATFORM_TARGET_PREFIX LLVM_TARGET_TRIPLE || true

LOG="$(mktemp)"
set +e
swift run --package-path NexusCore NexusSelfTest 2>&1 | tee "$LOG"
STATUS=${PIPESTATUS[0]}
set -e
if { [ "${CI:-}" = "true" ] || [ "${GITHUB_ACTIONS:-}" = "true" ]; } && [ -d "$(pwd)" ]; then
  # 供 CI 上传 artifact（.github/workflows 上传 ios/toolchain.txt）；不改源码。
  {
    echo "--- NexusSelfTest CI gate ---"
    grep -E "NexusSelfTest:|FAIL:" "$LOG" || true
    echo "NEXUS_SELFTEST_EXIT=$STATUS"
  } > toolchain.txt
fi
rm -f "$LOG"
exit "$STATUS"
