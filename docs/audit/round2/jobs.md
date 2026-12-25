# 第二轮全量审计 · 乔布斯（视觉/毛玻璃 + 五大领域）

- 对象：`lacang/nexus` `feat/nexus-hermes-dsh-merge` @ **`6814539`**（代码 `9e155bc`，0.8.1(15)；工作副本 `/opt/data/worktrees/nexus-hermes-dsh-merge`，HEAD 干净）。
- 构建证据：IPA `/opt/data/nexus-release-candidates/0.8.1-hermes-dsh-build15/Nexus-0.8.1-unsigned.ipa`，SHA-256 **`97c6cd1c3a715ac9b499280a8519cade7ffe045f95e1b241660e44a7feed2ece`**（本地 `sha256sum` 一致）；`artifact/artifact-meta.json`：nexus-ci run `51729808772` success、source `9e155bc`；`toolchain.txt`：NexusSelfTest 193/193、Swift `179/7 skipped/0 failures`；catalog 1756/908+848（`VERIFICATION.md`）。**用户给的 `/opt/data/merge-recon/nexus-ci-run-51729808772.log` 路径不存在**（只有 artifact 与 build15 验证文件），故构建日志细节以 artifact/verification 为准，不伪造 log 读取。
- 只读声明：未改代码/工作树、未提交/推送；未运行真机/模拟器/截图。所有视觉/语音交互“运行态”均需真机；本报告是静态 + 已有构建/自测证据。
- 重读技能：`/opt/data/nexus-audit-skills/00-总则.md`、`01-乔布斯-视觉与毛玻璃.md`（打勾见 §七）。

## 一、核心判断（5 句）

1. **全双工通话在 App 端实际上没有实现**：现有只有“录音文件→`/api/audio/transcribe`→草稿”和“单条消息→`/api/audio/speak`→AVAudioPlayer”；没有同时听/说、客户端 VAD/barge-in、回声消除、通话态/计时/挂断/落库；`voice-live/*` 客户端方法与 `/api/voice/*` 服务端编排层 **零 UI 调用**。
2. **回复速度主瓶颈在 TTS 与重复请求**：TTS 必须等完整 data URL 下载并解码后才起播（无流式/缓存/自动朗读）；Hermes 发送/停止/steer/redirect 后 await `refreshSession`；启动时 AppModel 还走旧 `/api/agents/hermes` 加载，与 HermesWorkspaceModel 双数据流。
3. **毛玻璃已从“多处装饰 blur”收敛到 2 处真实 `.regularMaterial`**（Hermes composer、通知横幅），无 `.ultraThin/.thin/blur(radius)/UIVisualEffectView/渐变` 残留；但 composer 的 30% tint 放在 material 之下（需真机确认染色是否生效），DSH 仍有旧 token/shim 与 11pt `.caption2` 残留。
4. **DSH 入口/功能已收敛，但生命周期与内存是硬风险**：`DSHWebSessionPool` 保留最多 3 个桌面 WebView（控制台同时只显示 1 个）、控制台关闭不 discard、内容进程被杀只显示错误需手点重试、无内存告警/白屏/自动恢复；术语仍有“桌面版/完整桌面版/远程桌面工作台/控制台”混用。
5. **架构仍是三套模型并行**：AppModel（原 App/Ops/旧 Hermes/DSH Server 原生）、HermesWorkspaceModel（Hermes Gateway）、DSHInstanceStore+WebView；通知/深链/语音各有两套，短期功能可用，长期是“一改牵连多处”的主要来源。P0=0，P1=5，P2=15。

## 二、五大领域逐项结论

### 2.1 全双工通话（逐项）

| 检查项 | 结论 | 证据 | 判级/缺口 |
|---|---|---|---|
| 同时说和听 | **缺失** | `HermesAudioSupport.swift:22-108`（录音→停止→转写）；`:153-189`（单条 TTS 播放）；无 `AVAudioEngine`/流式采集；`HermesVoicePhase` 仅 idle/recording/transcribing/speaking/failed（`State/HermesAttachmentPolicy.swift:81-120`） | P1，R2-J-01 |
| 打断/插话 barge-in | **服务端有编排，App 不接** | `prototype/voice_rt.py:594-706`（interrupt/barge_in，能量门限）；App 无 `/api/voice/session/*/audio|interrupt` 调用（grep 0）；`HermesSpeechPlayer.stop()` 仅手动（`:183-189`） | P1，R2-J-01 |
| 回声消除 AEC | **无真实 AEC** | `docs/19-全双工语音实现.md:91-101`；`voice_rt.py:202-236` `DegradedEnergyGateAEC`：`server_side_aec=false`、`verified_acoustic_aec=false`；App 未开 `AVAudioSession` voice processing | P1，R2-J-01/02 |
| 静音/VAD | **App 无 VAD/静音控制**；服务端仅能量门限（`voice_rt.py:652-706`） | `HermesComposerView.swift:228-269` 只有 mic 开/停；无 mime/VAD 状态 UI | P2，R2-J-01/06 |
| 切后台/锁屏/来电/路由/网络切换 | **未处理** | `project.yml` 无 `UIBackgroundModes` audio；`HermesAudioSupport.swift:33-37,164-168` 两个类各自设置 AVAudioSession，无 interruption/route/network 监听；无来电/抢占恢复 | P2，R2-J-06 |
| 断线重连/会话恢复 | **未实现**；voice_rt 单进程内存态（`docs/19:156-165`），App 无 voice session | `docs/19:156-165`；`voice_rt.py:362-405`（内存 sessions） | P1，R2-J-02 |
| 麦克风权限拒绝 | **已处理**（显示错误，不伪造）；无设置引导 | `HermesAudioSupport.swift:25-31`；`HermesComposerView.swift:63-65` | 合格（局部） |
| 通话与文字会话衔接 | **未衔接**：转写只追加草稿，不进 Hermes 会话/历史；无通话记录 | `HermesComposerView.swift:287-293`（toggleDictation→appendDraft）；无 call/session 关联代码 | P2，R2-J-17 |
| 计时/挂断/转写落库 | **缺失**（无呼叫 UI/计时/挂断/落库；文本发送后才进会话） | `HermesConversationView` 只发消息/朗读；`HermesAudioSupport` 无 timer/hangup | P2，R2-J-17 |
| 真实后端/协议 | **双栈且都未闭环**：voice_rt 默认 ASR/TTS/LLM 均 None（`docs/19:104-114`）；`VoiceService.voiceLive*` `/api/audio/voice-live/*` 有方法无 UI（`VoiceService.swift:5-6,71-127`）；`server.py:1702-1705` 已挂 `/api/voice`（docs/19:3,163 仍称未挂载，文档过期）；HTTP 帧+轮询非 WS/WebRTC（`voice_rt.py:1240-1247`；`docs/19:156-165`） | P1，R2-J-02 |

