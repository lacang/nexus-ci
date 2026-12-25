# 第二轮全量审计 · 奥特曼（五大领域）

- 对象：`lacang/nexus` `feat/nexus-hermes-dsh-merge` @ **`6814539`**（代码 `9e155bc`，0.8.1(15)）；工作副本 `/opt/data/worktrees/nexus-hermes-dsh-merge`，fetch 后 HEAD 一致、`git status --short` 为空；只读审计，未改代码/未提交/未推送。
- 产物：IPA `/opt/data/nexus-release-candidates/0.8.1-hermes-dsh-build15/Nexus-0.8.1-unsigned.ipa`，`8,823,447` bytes，SHA-256 `97c6cd1c3a715ac9b499280a8519cade7ffe045f95e1b241660e44a7feed2ece`（本地 `sha256sum` 与 `SHA256SUMS` 一致；plist `0.8.1(15)`、`MinimumOSVersion=17.0`；UI catalog 908 keys、Core 848 keys，新增 10 key 与 DSH 换行 key 已在 IPA 命中）。
- 构建/自测：nexus-ci run `51729808772` success（`/opt/data/nexus-release-candidates/0.8.1-hermes-dsh-build15/verification.json`）；`NexusSelfTest 193/193`、`Swift tests 179/7 skipped/0 failures`（`artifact/toolchain.txt`）。**说明**：任务给出的完整日志路径 `/opt/data/merge-recon/nexus-ci-run-51729808772.log` 本地不存在（`/opt/data/merge-recon` 只有 `...51728897824.log` 等），本次以 verification/toolchain/IPA 核对；未重跑构建、无真机/截图。
- 本地检查：`python3 tools/check_localization.py` → exit 0，`1756/1756`，`hardcoded 0`；`python3 -m unittest discover -s tools/tests -p 'test_*.py'` → **35 tests OK**；仅静态/命令/IPA 检查。

## 0. 核心判断（5 句）

1. **0.8.1(15) 已真实修复第一轮 V-NEW-01/02/03 与 A13**：1756 keys 全量扫描 0 缺失、检查器覆盖 L10n/CoreL10n 且模块匹配、DevicesView 有 DSH 分区/错误重试、DSH 配对步骤为真实换行；IPA 也已含新 key。**build 15 可用作下一轮真机基线。**
2. **“全双工通话”在客户端仍不存在**：App 只有“听写→转写进草稿”和“对单条消息朗读”，没有通话入口/通话状态机/同时说听/AEC/打断；`VoiceService` 的 `voice-live/*` 无 UI 调用，服务端 `voice_rt` 虽已挂载但 ASR/TTS/responder 默认全为 None、AEC 仅降级能量门限。**按全双工验收应判 P0；若只承诺听写/朗读则降 P1，但必须改口径。**
3. **回复速度的主要瓶颈不在文本流式**：Hermes 已用 WebSocket 流式 + 乐观消息 + 30ms 合并刷新；真正慢的是 TTS 整段合成（`/api/audio/speak` data URL，无流式/无 lease）、听写整文件主线程读+base64 上传，以及文件选择在主线程读 8–10MB。可量化优化但需真机基准。
4. **毛玻璃已从“乱用”收敛为少量真实材质**：全仓仅 2 处 `.regularMaterial`（Hermes composer、通知横幅），无 `.ultraThin/.thin/.thick/blur/UIVisualEffectView`；隐私遮罩已实色；P2 残留是 composer tint 顺序、Codex 0.6 半透明条、DSH 96/97% scrim、DSH 顶栏重复。视觉静态通过，浅/深色/滚动/键盘/App Switcher 仍待真机。
5. **融合仍不是“一个 Nexus”**：5 Tab/DSH 统一/设置中心/首次引导已到位，但状态仍由 `AppModel`、`HermesWorkspaceModel.shared`、`DSHInstanceStore.shared` 三处分别持有，DSH 又有“原生 API 状态 vs Web 实例状态”双平面；G1 首次仍 5 步、DSH 配对 6+ 步，Hermes 默认 Gateway 仍 Nexus URL。下一阶段应先收口状态/身份与全双工，而不是继续加页面。

## 1. 全双工通话（用户路径 + 状态机）

| 检查项 | 结论 | 严重度 | 证据（文件:行号） | 可执行改法 / 验收标准 |
|---|---|---|---|---|
| 通话入口/通话状态机 | **缺失**：无“通话”按钮/页面/挂断/计时；`HermesVoicePhase.speaking` 从未被 `HermesVoiceController` 使用；语音是听写 + 单条朗读两个独立 controller | **P0（按全双工验收；否则 P1）** | `HermesAudioSupport.swift:7-139`（听写）、`:141-205`（朗读）；`HermesComposerView.swift:251-261,287-295`；`HermesConversationView.swift:20,104-110,218-231`；`HermesAttachmentPolicy.swift:81-120` | 新增 `VoiceCallView`/`VoiceCallController`：idle→listening→thinking→speaking→closed；通话中显示计时/挂断/静音/输出设备；验收：3 秒内进入通话、可挂断、状态不串 |
| 同时说/听、打断/插话 | **缺失**：客户端没有音频流/全双工通道；麦克风只受 `isTranscribing` 限制，朗读时仍可点录音；无 barge-in/打断按钮 | **P1** | `HermesComposerView.swift:260`（仅禁用 transcribing）；`HermesConversationView.swift:104-110`（朗读/停止）；`prototype/voice_rt.py:652-706`（服务端仅 HTTP 帧 VAD/barge-in）；`docs/19-全双工语音实现.md:53-64,93-99` | 客户端接 `voice_rt` 音频帧或 WebRTC；朗读中检测到用户说话立即停 TTS 并发 `interrupt`；验收：TTS 播放时用户 300ms 内打断成功、旧 TTS 不续播、工具默认继续 |
| 回声消除 AEC | **无真实 AEC**：服务端仅 `DegradedEnergyGateAEC`（原样返回音频、抬高能量阈值）；客户端 `AVAudioSession` 未开 voice processing/`.voiceChat`；无 WebRTC | **P1** | `docs/19-全双工语音实现.md:91-100`；`voice_rt.py:184-238`；`HermesAudioSupport.swift:34-36,165-167`（仅 playAndRecord/playback，无 voiceProcessing） | 客户端用 `AVAudioEngine` + `inputNode.setVoiceProcessingEnabled(true)` / `.voiceChat` + 输出参考信号；服务端保持降级说明；验收：外放 TTS 不自触发、回声场景误打断率可接受 |
| 静音/VAD | **无静音按钮**；VAD 仅服务端能量门限（0.02/播放 0.06，连续 2 帧）；客户端无 VAD/电平显示 | **P2** | `voice_rt.py:305-306,652-706`；`HermesAudioSupport.swift:40-45`（仅录音配置）；`HermesComposerView.swift:251-261` | 通话 UI 加静音/扬声器/蓝牙路由；客户端 VAD 或服务端帧 VAD；验收：静音后不上传/不触发；噪声环境可调阈值 |
| 切后台/锁屏/来电/路由/网络切换 | **未处理**：无 `UIBackgroundModes audio`；无 `AVAudioSession.interruptionNotification`/`routeChangeNotification`；无来电/音频路由/网络切换处理；语音错误无重连 | **P1** | `ios/project.yml`（无 UIBackgroundModes）；`HermesAudioSupport.swift:34-36,165-167`；无 interruption/route 监听（grep）；`HermesWorkspaceModel.swift:466-500` 仅聊天网络监控 | 加音频后台模式（若产品需要）、interruption/route observer、scenePhase 暂停/恢复、网络切换重连；验收：来电/锁屏/切后台后恢复不串音、不假在线 |
| 断线重连 | **无通话重连**：voice_rt 单进程内存态，无 `session_id+last_event_id` 恢复；客户端无 voice session/重连 | **P2** | `docs/19-全双工语音实现.md:162`；`voice_rt.py:362-405`；`HermesAudioSupport.swift` 无重连 | 通话会话持久化/重连握手；验收：断网 5s 恢复后继续或明确结束，不丢用户话轮 |
| 麦克风权限拒绝 | 有中文错误，但只在 UI 文本显示；无“打开系统设置”按钮 | **P2** | `HermesAudioSupport.swift:25-31,124-138`；`HermesComposerView.swift:63-65,265-270` | 错误条加“去设置”按钮（`UIApplication.openSettingsURLString`）；验收：拒绝后可一键到设置，返回重试 |
| 通话与文字会话衔接 | 听写只 `appendDraft`；朗读只对单条消息；无通话会话/记录与文字会话的统一 ID | **P2** | `HermesComposerView.swift:287-295`；`HermesConversationView.swift:218-231`；`HermesWorkspaceModel.swift:557-563` | 通话轮次写入同一 `sessionID` 的 transcript/消息流；验收：通话结束可在会话看到文字记录并可继续发消息 |
| 计时/挂断/转写落库 | **均缺失**：无计时器、无挂断动作、无通话记录表；`voice_rt` 事件 sink 仅在显式配置时写库 | **P2** | `HermesAudioSupport.swift` 无 timer/hangup；`docs/19-全双工语音实现.md:88,162`；`voice_rt.py:246-303` | 增加通话元数据（开始/结束/时长/转写/错误）与落库；验收：通话结束可查记录，敏感内容按策略脱敏 |
| `voice-live/*` 与服务端编排使用 | **未接入 UI**：`VoiceService.voiceLiveStatus/createVoiceLiveSession/releaseVoiceLiveSession/geminiLiveModels` 全无调用；`voice_rt` 在 `server.py` 已挂载，但默认 `asr/tts/responder=None`；docs/19 仍写“未挂载” | **P2** | `VoiceService.swift:5-8,71-132`；grep UI 调用 0；`prototype/server.py:1614-1619,1702-1707`；`prototype/voice_rt.py:386-402`；`docs/19-全双工语音实现.md:3-5,104-110,154` | 选一条主链路：`voice_rt`（HTTP 帧+队列，改 WebSocket）或 `voice-live`（WebRTC）；配置 ASR/TTS/LLM 适配器；更新 docs/19 挂载状态；验收：真实 1 轮语音端到端 |

