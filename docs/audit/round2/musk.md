# 第二轮全量审计 · 马斯克（逻辑与按钮 / 五大领域全覆盖）

- 对象：`lacang/nexus` `feat/nexus-hermes-dsh-merge` @ `6814539`（docs-only；代码 `9e155bc`，0.8.1(15)），工作副本 `/opt/data/worktrees/nexus-hermes-dsh-merge`。
- 产物：IPA `/opt/data/nexus-release-candidates/0.8.1-hermes-dsh-build15/Nexus-0.8.1-unsigned.ipa`（8,823,447 B，SHA-256 `97c6cd1c…feed2ece`，`MinimumOSVersion=17.0`）；`verification.json` 记 nexus-ci run `51729808772` attempt 1 success；`artifact/toolchain.txt:2` `NexusSelfTest: 193/193`、`:56` `Executed 179 tests, with 7 tests skipped`，catalog 1756（Core 848 + UI 908）。
- 只读审计：未改代码/工作树、未提交/推送、未输出凭据；全部结论为**静态 + 构建产物**口径，**真机 0 项验收**。
- 基线补齐说明：`git fetch origin` 因 `git@github.com: Permission denied (publickey)` 失败，但本地 `origin/feat/nexus-hermes-dsh-merge` 已指向 `6814539`，与 HEAD 一致；任务指定的 `/opt/data/merge-recon/nexus-ci-run-51729808772.log` **当前不存在**（`find /opt/data -name '*51729808772*'` 0 命中），改用 `verification.json` / `DELIVERY.md:12-13,20-22` / `artifact/toolchain.txt` 取证；`docs/audit/2026-12-25-三师会审/DELIVERY.md:22` 也引用了该缺失路径。

## 核心判断（5 句）

1. **全双工通话在 App 内不存在**：iOS 只有「按住录一段 → 整文件 POST `/api/audio/transcribe` → 追加草稿 → 手动发送」与「整段 `/api/audio/speak` → AVAudioPlayer」两条半双工链路，且后者把 AVAudioSession 切到 `.playback`（`HermesAudioSupport.swift:166`），播放期根本无法录音；服务端 `/api/voice/*` 全双工状态机虽已挂载 `server.py:1702-1705`，但 ASR/TTS/responder 全部未注入，iOS 侧 0 处调用。
2. **回复速度瓶颈不是网络而是 UI 同步方式**：Hermes 侧 `message.delta` 已在 `MessageStore` 增量应用，UI 却用 30ms 去抖 + 全量 `refreshSession`（4 次 await + LiveActivity 同步）+ 每个 `session.*` 事件触发一次 `refreshSessions()` 网络请求；旧 App 发送前还插了一次无用的 `await loadAttachments()`。
3. **全局毛玻璃只剩 2 处 `.regularMaterial`，其中底部输入栏是「假毛玻璃」**：它挂在 `.safeAreaInset(edge:.bottom)` 上（`HermesConversationView.swift:158-160`），内容不穿栏，材质后面只有静态底色；30% tint 还放在 material 之下（`HermesComposerView.swift:168-169`），形成玻璃盖玻璃而无效染色。
4. **DSH 一级入口唯一（DSH Tab）成立，但同一控制台有 6+ 个触发点、三套会话/连接状态；WebView 崩溃只能弹层人工重试，白屏与登录态丢失无检测**，且常驻 3 个 1280px 视口 WKWebView 无内存警告处理。
5. **架构仍是三块拼接**：`AppModel`（704 行 + 4 个 extension，120+ `@Published`）、`HermesWorkspaceModel.shared`（1128 行）、`DSHInstanceStore.shared` + `DSHWebSessionPool.shared` 三套状态源，三套传输栈、两份设计 token、两份 L10n catalog；第一轮 48 条静态已验证 22 / 部分 22 / 待真机 4 / 未通过 0，本轮新登记 28 项（1 P0 / 14 P1 / 13 P2）。

## 技能清单打勾

**`/opt/data/nexus-audit-skills/00-总则.md`（24 行，完整重读）**

- [x] 一、1 不许「整体良好」，每条结论带文件:行号 / diff / 命令输出 / IPA / 构建日志
- [x] 一、2 统一格式登记（编号 | 模块 | 现象 | 严重度 | 证据 | 改法 | 验收标准 | 状态）
- [x] 一、3 严重度 P0/P1/P2 按定义（P0 核心流程走不通；P1 立刻察觉；P2 打磨）
- [x] 一、4 复核闭环：本轮全部 `状态=待修`，不写「已修复」，真机复验列为验收标准
- [x] 一、5 结论先行、不写小作文（核心判断 5 句 + 表）
- [x] 二、设备/状态覆盖矩阵：逐项标注浅色/深色/横屏/小屏大屏、空态/加载/出错/断网/未配对/已配对、键盘/滚动/弹窗/返回/后台切回的**静态判定与真机待验**（本报告不伪造截图）
- [x] 三、交付文件：写 `/opt/data/nexus-audit-reports/round2/musk.md`（未改仓库 `docs/audit/`，只读约束）

**`/opt/data/nexus-audit-skills/02-马斯克-逻辑与按钮.md`（34 行，完整重读）**

- [x] 二、1 全量可交互元素静态遍历：`Button {` 180、`NavigationLink` 24、`.onTapGesture` 3、`Toggle(` 4、`Picker(` 19、`Menu {` 12、`TextField(` 43、`PhotosPicker` 3、`.onSubmit` 3、`ToolbarItem` 56、`.refreshable` 29、`.alert(` 22、`.sheet(` 53、`.fullScreenCover` 1（`grep -rnF --include='*.swift'` 于 `ios/NexusCore/Sources`、`ios/Modules/NexusHermesKit/Sources/NexusHermesKitUI`、`ios/App`）；本轮新增逐条结论集中在统一问题表，不重复 441 行清单
- [x] 二、2 每项查 8 条：真 action / 即时反馈 / 禁用理由 / 防连点 / 失败路径 / 破坏性确认 / 文案一致 / 样式统一（见 R2-M-xx 与 M-回填写证）
- [x] 二、3 假入口扫描：`grep -E 'TODO|敬请期待|开发中|暂不可用|coming soon'` 命中仅 `DotView.swift:62`（只读说明文案）与 DSH 错误文案 `DSHWebSession.swift:96`，无「敬请期待」按钮；`HermesMemoryView` 入口已隐藏
- [x] 二、4 导航逻辑：5 Tab、DSH 一级唯一、跨块 ≤2 步、状态一致性逐条核对（领域 4/5）
- [x] 二、5 两种互证：静态 grep/行号 + 构建产物（IPA/Info.plist/toolchain.txt/verification.json）+ 已有单测结论；**动态验证（真机/模拟器）未执行，明确列为缺口**
- [x] 二、6 文案体例：术语混用登记（R2-M-19、R2-M-23）
- [x] 三、产出格式：按钮核对总表（上方计数 + 判定分组：无空闭包/死按钮，空闭包均为 `role:.cancel` 有意空实现；有问题项见统一表）+ 问题表 + 总评 ≤3 句（核心判断）+ 必须改 Top 3

---

## 领域 1：全双工通话（代码路径 / 状态机 / 逐条核查）

**代码路径实证**：`HermesComposerView.swift:12` `@StateObject HermesVoiceController` → `:251-261` 麦克风按钮 `toggleDictation()`（`:287-295`）→ `HermesAudioSupport.swift:22-63` `startRecording()`（AVAudioRecorder 录 `.m4a` 到临时文件）→ `:66-109` `stopAndTranscribe()` 整文件字节 → `VoiceService.swift:42-57/:30-38` `api/audio/transcribe` → 文本 `model.appendDraft(text, for: sessionID)`（`:290`），**仍需用户手点发送**。播放侧 `HermesConversationView.swift:20` `@StateObject HermesSpeechPlayer` → `:218-231` `speakAction` → `HermesAudioSupport.swift:153-181` `speak(text:http:)` → `VoiceService.swift:146-165` `api/audio/speak`（返回 data URL）→ `AVAudioPlayer(data:)`，`setCategory(.playback)`（`:166`）→ `:195-205` 0.25s Timer 轮询判结束。`VoiceService` 的 `voice-live/*` 8 个方法（`:61-142`, `:168-201`）**在 UI 源文件中 0 调用**，仅 `Tests/NexusHermesKitTests/VoiceServiceTests.swift:167,183,193,203,238,267,287,298,349,364,376` 使用；`docs/hermes-integration/SERVICES-B.md:51,147` 明确音频 WS 路径 `/api/audio/transcribe-stream`、`/api/audio/speak-stream`「实际 socket 连接未实现（TODO）」。

