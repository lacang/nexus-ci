# 第二轮审计 · 修复定稿报告（R2-F-01..37，0.8.2(16) 集成）

- 日期：2026-12-25
- 集成基线：`feat/nexus-hermes-dsh-merge` @ `56e9c4e`（Fix-A）→ 合并 `fix/round2-b-dsh` @ `969085b`（merge `836bfe3`）→ 合并 `fix/round2-c-visual` @ `700d8d7`（merge `69f55e6`）→ 本文档/版本/集成提交。
- 版本：**0.8.2 (16)**，最低系统 iOS 17.0；App + `NexusHermesWidgets` 同步。
- 状态口径：`独立复核通过（代码+单测+构建；真机门禁待验）` = 独立复核（`docs/audit/round2/VERIFY-R2.md` v2，基线 `372c157`）对 R2-F-01/02/03/04/05/17/20 的最终判定；`代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验）` = P2 代码已落地且本地测试/构建通过，但独立复核未逐项覆盖、真机未验；`部分` = 主路径已落地但有明确遗留；`后续` = 结构性后续不阻塞本轮；`真机待验` = 无真机/麦克风/模拟器，`deviceVerified` 保持 `false`。
- 输入：`docs/audit/round2/FINAL-ISSUE-TABLE.md`、`DARIO-REVIEW.md`、`jobs.md`、`musk.md`、`altman.md`（原样归档于同目录）。
- 关联：`docs/audit/round2/VERIFY-R2.md`（独立复核 v1/v2）、`docs/audit/round2/DELIVERY.md`、`docs/RELEASE-NOTES-0.8.2.md`；`docs/merge/NEXUS-MERGE-REPORT.md` §9–§12；`docs/19-全双工语音实现.md`；`docs/hermes-integration/SERVICES-B.md`。
- 构建/复核事实：`lacang/nexus-ci` run `51747880760` attempt 1 **success**（源码 `372c157`；镜像 `mirror/0.8.2-372c157` @ `a92e612`）；IPA 9,301,195 bytes / SHA-256 `56bd024b…`；`NexusSelfTest 287/287`、`swift test 189/7 skipped`、catalog 1818、`UIBackgroundModes=[audio]` 均实测；独立复核 v2 **7/7 通过（代码+单测+构建口径），真机 0 项**。

## 1. 强制清零项 P0/P1（7 项）

