# 达里奥独立复核证据（第二轮定稿支撑）

- 复核人：达里奥（主控汇总）
- 基线：`/opt/data/worktrees/nexus-hermes-dsh-merge` @ `6814539d3c7e131d9b25a22751ce38ec794686cc`（代码 `9e155bc`，0.8.1(15)），`git status --short` 0 行；只读，不改代码/工作树、不提交/推送、不输出凭据。
- 方法：不照抄三份报告；对 P0/P1 与主要争议点直接读源码、跑 grep/校验脚本、读 IPA/plist/toolchain/verification。运行态（真机/音频设备）不可测项如实标“待真机”，不伪造。
- 定稿表：`/opt/data/nexus-audit-reports/round2/FINAL-ISSUE-TABLE.md`（37 条，R2-F-01..37）。

## 1. 基线与产物独立核验

| 项 | 命令/读取 | 结果 |
|---|---|---|
| 工作树 HEAD/干净 | `git rev-parse HEAD && git status --short | wc -l` | `6814539…`；0 行改动 |
| IPA SHA-256 | `sha256sum …/Nexus-0.8.1-unsigned.ipa` 对照 `SHA256SUMS` | `97c6cd1c3a715ac9b499280a8519cade7ffe045f95e1b241660e44a7feed2ece`（两处一致） |
| IPA plist | `python3 zipfile/plistlib` 读 `Payload/Nexus.app/Info.plist` | version `0.8.1` build `15`；`MinimumOSVersion=17.0`；`UIBackgroundModes=None`；`NSMicrophoneUsageDescription` 存在 |
| 构建/自测 | `artifact/toolchain.txt` | NexusSelfTest **193/193**；Swift `Executed 179 tests, with 7 tests skipped and 0 failures`；`NEXUSHERMESKIT_TEST_EXIT=0` |
| CI 证据 | `verification.json` | source `9e155bc`；run `51729808772` runNumber 8 attempt 1 conclusion `success`；`deviceVerified=false`；catalog 848+908=1756；`addedHermesUIKeysVerified` 存在 |
| 完整 CI 日志 | `ls /opt/data/merge-recon` | 仅有 `build-0.8.1-build15-errors-51728897824.log`，无 `51729808772.log`；不伪造读取，记为证据缺口（R2-F-37） |
| 本地化 | `python3 tools/check_localization.py` | exit 0；`total=1756 translated=1756 missing=0`；`hardcoded: total=0`；另有 warnings 36（Latin token） |
| 工具测试 | `python3 -m unittest discover -s tools/tests -p 'test_*.py'` | `Ran 35 tests … OK` |

> 说明：`check_localization.py` 的 36 条 warning 不是失败，但未分类；已写入 R2-F-36 验收（技术词白名单/清理）。

## 2. 全双工独立复核（P0，R2-F-01）

### 2.1 现状（直接读代码，非照抄）

- `HermesKitUI/Conversation/HermesAudioSupport.swift:7-139`：听写 = `AVAudioRecorder` 录 `.m4a` → 停止后 `Data(contentsOf:)` 整文件读 → `HermesVoiceService.transcribe` POST `/api/audio/transcribe`；无流式、无通话态、无计时/挂断。
- 同文件 `:141-205`：朗读 = `/api/audio/speak` 返回 data URL → base64 解码 → `AVAudioPlayer(data:)`；`:166` 把 session 切到 `.playback`；`:195-205` 0.25s Timer 判停；无同时采集/播放。
- `HermesComposerView.swift:251-261,287-295`：仅 mic 开/停，转写 `appendDraft`；`HermesConversationView.swift:20,104-110,218-231`：朗读/停止单条消息。
- `HermesAttachmentPolicy.swift:81-120`：`HermesVoicePhase` 为 idle/recording/transcribing/speaking/failed，但 `speaking` 未接入通话。
- 独立 grep（命令与输出）：
  - `grep -rn 'api/voice' ios --include='*.swift' | wc -l` → **0**
  - `grep -rn 'voiceLive\|createVoiceLiveSession\|releaseVoiceLiveSession' <UI 目录> | wc -l` → **0**
  - `grep -rn 'AVAudioEngine\|setVoiceProcessingEnabled\|voiceProcessingEnabled' ios --include='*.swift' | wc -l` → **0**
  - `grep -rn 'interruptionNotification\|routeChangeNotification\|mediaServicesWereReset' ios --include='*.swift' | wc -l` → **0**
  - `grep -c 'UIBackgroundModes' ios/project.yml` → **0**
  - IPA plist `UIBackgroundModes=None`、`NSMicrophoneUsageDescription` 存在。
  - `grep -rn 'callDuration\|hangup\|挂断\|通话记录\|VoiceCall' ios --include='*.swift' | wc -l` → **0**
