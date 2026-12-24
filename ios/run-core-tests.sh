#!/usr/bin/env bash
# CI/本地统一的测试入口：
#   1) NexusCore 自测（SwiftPM 可执行目标 NexusSelfTest）
#   2) NexusHermesKit 核心包 XCTest（Foundation-only，swift test）
# 任一失败返回非 0；GitHub Actions 环境下把结果写入 ios/toolchain.txt 供 artifact 校验。
set -euo pipefail
cd "$(dirname "$0")"
unset SDKROOT IPHONEOS_DEPLOYMENT_TARGET TARGETED_DEVICE_FAMILY ARCHS PLATFORM_NAME SWIFT_PLATFORM_TARGET_PREFIX LLVM_TARGET_TRIPLE || true

LOG="$(mktemp)"
ST1=0
ST2=0
set +e
swift run --package-path NexusCore NexusSelfTest 2>&1 | tee "$LOG"
ST1=${PIPESTATUS[0]}
swift test --package-path Modules/NexusHermesKit 2>&1 | tee -a "$LOG"
ST2=${PIPESTATUS[0]}
set -e

if { [ "${CI:-}" = "true" ] || [ "${GITHUB_ACTIONS:-}" = "true" ]; } && [ -d "$(pwd)" ]; then
  # 供 CI 上传 artifact（.github/workflows 上传 ios/toolchain.txt）；不改源码。
  {
    echo "--- NexusSelfTest CI gate ---"
    grep -E "NexusSelfTest:|FAIL:" "$LOG" || true
    echo "NEXUS_SELFTEST_EXIT=$ST1"
    echo "--- NexusHermesKit swift test ---"
    grep -E "Executed [0-9]+ tests, with [0-9]+ failures" "$LOG" | tail -1 || true
    echo "NEXUSHERMESKIT_TEST_EXIT=$ST2"
  } > toolchain.txt
fi
rm -f "$LOG"
if [ "$ST1" -ne 0 ] || [ "$ST2" -ne 0 ]; then
  exit 1
fi