| 编号 | 严重度 | 负责人 | 状态 | 修改（文件:行号） | 验收/证据 | 真机门禁/遗留 |
|---|---|---|---|---|---|---|
| R2-F-01 全双工通话端到端 | P0 | Fix-A | 独立复核通过（代码+单测+构建；真机门禁待验） | `NexusHermesKitUI/Conversation/VoiceCallLogic.swift:8,72,97,342`（状态机/VAD/TTS/记录）；`VoiceCallController.swift:17,33,118,166,252,477`（AVAudioEngine 同采同播、barge-in、挂断、生命周期）；`VoiceCallView.swift:7-110`；`HermesComposerView.swift:223-225,304-316`；`HermesWorkspaceModel.swift:981`（同会话 send） | `swift test` 189/7 skipped/0；VoiceCallLogicTests 10 项（状态机/VAD/barge-in/TTS/记录/生命周期/传输）；路径 A 无新增依赖 | 真机：同时说听、外放 10 轮 0 自触发、≤300ms barge-in、锁屏/来电/路由/网络切换；未验不得称“已全双工” |
| R2-F-02 TTS 分句流水/缓存/可取消 | P1 | Fix-A | 独立复核通过（代码+单测+构建；真机门禁待验） | `VoiceCallLogic.swift`（TTSChunker/LRU/TTSCache）；`HermesAudioSupport.swift:187-300`（ttsLease、分句播放、delegate 结束、取消）；`HermesComposerView.swift:292-302`（自动朗读开关） | 单测 `testTTSChunker*`/`testTTSCache*` 绿；停止取消在途请求；首句先播 | 真机首句起播 <500ms 实测（局域网） |
| R2-F-03 AEC/VAD/barge-in/静音 | P1 | Fix-A | 独立复核通过（代码+单测+构建；真机门禁待验） | `VoiceCallController.swift:33,252,477`（`setVoiceProcessingEnabled(true)`、输入 tap VAD/连续帧）；`AudioSessionCoordinator.swift:30-58`（`.voiceChat`/`.playAndRecord`）；`VoiceCallView.swift`（静音/扬声器）；`HermesAudioSupport.swift:13,26-29,135-138`（权限） | `VoiceCallLogicTests.testVAD*` 绿；`/api/voice/aec` 仍诚实返 `server_side_aec=false`；UI 文案 `voice.call.aec` 已改为不宣称 AEC | 80% 外放 10 轮 0 自触发、人声打断 ≥90%（待真机） |
| R2-F-04 音频生命周期/后台/中断/重连 | P1 | Fix-A | 独立复核通过（代码+单测+构建；真机门禁待验） | `AudioSessionCoordinator.swift:8,56-99`（interruption/route/mediaServicesWereReset）；`VoiceCallController.swift:166,477`（scenePhase/重连/重试）；`ios/project.yml:63-64`（`UIBackgroundModes: [audio]`） | 单测 `testAudioLifecycleReducer`；`project.yml` 含 audio 后台模式；构建后需核对 IPA plist | 来电/锁屏/后台/拔耳机/网络切换 5 场景（待真机） |
| R2-F-05 通话↔文字/计时/挂断/落库 | P1 | Fix-A | 独立复核通过（代码+单测+构建；真机门禁待验） | `VoiceCallLogic.swift:342`（`VoiceCallRecord` 编解码/存储）；`VoiceCallController.swift:118,252`（通话时长/挂断/转写走 `HermesWorkspaceModel.send`）；`VoiceCallView.swift:162`（时长显示） | 单测 `testCallRecordCodableDurationAndStore`；转写使用同一 `sessionID`；挂断清理任务/引擎 | 挂断后会话可见转写/回复、重启记录可查（待真机） |
| R2-F-17 DSH WebView 内存/关闭/超时 | P1 | Fix-B | 独立复核通过（代码+单测+构建；真机门禁待验） | `DSH/DSHLifecycleLogic.swift:19-27,161-170`（12s 超时、`maxWarmSessions=1`、内存牺牲策略）；`DSH/DSHWebSession.swift:467-495,1152-1177,1373-1472`（超时、崩溃一次自动恢复、内存告警、池）；`DSH/DSHInstanceStore.swift:419-432`（`consoleDidDismiss` discard）；`DSHHubView.swift:143,155-159`（prewarm） | `NexusSelfTest` 新增生命周期/视口断言；代码 grep 有内存告警处理；IPA 构建后需真机验证 | SE 3 实例切换内存 3 轮差 <10%、内存告警后 warm ≤1、黑洞 15s 错误+重试（待真机） |
| R2-F-20 Hermes 双数据流/旧 API 启动加载 | P1 | Fix-A/B | 独立复核通过（代码+单测+构建；真机门禁待验） | `Models.swift:100-113`（`HermesLegacyGating` 默认非 legacy + `allowsLegacyRequest(path:)`）；`AppModel+Chat.swift:9-37`（旧 `onChatAppear/selectEngine(.hermes)` 门控；`loadSessions` 缓存 TTL 45s `:57-98`）；`AppModel.swift:214-231`（启动只走新链路）；`ChatView.swift:32`（新工作区）；`AppModel+Dot.swift:45-57`（非 legacy 仅 `/api/dot/*`，`dotMessages=[]`）；`:71-185`（`loadDotMessages/newDotSession/sendDot/stopDot` 全部 `#if NEXUS_HERMES_UI_LEGACY`）；`DotView.swift:198-210`（非 legacy 仍显示 Dot 只读说明与“进入 Hermes 对话”）；`ChatView.swift:592-896`（旧 `HermesChatView` 整段 `#if NEXUS_HERMES_UI_LEGACY`）；`AppModel+Chat.swift:57-125`（`loadSessions/loadMessages/loadOverlay` hermes 非 legacy 早退） | `NexusSelfTest` 断言 `!legacyLoadingEnabled`、`!allowsLegacyRequest(path:"api/agents/hermes/sessions/s1/messages")`、`allowsLegacyRequest(path:"api/dot/status")`；非 legacy 启动只请求 `/api/dot/status|briefing|memory`，旧 `/api/agents/hermes/sessions*` 路径不出现在默认编译产物 | 真机启动 trace 复核、Dot/Hermes 状态一致（构建后） |

