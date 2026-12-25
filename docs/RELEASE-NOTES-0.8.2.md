# Nexus 0.8.2（Build 16）发布说明（候选）

- 日期：2026-12-25
- 分支：`feat/nexus-hermes-dsh-merge`（基线 `6814539`/0.8.1(15)；Fix-A `56e9c4e` → Fix-B `969085b`（merge `836bfe3`）→ Fix-C `700d8d7`（merge `69f55e6`）→ 本文档/集成提交）
- 版本：**`0.8.2 (16)`**；App 与 `NexusHermesWidgets` 同步；最低系统 **iOS 17.0**（不变）。
- 主题：第二轮全量审计（R2-F-01..37）修复集成：全双工语音通话（路径 A）、TTS 分句流水/缓存、AEC/VAD/barge-in、音频生命周期/后台/中断/重连、通话记录落库、DSH 生命周期/内存/超时/登录检测/术语/入口、Hermes 启动门控/通知/深链/错误映射、视觉/毛玻璃/本地化检查器/文档与证据链。
- 状态：**候选已构建并通过独立复核（代码+单测+构建口径）；尚未真机验收**（`deviceVerified=false`）。0.8.2(16) 构建：nexus-ci run `51747880760`（attempt 1 success；源码 `372c157`，镜像 `mirror/0.8.2-372c157` @ `a92e612`）；IPA 9,301,195 bytes / SHA-256 `56bd024bd25550ade336c36a8795b6b1b9b1e55296760ccc6de653521bf9094b`；预发布 **`hermeskit-0.8.2-rc`**（prerelease、非 latest）：https://github.com/lacang/nexus/releases/tag/hermeskit-0.8.2-rc 。独立复核：`docs/audit/round2/VERIFY-R2.md` v2 **7/7 通过**（R2-F-01/02/03/04/05/17/20；真机 0 项）；`NexusSelfTest 287/287`、`swift test 189/7 skipped`、catalog 1818、`UIBackgroundModes=[audio]` 实测。未改 `releases/*`、未推 `master`、未 force。历史 0.8.1(15) IPA/run 51729808772 对应旧 commit `9e155bc`，不代表本版本。

## 一、Fix-A：全双工语音/音频/TTS 与回复速度

- **R2-F-01（P0）全双工通话（路径 A）**：新增 `VoiceCallController`/`VoiceCallView`/`VoiceCallLogic`（状态机 idle→connecting→listening→thinking→speaking→ended/failed、VAD、barge-in、计时、挂断、`VoiceCallRecord` 落库）。单个 `AVAudioEngine` 同时采集与播放，开启系统 voice processing；输入 16k PCM WAV → `/api/audio/transcribe` → 当前 Hermes `sessionID` 的 `send` → 流式回复 → 分句 `/api/audio/speak` → 队列播放；入口在 Hermes composer（电话按钮）。**注意**：真机 AEC/自触发/打断/来电/锁屏/路由/网络切换未验，未达门禁前不得宣称“已全双工”。
- **R2-F-02（P1）TTS 分句流水**：按 `。！？!?；;\n` + 长句逗号/120 字切分；LRU 24 缓存；首句先播；`ttsLease` 通话/朗读租约；停止/barge-in 取消在途任务；`AVAudioPlayerDelegate` 替代 0.25s Timer；保留手动朗读并加自动朗读开关。
- **R2-F-03/04/05（P1）**：`AudioSessionCoordinator` 统一 `.playAndRecord/.voiceChat`/active/route，监听 interruption/routeChange/mediaServicesWereReset；`project.yml` 加 `UIBackgroundModes: [audio]`；scenePhase/NWPathMonitor 重连 + 一次重试；麦克风拒绝“去设置”；通话转写进入同一 Hermes 会话，挂断可查记录。
- **R2-F-06/07**：权限引导；`docs/19` 与 `SERVICES-B` 统一为“voice_rt 已挂载但后端未注入/AEC 降级/HTTP 非 WS；App 正式语音走路径 A；voice-live/voice_rt experimental”。
- **R2-F-08/09/10/12**：Hermes 30ms→100ms 合并、`session.*` 200ms 合并、`message.complete` 校准、4 个 signpost、Markdown parse 缓存；旧 App 删发送前 `loadAttachments`/完成后 `loadSessions`，文件读取与 SSE 解码移后台；SSE 共享 `URLSession`（连接复用、per-task delegate、取消不销毁 session）；expiry 按最早过期调度；滚动仅 nearBottom/新消息。
- **R2-F-13**：composer 层序改为 `Rectangle().fill(.regularMaterial)` 在下、`background.opacity(0.30)` 在上，保留 0.5pt 顶线（真机对比待验）。
- **R2-F-20**：旧 `onChatAppear/selectEngine(.hermes)/loadSessions("hermes")` 收进 `HermesLegacyGating`（默认非 legacy 不请求 `/api/agents/hermes/sessions`）。

