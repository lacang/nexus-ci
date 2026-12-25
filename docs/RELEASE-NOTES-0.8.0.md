# Nexus 0.8.0（Build 13）发布说明（候选）

- 日期：2026-12-25
- 分支：`feat/nexus-hermes-dsh-merge`（基线 `feat/hermes-official-ios-integration` @ `36a484f`）
- 状态：**候选说明**；未修改 `releases/*` 生产稳定源；待 GitHub Actions 计费恢复后完成 macOS 构建验证再发布。
- 版本：`0.8.0 (13)`（App 与 `NexusHermesWidgets` 扩展同步）。

## 合并内容

### 保留 Hermes 0.7.0 全部能力
- 对话 / Dot / 任务 / 工程 / 设备 五 Tab 与运维中心、设置、多服务器、能力页。
- HermesKit P0–P3：流式对话、审批/追问/后台完成、附件与相机、语音听写/朗读、应用内/本地通知、本地 Live Activity/灵动岛、`nexus-hermes://` 深链、App Intents、Widget 扩展。
- Hermes 旧界面回退开关 `NEXUS_HERMES_UI_LEGACY` 保留。
- 0.6.1 服务端兼容与豆包 TTS 3.0 能力保持，不随本合并改动服务端/生产。

### 新增 DSH 线
- **DSH Tab 中心页**（iOS 17+）：明确区分
  - 原生 `DSH Server` / `DSH Mac` 入口（跳转对话页对应引擎，保留基线原生 DSH 能力）；
  - 「DSH 桌面版（内嵌完整桌面前端，WebView）」：`WKWebView` 加载实例 `/?frontend=stock`，明确标注为内嵌远程桌面前端，不是整 App 网页套壳。
- **配对/多实例**：`DSHPairing`（43 位一次性配对码、pair link、手动地址、`dsh1`/`dsh2` 处理）、Keychain 配对凭据、每实例独立 `WKWebsiteDataStore(forIdentifier:)`（iOS 17+）、实例增删改/清数据、`DSHPreflight` 预检（新增 discovery.origin 与输入 Origin 一致性校验）、扫码/粘贴配对、横竖屏。
- **深链**：`nexus://dsh/pair|open`、`nexus://dsh` 由 DSH 路由最前消费；`nexus-hermes://` 仍归 Hermes；其余 `nexus://` 路由仍归 AppModel；不抢 `nexus://chat?agent=...`。
- **插件桥 v1**（对齐 `dsh-mobile-nexus 0.1.0`）：
  - 配置阶段注册弱代理 `nexusDsh`，保留旧 `dshNative`（share/clipboard 兼容）；
  - `.atDocumentStart` 注入 `__NEXUS_DSH_NATIVE_CAPABILITIES__ = ["files.save"]` 与 `__NEXUS_DSH_VIEWPORT__ = 1280`；UA 追加 `NexusDSH/1`；
  - 请求信封 `{version:1,requestId,action,input}` 校验（主 frame、精确同源、版本/长度/2 MiB/pending 32/重复 requestId）；回复经 `window.__nexusDshReceive`，错误码含 `bad_message`/`unsupported_action`/`invalid_offset`/`invalid_base64`/`too_large`/`incomplete`/`unknown_save`/`write_failed`/`presenter_unavailable`/`cancelled`；事件 `request.cancel`/`metadata` 不回包；
  - `files.save.begin/append/finish/cancel`：256 KiB 分片、严格 offset/字节/160 MiB 上限、base64 校验、并发 4、临时目录、`UIDocumentPickerViewController(forExporting:asCopy:)` 导出并清理；`finish` 等待导出结果回 `{ok:true}` 或 `cancelled`；
  - 已配对 WebView 同源 GET `/api/nexus-dsh/capabilities` 与 `/api/nexus-dsh/instance`（不原生自管 Cookie），结果存入 `pluginMetadata`；接口 404/401 静默降级；
  - 视口冲突：原生 `fixViewport` 在插件已接管（`dataset.nexusDsh`/`__NEXUS_DSH_INSTALLED__`）时跳过，未装插件仍保留 1280 回退；
  - TLS 一律系统默认校验，不绕过；不记录消息 body/配对码/文件内容；`files.pick`、`camera.capture`、`files.share`、`share`、`clipboard.*`、`notification.*` 不声明/不实现（v1 仅 `files.save`；share/clipboard 仍走旧 `dshNative`）。