## 2. 其余 R2-F（30 项）

| 编号 | 严重度 | 负责人 | 状态 | 修改（文件:行号） | 验收/遗留 |
|---|---|---|---|---|---|
| R2-F-06 语音权限去设置 | P2 | Fix-A | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `HermesAudioSupport.swift:13,26-29,135-138`；`HermesComposerView.swift:78-90`（`UIApplication.openSettingsURLString` 按钮） | 拒绝后按钮→设置→回前台重试（真机） |
| R2-F-07 语音栈/文档收敛 | P2 | Fix-A | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `docs/19-全双工语音实现.md:3-7,138-158`（已挂载+后端未注入+路径 A）；`docs/hermes-integration/SERVICES-B.md:168-171`（路径 A 与 experimental 边界）；`VoiceService.swift` 未接 UI | `voice-live`/`voice_rt` 仅 experimental；docs 与 `server.py:1702-1707` 一致 |
| R2-F-08 Hermes 流式刷新/渲染 | P2 | Fix-A | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `HermesWorkspaceModel.swift:493-533`（100ms 合并、`session.*` 200ms 合并、`message.complete` 校准、signpost）；`HermesSignposts.swift:1-13`；`HermesMarkdownText.swift:55-73`（parse 缓存） | 单测 delta/合并；后续以 signpost 真机 p95 判定 |
| R2-F-09 旧 App 发送链/主线程 IO | P2 | Fix-A | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `AppModel+Chat.swift:258-356`（删发送前 loadAttachments、删完成后 loadSessions、SSE 后台解码 `:47-53`）；`ChatView.swift:459,473,883`、`DSHViews.swift:284`、`SharedViews.swift:629`、`HermesComposerView.swift:381`（`Task.detached` 读文件）；`AppModel.swift:630-640`（任务刷新 800ms） | 网络计数/主线程卡顿真机验收 |
| R2-F-10 SSE 传输复用 | P2 | Fix-A | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `URLSessionHTTPTransport.swift:43-117`（共享 `URLSession`、delegate 路由、per-task unregister、取消不销毁） | `testTransportReusesSharedStreamingSession` 绿；3 次流 1 次 TLS（真机/抓包） |
| R2-F-11 启动/缓存/预热 | P2 | Fix-B | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `AppArchitecture.swift:364-400`（`TimedCache` TTL45s）；`AppModel+Chat.swift:57-98`（会话缓存）；`AppModel.swift:168`（`sessionCache`）；`DSHInstanceStore.swift:183-214`（metadata TTL60s）；`DSHWebSession.swift:1422-1430`（prewarm）；`DSHHubView.swift:143,155-159` | `NexusSelfTest` 缓存/网络计数断言；真机切前台/DSH 二次打开 <1s |
| R2-F-12 轮询/动画/度量 | P2 | Fix-A | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `HermesAudioSupport.swift:165,295`（AVAudioPlayerDelegate 替代 Timer）；`HermesWorkspaceModel.swift:619-640`（按最早过期调度 expiry）；`HermesConversationView.swift:151-166,257`（仅 nearBottom/新消息滚动）；`HermesSignposts.swift` | 无播放时 0 Timer；signpost 可复现报表；真机 60fps |
| R2-F-13 composer tint 层序 | P2 | Fix-A/C | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `HermesComposerView.swift:196-204`（material 在下、`background.opacity(0.30)` 在上、0.5pt 顶线）；`HermesConversationView.swift:158-160`（safeAreaInset 真穿栏） | 真机浅/深色/高亮内容对比 ≥4.5:1（截图矩阵） |
| R2-F-14 半透明/对比/描边 | P2 | Fix-C | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `NexusDesignTokens.swift:14-46`；`DesignSystem.swift`/`HermesTheme.swift` token 别名；`HermesMessageViews`/`HermesInteractionViews`/`HermesAttachmentViews`/`CodexView.swift:120`/`DSHConsoleView.swift` scrim 实色；`CONTRAST.md` | 静态对比表通过；真机截图复核 |
| R2-F-15 视觉验收/设计系统 | P2 | Fix-C | 部分（真机待验） | `NexusDesignTokens` 新 target（`Package.swift:14-20,32`；`NexusCore/Package.swift:20`）；`DesignSystem.swift:28-53`；`HermesTheme.swift:4,12-38`；composer `@ScaledMetric`；`SCREENSHOT-MATRIX.md` | token 单一定义；截图矩阵 S-01..S-10 待真机；`deviceVerified=false` |
| R2-F-16 DSH 字体/间距/shim | P2 | Fix-C | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `DSHConsoleView.swift:352,460,528,541,709,817,821`（`NexusFont.caption2`）；删除 `DSHLegacyStyle.swift`；DSH spacing 用 `NexusSpace` | grep DSH 无原始 `.caption2`；`Palette/NexusBackground` 0；真机浅/深色 |
| R2-F-18 崩溃/白屏/登录判定 | P2 | Fix-B | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `DSHWebSession.swift:1029-1083`（didFinish 策略）；`:1092-1142`（DOM/cookie 探测）；`:1152-1177`（进程杀自动重试 1 次）；`DSHLifecycleLogic.swift:30-159`；`DSHCoordinator.swift` 错误映射 | `NexusSelfTest` 生命周期断言；真机强杀 3s 内恢复或明确重试；空 DOM/登录页→重新配对 |
| R2-F-19 DSH 1280 可读性 | P2 | Fix-B | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `DSHLifecycleLogic.swift:7-17`（`DSHViewportMode`）；`DSHWebSession.swift:186-215,456-463`（桌面/适应屏幕 JS 切换）；`DSHConsoleView.swift:160-170`（顶栏菜单切换）；`DSHInstanceStore.swift:180,216-224`（持久化） | 真机 SE/Pro Max 竖/横可读，或明确仅桌面/横屏；默认 1280 保留 |
| R2-F-21 DSH 管理入口收敛 | P2 | Fix-B | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `DSH/DSHCoordinator.swift:7-45`；`DSHInstanceStore.swift:415-432`（`openConsole`/`consoleDidDismiss`）；`DSHConsoleView.swift:128-213,1016-1029`（`DSHConsoleBar` 单一管理菜单、`DSHInstanceManagerView`）；`DSHHubView.swift`、`SettingsView.swift:169`、`DevicesView.swift:91` | grep `consolePresented = true` 仅 store/coordinator；各入口同一管理页；真机无双 fullScreenCover |
| R2-F-22 DSH 术语 | P2 | Fix-B/C | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `DSHHubView.swift:5,24,116`；`DSHConsoleView.swift:192,244,251,282,435,541,1019,1028`；`AppGuideView.swift` 术语表；Core catalog 重命名/清旧词 | 全仓 grep `DSH 桌面版/完整桌面版/远程桌面工作台`=0；本地化 1818/1818 `hardcoded 0` |
| R2-F-23 DSH↔对话边界/死分支 | P2 | Fix-B | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `Models.swift:148-182`（`ChatEngine` 仅 provider/hermes/codex）；`ChatView.swift:22-36,104-114`（无 DSH fallback）；`AppModel+Chat.swift:20-37`；`AppModel.swift:180`（旧 storageKey 迁移） | `NexusSelfTest` 断言 dsh/dshmac 不再是 ChatEngine；无 silent Hermes fallback |
| R2-F-24 DSH 深链会话恢复 | P2 | Fix-B | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `DSHCoordinator.swift:22-44`（`handle(url:)`/`openTarget`）；`Models.swift` `NexusDeepLink.dshSessionID/dshTaskID`；`AppModel.swift:715-727`；`DSHViews.swift:84-91`；`DSHHubView.swift:133-151` | `NexusSelfTest` 深链解析；真机冷/热深链落到具体会话/任务（D-04） |
| R2-F-25 DSH 顶栏/错误态 | P2 | Fix-C | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `DSHConsoleView.swift:128-213`（`DSHConsoleBar`）；`:358-403`（错误态）；`:608-764`（saveError ErrorBanner + 滚动/聚焦）；`:236-279`（EmptyStateView） | 顶栏实现 1 处；真机添加失败在字段/顶部可见 |
| R2-F-26 DSH 连接聚合/死分支 | P2 | Fix-B | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `AppArchitecture.swift:6-90`（`ConnectionSignal`/`ConnectionStatusAggregator`/`ConnectionOverview`）；`ConnectionOverview.swift:1-100`（设置/设备/DSH 共享 strip）；`DSHInstanceStore.swift:226-240`；删除 `#available(iOS 17)`/`nonPersistent` DSH 分支 | `NexusSelfTest` 聚合优先级断言；grep DSH 无旧 `#available`/`nonPersistent` |
| R2-F-27 三状态源（结构性） | P2 | Fix-B | 后续（部分） | `AppArchitecture.swift:58-90`（聚合器）；`ConnectionOverview.swift`（共享状态条）；`AppModel`/`HermesWorkspaceModel.shared`/`DSHInstanceStore.shared` 仍三所有者 | 本轮不做 `SessionRepository` 大重构；同一实体状态已可在设置/设备/DSH 聚合展示；完整单一事实源列后续里程碑 |
| R2-F-28 通知双源 | P2 | Fix-B | 部分 | `HermesKitUI/State/HermesNotificationRouting.swift:63-185`（事件路由/Feed 去重/clear）；`HermesNotificationCenter.swift:52,91-95`；`AppModel.swift:482`（`NotificationBadgeAggregator` 全局去重）；`NexusSelfTest:577-607` | Feed/路由/去重已落地；全局铃铛与 Hermes 内铃铛 UI 未完全合并，保留未读汇总；后续收口 |
| R2-F-29 深链/导航分散 | P2 | Fix-B | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `AppRoute.swift:1-19`；`AppCoordinator.swift:5-59`；`RootView.swift:61-68`（单点 onOpenURL）；`NexusApp.swift` 删除重复 `onOpenURL`；`DSHCoordinator.openTarget` | `NexusSelfTest` 路由表断言；真机三 scheme 冷/热无重复/双 sheet（D-04） |
| R2-F-30 错误/连接状态碎片化 | P2 | Fix-B | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `AppArchitecture.swift:93-292`（`ErrorPresenter` 断网/401/5xx/未配对/无权限，detail 折叠诊断）；`APIClient.swift:35-49,127`（网络计数）；`AppModel.swift:254,313`；`DSHInstanceStore.swift:449-451`；`DSHPairing`/`DSHPreflight` 人话错误 | `NexusSelfTest:509-531` 错误映射 10+ 断言；无裸 HTTP 码/堆栈主提示 |
| R2-F-31 三套传输栈（结构性） | P2 | Fix-B | 后续（部分） | 本轮只做 `URLSessionHTTPTransport.swift:43-117`（SSE 共享 session）与 `ErrorPresenter`/`NetworkMetrics`；`APIClient`/`HTTPClient`/`GatewayClient` 未合并 | 传输统一列后续；本轮 F-10/F-30 已交付 |
| R2-F-32 可维护性 | P2 | Fix-B/C | 部分 | 新增 `AppArchitecture.swift`/`ConnectionOverview.swift`/`DSHLifecycleLogic.swift`/`DSHCoordinator.swift`；删除 `DSHLegacyStyle.swift`；新增 `NexusDesignTokens`；`NEXUS_HERMES_UI_LEGACY` 仅回滚开关；大文件 `AppModel`/`HermesWorkspaceModel`/`DSHWebSession`/`DSHConsoleView` 仍在 | 后续继续拆 `DSHWebSession`/`AppModel`；当前 grep `DSHLegacyStyle`=0、token 单一来源 |
| R2-F-33 Hermes 身份/默认 Gateway | P2 | Fix-B | 部分 | `AppArchitecture.swift:406-430`（`HermesGatewayURL.derive`）；`ChatView.swift:32`（默认派生为同源 `/hermes`）；`HermesConnectionSheet.swift:53-58`（令牌步骤已有）；OAuth/PKCE 未接 | `NexusSelfTest:635-645` 派生断言；首次连接预填正确 Gateway；OAuth 列结构性后续 |
| R2-F-34 首次引导 | P2 | Fix-C | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `AppGuideView.swift:108-180`（快捷开始/连接 Hermes/配对 DSH/0.35s 时序）；`RootView.swift:43-60`（快捷动作）；`DSHInstanceStore.swift:174`（`addPresented`）；`DSHHubView.swift:118-125` | `GUIDE-WALKTHROUGH.md`；真机首次 ≤3 步/配对 2–3 页（D-05） |
| R2-F-35 文档统计一致性 | P2 | Fix-C/集成 | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `docs/RELEASE-NOTES-0.8.1.md`（历史 0.8.1 修正）；`docs/audit/2026-12-25-三师会审/FIX-REPORT.md` 头部与表一致；`docs/merge/NEXUS-MERGE-REPORT.md`；`docs/19-全双工语音实现.md`；新增 `docs/RELEASE-NOTES-0.8.2.md`、本报告 | 旧口径 grep 0；0.8.2(16) 版本/验证/限制齐全；真机状态如实 `false` |
| R2-F-36 本地化检查器 | P2 | Fix-C | 代码已修（本地测试+构建通过；独立复核未逐项覆盖；真机待验） | `tools/check_localization.py:88-89,492-498,601-649`（decoded runtime key、字面 `\n` 报错）；`tools/tests/test_check_localization.py`（28 test，总 tools tests 38） | 本机 exit 0；1818/1818（UI 925 + Core 893）；hardcoded 0；warnings 2→0（本轮清掉 `voice.call.aec`、`供应商` 两条） |
| R2-F-37 测试/真机/证据链 | P2 | Fix-C/集成 | 部分（构建已通过；真机/截图待验） | `.github/workflows/ios-unsigned-ipa.yml:135-144`（完整 build.log 入 artifact + always）；`docs/audit/round2/TEST-EVIDENCE.md`、`SCREENSHOT-MATRIX.md`、`GUIDE-WALKTHROUGH.md`、`CONTRAST.md`；`FIX-REPORT-R2.md` | 本地：swift test 189/7、tools 38、l10n 1818、secrets 0、fixtures 44、DSH harness 35、parse/dump 通过；**新构建与真机 D-01..D-05 待下一 worker**；`deviceVerified=false` |

