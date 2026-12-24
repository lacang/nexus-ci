# 02 · SwiftUI 视图规格与状态绑定

- 目标平台：iOS 16+（`project.yml:4-5`），Swift 5；使用 `ObservableObject`/`@Published`（iOS 16 可用；不依赖 iOS 17 `@Observable`/`ContentUnavailableView`）。
- 包边界：`NexusHermesKitUI` 只依赖 `NexusHermesKit` + 设计系统（见 05）；**不依赖 `NexusCore.AppModel`**，不直接调用 `APIClient`/`URLSession`。
- 状态源：`HermesClient` 是唯一数据入口；视图不复制消息/会话/turn 状态。

## 1. 视图模型（`HermesWorkspaceModel`）

建议 `@MainActor final class HermesWorkspaceModel: ObservableObject`（`NexusHermesKitUI/State/HermesWorkspaceModel.swift`）：

```swift
@Published var status: HermesStatusSnapshot
@Published var diagnostics: HermesDiagnostics?
@Published var sessions: [SessionSummary] = []
@Published var activeSessionID: String?
@Published var messagesBySession: [String: [ChatMessage]] = [:]
@Published var turnStatesBySession: [String: TurnState] = [:]
@Published var pendingBySession: [String: [PendingInteraction]] = [:]
@Published var draftsBySession: [String: String] = [:]
@Published var expandedToolIDs: Set<String> = []
@Published var expandedReasoningIDs: Set<String> = []
@Published var searchText: String = ""
@Published var searchResults: [SessionSummary] = []
@Published var isSearching = false
@Published var connectionBanner: HermesConnectionBannerState = .none
@Published var transientNotice: HermesTransientNotice?
```

- `init(client: HermesClient, serverRegistry: HermesServerRegistry? = nil, capabilityService: HermesCapabilitiesService? = nil)`；P0 只有 `client`。
- `start()`：
  - 启动 `statusStream()` 任务 → 更新 `status`、`connectionBanner`。
  - 启动 `events()` 任务 → 事件已由 `HermesClient` 应用到 `messageStore`/`sessionStore`/`interactionStore`（`HermesClient.swift:580-678`）；模型只需 `await refresh(sessionID:)`。**每事件刷新要做 30ms 合并**：用 `Task` + `AsyncStream`/`Debouncer`，避免每 token 触发 SwiftUI 重绘；`message.complete`/`error`/`approval.*`/`session.*` 立即刷新。
  - 启动 `connectionStateStream()` 任务（可选；`status.connection` 已覆盖）。
  - 启动 `NWPathMonitor` → `client.setNetworkStatus(.online/.offline/.unknown)`。
  - 启动交互过期 ticker：仅当 `interactionStore.pending()` 非空时每 1s `client.expireInteractions()`；返回的 `timedOut` 显示 `approval.timeout.description` / `clarify.timeout.description`，**不自动回答**。
  - 首次 `refreshSessions()`；如果已有 active 会话则 `loadTranscript`。
- `refresh(sessionID:)`：并行读 `messageStore.messages(for:)`、`turnState(for:)`、`statusText(for:)`、`backgroundCompletions`、`interactionStore.pending(sessionID:)`、`sessionStore.runtime`、`catalog.sessions`；更新 `@Published`。读取的是 actor 快照，不能跨 await 假设一致。
- `connectionBanner` 计算（只由网/服/认证决定）：
  1. `status.network == .offline` → `.networkOffline`
  2. `status.connection == .failed` / `.disconnected` 且 `status.server == .unavailable` → `.serverUnavailable`
  3. `status.auth` 由 `lastError` 或 `HermesConnectionState.failed` 文案识别？core 无独立 auth 状态；用 `HermesDiagnostics.lastError`/`error.auth.expired` 触发；或 `connectionState.failed("...")` 含 401/403 → `.authExpired`（建议 core 补 `authExpired` 布尔/错误码，当前假设）。
  4. `connection == .reconnecting` → `.reconnecting(attempt,delay)`
  5. `server == .degraded` → `.degraded`
  6. 否则 `.none`。
  - **不要**在 banner 中显示 `generation/tool/background`；它们属于消息/工具/会话行。