**服务端状态机实证**：`prototype/voice_rt.py` 1276 行，状态 `VALID_STATES=("idle","listening","thinking","speaking","closed")`（`:44`）；`process_audio`（`:653-731`）能量 VAD + `barge_in`（`:671-698`）、`interrupt`（`:595-650`）取消 turn/TTS/ASR、`_tts_worker`（`:888-952`）分句队列、`submit_tool`（`:956+`）异步工具；`build_router`（`:1160-1254`）提供 12 个 `/api/voice/*` 端点；`prototype/server.py:1614-1619` import、`:1702-1707` `_voice_rt.configure(event_db=...); app.include_router(_voice_rt.build_router(auth_dependency=require_auth))` → **已挂载且带鉴权**；`server.py:2932-2934` 另有只读 `GET /api/voice`。但 `VoiceRuntime` 默认 `asr=None/tts=None/responder=None`（`:396-410`），`_finalize_utterance:742-746` 写 `voice.asr.unavailable`、`_run_turn:792-797` 写 `voice.error`、`speak:830-833` 写 `voice.tts.unavailable`；`docs/19-全双工语音实现.md:104-112` 承认均未接入，`:160-164` 承认「真实流式传输未实现 / 单进程内存态 / 运行中服务未挂载」——其中「未挂载」与当前 `server.py:1702-1705` 已矛盾（文档陈旧）。

| 核查项 | 结论 | 证据 | 严重度 / 断点 |
|---|---|---|---|
| 同时说听 | **不合格**：互斥而非并发 | `HermesAudioSupport.swift:35`（录音 `.playAndRecord`）vs `:166`（播放 `.playback`）；`:153-154` `speak()` 开头 `stop()` 只停播放不协调录音；`stopAndTranscribe:66` 要求 `phase == .recording` | P0（R2-M-01） |
| 打断 / 插话 | **iOS 侧无**：仅 `model.stop/steer/redirect`（`HermesComposerView.swift:94-123`, `HermesWorkspaceModel.swift:983-1018`）是文本层控制；服务端 `interrupt`/`barge_in` 有但无客户端调用 | `voice_rt.py:595-650,671-698`；`grep 'api/voice' ios` = 0 命中 | P1（R2-M-03/04） |
| 回声消除 AEC | **无真 AEC**：`DegradedEnergyGateAEC.process` 原样返回 PCM（`:212-214`），只把 barge-in 阈值 0.02→0.06 且要求连续 2 帧；`probe_aec_environment:150-180` `server_side_aec=false`；iOS 用 `.playAndRecord, mode:.default` 而非 `.voiceChat`/`.videoChat`（系统 AEC 模式） | `voice_rt.py:198-240`；`docs/19:91-100`；`HermesAudioSupport.swift:35` | P1（R2-M-04） |
| 静音 / VAD | **iOS 无 VAD/静音按钮**：手动 mic 按钮开/停，无能量检测、无静音 Toggle；服务端仅能量门限 VAD（`vad_threshold 0.02`，`voice_rt.py:304-306`）且未调参 | `HermesComposerView.swift:251-261,287-295`；`docs/19:161` | P1（R2-M-04） |
| 切后台 / 锁屏 / 来电 | **无处理**：全仓 `grep -E 'interruptionNotification|routeChangeNotification|mediaServicesWereLost|scenePhase'` 在 Swift 语音链路 0 命中；无 `setActive(false)`；IPA `Info.plist` 无 `UIBackgroundModes`（`python3 plistlib` 实读）；`NSMicrophoneUsageDescription` 有 | `ios/project.yml:61`；`HermesAudioSupport.swift:33-37,164-168`；IPA `Payload/Nexus.app/Info.plist` | P1（R2-M-05） |
| 网络切换 | **无重连**：`transcribe`/`speak` 为一次性 `http.json`（`VoiceService.swift:30-38,156-165`），失败只置 `errorMessage`；`NWPathMonitor` 只服务 Hermes WS（`HermesWorkspaceModel.swift:466-482`），不覆盖语音 | `HermesAudioSupport.swift:103-108,177-180` | P1（R2-M-05） |
| 麦克风权限拒绝 | **有文案无出路**：`voice.permission.denied` 显示 `HermesErrorBanner`（`HermesComposerView.swift:63-65`），无「去设置」跳转 / 无二次申请引导 | `HermesAudioSupport.swift:25-31,124-138` | P2（R2-M-06） |
| 通话与文字会话衔接 | **断点**：转写只 `appendDraft`，不自动发送、不写入会话 transcript；发送后由 Hermes `session.transcript` 落库（`HermesClient+Actions.swift:257`），语音链路自身不落库 | `HermesComposerView.swift:287-295`；`HermesAudioSupport.swift:100` `transcript` 仅 `@Published` | P1（R2-M-07） |
| 计时 / 挂断 / 转写落库 | **全无**：`grep -E 'callDuration|hangup|挂断|计时'` 0 命中；`HermesMessageViews.swift:349-350` 的 duration 是工具耗时不是通话；`voice_rt` 会话内存态无持久化（`docs/19:162`） | 同上 + `voice_rt.py:1062` `_runtime = VoiceRuntime()` | P1（R2-M-07） |
| docs/19 与挂载 | **文档与代码冲突**：`:3`、`:136`、`:154`、`:163` 称未改 server.py、未挂载、`/api/voice/session` 不存在；实际 `server.py:1702-1705` 已 `include_router`（`DELIVERY.md`/v0.3.1 交付报告 `:78` 亦记已挂载） | `docs/19-全双工语音实现.md:3,136-163`；`prototype/server.py:1614-1619,1702-1707` | P2（R2-M-08） |

**真全双工缺失的最小实现路径与风险**：① iOS 用 `AVAudioEngine` + 单一 `AVAudioSession` `.playAndRecord, mode:.voiceChat, options:[.defaultToSpeaker,.allowBluetooth]` 同时持有输入 tap 与 `AVAudioPlayerNode` 输出；② 用 `VoiceService.createVoiceLiveSession`（`VoiceService.swift:83-98`, 已有 `engine/sdp/history/resume_handle`）+ `/api/audio/voice-live/release`（`:100-115`）走 host relay（避免 `voice-client-direct.ts` 的 provider key 落移动端，见 `research/hermes-ios/client-behavior/03-interaction-control.md:135-137`），或改接 `/api/voice/session/{id}/audio`+`/tts`+`/events` 游标；③ 客户端 VAD 门限 + 播放期 barge-in 门限（`voice_rt.py:216-219` 参数）联动 `HermesWorkspaceModel.stop/steer`；④ 补 `interruptionNotification`/`routeChangeNotification`/`scenePhase`、`UIBackgroundModes=audio`、断线重连（`session_id + last_event_id`，`docs/19:162` 承认未实现）。风险：AEC 在容器内无声学设备无法预调参（`docs/19:97-100`）、`gpt-live` 按秒计费必须 release（`03-interaction-control.md:136`）、`voice_rt` 单进程内存态多 worker/重启不恢复、需要真机麦克风/扬声器实测阈值，不可先宣称可用。验收标准见统一表 R2-M-01。

## 领域 2：回复速度（全链路 / 可量化）

**链路**：连接鉴权（`APIClient.makeRequest:55-68` cookie+CSRF；Hermes `HTTPClient.makeRequest:58-88` Bearer + `GatewayClient` WS JSON-RPC，`:35` heartbeat 15s、`:186-207` reconnect backoff）→ 请求发出（Hermes `client.send` WS；旧 App SSE `streamSSE:44-60`）→ 首 token（`MessageStore.handleDelta:350-376` 已增量 append；旧 App `AppModel+Chat.swift:273-300` `delta` 追加 `pendingText`）→ 视图渲染（`HermesMarkdownText.swift:16,32,55` 每 render 全量 `parse` + `AttributedString(markdown:)`）→ TTS 起播（仅手动点朗读，`HermesConversationView.swift:218-231`）→ 端到端。

