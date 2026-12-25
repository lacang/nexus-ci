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
- 设计层：合并阶段曾新增 `DSHLegacyStyle.swift` 提供 `Palette` / `NexusBackground` / `.nexusCard` shim；**第二轮审计 Fix-C 已删除该 shim**，DSH 直接使用 `Color.nexus*` / `NexusSpace` / `NexusRadius` / `NexusFont` 共享 token（唯一来源 `NexusDesignTokens`）。
- iOS 版本：**保留 App 最低 iOS 16.0**；DSH 控制台、`WKWebsiteDataStore(forIdentifier:)` 使用 `if #available(iOS 17.0, *)` 门控；iOS 16 不显示 DSH Tab、不消费 `nexus://dsh`。未用 `.default()` 伪装隔离（iOS 16 不可达分支使用 `nonPersistent` 仅避免 failable init 早退；DSH 会话不会在此分支创建）。`runOpenPanelWith` 保持 `@available(iOS 18.4, *)`；iOS 17–18.3 回退 WebKit 文件菜单。
- 本地化：新增 `DSH/` 用户可见 UI 字面量迁移到 `CoreL10n`，`Localizable.xcstrings` Core 724 keys（+74，含 DSH UI 64 + 待配对 + DSHHub 9 等），全仓 1620 keys，100%、hardcoded 0；WebView 内远程 DSH 桌面内容属动态内容不翻译。
- 权限/方向：合并 `NSLocalNetworkUsageDescription`、`NSPhotoLibraryAddUsageDescription`，权限说明覆盖 Hermes 与 DSH；`UISupportedInterfaceOrientations` 增 LandscapeLeft/Right；保留 `NSSupportsLiveActivities`、URL schemes、Widget target。
- 版本：0.8.0(13)（project.yml App/Widget 四处、AppModel、NexusSelfTest、build-unsigned-ipa.sh 默认）；未动 `releases/*`。
- 深链优先级：`RootView` 与 `NexusApp` 的 `onOpenURL` 最前 `#if os(iOS) DSHInstanceStore.shared.handleDeepLink(url)`；命中则 `selectedTab = .dsh` 并 return；否则 `HermesDeepLinkRouter`（`nexus-hermes://`）与 `AppModel.handleDeepLink`（其他 `nexus://`）继续。`DSHDeepLink` 不消费 `nexus://chat?agent=...`。
- 并发/构建：未改 workflow；原 `lacang/nexus` Actions 计费阻断见 §4（历史阶段）；后续 `0.8.1(15)` 已通过 `lacang/nexus-ci` 免费通道构建成功（run 51729808772）；历史构建 14 已废弃。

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
- **（0.8.0 静态阶段历史结论）** 当时 `lacang/nexus` Actions 计费阻断，macOS 构建未验证；后续已改走 `lacang/nexus-ci` 免费通道并完成 0.8.1(15) 真实构建（run 51729808772，success；历史构建 14 run 51724019299 已废弃）。`8ca9512` 等 0.8.0 早期提交未单独 CI。
- 风险：下方 §5 的 API/类型问题需 macOS CI 首次暴露；本地仅语法解析与纯逻辑运行。

## 5. 限制/未完成项

- **（0.8.0 静态阶段历史）** 当时无 IPA/artifact/sha、未跑 NexusSelfTest；该缺口已由后续 nexus-ci 0.8.1(15) 构建补齐（run 51729808772；见 §7/交付说明）。
- DSH 控制台 iOS 17+；iOS 16 无 DSH Tab/深链；`runOpenPanelWith` 原生文件面板仅 iOS 18.4+。
- 无 APNs/远程 Live Activity；后台挂起/杀死限制不变；DSH 远程依赖 dsh-mobile 网关；云端需装 dsh-mobile（可选 dsh-mobile-nexus 插件）。
- 插件桥 v1 只声明/实现 `files.save`；`files.pick`/`camera.capture`/`files.share`/`share`/`clipboard.*`/`notification.*` 未实现（旧 `dshNative` share/clipboard 保留）；`finish` 等待导出结果（用户取消 → 页面 toast“保存失败”，按 spec 推荐；产品语义待确认）。
- `DSHInstanceStore.handleDeepLink` 的 `.pair` 直接 add 不调用 preflight（仅 discovery.origin 校验在 preflight 中补）；pairUrl 仅 Keychain/内存；真实配对 POST 流程未真机验证。
- DSH 内部错误描述/动态提示部分仍中文直出（UI 文案已迁 71 项，checker hardcoded 0；错误/JS 动态详情未逐条入 catalog）。
- 真机未验：扫码/相机/麦克风 Origin 权限、多实例 Cookie/localStorage 隔离、`files.save` 分片+UIDocumentPicker 导出/取消、WKDownload blob、Live Activity/通知后台、横屏、TTS/STT、深链冷/热启动、App Intents、配对页真实跳转。
- 未做：Share Extension、Device Access、Notification Service Extension、Cloud DSH 配置、原生 Cookie 自管/native-pair、App Shortcuts 本地化；P3 既有 sheet 深链限制未改。
- `UI.md` 未追加本次合并章节（本报告与 0.8.0 发布说明为本次记录）；后续可同步。

