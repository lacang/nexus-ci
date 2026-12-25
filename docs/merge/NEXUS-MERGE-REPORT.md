# Nexus 双线合并报告：DSH 并入 Hermes 基线（0.8.0）

- 日期：2026-12-25
- 仓库：`/opt/data/worktrees/nexus-hermes-dsh-merge`；分支 `feat/nexus-hermes-dsh-merge`
- 基线：`feat/hermes-official-ios-integration` @ `36a484f`（代码状态 `df6b566` 之上含 P3/Live Activity/Widget）
- 来源参考：`nexus-dsh` @ `efb8951`（v0.4.0-dsh）、`dsh-mobile-nexus` @ `816fb784`（v0.1.0）、`/opt/data/merge-recon/DSH-BRIDGE-SPEC.md`
- 提交：`098dbfb`（主体：DSH 7 文件+桥/入口/版本/测试/本地化）、`a084a5e`（iOS 16 init 隔离修复）、`8ca9512`（状态后缀修复），后续 docs 提交。
- 未推 master、未 force、未改其他分支/工作树/生产/稳定源；`/opt/data/nexus` 主工作树未提交的 0.6.1 元数据/结果未触碰。

## 1. 合并策略与冲突处理

- 只移植 DSH 模块，不整仓合并 `nexus-dsh`（其 0.4.0/旧 5 Tab/旧 `Core.swift`/iOS 17/en/无 HermesKit/无 Widget 会回退 Hermes）。
- 基线 5 Tab 扩展为 6 Tab（新增 `DSH`，iOS 17+）；保留原 Hermes 回退开关。
- 设计层：新增 `DSHLegacyStyle.swift` 提供 `Palette` / `NexusBackground` / `.nexusCard` shim，映射到基线 `Color.nexus*` 与 `NexusSpace`，不改 Hermes 现有 `DesignSystem.swift`。
- iOS 版本：**保留 App 最低 iOS 16.0**；DSH 控制台、`WKWebsiteDataStore(forIdentifier:)` 使用 `if #available(iOS 17.0, *)` 门控；iOS 16 不显示 DSH Tab、不消费 `nexus://dsh`。未用 `.default()` 伪装隔离（iOS 16 不可达分支使用 `nonPersistent` 仅避免 failable init 早退；DSH 会话不会在此分支创建）。`runOpenPanelWith` 保持 `@available(iOS 18.4, *)`；iOS 17–18.3 回退 WebKit 文件菜单。
- 本地化：新增 `DSH/` 用户可见 UI 字面量迁移到 `CoreL10n`，`Localizable.xcstrings` Core 724 keys（+74，含 DSH UI 64 + 待配对 + DSHHub 9 等），全仓 1620 keys，100%、hardcoded 0；WebView 内远程 DSH 桌面内容属动态内容不翻译。
- 权限/方向：合并 `NSLocalNetworkUsageDescription`、`NSPhotoLibraryAddUsageDescription`，权限说明覆盖 Hermes 与 DSH；`UISupportedInterfaceOrientations` 增 LandscapeLeft/Right；保留 `NSSupportsLiveActivities`、URL schemes、Widget target。
- 版本：0.8.0(13)（project.yml App/Widget 四处、AppModel、NexusSelfTest、build-unsigned-ipa.sh 默认）；未动 `releases/*`。
- 深链优先级：`RootView` 与 `NexusApp` 的 `onOpenURL` 最前 `#if os(iOS) DSHInstanceStore.shared.handleDeepLink(url)`；命中则 `selectedTab = .dsh` 并 return；否则 `HermesDeepLinkRouter`（`nexus-hermes://`）与 `AppModel.handleDeepLink`（其他 `nexus://`）继续。`DSHDeepLink` 不消费 `nexus://chat?agent=...`。
- 并发/构建：未改 workflow；Actions 计费阻断见 §4。

## 2. 新增入口/功能

| 项 | 实现 |
|---|---|
| DSH Tab | `DSHHubView`（iOS 17+）：原生 DSH Server / DSH Mac 卡片（跳转对话页并切换引擎）；DSH 桌面版说明 + `DSHHomeCard` 打开全屏 `DSHConsoleView`；实例列表直达；`DSHConsolePresenter` 在 MainTabs 呈现全屏控制台 |
| 桌面控制台 | 移植 `DSH/` 7 文件：`DSHConsoleView`、`DSHInstanceStore`、`DSHWebSession`、`DSHPairing`、`DSHPreflight`、`DSHFilePanel`、`DSHQRScanner`；WKWebView `/?frontend=stock`；配对/多实例/Keychain/隔离 WebsiteDataStore/扫码/文件面板/隐私遮罩/横屏/TLS 默认校验 |
| 插件桥 | `DSHBridgeSupport.swift`（纯逻辑）+ `DSHWebSession` 集成：`nexusDsh` 弱代理 + 旧 `dshNative`；prelude `["files.save"]`/`__NEXUS_DSH_VIEWPORT__=1280`；UA `NexusDSH/1`；`files.save.*` 状态机与 `UIDocumentPicker` 导出；同源 fetch `/api/nexus-dsh/capabilities`/`instance` 更新 `pluginMetadata`；视口冲突修复 |
| 原生 DSH Server/Mac | 基线 `DSHViews.swift` 原样保留，DSH Hub 提供入口；未改 core DSH RPC/API |
| 深链 | `nexus://dsh/pair|open` 优先消费；`nexus-hermes://` 仍归 Hermes；`nexus://dsh` console |
| 本地化 | DSH UI 文案迁 CoreL10n；全仓 checker 0 硬编码 |
| 版本/权限 | 0.8.0(13)；权限/横屏/本地网络/相册新增；Widget/Live Activity/URL scheme 保留 |