## 3. 本机真实自测结果（2026-12-25，Linux Swift 6.1.2）

- `source /opt/data/toolchains/swift-env.sh && cd ios/Modules/NexusHermesKit && swift test`：**189 tests, 7 skipped, 0 failures**（含 VoiceCallLogicTests 10 项）。
- `python3 -m unittest discover -s tools/tests -p 'test_*.py'`：**38 tests OK**（checker 28）。
- `python3 tools/check_localization.py`：**exit 0**；**1818/1818**（UI 925 + Core 893）；missing 0；hardcoded 0；warnings 0。
- `python3 tools/check_secrets.py --root . --json`：**errors 0 / warnings 0**。
- `bash tests/hermes-compatibility/run_selftest.sh`：**44 tests, ALL SELFTESTS PASSED**。
- DSH 纯逻辑 harness（`DSHPairing.swift` + `DSHBridgeSupport.swift` + `/tmp/main.swift` 编译）：**35/35 passed**。
- `swiftc -parse`：54 个改动/新增 Swift 全部通过。
- `swift package dump-package`：`NexusCore` / `NexusHermesKit` 均 exit 0。
- YAML/JSON：`project.yml` YAML 合法；两个 `Localizable.xcstrings` JSON 合法。
- **构建/自测已运行（2026-12-25 后续）**：`NexusSelfTest 287/287`、nexus-ci run `51747880760` success、IPA 9,301,195 bytes / `56bd024b…`、Widget 0.8.2(16)、catalog 1818、`UIBackgroundModes=[audio]` 均实测；详见 `DELIVERY.md`/`verification.json`。
- **仍未运行**：真机/模拟器/截图（0 项，`deviceVerified=false`）；D-01..D-05 与截图矩阵待真机；独立复核 v2 仅覆盖 7 项 P0/P1（代码+单测+构建口径），P2 未逐项独立复核。