## 6. 编译前静态审查（2026-12-25，0.8.0 阶段；当时原 Actions 计费阻断）

### 6.1 发现并修复的问题

1. **failable init 在存储属性初始化前 `return nil`（已修复，`a084a5e`）**：`DSHWebSession.init?` 最初在创建 config 前 `guard #available(iOS 17.0, *) else { return nil }`。Swift 对 class failable init 要求返回 nil 前所有存储属性已初始化，极易在 Xcode 16.4 编译失败。改为：iOS 17+ 使用 `WKWebsiteDataStore(forIdentifier:)`；iOS 16 不可达路径使用 `WKWebsiteDataStore.nonPersistent()`（不使用 `.default()`，DSH Tab/深链/会话在 16 不会创建）；保留 invalid origin 的正常 nil 返回。
2. **DSH 控制台本地化重复后缀（已修复，`8ca9512`）**：自动化迁移 `"桌面版 DSH · \(status.label)"` 时同时保留了原字符串拼接里的 `" · 待配对"`，导致重复；已移除并统一走 `CoreL10n.string("待配对")`。
3. **多行文案转义错误（已修复）**：迁移的配对步骤/说明文案最初生成 `\\n`，与 catalog 中的真实换行 key 不匹配（l10n 报 3 个 error）；已改回 `\n` 单转义，l10n 恢复 0 error、1620/1620。
4. **`DSHPreflight` discovery.origin 不一致未校验（已补）**：`verify` 在协议版本校验后增加：若 discovery.origin 可解析为 `DSHOrigin` 且与输入 origin 不同，返回 `.notGateway`。
5. **Linux 纯逻辑编译（已补）**：`DSHPairing.swift` 由无条件 `import Darwin` 改为 `#if canImport(Darwin) import Darwin #elseif canImport(Glibc) import Glibc #endif`，使 `DSHPairing`/`DSHBridgeSupport` 能在 Linux 独立编译跑 35 项 harness（macOS 仍走 Darwin）。
6. **测试/桥接类型安全（已修）**：`DSHBridgeRequest` 去掉无意义的 `Sendable` 标注（含 `[String: Any]`，Swift 6 严格模式会报错）；`NexusSelfTest` 的 metadata 测试字典显式声明 `[String: Any]`，避免嵌套异构字面量推断问题；`DSHWebSession.destroy()` 先拷贝 `exportContexts.values` 再 dismiss，避免遍历中字典变化。
7. **DSHHubView/SwiftUI 结果构建器（已修）**：`DSHConsolePresenter.body` 改为 `Group { if #available(iOS 17.0, *) { ... } else { content } }`，避免 `ViewModifier.body` 非 `@ViewBuilder` 实现差异；DSH Tab 用 `#available(iOS 17.0, *)` 包裹，`NexusTab.dsh` 保留但 iOS 16 不显示。
8. **可用性门控补齐（已修）**：`DSHWebsiteData.store(for:)` 标 `@available(iOS 17.0, *)`；`clear(storeID:)`/`remove(storeID:)` 加 `guard #available(iOS 17.0, *)`；`DSHInstanceStore.handleDeepLink` 加 `guard #available(iOS 17.0, *)`；`DSHWebSession` 网站存储与 `isInspectable`（16.4+）、`runOpenPanelWith`（18.4+）门控保持。
9. **本地化口径**：DSH 用户可见 UI 字面量 71 项迁 `CoreL10n`，新增/补 `dsh.console.*`、`待配对`、`DSHHub` 等 key；Core catalog 724、全仓 1620，hardcoded 0。Widget/远程 WebView 动态内容不翻译；DSH 内部错误描述/动态提示仍部分中文直出（见 §6.3）。
10. **版本/工程配置复核**：`project.yml` App/Widget 的 CFBundleShortVersionString/CFBundleVersion/MARKETING_VERSION/CURRENT_PROJECT_VERSION 均为 0.8.0/13；AppModel、NexusSelfTest 断言、build-unsigned-ipa.sh 默认一致；`knownRegions` 保留 zh-Hans/en；URL scheme `nexus`+`nexus-hermes`；`NSSupportsLiveActivities=true`；Widget target `iOS 16.2`；权限/横屏新增完整；`releases/*` 零改动。