- 动作方法（均 `async`，统一 `do/catch` → `HermesErrorPresenter`）：
  - `newSession()` → `client.createSession()`；成功后 `activeSessionID = summary.id`；push `.conversation`；失败 `sessions.new.failed`。
  - `openSession(_:)` → `client.switchSession(id)`（不中断其他会话）；更新 active；`loadTranscript`/`resumeSession`；失败 `error.*`。
  - `send(text:)` → `client.send(sessionID:text:clientMessageID:submissionID:)`；乐观消息由 `MessageStore` 产生；失败保留消息 `failed`，用户可 `retrySubmit`。
  - `stop()` → `client.stop(sessionID:holdQueue:)`；`TurnState.stopping` 保持到 `message.complete/error`；失败回滚。
  - `steer/redirect` → `client.steer/redirect`；ack 由 core 更新 `steerQueued/streaming`。
  - `cancelQueued(admissionID:)` → `client.cancelQueued`。
  - `answerApproval/answerClarify` → core 方法；`settledOther`/`timedOut` 不重试；`failed` 显示 `lastError`。
  - `editResend(messageID:newText:)` → 依赖 core `rewind`（见 06）；先 `mutateSession(operation:"rewind", payload:["target_message_id":...])`，成功后 `send`；失败 `chat.editResend.failed/unsupported`。
  - `retrySend(clientMessageID:)` → `client.retrySubmit`（复用同一 submissionID）。
  - `search(query:)` → 本地 `catalog.filtered` 立即显示；远程 `client.searchSessions` 防抖 300ms；失败保留本地结果 + `sessions.search.failed`。
  - `rename/archive/delete` → `client.renameSession/archiveSession/deleteSession`；成功后刷新 catalog；删除后若为 active，切回列表。
  - `reconnect()` → `client.reconnectNow()`；`refreshDiagnostics()` → `client.diagnostics()`。
- 错误呈现：`HermesErrorPresenter.map(error)` → `(key, args, retryable, detail)`；`NexusHermesError` 映射见 03。不要直接把 `error.localizedDescription` 当 UI 文案。

## 2. 根视图 / 导航

```swift
struct HermesWorkspaceView: View {
    @ObservedObject var model: HermesWorkspaceModel
    @State private var path: [HermesRoute] = []
    var body: some View {
        HermesSessionsView(model: model)
            .navigationDestination(for: HermesRoute.self) { route in ... }
            .sheet(item: $sheet) { ... }
    }
}
```

- `HermesRootView`：`NavigationStack { HermesWorkspaceView(model:) }`（独立入口/预览）。
- `ChatRootView` 集成：`case .hermes: HermesWorkspaceView(model: hermesModel)`（复用外层 NavigationStack；不要嵌套）。
- `HermesRoute`：`conversation(String)`、`search`、`sessionManage(String)`、`diagnostics`、`settings`、`models(String)`、`skills`、`mcp`、`plugins`、`automations`、`voice`、`attachments`、`notifications`、`liveActivity`、`about`。
- Sheet：`HermesServerAgentSwitcherView`、`HermesDiagnosticsView`（也可 push）、`HermesRenameSheet`、`HermesEditResendSheet`、`HermesAddServerSheet`。
- 根 toolbar：
  - leading：`HermesServerAgentChip`（显示当前 server host + connection state；点击 `.serverSwitcher`）。
  - trailing：搜索（`.search`）、新建（`newSession()`）、更多（诊断/设置/会话管理）。
- 会话页 toolbar：标题（`SessionSummary.title`，动态不翻译）；更多（重命名/固定/归档/删除/会话设置/诊断）；返回自动。

## 3. 会话列表（P0）