- 服务端：`prototype/server.py:1614-1619,1702-1707` 确认 `import voice_rt`、`configure(event_db=EVENTS_DB)`、`app.include_router(_voice_rt.build_router(auth_dependency=require_auth))` 已挂载；`prototype/voice_rt.py:385-411` 默认 `asr=tts=responder=None`；`:742-746` 无 ASR 写 `voice.asr.unavailable`；`:792-797` 无 responder 写 `voice.error`；`:830-833` 无 TTS 写 `voice.tts.unavailable`；`:198-240` AEC 仅 `DegradedEnergyGateAEC`（`process` 原样返回、`server_side_aec=false`、`verified_acoustic_aec=false`）；`:1160-1254` 端点为 HTTP 帧/文本+游标拉取，非 WS/WebRTC。
- 文档：`docs/19-全双工语音实现.md:3,5,154,163` 仍写“未修改 server.py / 尚未挂载 / `/api/voice/session` 仍不存在”，与 server.py 冲突；AEC/后端/真实流式缺口在 `:91-100,104-114,156-164` 已诚实记录。

**结论**：客户端不存在全双工通话（只是听写+单条朗读两个独立 controller）；服务端 voice_rt 已挂载但无真实后端且非实时 WS。**按本轮“真全双工”要求判 P0**；若产品改口径只做听写/朗读，必须改发布说明/UI 承诺，否认 P1 也不得再称“全双工”。

### 2.2 两条实现路径比较

| 维度 | 路径 A：客户端 AVAudioEngine + 现有 `/api/audio/*` + Hermes 会话流（推荐） | 路径 B：WebRTC `voice-live`/`gpt-live` 或 `voice_rt` WS 全链路 |
|---|---|---|
| 依赖 | 无新增第三方依赖；用 AVFoundation + 现有 REST/Gateway | iOS 需 WebRTC 框架；或服务端新增 WS + 真实 ASR/TTS/LLM 适配器 |
| 后端现状 | `/api/audio/transcribe`、`/api/audio/speak` 为现有在线服务路径（docs/19:7-15 记录 8097/宿主机 helper 在线；App 现用） | `voice_rt` 默认全 None，需注入 ASR/TTS/responder；`voice-live` 需 relay/SDP/凭据，UI 0 调用；`SERVICES-B.md:51,147` 记音频 WS 未实现 |
| 实时性 | 客户端本地 AEC/VAD/barge-in；TTS 按句流水，起播不等全文；转写按 utterance（非实时 partial） | 理论上更低延迟/真流式，但依赖后端与媒体通道先落地 |
| 风险/周期 | 可控，本轮可 build/可单测；真机声学需调参 | 周期大，服务端测试全替身，WebRTC/凭据/计费 release 风险高 |
| 本轮结论 | **采用** | **不采用**；docs/19 标 experimental，Phase 2 再评估 |

### 2.3 路径 A 可执行设计（给 Fix-A）