**最小可行路径**：Phase 1（3–5 人日）用 `AVAudioEngine` + `setVoiceProcessingEnabled(true)` 做客户端 AEC/VAD，流式 PCM 到 `/api/voice/session/{id}/audio`，用 `/tts` 游标或新 WS 播 PCM；UI 加通话态（连接/计费? 计时/挂断/静音/打断）、后台音频模式+interruption/route 处理、转写写入会话；Phase 2（5–10 人日+后端）给 voice_rt 注入真实 ASR/TTS/LLM 适配器或接 `voice-live` WebSocket，补重连（session_id+last_seq）与 AEC 真机调参。风险：无真实设备/音频后端，回声阈值与丢包需真机迭代。

### 2.2 回复速度（全链路拆解）

| 阶段 | 现状 | 证据 | 瓶颈/可量化优化 | 预期收益 |
|---|---|---|---|---|
| 连接/鉴权 | AppModel `/api/me` 后并行 9 个 GET；Hermes Gateway 独立 `connect`；WS ticket 默认 | `AppModel.swift:214-231,368-398`；`HermesClient.swift:307-362` | `refreshAll` 末尾 `await refreshOpsCenter` 串行；启动还 `onChatAppear → loadSessions("hermes")` 旧 Hermes（重复请求） | 移除旧 Hermes 启动请求、把 Ops 延后/并行，首屏少 1–2 个串行往返 |
| 请求发出 | Hermes `send` 先乐观 append，再 `client.send`；但 `await refreshSession` 后才清 sending/return；旧 Chat/DSH 直接 `streamSSE` | `HermesWorkspaceModel.swift:950-968,994-1026`；`AppModel+Chat.swift:232-330` | 每次 send/stop/steer/redirect 额外 `refreshSession`（4 个 store 读取）；事件流已经推送状态 | 去掉/合并 await refresh，提交后 UI 立即恢复；每操作省一次往返；弱网收益明显 |
| 流式首 token | Hermes Gateway WS 事件流→`handle`→`scheduleRefresh(30ms)`→`refreshSession`；`HermesConversationView` LazyVStack/StreamingBubble | `HermesWorkspaceModel.swift:431-464,504-529`；`HermesConversationView.swift:60-100` | 每个事件 30ms debounce 后读 4 个 store；`message.complete` 再 refresh；`refreshSessions` 在 session.* 上全量刷新 | 增量更新 messageStore/只刷新当前 session；首 token 渲染延迟可从 30ms+4 读降到事件直写 |
| 视图渲染 | `messages.last?.text` onChange 滚到底；LazyVStack；流式增量追加 | `HermesConversationView.swift:145-153`；`HermesMessageViews` | 长会话 last?.text 变更触发 scrollTo 动画；Markdown 重解析整个气泡 | 节流 scroll、增量 markdown；目标 60fps，不阻塞主线程 |
| TTS 起播 | `HermesSpeechPlayer.speak` 等 `/api/audio/speak` 返回完整 data URL → base64 解码 → `AVAudioPlayer` 才起播；无自动朗读/缓存；生成期间 `isSpeaking=false` 不能取消 | `HermesAudioSupport.swift:153-180`；`VoiceService.swift:140-?`；无流式/缓存 | 必须等完整 TTS 生成+下载+解码；手动点朗读；重复朗读重复请求 | 语音起播=服务端 TTS 全时长+下载；改 streaming chunk + AVAudioPlayerNode，缓存按 text hash；自动朗读开关；目标局域网首包 <500ms、可中断 |
| 转写/听写 | 录音停止后读整个 m4a 文件→Data→base64 data URL→POST transcribe | `HermesAudioSupport.swift:38-47,66-108`；`VoiceService.swift:36-60` | 文件+base64 内存/体积 33% 膨胀；无法边说边出字 | 流式 PCM/分段上传；目标 2s 内出首字；减少内存峰值 |
| 轮询/定时器 | TTS 0.25s Timer 判停；expiry 1s；任务刷新 800ms debounce；refreshSession 30ms debounce | `HermesAudioSupport.swift:195-205`；`HermesWorkspaceModel.swift:445-460,523-529`；`AppModel.swift:582-593` | 0.25s 唤醒仅用于 `isPlaying` 判断（AVAudioPlayerDelegate 可替代）；1s expiry 轮询每次 `expireInteractions` | 用 delegate/异步状态，降低 CPU/唤醒；不改变功能 |
| DSH WebView 加载 | 首次打开控制台才创建 WKWebView→`startIfNeeded` 加载 `/?frontend=stock` 整页；无预加载；`didFinish` 每次再 fetch capabilities/instance | `DSHWebSession.swift:437-461,933-949`；`DSHWebSession.swift:1165-1183`（DSHWebSessionPool）；`DSHConsoleView.swift:75-77,100-109` | 冷启动等待远程桌面首屏+2 元数据请求；切回实例仅池命中；无缓存预取 | DSH Hub 可见时预热当前实例；元数据缓存 60s；目标重复打开 <1s、冷启动先出壳/loading |

**正面确认**：AppModel `refreshAll` 已并行 9 个请求（`:368-378`）；Hermes 使用 Gateway 事件流而非轮询文本（`HermesClient`/`HermesWorkspaceModel.startTasks`）；无主线程同步磁盘 IO（音频文件读取在 async 路径、TTS data URL 解码在主 actor 但为异步返回后；大 payload 仍有卡顿风险）。

### 2.3 全局毛玻璃（第二轮逐处）

全项目搜索：`.regularMaterial` **2**、`.ultraThinMaterial` 0、`.thinMaterial` 0、`.thickMaterial` 0、`.bar` 0、`.blur(radius:)` 0、`UIVisualEffectView` 0、`.background(.clear)` 0、自定义渐变 **0**（`grep` 见命令输出；`LinearGradient/RadialGradient` 0）。

