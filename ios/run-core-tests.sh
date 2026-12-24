#!/usr/bin/env bash
# CI/本地统一的 NexusCore 自测入口；当前用 SwiftPM 可执行目标 NexusSelfTest。
# 用法：ios/run-core-tests.sh（在任意目录执行均可）
set -euo pipefail
cd "$(dirname "$0")"
unset SDKROOT IPHONEOS_DEPLOYMENT_TARGET TARGETED_DEVICE_FAMILY || true
swift run --package-path NexusCore NexusSelfTest