| 环节 | 结论 / 证据 | 可量化优化项与预期收益 |
|---|---|---|
| 连接/鉴权 | 两套栈互不复用：`APIClient.streamSession`（`APIClient.swift:70-78`，共享、`timeoutIntervalForRequest=3600`、`reloadIgnoringLocalCacheData`）；`URLSessionHTTPTransport.streamLines:46` **每次流新建 `URLSession(configuration:.default, delegate:...)`**，无连接/TLS 会话复用；`GatewayClient.swift:35` 15s 心跳 | 复用单个 `URLSession`（或 `.shared` + 自定义 delegate 池），省每次 SSE 1–2 RTT / TLS 握手；配 `httpMaximumConnectionsPerHost=4~6`、`waitsForConnectivity=true`（R2-M-11） |
| 请求发出 | `AppModel+Chat.swift:262` 在 POST 前 `await loadAttachments(agent, sid)`（纯读，结果未用于构造 body）；`:329` 完成后 `await loadSessions(agent)`；`HermesWorkspaceModel.send:950-968` 发送后 `await refreshSession` | 删掉发送前 `loadAttachments`，把 `loadSessions` 挪到后台/合并进事件刷新，预计首 token 前移 1 个 RTT（局域网 ~20–80ms，公网 100–300ms）（R2-M-10） |
| 流式首 token | `HermesClient.processAcceptedEvent:667` → `MessageStore.apply` → `emitEvent` → `HermesWorkspaceModel.handle:504-520` → `scheduleRefresh:523-530` 30ms 去抖 → `refreshSession:599-612`（4 次跨 actor await + `syncLiveActivity:614-647`）→ 整个 `messagesBySession[sessionID]` 替换 + `HermesMarkdownText` 全量重解析；`handle:506-512` 对 `session.*`/`gateway.ready`/`error` 另起 `refreshSessions():567-597`（`client.refreshSessions()` 网络 + 全会话 3 awaits/会话） | 直接把 `MessageStore` 的增量 delta 映射到 `@Published` 单条消息（或 Combine/AsyncStream 订阅），仅对 `message.complete` 做一次全量校验；可去掉每 token 的 30ms + 4 await + 全数组 diff + Markdown parse，并把 `session.*` 刷新合并为 1 次/轮；目标首字渲染 ≤100ms、每轮网络刷新 ≤1 次（R2-M-09，P1） |
| 视图渲染 | `AppModel @MainActor`（`AppModel.swift:14`），`streamSSE:56` 每 SSE 帧在主 actor 上 `JSONDecoder().decode(StreamEvent.self)`；`ChatView.swift:363/697`、`DSHViews.swift:167` `withAnimation` + `proxy.scrollTo`，`HermesConversationView.swift:234` 0.18s easeOut；`HermesConversationView.swift:152-157` 三个 `onChange` 每次 delta 触发滚动 | 解码移到 `Task.detached`/后台 actor 再回主 actor 只赋 `String`；滚动改「仅新增消息且 nearBottom」条件、去掉逐字 `onChange(of: messages.last?.text)`；减少流式期间主线程抖动（R2-M-10/14） |
| 同步阻塞 / 主线程 IO | `Data(contentsOf:)` 同步读文件：`ChatView.swift:465,479,889`、`DSHViews.swift:247`、`SharedViews.swift:629`、`HermesComposerView.swift:312`、`HermesAudioSupport.swift:77`；`HermesSpeechPlayer.startPolling:195-205` 0.25s Timer + `Task{@MainActor}` | 改 `FileManager`/`URLSession` 异步读或 `Task.detached`；TTS 结束改 `AVAudioPlayerDelegate.audioPlayerDidFinishPlaying`；避免 25MB 附件（`VoiceLimits.swift:6`）在主线程阻塞（R2-M-10/13） |
| 重复请求 / 无缓存 / 轮询 | `bootstrap:214-240` → `refreshAll`（`AppModel.swift:368-398`，8 个 `async let` 已并行）→ `onChatAppear` → `selectEngine` → `loadSessions` → `loadOverlay` → `loadMessages` 串行链；`onForeground:644-649` 每次全量重跑；仅 `selectedTab/resourceSection`（`:27-31`）、`drafts`（`AppModel+Chat.swift:227-230`）、`lastEventSeq`（`AppModel.swift:616`）持久化；`scheduleTaskRefresh:582-594` 800ms 去抖，`eventLoop:596-640` 退避 1→15s；`SettingsView.swift:132` 自述「应用内 SSE / 轮询」 | 加会话/消息内存缓存 + TTL(30–60s) 与 stale-while-revalidate，前台仅增量刷新；`refreshAll` 结果按 `If-None-Match`/`Last-Event-ID` 条件请求；冷启动与切前台减少 8+ 次全量 GET（R2-M-12/14） |
| TTS 起播 | `VoiceService.speak:146-165` 整段合成 → data URL → `AVAudioPlayer(data:)`（`HermesAudioSupport.swift:162-175`），长回复须等整段 TTS 完成才出声；`ttsLease/sttLease`（`VoiceService.swift:168-201`）有 API 但 UI 0 调用，无预热/缓存 | 按 `voice_rt.split_sentences`（`voice_rt.py:125`）分句 + 首句优先合成/播放 + TTS 结果 LRU 缓存（按 text+voice 哈希）+ `ttsLease` 预热，目标「回复首句 → 出声」≤ 首句合成 RTT 而非全文 RTT（R2-M-13） |
| 端到端 | 无埋点：全仓无 `os_signpost`/`CFAbsoluteTimeGetCurrent` 计时（grep 0），无法给出 P50/P95；`NexusSelfTest 193/193` 与 `swift test 179/7 skipped` 只证明逻辑不证明延迟（`artifact/toolchain.txt:2,56`） | 在 send→首个 delta→首帧渲染→TTS 首字节打 4 个 signpost，Release 配置下采样；验收用 p50/p95 而非「感觉快」（R2-M-14） |

## 领域 3：全局毛玻璃（逐处清单 / 合格判定）

**全仓材质/模糊实扫**：`grep -rn --include='*.swift' -E 'Material|blur|ultraThin|vibrancy'` 于 `ios/**`，真实材质仅 2 处（`HermesComposerView.swift:169`、`HermesNotificationCenter.swift:239` 均 `.regularMaterial`），其余命中全是 `magnifyingglass` 图标名；无 `.ultraThinMaterial`/`.thinMaterial`/`.thickMaterial`/`UIBlurEffect`/`UIVisualEffectView`。

| # | 位置（材质/模糊/tint/描边/叠层） | 与内容关系 | 判定 | 证据与具体参数改法 |
|---|---|---|---|---|
| G1 | Hermes 底部输入栏：`HermesComposerView.swift:166-174` `ZStack{ background.opacity(0.30); Rectangle().fill(.regularMaterial) }` + `:173` 顶部 0.5pt `separator.opacity(0.6)` + `:79-82` 输入框 `surface` + `separator.opacity(0.7)` 1pt | 挂 `.safeAreaInset(edge:.bottom, spacing:0)`（`HermesConversationView.swift:158-160`），ScrollView 安全区被减小，**内容不穿栏**；材质后只有 `HermesPalette.background`（`:180` `.ignoresSafeArea`） | **不合格：假毛玻璃 + 玻璃盖玻璃**：无采样内容，30% tint 在 material 之下无法染色，仍付 GPU 模糊开销 | 若确认不需穿栏 → 改 `HermesPalette.background` 实色 + 保留 0.5pt 顶线；若需穿栏 → composer 改 `.overlay(alignment:.bottom)` 并让 ScrollView `ignoresSafeArea` 底部，且把 tint 置于 material **之上**（`ZStack{ Rectangle().fill(.regularMaterial); background.opacity(0.30) }`），tint ≤0.35 保证 `textPrimary` 4.5:1。真机滚动/键盘/浅色高亮内容截图验收（R2-M-15，P1） |
| G2 | 应用内通知横幅 `HermesNotificationCenter.swift:238-241`：`.regularMaterial` + radius 16 + `warning.opacity(0.35)` 1pt + `black.opacity(0.12)` shadow radius18/y6；overlay 于 `:277-279` | 真浮层，叠在会话列表/内容之上，有内容可采样 | **合格（静态）**，运行态待真机 | 浅色 `warning=#B2500E`、深色 `#FFD60A`（`HermesTheme.swift:24`），0.35 描边在浅/深色差异显著；建议描边改 `separator.opacity(0.6)` 或按 `colorScheme` 分档，真机核顶部安全区与横幅叠层（R2-M-16） |
| G3 | DSH 隐私遮罩 `DSH/DSHConsoleView.swift:61-70`：`Rectangle().fill(Color.nexusBackground).ignoresSafeArea()` 实色 + 锁图标 | 全屏覆盖，App Switcher 快照 | **合格**（不是玻璃，但目的达成） | `scenePhase != .active` 触发；真机 App Switcher 快照不可读为验收（`verify-jobs.md` J-05 亦列待真机） |
| G4 | DSH 顶栏 `DSHConsoleView.swift:188-191,218-221`：实色 `Color.nexusBackground` + 0.5pt `p.border`；`p.border = nexusSeparator.opacity(0.6)`（`DSHLegacyStyle.swift:13`） | 无穿栏，自绘顶栏 | **合格**（无假玻璃） | 残留：`DSHConsoleTopBar`(:114) 与 `DSHConsoleEmptyTopBar`(:195) 重复实现，关闭按钮 `:127-128` `.subheadline.weight(.semibold)` 与 `:184` `.body` 权重不一（J-09/J-13 残留） |
| G5 | DSH 加载/失败遮罩 `DSHConsoleView.swift:341` `p.bg.opacity(0.96)`、`:359` `p.bg.opacity(0.97)`（ZStack 全屏） | 覆盖 WebView | **合格（不宣称玻璃）**，属半透明 scrim | 建议改实色 `p.bg` 去掉 3–4% 透色造成的浅/深边缘发脏；与 G3 统一 |
| G6 | 非材质输入栏：`ChatView.swift:431,749`、`DSHViews.swift:214`、`CodexView.swift:188`、`AppGuideView.swift:159`、`DesignSystem.swift:364`：`surface`/`nexusBackground` + `separator.opacity(0.5~0.6)` 1pt | 无穿栏（sibling 布局） | **合格**（第一轮 J-03 已去装饰性 blur） | 保留纯色；描边 0.5/0.6 两套，建议统一 0.6（R2-M-17） |
| G7 | 「回到底部」浮钮 `HermesConversationView.swift:166-171`：`Circle().fill(surface)` + `separator.opacity(0.6)` 1pt + `black.opacity(0.12)` radius8/y2 | 叠在白色用户气泡/卡片上 | **合格（静态）**，运行态待真机 | 与 G2 同样需真机白气泡边界确认（J-11） |
| G8 | 低透明度填充/描边族：`HermesMessageViews.swift:53` accent0.14、`:117` groupedFill0.5、`:279` info0.08、`:424` danger0.06、`:442` groupedFill0.35；`HermesInteractionViews.swift:130-132` warning0.08/0.35、`:298-300` info0.07/0.30；`HermesComposerView.swift:365` accent0.07；`HermesMarkdownText.swift:153` groupedFill0.6、`:165/:185` separator0.6；`DesignSystem.swift:185` tone0.14、`:207` danger0.10；`CodexView.swift:120` surface0.6 | 卡片/气泡/代码块/表格 | **部分不合格（低对比度边界）**：0.06–0.10 tinted fill 与 `separator.opacity(0.5)` 描边在浅色 `#FFFFFF` 上远低于 3:1 非文本对比 | 非文本 UI 边界建议 ≥3:1：描边统一 `separator.opacity(0.6)`→浅色 `#D1D1D6` 60% on white ≈1.5:1 仍不足，改不透明 `Color.nexusSeparator` 或 `nexusTextTertiary.opacity(0.45)`；tinted fill 不低于 0.14 并配 1pt 实色描边（R2-M-17） |
| G9 | 双份 token 镜像：`DesignSystem.swift:54-75` 与 `HermesTheme.swift:13-30` 完全重复（含 `textTertiary=#6C6C70/#98989F` 4.69:1/7.33:1、`caption2=12pt`） | 全 App 浅/深色 | **合格但结构性风险** | 抽 `NexusDesignSystem` 共享包（`HermesTheme.swift:11-12` 注释自认）；改一处易漏另一处（R2-M-18） |
| G10 | 覆盖矩阵 | — | **未验收** | 全仓 `dynamicTypeSize`/`@ScaledMetric`/`horizontalSizeClass` grep 0；横屏仅 `DSHConsoleView.swift:293-304` `verticalSizeClass` 提示；键盘仅 `HermesConversationView.swift:144` `.scrollDismissesKeyboard(.interactively)` 与 `DSHWebSession.swift:426` `keyboardDismissMode=.interactive`；浅/深色靠 `Color.nexusDynamic`（`DesignSystem.swift:40-52`）/ `HermesTheme.dynamic`（`:32-45`）；真机浅/深色/横屏/SE/Pro Max/键盘/滚动/App Switcher **0 项截图**（`verification.json` `deviceVerified=false`）（R2-M-16/18） |