| 文件:行号 | 用途 | 当前参数 | 判定 | 改法 |
|---|---|---|---|---|
| `HermesComposerView.swift:166-174` | Hermes 会话底栏（真实 `safeAreaInset` 穿栏） | `.regularMaterial` + 顶部 0.5pt `HermesPalette.separator.opacity(0.6)` + `HermesPalette.background.opacity(0.30)`；tint 位于 material **之下** | **基本合格，P2 新发现**：tint 顺序可能被 material 覆盖，需真机确认 30% 染色是否生效 | `ZStack { Rectangle().fill(.regularMaterial); HermesPalette.background.opacity(0.30) }`，其余保留；浅/深色/亮内容对比真机验 |
| `HermesNotificationCenter.swift:238-241` | 顶部 in-app 通知横幅（浮层） | `.regularMaterial` + radius16 + 1pt warning 0.35 + shadow black 0.12/radius18/y6；overlay padding 12/4 | **合格（静态）** | 真机确认顶部安全区、深/浅色、与下方卡片边界 |
| 其余输入栏（`ChatView.swift:457,775`、`CodexView.swift:208`、`DSHViews.swift:239`） | 无穿栏 sibling 输入栏 | 纯色 `Color.nexusBackground`，已移除 blur | **合格** | 保持；不要为了“统一”再加回装饰性材质 |
| `DSHConsoleView.swift:61-70` | 后台隐私遮罩 | 实色 `Color.nexusBackground` 全屏 + 锁图标 | **合格（静态）** | 真机 App Switcher 快照确认不可读 |
| `DSHConsoleView.swift:188-191,218-221` | DSH 两条顶栏 | 实色 `Color.nexusBackground` + 0.5pt `p.border` | **合格（静态）** | 无穿栏；两条顶栏重复实现见 J-13 |
| `CodexView.swift:120`、`HermesAttachmentViews.swift:28`、`HermesMarkdownText.swift:153,201`、`DesignSystem.swift:353`、`DSHConsoleView.swift:241,451,533,1007` | 自定义半透明底/染色（非 blur） | `nexusSurface.opacity(0.6)`、`groupedFill.opacity(0.5-0.6)`、`accent.opacity(0.10-0.14)` 等 | **合格/低风险**：叠在平背景/文字底，不是毛玻璃；Codex 0.6 透出背景略有色差 | 统一为实色/语义 token，避免以后叠在图片/复杂底上低对比（P2 打磨） |
| `DSHQRScanner.swift:36` | 扫码关闭按钮底 | 黑 0.55 圆 + 白图标，压在相机预览 | **合格（静态）** | 真机亮/暗相机预览验对比 |
| 系统导航/标签栏 | 系统 `.bar` material | 系统提供；App 未自定义 | **合格** | 保持 |

- **叠层规则**：全 App 静态无 >2 层玻璃；同屏最多 composer + 通知横幅（2 层）；无玻璃盖玻璃；无 cell blur；无 `blur(radius >30)`；性能红线静态通过。DSH 顶栏/隐私遮罩为实色不参与玻璃叠层。
- **未验证**：浅/深色、横屏、键盘、长内容穿栏、弹窗/转场、App Switcher、帧率仍需真机/截图（0 项真机）。

### 2.4 DSH（入口/生命周期/边界/状态/术语）

| 检查项 | 结论 | 证据 | 判级 |
|---|---|---|---|
| 入口唯一性 | 一级入口唯一：DSH Tab（iOS 5 Tab 第 4 项）；原生/远程都在 `DSHHubView` 内；Chat 引擎已移除 DSH（仅保留枚举兼容 fallback） | `RootView.swift:63-80`；`DSHHubView.swift:28-57`；`ChatView.swift:34-36,111-113`；`Models.swift:112-118` | 合格（静态）；管理入口重复见 R2-J-13 |
| 管理入口重复 | DSH 实例可从 Hub 卡片、Settings「DSH 实例与配对」、Devices「DSH 工作台实例」、控制台顶栏菜单/ellipsis 四处进入管理/添加 | `DSHHubView.swift:51-57`；`SettingsView.swift:99-105`；`DevicesView.swift:35-79`；`DSHConsoleView.swift:143-144,179` | P2，R2-J-13 |
| WebView 内存/预加载 | 池最多 3 个 warm session，但控制台只显示 1 个；关闭控制台不 discard；无预加载；无内存告警 | `DSHWebSession.swift:1165,1203-1210`；`DSHConsoleView.swift:75-77,100-109`；无 `onDisappear`/`didReceiveMemoryWarning` | P1，R2-J-04 |
| 进程被杀/白屏恢复 | `webViewWebContentProcessDidTerminate` 只设置 `loadIssue` + offline，需用户手动点重试；无自动 reload/状态恢复；无白屏/超时检测 | `DSHWebSession.swift:960-964`；`DSHConsoleView.swift:330-390`（overlay） | P1，R2-J-04 |
| 登录态/配对状态 | 每实例 `WKWebsiteDataStore(forIdentifier:)` + Keychain pairing；`didFinish` 对任何非 `/mobile-access/` URL 直接 `markPaired`；无 HTTP 401/登录页/空白检测 | `DSHWebSession.swift:393-399,933-949`；`DSHInstanceStore.swift:142-165` | P2，R2-J-14 |
| 数据隔离 | 每实例独立 Query storeID；删除实例清 WebsiteData；清除本机连接清全部 | `DSHWebSession.swift:393-399`；`DSHInstanceStore.swift:291-321` | 合格（静态） |
| 控制台内存/草稿 | 进程被杀提示“草稿可能丢失”；无挂起恢复/草稿保存；`DSHConsoleView` 关闭后池仍持有 warm WebView | `DSHWebSession.swift:960-964`；`DSHWebSession.swift:1165-1210` | P2，R2-J-04/14 |
| 与对话/设置边界 | DSH 原生 Server/Mac 在 DSH Tab 内；对话默认 Hermes；Settings/Devices 提供次级入口；`ChatEngine` 仍留 `.dsh/.dshmac` 死分支且 fallback 显示 Hermes | `ChatView.swift:34-36,84-95`；`Models.swift:138-171` | P2，R2-J-13/18 |
| 术语混用 | Hub/Help/Devices 用「远程桌面工作台」，控制台顶部/空态/加载/卡片仍用「DSH 桌面版」「完整桌面版 DSH」「DSH 桌面版控制台」 | `DSHHubView.swift:51`；`DSHConsoleView.swift:207,243,344,1009,1028`（目标称「远程桌面工作台」见 `:251`）；`AppGuideView.swift:184` | P2，R2-J-12 |
| 配对/连接状态 | 有 connecting/online/offline/idle；配对深链先 preflight；失败进管理页；无自动重连/health 探测 | `DSHInstanceStore.swift:375-392`；`DSHWebSession.swift:525,933-964` | 部分；R2-J-04 |