## 权限与 Info.plist
- 新增/合并中文说明：`NSCameraUsageDescription`（扫码/拍摄）、`NSPhotoLibraryUsageDescription`（选图/视频）、`NSPhotoLibraryAddUsageDescription`（保存 DSH 图片）、`NSLocalNetworkUsageDescription`（局域网/Tailscale DSH）、`NSMicrophoneUsageDescription`（语音/DSH 语音）；`NSFaceIDUsageDescription` 保留。
- 横屏：`UIInterfaceOrientationPortrait` + `LandscapeLeft` + `LandscapeRight`；保留 `NSSupportsLiveActivities`、`nexus` + `nexus-hermes` URL scheme、Widget 扩展。
- 版本 `0.8.0 (13)`：`ios/project.yml` App/Widget 的 CFBundle/MARKETING/CURRENT 共四处、`AppModel.appVersion`、`NexusSelfTest` 断言、`ios/build-unsigned-ipa.sh` 默认版本。

## 验证结果
- 本机 Linux Swift 6.1.2：`NexusHermesKit` `swift test` **177 tests, 7 skipped, 0 failures**（未破坏 HermesKit 测试）。
- 本机 Linux 独立纯逻辑 harness：DSHPairing/DSHDeepLink/DSHOrigin/DSHSanitize/DSHBridge/DSHSaveManager/DSHPluginMetadata **35/35 passed**。
- 本地化：`python3 tools/check_localization.py --root . --glossary ...` **exit 0**；**1620 keys**（UI 896 + Core 724），`1620/1620 translated`，`coverage 100%`，`hardcoded 0`。
- 密钥检查：`python3 tools/check_secrets.py --root . --json` **errors 0 / warnings 0**。
- 协议夹具：`bash tests/hermes-compatibility/run_selftest.sh` **44 tests, ALL SELFTESTS PASSED**。
- `swiftc -parse` 全部 DSH/入口/测试改动文件通过；`swift package dump-package`（NexusCore / NexusHermesKit）正常。
- **CI 未验证**：GitHub Actions 两次 dispatch（run `51713007664`、`51713199989`）均在 guard 阶段因账户计费/消费上限失败（`build` 未启动），不是代码失败；待计费恢复后重跑 `workflow_dispatch`（ref=`feat/nexus-hermes-dsh-merge`, version=`0.8.0`, force=`true`）并修复任何编译/打包错误。**本次不能声称 macOS 编译/打包通过。**

## 已知限制
- **DSH 桌面版是内嵌远程前端**：只有 WKWebView 壳、配对/多实例/深链/文件保存/视口与安全为原生；完整 DSH 桌面 UI（会话/终端/插件市场/设置等）来自实例的 `/?frontend=stock`，不是原生重写，也不离线可用。
- **iOS 版本**：App 最低 iOS 16.0；DSH 桌面控制台及每实例 `WKWebsiteDataStore(forIdentifier:)` 是 iOS 17+ 硬要求，DSH Tab 在 iOS 16 不显示，`nexus://dsh` 在 iOS 16 不消费。iOS 17–18.3 的 `<input type=file>` 走 WebKit 自带菜单（`runOpenPanelWith` 原生文件面板仅 iOS 18.4+）。
- **无 APNs/远程 Live Activity**：后台挂起/杀死时收不到通知或远程 Live Activity 更新；本地通知/Live Activity 仅 App 活跃/短时后台有效；DSH 远程通道依赖 dsh-mobile 网关的 Tailscale/Funnel/反代，云端 DSH 需自行安装并配对 `dsh-mobile`（可选 `dsh-mobile-nexus` 插件；未装插件时 App 仍可直连 stock 页面，只是没有 `/api/nexus-dsh/*` 元数据与 `files.save` 桥）。
- **插件桥 v1 仅实现 `files.save`**：`files.pick`/`camera.capture`/`files.share`/`share`/`clipboard.*`/`notification.*` 未声明/未实现（避免猜未确认 schema）；旧 `dshNative` 的 share/clipboard 保留。无插件时 blob 下载依赖 WKDownload（合成 blob 未真机验证）。
- **深链 `pair` 不预检**：`DSHInstanceStore.handleDeepLink` 的 `.pair` 直接 add 并打开控制台（依赖页面加载错误提示）；`DSHPreflight.verify` 仅手动/扫码添加流程和 discovery.origin 校验使用。
- **未改 `releases/*`**：未生成/覆盖生产 releases 元数据，未发布 IPA；CI 计费恢复后需重新验证再发。
- **真机未验**：配对页真实 `POST /mobile-access/auth/pair`、多实例 Cookie/localStorage 隔离、`files.save` 分片+UIDocumentPicker 导出/取消、插件桥真实收发、WKDownload blob、相机/麦克风 Origin 权限、扫码、Live Activity/通知、后台/横屏。
- **DSH 模块内部错误详情**：用户可见 UI 文案已迁入 `Localizable.xcstrings`；`DSHWebSession/DSHPreflight/DSHPairing` 等错误描述/动态提示仍部分中文直出（局部详情含运行时错误文本，未逐条入 catalog），后续可统一迁移。
- **App Intents/深链 sheet**（来自 P3）：deep link 以 sheet 打开 Hermes 工作区而非切换现有 Tab；App Shortcuts phrases 未单独本地化。
