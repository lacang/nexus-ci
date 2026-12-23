# 天枢 Nexus iOS 原生客户端（v0.3.1）

- `NexusCore/`：Swift Package，包含全部模型、APIClient、SSE 解析、Keychain、AppModel 与 SwiftUI 视图；可在 macOS 上 `swift build` / `swift run NexusSelfTest` 做逻辑与视图编译验证（无第三方依赖、无 WKWebView；CommandLineTools 无 XCTest，故自测为可执行 target）。
- `App/NexusApp.swift`：iOS App 入口（`RootView`）。
- `project.yml`：XcodeGen 工程描述（iOS 16.0+，bundle `com.tianshu.nexus`，URL scheme `nexus://`）。
- `Assets.xcassets/`：App 图标（1024）。
- `build-unsigned-ipa.sh`：Mac 有 Xcode 时一键构建无签名 IPA。
- `../.github/workflows/ios-unsigned-ipa.yml`：GitHub Actions macOS runner 流水线，产出 `Nexus-<ver>-unsigned.ipa` + SHA-256。

## 构建现状（证据）
- 本机 Mac：macOS 15.8.4 (Intel)，`xcode-select -p` → `/Library/Developer/CommandLineTools`，`xcodebuild` 报 requires Xcode；无 iOS SDK；空闲磁盘约 2.1 GiB；无 XcodeGen。**本机当前不能构建 IPA。**
- Swift 6.1.2 可用：`NexusCore` 全包（含 SwiftUI 视图）已在 macOS 编译通过，`swift run NexusSelfTest` 29/29 通过（见 `docs/16-v0.3-安全审计与验收.md` 与 `results/swift_macos_build_and_test.log`）。
- 解除阻塞：① 在 Mac 安装 Xcode（需 Apple ID 下载，磁盘需约 40GB+），运行 `ios/build-unsigned-ipa.sh`；或 ② 将本仓库推送到 GitHub 并手动运行 `iOS Unsigned IPA` workflow（需本人 GitHub 账号授权）。

## 安装（SideStore）
1. iPhone 需 iOS 15.0+（SideStore 官方要求；本 App 最低 iOS 16.0）、设置锁屏密码。
2. 电脑安装 [iLoader](https://github.com/nab138/iloader)（当前 v2.4.5，MIT）并用 USB 连接 iPhone；登录本人 Apple ID（仅本地使用，不存云端）。
3. 安装 SideStore（**0.6.4 已被官方标记 DO NOT USE（登录 503）**；使用 0.7.0-alpha 或更新版本）与 LocalDevVPN（App Store 或 AltStore PAL；要求 iOS 15.0+；每次安装/更新/刷新前需开启）。详见 `docs/24-中文安装与升级教程.md`。
4. 在 iPhone 信任开发者证书，打开 LocalDevVPN 连接，登录 SideStore。
5. SideStore → Sources → 添加 `https://120.53.91.20:8082/nexus/releases/source.json` → 安装「天枢 Nexus」。
6. 免费 Apple 账号限制：同时最多 3 个自签 App、每 7 天需刷新；打开 SideStore 刷新即可续期（本 App 设置页会提示）。
7. IPA 完整性：发布源与 `version.json` 提供 SHA-256；下载后可 `shasum -a 256` 校验。
8. 回滚：`scripts/publish_ipa.sh --rollback` 或从 `source.json` 历史版本下载旧 IPA 用 SideStore 导入安装。