## 4. 合并冲突与集成决定

- `Fix-B` 合并冲突：`AppModel+Chat.swift`（保留 Fix-A 的 `HermesLegacyGating` 与 DSH 引擎枚举移除，叠加 Fix-B 缓存/错误映射）；Core `Localizable.xcstrings`（三方语义合并：base 848 → ours 849、theirs 889，合并后 890；保留 Fix-A 状态来源 key，吸收 Fix-B 新增 73 key、删 32 个旧术语 key，最终 893）。
- `Fix-C` 合并冲突：`HermesComposerView.swift`（Fix-A 通话/自动朗读 + Fix-C `@ScaledMetric` 属性并集）；`DSHConsoleView.swift`（以 Fix-C 顶栏/视觉/EmptyState 为骨架，重新应用 Fix-B 的 `DSHConsoleBar` 菜单管理、视口切换、`DSHInstanceManagerView`、`DSHCoordinator.open`、无障碍/DOM 化文案）；`DSHHubView.swift`（保留 Fix-B `showManage`/`nativeServerRequested`/`DSHCoordinator`，吸收 Fix-C `store.addPresented` 绑定与连接概览；新增 sheet 完成后延迟 `DSHCoordinator.open`）；`docs/19`（Fix-A 路径 A/experimental + Fix-C 已挂载口径合并）；`docs/merge/NEXUS-MERGE-REPORT.md`（Fix-A + Fix-C 段落并集，后补 Fix-B/集成）。
- 版本：`project.yml` 四处 + `AppModel.appVersion/appBuild` + `NexusSelfTest` 断言 + `build-unsigned-ipa.sh` 默认 + workflow 默认/校验统一 **0.8.2(16)**。
- 未改 `master`、未 force、未触发 nexus-ci；未输出凭据。