```text
HermesSessionsView
 ├─ HermesConnectionBanner (if banner != .none)
 ├─ HermesPendingBanner (if pendingCount > 0)
 ├─ ScrollView / List
 │   ├─ 空态: EmptyStateView("sessions.empty.title", "tray", "sessions.empty.description") + 新建按钮
 │   ├─ 错误: ErrorBanner("sessions.loadFailed") + 重试
 │   ├─ 加载: LoadingRow("loading.sessions")
 │   └─ ForEach(filteredSessions)
 │       └─ HermesSessionRow(summary, running, needsYou, pendingCount, backgroundCount)
 │           └─ contextMenu: 重命名/固定/归档/删除
 └─ toolbar
```

- 数据：`model.sessions`（`catalog.sessions`）；过滤 `catalog.filtered(query: searchText, includeArchived: false)`；`running` 取 `turnState.isRunning || summary.running`（`summary.running` 是服务端快照，不能当本地计时）；`needsYou` 取 `interactionStore.pending(sessionID:)` 非空；`background` 取 `messageStore.backgroundTaskIDs`（有则徽标）。
- 行内容：标题（动态）、预览（动态，单行）、模型（动态）、更新时间（`RelativeDateTimeFormatter`，动态）、状态 pill（运行中/需要你处理/已固定/已归档）、待处理数量。
- 空态：无会话 → `sessions.empty.*`；无搜索 → `sessions.search.noResults`；未连接 → `sessions.noServer` + 诊断/重试（但不要隐藏已缓存列表）。
- 下拉刷新 → `refreshSessions()`；错误重试真实调用 `refreshSessions()`，不是只关 banner。
- 新会话：`+` → `newSession()`；创建中按钮禁用/显示 `sessions.new.title`；成功后 push 会话；失败保留列表并提示 `sessions.new.failed`。
- 搜索：根 `.searchable` 或搜索按钮；本地过滤即时；提交后调用远程 `searchSessions`；显示 `sessions.search.searching`；失败保留本地结果 + 错误行。
- 待处理 banner：`sessions.pendingApprovals`/`pendingQuestions` 计数；点击滚动/筛选到对应会话（可跳转到第一个待处理会话）。
- 无障碍：行 `a11y.sessionRow` + 状态；按钮 labels；动态字体。

## 4. 对话页（P0）

```text
HermesConversationView
 ├─ HermesConnectionBanner (if any)
 ├─ HermesSessionStatusStrip (title/running/needsYou/pending; 可选)
 ├─ ScrollViewReader { ScrollView {
 │    LazyVStack(spacing: NexusSpace.md) {
 │      if hasOlder { Button("chat.loadOlder") / ProgressView }
 │      ForEach(messages) { HermesMessageRow(message, state, tools, actions) }
 │      if pendingApproval != nil { HermesApprovalCard }
 │      if pendingClarify != nil { HermesClarifyCard }
 │      Color.clear.frame(height: 1).id("bottom")
 │    }
 │  }}
 ├─ HermesScrollToBottomButton (if !isNearBottom && hasNewContent)
 ├─ HermesQueuePanel (if queue non-empty)
 └─ HermesComposerView (safeAreaInset bottom)
```

- 消息来源：`model.messagesBySession[sessionID] ?? []`；`model.turnStatesBySession[sessionID] ?? .idle`；`model.pendingBySession[sessionID]`。
- 空态：无消息且 turn idle → `chat.empty.title/description`；离线时追加 `chat.empty.offline`；**不要**显示假 streaming。
- 顶部状态条：`TurnState` 映射（submitting/admitted/queued/streaming/toolRunning/waitingInput/steerQueued/stopping/stopped/completed/interrupted/failed）；用 `StatusPill` + 文字；不显示“已连接”当生成状态。
- 连接断开：保留消息与草稿；banner 显示；发送按钮可用但会进入失败/待发送；**不要清空消息**；重连后 `refresh` 合并，显示 `chat.reconnected.reconciled`（一次性）。
- 会话切换：`openSession` 只改 active；其他会话的流/草稿/滚动位置保留在 `draftsBySession`/`expandedToolIDs`；`messagesBySession` 按 session 隔离；**不得**把 A 的 delta 写入 B（core `MessageStore` 已按 session 隔离；UI 不要用“当前消息数组”）。
- 分页：`client.loadTranscript(sessionID:cursor:)`；初始 `hasOlder` 为 `TranscriptPage.hasMore`；加载更早时显示 `chat.loadingOlder`；失败 `chat.loadFailed` + 重试；不要用全量 `messages` 覆盖当前 live tail（core `mergeTranscriptMessages` 已处理；UI 只刷新 store）。
- 滚动：见 §8。