**最小实现路径（建议，风险可控）**：以已挂载的 `voice_rt` 为编排层（已有会话状态、VAD/barge-in、事件、TTS 队列、工具解耦），补 `ASRBackend`/`TTSBackend`/`Responder` 适配器（先用宿主机 helper 或本机 faster-whisper/豆包 TTS 的受控适配），客户端新建 `VoiceCallController`：`AVAudioEngine`（开启 voice processing/AEC）→ 16k PCM 帧经 WebSocket 发 `/api/voice/session/{id}/audio` → 订阅 events/tts 流 → `AVAudioPlayerNode` 播放；同时接 `interrupt`、静音/挂断、`AVAudioSession` interruption/route、转写落库。**风险**：无真机/音频设备与 WebRTC AEC 库、`voice_rt` 当前 HTTP 拉取非实时、默认后端为空；若直接上 `voice-live` WebRTC 需引入 WebRTC 框架且服务端 SDP/凭据链路未验，周期/风险更大。

## 2. 回复速度（全链路）

| 检查项 | 结论 | 严重度 | 证据（文件:行号） | 可量化优化 / 预期收益 |
|---|---|---|---|---|
| 连接/鉴权 | Nexus `bootstrap` 并发 `refreshAll`（async let）；Hermes/DSH 按需连接，无启动同步阻塞；但首次 Hermes/DSH 仍需等待连接 | 通过（静态） | `AppModel.swift:213-230,368-398`；`HermesWorkspaceModel.swift:113-160,420-430`；`DSHWebSession.swift:437-456` | 可在启动后预热最近使用的 Hermes/DSH（后台 Task）；收益待测 |
| 请求发出/首 token | 乐观用户消息 + WebSocket 流式事件；每 delta 只调度 30ms debounce，但 `refreshSession` 全量读消息并替换数组 | **P2** | `HermesClient+Actions.swift:377-402`；`HermesWorkspaceModel.swift:504-529,600-610`；`HermesConversationView.swift:67-113` | 30ms 全量刷新 → 80–120ms 合并 + 增量 delta/差异更新；长会话（>200 条）减少主线程拷贝；预期显著降低滚动/输入卡顿（需基准） |
| 视图渲染 | `LazyVStack` + `ForEach(messages)`；每个 delta 触发整个 `HermesConversationView` body，消息数组重算 | **P2** | `HermesConversationView.swift:67-113`；`HermesMessageViews.swift:6` | 消息行 `Equatable`/稳定 id；只更新流式消息；Markdown/代码块延迟解析；预期降低长会话渲染成本 |
| TTS 起播 | `/api/audio/speak` 返回**整段** data URL 后才 `AVAudioPlayer` 播放；无流式 chunk、无 `tts-lease` 预热、无 `voice-live` | **P1（语音体验）/P2（整体）** | `HermesAudioSupport.swift:153-180`；`VoiceService.swift:146-165,167-183`；grep `ttsLease` UI 调用 0 | 流式 TTS（chunk/PCM → AVAudioEngine）或先 `/tts-lease` 预热；首包 <300ms 目标；预计长回复起播从“整段合成”降到首句（需真机测） |
| 听写转写 | `stopAndTranscribe` 在 `@MainActor` 里 `Data(contentsOf:)` 读整段录音，再 base64 成 data URL（上限 25MiB，+33%）；无流式/分片 | **P2** | `HermesAudioSupport.swift:66-108`（`:74-78` 主线程读）；`VoiceService.swift:42-57`；`VoiceLimits.swift:7,70-78` | 文件读取/编码移到后台；multipart/流式上传；长录音先本地分片；减少主线程阻塞与 33% 体积 |
| 附件选择 | `Data(contentsOf:)` 在 View 主线程读 8–10MB（Chat/DSH/Hermes/文件浏览器） | **P2** | `ChatView.swift:465,479,889`；`DSHViews.swift:247`；`HermesComposerView.swift:312`；`SharedViews.swift:629` | `Task.detached`/后台读取 + 进度/大小预检；避免 8–10MB 同步读造成 100ms+ 卡顿（需基准） |
| DSH 首屏 | WKWebView 首次加载 `/?frontend=stock` + 1280 视口；无预连接/无加载超时；loading overlay 仅文案 | **P2** | `DSHWebSession.swift:381-383,437-456`；`DSHConsoleView.swift:337-349` | 预连接/预加载最近实例（可选）；加 10–15s 加载超时+重试；预计减少“白屏等待”不确定感 |
| 轮询/定时器 | TTS 仅 0.25s 轮询播放结束；无聊天轮询（WS 推送）；无每秒 UI 刷新 | 通过（静态） | `HermesAudioSupport.swift:195-204`；`HermesWorkspaceModel.swift:431-462` | 保持；TTS 结束可改用 `AVAudioPlayerDelegate` 去掉 0.25s 轮询 |
| 动画 | 仅滚动动画 0.18s/复制反馈 1.5s；无重动画 | 通过（静态） | `HermesConversationView.swift:233-235`；`HermesTheme.swift:293` | 保持；真机测 120Hz/滚动帧率 |