1. **新增控制器/UI**（建议 `NexusHermesKitUI/Conversation/VoiceCallController.swift`、`VoiceCallView.swift`、`VoiceCallRecord.swift`、`AudioSessionCoordinator.swift`）：
   - 状态机：`idle → connecting → listening → thinking → speaking → ended`（`failed` 支路）；挂断回 idle/ended 并清理。
   - 单一 `AVAudioSession`：`.playAndRecord`、`.voiceChat`、`[.defaultToSpeaker, .allowBluetooth]`；`AVAudioEngine` 启用 `inputNode.setVoiceProcessingEnabled(true)`；输入 tap 16k mono float→PCM16；输出 `AVAudioPlayerNode` 播放 TTS；`AVAudioSession` 仅由 `AudioSessionCoordinator` 激活/停用。
   - 客户端 VAD：输入 tap 帧 RMS；非播放阈值默认 0.02、播放期 barge-in 阈值 0.06、连续 2 帧（与 voice_rt 对齐，真机调参）；静音时丢弃/停 tap。
   - barge-in：`speaking` 时连续超阈值帧→立即停 `AVAudioPlayerNode`/清 TTS 队列/取消在途 TTS Task，将当前帧并入新 utterance；本地判断，不依赖服务端。
   - 一轮：utterance 结束（静音 N 帧或最大 30s）→ PCM 封装 WAV（或 m4a）→ `POST /api/audio/transcribe` → 文本通过 `HermesWorkspaceModel.send(sessionID:text:)` 进入当前 Hermes 会话（同一 sessionID，落 transcript）；订阅 `messagesBySession`/流式回复；回复完成/增量按句切分→逐句 `POST /api/audio/speak`→排队播放（首句先合成先播，后续流水）。
   - 控制：通话 UI 显示状态/计时（1s Timer 仅通话中）/静音/扬声器/挂断；挂断：停引擎、移除 tap、`setActive(false,.notifyOthersOnDeactivation)`、取消任务、写 `VoiceCallRecord`（JSON，本地；不含音频/凭据）。
   - 生命周期：`interruptionNotification`（begin 暂停并保留状态，end shouldResume 恢复或提示）、`routeChangeNotification`（旧设备断开回扬声器）、`mediaServicesWereReset`（重建引擎）、`scenePhase`（后台/锁屏按 `UIBackgroundModes=audio` 策略）、`NWPathMonitor`（Hermes 重连 + 语音请求 1 次幂等重试）。
   - 权限：拒绝时错误条带“去设置”（`UIApplication.openSettingsURLString`），`scenePhase=.active` 复查后重试。
   - 与文字会话衔接：通话使用当前 `sessionID`，挂断后回会话可见转写+回复并继续输入。
2. **TTS 降延迟**（R2-F-02）：首句先合成先播；`split_sentences` 等价逻辑（`。！？!?；;\n`，长句按逗号，≤120 字）；按 text+voice 哈希 LRU；通话开始 `ttsLease(active:true)`、结束释放；barge-in/停止取消在途请求和队列。
3. **构建配置**：`ios/project.yml` info.properties 加 `UIBackgroundModes: [audio]`（若产品要求锁屏/后台通话）；更新后 IPA plist 必须出现该键。
4. **不做的部分**：不把 `voice_rt`/`voice-live` 接入 UI；不改 server.py 注入后端；不引入 WebRTC。

### 2.4 验收标准（区分本轮可验证 vs 真机门禁）

| 层 | 验收 | 本轮可否验证 |
|---|---|---|
| 构建 | `nexus-ci` build 成功；IPA plist 0.8.1 版本不变、含 `UIBackgroundModes=audio`；无新增第三方依赖 | 可（构建日志/plist） |
| 单测 | 状态机全转换；VAD/barge-in 连续帧与阈值；挂断清理；`VoiceCallRecord` 编解码/时长；TTS 分句流水/取消/缓存；interruption/route/network 事件→状态 | 可（Swift 单测/fake harness） |
| 集成（fake） | fake HTTP（transcribe/speak）+ fake Hermes events：一轮通话转写→发送→回复→分句 TTS→播放队列；barge-in 停播且丢弃陈旧音频；转写进入同一 session | 可（Linux/macOS 可跑替身测试） |
| 真机（门禁） | ① 同时说听；② TTS 播放中用户 300ms 内打断成功、旧 TTS 不续播；③ 外放 80% 连续 10 轮 0 误触发；④ 来电/锁屏/切后台/拔耳机/网络切换 5 场景恢复或人话提示；⑤ 断网恢复可按会话继续或明确结束；⑥ 麦克风拒绝→设置→返回重试；⑦ 挂断后会话见转写/回复、重启记录可查；⑧ 首句起播实测延迟 | **不可在本环境验证**，必须真机录屏/日志；未通过前不得宣称“已全双工/已验证” |