## 5. 消息行（P0）

```text
HermesMessageRow(message: ChatMessage)
 ├─ role == .user
 │   ├─ 文本气泡（NexusAccent.opacity(0.14)）
 │   ├─ attachments chips
 │   ├─ status row: pending/sent/failed/interrupted + retry/copy
 │   └─ context menu: 复制/编辑并重发/重试发送
 ├─ role == .assistant
 │   ├─ reasoning disclosure (if reasoning/thinking non-empty)
 │   ├─ 文本（MarkdownText 基础；P1 HermesMarkdownText 表格/链接）
 │   ├─ tool timeline (if toolCalls non-empty)
 │   ├─ error row (if error != nil): message + retry/dismiss
 │   ├─ footer: time/model/interrupted/copy
 │   └─ background completion card (if isBackground/BackgroundCompletion)
 └─ role == .system
     └─ 灰色说明（approval timeout、错误、状态变更）
```

- `MessageLifecycle` 映射：`pending`→`chat.sending`；`sent`→`chat.sent`；`streaming`→`message.status.streaming`；`completed`→无/`message.status.completed`；`failed`→`chat.notDelivered`/`chat.sendFailed`；`interrupted`→`chat.interrupted`。
- 失败消息：保留文本与附件；显示 `chat.notDelivered` + `chat.retrySend`；`retrySubmit` 复用 `clientMessageID`/`submissionID`；成功前不追加新气泡；**失败消息不得永久钉住不消失**（成功/替换后清除 failed 状态，由 core `markSubmissionAcknowledged` 处理）。
- `message.error`：显示 `chat.error` + `chat.error.detail`（可展开）；`error` 不混入正文；不把错误当 assistant 文本。
- `isInterim`：用较浅背景/“中间回复”标签；不显示最终操作 footer；与最终 bubble 相同文本由 core 折叠（UI 不自己合并）。
- `isBackground`/`backgroundCompletions`：单独“后台任务”卡；`chat.background`；不占当前 turn 气泡；不显示假进度。
- 长文本/代码：`MarkdownText` 已支持围栏代码+复制（`DesignSystem.swift:329-372`）；P0 可复用；P1 换 `HermesMarkdownText` 支持表格/链接/图片；超长代码横向滚动；复制用本地化 label。
- 附件：P2 前不显示附件按钮；已有 `message.attachments` 用只读 chip（动态名称/类型，不翻译）；P2 接预览/下载/分享。
- 操作：复制（`chat.copy`/`chat.copied`）、编辑重发（仅 user 且有 `serverMessageID`）、重试发送（failed user）、工具失败“让智能体重试”。
- 无障碍：`a11y.messageStatus`；状态不能只靠颜色；VoiceOver 读角色/状态/工具摘要。

## 6. 工具时间线（P0）

```text
HermesToolTimelineView(toolCalls: [ToolCallState])
 ├─ header: "tool.timeline.title" + count + collapse/expand
 ├─ ForEach(toolCalls) { HermesToolRow }
 │   ├─ leading icon by phase (generating/running/completed/failed/cancelled)
 │   ├─ name (verbatim; tool name is identifier)
 │   ├─ phase pill: tool.generating/running/completed/failed/cancelled/awaitingApproval
 │   ├─ summary/preview (dynamic; 1-2 lines)
 │   ├─ progress: only if fraction != nil → ProgressView(value:) + `tool.progress.percent`; if only progressMessage → text, no fake percent
 │   ├─ expand: args/result/error; copy buttons
 │   └─ failed: `tool.failed.note` + "tool.retry" (sends a new user prompt)
 └─ empty: hide section (not "0 tools" noise)
```