### 2.5 全局架构（数据流/状态归属/单一事实源/可维护性）

```
RootView (selectedTab 持久化)
 ├─ 简报 DotView ── AppModel (Nexus REST/SSE: agents/devices/notifications/dot/ops)
 ├─ 对话 ChatRootView ── ChatEngine
 │    ├─ hermes → HermesWorkspaceView ── HermesWorkspaceModel.shared ── HermesClient (WS/SSE/REST)
 │    ├─ provider/Codex → AppModel+Providers / Codex
 │    └─ dsh/dshmac (legacy enum, fallback) → HermesWorkspaceView (死分支)
 ├─ 任务 TasksView ── AppModel.tasksV2
 ├─ DSH DSHHubView ── DSHInstanceStore ── DSHWebSessionPool(3) ── WKWebView ── 远程 stock 前端
 │                    └─ 本机 DSH/Mac → AppModel+Chat DSНViews（旧 /api/agents/dsh*）
 └─ 资源 ResourceHubView ── Projects/Devices ── AppModel.projectsV2/devices
全局设置 SettingsView ── HermesSettingsView(HermesWorkspaceModel.shared)/DSHInstanceListView/Help
深链：NexusApp(Hermes sheet) + RootView(DSH) + AppModel.parseNexusDeepLink + HermesDeepLinkRouter + DSHInstanceStore.handleDeepLink
通知：AppModel.notifications/unread + 全局铃铛(OpsCenter)  ∥  HermesNotificationCenter + Hermes 铃铛/通知中心
语音：HermesAudioSupport(transcribe/speak) ∥ HermesVoiceService.voiceLive*(unused) ∥ prototype/voice_rt /api/voice*(unused by App)
```

| 架构问题 | 证据 | 严重度/建议 |
|---|---|---|
| **Hermes 双数据流/重复启动**：AppModel 启动 `onChatAppear → selectEngine(.hermes) → loadSessions("hermes")` 老 `/api/agents/hermes` 接口；实际 Chat 显示 `HermesWorkspaceView` 的 Gateway 模型；两套会话/状态/在线状态 | `AppModel.swift:214-231`；`AppModel+Chat.swift:9-12,29-30`；`ChatView.swift:31`；`HermesWorkspaceView.swift:50-52`；`HermesWorkspaceModel.shared` | P1，R2-J-05：移除旧 Hermes API 启动加载/只保留 legacy flag 路径；Hermes 作为唯一事实源；Dot/ops 的 Hermes 状态从新模型投影或标明来源 |
| **通知双源、双铃铛**：全局铃铛（OpsCenter/AppModel.notifications）与 Hermes 铃铛（HermesNotificationCenter）并存；`HermesSessionsView` 有独立 bell；Hermes 内可能同时见系统工具栏铃铛与 header 铃铛 | `RootView.swift:231-260`；`HermesSessionsView.swift:155`；`AppModel.swift` unread/notifications；`HermesNotificationCenter.swift` | P2，R2-J-15：抽统一 NotificationCenter/路由，Hermes 内只保留一个入口；系统本地通知共用 |
| **语音三套栈**：见 2.1；App 只接 transcribe/speak，`voice-live`/`voice_rt` 未接 | `VoiceService.swift:5-6,71-127`；`prototype/server.py:1702-1705`；`docs/19:156-165` | P1，R2-J-01/02：先定一个协议（voice_rt WS 或 voice-live），删除/标记另一个为实验 |
| **深链/导航分散**：NexusApp 管 Hermes sheet；RootView 管 DSH；AppModel 管 nexus://；HermesDeepLinkRouter 管 nexus-hermes；DSHInstanceStore 管 dsh；Hermes 深链仍 sheet 非 Tab | `NexusApp.swift:15-22`；`RootView.swift:40-47`；`AppModel.swift:640-646`；`State/HermesDeepLinkRouter.swift`；`DSHInstanceStore.swift:375-392` | P2，R2-J-16：单一 DeepLinkCoordinator（统一 URL→route→tab/sheet） |
| **启动编排**：`bootstrap` 先 `refreshAll`（9 GET+ops），再 `onChatAppear`（旧 Hermes 请求），Hermes workspace 再独立 configure；DSH 无预热 | `AppModel.swift:214-231,368-398`；`AppModel+Chat.swift:9-31`；`HermesWorkspaceView.swift:50-52` | P2，R2-J-05/07：非关键数据延后/并行；移除旧 Hermes；DSH 预热 |
| **状态/错误归属碎片化**：`bootstrapOffline`（Nexus）、`HermesConnectionBanner`（Hermes）、`DSHLoadIssue`（DSH）、`AppModel.opsError`/`devicesError`、`HermesNotificationCenter.permissionError` 各自为政；无全局连接协调 | `AppModel.swift:214-239`；`HermesWorkspaceModel.swift:484-501`；`DSHWebSession.swift:960-970`；`DSHConsoleView.swift:35-40`；`HermesNotificationCenter` | P2，R2-J-17：共享 ConnectivityCoordinator/Environment 统一“离线/重连/401/降级”用户提示 |
| **代码规模/重复实现**：AppModel 704 行、HermesWorkspaceModel 1128、DSHWebSession 1212、DSHConsole 1042；仍保留旧 `HermesChatView`、`ModelChatView`、`DSHViews` 原生页、`DSHLegacyStyle` shim、两套设计 token、两套语音、两套通知 | `wc -l` 输出；`ChatView.swift:603+`（HermesChatView）；`ChatView.swift:205+`（ModelChatView）；`DSHViews.swift`；`DSHLegacyStyle.swift`；`DesignSystem.swift`/`HermesTheme.swift` | P2，R2-J-18：设 deprecation/删除时间表；DSH 新页直接用 `Nexus*` token，删除 Palette/NexusBackground shim；拆 AppModel extension |

