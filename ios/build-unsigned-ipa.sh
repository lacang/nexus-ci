#!/usr/bin/env bash
# 在安装有 Xcode 的 Mac 上构建无签名 IPA（供 SideStore 重签）。
# 用法：ios/build-unsigned-ipa.sh [版本号]
set -euo pipefail
cd "$(dirname "$0")"
VER="${1:-0.8.3}"
command -v xcodebuild >/dev/null || { echo "缺少 Xcode：xcode-select -p 必须指向 Xcode.app（本机当前仅为 CommandLineTools）" >&2; exit 2; }
command -v xcodegen >/dev/null || { echo "缺少 xcodegen：brew install xcodegen" >&2; exit 2; }
xcodegen generate
xcodebuild -project Nexus.xcodeproj -scheme Nexus -configuration Release -sdk iphoneos \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  STRING_CATALOG_GENERATE_SYMBOLS=NO build
APP="build/Build/Products/Release-iphoneos/Nexus.app"
test -d "$APP"
rm -rf Payload && mkdir -p Payload
cp -R "$APP" Payload/Nexus.app
OUT="Nexus-${VER}-unsigned.ipa"
rm -f "$OUT"
zip -qry "$OUT" Payload
shasum -a 256 "$OUT" | tee "${OUT}.sha256"
echo "IPA: $(pwd)/$OUT"