## 3. 毛玻璃复核（R2-F-13..16）

- 独立 grep：
  - `regularMaterial` = **2**：`HermesComposerView.swift:169`、`HermesNotificationCenter.swift:239`；`ultraThinMaterial/thinMaterial/thickMaterial/blur(radius/UIVisualEffectView/LinearGradient/RadialGradient` 均 **0**。
- composer：`HermesConversationView.swift:158-160` 用 `.safeAreaInset(edge:.bottom, spacing:0) { HermesComposerView(...) }`。`safeAreaInset` 的 inset 视图是叠在 ScrollView 之上的固定底栏，滚动内容会经过其下方（不是“安全区缩小后内容永不经过”）；材质可采样到滚动内容，因此是**真实穿栏材质**，不是“假毛玻璃”。`HermesComposerView.swift:166-171` 背景 ZStack 顺序为 `HermesPalette.background.opacity(0.30)` 然后 `Rectangle().fill(.regularMaterial)`，tint 在 material 之下；material 本身会采样/模糊下方的 tint+内容，染色效果不可预测且可能被削弱——这是**层序/打磨问题 P2**，不是缺失材质或假玻璃。
- 通知横幅 `HermesNotificationCenter.swift:238-241`：`.regularMaterial` + radius16 + warning 0.35 描边 + black 0.12 shadow；静态合格，运行态待真机。
- DSH 隐私遮罩 `DSHConsoleView.swift:61-70` 实色；顶栏 `:188-191,218-221` 实色+0.5pt；DSH loading/error `:341,359` 为 `p.bg.opacity(0.96/0.97)` 近不透明 scrim（非玻璃）；Codex 图例 `CodexView.swift:120` `nexusSurface.opacity(0.6)` 无材质（非穿栏，P2 改实色）。
- 视觉真机矩阵未验（`deviceVerified=false`）；token 双份（`DesignSystem.swift:40-75` 与 `HermesTheme.swift:11-45`）与 DSH `.caption2` 残留（`DSHConsoleView.swift:345,463,…`）确认为 P2。

## 4. DSH 复核（R2-F-17..26）

- 池/释放：`DSHWebSession.swift:1165` `maxWarmSessions = 3`；`:1186-1196` 仅 `discard/discardAll` 才销毁；`:1203-1209` 淘汰；`grep didReceiveMemoryWarning` = **0**；`DSHConsoleView.swift:75-77,100-109` 无 onDismiss discard；`DSHHubView.swift:140` fullScreenCover。→ 3 个 1280px WKWebView 常驻且关闭不释放，低内存设备稳定性风险 → **P1（R2-F-17）**。
- 加载超时：`DSHWebSession.swift:459-469` 无 timeout；`DSHConsoleView.swift:337-349` loading 仅 ProgressView+文案（`grep timeout` 唯一命中是 JS pending 的 `native_timeout`，非页面加载超时）→ 并入 R2-F-17。
- 进程被杀：`DSHWebSession.swift:960-964` 只设 `DSHLoadIssue(.webContent)`+offline，需手动重试（`retry()` `:472-478`）；有明确 overlay 与“草稿可能丢失”提示 → 非静默白屏，**P2（R2-F-18）**；无自动 reload/DOM 检测/登录判定。
- 登录态误判：`DSHWebSession.swift:933-950` `didFinish` 除 `/mobile-access/` 外任意 URL 都 `markPairingConsumed`+`markPaired`；若被重定向到 `/login` 会误判已配对 → R2-F-18 P2。
- 入口：`consolePresented = true` 写入点 9 处：`DSHHubView.swift:59,65,101`、`SettingsView.swift:171`、`DevicesView.swift:46`、`DSHInstanceStore.swift:371,381,407,409`；控制台管理双入口 `DSHConsoleView.swift:143-144,179-182` → **P2（R2-F-21）**。
- 死分支：`DSHHubView.swift:139`、`DSHWebSession.swift:393`、`DSHInstanceStore.swift:153,163,377` 的 `#available(iOS 17.0)` 与 `WKWebsiteDataStore.nonPersistent()`（`:397`）在 `MinimumOSVersion=17.0` 下不可达 → R2-F-26 P2。
- 对话边界：`ChatView.swift:111-114` 选择器仅 `.hermes`、`.codex`；`AppModel+Chat.swift:16-21` `.dsh/.dshmac` 直接切 DSH Tab 并改回 `.hermes`；`ChatView.swift:34-36` 仅异常 fallback → 不是用户可选路径，**P2（R2-F-23）**。
- 1280：`DSHWebSession.swift:186-211` `DESKTOP_WIDTH=1280`；`DSHConsoleView.swift:303-320` 竖屏“横屏阅读更完整”+旋转+缩放 → **P2（R2-F-19）**；真机未验，不按 P1 断言不可用。
- 术语：grep 30 处多词并用（`DSH 桌面版`/`完整桌面版 DSH`/`DSH 工作台`/`本机 DSH`/`Mac 工作台`/`远程桌面工作台`）→ R2-F-22 P2。