**结论**：文本首 token 链路本身是流式且无轮询；最值得先做的是 **TTS 流式/预热**（语音场景）与 **主线程文件 IO 移出**，其次长会话增量渲染。以上收益为静态估算，未做真机/Instruments 基准，不能报具体毫秒。

## 3. 全局毛玻璃（逐处）

> 全仓检索结果：`regularMaterial` 仅 2 处（`HermesComposerView.swift:169`、`HermesNotificationCenter.swift:239`）；`ultraThinMaterial`/`thinMaterial`/`thickMaterial`/`.blur(radius:)`/`UIVisualEffectView`/`.bar` 均 0 处；其余为实色/半透明 tint/描边/状态填充，不构成玻璃叠层。

| 位置 | 材质/模糊/半透明 | 与内容关系/叠层 | 判定 | 改法 |
|---|---|---|---|---|
| `HermesComposerView.swift:166-174` | `.regularMaterial` + 30% `HermesPalette.background` + 0.5pt separator | `safeAreaInset` 底部，滚动内容从下方穿过；单层 | **合格（静态）**；P2 tint 顺序 | 30% tint 现在在 material 之前；若真机染色不足，改为 material 在下、tint 在上（`ZStack { Rectangle().fill(.regularMaterial); background.opacity(0.30) }`） |
| `HermesNotificationCenter.swift:238-241` | `.regularMaterial` + warning 0.35 描边 + shadow 0.12/18/6 | 浮在列表上方；单层；radius 16 | **合格（静态）** | 真机确认顶部安全区/浅深色边界 |
| `DSHConsoleView.swift:61-70` | 实色 `Color.nexusBackground` 全屏 | App Switcher 隐私遮罩；无透出 | **合格（静态）** | 真机 App Switcher 快照验证不可读 |
| `DSHConsoleView.swift:337-349` | `p.bg.opacity(0.96)` 实色 scrim | 盖 WebView 加载态；近不透明 | **合格（作为 scrim）**；P2 | 可改全实色或 0.98；确认 4% 透出不造成文字干扰 |
| `DSHConsoleView.swift:351-359` | `p.bg.opacity(0.97)` 实色 scrim | 盖 WebView 错误态；近不透明 | **合格（作为 scrim）**；P2 | 同上；错误卡本身用 `ErrorBanner` 风格 |
| `CodexView.swift:120` | `Color.nexusSurface.opacity(0.6)`，**无 material** | 页面图例条，位于内容上方但非穿栏；单层 | **不合格（假玻璃/半透明无材质）P2** | 无穿栏就改实色 `Color.nexusSurface`；或删除 opacity；不要为装饰加 blur |
| `DSHConsoleView.swift:188-191,218-221` | 实色 `Color.nexusBackground` + 0.5pt 线 | 两条自定义顶栏；无穿栏；重复实现 | **合格（静态）**；P2 重复 | 保留实色；抽共享 `DSHConsoleBar`；关闭按钮权重统一 `.body` |
| `DSHQRScanner.swift:36,70,75` | 黑色 0.55 scrim + 白色文字 | 相机扫码浮层；合适 | **合格** | 保持；真机对比度 |
| 全局卡片/胶囊/错误 banner（`DesignSystem`/`HermesTheme`/DSH cards） | `opacity 0.06–0.6` 状态/卡片 tint、描边 | 不是玻璃，无 blur；单层 | **合格** | 不需要改成 material |
| 背景/导航（`DSHHubView.swift:93`、`DSHConsoleView.swift:74`、`RootView` 等） | 实色 `nexusBackground`/`HermesPalette.background`；无渐变 | 无 `LinearGradient` 残留 | **合格（静态）** | 真机浅/深色确认 |
| 浅/深色对比 | `textTertiary` 4.69:1/7.33:1；`caption2=12pt`；状态色动态 | 文字/小字已改善 | **合格（静态）**；真机待验 | 真机检查 11–13pt、状态胶囊、DSH 远程页对比 |
| 性能红线 | 无 `blur(radius:)`、无 cell blur、无 `UIVisualEffectView`、无同屏 >2 层 | 仅 2 个 regularMaterial | **合格（静态）** | 保持；不要给 Codex/DSH scrim 加 blur |

**结论**：毛玻璃整体已合格（静态），无 P1；P2 为 Codex 0.6 半透明条、composer tint 顺序、DSH 96/97% scrim、DSH 顶栏重复/关闭权重。浅/深色、横屏、键盘、滚动穿栏、App Switcher 仍需真机截图。

## 4. DSH（入口/WebView/边界/术语）