- `ToolPhase.generating`：显示为“准备工具调用…”状态行，不创建工具行（core `MessageStore` 可能保留 `ToolCallState` with generating；UI 可将其显示为 header 状态，不显示 args/result）。
- `ToolCallState.progress`/`fraction`：只在有服务端值显示；无值不显示进度条；不按时间估算。
- `failed`：红色/警告色 + `tool.failed.note`；**不要**显示“已完成”；`tool.retry` 只发送“请重试上一步”新消息（`client.send`），不调用不存在的 tool retry API；确认对话框/提示 `tool.retry.hint`。
- `completed`：默认折叠，显示结果摘要；展开可复制；长结果用 `tool.result.truncated` + 展开。
- 等待审批：工具行显示 `tool.awaitingApproval`；审批卡单独显示；不显示“运行中”。
- 安全：`args`/`result` 中可能含路径/token；UI 只显示核心提供的 `preview`/`summary` 或展开后的文本；不额外请求/拼接隐藏字段；复制前提示可能包含敏感信息（`tool.sensitive`）。
- 历史回看：`ChatMessage.toolCalls` 来自 `MessageStore` 历史；不丢工具行；`message.complete` 后仍可展开。

## 7. 审批 / 追问卡（P0）

### 7.1 审批

```text
HermesApprovalCard(item: PendingInteraction, approval: ApprovalRequest)
 ├─ header: "approval.title" / "approval.title.named" + expires countdown
 ├─ command/description/kind-specific (path/host/label)
 ├─ jobs list (if any; read-only; no include unless core exposes index)
 ├─ buttons from approval.choices:
 │   once→approval.allowOnce; session→approval.allowSession; always→approval.alwaysAllow; deny/reject→approval.deny
 ├─ deny reason TextField (optional)
 ├─ error row (approval.failed / approval.alreadyResolved / stale)
 └─ submitting: disable + approval.submitting
```

- **不要硬编码四个按钮**：按 `ApprovalRequest.choices` 渲染；未知 choice 显示原始字符串（动态、不翻译），但已知值用 key。若 `choices` 为空，显示 `approval.deny` + 取消。
- `allowPermanent`/`smartDenied`/`why` 目前 `ApprovalRequest` 没有；不要显示“始终允许”除非 `choices` 包含 `always`。`ApprovalRequest.kind` 用于 `access/network/schedule` 的标题/描述；未知 kind 显示 `approval.title`。
- 倒计时：`TimelineView(.periodic(from: .now, by: 1))` 用 `expiresAt`；<=0 → `approval.expired`；同时触发 `expireInteractions`（模型 ticker）。**不自动回答**。
- 提交：`answerApproval(id:choice:reason:)`；成功后由 `InteractionStore` 移出 pending；失败显示 `lastError`/`approval.failed`，保留卡；`already_resolved`/`conflict` → `approval.alreadyResolved`，清卡。
- 断线：卡保留；提交按钮禁用或点击后显示 `error.notConnected`；重连后卡仍在（core `open_requests`/store 恢复）。
- 多端：另一端回答 → `InteractionStore.settle` 移除卡；UI 可显示一次性 toast `approval.alreadyResolved`（若本地正在提交并收到 conflict）。不要重复提交。

### 7.2 追问

```text
HermesClarifyCard(item: PendingInteraction, clarify: ClarifyRequest)
 ├─ header: "clarify.title" + pending count
 ├─ ForEach(questions) { question/qid/choices/multiSelect/free text }
 ├─ buttons: clarify.submit / clarify.skip / clarify.cancel
 └─ error/submitting
```