## 5. 回复速度复核（R2-F-02、08、09、10、12）

- Hermes 流式：`HermesWorkspaceModel.swift:504-530` 每个事件 `scheduleRefresh` 30ms → `refreshSession`（`:599-612`：`messageStore.messages`、`turnState`、`interactionStore.pending`、`backgroundCompletions` 4 次 await + 赋值 + `syncLiveActivity`）；`:506-512` 对 `session.*`/`gateway.ready`/`error` 另起 `refreshSessions()`；`:567-597` 内 `client.refreshSessions()`（`HermesClient+Actions.swift:19-50` Gateway `session.list`）+ 对每个 session 再 3 次 actor 读取。
- `MessageStore.swift:350-376` 已增量 append delta，说明数据层不是瓶颈；UI 走全量替换。`HermesMarkdownText.swift:14-32,55+` 每次 body 全量 parse+`AttributedString(markdown:)`。
- 旧 App：`AppModel+Chat.swift:262` 发送前 `await loadAttachments`（结果未入 body）、`:329` 完成后 `await loadSessions`；`AppModel.swift:14` @MainActor；`streamSSE` `:44-60` 主 actor 解码；`Data(contentsOf:)` 7 处（Composer:312、AudioSupport:77、DSHViews:247、ChatView:465/479/889、SharedViews:629）；TTS 0.25s Timer（`HermesAudioSupport.swift:195-205`）；听写 `:66-78` 主线程读整文件+base64。
- TTS：`HermesAudioSupport.swift:153-180`；`VoiceService.swift:146-165` 整段 data URL；`ttsLease/sttLease` `:167-201` 有 API、UI 0 调用；无流式/缓存。→ **P1（R2-F-02）**。
- 传输：`URLSessionHTTPTransport.swift:43-64` 每次 `streamLines` 新建 `URLSession`；`closure onTermination` cancel task+invalidate session；无复用。→ P2（R2-F-10）。
- 可量化改法与收益（静态估算，需 signpost 实测，不报假毫秒）：
  - 去掉发送前 `loadAttachments` + 完成后 `loadSessions`：每操作少 1–2 个请求/往返（局域网约 20–80ms，公网约 100–300ms 级别，需实测）。
  - `session.*` 合并为每轮 ≤1 次 `refreshSessions`：流式生成期从 N 次网络 RPC 降到 ≤1；长会话 30ms 全量数组拷贝/主线程 Markdown 全量 parse 可降为单条 delta 更新+block 缓存（目标首 delta→首帧 p95 ≤100ms，SE 滚动 60fps）。
  - TTS 分句流水+缓存+lease：长回复起播从“全文合成+下载+解码”降到“首句合成”；目标局域网首句起播 <500ms（真机基准）。
  - 传输 session 复用：连续 3 次 SSE 流 1 次 TLS 握手（URLSessionTaskMetrics 可验）。
- 裁决：文本流式/刷新项 **P2**（无基准证明“立刻察觉”，当前已 streaming+乐观更新）；TTS 整段 **P1**。若 signpost 实测首帧 >100ms 或长会话明显卡顿，再升 P1。