**性能红线**：2 处材质均在常驻视图（输入栏随会话常显、横幅 overlay 随时可见）；滚动列表内每个 `HermesMessageRow` 有 `.background/.overlay/.stroke/.shadow` 组合（`HermesMessageViews.swift:52,116,278,321,423,441,496`），`LazyVStack`（`HermesConversationView.swift:67`）已用；但无 Instruments/Core Animation 证据，不能判定达标。验收要求：真机滚动 60fps（SE 级）、`Color Blended Layers` 不出现全栏离屏渲染、材质层 ≤2、无材质叠材质。

## 领域 4：DSH（入口 / 生命周期 / 边界 / 配对 / 术语）

| 核查项 | 结论 | 证据 |
|---|---|---|
| 入口唯一性 | **一级唯一合格、内部重复不合格**：唯一呈现点 `MainTabs` `.modifier(DSHConsolePresenter(store:))`（`RootView.swift:92-94`）→ `DSHHubView.swift:134-147` `#available(iOS 17.0)` `fullScreenCover`；但 `consolePresented` 写入点 6+：`DSHHubView.swift:59,65,101`（HomeCard / 每实例行 / 添加后）、`SettingsView.swift:171`（`DispatchQueue.main.async`）、`DevicesView.swift:46`、`DSHInstanceStore.swift:371,381,407,409`（openConsole/深链）；`DSHConsoleView.swift:143-144` 菜单「添加/管理」+ `:179` toolbar「管理实例」双入口 | 同左 + `DSHConsoleView.swift:133-145,179-182` |
| 每实例 data store / 配对凭据 | **合格**：`DSHWebSession.swift:393-398` `WKWebsiteDataStore(forIdentifier: instance.storeID)`；`DSHInstanceStore.swift:46-56` `storeID` 持久化、`DSHWebsiteData.clear/remove`（`:141-166`）；`DSHKeychain`（`:93-137`）按 `instanceID` 存一次性配对链接、`WhenUnlockedThisDeviceOnly`；`DSHWebSession.swift:933-950` didFinish 且非 `/mobile-access/` 路径时 `markPairingConsumed` + `markPaired`；`DSHConsoleView.swift:431` 明说独立 data store/Keychain | `DSHInstanceStore.swift:326-340` `clearWebsiteData` 同步清 Keychain+pool+data store 并置 `needsPairing=true` |
| 进程被杀恢复 | **部分**：`webViewWebContentProcessDidTerminate`（`DSHWebSession.swift:960-964`）只弹 `DSHLoadIssue(kind:.webContent)` overlay + `.offline("页面已停止")`，**不自动 reload**，需人点「重试」（`retry()` `:472-478`） | `DSHLoadIssueOverlay`（`DSHConsoleView.swift:351-365`）；文案 `DSHWebSession.swift:961` 承认「页面内尚未发送的草稿可能丢失」 |
| 白屏 | **无检测**：`didFinish:933-950` 一律 `loadIssue=nil; setConnection(.online)`；无 `evaluateJavaScript("document.body…")` / `readyState` 心跳 / DOM 非空判定；`DSHWebSession.swift:695,716,726` 的 `evaluateJavaScript` 仅用于 bridge 脚本 | 对照 `DSHWebSession.swift:230`（客户端脚本里的 readyState 判断，非原生白屏检测） |
| 登录态丢失 | **无检测 / 有误判**：cookie 只存在隔离 data store，原生侧无 `httpCookieStore` 查询/有效期校验；`didFinish:937-950` 对任何非 `/mobile-access/` 路径（如被重定向到 `/login`）都会 `markPaired` + `markPairingConsumed`，把登录失效误判为已配对 | `DSHWebSession.swift:933-950`；`DSHInstanceStore.swift:342-353` |
| 内存 / 缓存 | **风险**：`DSHWebSessionPool`（`DSHWebSession.swift:1160-1211`）`maxWarmSessions=3`，LRU 保留 3 个 1280px 桌面视口 WKWebView + 独立 data store；`fullScreenCover` 关闭不调用 `discardAll`（仅 `clearAll`/`clearWebsiteData`/origin 变化会 destroy）；全仓 `didReceiveMemoryWarning` grep 0；`DSHFilePanel.swift:61` 30 分钟后清临时文件；缓存策略仅 `DSHPreflight.swift:53` `.reloadIgnoringLocalAndRemoteCacheData` | `DSHBridgeSupport.swift:36` `viewportWidth=1280`；`DSHWebSession.swift:379` 桌面 UA |
| 与对话引擎/会话列表/设置边界 | **职责重叠**：`DSHServerView`（`DSHViews.swift:25` `agent="dsh"`）用旧 `/api/agents/dsh/sessions` 会话列表 + composer + 模型选择（`:222` `model.send(agent)`、`:551` `DshModelPickerView`），与 WebView 控制台、Hermes 会话列表构成三套会话；引擎枚举 `.dsh/.dshmac` 仍保留（`ChatView.swift:84-94`），`ChatRootView.swift:34-36` 落到 `HermesWorkspaceView`——**选中 DSH 引擎却静默进 Hermes 工作区**；设置分 `SettingsView`（全局）、`HermesSettingsView`、`DSHInstanceListView`（`DSHConsoleView.swift:416`）三处 | `AppModel.swift:91-99` 旧版智能体会话状态；`AppModel+Chat.swift:63-83,233-331`；`SettingsView.swift:92-120,165-171` |
| 配对/连接状态 | **三套状态各自表述**：`DSHConnectionState`（`DSHInstanceStore.swift:9-42`，idle/connecting/online/offline）+ `HermesConnectionBannerState`（`HermesWorkspaceModel.swift:16-41`）+ `AppModel.eventConnected`（`AppModel.swift:53`）；`DSHInstanceStore.statuses/issues`（`:178-180`, `report` `:355-365`）与 `DSHLoadIssue`（`DSHWebSession.swift:12-98`）双层；`DSHPreflight.verify`（`DSHInstanceStore.swift:384`）先探测再 add，失败 `manageOnOpen=true` | `DSHConsoleView.swift:138` 实例菜单显示 `shortLabel`；`DSHHubView.swift:76-86` 设备分区 |
| 术语混用 | **不合格**：「DSH 工作台」(`DSHHubView.swift:25,94`)、「本机 DSH」(`:32`)、「Mac 工作台」(`:41`)、「远程桌面工作台」(`:51`)、「内嵌桌面前端控制台」(`:18`)、「DSH 桌面版」(`DSHConsoleView.swift:344`)、「管理 DSH 实例」(`:144`) vs 「管理实例」(`:182`)、「DSH Server/DSH Mac」(`ChatView.swift:84-85`)；`DSHConsoleView.swift:431` 与 `DSHHubView.swift:54` 仍出现 WKWebView/Keychain 类技术词 | `docs/RELEASE-NOTES-0.8.1.md` 本地化段自述「DSH 首屏/空态去掉 WKWebView/stock/frontend 等术语」，与代码不符 |