- `ClarifyQuestion.choices` 是 `[JSONValue]`；只渲染 string values；空 choices → 自由文本；`multiSelect` → 多选（`Set<String>`），提交 `.array`；单选提交 `.string`；答案 key 用 `qid`（缺省用 `question`/`"answer"`）。
- 多个问题：收集所有答案；未答必答题（有 choices 且 required? core 无 required 字段）→ 不阻塞；提交时把已填的 `answers` 传入；空答案用 `clarify.required` 提示。**不要**伪造 `clarify.lock` 顺序；core 负责 `clarify.respond`/legacy。
- 跳过：`answerClarify(answers: [:], outcome: "skipped")`（或 core 提供的 skip 方法）；清卡；不把“跳过”当回答。
- 超时：`clarify.timeout`/`clarify.timeout.description`；不自动回答。
- 断线/重连：卡保留；提交失败 `clarify.failed`；`already_resolved` → `clarify.alreadyResolved` 清卡。

## 8. Composer / 队列 / 停止 / 引导（P0）

```text
HermesComposerView
 ├─ HermesQueuePanel (if queued entries; paused/resume/cancel/steer/edit)
 ├─ HStack(alignment: .bottom):
 │   ├─ attachment button (P2; disabled/hidden P0)
 │   ├─ HermesComposerTextView (TextEditor + placeholder; max height 160)
 │   ├─ mic button (P2; hidden P0)
 │   └─ send/stop button
 └─ footer: busy mode / hint (chat.stop.hint when running; help.queue when queued)
```

- 输入：`TextEditor` 包装（`UIViewRepresentable` 或 SwiftUI `TextEditor`）保证 IME marked text、多行、动态高度、无自动发送；占位符用 `chat.placeholder` overlay。**不要**用 `onChange` 自动发送；只有用户点发送才提交（避免 M1 #175714 composer 闪烁发送半截草稿）。发送按钮在文本 trim 为空且无附件时禁用。
- 发送：调用 `model.send(text:)`；乐观消息由 core `appendOptimisticUser`；发送中按钮变为 Stop（若 `turnState.isRunning`）或禁用；发送失败保留文本/消息，显示重试；不要清空草稿直到服务端 ack 或失败（按 core 状态）。
- Stop：`turnState.isRunning` 时显示 Stop（`chat.stop`）；点击 `model.stop()`；`stopping` 状态显示 `chat.stop.stopping`；失败 toast `chat.stop.failed` + `chat.stop.retry`；Stop 只停 turn（`chat.stop.hint`）；后台继续。
- 忙碌时发送：`display.busy_input_mode` 若 core 暴露（目前未暴露）；P0 默认按 `client.send(queued: nil)`，由服务端 busy 语义决定；UI 提供 `chat.queue`/`chat.steer`/`chat.redirect` 选择（若 `TurnState.isRunning`）：
  - 默认 Enter 发送 → `send`；若 core/服务端返回 queued，则消息状态 `queued`，`chat.queued`。
  - 用户点“引导” → `steer`；点“打断并重定向” → `redirect`；结果按 ack 更新；失败 `chat.steer.failed`。
  - `cancelQueued` 取消排队；`resume` 不在 core（`prompt.resume_queue` 未封装）；P0 不显示“继续发送”按钮，除非 core 补 API；仅显示 `chat.queue` 状态。**注意**：M2 官方有 `prompt.resume_queue`，core 目前无；列入依赖。
- 队列：`ChatMessage.status == .queued` 或 `TurnState.queued` 显示 `chat.queued.count`/`paused`；没有 `admissionID` 列表时不要显示假队列操作；core `cancelQueued` 需要 admissionID，`ChatMessage.admissionID` 可能为空 → 只有有 id 时才显示取消。
- 编辑重发：见 06；`HermesEditResendSheet`；依赖 core rewind；失败提示。
- 键盘/滚动：见 §9。

## 9. 键盘、滚动、底部安全区