## 三、统一问题表（R2-J-xx）

| 编号 | 模块 | 现象 | 严重度 | 证据（文件:行号/输出） | 改法 | 验收标准 | 状态 |
|---|---|---|---|---|---|---|---|
| R2-J-01 | 全双工通话 / App UI | 无全双工：不能同时说听、无客户端 VAD/barge-in/AEC、无通话态/计时/挂断；只有录音转写+单条朗读 | **P1** | `HermesAudioSupport.swift:22-108,143-189`；`HermesAttachmentPolicy.swift:81-120`；`HermesComposerView.swift:240-269`；`HermesConversationView.swift:218-230`；无 `/api/voice/*` UI 调用 | 引入 `AVAudioEngine`+voice processing IO（客户端 AEC/VAD），通话状态机、通话 UI、PCM 流到 voice session、打断/静音/挂断/计时、转写落库；或先明确“半双工语音”并隐藏通话预期 | 真机 2 人对话可同时说/听，3s 内 barge-in 打断 TTS，暂停/挂断/锁屏/来电/路由切换不炸；无自触发打断 | 待修 |
| R2-J-02 | 全双工 / 协议与后端 | App 的 transcribe/speak、未使用的 `voice-live*`、服务端 `/api/voice` voice_rt 三套；voice_rt 默认 ASR/TTS/LLM 全 None；HTTP 帧+轮询非实时；docs/19 声称未挂载但 server.py 已挂载 | **P1** | `VoiceService.swift:5-6,71-127`；`prototype/server.py:1702-1705`；`prototype/voice_rt.py:389-411,202-236,1240-1247`；`docs/19:3,104-114,156-165` | 定一个主协议（建议 voice_rt + WS/WebRTC 或 voice-live WS）；注入真实 ASR/TTS/LLM 适配器；补 session 恢复/重连；删除另一个或标 experimental；同步 docs/19 | 真机完整一轮语音→回复→TTS；断网恢复后可按 session_id+last_seq 续；AEC 能力接口返回真实值而非仅 degraded 时再宣称 | 待修 |
| R2-J-03 | 回复速度 / TTS | TTS 等完整 data URL 下载+base64 解码后 AVAudioPlayer 才起播；无流式/缓存/自动朗读；生成期间不能取消 | **P1** | `HermesAudioSupport.swift:153-180`；`HermesConversationView.swift:218-229`；`VoiceService.swift:140+`（speak 返回 data URL） | `/api/audio/speak` 或 WS 流式 PCM chunk→AVAudioPlayerNode 边收边播；按 text hash 缓存；自动朗读开关；取消请求 | 局域网 TTS 首包 <500ms（静态测量），可中途 stop 并释放 session；重复朗读命中缓存 | 待修 |
| R2-J-04 | DSH / WebView 生命周期 | 池保留 3 个桌面 WebView 但仅显示 1 个；关闭控制台不 discard；进程被杀只错误+手动重试；无预加载/内存告警/白屏检测 | **P1** | `DSHWebSession.swift:960-964,1165,1203-1210`；`DSHConsoleView.swift:75-77,100-109`（无 onDisappear/discard）；`DSHWebSession.swift:437-461` | 控制台关闭 discard 或 maxWarm=1；`webViewWebContentProcessDidTerminate` 自动 reload 1 次并保留 error 提示；内存告警释放非活跃；DSH Hub 预热活跃实例；检测空白/超时 | 真机切实例/后台/低内存不 jetsam；进程被杀自动恢复或明确一键重载；内存峰值下降（3→1 WebView） | 待修 |
| R2-J-05 | 架构 / Hermes 单一事实源 | 启动 `onChatAppear→selectEngine(.hermes)→loadSessions("hermes")` 走旧 `/api/agents/hermes`；实际显示 `HermesWorkspaceModel.shared` Gateway；Dot/全局 agent 状态仍来自旧模型，双状态/重复请求 | **P1** | `AppModel.swift:214-231`；`AppModel+Chat.swift:9-12,29-30`；`ChatView.swift:31`；`HermesWorkspaceView.swift:50-52`；`HermesWorkspaceModel.shared` | 移除/legacy flag 隔离旧 Hermes `loadSessions`；Hermes workspace 只保留新版；Dot/ops 的 Hermes 状态从 HermesWorkspaceModel 投影（或明确标注来源）；启动不拉旧 Hermes | 启动网络 trace 不再出现 `/api/agents/hermes/sessions`（非 legacy）；Dot 与 Hermes 页在线状态一致；首屏少 1 次串行加载 | 待修 |
| R2-J-06 | 全双工/语音会话 | 录音/TTS 分别设置 AVAudioSession（playAndRecord/playback），无 interruption/route/network/来电处理；无 UIBackgroundModes audio；无静音/焦点协调 | **P2** | `HermesAudioSupport.swift:33-37,164-168`；`project.yml` 无 UIBackgroundModes；无 `AVAudioSession.interruptionNotification`/routeChange 监听 | 单一 AudioSessionCoordinator；加 audio background mode（若产品需要锁屏通话）、interruption/route 回调、录音前停 TTS、TTS 前停录音；静音按钮 | 真机来电/拔耳机/切后台/锁屏按预期暂停/恢复/停止，无同时录音+播放冲突 | 待修 |
| R2-J-07 | 回复速度 / 请求 | 每次 send/stop/steer/redirect 后 await `refreshSession`；`refreshAll` 末尾串行 `refreshOpsCenter`；旧 Hermes 启动 load | **P2** | `HermesWorkspaceModel.swift:963,966,977,988,1002,1016,1026,1048`；`AppModel.swift:368-398`；`AppModel+Chat.swift:9-31` | 事件流已推送状态时去掉 await refresh（或仅失败刷新）；ops 延后/并行；去掉旧 Hermes load；用乐观更新 | 发送后 sending 立即释放；网络 trace 每操作少 1 GET；首屏关键路径少 1–2 串行请求 | 待修 |
| R2-J-08 | 回复速度 / DSH 冷启动 | 控制台首次打开才新建 WKWebView 并加载完整桌面 stock；无预加载；`didFinish` 每次 fetch capabilities+instance | **P2** | `DSHWebSession.swift:437-461,933-949`；`DSHWebSessionPool` `:1165-1183`；`DSHConsoleView.swift:75-77,100-109` | DSH Tab 可见时预热活跃实例；元数据缓存 60s/首屏后刷新；打开时先显示原生壳+loading，不阻塞 | 二次打开 <1s 显示；首次打开 loading 立即可见；不重复 metadata 请求 | 待修 |
| R2-J-09 | 回复速度 / 轮询 | TTS 0.25s Timer 判停；expiry 1s；事件刷新 800ms debounce；session refresh 30ms debounce；DSH 无 | **P2** | `HermesAudioSupport.swift:195-205`；`HermesWorkspaceModel.swift:445-460,523-529`；`AppModel.swift:582-593` | AVAudioPlayerDelegate 替代 Timer；expiry 用客户端定时/服务端事件；事件直写当前 session，减少 30ms debounce 重读 | 无播放时 0 Timer 唤醒；流式首字渲染延迟 ≤1 个事件循环；CPU 采样下降 | 待修 |
| R2-J-10 | 毛玻璃 / Hermes composer | 30% tint 写在 `.regularMaterial` 之前，material 可能覆盖 tint，预期“玻璃+染色”未验证 | **P2** | `HermesComposerView.swift:166-174` | ZStack 顺序改 material 在下、tint 在上；真机浅/深色/亮内容对比验证 | 真机浅/深色截图可见均匀 30% 底色；最高亮内容上文字 ≥4.5:1；无奶油糊 | 待修 |
| R2-J-11 | 毛玻璃/半透明非材质底 | Codex legend `nexusSurface.opacity(0.6)`、Markdown header `groupedFill.opacity(0.5)`、附件/胶囊 0.6、DSH accent 底 0.10–0.14 等非材质半透明仍多套 | **P2** | `CodexView.swift:120`；`HermesMarkdownText.swift:153,201`；`HermesAttachmentViews.swift:28`；`DesignSystem.swift:353`；`DSHConsoleView.swift:241,451,533,1007` | 非玻璃用途统一为实色/语义 token；需要玻璃才用 `.regularMaterial`；建立 token 清单 | grep 非材质 opacity 底仅保留状态 tint（0.10–0.14），条/卡片底实色；浅/深色无脏色 | 待修 |
| R2-J-12 | DSH / 术语 | 远程桌面同一对象 4 个名字：远程桌面工作台/DSH 桌面版/完整桌面版 DSH/DSH 桌面版控制台 | **P2** | `DSHHubView.swift:51`；`DSHConsoleView.swift:207,243,344,1009,1028`（目标称「远程桌面工作台」见 `:251`）；`AppGuideView.swift:184`；`DevicesView.swift:78` | 统一主术语「远程桌面工作台」，短标签「远程桌面」；同步 Hub/Help/Console/Devices/catalog | grep 无「DSH 桌面版/完整桌面版 DSH/控制台」旧称；首次用户能对应 3 个入口 | 待修 |
| R2-J-13 | DSH / 入口边界 | DSH 实例管理/添加在 Hub、Settings、Devices、Console 顶栏菜单/ellipsis 四处重复；`ChatEngine` 仍存 `.dsh/.dshmac` 死分支 | **P2** | `DSHHubView.swift:51-57`；`SettingsView.swift:99-105`；`DevicesView.swift:35-79`；`DSHConsoleView.swift:143-144,179`；`ChatView.swift:34-36`；`Models.swift:138-171` | 抽出唯一 `DSHInstanceManagerView`，Hub/Settings/Devices 都导航到它；Console 只保留关闭+当前实例切换；删除/隔离 legacy ChatEngine DSH 分支 | 管理功能只维护一处；所有入口打开同一管理页；ChatEngine 不再含 DSH 可达路径 | 待修 |
| R2-J-14 | DSH / 登录态与白屏 | `didFinish` 对任意非 `/mobile-access/` URL 直接 markPaired；无 HTTP 401/登录页/空白检测；页面进程被杀丢失草稿；无自动恢复 | **P2** | `DSHWebSession.swift:933-949,960-964`；`DSHConsoleView.swift:330-390` | 仅在确认已认证的 stock/首页且 HTTP 200 后 markPaired；检测白屏/401/登录重定向给明确提示；进程崩溃自动 reload 1 次并保留草稿/恢复入口 | 401/过期配对不会显示“已配对”；进程崩溃后 3s 内自动恢复或一键重试；不丢草稿提示 | 待修 |
| R2-J-15 | 架构 / 通知双源 | AppModel 全局 Ops 通知/铃铛与 HermesNotificationCenter 应用内通知/铃铛并存；Hermes 内可同时见系统工具栏铃铛与 header 铃铛 | **P2** | `RootView.swift:231-260`；`HermesSessionsView.swift:155`；`AppModel.swift` notifications/unread；`HermesNotificationCenter.swift` | 统一 NotificationCoordinator：一个铃铛入口（Hermes 页复用 Hermes 通知中心），全局只保留未读汇总；本地通知共用；去掉重复 badge | Hermes 页只一个铃铛/未读数；通知互不丢失/重复；设置中心状态一致 | 待修 |
| R2-J-16 | 架构 / 深链导航 | `nexus-hermes` 由 NexusApp sheet 打开，DSH 由 RootView 消费，`nexus://` 由 AppModel 解析，Hermes/DSH 各有 router/store；Hermes 深链仍 sheet 非 Tab，行为与正常入口不一致 | **P2** | `NexusApp.swift:15-22`；`RootView.swift:40-47`；`AppModel.swift:640-646`；`HermesDeepLinkRouter.swift`；`DSHInstanceStore.swift:375-392` | 单一 DeepLinkCoordinator：统一解析→选 Tab/打开会话/fallback sheet；AppModel 持有；DSH preflight 统一；测试冷/热/三种 scheme | 三 scheme 冷/热行为一致；Hermes 深链优先切对话+Hermes；DSH 深链直达并 preflight；无重复处理 | 待修 |
| R2-J-17 | 架构 / 错误状态 | 离线/重连/401/降级由 AppModel、HermesWorkspaceModel、DSHWebSession、NotificationCenter 各自维护；无统一连接协调器 | **P2** | `AppModel.swift:214-239`；`HermesWorkspaceModel.swift:484-501`；`DSHWebSession.swift:960-970`；`HermesNotificationCenter.swift`（permissionError） | 共享 ConnectivityCoordinator/Environment：统一网络/服务/认证/降级状态，各模块订阅；全局 banner 只反映最严重状态 | 断网/恢复只出现一个主状态；三块状态一致；无重复网络探测 | 待修 |
| R2-J-18 | 架构 / 可维护性 | 单文件过大、旧实现/旧 token 残留：AppModel 704、HermesWorkspaceModel 1128、DSHWebSession 1212、DSHConsole 1042 行；HermesChatView/ModelChatView/DSHViews/DSHLegacyStyle 三套 UI 并存 | **P2** | `wc -l` 输出（见上）；`ChatView.swift:603+`；`ChatView.swift:205+`；`DSHViews.swift`；`DSHLegacyStyle.swift`；`DesignSystem.swift`/`HermesTheme.swift` | 拆 AppModel extension/协调器；为旧 Hermes/DSH 原生设置 deprecation 与删除窗口；DSH 新页面直接 `Nexus*` token，删除 Palette/NexusBackground shim；统一设计 token 单一来源 | 关键文件 <600 行；旧 UI 仅在明确 legacy flag 下编译；DSH 无 Palette shim；新增页面不复制两套 token | 待修 |
| R2-J-19 | 视觉 / DSH 字体与间距 | DSH 仍直接用系统 `.caption2`（11pt）与旧 20/10/7/3 间距、Palette shim；与 0.8.1 全局 caption2=12pt/8pt 网格不一致 | **P2** | `DSHConsoleView.swift:345,463,529,542,704,794,798`（`.caption2`）；`:235,248,250,257,1008`（16/20/10/7/3）；`DSHLegacyStyle.swift` | DSH 改用 `NexusFont.caption2`/`NexusSpace`；间距统一 8/12/16/24；删除 shim | grep DSH 无 `.caption2` 原始字体；间距仅 8pt 体系；浅/深色真机复核 | 待修 |
| R2-J-20 | 测试 / 验证 | 0 项真机；无全双工/流式 TTS/DSH 进程被杀/内存/深链冷热/通知双源自动化；voice_rt 仅 6 项替身测试；构建日志路径 `nexus-ci-run-51729808772.log` 缺失 | **P2** | 本报告证据边界；`docs/19-全双工语音实现.md:114-135,156-165`；`artifact/toolchain.txt` 179/7；无真机记录 | 建立 4 条真机用例（通话/打断/AEC、TTS 首包、DSH 低内存/进程杀、深链三 scheme）+ 自动化 fake voice-live/voice_rt 流测试；构建日志随 artifact 落盘 | 每条验收有截图/录屏/日志；CI 保留 build.log；voice 流式测试可在 Linux/macOS 跑 | 待修 |