## 领域 5：全局架构逻辑（三块数据流 / 状态归属 / 结构建议）

**架构图视角（静态复原）**

```
NexusApp(@main) ── RootView ── MainTabs(TabView,5) ─┬─ DotView ── AppModel+Dot (/api/dot/*, /api/agents/hermes/*)
                     │                              ├─ ChatRootView ─┬─ HermesWorkspaceView ── HermesWorkspaceModel.shared
                     │                              │                 │        └─ HermesClient ── GatewayClient(WS) ── MessageStore/SessionStore/InteractionStore
                     │                              │                 ├─ ModelChatView / CodexView ── AppModel+Providers/+Chat (SSE)
                     │                              ├─ TasksView / ResourceHubView ── AppModel (REST)
                     │                              └─ DSHHubView ─┬─ DSHServerView/DSHMacView (AppModel REST+SSE)
                     │                                             └─ DSHConsolePresenter ── DSHConsoleView(fullScreenCover)
                     │                                                      └─ DSHWebSessionPool(3 warm) ── WKWebView + DSHInstanceStore.shared
                     ├─ .sheet HermesRootView (Hermes 深链, NexusApp.swift:19-22)
                     └─ .onOpenURL 双消费：RootView:40-48 (DSH) + NexusApp:16-18 (Hermes)
```

| 视角 | 问题（结论 + 证据） | 严重度 |
|---|---|---|
| 数据流 | 三套传输栈并行：`APIClient`（cookie/CSRF，`plainSession` 20s / `streamSession` + `URLSession.bytes` + `SSEParser` in `Models.swift:1133-1155`）、`HTTPClient`（Bearer，`URLSessionHTTPTransport` + `SSEStreamDelegate` + `LineFramer`）、`GatewayClient`（WS JSON-RPC + 15s heartbeat + 指数退避）；两条事件流 `AppModel.eventLoop`（`AppModel.swift:596-640` `/api/events/stream` + `Last-Event-ID`）与 `HermesClient.events()`（`HermesWorkspaceModel.swift:439-444`） | P1（R2-M-25） |
| 状态归属 / 单一事实源 | `AppModel @MainActor`（`AppModel.swift:14`，704 行 + `AppModel+Chat/Providers/Dot/Operations`，120+ `@Published`，含 `chatSessions/currentSessionId/messages/streaming/pendingText/drafts` 旧会话状态 `:91-99`）vs `HermesWorkspaceModel.shared`（1128 行，`:55-80` 30+ `@Published`，`sessions/messagesBySession/draftsBySession/turnStatesBySession`）vs `DSHInstanceStore.shared` + `DSHWebSessionPool.shared` + per-instance `DSHWebSession.connection`；同一「连接状态」三处独立展示 | P1（R2-M-24） |
| 导航层级 | `RootView`→`MainTabs(TabView)`→`ChatRootView(NavigationStack)`→`HermesWorkspaceView`（`HermesWorkspaceView.swift:7-22` 自带 toolbar/sheet）；深链又由 `NexusApp.swift:19-22` 用 `.sheet` 呈现第二个 `HermesRootView`（靠 `.shared` 模型避免状态分裂）；`DSHConsolePresenter` `fullScreenCover` 内再 `.sheet(manage)` / `.sheet(add)`（`DSHConsoleView.swift:84-97`）；`RootView.swift:40-48` 与 `NexusApp.swift:16-18` 两个 `onOpenURL` | P2（R2-M-26） |
| 重复实现 / 职责重叠 | 会话列表三套（Hermes `HermesSessionsView`、`AppModel.chatSessions` 旧列表、DSH WebView 内前端会话）；输入栏 6 处（领域 3 G1/G6）；设计 token 双份、L10n 双 catalog（Core 848 / UI 908，`verification.json`）；`NEXUS_HERMES_UI_LEGACY` 编译开关保留旧 `HermesChatView`（`ChatView.swift:27-33`）；`DSHLegacyStyle.swift` Palette shim | P1/P2（R2-M-23/25/28） |
| 启动流程 | `RootView.task`→`AppModel.onAppear`→`bootstrap`（`:214-240`：`api/me` → `startEventStream` → `refreshAll` → `onChatAppear`）串行；`bootstrapOffline` 保留 cookie 走 `OfflineBootView`（`RootView.swift:14-18`）；`onForeground`（`:644-649`）全量重跑；Hermes 连接由 `HermesWorkspaceModel.connect`（`:166-208`）另行发起，DSH 配对由 deep link/preflight 另行发起，三块无统一启动编排/依赖图 | P2（R2-M-27） |
| 错误处理与降级 | `AppModel+Providers.swift:66-68` `catch {}` 静默吞掉非 401 历史加载错误；`HermesWorkspaceModel.updateBanner`（`:484-502`）把 WS 状态翻成 `connectionBanner`；DSH 用 `DSHLoadIssue`（`DSHWebSession.swift:12-98`，含 HTTP 409/429 直出）与 `statuses/issues`；三套人话错误映射，`docs/RELEASE-NOTES-0.8.1.md` 已知限制自认「DSH 内部错误/pairing/preflight 字符串仍中文直出」 | P2（R2-M-27） |
| 可维护性 | `DSHWebSession.swift` 1212 行单类兼任 `WKNavigationDelegate`/`WKUIDelegate`/bridge/下载/文件/权限/JS dialog；`Models.swift` 1450+ 行；`HermesWorkspaceModel.swift` 1128 行；全局单例 4 个（`.shared`），无 DI/协议注入边界（仅 `HTTPClient.transport` 可注入）；`DSHConsoleView` 1042 行自建顶栏/空态/添加/编辑 | P2（R2-M-28） |

**结构性建议（按序）**：① 抽 `NexusDesignSystem` + 单一 `L10n` catalog，删 `HermesTheme`/`Palette` shim；② 定义 `SessionRepository` 协议统一「会话/消息/草稿/轮次」，Hermes `MessageStore`/旧 `AppModel.chatSessions`/DSH native 会话三选一为事实源，其余做适配层；③ 抽 `NexusTransport` 统一鉴权、SSE/WS 重连、错误码→人话映射，删除 `URLSessionHTTPTransport.streamLines` 每次新建 session；④ 建 `AppCoordinator` 统一管理 Tab/深链/sheet/fullScreenCover 与三块启动编排，`onOpenURL` 单点消费；⑤ 把 `DSHWebSession` 按 bridge/navigation/downloads/permissions 拆 4 个类，池加内存警告钩子；⑥ 用编译开关与旧视图的删除清单收尾（`NEXUS_HERMES_UI_LEGACY`、`.dsh/.dshmac` 枚举）。

---

## 统一问题表（R2-M-xx，状态全部 = 待修）