| 检查项 | 结论 | 严重度 | 证据 | 改法/验收 |
|---|---|---|---|---|
| 入口唯一性 | 5 Tab 中 DSH 一级可见；Chat 引擎已移除 DSH；原生本机/Mac 与远程桌面在 DSH Hub 内统一；但 DSH 实例管理还分布在 DSH Hub、Settings、Devices 三处（管理入口，不是主入口） | 通过（主入口）；P2 管理重复 | `RootView.swift:63-80`；`DSHHubView.swift:24-60,94-95`；`SettingsView.swift:92-123,160-175`；`DevicesView.swift:34-78`；`ChatView.swift:34-36,111-114` | 保留一个主入口；Settings/Devices 只做状态/管理快捷；验收：任意 DSH 功能主入口唯一 |
| WebView 进程被杀/恢复 | 有 `webViewWebContentProcessDidTerminate` → `DSHLoadIssue(.webContent)` + 文案“页面已停止…草稿可能丢失” + 重试 | 通过（静态） | `DSHWebSession.swift:960-964`；`DSHConsoleView.swift:351-397` | 真机模拟内存压力/进程终止；验收：重试可恢复，草稿丢失有明确提示 |
| 白屏/卡加载 | **无加载超时**；`DSHLoadingOverlay` 只有 ProgressView+文案，无超时/重试；WebView 卡住时一直等 | **P2** | `DSHWebSession.swift:459-469`（无 timeout）；`DSHConsoleView.swift:337-349` | 加 10–15s 加载超时 → `DSHLoadIssue(.network/other)` + 重试；验收：断网/黑洞 15s 内出现可操作错误 |
| 登录态丢失/重配对 | 每实例 `WKWebsiteDataStore(forIdentifier:)` 隔离；`didFinish` 对任何非 `/mobile-access/` URL 标 paired；session 过期/被重定向到登录页时无主动检测/自动重配对 | **P2** | `DSHWebSession.swift:389-398,444-456,933-950`；`DSHInstanceStore.swift:314-339` | 检测登录页/401/配对失效，显示“重新配对”动作；验收：服务端撤销后用户能按提示重配 |
| 每实例 data store | iOS17+ `WKWebsiteDataStore(forIdentifier: instance.storeID)`；删除/clear 清理；`DSHInstanceStore.clearAll` 清全部 | 通过（静态） | `DSHWebSession.swift:392-398`；`DSHInstanceStore.swift:291-317`；`DSHWebSession.swift:1160-1211` | 真机验证多实例 Cookie/localStorage 隔离、删除后不串 |
| 内存/缓存 | `DSHWebSessionPool` 最多 3 个 warm session，超出淘汰；无 `didReceiveMemoryWarning` 处理；3 个 WKWebView 对 SE 内存有风险 | **P2** | `DSHWebSession.swift:1160-1211`（无内存警告） | 监听内存警告/进入后台主动丢弃非当前 session；真机 SE 压力测试 |
| 与 Chat/会话/设置边界 | DSH 原生会话/任务在 DSH Tab；Web 实例在 DSH/Devices/Settings；Chat 不再有 DSH 引擎；两套 DSH 状态（原生 `AppModel.dshStatus` vs Web `DSHInstanceStore`）不互通 | 通过（主路径）；P2 状态双平面 | `DSHHubView.swift:24-60`；`DSHViews.swift:34-51`；`DSHWebSession.swift:346-347`；`AppModel.swift:66-75` | 明确“本机 DSH/Mac 工作台”与“远程桌面实例”两组概念；Devices/Settings 显示同一状态源 |
| 配对/连接状态 | DSH Hub 无实例直接打开添加 sheet；添加有 preflight、扫码/链接/手动、错误 banner；控制台加载/错误 overlay；`DSHInstanceStore.status` 显示 | 通过（静态） | `DSHHubView.swift:58-60,96-104`；`DSHConsoleView.swift:243-279,336-397,584-725`；`DSHInstanceStore.swift:374-392` | 真机配对 POST/取消/多实例切换；验收：失败有原因+重试/管理 |
| 术语混用 | “DSH 工作台/本机 DSH/Mac 工作台/远程桌面工作台/DSH 桌面版/完整桌面版 DSH”仍多词并用；帮助/添加页仍出现 WebKit/Keychain 等 | **P2** | `DSHHubView.swift:18,25,32,42,51`；`DSHConsoleView.swift:243,251,703`；`AppGuideView.swift:184` | 固定一套术语表（DSH 工作台/本机 DSH/Mac 工作台/远程桌面工作台），技术词仅帮助/诊断 |
| 会话深链/通知目标 | `nexus://chat?agent=dsh` 或 DSH 通知目标只切 DSH Tab，不恢复具体会话/任务（V-NEW-04） | **P2** | `AppModel+Chat.swift:14-21`；`AppModel.swift:537-553`；`Models.swift:1563-1575` | 路由到 DSHHub 后按 session/task id 进入对应视图；验收：深链/通知打开到具体会话 |

## 5. 全局架构逻辑（三块数据流/状态/导航/降级）

**架构图视角**

```
RootView (AppModel: auth/serverURL/selectedTab/resourceSection/devices/tasks/projects/providers/dot)
 ├─ 简报 Dot (AppModel)
 ├─ 对话 ChatRootView → HermesWorkspaceModel.shared（独立 HermesServerStore/Keychain）
 │                      ├─ ModelChat (AppModel providers)
 │                      └─ Codex (AppModel codex)
 ├─ 任务/资源（Projects/Devices; Devices 读 AppModel + DSHInstanceStore）
 ├─ DSH 工作台 (DSHHubView)
 │    ├─ 本机 DSH/Mac 原生 → AppModel.dshStatus / sessions / macTasks
 │    └─ 远程桌面 → DSHInstanceStore.shared → DSHWebSessionPool（WKWebView/WebsiteDataStore）
 ├─ SettingsView → 直接读 AppModel/HermesServerStore/DSHInstanceStore
 └─ 深链：RootView/AppModel + DSHInstanceStore + NexusApp/HermesDeepLinkRouter
```

| 检查项 | 结论 | 严重度 | 证据 | 结构性建议/验收 |
|---|---|---|---|---|
| 状态归属/单一事实源 | 三套状态所有者：`AppModel`（Nexus+DSH 原生）、`HermesWorkspaceModel.shared`（Hermes 连接/会话/草稿）、`DSHInstanceStore.shared`（Web 实例）；DSH 还有原生/Web 双数据平面 | **P1** | `AppModel.swift:14-100`；`HermesWorkspaceModel.swift:55-100`；`DSHInstanceStore.swift:141-180`；`DSHViews.swift:34-51`；`DSHWebSession.swift:338-352` | 定义 `ConnectionCenter`/`AppSession` 单一状态；DSH 明确 native/web 两种实例或合并；验收：设置/设备/DSH 对同一实体显示同一状态 |
| 身份/连接/登出 | 登出清三块凭据已修；但 Hermes 仍手动 token、默认 Gateway 仍 Nexus URL、无 OAuth；DSH 独立配对；三块连接状态只在设置里汇总 | **P1** | `AppModel.swift:247-262`；`ChatView.swift:32`；`HermesConnectionSheet.swift:53-58,129-133`；`SettingsView.swift:117-123` | 统一登录/连接中心：Nexus 登录换取 Hermes token 或内置 PKCE；正确 Gateway 默认；验收：首次连接不要求用户猜地址/令牌 |
| 启动流程 | Nexus `bootstrap`→`refreshAll`→`onChatAppear`；Hermes/DSH 按需懒加载；无并行预热；G1 首次 5 步/DSH 6+ | **P1（G1）/P2（启动）** | `AppModel.swift:209-230,368-398`；`RootView.swift:14-23,63-80`；`AppGuideView.swift:69-161`；`DSHHubView.swift:58-60,96-104` | 首次引导合并连接动作（引导页直接“连接/配对”）；启动后台预热 Hermes/DSH；验收：首次到设备在线≤3 步、DSH 配对≤3 步 |
| 导航层级/深链 | 5 Tab；设置/引导/帮助；DSH Hub 内导航；但 DSH 深链会话不恢复、Hermes 深链仍 sheet、URL 由 3 处路由 | **P2** | `RootView.swift:40-48,63-80`；`NexusApp.swift:13-22`；`DSHInstanceStore.swift:374-412`；`AppModel+Chat.swift:14-21` | 统一路由表（URL→Tab/Engine/Session）；验收：冷/热启动深链落到同一目标 |
| 错误处理/降级 | 三套错误映射（`APIError`、`HermesErrorPresenter`、`DSHLoadError`）；API 仍透传服务端 detail/error/HTTP 码；DSH 内部错误中文直出；`bootstrap` 5xx 也走 offline 文案 | **P2** | `APIClient.swift:18-21,107-116`；`DSHWebSession.swift:61-98`；`AppModel.swift:234-238`；`HermesWorkspaceModel.swift:420-430` | 统一错误码→人话+动作；服务端 detail 折叠；按错误类型区分 offline/服务不可用；验收：无原始 error code/堆栈/裸 URL 主提示 |
| 可维护性 | 巨型文件/职责重叠：`AppModel.swift` 700+、`HermesWorkspaceModel.swift` 1100+、`DSHConsoleView.swift` 1000+、`DSHWebSession.swift` 1200+、`Models.swift` 1600+；Hermes/DSH/Nexus 三套 design/error/network | **P2** | 文件行数（`wc -l`）；`HermesTheme.swift`/`DSHLegacyStyle.swift`/`DesignSystem.swift`；`HermesConnectionSheet` 双入口 | 拆 `NexusDesignSystem`/`ConnectionCenter`/`DSHCoordinator`；为三块共用 error/connection/route 协议；验收：新增功能只改一处状态源 |
| 已知正向 | 共享 Hermes model 保草稿、5 Tab、设置中心、登出全清、Tab 持久化、DSH 预检、l10n 模块检查、毛玻璃收敛 | 通过 | `HermesWorkspaceModel.swift:57-58`；`AppModel.swift:27-32`；`SettingsView.swift:92-123`；`DSHInstanceStore.swift:374-392`；`tools/check_localization.py:50,635-650` | 保持并纳入回归门禁 |