## 6. 架构复核：本轮必须修 vs 结构性后续

| 发现 | 证据 | 裁决 |
|---|---|---|
| 启动旧 Hermes API 双数据流 | `AppModel.swift:214-231` `bootstrap`→`await onChatAppear()`；`AppModel+Chat.swift:9-12,29-30`→`:63-69` GET `api/agents/hermes/sessions`；实际 Chat = `ChatView.swift:26-33` `HermesWorkspaceView` + `HermesWorkspaceModel.shared` | **本轮 P1（R2-F-20）**：门控旧路径+移除启动加载，小改可验（启动 trace 无旧请求） |
| 三状态源（AppModel/HermesWorkspaceModel.shared/DSHInstanceStore.shared） | `AppModel.swift:14,39-120`；`HermesWorkspaceModel.swift:55-80`；`DSHInstanceStore.swift:141-180`；`DSHViews.swift:34-51` | **结构性后续 P2（R2-F-27）**：无立即功能阻断；不与本轮 P0/P1 混做；先交 ConnectionCenter/SessionRepository 设计 |
| 三套传输栈/两条事件流/双 catalog | `APIClient.swift`、`URLSessionHTTPTransport.swift:43-64`、`GatewayClient.swift`；`AppModel.swift:596-640`；`HermesWorkspaceModel.swift:439-444`；catalog 848+908 | **结构性后续 P2（R2-F-31）**；本轮仅 F-10 局部复用 session |
| 通知双源/双铃铛 | `RootView.swift:231-260`；`HermesSessionsView.swift:155`；`HermesNotificationCenter.swift` | P2（R2-F-28） |
| 深链/导航分散（双 `onOpenURL`、Hermes sheet、DSH 内部 store） | `NexusApp.swift:13-22`；`RootView.swift:40-48`；`AppModel.swift:640-646`；`HermesDeepLinkRouter.swift`；`DSHInstanceStore.swift:374-412` | P2（R2-F-29）；DSH 会话深链未恢复为 P2（R2-F-24，V-NEW-04） |
| 可维护性 | `wc -l`：AppModel 704、HermesWorkspaceModel 1128、DSHWebSession 1212、DSHConsoleView 1042、AppModel+Chat 683；`NEXUS_HERMES_UI_LEGACY` 2 处；4 个 `.shared` | P2（R2-F-32） |
| Hermes 默认 Gateway/token | `ChatView.swift:32` 传 `model.serverURL`；`HermesWorkspaceModel.swift:117-164` 无已存 profile 时用 fallback、token 手动；`HermesConnectionSheet.swift:53-58` 已补 token 步骤；无 OAuth | **P2**：默认 URL 小修+OAuth 结构性后续（R2-F-33）；首次连接有步骤可走，不判 P1 |
| 首次 G1 5 步 / DSH 配对 6+ | `RootView.swift:14-23,28-39,63-80`；`AppGuideView.swift:69-161`；`DevicesView.swift:29-78` | P2（R2-F-34），UX 优化，非功能阻断 |
| 错误/连接状态碎片化 + raw error | `AppModel.swift:214-239`；`HermesWorkspaceModel.swift:484-502`；`DSHWebSession.swift:12-98`；`APIClient.swift:18-21,107-116`；`AppModel+Providers.swift:66-68` | P2（R2-F-30） |

## 7. 必须本轮清零 vs 非本轮

### 7.1 必须本轮清零（P0/P1，共 7 条；代码/构建/自动化层面）