| 编号 | 模块 | 现象 | 严重度 | 证据 | 改法 | 验收标准 | 状态 |
|---|---|---|---|---|---|---|---|
| R2-M-01 | 全双工通话 / iOS | 无全双工：录音与播放互斥，无同时说听 | **P0** | `HermesAudioSupport.swift:35,66-109,153-181`；`HermesComposerView.swift:251-261,287-295`；`VoiceService.swift:30-38,146-165` | 按「领域 1 最小实现路径」①–④：单 `.voiceChat` session + `AVAudioEngine` 双向、接 `voice-live/session`+`release` 或 `/api/voice/session/{id}/audio`+`/tts`、客户端 VAD/barge-in 联动 `stop/steer`、补中断/后台/重连 | 真机：TTS 播放中说话可打断并起新轮（≤300ms），播放与录音能量同时存在；AEC 不外放自触发（连续 10 轮 0 次误打断）；后台/来电/网络切换后 3s 内恢复或明确提示；不得宣称「已全双工」直到真机录屏+signpost 证据 | 待修 |
| R2-M-02 | 服务端 /api/voice/* | 状态机已挂载但 ASR/TTS/LLM 全未注入，任何语音会话止于 unavailable | **P1** | `server.py:1702-1705`；`voice_rt.py:396-410,742-746,792-797,830-833`；`docs/19:104-112` | 注入 `Responder`/`ASRBackend`/`TTSBackend`（`voice_rt.py:80-101` 已有协议）；`configure(event_db=...)` 已做，补 `usage`/计费与 `gpt-live` release 闭环 | `POST /api/voice/session`→`/audio`→`/tts` 端到端产出 ≥1 个真实 TTS chunk 与 `voice.asr.final`；`GET /api/voice/aec` 返回 `honesty` 字段与真实降级原因；鉴权 401 用例通过 | 待修 |
| R2-M-03 | VoiceService / UI | `voice-live/*` 8 个 API 与音频 WS 模型只有测试调用，UI 0 使用 | **P1** | `VoiceService.swift:61-142,168-201`；`grep 'voiceLive\|createVoiceLiveSession' ios/…/UI` 0 命中；`Tests/.../VoiceServiceTests.swift:183,238,267`；`SERVICES-B.md:51,147` | 接通 `/api/audio/transcribe-stream` + `/speak-stream` 的二进制/文本混合帧（`GatewayClient` 现只处理文本帧），或走 `voice-live` relay；删除未用模型前先给 UI 落点 | UI 存在可点的「实时语音」入口并有连接/断开/失败态；WS 首帧→首个 partial ≤1 RTT；release 在退出/超时必调（`03-interaction-control.md:136`） | 待修 |
| R2-M-04 | AEC / VAD / 打断 | 服务端只是能量门限降级；iOS 无 VAD、无静音、未用系统 AEC 模式 | **P1** | `voice_rt.py:198-240,304-306`；`docs/19:91-100,161`；`HermesAudioSupport.swift:35` | `.voiceChat` + `AVAudioEngine` 输入 tap 能量 VAD；barge-in 阈值 0.06 真机调参；补静音 Toggle；AEC 不可用时 UI 明示降级 | 真机外放音量 80% 连续 5 轮无自触发；人声打断成功率 ≥90%；`GET /api/voice/aec` 的 `verified_acoustic_aec` 与实际一致（不伪称） | 待修 |
| R2-M-05 | 音频生命周期 | 无中断/路由/后台/锁屏/来电通知、无 `UIBackgroundModes`、语音请求无重连 | **P1** | `HermesAudioSupport.swift:33-37,103-108,164-168,177-180`；IPA `Info.plist`（无 UIBackgroundModes）；`ios/project.yml:61` | 订阅 `AVAudioSession.interruptionNotification`/`routeChangeNotification`/`mediaServicesWereLost`，`scenePhase` 处理；声明 audio 后台模式（若确需后台）；语音请求加 1 次幂等重试 + 网络监听 | 来电/锁屏/切后台/拔耳机/网络切换 5 种真机场景：不闪退、状态可恢复或人话提示；权限与隐私文案与 Info.plist 一致 | 待修 |
| R2-M-06 | 麦克风权限 | 拒绝时只有文案，无「去设置」/无二次申请引导 | P2 | `HermesAudioSupport.swift:25-31,124-138`；`HermesComposerView.swift:63-65` | 错误条加「打开设置」深链 `UIApplication.openSettingsURLString` 与 `accessibilityHint` | 真机首次拒绝→点设置→回前台自动重试成功 | 待修 |
| R2-M-07 | 通话 ↔ 文字会话 | 转写只追加草稿、需手点发送；无通话计时/挂断/转写落库 | **P1** | `HermesComposerView.swift:287-295`；`HermesAudioSupport.swift:100`；`grep 'callDuration\|hangup'` 0 命中；`voice_rt.py:1062` | 定义 `VoiceCallState`（idle/connecting/active/ended）与时长/挂断；把 `voice.user.text`、`voice.asr.final` 写回 Hermes transcript 或本地事件表（`SqliteEventSink`，`voice_rt.py:246-301`） | 挂断后会话列表出现该轮转写与回复；计时与挂断在真机可点可停；杀进程重启后事件可按 `agent=voice` 查到 | 待修 |
| R2-M-08 | 文档一致性 | `docs/19` 仍写「未改 server.py / 未挂载 / `/api/voice/session` 不存在」 | P2 | `docs/19-全双工语音实现.md:3,136-163`；`server.py:1614-1619,1702-1707` | 回填实际挂载与 `configure(event_db)` 状态，把「已挂载但无后端注入」写进诚实缺口 | 文档与 `grep include_router` 一致；CI 加文档断言或 review checklist | 待修 |
| R2-M-09 | 回复速度 / Hermes 流式 | UI 靠 30ms 去抖 + 全量 `refreshSession` + 每 `session.*` 事件网络 `refreshSessions()`，每 token 全数组 diff + Markdown 重解析 | **P1** | `HermesWorkspaceModel.swift:504-530,567-597,599-612`；`MessageStore.swift:350-376`；`HermesMarkdownText.swift:16,32,55` | 订阅 `MessageStore` 增量直接更新单条消息；`session.*` 刷新合并 1 次/轮；Markdown 按 block 缓存 | signpost：首 delta→首帧 ≤100ms(p95)；一轮生成期 `client.refreshSessions()` 调用 ≤1；SE 真机滚动 60fps | 待修 |
| R2-M-10 | 回复速度 / 旧 App + 主线程 | 发送前 `await loadAttachments`，完成后 `await loadSessions`；每 SSE 帧在 @MainActor 解码；7 处 `Data(contentsOf:)` 同步 IO；0.25s Timer 轮询 | **P1** | `AppModel+Chat.swift:44-60,262,329`；`AppModel.swift:14`；`ChatView.swift:465,479,889`、`DSHViews.swift:247`、`SharedViews.swift:629`、`HermesComposerView.swift:312`、`HermesAudioSupport.swift:77,195-205` | 删前置读、后台解码、异步文件读、`AVAudioPlayerDelegate` 替代 Timer | p50 首 token 前移 ≥1 RTT；25MB 附件读取期间 UI 无掉帧（Instruments 主线程无 >16ms 阻塞） | 待修 |
| R2-M-11 | 传输层 | `URLSessionHTTPTransport.streamLines` 每次 SSE 新建 URLSession，无连接/TLS 复用 | P2 | `URLSessionHTTPTransport.swift:43-64`；`APIClient.swift:70-86` | 复用 session / 配 `httpMaximumConnectionsPerHost`、`waitsForConnectivity` | 连续 3 次流仅 1 次 TLS 握手（抓包或 `URLSessionTaskMetrics`） | 待修 |
| R2-M-12 | 缓存 / 启动 | 无会话/消息缓存与 TTL；bootstrap→refreshAll→onChatAppear→loadSessions→loadOverlay→loadMessages 串行，前台每次全量重跑 | P2 | `AppModel.swift:214-240,368-398,644-649`；`AppModel+Chat.swift:9-41,63-83` | 内存缓存 + 30–60s TTL + stale-while-revalidate；条件请求 | 切前台首屏 ≤200ms 出缓存内容；无 `refreshAll` 全量 8 GET（网络日志计数） | 待修 |
| R2-M-13 | TTS 起播 | 整段合成后才出声；`ttsLease`/`sttLease` 有 API 无调用；无缓存/预热 | P2 | `HermesAudioSupport.swift:153-181`；`VoiceService.swift:146-165,168-201`；`voice_rt.py:125` | 分句首句优先 + TTS 结果 LRU + lease 预热 | 长回复（>500 字）首句出声 ≤ 首句合成 RTT + 1 RTT，不等全文 | 待修 |
| R2-M-14 | 轮询 / 动画 / 度量 | `scheduleTaskRefresh` 800ms 去抖、`eventLoop` 1→15s 退避、多 `withAnimation` 滚动；无端到端延迟埋点 | P2 | `AppModel.swift:582-594,596-640`；`ChatView.swift:363,697`；`DSHViews.swift:167`；`HermesConversationView.swift:152-157,234`；`SettingsView.swift:132` | 条件滚动 + 4 个 signpost（send/首 delta/首帧/TTS 首字节）+ p50/p95 报表 | 有可复现的延迟报表；流式期间不因逐字 `onChange` 触发动画 | 待修 |
| R2-M-15 | 全局毛玻璃 / 输入栏 | `.regularMaterial` 挂 safeAreaInset 无穿栏（假毛玻璃），tint 在 material 之下（玻璃盖玻璃） | **P1** | `HermesConversationView.swift:158-160,180`；`HermesComposerView.swift:166-174`；`verify-jobs.md §四.1` 同发现 | 改实色或改真穿栏并调 ZStack 顺序（见领域 3 G1） | 真机滚动截图：材质后有内容采样（或已改实色）；浅/深色/键盘下文字 ≥4.5:1；材质层 ≤2、无材质叠材质 | 待修 |
| R2-M-16 | 全局毛玻璃 / 运行态 | 横幅、浮钮、隐私遮罩、composer 的浅/深色/横屏/键盘/滚动/App Switcher 全未验收 | P2 | `verification.json` `deviceVerified:false`；`HermesNotificationCenter.swift:238-241`；`HermesConversationView.swift:166-171`；`DSHConsoleView.swift:61-70`；`verify-jobs.md` J-03/J-05/J-08/J-11 待真机 | 侧载 build15 IPA 逐态截图归档并回填 | 浅/深色 × 竖/横 × 键盘 × 滚动 × App Switcher 截图齐全；`Color Blended Layers` 无全栏离屏 | 待修 |
| R2-M-17 | 全局毛玻璃 / 对比与性能 | 0.06–0.10 tinted fill 与 `separator.opacity(0.5)` 描边低对比；描边 0.5/0.6/0.7 三套；列表内多 shadow/overlay | P2 | `HermesMessageViews.swift:279,424,442`；`HermesInteractionViews.swift:130,298`；`HermesComposerView.swift:82,365`；`HermesMarkdownText.swift:165,185` | 非文本边界 ≥3:1；描边统一不透明 `nexusSeparator`；fill ≥0.14 + 1pt 描边 | 对比度计算表 + 真机截图；Instruments SE 级滚动 60fps | 待修 |
| R2-M-18 | 设计系统 | token 双份镜像；无 dynamicTypeSize/@ScaledMetric 适配，横屏仅 DSH 提示 | P2 | `DesignSystem.swift:40-75,136-148`；`HermesTheme.swift:11-45`；`grep 'dynamicTypeSize\|@ScaledMetric\|horizontalSizeClass'` 0；`DSHConsoleView.swift:293-304` | 抽共享包；`@ScaledMetric` 与 size class 适配 | 大字号（ACCESSIBILITY XXXL）不截断；两份 token 只留一处 | 待修 |
| R2-M-19 | DSH 入口 / 术语 | 一级入口唯一但 `consolePresented` 6+ 写入点、控制台内「管理」双入口；术语 8 种混用 | **P1** | `RootView.swift:92-94`；`DSHHubView.swift:59,65,101`；`SettingsView.swift:171`（`DispatchQueue.main.async`）；`DevicesView.swift:46`；`DSHInstanceStore.swift:371,381,407,409`；`DSHConsoleView.swift:143-144,179-182`；术语见领域 4 | 收敛为 `DSHCoordinator.open(manage:)` 单一 API（@MainActor），删 toolbar 或 Menu 的管理项；术语表固化：一级「DSH」、三类「本机 DSH/Mac 工作台/远程桌面」、控制台统一「DSH 控制台」 | grep `consolePresented = true` ≤1 处（在 store 方法内）；全 App 术语表零混用；真机点各入口不出现双 fullScreenCover/竞态 | 待修 |
| R2-M-20 | DSH WebView 生命周期 | 进程被杀仅人工重试；无白屏检测；登录失效可能被误判为已配对 | **P1** | `DSHWebSession.swift:933-950,960-964,472-478`；`DSHInstanceStore.swift:342-353`；`DSHLoadIssueOverlay` `DSHConsoleView.swift:351-365` | 崩溃后自动 `retry()` 1 次（带退避与计数）；`didFinish` 后 `evaluateJavaScript` 检查 DOM 根节点/关键元素，空白即 `DSHLoadIssue(kind:.webContent)`；检查 `httpCookieStore` 会话 cookie 或识别登录路由，禁止 `markPaired` 误判 | 真机：强杀 WebContent 后 3s 内自动恢复（或明确 1 次失败提示）；模拟 200 空 DOM/重定向登录页均显示「需重新配对」而不是「在线」 | 待修 |
| R2-M-21 | DSH 内存 / 缓存 | 常驻 3 个 1280px WKWebView + 独立 data store，关闭控制台不释放，无内存警告处理 | **P1** | `DSHWebSession.swift:1160-1211`（`maxWarmSessions=3`）；`DSHBridgeSupport.swift:36`；`DSHFilePanel.swift:61`；`grep 'didReceiveMemoryWarning'` 0 | 加 `UIApplication.didReceiveMemoryWarningNotification` → `discardAll`（保留 active 或降为 1）；`fullScreenCover onDismiss` 释放非 active 会话；配置 `WKWebViewConfiguration` 缓存策略 | 3 实例来回切换后内存不持续增长（Instruments 3 轮差值 <10%）；模拟内存警告后 warm sessions ≤1 | 待修 |
| R2-M-22 | DSH 状态 / 死分支 | 三套连接状态；`#available(iOS 17.0)` 的 `.nonPersistent()` 分支在 `MinimumOSVersion=17.0` 下不可达 | P2 | `DSHInstanceStore.swift:9-42,178-180,355-365`；`HermesWorkspaceModel.swift:16-41,484-502`；`AppModel.swift:53`；`DSHWebSession.swift:393-398`；IPA `Info.plist MinimumOSVersion=17.0` | 抽统一 `ConnectionStatus` 枚举 + 单一状态聚合器展示；删 iOS16 分支与 `DSHConsolePresenter` 的 `#available` 守卫 | 设置页三块状态来自同一聚合器；不可达分支 grep 0 | 待修 |
| R2-M-23 | DSH ↔ 对话边界 | 三套会话；`.dsh/.dshmac` 引擎枚举存在但 `ChatRootView` 静默落 `HermesWorkspaceView` | **P1** | `ChatView.swift:34-36,84-94`；`DSHViews.swift:25,222,551`；`AppModel.swift:91-99`；`HermesWorkspaceModel.swift:62-73` | 删除 `.dsh/.dshmac` 枚举与遗留 `ChatEngine` 分支（或显式跳转 DSH Tab 并提示），DSH native 会话或并入 `SessionRepository` 或明确标注「旧版通道」 | 引擎选择器不含 DSH；选中任何引擎不出现「标题/状态与内容不符」；真机逐一走查 | 待修 |
| R2-M-24 | 架构 / 状态源 | `AppModel` 与 `HermesWorkspaceModel.shared` 与 `DSHInstanceStore.shared` 三套状态源，无单一事实源 | **P1** | `AppModel.swift:14,39-120`（704 行 + 4 extension）；`HermesWorkspaceModel.swift:55-80`（1128 行）；`DSHInstanceStore.swift:170-180` | 按领域 5 结构建议 ② 抽 `SessionRepository`/`ConnectionCoordinator`，`AppModel` 只留认证/导航/全局数据 | 同一会话标题/状态在首页/详情/设置一致；状态写入点收敛到 1 个 store | 待修 |
| R2-M-25 | 架构 / 传输 | 三套传输栈 + 两条事件流 + 双 token/双 catalog | **P1** | `APIClient.swift:55-86`；`Models.swift:1133-1155`；`URLSessionHTTPTransport.swift:43-64`；`GatewayClient.swift:22-57,117-207`；`AppModel.swift:596-640`；`HermesWorkspaceModel.swift:439-444`；`verification.json` catalog 848+908 | 抽 `NexusTransport`（鉴权/重连/错误映射共用），`SSEParser` 与 `LineFramer` 二选一 | 全仓 SSE 解析器 1 处；错误码→人话映射 1 处；重连策略 1 处 | 待修 |
| R2-M-26 | 架构 / 导航 | 嵌套 NavigationStack + 深链双 `.sheet`/双 `onOpenURL` + fullScreenCover 内嵌 sheet | P2 | `NexusApp.swift:15-22`；`RootView.swift:40-48,62-95`；`ChatView.swift:17-50`；`HermesWorkspaceView.swift:7-22`；`DSHConsoleView.swift:84-97` | `AppCoordinator` 单点持有 `onOpenURL`/deep link 与弹层状态机 | 深链 3 类（Hermes/DSH pair/DSH open）真机逐一不出现双 sheet/无响应 | 待修 |
| R2-M-27 | 架构 / 启动与错误 | 三块无统一启动编排；`catch {}` 静默吞错；三套降级表述；无统一错误码映射 | P2 | `AppModel.swift:214-240,644-649`；`AppModel+Providers.swift:66-68`；`HermesWorkspaceModel.swift:484-502`；`DSHWebSession.swift:12-98`；`RELEASE-NOTES-0.8.1.md` 已知限制 | 统一启动 DAG + 错误码表（`ErrorPresenter`）；非 401 错误必须展示 `ErrorBanner` + 重试 | 断网/401/5xx/未配对/无权限 5 种场景均有人话提示与重试，无静默失败 | 待修 |
| R2-M-28 | 架构 / 可维护性 | 大文件 + 4 个单例 + 遗留编译开关/Palette shim | P2 | `DSHWebSession.swift` 1212 行、`HermesWorkspaceModel.swift` 1128 行、`DSHConsoleView.swift` 1042 行；`ChatView.swift:27-33` `NEXUS_HERMES_UI_LEGACY`；`DSHLegacyStyle.swift` | 拆分 + DI；删除开关/shim 并列入迁移清单 | 单文件 ≤500 行（或明确例外清单）；`grep NEXUS_HERMES_UI_LEGACY` 0 | 待修 |

**统计：本轮 28 项 = P0 1 / P1 14 / P2 13，状态全部 待修（未改代码，无「已修复」写法）。**

## 第一轮 48 条状态回填（马斯克视角 / M-01..M-23）

口径：`已验证`=静态代码/单测/构建产物证据成立（**未真机**）；`部分`=主路径已改但有明确残留；`未通过`=未实施/失败。依据 `docs/audit/2026-12-25-三师会审/verify-musk.md`（基线 `d9a5469`，0.8.1(14)：已验证 11 / 部分 8 / 未修 4）、`FIX-REPORT.md`、`MASTER-ISSUE-TABLE.md`（48 条统一表 N-01..N-48）、`docs/RELEASE-NOTES-0.8.1.md` §七、当前 `6814539` 代码与 build15 产物。权威 48 条逐条状态见 `/opt/data/nexus-audit-reports/round2/master-status-backfill.md`（已验证 22 / 部分 22 / 待真机 4 / 未通过 0），本表按马斯克原始编号 M-01..M-23 回填并标 N 映射。

| 编号 | N 映射 | 判定 | 证据（verify-musk.md + 当前代码/diff） |
|---|---|---|---|
| M-01 | N-01 | **已验证** | verify-musk M-01；`RootView.swift:63-80` 5 Tab、`DSHHubView.swift:28-46` 内导航、`ChatView.swift:34-36` 引擎收敛、`Models.swift:112-118`；`NexusSelfTest 193/193`（toolchain.txt:2） |
| M-02 | N-03 | **已验证** | verify-musk M-02；`DotView.swift:58,193-225` 只读 + 「进入 Hermes 对话」，无 composer；`grep 'newDotSession'` 0 |
| M-03 | N-06 | **部分** | verify-musk M-03 判已验证；`SettingsView.swift:92-120,155-175`、`DSHHubView.swift:95`；但 master 回填 N-06 判**部分**（缺主题/外观设置、Hermes 自定义 header 仍在，A10 partial）；本轮按更严口径从「已验证」下调为部分 |
| M-04 | N-25 | **已验证** | `HermesWorkspaceModel.swift:1099-1111` `outcome:"cancelled"`；`HermesInteractionViews.swift:275-289`；`P4ClarifyTests.swift`；`toolchain.txt:56` 179/7 skipped |
| M-05 | N-26 | **已验证** | `SettingsView.swift:133-141,183-195`；`RootView.swift:210-223`；`HermesConnectionSheet.swift:91,112-121`；`HermesServersView.swift:103-122`；`HermesNotificationCenter.swift:406-416`；`HermesWorkspaceModel.swift:259-285` |
| M-06 | N-31 | **已验证** | `HermesSettingsView.swift:115-125` 跳过记忆行；`grep memory-hidden` 0；`HermesMemoryView.swift` 保留但未引用 |
| M-07 | N-27 | **部分** | 6 能力页 `servers.connectAction`（`HermesAutomationsView.swift:23-24` 等）；build15 补齐 10 个 UI key（`verification.json` `addedHermesUIKeysVerified` 全 true）；缺 Nexus→Hermes OAuth/PKCE、token 仍手动（`RELEASE-NOTES-0.8.1.md` 已知限制） |
| M-08 | N-28 | **已验证** | `AppModel+Chat.swift:232-234,332`、`AppModel+Providers.swift:159-161,242` → Bool；`ChatView.swift:440-442,758-760,857-863`；`DSHViews.swift:222-223` 仅 `if ok` 清附件 |
| M-09 | N-29 | **部分** | `HermesWorkspaceModel.swift:1032-1068`（保存 original、失败重发、restored/lost 区分）；仍非服务端原子 edit/resend（`RELEASE-NOTES-0.8.1.md` 已知限制） |
| M-10 | N-30 | **已验证** | `HermesConversationView.swift:47-60,198-211`；`HermesAudioSupport.swift:146,155` lastText；`HermesComposerView.swift:63-65`；`HermesMessageViews.swift:135`；`HermesTheme.swift:133-160` retryTitle |
| M-11 | N-33 | **已验证** | `SharedViews.swift:634-636` 上传成功后 `await load()` |
| M-12 | N-34 | **部分** | `HermesWorkspaceModel.swift:70,722-724` `isCreatingSession`；`HermesSessionsView.swift:165-173,285` busy；`DSHViews.swift:318-324`、`CodexView.swift:262-268` 等新建仍无 busy |
| M-13 | N-35 | **部分** | `DSHConsoleView.swift:732-734,758-760` `canSave`；但 `:716-719` `saveError` 仍 `.caption` 红字在表单底部、无字段级校验/滚动 |
| M-14 | N-36 | **部分** | `DSHConsoleView.swift:143-144,179-182` 管理双入口仍在；`DSHViews.swift:321` 仍是 400ms sleep；`:333-335` 重命名空/超 80 静默 |
| M-15 | N-37 | **部分** | `HermesNotificationCenter.swift:406-416` 清全部确认；`:437-438` 单条清除仍直接；`:467-472` 无 sessionID 行仍 `.contentShape/onTapGesture` 无动作 |
| M-16 | N-38 | **部分**（原 verify-musk 未修） | build15 改文案：`HermesMessageViews.swift:387` 「再次发送」、`:432` `tool.retry.hint`；但 `HermesConversationView.swift:101-102` 仍 `model.send(... "tool.retry.prompt")` 发新消息，非确定性工具重试，无确认 |
| M-17 | N-39 | **部分**（原未修） | `HermesComposerView.swift:16,103,182-190` redirect 确认 alert 已补；`:113` 空草稿 Menu `.disabled` 仍无可见理由 |
| M-18 | N-40 | **部分**（原未修） | `HermesDiagnosticsView.swift:49-76` busy/ProgressView/disabled/防连点已补；按钮仍 icon-only、无最近一次结果/失败原因 |
| M-19 | N-41 | **部分** | 能力页 CTA 已补；`HermesSessionManagementView.swift:187,196`、`HermesSessionsView.swift:173` 仍 disabled 无理由；`grep 'accessibilityHint'` 全仓 **0** |
| M-20 | N-42 | **已验证**（原未修） | `SharedViews.swift:432,451-457`（`trimmedPathInput` 空 guard、`前往` `.disabled`、`.help("请输入路径")`） |
| M-21 | N-02 / N-12 | **部分** | `HermesWorkspaceView.swift:7-22` 关闭按钮；`ios/project.yml:5` iOS 17.0；`DSHInstanceStore.swift:375-390` preflight；`NexusApp.swift:15-22` 仍以 `.sheet` 呈现 Hermes 深链（未切 Tab），且 `RootView.swift:40-48` + `NexusApp.swift:16-18` 双 `onOpenURL` |
| M-22 | N-48 | **部分** | DSH UI 文案已迁 `CoreL10n`（catalog 1756/hardcoded 0）；`DSHConsoleView.swift:476`「完成」vs `SettingsView.swift:155`「关闭」vs `HermesComposerView.swift:187`「取消」仍混用；删除/清除/断开词未统一 |
| M-23 | N-43 | **已验证** | `HermesServersView.swift:10-12,46-70,103-122` actionBusy/ProgressView/disabled + 断开/清除确认；真机需验同视图 3 个 `.alert`（verify-musk §回归 新风险） |

**M 表统计（本表从严口径）：已验证 10 / 部分 13 / 未通过 0，真机均未验收。** 与 master 回填「M 23 = 已验证 12 / 部分 11」差 2 条：M-03 从严下调（无主题/外观设置、Hermes 自定义 header 仍在）与 M-21 双 N 映射（N-02 已验证、N-12 部分）口径差异；**48 条总账以 `master-status-backfill.md` 为准**。本轮确认的实质变化：`verify-musk.md` 的 4 项「未修」（M-16/17/18/20）在 build15 后变为 3 项「部分」+1 项「已验证」（`docs/RELEASE-NOTES-0.8.1.md` §七「顺手 P2」+ 当前代码），原「8 部分 /4 未修」已不适用；原 P1 唯一残留仍是 M-09（非原子 edit/resend）。**48 条最终：已验证 22 / 部分 22 / 待真机 4 / 未通过 0；真机验收仍为 0 项**（`verification.json deviceVerified=false`）。另注 `FIX-REPORT.md:6` 头部统计「P2：已修 9、部分 7、遗留 8」与其 §二 表格实际（12/8/4）不一致，属文档统计错误，建议主控订正。

## Top P0/P1

1. **R2-M-01（P0）** 全双工通话缺失且说听互斥——核心宣称流程走不通。
2. **R2-M-02 / R2-M-03（P1）** `/api/voice/*` 无后端注入、`voice-live/*` 与音频 WS 在 UI 0 调用。
3. **R2-M-09 / R2-M-10（P1）** 每 token 全量刷新与主线程阻塞，回复速度可量化损失 ≥1 RTT + 数十毫秒。
4. **R2-M-15（P1）** 底部输入栏假毛玻璃 + tint 层序错误。
5. **R2-M-19 / R2-M-20 / R2-M-21 / R2-M-23（P1）** DSH 入口/状态/生命周期/边界四项结构性缺口。
6. **R2-M-24 / R2-M-25（P1）** 三套状态源与三套传输栈，融合未收敛到单一事实源。

**Top 3 必须修**：① R2-M-01（+R2-M-02/03/04/05/07 同批，按领域 1 最小路径与验收标准）；② R2-M-09（+R2-M-10，先拿 signpost 再谈优化）；③ R2-M-20（+R2-M-21，DSH 崩溃/白屏/登录态/内存是真机稳定性红线）。