### G1–G5 新走查（静态）

| 任务 | 新步数/路径 | 判定 | 证据 |
|---|---|---|---|
| G1 首次→连接/配对→设备在线（≤3） | 登录（输入+登录 2）→ 首次引导（1）→ 资源（1）→ 设备分段（1）=**5 步**；DSH 配对 6+；A13 后设备页可见 DSH 实例 | **不通过**（A13 改善可见性，但首次≤3仍不满足） | `RootView.swift:14-23,28-39,63-80`；`AppGuideView.swift:69-161`；`DevicesView.swift:29-78` |
| G2 首页→Hermes 会话（≤2 步进会话） | 对话 Tab 默认 Hermes（0）；简报底部「进入 Hermes 对话」1 步；发送另计 2 步 | **通过（静态）** | `DotView.swift:192-215`；`ChatView.swift:22-40`；`AppModel.swift:167-172` |
| G3 DSH 发起会话/看任务并回来 | DSH Tab→本机 DSH/Mac 工作台（1）→新建/点任务（2-3）→返回（4）；不再跳对话 Tab；远程 2 步+配对 | **通过（静态；原生 4 步）** | `DSHHubView.swift:24-60`；`DSHViews.swift:34-51,642-667`；`DSHConsoleView.swift:43-110` |
| G4 首页→设置改偏好并持久化 | 简报齿轮（1）→设置；Face ID（2）持久化；DSH/通知/帮助在；主题缺 | **通过（静态；主题缺口）** | `RootView.swift:254-259`；`SettingsView.swift:65-70,92-123`；`AppModel.swift:668-672` |
| G5 断网/未登录/未配对 | 离线 `OfflineBootView`+重试；未登录登录页；DSH 未配对 3 步空态；Hermes 去连接/token 指引 key 已补 | **通过（静态；默认 Gateway 仍需手改）** | `AppModel.swift:213-244`；`AppGuideView.swift:34-67`；`HermesConnectionSheet.swift:53-58,129-133`；`DSHConsoleView.swift:243-279` |

### 5.1 Nielsen 十条（简表）

| # | 原则 | 判定 | 证据/说明 |
|---|---|---|---|
| 1 | 可见状态反馈 | Pass\* | 离线页/重试、5 Tab、状态胶囊、DSH 加载/遮罩；原始 key 已补；真机未验。 |
| 2 | 符合真实世界语言 | Pass\* | DSH 主路径已人话化；DSH Hub 副标题/添加页仍有 WebKit/Keychain 等词。 |
| 3 | 用户可控可撤销 | Pass\* | 登出/清连接/断开/清通知确认；单条通知清除撤销、`try?` 仍残留。 |
| 4 | 一致性与标准 | Pass\* | 列表/背景/色板/毛玻璃/DSH 基线化；Hermes/DSH 自定义 header、主题缺失。 |
| 5 | 防错 | Pass | 破坏性确认、DSH `canSave`、pair preflight、HTTPS 校验；默认 Gateway 仍需手改。 |
| 6 | 识别而非记忆 | Pass | 5 Tab、Hermes 默认、DSH 统一入口、Onboarding/Help；A13 设备页可见 DSH 实例。 |
| 7 | 灵活高效 | Pass\* | G2/G3/G4 通过；G1 首次 5 步、DSH 配对 6+；全双工无入口。 |
| 8 | 美观简洁 | Fail（待真机） | 无截图/真机；DSH 1280 桌面、SE/Pro Max、浅深色未验。 |
| 9 | 错误恢复 | Pass\* | 离线/DSH 错误恢复改善；API/DSH 内部错误仍有 raw detail/HTTP 码。 |
| 10 | 帮助与文档 | Pass | Onboarding + Help/术语/常见错误；仍建议补 Hermes token 获取截图/步骤。 |

**用户真机重点看 3 处**：① 5 Tab 首屏 + 首次引导/G1 步数 + Hermes 默认 Gateway；② 若做全双工，先验 AEC/打断/来电/锁屏/后台（当前无通话入口）；③ DSH 1280 桌面在 SE/Pro Max 竖/横屏、WebView 超时/进程被杀/App Switcher，以及 Hermes composer/通知横幅的浅深色滚动对比。

## 6. 第一轮问题状态回填

- **A01–A20（奥特曼）**：已验证（静态）**12**（A01/A02/A03/A05/A06/A07/A11/A12/A13/A17/A18/A20）；部分修复 **8**（A04/A08/A09/A10/A14/A15/A16/A19）；未通过 **0**。
- **V-NEW**：V-NEW-01 已验证、V-NEW-02/A13 已验证、V-NEW-03 已验证、V-NEW-04 未通过（仍开放）、V-NEW-05 部分。
- **48 条统一表（奥特曼视角）**：已验证 26 / 部分 22 / 未通过 0；V-NEW 5 项另计（3/1/1）。证据引用 `verify-altman.md`、`verify-altman-v2.md`、`verify-jobs.md`、`verify-musk.md` 与当前代码；非奥特曼主责项按对应复验报告映射。