## 5. 遗留/风险（给独立复核与下一 worker）

1. **真机/模拟器 0 项**：`deviceVerified=false`；D-01..D-05（全双工/AEC/打断、TTS 首包、DSH 内存/进程杀、深链三 scheme、首次引导）与截图矩阵待真机。
2. **macOS 预构建未在本机编译**：`NexusSelfTest` 需 Xcode；已做 `#if os(iOS)` 守卫与 grep 检查；构建 worker 需验证 `DSHConsoleView` 大合并、`NexusDesignTokens` 新 target、新 `#if` 分支与 SwiftUI 类型。
3. **新构建已跑通（2026-12-25 后续）**：0.8.2(16) 已由 nexus-ci run `51747880760`（源码 `372c157`，镜像 `a92e612`）构建成功；IPA 9,301,195 bytes / `56bd024b…`；artifact/verification/IPA SHA 已归档到 `/opt/data/nexus-release-candidates/0.8.2-hermes-dsh/`；镜像 workflow 保留 nexus-ci main `7baf1ca` 完整日志版（源 workflow 的 0.8.2 默认值/构建号校验/build.log 上传因 token 无 workflow scope 未入镜像，构建号已人工校验 0.8.2/16）。
4. **结构性后续**：三状态源仍三所有者（R2-F-27）、三套传输（R2-F-31）、DSH 双铃铛 UI 未完全合并（R2-F-28）、OAuth/PKCE（R2-F-33）、大文件拆分（R2-F-32）均不在本轮 P0/P1。
5. **服务端 voice_rt/voice-live**：仍 experimental、后端未注入、非实时 WS；App 正式语音为路径 A；未改 `prototype/server.py`。