## 3. 测试/验证（真实结果）

- `NexusHermesKit`：`swift test` **177 tests, 7 skipped, 0 failures**（本机 Linux Swift 6.1.2）。
- 独立纯 DSH 逻辑 harness（Linux，编译 `DSHPairing.swift` + `DSHBridgeSupport.swift` + 合成 main）：**35/35 passed**，覆盖 DSH 配对/深链/Origin/清洗、桥请求/事件/回复/UA/JS 转义、`files.save` begin/append/finish/cancel/零字节/分片上限/offset/160MiB/base64/并发 4、metadata。
- `NexusSelfTest` 已追加 DSH 原 18 项 + 桥/保存/UA/元数据断言；**本机 Linux 无法编译 NexusCore（SwiftUI/Security 模块缺失），未本地运行 NexusSelfTest**；需 macOS CI 运行。
- 本地化：`python3 tools/check_localization.py --root . --glossary docs/hermes-integration/zh-Hans-glossary.json` **exit 0**；1620/1620、100%、hardcoded 0；UI 896、Core 724。
- `python3 tools/check_secrets.py --root . --json`：errors 0 / warnings 0。
- `bash tests/hermes-compatibility/run_selftest.sh`：**44 tests, ALL SELFTESTS PASSED**。
- `swift package dump-package`（NexusCore / NexusHermesKit）：exit 0。
- `swiftc -parse`：全部 DSH/入口/测试改动文件通过。
- 未改 `Tests` 下 HermesKit 既有测试。

## 4. 构建/CI（阻塞，如实）

- Run 1：https://github.com/lacang/nexus/actions/runs/51713007664 （`098dbfb`）attempt 1 **failure**：guard 6s，`The job was not started because recent account payments have failed or your spending limit needs to be increased`；build 未启动。
- Run 2：https://github.com/lacang/nexus/actions/runs/51713199989 （`a084a5e`）attempt 1 **failure**：同一计费 guard；build 未启动。
- **结论：macOS 编译/打包/XcodeGen 2.49.1/Widget 扩展未验证；不能声称 CI success。** 代码已推送；计费恢复后需重跑 `workflow_dispatch`（ref=`feat/nexus-hermes-dsh-merge`, version=`0.8.0`, force=`true`）并修复实际编译/打包错误。`8ca9512`/docs 提交同样未 CI。
- 风险：下方 §5 的 API/类型问题需 macOS CI 首次暴露；本地仅语法解析与纯逻辑运行。

## 5. 限制/未完成项

- CI 编译/打包未验证（计费阻断）；无 IPA、无 artifact/sha；未跑 NexusSelfTest（macOS）。
- DSH 控制台 iOS 17+；iOS 16 无 DSH Tab/深链；`runOpenPanelWith` 原生文件面板仅 iOS 18.4+。
- 无 APNs/远程 Live Activity；后台挂起/杀死限制不变；DSH 远程依赖 dsh-mobile 网关；云端需装 dsh-mobile（可选 dsh-mobile-nexus 插件）。
- 插件桥 v1 只声明/实现 `files.save`；`files.pick`/`camera.capture`/`files.share`/`share`/`clipboard.*`/`notification.*` 未实现（旧 `dshNative` share/clipboard 保留）；`finish` 等待导出结果（用户取消 → 页面 toast“保存失败”，按 spec 推荐；产品语义待确认）。
- `DSHInstanceStore.handleDeepLink` 的 `.pair` 直接 add 不调用 preflight（仅 discovery.origin 校验在 preflight 中补）；pairUrl 仅 Keychain/内存；真实配对 POST 流程未真机验证。
- DSH 内部错误描述/动态提示部分仍中文直出（UI 文案已迁 71 项，checker hardcoded 0；错误/JS 动态详情未逐条入 catalog）。
- 真机未验：扫码/相机/麦克风 Origin 权限、多实例 Cookie/localStorage 隔离、`files.save` 分片+UIDocumentPicker 导出/取消、WKDownload blob、Live Activity/通知后台、横屏、TTS/STT、深链冷/热启动、App Intents、配对页真实跳转。
- 未做：Share Extension、Device Access、Notification Service Extension、Cloud DSH 配置、原生 Cookie 自管/native-pair、App Shortcuts 本地化；P3 既有 sheet 深链限制未改。
- `UI.md` 未追加本次合并章节（本报告与 0.8.0 发布说明为本次记录）；后续可同步。