## 二、Fix-B：DSH 生命周期/入口/连接与错误统一

- **R2-F-17（P1）**：`DSHMemoryPressurePolicy.maxWarmSessions=1`；`consoleDidDismiss` 释放 active WebView；`didReceiveMemoryWarningNotification` 丢弃非活跃 session；12s 加载超时 → `DSHLoadIssue`+重试；DSH Hub 预热活跃实例（`prewarm`）；`applyViewportMode` 不重载页面切换“桌面 1280/适应屏幕”。
- **R2-F-18**：`didFinish` 后 JS 探测 DOM/readyState + 会话 cookie/401 判定（`DSHDidFinishPolicy`）；空白/登录页/未配对不再误标已配对；WebContent 进程被杀自动重试 1 次（0.8s 退避），失败显示明确重试/草稿丢失提示。
- **R2-F-21/22/23/24**：`DSHCoordinator` + `DSHInstanceManagerView` 统一控制台/管理入口；`DSHConsoleBar` 单一顶栏（菜单含实例切换、管理、视口模式）并移除重复 ellipsis；术语统一为“DSH / 本机 DSH / Mac 工作台 / 远程桌面 / DSH 控制台”；`ChatEngine` 删除 `.dsh/.dshmac`，不再静默回落 Hermes；DSH 深链/通知按 session/task 进入原生会话或匹配远程实例，无 id 落 Hub。
- **R2-F-26/30/33**：新增 `AppArchitecture`（`ConnectionSignal/ConnectionStatusAggregator/ConnectionOverview`、`ErrorPresenter` 错误码→人话+诊断、`NotificationBadgeAggregator`、`TimedCache`、`HermesGatewayURL`）与 `ConnectionOverviewBar`（设置/设备/DSH 共用）；Hermes 默认 Gateway 按 Nexus 地址派生同源 `/hermes`；401/403/5xx/未配对/无权限有统一人话+动作，服务端 detail 折叠到诊断。
- **R2-F-28/29**：新增 `HermesNotificationRouting`（事件→通知路由、Feed 同 key 去重/clear）；`HermesDeepLinkRouter` 经 `AppCoordinator` 单点路由；`RootView` 单一 `onOpenURL`，`NexusApp` 删除重复处理；Hermes 深链切对话 Tab 而非 sheet。
- **R2-F-11**：会话缓存 TTL 45s（stale-while-revalidate）、DSH 元数据 TTL 60s、DSH 预热。
- **部分/后续**：R2-F-27 三状态源未做 `SessionRepository` 重构；R2-F-31 传输栈未合并；R2-F-28 双铃铛 UI 未完全合并；R2-F-33 OAuth/PKCE 未做。

## 三、Fix-C：视觉/毛玻璃/引导/检查器/文档

- **R2-F-14**：非材质半透明改实色/`NexusStateTint` 白名单；结构描边统一 `separator`；DSH loading/error scrim 全实色；对比表见 `docs/audit/round2/CONTRAST.md`。
- **R2-F-15/16**：新增 SwiftPM target `NexusDesignTokens`（唯一 token 来源），`DesignSystem`/`HermesTheme` 仅别名；composer/消息/DSH 顶栏 `@ScaledMetric`/Dynamic Type；DSH 改用 `NexusFont.caption2`（12pt）与 `NexusSpace` 8/12/16/24；**删除 `DSHLegacyStyle.swift`**（Palette/NexusBackground/nexusCard shim）。
- **R2-F-25**：DSH 顶栏合并为 `DSHConsoleBar`；关闭按钮统一 `.body`；添加页 saveError 改 `ErrorBanner` + 滚动/聚焦字段；空态复用 `EmptyStateView`。
- **R2-F-34**：OnboardingView 新增“连接 Hermes”“配对 DSH”快捷动作（延迟 0.35s 避免 presentation 冲突）；DSH 配对 2–3 页；走查见 `docs/audit/round2/GUIDE-WALKTHROUGH.md`。
- **R2-F-35/36/37**：文档口径统一（FIX-REPORT 头部与表一致、历史构建 15、0.8.2 版本/验证/限制）；`check_localization.py` 仅 decoded runtime key 匹配 + 字面 `\n` 报错 + 回归测试；workflow 保留完整 `ios/build.log` 入 artifact + always 上传；归档 `TEST-EVIDENCE.md`/`SCREENSHOT-MATRIX.md`/`CONTRAST.md`/`LOCALIZATION-WARNINGS.md`。
- 本轮合并后再修两条本地化 warning：`voice.call.aec` 去掉未解释拉丁词；`供应商读取失败…` → `服务商读取失败…`。

## 四、版本与工程