### 6.2 静态核对通过项（仍非编译证明）

- 无 `Palette`/`NexusBackground`/`.nexusCard` 残留：均由 `DSHLegacyStyle.swift` 提供；基线无同名符号冲突（已 grep 确认 `DSHOrigin/DSHInstance/DSHDeepLink/DSHConsoleView/DSHFilePanel/DSHQRScanner/DSHWebSession/DSHUI/DSHLoadIssue/DSHPreflight/Palette/NexusBackground/nexusCard/DSHSanitize/DSHPairing/DSHBridge` 在基线无重复定义）。
- `NexusTab` 新增 `.dsh` 后 `title` switch 完整；`RootView`/`MainTabs` 的 iOS 16 分支不引用 DSH Hub/控制台。
- `NexusApp.onOpenURL` 与 `RootView.onOpenURL` 均为 DSH 优先；`nexus-hermes://` 仍由 Hermes 路由器；`parseNexusDeepLink` 对 `dsh` host 无命中。
- DSH 去掉 `#if os(iOS)` 的纯文件仅 `DSHPairing`/`DSHBridgeSupport`；其余 DSH 文件均 `#if os(iOS)`；`DSHPreflight` 也 `#if os(iOS)`；DSHHub 同理；`DSHLegacyStyle.swift` 已在第二轮 Fix-C 删除。
- 桥接 JS prelude 仅 `["files.save"]`；`DSHClientScript.fixViewport` 在 `dataset.nexusDsh`/`__NEXUS_DSH_INSTALLED__` 时 early return；UA 追加 `NexusDSH/1`；旧 `dshNative` 逻辑保留。
- 角色/隔离：`DSHInstanceStore`/`DSHWebSession`/`DSHUI`/DSHHub 均 `@MainActor` 或 SwiftUI 视图；`DSHWeakScriptMessageHandler` 弱代理避免循环；`DSHInstanceStore` 的 `WKWebsiteDataStore` 只在 iOS 17+ 可用；`runOpenPanelWith` 标 18.4。
- `NexusSelfTest` 新增 DSH 18 项 + 桥/保存/UA/元数据断言；`DSHPairing`/`DSHBridgeSupport` 纯逻辑在 Linux harness 35/35 已实际执行。
- `Localizable.xcstrings` JSON 可解析、无重复 key（Python `json.load` 成功；checker 通过）；`project.yml` 可被 PyYAML 解析，version/keys 复核；`swift package dump-package` 两包正常。

### 6.3 剩余无法本地验证的编译风险（需 Mac/CI）

- **SwiftUI/UIKit/WebKit 类型检查完全未跑**：Linux 无 SwiftUI/UIKit/Security；Xcode 16.4/iOS 18.5 首次编译可能暴露：
  - `DSHConsoleView` 自动化迁移后的 `alert(_:isPresented:presenting:actions:message:)`、`Label(CoreL10n.format(...), systemImage:)`、`Picker`/`TextField`/`Section`/`Button` 的 StringProtocol 重载选择；`Text(String)` 拼接；`CoreL10n` 返回类型；
  - `DSHHubView` 的 `@ObservedObject var store = DSHInstanceStore.shared` 默认值在主 actor 下的属性初始化；`DSHHomeCard`/`DSHConsolePresenter` 的 memberwise init；`TabView` 内 `if #available`；
  - `DSHWebSession` 的 `UIDocumentPickerViewController(forExporting:asCopy:)`、`UIDocumentPickerDelegate` 主 actor 隔离、`WKWebsiteDataStore.nonPersistent()`（iOS 16 不可达分支）、`WKDownloadDelegate`/`runOpenPanelWith` 在 iOS 18.5 SDK 的精确签名；
  - `RootView`/`NexusApp` `.onOpenURL` 中主 actor 调用（虽基线已有 `AppModel` 同模式，但需真实编译确认）；
  - `NexusSelfTest` 在 macOS 的编译与新增断言实际数量（本地未运行；Linux 缺 SwiftUI/Security）。