## 6. 独立复核结论与 P2/遗留更新（2026-12-25，VERIFY-R2 v2）

- 独立复核报告：`docs/audit/round2/VERIFY-R2.md`（v1 基线 `68a2c6e` 判 5 通过/1 不通过/1 部分；v2 基线 `372c157` 判 **7 通过 / 0 不通过 / 0 部分**，口径为代码+单测/自测+构建；真机 0 项）。
- P0/P1 清零：R2-F-01（全双工通话/控制器/接线/构建，`VoiceCallController.swift` 已编入 Release-iphoneos、`BUILD SUCCEEDED`、NexusSelfTest 287/287）、R2-F-02（TTS 分句/缓存/lease/delegate/自动朗读）、R2-F-03（AEC/VAD/barge-in/静音/诚实文案）、R2-F-04（AudioSession/生命周期/后台/重连/plist audio）、R2-F-05（同 session/记录/计时/挂断清理）、R2-F-17（DSH 内存/超时/预热/进程杀自动恢复）、R2-F-20（Dot 旧 Hermes API 门控 + `allowsLegacyRequest` 断言；非 legacy 启动不再请求旧 sessions/messages API）。
- P2 状态：
  - `部分`：R2-F-15（token/截图矩阵待真机）、R2-F-28（Feed/路由/去重已落地；双铃铛 UI 未完全合并）、R2-F-32（新增架构/token/删除 shim；大文件仍待拆）、R2-F-33（默认 Gateway 派生完成；OAuth/PKCE 未做）、R2-F-37（构建已通过；真机/截图矩阵待验）。
  - `后续（部分）`：R2-F-27（三状态源仍三所有者，未做 `SessionRepository`）、R2-F-31（三套传输栈未合并；本轮 F-10/F-30 已交付）。
  - 其余 P2（R2-F-06..14、16、18、19、21..26、29、30、34、35、36）：代码已修、本地测试/构建通过；独立复核未逐项覆盖，真机/截图/网络 trace 待验（详见各行）。