- `ios/project.yml`：App/Widget 的 `CFBundleShortVersionString`/`MARKETING_VERSION` = `0.8.2`，`CFBundleVersion`/`CURRENT_PROJECT_VERSION` = `16`；`UIBackgroundModes: [audio]`；iOS 17.0。
- `AppModel.appVersion = "0.8.2"`、`appBuild = "16"`；`NexusSelfTest` 版本/构建断言同步（含 `!HermesLegacyGating.legacyLoadingEnabled`、DSH 生命周期/连接聚合/错误映射/深链/通知/缓存/Gateway 派生等新断言）。
- `ios/build-unsigned-ipa.sh` 默认 `0.8.2`；`.github/workflows/ios-unsigned-ipa.yml` 默认/兜底 `0.8.2`，构建后校验 `CFBundleShortVersionString=0.8.2`、`CFBundleVersion=16`。
- 新增 `NexusDesignTokens` target 与 `NexusCore` 包依赖；`NexusCore` 包平台 `.iOS(.v17), .macOS(.v13)`。
- 文档：`docs/RELEASE-NOTES-0.8.2.md`、`docs/audit/round2/FIX-REPORT-R2.md`、`docs/audit/round2/{FINAL-ISSUE-TABLE,DARIO-REVIEW,jobs,musk,altman}.md` 归档；`docs/merge/NEXUS-MERGE-REPORT.md` §9–§11；`docs/19`、`SERVICES-B.md` 同步。

## 五、本机验证（2026-12-25，Linux Swift 6.1.2）

- `swift test`（NexusHermesKit）：**189 tests / 7 skipped / 0 failures**（含 `VoiceCallLogicTests` 10 项）。
- `python3 -m unittest discover -s tools/tests -p 'test_*.py'`：**38 tests OK**（checker 28）。
- `python3 tools/check_localization.py`：**exit 0**；**1818/1818**（UI 925 + Core 893）；missing 0；hardcoded 0；warnings 0。
- `python3 tools/check_secrets.py --root . --json`：**errors 0 / warnings 0**。
- `bash tests/hermes-compatibility/run_selftest.sh`：**44 tests, ALL SELFTESTS PASSED**。
- DSH 纯逻辑 harness：**35/35 passed**。
- `swiftc -parse`：54 个改动/新增 Swift 全部通过；`swift package dump-package` 两包 exit 0；`project.yml` YAML 与两个 `Localizable.xcstrings` JSON 合法。
- **已运行（2026-12-25 后续）**：`NexusSelfTest 287/287 checks passed, failures=0`、nexus-ci run `51747880760` success（`BUILD_SECONDS=390`）、IPA 9,301,195 bytes / `56bd024b…`、Widget 0.8.2(16)、catalog 893+925=1818、`UIBackgroundModes=[audio]`；独立复核 `VERIFY-R2.md` v2 7/7 通过（代码+单测+构建口径）。
- **仍未运行**：真机/模拟器/截图（0 项）；D-01..D-05 与 `SCREENSHOT-MATRIX.md` 待真机。`deviceVerified=false`。

## 六、已知限制与真机门禁

1. **真机 0 项**：全双工同时说听、AEC 外放 10 轮 0 自触发、≤300ms 人声打断、来电/锁屏/后台/拔耳机/网络切换、TTS 首句起播 <500ms、通话记录/转写落库端到端，均待真机。
2. **DSH**：SE 3 实例切换内存差 <10%、内存告警后 warm ≤1、进程被杀 3s 内自动恢复、空白 DOM/登录页重配对、深链冷热落到会话/任务，待真机；默认仍桌面 1280（可切“适应屏幕”）。
3. **视觉**：浅/深色 × 竖/横 × 键盘 × 滚动 × App Switcher × 大字号截图矩阵待真机；对比度为静态计算。
4. **未做/后续**：OAuth/PKCE（Hermes 仍手填令牌，但默认网关已派生）、三状态源单一事实源重构（`SessionRepository`）、三套传输栈统一、DSH 双铃铛 UI 完全合并、`DSHWebSession`/`AppModel` 大文件拆分；`voice_rt`/`voice-live` 仍 experimental、后端未注入、非实时 WS；`prototype/server.py` 未改。
5. **构建**：0.8.2(16) 已由 nexus-ci run `51747880760` 构建成功并校验（IPA 9,301,195 bytes / `56bd024b…`；artifact `17834053303`；verification/toolchain 已归档）；镜像分支 `mirror/0.8.2-372c157` @ `a92e612` 保留 nexus-ci main `7baf1ca` 完整日志 workflow（源 workflow 的 0.8.2 默认值/构建号校验/build.log 上传因 token 无 workflow scope 未入镜像，构建号已人工校验 0.8.2/16；完整日志见 `/opt/data/merge-recon/nexus-ci-run-51747880760.log`）；历史 run 51729808772 日志缺口仍待镜像侧回补。
6. **编辑重发仍非服务端原子**；远程 Live Activity/APNs 等沿用 0.8.1 限制。