- 使用 `ScrollViewReader` + `LazyVStack`；底部锚点 `Color.clear.frame(height: 1).id("bottom")`。
- 自动滚动条件：用户发送新消息、且 `isNearBottom`；流式生成时若 `isNearBottom` 跟随；用户上滑后**不强制**滚底，显示 `HermesScrollToBottomButton`（`chat.scrollToBottom` / `chat.newMessages`）。
- 检测 `isNearBottom`：底部 anchor 的 `GeometryReader` 与 `scrollView` 坐标空间比较（阈值 80pt）；或 `onScrollGeometryChange` 仅 iOS 18，不可用；用 preference key。
- 键盘：`.safeAreaInset(edge: .bottom) { composer }`；`.scrollDismissesKeyboard(.interactively)`；`@FocusState`；键盘出现/聚焦时若 `isNearBottom` 滚底；输入框不遮挡；`ignoresSafeArea(.keyboard)` 不用（会遮挡）。
- 小屏/横屏：composer 最大高度 160；多行输入时列表高度自适应；不把发送按钮挤出屏；`NexusSpace.sm` 间距。
- 加载更早：顶部插入消息时保持当前可视位置（`ScrollViewReader` + 记录首个可见 id），避免跳到顶部。
- 长会话：`LazyVStack`；只渲染可见行；`messages` 分页；不要一次性 `VStack` 全量。

## 10. 连接横幅 / 诊断（P0 横幅、P1 页面）

`HermesConnectionBanner` 变体：
- `.networkOffline`：`error.network.offline` + “重试” (重新检测网络/重连) + 诊断；不显示服务器错误。
- `.serverUnavailable`：`error.server.unreachable`/`error.server.unavailable` + `diagnostics.reconnect` + 诊断；保留缓存。
- `.authExpired`：`error.auth.expired` + `account.signIn`（跳现有登录）；不清空缓存。
- `.reconnecting(attempt,delay)`：`status.connection.reconnectingAttempt`；不显示“离线”（网络可能正常）。
- `.degraded`：`status.server.degraded`；不阻断已加载内容。
- `.none`：不显示。
- 认证/版本错误由 `NexusHermesError` 分类；`error.version.unsupported` 给更新提示；不要显示“未知错误”。

`HermesDiagnosticsView`（P1）：
- 顶部 `StatusPill` + `diagnostics.title`；刷新/复制/重连按钮。
- 六态分块：连接（`status.connection`）、网络（`status.network`）、服务器（`status.server`）、进行中请求（`inFlightRequests`）、模型生成（`modelGeneration`）、工具执行（`toolExecution`）、后台任务（`backgroundTasks`）；每块独立，不合并。
- 详情：route mode（legacy/canonical）、ready payload 摘要（仅标志位，不显示原始大对象）、capabilities（key 数量/名称，不显示 token）、replay epoch、watermarks（session id 前 8 位 + seq）、pending interactions（kind/session/state，不显示参数正文）、attached sessions、lastError（截断/脱敏）。
- 复制：只复制上述脱敏字段；使用 `diagnostics.sensitiveNote`；不复制 `readyPayload` 全量/任何 token/ticket/消息正文。
- 空/错误/加载：`diagnostics.noData`/`loading.diagnostics`/`diagnostics.loadFailed` + 重试 `client.diagnostics()`。
- 不要显示“模拟”数据；不可用项显示 `diagnostics.unsupported`。

## 11. 设置/管理页通用模式（P1/P2）

- `HermesSettingsView`：`List` 分组；每行 `HermesSettingsRow(icon,title,subtitle,status)`；未实现能力显示 `capability.unavailable.*` 或隐藏（不要假入口）；点击 push。
- 能力页（模型/Skills/MCP/插件/定时/记忆）：`SectionTitle` + `List` + 空态/加载/错误；操作中行内 `ProgressView`；失败 `ErrorBanner` + 重试；不伪造成功。
- 服务器/智能体切换：`List` 服务器 section + 智能体 section；当前行 `StatusPill("当前")`；连接中/失败行内状态；添加/编辑 sheet；删除确认；当前服务器不可用仍可查看/切换。多服务器/智能体 API 未就绪时只显示当前项 + `capability.unavailable`，不显示假列表。
- 通知/实时活动：权限状态、类别开关、来源 picker、测试按钮；权限被拒 → `permission.notifications.*` + 打开系统设置；实时活动设备不支持 → `notifications.liveActivity.unsupported`。