- **DSH 内部错误文案**：`DSHWebSession`/`DSHPreflight`/`DSHPairing`/`DSHInstanceStore`/`DSHFilePanel`/`DSHQRScanner`/`DSHBridgeSupport` 仍有部分中文错误描述/动态详情直出，未被 `check_localization` 计入 hardcoded；如需“全部静态文案”零直出，应后续把这些错误文案也接 `CoreL10n`。
- **运行时未验**：见 §5 与 `MAC-BUILD.md`；尤其 `files.save` 导出、插件桥真实收发、配对 POST、多实例隔离、Live Activity/通知、DK 证书/SDK 差异。

### 6.4 静态审查后本地重跑结果

- `NexusHermesKit`：`swift test` 177/7 skipped/0 failures（无改动核心测试）。
- 纯 DSH harness：35/35 passed。
- l10n：exit 0，1620/1620，hardcoded 0。
- secrets：errors 0 / warnings 0。
- fixtures：44 tests passed。
- `swiftc -parse`：全部 DSH/入口/测试文件通过；`dump-package` 两包 exit 0。
- **（0.8.0 静态审查阶段）** 当时原 Actions 仍计费阻断；后续 0.8.1(15) 已通过 nexus-ci 成功构建（run 51729808772），历史构建 14 已废弃。

## 7. 三师会审修复（0.8.1，2026-12-25）

- 输入：`docs/audit/2026-12-25-三师会审/{jobs,musk,altman,MASTER-ISSUE-TABLE}.md`；逐项修复见同目录 `FIX-REPORT.md`；发布摘要见 `docs/RELEASE-NOTES-0.8.1.md`。
- 架构决定：**5 Tab**（简报/对话/任务/DSH/资源[工程+设备]）；**最低 iOS 17.0**；对话默认 Hermes；DSH 原生/桌面统一在 DSH 工作台内；Dot 只读；Hermes 模型改为共享 `shared` 保草稿；全局设置接入 Hermes/DSH/通知/帮助；清除本机连接统一清三块凭据；空态/错误态/列表/毛玻璃/三级文字统一。
- 计数：P1 24 项：22 已修待复验、2 部分修复（N-27 统一 OAuth、N-29 原子编辑重发需跨服务端）；P2 24 项：9 已修待复验、7 部分修复、8 遗留（原因见 FIX-REPORT）。另修复编译前静态审查项（DSH 检查器盲区、构建安全等）。
- 本地验证：HermesKit 179 tests/7 skipped；DSH harness 35/35；l10n 1756/1756 hardcoded 0（build 15）；secrets 0；fixtures 44；checker tests 25（全部 tools tests 35）；parse/dump 通过。第二轮 Fix-C 后：l10n 1759/1759、checker 28（tools tests 38）、Latin warning 0。
- 构建：`lacang/nexus-ci` 已成功构建 0.8.1(15)（run 51729808772，IPA 8,823,447 B / SHA-256 `97c6cd1c…2ece`，NexusSelfTest 193/193）；历史构建 14（run 51724019299）已废弃；真机/截图 0 项（`deviceVerified=false`）；`releases/*` 未改。

- **0.8.1 编译修复补记**：`HermesComposerView.swift:168` 将 `Color.nexusBackground` 改为 `HermesPalette.background`（UI target 不依赖 NexusCore）；全量扫描 `NexusHermesKitUI`/`NexusHermesKit` 无其他 `Color.nexus*`/`Nexus*` 专有符号；本机 179/7 skipped、l10n 1756/1756、secrets 0 复验通过。

- **macOS 预构建编译修复补记**：`AppGuideView.swift` 的 iOS-only `.navigationBarTitleDisplayMode(.inline)` 加 `#if os(iOS)` 守卫；全量扫描 NexusCore 非 DSH 代码无其他未守卫 iOS-only 命中；本机 179/7 skipped、l10n 1756/1756、secrets 0 复验通过。

- **NexusSelfTest 5 Tab 断言补记**：`Models.swift` 新增平台感知 `NexusTab.primaryTabs`；`NexusSelfTest` 改为断言新 5 Tab/枚举/资源分段标题，修复 0.8.1 构建 189/190；本机静态/单测复验通过，NexusSelfTest 待 macOS 重跑。

- **0.8.1(15) 复验回归修复**：补齐 10 个 Hermes L10n key；检查器新增 L10n/CoreL10n 模块感知 key 完整性校验（25 tests）；`DevicesView` 实际补 DSH 实例分区+错误 banner+重试（A13）；DSH 配对步骤真实换行；M-16/17/18/20 低风险修复；版本升至 0.8.1(15)。构建 15 证据：run 51729808772 success（IPA `97c6cd1c…`）；构建 14 证据保留在 `/opt/data/nexus-release-candidates/0.8.1-hermes-dsh/`（run 51724019299，已废弃）。