**统计：P0=0；P1=5（R2-J-01..05）；P2=15（R2-J-06..20）；合计 20。全部状态=待修。**

## 四、第一轮 48 条状态回填（乔布斯 J-01..J-13；引用 verify-jobs.md 与当前代码）

| J | 原问题 | 第一轮复验 | 当前 `6814539` 状态 | 当前证据/变化 |
|---|---|---|---|---|
| J-01 | 6 Tab/DSH 入口 | 已验证（静态） | **已验证** | `RootView.swift:63-80` 5 Tab；`Models.swift:112-118`；NexusSelfTest 193/193（含 primaryTabs/appBuild） |
| J-02 | 列表/背景三套 | 已验证（静态） | **已验证** | `HermesSettingsView.swift:141-143`、`HermesNotificationCenter.swift:392-394`、`DSHConsoleView.swift:722-724,954-956`、`DSHLegacyStyle.swift:33-36` |
| J-03 | 输入栏玻璃分裂 | 运行态待真机（静态达标） | **运行态待真机** | 仅 `HermesComposerView.swift:166-174` `.regularMaterial`；其余 composer 纯色；tint 顺序新问题 R2-J-10 |
| J-04 | 三级文字对比 | 已验证 | **已验证** | `DesignSystem.swift:62`、`HermesTheme.swift:21` 均 #6C6C70/#98989F |
| J-05 | DSH 隐私遮罩透出 | 运行态待真机 | **运行态待真机** | `DSHConsoleView.swift:61-70` 实色；真机 App Switcher 待验 |
| J-06 | DSH 旧 Palette/teal/圆角 | 部分修复 | **部分修复** | accent 已蓝/去渐变/卡片 16/12（`DSHLegacyStyle.swift:16,33-43`）；shim 与 20/10/7/3 间距/16 vs 12 padding 残留（R2-J-19） |
| J-07 | DSH CTA 对比 | 已验证 | **已验证** | `DSHLegacyStyle.swift:16` 蓝 accent；黑字 5.23/5.76:1（`DSHConsoleView.swift:264-274`） |
| J-08 | 通知横幅参数 | 运行态待真机 | **运行态待真机** | `HermesNotificationCenter.swift:238-241` regularMaterial/16/18/6；真机待验 |
| J-09 | DSH 44pt/图标 | 部分修复 | **部分修复** | 44×44 与 Mac/桌面图标已改；主顶栏关闭仍 `.subheadline.weight(.semibold)`（`DSHConsoleView.swift:127-128`） |
| J-10 | 空态/错误态共享 | 部分修复 | **部分修复** | `EmptyStateView` 已自绘统一；DSH Add `saveError` 仍红字 caption（`DSHConsoleView.swift:716-719`）、空态 hero 独立（`:227-284`） |
| J-11 | 回到底部按钮边界 | 运行态待真机 | **运行态待真机** | `HermesConversationView.swift:166-171` 描边+阴影；真机白气泡待验 |
| J-12 | caption2 12pt | 已验证 | **已验证** | `DesignSystem.swift:144`、`HermesTheme.swift:92` = 12pt；但 DSH 原始 `.caption2` 残留（R2-J-19） |
| J-13 | DSH 顶栏 | 部分修复 | **部分修复** | 实色+0.5pt 线已改（`:188-191,218-221`）；两条顶栏仍重复（`:117-193,195-223`） |