| 编号 | 严重度 | 项 | 负责人 | 清零条件 |
|---|---|---|---|---|
| R2-F-01 | P0 | 全双工通话（路径 A） | Fix-A | 控制器/UI/状态机/会话落库代码完成；单测+fake harness 绿；构建通过；真机门禁项单独列 |
| R2-F-02 | P1 | TTS 分句流水/缓存/lease/取消 | Fix-A | 单测+流水路径；首句起播不等全文；取消无残留 |
| R2-F-03 | P1 | AEC/VAD/barge-in/静音 | Fix-A | `.voiceChat`+voice processing 配置、VAD/barge-in 单测；不伪称 AEC |
| R2-F-04 | P1 | 音频生命周期/后台/中断/路由/重连 | Fix-A | 状态单测；plist 含 `UIBackgroundModes=audio`；5 场景真机门禁 |
| R2-F-05 | P1 | 通话↔文字/计时/挂断/落库 | Fix-A | 记录/时长/挂断单测；同一 session 转写 |
| R2-F-17 | P1 | DSH WebView 内存/释放/加载超时 | Fix-B | maxWarm=1、dismiss discard、memory warning、15s timeout + 自测 |
| R2-F-20 | P1 | Hermes 双数据流/旧 API 启动加载 | Fix-B | 非 legacy 启动无旧 API 请求；自测门控 |

说明：R2-F-01 的“真全双工”真机声学项（AEC/自触发/来电/锁屏/路由/网络切换）本环境不可测，列为发布门禁；**未真机验证前不得写“已验证/已全双工”**。

### 7.2 非本轮 P1（裁决降为 P2 / 结构性后续）及理由

| 原 P1 | 降级后 | 理由 |
|---|---|---|
| R2-M-15 假毛玻璃 P1 | P2（R2-F-13） | safeAreaInset 是真穿栏叠层，material 真实；仅 tint 顺序；无功能/验收红线证据 |
| R2-M-09 Hermes 30ms/全量刷新 P1 | P2（R2-F-08） | 文本已流式/乐观更新；实际延迟/卡顿无基准；先 signpost 再定级 |
| R2-M-10 旧 App 主线程 IO P1 | P2（R2-F-09） | 大附件/长录音卡顿可能但非主路径阻断；改法明确，按 P2 排期 |
| R2-M-19 DSH 管理/术语 P1 | P2（R2-F-21/22） | 主入口唯一，重复的是快捷入口与术语；无核心流阻断 |
| R2-M-20 DSH 崩溃/白屏/登录 P1 | P2（R2-F-18） | 崩溃有明确 overlay+手动重试（非静默）；登录误判是边界正确性 |
| R2-M-21 DSH 内存 P1 | 保留 P1（R2-F-17） | 3 个 1280 WebView 常驻+无内存告警+关闭不释放，低内存设备稳定性红线；小改可清 |
| R2-M-23 DSH↔对话边界 P1 | P2（R2-F-23） | 选择器不含 DSH；`.dsh` 仅异常 fallback/死分支，不是用户可选路径 |
| R2-M-24/A-06 三状态源 P1 | P2（R2-F-27） | 结构性重构；本轮只做其具体子问题 F-20（P1）；避免大重构拖累 P0 |
| R2-M-25 三套传输 P1 | P2（R2-F-31） | 结构性；本轮仅 F-10 局部复用 |
| R2-A-03 DSH 1280 P1 | P2（R2-F-19） | 刻意桌面承载+横屏提示/缩放；真机未验，不按 P1 断言 |
| R2-A-04 Hermes 身份 P1 | P2（R2-F-33） | 首次连接有 token 步骤可走；OAuth/PKCE 跨服务端属结构性 |
| R2-A-05 G1 步数 P1 | P2（R2-F-34） | UX 目标，非功能阻断 |
| R2-J-02/M-02/M-03 voice_rt/voice-live P1 | P2（R2-F-07） | 本轮路径 A 不依赖；标 experimental+同步 docs/19 |
| R2-A-01/M-01/J-01 全双工 | **P0（R2-F-01）** | 用户明确要求真全双工；核心流程完全缺失（见 §2） |
| R2-J-03 TTS P1 | 保留 P1（R2-F-02） | 语音回复速度核心体验，用户明确关注 |
| R2-J-04/M-21 DSH 生命周期 P1 | P1（R2-F-17） | 内存/关闭/超时稳定性红线；与崩溃/白屏 P2 拆分 |
| R2-J-05 Hermes 双数据流 P1 | 保留 P1（R2-F-20） | 启动重复请求+双状态，小改可验 |
| R2-M-07 通话落库 P1 | 保留 P1（R2-F-05） | 通话全链路必备（计时/挂断/转写落库/会话衔接） |
| R2-M-04/A-02 AEC/VAD/打断 P1 | 保留 P1（R2-F-03） | 真全双工不可缺；本轮路径 A 客户端实现 |
| R2-M-05/J-06/A-21 音频生命周期 P1 | 保留 P1（R2-F-04） | 用户明确要求后台/锁屏/来电/路由/网络切换 |