- **build 15 编译补记**：`DevicesView.swift:35` 的 DSH 实例 `Section` 改为显式 `header: { Text(...) } footer: { Text(...) }`（修复 String header+footer 重载不匹配）；全仓扫描无其他同类写法；文档口径同步为 nexus-ci 0.8.1(15) 成功（run 51729808772）。

## 9. 第二轮 Fix-A（全双工语音/音频/TTS/回复速度，2026-12-25）

- **R2-F-01/03/05/06**：新增 `VoiceCallLogic.swift`（状态机/VAD/barge-in/WAV/TTS 分句缓存/通话记录/音频生命周期 reducer/延迟统计/滚动策略）、iOS `VoiceCallController.swift`+`VoiceCallView.swift`+`AudioSessionCoordinator.swift`：`AVAudioEngine` 同采同播、`setVoiceProcessingEnabled(true)` 系统 AEC、16000Hz PCM WAV、VAD 0.02/0.06 连续 2 帧、静音约 1.2s 断句、barge-in 停播/取消 TTS/清队列/必要时 stop 当前轮、转写走当前 `HermesWorkspaceModel.send(sessionID:)`、分句 `/api/audio/speak` 流水播放、计时/静音/挂断/权限去设置/通话记录（JSON，无音频/令牌）；入口在 Hermes composer。
- **R2-F-02**：TTS 分句流水（`。！？!?；;\n` + 长句逗号/120 字）、LRU 24 缓存（iOS SHA256(text+voice)）、首句先播、`ttsLease` 通话/朗读租约、取消在途任务、`AVAudioPlayer` delegate 替代 Timer；保留手动朗读并加自动朗读开关。
- **R2-F-04**：`AudioSessionCoordinator` 统一 category/active/route，监听 interruption/routeChange/mediaServicesWereReset；`project.yml` 加 `UIBackgroundModes: [audio]`；通话 scenePhase 前后台与 NWPathMonitor 重连、请求 1 次重试。
- **R2-F-08/09/10/12**：Hermes 30ms→100ms 去抖、`session.*` 200ms 合并、`message.complete` 校准、4 个 signpost、Markdown block 缓存、滚动策略仅新消息/用户消息、expiry 改为按最早过期时间调度；旧 App 发送前 `loadAttachments` 与完成后 `loadSessions` 移除；文件读取/SSE 解码移后台；SSE 共享 URLSession（max connections 5、per-task delegate 路由、取消不销毁 session）。
- **R2-F-13**：composer 改 `ZStack { Rectangle().fill(.regularMaterial); HermesPalette.background.opacity(0.30) }`，保留 0.5pt 顶线。
- **R2-F-20**：旧 `onChatAppear/selectEngine(.hermes)/loadSessions("hermes")` 收进 `HermesLegacyGating`（默认非 legacy 不请求 `/api/agents/hermes/sessions`）；Dot 标注状态来源；NexusSelfTest 增加非 legacy 断言。
- **R2-F-07**：`docs/19-全双工语音实现.md` 与 `SERVICES-B.md` 更新为 voice_rt 已挂载但后端 None/AEC 降级/HTTP 非 WS；路径 A 为唯一正式语音链路，voice-live/voice_rt 标 experimental。
- **验证（本地）**：`swift test` 189 tests/7 skipped/0 failures（+10 VoiceCallLogicTests）；l10n 1774/1774（Hermes 925 + Core 849）hardcoded 0；tools tests 35 OK；secrets 0/0；DSH harness 35/35；fixtures 44；`voice_rt` 6 tests OK；改动 Swift `swiftc -parse` 全过；dump-package 两包 exit 0。**未在 macOS/Xcode 编译，未真机**：AEC/barge-in 真机门禁、锁屏/来电/路由/网络切换、首句 <500ms 均待构建+真机验证。

- **第二轮审计 Fix-C（2026-12-25）**：删除 `DSHLegacyStyle.swift` shim；新增共享 `NexusDesignTokens` target（唯一 token 来源）；DSH 顶栏合并 `DSHConsoleBar`、caption2/NexusSpace 统一、ops tint/描边与扫光清理；引导快捷动作 + 配对 2–3 页；检查器 decoded runtime key 匹配 + 回归测试；文档统一 build 15 成功口径；归档 `docs/audit/round2/`（含 TEST-EVIDENCE / SCREENSHOT-MATRIX / CONTRAST）。真机 `deviceVerified=false`。详见 `docs/audit/round2/FIX-REPORT.md`。