- 第一轮 **N-01..N-48** 的当前状态：以 `docs/audit/2026-12-25-三师会审/VERIFICATION.md`、`FIX-REPORT.md` 为准；0.8.1(15) 已补 A13（DevicesView DSH 分区/错误 banner，`DevicesView.swift:35-79`）与 V-NEW-01（Hermes 10 keys + 检查器模块 key 校验）等；未修 P2 见上表 R2-J-06..20 与 FIX-REPORT。
- J 表结论：**已验证 5（J-01/02/04/07/12）；部分 4（J-06/09/10/13）；未通过 0；运行态待真机 4（J-03/05/08/11）**；与 `verify-jobs.md` 一致，无新增视觉回归（tint 顺序为原已登记 P2）。

## 五、技能清单打勾结果

### 00 总则
- [x] 完整重读 00/01（见开头）；[x] 每条带文件:行号/构建证据；[x] 统一问题表（R2-J 编号 + 严重度 + 改法 + 验收 + 状态）；[x] 只读未改工作树（`git status` 空）；[x] 设备/状态矩阵（见 §六，全部真机待验）；[ ] 真机/截图（未执行，已如实标注）。

### 01 乔布斯·视觉与毛玻璃
- [x] 1 材质清单：全项目搜索 `.regularMaterial` 2、`.ultraThin/.thin/.thick/.bar/blur(radius)/UIVisualEffectView/.background(.clear)` 0、自定义渐变 0；逐处表见 §2.3 + §2.3 自定义半透明清单。
- [x] 2 叠层规则（静态）：无 >2 层玻璃；无玻璃盖玻璃；浮层/通知横幅有 1pt 描边+阴影；真实穿栏仅 Hermes composer `.regularMaterial`+0.5pt 线+tint（tint 顺序待真机/改法 R2-J-10）；DSH 顶栏无穿栏、实色合法。
- [x] 3 参数合格线（静态）：通知横幅 radius16/shadow 0.12/18/6/regularMaterial；composer regularMaterial+0.5pt；无黑 30–45%+ultraThin 双叠；文字在玻璃上用 palette 主/次/三级（三级已提升对比）；R2-J-10 待真机；DSH 实色顶栏属刻意无穿栏。
- [ ] 4 状态回归：**未验证**（0 真机/截图）；浅/深色、横屏、键盘、长滚动、弹窗、转场、App Switcher、帧率均列待验；静态风险见 R2-J-03/06/10/19。
- [x] 5 性能红线（静态）：无同屏 >2 玻璃；无 blur(radius)；无 cell blur；无 UIVisualEffectView；仅 2 处 regularMaterial；Timer 0.25s 属 CPU 打磨（R2-J-09）非 blur 红线。
- 其余维度：
  - 字号层级：**基本合格/部分不合格**：主 App/Hermes ≤4 级、正文 ≥15pt、辅文 ≥12（`caption2=12`）；DSH 原始 `.caption2` 11pt 残留（R2-J-19）。
  - 8pt 网格/卡片内边距：**部分不合格**：DSH 20/10/7/3、padding 16 vs 12（R2-J-19）；原 App/Hermes 使用 Nexus/Hermes space 基本合格。
  - 分割线：**合格（静态）**：系统列表分隔线；DSH 顶栏 0.5pt/卡片 1pt 为刻意层级。
  - SF Symbols：**部分合格**：主 App/Hermes 统一；DSH 顶栏关闭仍 semibold（J-09/R2-J-12 附近），其余 body/caption。
  - 颜色：**合格（静态）**：App/Hermes/DSH 主强调均 #007AFF/#0A84FF；语义色仅状态；DSH 图标 teal 为 agent 标识；三级文字对比提升。
  - 空态/错误态：**部分合格**：原 App/Hermes 统一自绘；DSH 添加页 `saveError` 仍红字 caption、空态 hero 独立（J-10）。
  - 融合观感：**合格（主要结构）/部分打磨**：5 Tab、DSH 基线与列表已统一；残留 DSH shim/间距/术语（R2-J-12/19）与双通知（R2-J-15）是打磨项。