- 非阻塞 P2 残留（VERIFY-R2 v2 §回归与新发现 3）：`VoiceCallController.swift:182` `#available(iOS 17` 死分支；`setVoiceProcessingEnabled(true)` 用 `try?` 吞错且 `aecMode` 固定 `ios.voice_processing`（失败无降级提示）；`VoiceCallController.fail()` 不写 `VoiceCallRecord`、不 `coordinator.deactivate()`；`HermesLegacyGating.allowsLegacyRequest` 目前仅被 NexusSelfTest 消费、未接入 `APIClient` 纵深防御；`DSHConsoleView.swift:80` `onChange(of:perform:)` iOS 17 弃用警告。
- 真机门禁（仍未验）：D-01 全双工/AEC/外放 10 轮/≤300ms 打断/来电锁屏后台路由网络；D-02 TTS 首句 <500ms/停止 0 残留；D-03 DSH SE 3 实例内存差 <10%/告警后 warm ≤1/黑洞 15s/进程杀；D-04 深链冷热/三 scheme；D-05 首次引导与截图矩阵（`SCREENSHOT-MATRIX.md`）。未完成前 `deviceVerified=false`，不得称“已全双工/已验证”。

## 7. 0.8.3(17) 增量：任务页 P0 时间解码（修复 R2 之外的新 P0）

- 背景：任务页 `/api/tasks/v2` 返回 ISO 字符串/秒值/混合类型时间导致 iOS `TaskV2` 整页解码失败。0.8.3 合并 `fix/tasks-time-decode` @ `3926d17`（`f181254`）修复。
- 服务端：`prototype/projects_tasks_api.py:50,219-300,388,426-600,980-984` 统一输出 epoch ms 或 null（tasks/scheduled/history/detail/events/timeline/我的会话）。
- iOS：`ios/NexusCore/Sources/NexusCore/NexusFlexibleTime.swift:1-148`（`millis(fromEpoch:)`/`millis(from:)`/`decodeMillis`/`nexusDecodeMillis`）；`Models.swift:629,696-698,730,747,770` 应用于 `TaskV2`、`TaskV2Event`、`TasksV2Response`、`TaskV2Detail`；非对象条目过滤不整页失败。
- 测试：`prototype/tests/test_projects_tasks_api.py` 新增 5 类时间测试，`python3 -m unittest discover -s prototype/tests -p 'test_*tasks*.py'` → **17 tests OK**；`NexusSelfTest/main.swift:178-202` 新增任务时间容错断言。
- 版本/文档：本分支同时合并 0.6.1 玻璃复刻（`feat/glass-hermes`/`feat/glass-app`），版本升至 **0.8.3(17)**；详见 `docs/RELEASE-NOTES-0.8.3.md`、`docs/audit/glass-0.8.3/FIX-REPORT-GLASS.md`。
- 验证：`swift test` 189/7 skipped/0 failures；任务 17 OK；l10n 1829/1829；tools 38 OK；secrets 0/0；fixtures 44；DSH harness 35/35。真机/新构建仍待。