## 10. 第二轮 Fix-B（DSH 生命周期/入口/连接与错误统一，2026-12-25）

- **R2-F-17（P1）**：`DSHLifecycleLogic.swift:19-27,161-170` 定义 12s 加载超时、`maxWarmSessions=1`、内存牺牲策略；`DSHWebSession.swift:467-495,1373-1472` 超时 Timer、内存告警丢弃非活跃/全量、池单 warm；`DSHInstanceStore.swift:419-432` `consoleDidDismiss` 释放 active；`DSHHubView.swift:143,155-159` 预热活跃实例。
- **R2-F-18**：`DSHWebSession.swift:1029-1083,1092-1142,1152-1177` didFinish 后 DOM/readyState + 会话 cookie + 401 判定（`DSHDidFinishPolicy`），不误标配对；WebContent 进程被杀自动重试 1 次（0.8s 退避），失败显示明确一键重试/草稿提示。
- **R2-F-21/22/23/24**：`DSHCoordinator.swift` 统一 `openConsole/openTarget/handle(url:)`；`DSHInstanceManagerView` 唯一管理页；`DSHConsoleBar` 单一顶栏（菜单含实例切换/管理/视口）；术语统一；`ChatEngine` 删除 `.dsh/.dshmac`；DSH 深链/通知按 session/task 路由到原生会话或匹配远程实例。
- **R2-F-26/30/33**：新增 `AppArchitecture.swift`（`ConnectionSignal`/`ConnectionStatusAggregator`/`ConnectionOverview`、`ErrorPresenter`、`NotificationBadgeAggregator`、`TimedCache`、`HermesGatewayURL`）与 `ConnectionOverview.swift` 共享状态条；`APIClient.swift:35-49,127` 网络计数；Hermes 默认 Gateway 由 Nexus 地址派生同源 `/hermes`。
- **R2-F-28/29**：`HermesNotificationRouting.swift` 事件→通知路由 + `HermesNotificationFeed` 去重/clear；`AppCoordinator.swift` + `AppRoute.swift` 单点深链；`RootView.swift:61-68` 单一 `onOpenURL`，`NexusApp.swift` 删除重复处理；Hermes 深链切 Tab。
- **R2-F-11**：会话缓存 TTL 45s（`AppModel+Chat.swift:57-98`）、DSH 元数据 TTL 60s、DSH 预热。
- **部分/后续**：R2-F-27 三状态源未做 `SessionRepository` 重构；R2-F-31 传输栈未合并；R2-F-28 全局/ Hermes 双铃铛 UI 未完全合并；R2-F-33 OAuth/PKCE 未做；R2-F-32 大文件拆分继续。

## 11. 第二轮集成与 0.8.2(16)（2026-12-25）

- 合并顺序：`feat/nexus-hermes-dsh-merge` @ `56e9c4e`（Fix-A）→ merge `fix/round2-b-dsh` @ `969085b`（commit `836bfe3`）→ merge `fix/round2-c-visual` @ `700d8d7`（commit `69f55e6`）→ 版本/文档/集成提交。
- 冲突解决：
  - `AppModel+Chat.swift`：保留 Fix-A `HermesLegacyGating` + DSH 引擎枚举移除，叠加 Fix-B 缓存/错误映射。
  - Core `Localizable.xcstrings`：三方语义合并（base 848 → ours 849/theirs 889 → 合并 890；保留 Fix-A 状态来源 key，吸收 Fix-B 新增 73 key、删除 32 个旧术语 key；随后本地化补充后共 893）。
  - `HermesComposerView.swift`：Fix-A 通话/自动朗读属性 + Fix-C `@ScaledMetric` 属性并集；材质层序保持 Fix-A（material 在下、tint 在上）。
  - `DSHConsoleView.swift`：以 Fix-C 顶栏/视觉/EmptyState/字体间距为骨架，重新应用 Fix-B 的 `DSHConsoleBar` 管理菜单、视口切换、`DSHInstanceManagerView`、`DSHCoordinator.open`、DOM/无障碍文案与错误态。
  - `DSHHubView.swift`：保留 Fix-B `showManage`/`nativeServerRequested`/`DSHCoordinator`，吸收 Fix-C `store.addPresented` 绑定与连接概览；添加完成后延迟 `DSHCoordinator.open`。
  - `docs/19`：合并 Fix-A 路径 A/experimental 与 Fix-C 已挂载口径；`docs/merge` 合并 Fix-A/Fix-C 段落并补本 §10/§11。
