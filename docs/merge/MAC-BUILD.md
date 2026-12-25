# Mac 本地构建说明：Nexus 0.8.0 unsigned IPA（合并分支）

- 分支：`feat/nexus-hermes-dsh-merge`
- 目标：本机 Mac 上按 CI 同一套步骤生成 `Nexus-0.8.0-unsigned.ipa` 并校验；不依赖 GitHub Actions 计费，不修改 `releases/*`，不推 master。
- 工作区：`/opt/data/worktrees/nexus-hermes-dsh-merge`（或 Mac 上等价 clone/worktree）。
- 注意：构建不需要、也不应读取/打印任何 GitHub token 或服务端凭据；本说明中的命令不带凭据。

## 1. 环境要求（与 `.github/workflows/ios-unsigned-ipa.yml` 对齐）

- macOS 15（CI `macos-15`）
- Xcode **16.4**（`/Applications/Xcode_16.4.app`，iOS 18.5 SDK）；若该路径不同，替换 `DEVELOPER_DIR`。
- XcodeGen **2.49.1**（CI 固定版本；`xcodegen --version` 必须是 `2.49.1`）
- 命令行工具：`xcodebuild`、`swift`、`zip`、`shasum`、`lipo`、`file`、`plutil`/`PlistBuddy`。

```bash
sudo xcode-select -s /Applications/Xcode_16.4.app/Contents/Developer
export DEVELOPER_DIR=/Applications/Xcode_16.4.app/Contents/Developer
xcodebuild -version
xcodebuild -showsdks
swift --version
sw_vers
```

## 2. 准备代码（不覆盖主工作树）

```bash
# 如尚未 clone；或使用现有 worktree
git clone https://github.com/lacang/nexus.git "$HOME/nexus-merge"
cd "$HOME/nexus-merge"
git fetch origin feat/nexus-hermes-dsh-merge
git switch --track origin/feat/nexus-hermes-dsh-merge
git status --porcelain   # 应为空
git rev-parse --short HEAD
```

> 不修改 `/opt/data/nexus` 主工作树；不切/推其他分支；不 `git reset --hard` 已推送分支。

安装固定 XcodeGen（与 CI 相同）：

```bash
curl -fsSL -o /tmp/xcodegen.zip \
  https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip
unzip -q /tmp/xcodegen.zip -d /tmp/xcodegen-dist
sudo bash /tmp/xcodegen-dist/xcodegen/install.sh /usr/local
xcodegen --version
test "$(xcodegen --version | awk '{print $2}')" = "2.49.1"
```

## 3. 生成工程与构建

```bash
cd ios
xcodegen generate
```

### 3.1 可选：先在 Mac 跑自测（强烈建议）

CI 的 preBuildScript 只在 `CI=true`/`GITHUB_ACTIONS=true` 时跑 `run-core-tests.sh`；本地可显式跑：

```bash
# 在 ios/ 下；NexusSelfTest 需要 macOS（Linux 无法编译 SwiftUI/Security）
bash run-core-tests.sh

# 或仅 DSH/HermesKit：
swift run --package-path NexusCore NexusSelfTest
swift test --package-path Modules/NexusHermesKit
```

> 本机 Linux 已通过的项：HermesKit 177 tests/7 skipped、纯 DSH harness 35/35、l10n 1620/1620 hardcoded 0、secrets 0、fixtures 44。`NexusSelfTest` 的 DSH 新增断言需在 Mac 首次运行确认。

### 3.2 构建 unsigned Release（arm64）

```bash
cd ios
set -o pipefail
START=$(date +%s)
xcodebuild -project Nexus.xcodeproj -scheme Nexus -configuration Release \
  -sdk iphoneos -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  build 2>&1 | tee build.log | tail -80
echo "BUILD_SECONDS=$(( $(date +%s) - START ))" | tee build-meta.txt
```

- 若需要让 preBuildScript 在本地也执行（等价 CI 门禁）：