### 6.1 48 条统一表回填（奥特曼视角）
| N | 原编号 | 状态 | 证据/说明 |
|---|---|---|---|
| **N-01** | J-01/M-01/A-02/A-06 | **已验证** | verify-altman-v2 §1；RootView.swift:63-80；DSHHubView.swift:24-60；ChatView.swift:34-36 |
| **N-02** | A-07/M-21 | **已验证** | verify-altman-v2 §1；project.yml:5；RootView.swift:63-80；DSHInstanceStore.swift:374-392 |
| **N-03** | M-02 | **已验证** | verify-altman-v2 §1；DotView.swift:192-225；AppModel+Chat.swift:14-21 |
| **N-04** | A-03 | **已验证** | verify-altman-v2 §1；AppModel.swift:167-172；ChatView.swift:22-40 |
| **N-05** | A-05 | **已验证** | verify-altman-v2 §1；AppModel.swift:247-262；DSHInstanceStore.swift:305-317；SettingsView.swift:117-123 |
| **N-06** | M-03/A-10 | **部分** | verify-altman-v2 §1/§4；SettingsView.swift:92-123 有 Hermes/DSH/通知/帮助，主题设置仍缺 |
| **N-07** | A-01/A-20 | **已验证** | verify-altman-v2 §1；RootView.swift:6,28-39；AppGuideView.swift:69-220 |
| **N-08** | A-13 | **已验证** | verify-altman-v2 §1；DevicesView.swift:29-78；AppModel.swift:433-443 |
| **N-09** | A-09 | **部分** | verify-altman-v2 §1；DSHWebSession.swift:191-209 仍 1280；DSHConsoleView.swift:304-320 仅提示/旋转 |
| **N-10** | A-18 | **已验证** | verify-altman-v2 §1；AppModel.swift:27-32,173-182 |
| **N-11** | A-17 | **已验证** | verify-altman-v2 §1；DSHHubView.swift:58-60,96-104 |
| **N-12** | A-19/M-21 | **部分** | verify-altman-v2 §1；DSH pair preflight/关闭按钮已修，Hermes 深链仍 sheet；DSH 会话深链未恢复（V-NEW-04） |
| **N-13** | J-02/A-14 | **部分** | verify-jobs J-02；verify-altman-v2 §1；列表/背景统一，Hermes header/DSH 控制台顶栏仍自定义 |
| **N-14** | J-03 | **已验证（静态）** | verify-jobs J-03；HermesComposerView.swift:166-174；tint 顺序 P2（R2-A-16） |
| **N-15** | J-04 | **已验证（静态）** | verify-jobs J-04；DesignSystem.swift:62；HermesTheme.swift:21 |
| **N-16** | J-05 | **已验证（静态）** | verify-jobs J-05；DSHConsoleView.swift:61-70 实色遮罩 |
| **N-17** | J-06 | **部分** | verify-jobs J-06；DSHLegacyStyle.swift:16,40-43 仍保留 shim/非统一间距 |
| **N-18** | J-07 | **已验证** | verify-jobs J-07；DSHLegacyStyle.swift:16；DSHConsoleView.swift:264-274 |
| **N-19** | J-08 | **已验证（静态）** | verify-jobs J-08；HermesNotificationCenter.swift:238-241 |
| **N-20** | J-09 | **部分** | verify-jobs J-09；DSHConsoleView.swift:127-128 关闭按钮权重仍不统一 |
| **N-21** | J-10 | **部分** | verify-jobs J-10；DSHConsoleView.swift:716-719 saveError 仍 caption；空态 hero 未共享 |
| **N-22** | J-11 | **已验证（静态）** | verify-jobs J-11；HermesConversationView.swift:166-171 |
| **N-23** | J-12 | **已验证** | verify-jobs J-12；DesignSystem.swift:144；HermesTheme.swift:92 |
| **N-24** | J-13 | **部分** | verify-jobs J-13；DSHConsoleView.swift:117-223 两条顶栏仍重复 |
| **N-25** | M-04 | **已验证** | verify-musk M-04；HermesWorkspaceModel.swift:1099-1111；HermesInteractionViews.swift:275-289；P4ClarifyTests |
| **N-26** | M-05 | **已验证** | verify-musk M-05；SettingsView.swift:133-141,183-195；HermesConnectionSheet.swift:91,112-121；HermesNotificationCenter.swift:406-416 |
| **N-27** | A-04/M-07 | **部分** | verify-altman-v2 §1；HermesConnectionSheet.swift:53-58,129-133；ChatView.swift:32 默认 Gateway 仍 Nexus URL；无 OAuth |
| **N-28** | M-08 | **已验证** | verify-musk M-08；AppModel+Chat.swift:232-234,332；ChatView.swift:440-442,758-760 |
| **N-29** | M-09 | **部分** | verify-musk M-09；HermesWorkspaceModel.swift:1036,1051-1063 非服务端原子 |
| **N-30** | M-10 | **已验证** | verify-musk M-10；HermesConversationView.swift:47-60,198-211；HermesAudioSupport.swift:146,155 |
| **N-31** | M-06 | **已验证** | verify-musk M-06；HermesSettingsView.swift:115-125 无记忆假入口 |
| **N-32** | A-12 | **已验证（静态）** | verify-altman-v2 §1；HermesWorkspaceModel.swift:57-58；HermesWorkspaceView.swift:27-28；重启不持久化为残留 |
| **N-33** | M-11 | **已验证** | verify-musk M-11；SharedViews.swift:623-627 |
| **N-34** | M-12 | **部分** | verify-musk M-12；HermesWorkspaceModel.swift:70,722-724 已防连点；DSH/Codex/旧对话未全补 |
| **N-35** | M-13 | **部分** | verify-musk M-13；DSHConsoleView.swift:734,758-760 已 canSave；错误仍在底部 caption |
| **N-36** | M-14 | **部分** | verify-musk M-14；DSHConsoleView.swift:127-191 管理双入口；DSHViews.swift:321 400ms sleep；重命名静默 |
| **N-37** | M-15 | **部分** | verify-musk M-15；HermesNotificationCenter.swift:406-416 清全部确认；单条/无 session 行未修 |
| **N-38** | M-16 | **部分** | build15；HermesMessageViews.swift:387,431-435 改“再次发送”+hint；仍非确定性重试/无确认 |
| **N-39** | M-17 | **部分** | build15；HermesComposerView.swift:102-105,182-190 确认已加；:113 禁用无原因 |
| **N-40** | M-18 | **部分** | build15；HermesDiagnosticsView.swift:48-76 busy/disabled/ProgressView；仍 icon-only |
| **N-41** | M-19 | **部分** | verify-musk M-19；HermesSessionManagementView.swift:187,196；DSHViews.swift:132 仍 disabled 无理由 |
| **N-42** | M-20 | **已验证（静态）** | build15；SharedViews.swift:450-457 空路径禁用/help/onSubmit guard |
| **N-43** | M-23 | **已验证** | verify-musk M-23；HermesServersView.swift:10-12,46-70,103-122 |
| **N-44** | A-08 | **部分** | verify-altman-v2 §1；DSHHubView.swift:18；DSHConsoleView.swift:703 仍有技术词 |
| **N-45** | A-11 | **已验证（静态）** | verify-altman-v2 §1；AppModel.swift:213-244；AppGuideView.swift:34-67 |
| **N-46** | A-16 | **部分** | verify-altman-v2 §1；APIClient.swift:18-21,107-116；DSHWebSession.swift:61-98 仍 raw |
| **N-47** | A-15 | **部分** | verify-altman-v2 §1；V-NEW-01/03 已修；DSHWebSession/DSHPairing/DSHPreflight/DSHBridgeSupport 内部错误未入 catalog |
| **N-48** | M-22 | **部分** | verify-musk M-22；DSH 文案已入 catalog；关闭/取消/完成/删除词未全统一 |

### 6.2 V-NEW 回归项回填
| 项 | 状态 | 证据/说明 |
|---|---|---|
| **V-NEW-01** | **已验证（静态）** | `verify-altman-v2 §1`；L10n 558/Core 1278 refs missing 0；catalog 1756；build15 IPA UI 908 keys 命中新 10 key；checker L10n/CoreL10n 模块匹配；35 tests OK |
| **V-NEW-02/A13** | **已验证（静态）** | `verify-altman-v2 §1`；`DevicesView.swift:29-78` DSH 分区/错误重试；`#if os(iOS)`；build15 IPA 由 9e155bc 构建；`swiftc -parse` 通过 |
| **V-NEW-03** | **已验证（静态）** | `verify-altman-v2 §1`；Core catalog 配对步骤 key/value 字符 `[10,50,46,32]` 真实换行；build15 IPA 命中 |
| **V-NEW-04** | **未通过** | DSH 会话深链/通知目标仍只切 DSH Tab，不恢复具体会话（`AppModel+Chat.swift:14-21`、`AppModel.swift:537-553`） |
| **V-NEW-05** | **部分** | RELEASE-NOTES/FIX-REPORT §7/MERGE-REPORT §7/DELIVERY/VERIFICATION 已更新；残留 `RELEASE-NOTES:55,60`、`FIX-REPORT:68,70`、`NEXUS-MERGE-REPORT:117-118` 旧口径；DELIVERY 15 产物已回填（build15 已构建），但 0.8.1(15) 真机未验 |