- 版本：`project.yml` 四处、`AppModel.appVersion/appBuild`（0.8.2/16）、`NexusSelfTest` 断言、`build-unsigned-ipa.sh` 默认、workflow 默认/校验统一 **0.8.2(16)**；新增 `docs/RELEASE-NOTES-0.8.2.md`、`docs/audit/round2/FIX-REPORT-R2.md`。
- 本机验证（Linux Swift 6.1.2）：`swift test` **189 tests / 7 skipped / 0 failures**；`tools/tests` **38 OK**；`check_localization.py` **exit 0，1818/1818（UI 925 + Core 893），hardcoded 0，warnings 0**；`check_secrets.py` **errors 0 / warnings 0**；fixtures **44/44**；DSH 纯逻辑 harness **35/35**；`swiftc -parse` 54 个改动 Swift 通过；`swift package dump-package` 两包 exit 0；YAML/JSON 合法。
- **未运行**：`NexusSelfTest`（需 macOS/Xcode）、nexus-ci 0.8.2(16) 新构建、真机/模拟器；`deviceVerified=false`。构建 worker 需验证 macOS 预构建（新 target/iOS-only 守卫/DSHConsoleView 合并）并回填新 IPA/artifact/verification。

## 12. 0.8.2(16) 构建、独立复核与候选交付（2026-12-25）

- 代码提交：`feat/nexus-hermes-dsh-merge` @ **`372c157d14f41a46c73d47173fdabda51bd663de`**（0.8.2(16)；修复链 `68a2c6e`→`2388532`→`0b635aa`→`372c157`；R2-F-20 Dot 旧 Hermes API 门控、DSH `reconnecting`/`chatError`/WebKit 页面探针）。
- 构建：`lacang/nexus-ci` run **`51747880760`**（run #12，attempt 1 **success**；Xcode 16.4 / iOS 18.5 SDK；`BUILD_SECONDS=390`）；镜像 `mirror/0.8.2-372c157` @ `a92e612`（源树 = 372c157；workflow 保留 nexus-ci main `7baf1ca` 完整日志版；源 workflow 新增改动因 token 无 workflow scope 未入镜像，构建号已人工校验 0.8.2/16）。失败/修复链记录：`51742639774`（VoiceCallController scheduleFile）、`51744713394`（DSHWebSession/DSHViews）→ `372c157` 修复后成功。
- 产物：IPA `/opt/data/nexus-release-candidates/0.8.2-hermes-dsh/Nexus-0.8.2-unsigned.ipa`，**9,301,195 bytes**，SHA-256 **`56bd024bd25550ade336c36a8795b6b1b9b1e55296760ccc6de653521bf9094b`**；artifact `17834053303`（zip 9,203,175 bytes / `dc9ed91b…`）；`NexusSelfTest 287/287`、`swift test 189 tests / 7 skipped / 0 failures`、catalog Core 893 + UI 925 = **1818**、`UIBackgroundModes=[audio]`、Widget 0.8.2(16)、arm64、minOS 17.0、zh-Hans、URL schemes nexus+nexus-hermes、权限文案齐全。
- 独立复核：`docs/audit/round2/VERIFY-R2.md` v2 判 **7/7 通过（代码+单测+构建口径）**：R2-F-01/02/03/04/05/17/20；真机 0 项（`deviceVerified=false`）；D-01..D-05 与 `SCREENSHOT-MATRIX.md` 待真机。
- 候选发布：GitHub Pre-release **`hermeskit-0.8.2-rc`** → commit `372c157`（prerelease=true、非 latest）：https://github.com/lacang/nexus/releases/tag/hermeskit-0.8.2-rc ；资产 IPA/SHA256SUMS/CHANGELOG-zh.md/RELEASE-NOTES-0.8.2.md/VERIFY-R2.md；旧 `hermeskit-0.8.1-rc2` 保留资产并在正文顶部加“已被 hermeskit-0.8.2-rc 取代，保留回滚”；`hermeskit-0.8.1-rc` 原警告保留；0.7.0/0.6.1 资产不动。
- 交付文档：`docs/audit/round2/DELIVERY.md`、`docs/audit/round2/VERIFY-R2.md`、`docs/audit/round2/FIX-REPORT-R2.md`、`docs/RELEASE-NOTES-0.8.2.md`、`docs/audit/round2/{TEST-EVIDENCE,SCREENSHOT-MATRIX,CONTRAST,GUIDE-WALKTHROUGH}.md`；候选目录 `/opt/data/nexus-release-candidates/0.8.2-hermes-dsh/`；`USER-DECISION-0.8.2.md`。
- 边界：未改 `master`/其他分支、未 force、未写稳定源/生产/3095、未合入 master；旧 0.8.1 build15 目录保留未动；候选非稳定版，真机门禁未完成前不得称“已验证/已全双工”；结构性后续 R2-F-27（SessionRepository）、F-31（传输栈合并）、F-32（大文件拆分）、F-33（OAuth/PKCE）与 P2 残留见 `FIX-REPORT-R2.md` §6 / `VERIFY-R2.md` v2。