```bash
CI=true xcodebuild -project Nexus.xcodeproj -scheme Nexus -configuration Release \
  -sdk iphoneos -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
```

- 构建失败时先看 `ios/build.log` 的最后错误行；不要用跳过 availability/关闭 TLS 校验/改最低版本等方式绕过。

## 4. 产物校验

```bash
cd ios
APP=$(find build/Build/Products/Release-iphoneos -maxdepth 1 -name "Nexus.app" | head -1)
test -d "$APP"

# 4.1 App Info.plist
/usr/libexec/PlistBuddy -c "Print" "$APP/Info.plist" | tee plist.txt
BID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Info.plist")
BVER=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Info.plist")
BVAL=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Info.plist")
test "$BID" = "com.tianshu.nexus"
test "$BVER" = "0.8.0"
test "$BVAL" = "13"

# ASCII 名称（开发者门户/appIdName 约束）
for KEY in CFBundleName CFBundleDisplayName; do
  VAL=$(/usr/libexec/PlistBuddy -c "Print :$KEY" "$APP/Info.plist")
  test -n "$VAL"
  if printf '%s' "$VAL" | LC_ALL=C grep -q '[^ -~]'; then
    echo "ERROR: $KEY contains non-ASCII: $VAL" >&2; exit 1
  fi
  echo "ASCII_OK $KEY=$VAL"
done

# 4.2 合并关键键
/usr/libexec/PlistBuddy -c "Print :NSSupportsLiveActivities" "$APP/Info.plist"   # true
/usr/libexec/PlistBuddy -c "Print :CFBundleURLTypes" "$APP/Info.plist"           # nexus + nexus-hermes
/usr/libexec/PlistBuddy -c "Print :NSLocalNetworkUsageDescription" "$APP/Info.plist"
/usr/libexec/PlistBuddy -c "Print :NSPhotoLibraryAddUsageDescription" "$APP/Info.plist"
/usr/libexec/PlistBuddy -c "Print :UISupportedInterfaceOrientations" "$APP/Info.plist" # Portrait + LandscapeLeft/Right

# 4.3 架构
file "$APP/Nexus" | tee arch.txt
lipo -info "$APP/Nexus" | tee -a arch.txt
grep -q "arm64" arch.txt

# 4.4 Widget/Live Activity 扩展（应存在）
test -d "$APP/PlugIns/NexusHermesWidgets.appex"
EXT="$APP/PlugIns/NexusHermesWidgets.appex"
/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$EXT/Info.plist"   # com.tianshu.nexus.hermeswidgets
/usr/libexec/PlistBuddy -c "Print :NSExtension:NSExtensionPointIdentifier" "$EXT/Info.plist" # com.apple.widgetkit-extension
/usr/libexec/PlistBuddy -c "Print :MinimumOSVersion" "$EXT/Info.plist"      # 16.2（或构建实际值）
test -f "$EXT/NexusHermesWidgets"
find "$EXT" -maxdepth 2 -name "*.bundle" -o -name "*.appex" | sort

# 4.5 App Intents/Hermes 资源 bundle 与扩展资源
find "$APP" -maxdepth 2 -name "*NexusHermesKitUI.bundle" -o -name "Metadata.appintents" | sort
```

若 4.4 中 `PlugIns/NexusHermesWidgets.appex` 缺失，说明 Widget 扩展未嵌入，先检查 `ios/project.yml` 的 `Nexus` target 依赖与 `NexusHermesWidgets` target；不要直接发 IPA。

## 5. 打包 IPA 与 SHA256