## 7. 统一问题表（R2-A-xx，状态=待修）

| 编号 | 模块 | 现象 | 严重度 | 证据 | 改法 | 验收标准 | 状态 |
|---|---|---|---|---|---|---|---|
| **R2-A-01** | 全双工通话 | 客户端无通话入口/状态机/同时说听；仅听写+单条朗读；`HermesVoicePhase.speaking` 未用；`voice-live/*` 无 UI 调用；`voice_rt` 默认 ASR/TTS/responder=None | **P0** | `HermesAudioSupport.swift:7-205`；`HermesComposerView.swift:251-261,287-295`；`HermesConversationView.swift:20,104-110,218-231`；`VoiceService.swift:71-132`；`prototype/server.py:1702-1707`；`prototype/voice_rt.py:386-402`；`docs/19:104-110,158-163` | 按 §1 最小路径接 `voice_rt`+AVAudioEngine/WebSocket，或明确改口径只做听写/朗读 | 真实 1 轮全双工通话/打断/挂断，或发布说明删除“全双工”并标注仅听写/朗读 | 待修 |
| **R2-A-02** | 全双工/AEC | 无真实 AEC/回声消除；无客户端 barge-in；朗读时仍可录音；服务端仅降级能量门限 | **P1** | `docs/19:91-100`；`voice_rt.py:184-238,652-706`；`HermesAudioSupport.swift:34-36,165-167`；`HermesComposerView.swift:260` | AVAudioEngine voice processing/`.voiceChat`；朗读中 VAD 打断 | 外放不自触发、300ms 内打断、旧 TTS 停 | 待修 |
| **R2-A-03** | DSH 可读性 | 仍强制 1280px 桌面布局；仅加横屏提示/旋转/缩放；SE/Pro Max 竖屏可读性未验 | **P1** | `DSHWebSession.swift:191-209`；`DSHConsoleView.swift:304-320`；`DSHConsoleView.swift:253-255` | 移动响应式/自适应视口或明确仅横屏 | SE/Pro Max 竖/横屏可读、点击目标≥44pt | 待修 |
| **R2-A-04** | Hermes 连接/身份 | 默认 Gateway 仍传 Nexus URL；仍需手动 token、无 OAuth/PKCE；Nexus/Hermes/DSH 三套认证；设置显示三状态但未统一 | **P1** | `ChatView.swift:32`；`HermesConnectionSheet.swift:53-58,129-133`；`AppModel.swift:247-262`；`SettingsView.swift:117-123` | 统一登录换 Hermes token 或 PKCE；正确 Gateway 默认 | 首次连接无需猜地址/token，登出全清 | 待修 |
| **R2-A-05** | 首次/G1 | 首次登录+引导+资源+设备分段=5 步；DSH 配对 6+；A13 后设备可见但仍 >3 | **P1** | `RootView.swift:14-23,28-39,63-80`；`AppGuideView.swift:69-161`；`DevicesView.swift:29-78`；`DSHHubView.swift:58-60,96-104` | 引导页内嵌连接/配对动作，合并首次路径 | 首次到设备在线≤3 步、DSH 配对≤3 步 | 待修 |
| **R2-A-06** | 架构/状态 | 三状态所有者 `AppModel`/`HermesWorkspaceModel.shared`/`DSHInstanceStore.shared`；DSH 原生 API 状态与 Web 实例状态双平面；无单一连接/健康源 | **P1** | `AppModel.swift:14-100`；`HermesWorkspaceModel.swift:55-100`；`DSHInstanceStore.swift:141-180`；`DSHViews.swift:34-51`；`DSHWebSession.swift:338-352` | 抽 ConnectionCenter/AppSession 单一状态；DSH native/web 明确模型 | 设置/设备/DSH 同一实体同一状态 | 待修 |
| **R2-A-07** | 回复速度/TTS | TTS 整段 `/api/audio/speak` data URL 后才播放；无流式/无 tts-lease/voice-live 未用 | **P2** | `HermesAudioSupport.swift:153-180`；`VoiceService.swift:146-165,167-183`；grep `ttsLease` UI 0 | 流式 TTS/chunk/预热 | 首包<300ms（真机基准） | 待修 |
| **R2-A-08** | 回复速度/听写 | 听写 `Data(contentsOf:)` 在 @MainActor 读整段录音；base64 25MiB 上限（+33%）；无分片/流式 | **P2** | `HermesAudioSupport.swift:66-108`；`VoiceLimits.swift:7,70-78`；`VoiceService.swift:42-57` | 后台读取/编码；流式或 multipart | 长录音主线程无 >16ms 卡顿、上传体积降 ~25% | 待修 |
| **R2-A-09** | 回复速度/渲染 | Hermes 每 delta 30ms debounce 后全量 `refreshSession` 复制消息数组；长会话整页 body 重算 | **P2** | `HermesWorkspaceModel.swift:504-529,600-610`；`HermesConversationView.swift:67-113` | 80–120ms 合并/增量 delta/消息行 Equatable | >200 条会话滚动/流式无明显卡顿 | 待修 |
| **R2-A-10** | DSH/WebView | 无加载超时；`DSHLoadingOverlay` 只有 ProgressView/文案，无超时/重试；卡住一直等 | **P2** | `DSHWebSession.swift:459-469`；`DSHConsoleView.swift:337-349` | 10–15s 超时→DSHLoadIssue+重试 | 黑洞/断网 15s 内可操作 | 待修 |
| **R2-A-11** | DSH/内存 | `DSHWebSessionPool` 最多 3 个 warm WKWebView；无 memory warning 处理 | **P2** | `DSHWebSession.swift:1160-1211` | 监听内存警告/后台丢弃非当前 session | SE 多实例压力不崩溃 | 待修 |
| **R2-A-12** | DSH/登录态 | `didFinish` 对任何非 `/mobile-access/` URL 标 paired；session 过期/重定向登录页无主动检测/重配对 | **P2** | `DSHWebSession.swift:933-950`；`DSHInstanceStore.swift:314-339` | 检测登录页/401/配对失效并给“重新配对” | 服务端撤销后按提示恢复 | 待修 |
| **R2-A-13** | DSH/管理/术语 | DSH 实例管理分布在 Hub/Settings/Devices 三处；术语 DSH 工作台/本机 DSH/Mac 工作台/远程桌面工作台/DSH 桌面版混用 | **P2** | `DSHHubView.swift:18,25,32,42,51`；`SettingsView.swift:92-123`；`DevicesView.swift:34-78`；`DSHConsoleView.swift:243,251,703` | 固定术语表；管理入口保留一处主入口+快捷 | 全 App 同词同义 | 待修 |
| **R2-A-14** | DSH/深链 | DSH 会话深链/通知目标只切 DSH Tab，不恢复具体会话/任务 | **P2** | `AppModel+Chat.swift:14-21`；`AppModel.swift:537-553`；`Models.swift:1563-1575` | 路由到 DSHHub 后按 session/task id 进入 | 冷/热启动深链落到具体会话 | 待修 |
| **R2-A-15** | 毛玻璃/半透明 | Codex 图例条 `nexusSurface.opacity(0.6)` 无 material；DSH loading/error overlay 0.96/0.97 近不透明 scrim 仍透 3–4% | **P2** | `CodexView.swift:120`；`DSHConsoleView.swift:341,359` | 无穿栏改实色；scrim 改全实色或 0.98 | 真机无“假玻璃”/无透字干扰 | 待修 |
| **R2-A-16** | 毛玻璃/composer | 30% tint 层放在 `.regularMaterial` 之前；可能不形成预期染色 | **P2** | `HermesComposerView.swift:166-174` | 改为 material 在下、tint 在上 | 真机滚动/亮内容对比达标 | 待修 |
| **R2-A-17** | DSH 顶栏/错误 | 两条顶栏重复；关闭按钮权重不统一；添加页 saveError 仍 caption 红字 | **P2** | `DSHConsoleView.swift:117-223,716-719` | 抽共享顶栏；统一 `.body`；saveError 改 ErrorBanner/内联校验 | 视觉/错误展示一致 | 待修 |
| **R2-A-18** | 文档/回归 | V-NEW-05 残留：RELEASE-NOTES:55 仍写 0.8.1(14)/:60 未编译；FIX-REPORT:68,70 仍写 checker 23/构建阻塞；MERGE-REPORT:117-118 仍 23/14/未编译 | **P2** | `docs/RELEASE-NOTES-0.8.1.md:55,60`；`FIX-REPORT.md:68,70`；`NEXUS-MERGE-REPORT.md:117-118`；build15 已构建 | 统一更新到 1756/25/0.8.1(15)/nexus-ci 成功/真机待验 | grep 无旧口径 | 待修 |
| **R2-A-19** | 本地化检查器 | `localized` 候选仍含 raw literal；对 helper 转义 key 可能用 raw 匹配假绿（当前 DSH key 已修正） | **P2** | `tools/check_localization.py:633-640`；V-NEW-03 当前已修 | 对 `L10n/CoreL10n` 仅用 decoded runtime key 匹配；补测试 | catalog 字面 `\n` 必须报错 | 待修 |
| **R2-A-20** | 错误文案 | API 仍透传服务端 detail/error/HTTP 码；DSHWebSession/DSHPairing/DSHPreflight/DSHBridgeSupport 仍中文/技术直出；bootstrap 5xx 也走 offline | **P2** | `APIClient.swift:18-21,107-116`；`DSHWebSession.swift:61-98`；`DSHPairing.swift:191-205`；`DSHPreflight.swift:29-39`；`AppModel.swift:234-238` | 错误码→人话+动作；详情折叠；区分 offline/服务不可用 | 无英文码/堆栈/裸 URL 主提示 | 待修 |
| **R2-A-21** | 语音生命周期 | 无后台音频模式；无 AVAudioSession interruption/route 监听；无来电/锁屏/网络切换/通话重连；voice_rt 单进程内存态 | **P2** | `ios/project.yml`（无 UIBackgroundModes audio）；`HermesAudioSupport.swift:34-36,165-167`；`docs/19:162`；`HermesWorkspaceModel.swift:466-500` | 加 interruption/route/后台/重连 | 来电/锁屏/断网恢复不串音 | 待修 |
| **R2-A-22** | 语音权限 | 拒绝麦克风只显示文本错误，无“打开系统设置”动作 | **P2** | `HermesAudioSupport.swift:25-31,124-138`；`HermesComposerView.swift:63-65,265-270` | 错误条加“去设置” | 一键到设置返回可重试 | 待修 |
| **R2-A-23** | 启动/预热 | Nexus bootstrap 后顺序 onChatAppear；Hermes/DSH 懒加载；无预连接/预热；G1 首次慢 | **P2** | `AppModel.swift:209-230`；`HermesWorkspaceModel.swift:113-160`；`DSHWebSession.swift:437-456` | 启动后台预热最近 Hermes/DSH | 首次打开对话/DSH 无长时间空白 | 待修 |
| **R2-A-24** | 可维护性 | 巨型文件/职责重叠：AppModel 700+、HermesWorkspaceModel 1100+、DSHConsoleView 1000+、DSHWebSession 1200+、Models 1600+；三套 design/error/network | **P2** | `wc -l`；`DesignSystem.swift`/`HermesTheme.swift`/`DSHLegacyStyle.swift`；`HermesConnectionSheet` 双入口 | 拆 NexusDesignSystem/ConnectionCenter/DSHCoordinator | 新增功能只改一处状态源 | 待修 |