## 12. 动效、触觉、可访问性

- 动画仅用于状态过渡/列表插入/滚动；不做假进度动画；工具运行中可用系统 `ProgressView`（indeterminate）仅表示“运行中”，不显示百分比除非有 `fraction`。
- 触觉：发送成功/停止/审批提交/错误用 `Haptics`；不要过度。
- Dynamic Type：用 `NexusFont` 的 text styles；避免固定高度截断；关键按钮可换行；工具/审批卡在 AX 字号下纵向排布。
- VoiceOver：所有图标按钮有 `a11y.*` label；状态用文字+图标（不仅颜色）；工具行读 name/phase；审批/追问读标题/问题；列表行读标题+状态。
- Reduce Motion：关闭非必要动画；滚动仍可用。
- 中文布局：按钮预留“未送达 · 重试”“正在等待你的审批”等；避免英文长串硬塞；代码/工具名可横向滚动。
- 深色模式：使用现有动态色；不要硬编码白/黑；`nexusCodeBackground`/`nexusSurface`。
- 无官方资产：仅 SF Symbols/系统图标/现有 Nexus 颜色；不复制官方 logo/截图/图标。

## 13. 建议文件树（`NexusHermesKitUI`）

```text
NexusHermesKitUI/
  Package.swift
  Sources/NexusHermesKitUI/
    HermesRootView.swift
    HermesWorkspaceView.swift
    State/HermesWorkspaceModel.swift
    State/HermesErrorPresenter.swift
    State/HermesConnectionBannerState.swift
    Components/HermesConnectionBanner.swift
    Components/HermesStatusStrip.swift
    Components/HermesServerAgentChip.swift
    Components/HermesStateViews.swift
    Components/HermesScrollToBottomButton.swift
    Sessions/HermesSessionsView.swift
    Sessions/HermesSessionRow.swift
    Sessions/HermesSessionSearchView.swift
    Sessions/HermesSessionManagementView.swift
    Conversation/HermesConversationView.swift
    Conversation/HermesMessageList.swift
    Conversation/HermesMessageRow.swift
    Conversation/HermesMarkdownText.swift
    Conversation/HermesToolTimelineView.swift
    Conversation/HermesToolRow.swift
    Conversation/HermesComposerView.swift
    Conversation/HermesQueuePanel.swift
    Interactions/HermesApprovalCard.swift
    Interactions/HermesClarifyCard.swift
    Diagnostics/HermesDiagnosticsView.swift
    Settings/HermesSettingsView.swift
    Settings/HermesServerAgentSwitcherView.swift
    Settings/HermesModelPickerView.swift
    Settings/HermesSkillsView.swift
    Settings/HermesMCPView.swift
    Settings/HermesPluginsView.swift
    Settings/HermesAutomationsView.swift
    Settings/HermesMemoryView.swift (optional)
    Voice/HermesVoiceView.swift
    Attachments/HermesAttachmentPicker.swift
    Attachments/HermesAttachmentPreview.swift
    Notifications/HermesNotificationsView.swift
    Notifications/HermesLiveActivitySettingsView.swift
    Resources/Localizable.xcstrings
  Tests/NexusHermesKitUITests/
```

- `Package.swift`：`NexusHermesKitUI` target 依赖 `NexusHermesKit` + 设计系统（见 05）；resources 放 `Localizable.xcstrings`；`defaultLocalization: "zh-Hans"`（现有 `Package.swift` 已有）。
- 不把 SwiftUI 代码放进 `NexusHermesKit`（保持 Foundation-only；`Package.swift` 注释明确）。