## 8. 对三份报告矛盾/错漏的裁决摘要

1. **全双工 P1 vs P0**：P0（R2-F-01）；依据 grep 0 调用、无 AVAudioEngine、无通话 UI/状态机/计时/挂断。
2. **毛玻璃 2 处合格 vs 假毛玻璃**：真材质、真穿栏；tint 层序 P2（R2-F-13）；musk “假玻璃/不穿栏”不成立。
3. **docs/19 未挂载 vs server.py**：`server.py:1702-1707` 已挂载（带鉴权、configure event_db）；docs/19 过期；**已挂载但无后端注入**。
4. **voice_rt/voice-live 严重度**：本轮路径 A 不依赖 → P2（R2-F-07），不阻塞 P0/P1。
5. **DSH 进程被杀**：jobs/musk P1、altman 静态通过；拆为内存/关闭/超时 P1（R2-F-17）+ 崩溃自动恢复/白屏/登录 P2（R2-F-18）。
6. **TTS P1 vs P2**：P1（R2-F-02），全双工语音体验核心。
7. **30ms 流式刷新 P1 vs P2**：P2（R2-F-08），需 signpost；文本流已 streaming。
8. **DSH 管理入口 P1 vs P2**：P2（R2-F-21/22），主入口唯一。
9. **Hermes 默认 Gateway/OAuth P1**：P2 结构性（R2-F-33）；默认 URL 立即小修。
10. **G1 步数 P1**：P2（R2-F-34）。
11. **DSH 1280 P1**：P2（R2-F-19），真机验后再定。
12. **三状态源 P1 vs 具体双数据流**：F-20 P1（具体、可小改）；F-27 P2（结构重构）。
13. **DSH↔对话 P1**：P2（R2-F-23），选择器不含 DSH。
14. **三套传输 P1**：P2 结构性（R2-F-31）。
15. **CI 日志缺失**：artifact 证据链成立；日志缺失记 R2-F-37。
16. **FIX-REPORT 统计**：头部 P2 9/7/8 与实际表 12/8/4 不符；以 MASTER §8 为准，记 R2-F-35。
17. **J-01 报告中“通话与文字会话衔接/计时挂断落库引用 R2-J-17”**：R2-J-17 在 jobs 表中实为架构/错误状态；这是编号引用错漏，内容已并入 R2-F-01/F-05。
18. **本地化**：exit 0/1756/0 hardcoded 成立；另 36 条 Latin warning 未分类，记 R2-F-36。
19. **原始 72 → 37**：J 20 + M 28 + A 24；P0 2/P1 24/P2 46 → P0 1/P1 6/P2 30；逐条映射见 FINAL-ISSUE-TABLE“原编号”列。

## 9. 设备/状态矩阵（静态 vs 真机）

| 维度 | 静态证据 | 真机 |
|---|---|---|
| 浅/深色 | token/对比计算（DesignSystem/HermesTheme） | 0 截图；R2-F-13/14/15 |
| 横屏/SE/Pro Max | DSH 横屏提示；无 layout 实测 | 待真机（R2-F-19） |
| 首次/空态/断网/未配对 | 路径存在（AppModel/AppGuide/DSH） | 待真机（R2-F-34） |
| 键盘/滚动/App Switcher | composer safeAreaInset、privacy 实色 | 待真机（R2-F-13/15） |
| 全双工/AEC/打断/来电/锁屏/路由 | 代码缺失→本轮补路径 A | 全部待真机（R2-F-01..05） |
| DSH 进程杀/内存/深链/配对 | 错误 overlay/retry、池、路由 | 待真机（R2-F-17/18/24） |
| 通知/本地化/大字号 | 双 catalog、检查器 | 待真机（R2-F-28/36） |
