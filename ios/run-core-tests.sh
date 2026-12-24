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
  # 汇总规则：保留每个 suite 的 passed/failed 结论、所有已执行计数行（同时匹配带
  # “N tests skipped” 与不带 skipped 的两种 XCTest 格式，最后一行即 All tests 总计）、
  # 失败用例与 error 行，并显式输出 SWIFT_TEST_TOTAL。旧实现 `grep ... | tail -1` 在存在
  # skipped suite 时只匹配到个别 suite 行（如 7 tests），不能代表全量；现不再按单一 suite 行汇总。
  EXEC_RE="^[[:space:]]+Executed [0-9]+ tests, with ([0-9]+ tests? skipped and )?[0-9]+ failures"
  {
    echo "--- NexusSelfTest CI gate ---"
    grep -E "NexusSelfTest:|FAIL:" "$LOG" || true
    echo "NEXUS_SELFTEST_EXIT=$ST1"
    echo "--- NexusHermesKit swift test summary ---"
    echo "[Test Suite conclusions]"
    { grep -E "^Test Suite '.*' (passed|failed)" "$LOG" || true; } | tail -30
    echo "[Executed counts: per-suite and totals]"
    { grep -E "$EXEC_RE" "$LOG" || true; } | tail -40
    echo "[Failed test cases / errors]"
    { grep -E "^Test Case '.*' failed|: error: " "$LOG" || true; } | tail -30
    echo "SWIFT_TEST_TOTAL=$( { grep -E "$EXEC_RE" "$LOG" || true; } | tail -1 | sed -E 's/^[[:space:]]+//' )"
    echo "NEXUSHERMESKIT_TEST_EXIT=$ST2"
  } > toolchain.txt
fi
rm -f "$LOG"
if [ "$ST1" -ne 0 ] || [ "$ST2" -ne 0 ]; then
  exit 1
fi