## 13. 0.8.3(17)：0.6.1 玻璃 UI 复刻 + 任务页 P0（2026-12-25）

- 合并顺序（均 `--no-ff`，无文本冲突）：`fix/tasks-time-decode` @ `3926d17`（commit `f181254`）→ `feat/glass-hermes` @ `9241b10`（`7735fc6`）→ `feat/glass-app` @ `f38fd25`（`2beb4d5`）→ 版本/文档/集成提交。
- 基底：`1e0f892` 的 `NexusGlass.swift` 已按 0.6.1 重做（NexusBackdrop 两枚极淡光斑 14s 漂移、`nexusGlass` iOS26 `.glassEffect(.regular)` / 旧 SDK `.ultraThinMaterial`+0.75pt 描边、7 色主题/外观、`chatPaper/chatFill`、状态胶囊/入口卡/空态组件）。
- App 页：Root 主题色/外观联动；对话页未连接玻璃胶囊顶栏+`NexusGlassEmptyState`；DSH Hub 重排（SectionHeader/EntryCard/详情折叠/玻璃状态卡/实例卡）；DSH 控制台玻璃顶栏+卡片（WebView/隐私遮罩保持不透明）；Dot 图标锚点；任务/工程/设备 plain+backdrop+玻璃分组；设置恢复个性化；引导/帮助/弹层玻璃化。
- Hermes 页：会话列表/对话页/输入区/消息/附件/交互/Markdown/通知/通话/诊断/设置全量换 `NexusBackdrop`+`nexusGlass`；去 `regularMaterial`/0.30 tint/0.5pt 线；3 个 `Form` 改 plain List；保留 0.8.2 的语音/通话/审批/通知/设置逻辑。
- 任务页 P0：`prototype/projects_tasks_api.py` 统一输出 epoch ms（`_to_epoch_ms`/`_iso_to_epoch_ms`，tasks/scheduled/history/detail/events/timeline）；iOS 新增 `NexusFlexibleTime.swift` 并在 `Models.swift` 的 `TaskV2`/`TasksV2Response`/`TaskV2Event`/`TaskV2Detail` 容错解码；`prototype/tests/test_projects_tasks_api.py` 17 tests OK；`NexusSelfTest` 新增任务时间断言。
- 本地化：Core 904 + UI 925 = **1829 keys**（glass-app +5），0 missing / 0 hardcoded / 0 warnings；无丢 key。
- 版本：`project.yml` 四处、`AppModel.appVersion/appBuild`、`NexusSelfTest` 断言、`build-unsigned-ipa.sh` 默认、workflow 默认/校验统一 **0.8.3(17)**；新增 `docs/RELEASE-NOTES-0.8.3.md`、`docs/audit/glass-0.8.3/FIX-REPORT-GLASS.md`，归档 `061-BASELINE.md`/`APP-PAGES.md`/`HERMES-PAGES.md`。
- 本机验证（Linux Swift 6.1.2）：`swift test` **189 tests / 7 skipped / 0 failures**；任务 API **17 tests OK**；`check_localization.py` **exit 0，1829/1829**；`tools/tests` **38 OK**；`check_secrets.py` **errors 0 / warnings 0**；fixtures **44**；DSH harness **35/35**；`swiftc -parse` 全过；`dump-package` 两包 exit 0；YAML/JSON 合法。
- **未运行**：`NexusSelfTest`（需 macOS/Xcode）、nexus-ci 0.8.3(17) 新构建、真机/模拟器/截图；`deviceVerified=false`。真实 Liquid Glass 需 Xcode 26.2/iOS 26，Xcode 16.4 仅回落 `.ultraThinMaterial`；5 Tab 系统 TabBar 保留（未复刻 4 项玻璃 Dock，有意偏离）；详见 `docs/audit/glass-0.8.3/FIX-REPORT-GLASS.md` §6。