## 8. 技能清单打勾

- [x] 完整重读 `/opt/data/nexus-audit-skills/00-总则.md` 与 `/opt/data/nexus-audit-skills/03-奥特曼-易用性与融合.md`。
- [x] fetch 确认 `feat/nexus-hermes-dsh-merge` @ `6814539`、工作树干净；只读，未改代码/工作树/未提交/未推送。
- [x] 全双工通话：用户路径/状态机/同时说听/打断/AEC/VAD/后台/来电/路由/网络/权限/会话衔接/计时/挂断/落库/voice-live/voice_rt 逐条核查，含最小实现路径与风险。
- [x] 回复速度：连接、请求、首 token、渲染、TTS、端到端；给出主线程 IO/非流式/30ms 全量刷新等可量化项。
- [x] 全局毛玻璃：逐处列材质/模糊/半透明/叠层/与内容关系；仅 2 处 regularMaterial；判合格/不合格；参数改法。
- [x] DSH：入口唯一性、WebView 生命周期/进程被杀/白屏/登录态/隔离/内存、与 Chat/会话/设置边界、配对、术语。
- [x] 全局架构：三块数据流、状态归属、导航、单一事实源、启动、错误降级、可维护性；G1–G5 重走查；Nielsen 十条 + 真机重点 3 处。
- [x] 第一轮 A01–A20 + V-NEW 与 48 条统一表回填。
- [x] 统一问题表 R2-A-01..24（P0/P1/P2 分级、证据、改法、验收标准、状态=待修）。
- [x] 构建/IPA/CI/本地化/单测证据核对；明确真机/截图未做、给定 CI 日志路径缺失。
- [ ] 真机/模拟器/截图/麦克风扬声器 AEC 实测（未做；0 项真机）。

## 9. Top P0/P1 与结论

- **P0（1）**：R2-A-01 全双工通话未接入客户端（若 0.8.1 不承诺全双工，应明确降级口径为 P1，但不能继续称“全双工实现”）。
- **P1（5）**：R2-A-02 无 AEC/打断/同时说听；R2-A-03 DSH 1280 桌面可读性；R2-A-04 Hermes 默认 Gateway/OAuth/身份分裂；R2-A-05 G1 首次 5 步/DSH 配对 6+；R2-A-06 三状态所有者/DSH 双数据平面。
- **Top 3 必须修**：① 全双工通话（先决定“做真通话”还是“改口径只做听写/朗读”，做真则按 §1 最小路径 + 验收）；② AEC/打断/音频生命周期（AVAudioEngine voice processing + interruption/route/background + 流式 TTS/ASR）；③ 统一状态/连接与 DSH 可读性/WebView 超时（ConnectionCenter/单一事实源 + 1280 适配/加载超时 + G1 首次路径）。
- **P2 共 18 项**：见统一问题表；优先 TTS 流式、主线程 IO、Hermes 长会话刷新、DSH WebView 超时/内存、文档与检查器收尾。

**限制**：本次无真机/模拟器/截图/音频设备；构建证据来自 build15 IPA/verification/toolchain，未重跑；任务给定完整 CI 日志路径缺失；所有运行态结论需真机复核，未复验不得写“已验证”。