```bash
cd ios
rm -rf Payload && mkdir -p Payload
cp -R "$APP" Payload/Nexus.app
rm -f "Nexus-0.8.0-unsigned.ipa"
zip -qry "Nexus-0.8.0-unsigned.ipa" Payload
shasum -a 256 "Nexus-0.8.0-unsigned.ipa" | tee "Nexus-0.8.0.sha256"
SIZE=$(stat -f%z "Nexus-0.8.0-unsigned.ipa")
echo "IPA_SIZE=$SIZE" | tee -a build-meta.txt

# 可选：确认 IPA 内结构
unzip -l "Nexus-0.8.0-unsigned.ipa" | grep -E "Payload/Nexus.app/PlugIns/NexusHermesWidgets.appex|Payload/Nexus.app/Info.plist" | head
```

记录证据到**不进生产 releases** 的独立目录（示例；不要覆盖 `releases/*`）：

```bash
EVID="$HOME/nexus-build-evidence/0.8.0-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$EVID"
cp Nexus-0.8.0-unsigned.ipa Nexus-0.8.0.sha256 build-meta.txt build.log plist.txt arch.txt "$EVID"/
shasum -a 256 "$EVID/Nexus-0.8.0-unsigned.ipa"
```

需要交给用户/后续发布的绝对路径与 SHA256 以 `$EVID/Nexus-0.8.0.sha256` 为准；本说明不生成/修改 `releases/source.json`、`releases/version.json`。

## 6. 回滚/清理

- 不修改主工作树与生产 releases；只在本独立 clone/worktree 构建。
- 若构建失败要回到已验证提交：`git switch --detach <已知commit>`（或 `git checkout -- .` 仅清本地生成物）；不要 force push。
- 清理产物：`cd ios && rm -rf build Payload Nexus-0.8.0-unsigned.ipa Nexus-0.8.0.sha256`（只删本次工作区产物）。
- 若已误改 `releases/*`，用 `git checkout -- releases/` 恢复；本流程不应触发。
- 不把 `.github_token`、配对码、DSH 实例地址/证书/日志内容写入证据目录或提交。

## 7. 如果只有 Xcode 26.x

- CI 固定 Xcode 16.4/iOS 18.5；只有 Xcode 26 时可尝试：

```bash
sudo xcode-select -s /Applications/Xcode_26*.app/Contents/Developer
export DEVELOPER_DIR="$(xcode-select -p)"
xcodebuild -version
xcodebuild -showsdks
cd ios && xcodegen generate
xcodebuild -project Nexus.xcodeproj -scheme Nexus -configuration Release \
  -sdk iphoneos -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
```

- 兼容注意：
  - Xcode 26 的 SDK 26 可能对 `WKUIDelegate.runOpenPanelWith`（iOS 18.4+）、ActivityKit（iOS 16.2+）和 Swift 并发检查有不同诊断；**Xcode 26 成功 ≠ Xcode 16.4/iOS 18.5 CI 成功**，发布前仍应用 Xcode 16.4 或恢复 Actions 重跑。
  - XcodeGen 仍固定 **2.49.1**；不要用 Xcode 26 自动生成的 `.xcodeproj` 覆盖 `xcodegen generate`（工程由 project.yml 生成，`ci` 会重生成）。
  - 若出现 ActivityKit `ActivityContent/update/end/request` 可用性错误：确认 `ios/project.yml` 中 Widget target `deploymentTarget iOS 16.2`，以及 `HermesLiveActivity.swift` 的 `@available(iOS 16.2, *)`；不要把 App 最低版本擅自升到 17/18 来“修”DSH，DSH 控制台已按 iOS 17 门控。
  - 若出现 DSH `WKWebsiteDataStore(forIdentifier:)`/`remove(forIdentifier:)` 可用性错误：确认调用都在 `iOS 17.0+` 的 `if/guard #available` 内；iOS 16 不应创建 DSH 会话。
  - 若出现 `runOpenPanelWith` 不可用：iOS 18.5 SDK 才引入该委托；Xcode 26 只会放宽，不会修复 16.4 的可用性；保持 `@available(iOS 18.4, *)`。
  - 若签名/嵌入报错：构建必须带 `CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""`，并确认 `Nexus.app/PlugIns/NexusHermesWidgets.appex` 存在。