## 六、设备/状态矩阵（静态完成度）

| 维度 | 覆盖情况 |
|---|---|
| 浅色/深色 | 静态 token/对比计算；无截图；tint 顺序/DSH 11pt 待真机 |
| 横屏/SE/Pro Max | 静态 Info iOS17/横屏+DSH 横屏提示；无设备实测 |
| 首次启动/空态 | 静态：AppModel bootstrap、Onboarding/OfflineBoot；无截图 |
| 有数据/加载/出错/断网/未配对/已配对 | 静态路径（R2-J-04/05/14/17）；无运行证据 |
| 键盘/滚动/下拉刷新/弹窗/返回/后台 | 静态：composer/DSH privacy/launch；全部真机待验（R2-J-06/10） |
| 全双工/语音/DSH 配对/通知/Live Activity | 全部运行态未验（R2-J-01..03/20） |

## 七、Top P0/P1 与建议

**P0：无。** **Top 3 必须修（均 P1）**：
1. **全双工通话（R2-J-01/02）**：先定并打通一个语音协议（推荐 `AVAudioEngine` + 客户端 voice-processing AEC/VAD ↔ `/api/voice` WS 或 `voice-live` WS），补真实 ASR/TTS/LLM 适配与 barge-in/打断/静音/挂断/计时/落库；不再保留三套并行语音栈。验收：真机同时说听、3s 内打断、回声不误触发、锁屏/来电/断网恢复。
2. **DSH WebView 生命周期与单一事实源（R2-J-04/05/14）**：控制台关闭即释放（或 maxWarm=1），进程被杀自动 reload 一次并保留草稿提示，DSH Hub 预热活跃实例；移除 AppModel 启动时的旧 Hermes `/api/agents/hermes` 加载，Hermes 状态/通知只由 `HermesWorkspaceModel.shared` 提供。验收：低内存/进程杀恢复、启动网络 trace 无旧 Hermes 请求、Dot 与 Hermes 状态一致。
3. **TTS/回复速度（R2-J-03/07/10）**：TTS 改为流式 PCM 边收边播 + 缓存 + 可中断，去掉 send/stop/steer/redirect 的冗余 `await refreshSession`，composer tint 改到 material 之上；验收：局域网 TTS 首包 <500ms、发送后 UI 立即恢复、composer 真机浅/深色对比达标。

**总评**：0.8.1 的视觉/毛玻璃收敛和导航融合已达到可用基线（毛玻璃仅 2 处真实 `.regularMaterial`、无装饰 blur 残留），但“全双工通话”仍是半成品（App 只有语音输入/朗读，没有通话），DSH 生命周期与 Hermes 双数据流是稳定性和速度的主要风险；先修这 3 组 P1，再清 P2 的 DSH 生命周期/术语/双通知/测试覆盖。
