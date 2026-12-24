# 02 · 事件处理：信封、seq、重放、恢复与合并

- 证据：`apps/shared/src/gateway-events.ts`、`apps/shared/src/json-rpc-gateway.ts`、`apps/shared/src/json-rpc-channel.ts`、`apps/desktop/src/lib/gateway-events.ts`、`apps/desktop/src/app/session/hooks/use-message-stream/gateway-event/*`、`apps/desktop/src/app/session/hooks/use-message-stream/{segment-identity,index,collapse-duplicate-final}.ts`、`apps/desktop/src/lib/chat-messages/tool-parts.ts`、`apps/desktop/src/app/session/hooks/use-session-actions/*`、`apps/desktop/src/api/canonical-protocol.ts`。

## 1. 信封与按 session 分发

### 1.1 信封

- 一帧 `event` notification 的 `params` 是 `GatewayEvent`：`type` 必填；`payload?`；`session_id?`；`seq?`（每 session 单调）；`replay_epoch?`；client-local `replayEpoch?`/`replayed?`/`connectionId?`/`profile?`；canonical 还带 `authority_epoch?`、`execution_generation?`、`admission_id?`（`apps/shared/src/gateway-events.ts:57-83`）。
- `seq` 只由服务端 `tui_gateway/event_replay.py::_stamp_event` 打，session-less 广播没有 seq（`gateway-events.ts:78-81` 注释）。
- `replay_epoch` 有两种身份：进程级（`gateway.ready`）和会话级（canonical 每 session）。客户端分别存 `replayEpoch` / `replayEpochBySession`；**会话级 epoch 只用于该 session 的 cursor，进程级 epoch 变化会清掉非会话级 cursor**（`json-rpc-gateway.ts:1183-1220`、`:1251-1261`）。
- 事件 `type` 不是固定白名单；客户端按 handler 族分发，未知 type 落到 wildcard/丢弃（`GatewayEventHub` 按 type + `*`；`json-rpc-gateway.ts:107-142`）。

### 1.2 按 session 路由

- `resolveGatewayEventSessionId`（`apps/desktop/src/lib/gateway-events.ts:168-242`）：
  1. 显式 `session_id` 永远优先；若事件是 `error`/`message.complete` 则退休该 session 的主动 stream pin。
  2. `subagent.*` 必须带 `session_id`；缺失直接丢（`gatewayEventRequiresSessionId`，`:67-69`、`:189-195`）。
  3. 无 session_id 的 `message.start` 归当前活跃 session，并为它加 pin（`:198-208`）；同 session 不重复加。
  4. 其他 unscoped stream 事件按 pin 归属；多个并发的 stream 时，如果 focused session 也在流中，归 focused；如果 focused 空闲，**无法判断就丢**，不猜（`:139-159`、`:220-241`）。
  5. 非 stream 的 unscoped 事件归当前 active session（`:211-217`）。
- `UNSCOPED_STREAM_EVENT_TYPES` 列表含 `message.start/delta/interim/complete`、`reasoning.*`、`thinking.delta`、`tool.start/complete/progress/generating`、`clarify.request`、`sudo.request`、`secret.request`、`status.update`、`browser.progress`、`error`、`connection.request` 等（`lib/gateway-events.ts:26-51`）。
- 路由后立即做 **execution generation fence**：`acceptExecutionEvent` 拒绝旧 generation/旧 epoch 的迟到帧；被接受的新 start/snapshot 会清掉上一执行的 `interrupted` latch（`gateway-event/index.ts:115-149`）。
- **迟到 straggler 丢弃**：无显式 session、非 pinned、属于 unscoped stream 的事件，若归属 session 当前没有 live turn（`awaitingResponse/busy/streamId/sawAssistantPayload` 全无），直接丢，避免把上一个 turn 的尾部画进新会话（`gateway-event/index.ts:244-267`）。
- `fromActiveSource` 用 `(connectionId, profile)` 复合作用域比较，不能只比 profile：每个连接都有 `default`（`gateway-event/index.ts:210-219`）。多连接/多 profile 必须带 `connectionId`/`profile` 标签。
- 事件处理器顺序固定：lifecycle → freeTier → onboarding → sessionInfo → deferredPick → sessionUpdated → control → messageStream → toolProgress → toolEvent → inputRequest → desktopBridge → pluginCard → status；第一个返回 true 的消费（`gateway-event/index.ts:89-104`、`:312-317`）。
- 每个被归属的事件在 `finally` 里 `noteSessionEvent`、`retireTurnToolProgress`、`recordStreamedItems`（`:318-327`）；即使事件不改变状态也证明 session 还活着（`:319-322` 注释）。

### 1.3 事件族与消费者

| 族 | 触发/内容 | 行为 |
|---|---|---|
| lifecycle | `session.created/updated/ended`、`session.replay_gap` 等 | 会话列表刷新；replay_gap 触发权威 re-resume（`lifecycle.ts:338-383`） |
| sessionInfo | `session.info` 等 | 模型/标题/cwd/usage 等；30ms 合并 config refresh（`gateway-event/index.ts:171-194`） |
| messageStream | `message.start/delta/interim/complete`、`reasoning.*`、`thinking.delta`、`moa.*` | 流式气泡、interim 封口、完成/失败、usage（`message-stream.ts`） |
| tool | `tool.generating/start/progress/complete`、`todo.updated`、`subagent.*` | 工具行归并、进度 annotation、subagent 行、后台进程刷新（`tools.ts`） |
| inputRequest | `approval.request`/`clarify.request`/`*.settled`/`request.cancel`/`connection.request` | 审批/追问卡、取消、凭据卡（`input-requests.ts`） |
| server requests | legacy `approval`/`clarify`/`sudo`/`secret`/... | 服务端直接发 JSON-RPC request，handler 返回响应（`server-requests.ts`） |
| status | `notification.show/clear`、`status.update`、`review.summary`、`background.complete`、`error` | toast/错误卡/完成通知/清理 prompt（`status.ts`） |

## 2. seq 去重、水位与重放

### 2.1 水位

- `lastSeenSeq: Map<sessionId, number>`；`recordSeq(event)` 仅在 `seq > prev` 时 `advanceCursor`（`json-rpc-gateway.ts:738-755`）。
- `advanceCursor` 把 session 移到 Map 尾部（最近推进），超过 `REPLAY_CURSOR_MAX=256` 时淘汰最旧（跳过正在 replay 的），并 `dispatchEvent({type:'session.replay_gap', session_id, payload:{replay_epoch,latest_seq}})`；**淘汰不静默**（`json-rpc-gateway.ts:182-189`、`:757-774`）。
- `dispatchIfNewer`：`seq <= prev` 直接丢；`seq` 非数/无 seq 则直发（无顺序契约）；有 session 时先 adopt 会话 epoch（`json-rpc-gateway.ts:1159-1181`）。重放帧也走这条路（`...event, replayed:true`）。
- `getSeqWatermarks()` 暴露快照；`sessionReplayBarrier(sessionId)` 让历史读等待该 session 的 replay 与 parked live 帧；socket 未 OPEN 但有 watermark 时返回 `false`（`json-rpc-gateway.ts:776-803`）。

### 2.2 重连重放：hold + since / fold

- socket open 时 `startReplay()`：
  - 若 `replay=false`、已有 hold、或没有水位 → 不重放（`json-rpc-gateway.ts:843-846`）。
  - 否则 `armReplayHold()`：为每个 watermark 会话建 `{events:[], promise}`，`replayHold` 置位，`replayGeneration++`（`:843-866`）。
  - 若该 backend 之前 ready 广告过 `resumed_handshake`（`helloBackendUrl === dialedUrl`）：`deferredReplay=generation`，等 ready 后由 `client.hello` 的 `per_session_replay` 填；10s 没 ready 则 `fanOutDeferredReplay`（`:818-837`）。
  - 否则立刻 `fetchHeldSessions`：每 session 发 `session.events.since`（`:868-874`）。
- **live 帧 race 处理**：`handleEvent` 先看 `replayHold` 是否有该 session 且帧带 seq；有则把帧 push 到 hold 的 `events`，不 dispatch；否则 recordSeq + dispatch（`json-rpc-gateway.ts:721-735`）。这防止 live 帧先到导致 replay 重复或水位提前把 gap 事件跳过。
- `fetchSessionReplay`：`session.events.since` params `{session_id, last_seen, replay_epoch?（仅会话级 epoch）}`，超时 10s；失败**不向用户报错**（best-effort，下次重连再试）；`not_found` 清 cursor/epoch（`:1064-1105`）。
- `applyReplayWindow`（`:1018-1062`）：
  1. `window.error`：`not_found` 清 cursor；其他错误保留 cursor（下次再试），不 dispatch。
  2. `applyReplayEpochs`：若 `window.snapshot_required === true`，**删 cursor + 删会话 epoch + 发 `session.replay_gap`**，返回 true（不 dispatch 窗口）；会话级 epoch 变化只清该 session；legacy 进程 epoch 变化清非会话级 cursor（`:1107-1145`）。
  3. `window.truncated === true`：不画任何事件，`skipTruncatedWindow` 把 cursor 推到 `max(prev, latest_seq, seqs)`，让等待的历史读用权威 transcript 重同步；parked live 帧仍会在 hold flush 时 dispatch（`:1035-1046`、`:1147-1157`）。
  4. 否则逐 event `dispatchIfNewer({...event, replayed:true})`；若 handler 同步作废 socket，generation 变化即停（`:1048-1061`）。
- `flushReplayHold`：按 seq 顺序 `dispatchIfNewer`，finally 里删 hold、resolve(true)；handler 抛异常也释放（`:1222-1249`）。
- `applyHelloFold`：对 `per_session_replay` 的每个窗口 `applyReplayWindow`，最后 flush 仍 held 的会话；缺 window 也 flush（`:951-1011`）。`open_requests` 由 channel 在 `client.hello` resolve 前投递（`json-rpc-channel.ts:722-729`）。
- `adoptReplayEpoch`（进程级）：首次记录；变化时清所有非会话级 cursor，撤销当前 replay hold；把已收到的 live 帧按 `dispatchIfNewer` 重新发一遍（不丢已验证的 live 帧），等待中的历史读继续用 REST（`:1183-1220`）。
- 单测：`apps/shared/src/json-rpc-gateway-replay.test.ts:62-819` 覆盖 watermark、重放、truncated、snapshot_required、cursor 淘汰、epoch；`json-rpc-gateway-handshake.test.ts` 覆盖折叠/回退/并发帧/截断/拒绝/`open_requests`。

### 2.3 `snapshot_required` / `replay_gap` 的消费者

- `session.replay_gap` 到达 `lifecycle.ts:338-383`：仅当受影响 session 是当前 active 且 owner 匹配，调用 `requestSessionResume(storedSessionId, owner, {authoritativeSnapshot:true})`；如果是 tile，则 `resumeTile(..., {authoritativeSnapshot:true})`。**不是清空屏幕，是拿权威快照重画**。
- 因为 `session.replay_gap` 可能来自 cursor 淘汰（不知道 seq 是否真的丢），消费端仍要以 `session.resume` 为准；服务端若返回 `snapshot_required`，客户端已清 cursor，下一次 live 帧会重新建立。
- `event.replayed` 用于避免重放事件重复触发一次性效果：例如 onboarding、native 通知、review 入场动效都检查 `!event.replayed`（`tools.ts:138`；`approval-request.ts:73`；`server-requests.ts:297-306`；`status.ts:131-135`）。

## 3. `session.resume` / `session.activate` 与 inflight/open_requests 合并

### 3.1 两个入口

- **`session.activate`**：暖缓存重绑“已活的 session”到当前 socket；Desktop 在切换/重连时优先用 `session.activate`（`use-session-actions/index.ts:1300-1559`），canonical 把 `session.activate` 映射成 `session.resume` wire（`canonical-protocol.ts:386-388`），加 `source:'desktop'`、`omit_messages` 处理（`:484-491`）。
- **`session.resume`**：冷启动/首次打开/权威重读；返回完整 snapshot（`session.resume` 参数与结果见 `gateway-contract.generated.ts:3705-3755`）。canonical `CanonicalSnapshot` 带 `running`、`pending`、`prompts`、`queue_held`、`revision`、`execution_generation`、`open_requests`、`pending_connection`、`todo_state`（`:5805-5868`）。
- 冷 resume 同时做 REST transcript prefetch 与 RPC：`Promise` 并发；REST 可以先画，`session.resume` 返回后再用 `messages_omitted`/`inflight`/`queued` 补 live tail；`messages_omitted` 时 `messages` 是“未返回”，不是空（`use-session-actions/index.ts:1855-1948`、`:1432-1444`）。
- **单飞**：`singleFlightSessionResume` 按后端+stored id 合并并发 resume；防止多次切换/预取同时发多个 `session.resume`（`single-flight-resume.ts:1-16`；`index.ts:1870-1878`）。
- **replay barrier**：暖切时先 `pendingSessionReplay(cachedRuntimeId)` await，再做 `session.activate`；历史读也要等 replay barrier，避免 REST 与 replay 重复（`index.ts:1346-1359`；`resume-barrier-reread.ts`）。

### 3.2 snapshot 里有什么、怎么合并

- `SessionResumeResult` 字段：`messages`、`info`、`stored_session_id`、`messages_omitted`、`running`、`turn_started_at`、`inflight`、`queued`、`pending_approval`、`open_requests`、`pending_connection`、`todo_state`（`gateway-contract.generated.ts:3717-3740`）。
- `inflight`：`assistant?`、`streaming?`、`user?`、`display_kind?`、`corrections?`、`correction_offsets?`、`error?`、`status?`、`error_surface?`（`:3742-3755`）。
- `queued`：`{user: string}`（`:3764-3766`）。
- `open_requests`：`[{id, method, params}]`；`pending_connection` 带 `op_id/seq/deadline_at/timeout_seconds/targets`（`:3757-3770`）；`auto_continue` 表示 crash 后要续跑。
- **合并顺序**：
  1. 持久化 `messages` 是历史权威；但 `inflight`/`queued` 是“当前尚未落库的 tail”，用稳定 id（`user-inflight-<sid>`、`assistant-stream-<sid>`、`user-inflight-correction-<i>-<sid>`、`user-queued-<sid>`）追加/折入（`use-session-actions/utils.ts:864-1158`）。
  2. `inflight.user` 若已持久化（最新 user run 有相同文本/时间、或 `safelyPersisted`）**不重复加**（`utils.ts:926-971`；`optimistic-user-dedup.ts:337-382` 的 `isInflightUserAlreadyPersisted`）。同文本重复提交用 `submissionId` 区分，不能靠全局文本去重（`:186-206` 注释）。
  3. `inflight.corrections` 按 `correction_offsets` 插在已流式输出之间；无 offsets 则放 reply 后（`:1064-1141`）。
  4. 若当前 live turn 已有结构化 reasoning/tool 行，不要把纯文本 `inflight.assistant` 再画一遍（`:976-1033`）。
  5. 若 REST 已把本 turn 部分 assistant 落库（`committedPartial`）且 inflight 是其扩展，折到同一行（`:1035-1060`、`:1126-1135`）。
  6. 若 turn 在 resume 期间于屏幕结算（`liveTurnSettledDuringResume`），保留更新的 live transcript，不用旧 snapshot 覆盖（`resume-reconcile.ts:28-34`；`index.ts:1964-1975`）。
  7. `queued` 追加为 `user-queued-<sid>` 行；下一条 `message.start` 调用 `markQueuedPromptStarted` 把它标成当前 turn 的 prompt（`utils.ts:1143-1149`；`tool-parts.ts:570-585`）。
- **pending prompts**：
  - `restorePendingApproval`：用 `response.pending_approval` 重新 park 审批（`receiveApprovalRequest(null, ...)`），并调用 `approval.pending` 重拉队列；若 live server request 已通过 `open_requests` 重投，`receiveApprovalRequest` 不会用“只能 RPC fallback”的副本覆盖它（`restore-pending-approval.ts:7-33`；`prompts.ts:559-570`）。
  - `restorePendingClarifyFromSnapshot`：`open_requests` 里找 `QUESTION_CARD_TOOLS`；若没有且已有 clarify 是 RPC 开始前就存在的，**权威地清掉**（turn 结束/已被答）；RPC 期间新到的 clarify 不动（`restore-pending-clarify.ts:11-53`）。
  - `open_requests` 由 channel 在 `session.resume`/`activate` 结果返回前投递，所以 `restorePendingClarify` 注释说“handler 已经 park 了”（`restore-pending-clarify.ts:14-21`）。
- **canonical 额外**：`CanonicalDesktopProtocol.snapshotResult` 把 `value.prompts` 投影成 `approval.request`/`clarify.request` 事件，并拼 `open_requests`；返回 `pending_approval`、`pending_clarify`、`info`（含 `stored_session_id`、`pending_submissions`、`queue_held`、`replay_epoch`、`last_sequence`、`execution_generation`、`running`、`revision`）（`canonical-protocol.ts:877-895`）。
- **历史竞态**：`session.resume` 返回的 snapshot 可能早于新 socket 上的 `message.complete`；`reconcileAuthoritativeChatMessages` 先尝试 `reconcilePersistedLiveTurn`，否则 `reconcileDurableHistory`（`resume-reconcile.ts:62-93`）；`resume-barrier-reread.ts` 在 barrier 后再读一次并避免重画（`index.ts:1944-1953`）。

## 4. 乐观消息与服务端消息合并

- **发送前**：客户端生成 `submission_id`（random UUID），在 `prompt.submit` 中发送；同时创建乐观 user 行（`id = user-<submissionId>` 或 `user-inflight-*`），挂 `submissionId`（`use-prompt-actions/submit.ts:862`、`:1423-1452`；`optimistic-user-dedup.ts:212-217`）。
- **服务端落库顺序**：`prompt.submit` 先把 user row 落库再 ack（`optimistic-user-dedup.ts:235-238` 注释）；receipt 带 `user_row_id` 时把乐观行绑定到该 rowId（`submit.ts:1644-1664`）。若无 rowId，后续以 `submission_id` 关联。
- **合并规则**：
  - `withoutStoredOptimisticPrompts` 去掉已有 stored twin 的乐观行；只在 `rowId===undefined` 且 `submissionId` 命中时去掉；重复相同文本的另一次发送有自己的 id，保留（`optimistic-user-dedup.ts:235-253`）。
  - `optimisticUserMatchesCommitted`：先比 `submissionId`（双方都有时）；否则 text/attachments 匹配，但先过 `conflictingTranscriptIdentity`（同文本不同身份不能吞）（`:186-206`）。
  - `optimisticUserPersistedOnPage`：若不在当前 live optimistic run、被 `content_refused` 对应、rowId 小于最后 stored row、或后面已有已持久化 prompt，则视为已持久化（`:290-335`）。
  - `isInflightUserAlreadyPersisted` 用“最新 prompt run 文本匹配 + turnStartedAt”避免同文本旧 prompt 误吞新 turn（`:337-382`）。
- **journal / 重试**：prepared submission journal 在发送前写（或与发送并行，按是否安全）；ack 后 tombstone；崩溃/断线重试使用同一 `submissionId`；legacy 身份缺失时不再自动重试（`submit.ts:1463-1466`、`:1489-1493`、`:1695-1699`）。
- **失败处理**：pre-admission refusal（4094 / 4000 `submission_id`）可安全重试；`admission_conflict` 且 `field=request_id` 表示同 id 已被不同 payload 接收（`utils.ts:313-320`）；`SESSION_NOT_OWNED`（4090）确定性，不自动重试；`SESSION_OWNER_BUSY` 是瞬态（`utils.ts:322-360`）；`4009 session busy` 在 6s 内每 150ms 重试（`utils.ts:280-290`）；超时视为死 runtime，resume 后重试（`utils.ts:266-277`）。
- **通知点击/多端**：peer 客户端（如 Mobile）在 Desktop 已打开的 session 启动 turn 时，Desktop 用 `appendPeerUserPrompt` 补一条 user bubble；若本窗口已有乐观/queued prompt 则不重复（`message-stream.ts:267-311`）。`message.start` 的 `payload.user_submission_id` 让 peer 行有稳定 id（`:290-298`）。

## 5. `message.delta` 段边界与重复 delta

- 段身份由 `turn_id + segment + offset` 组成；`message.start` 打 `turn_id`，`message.delta` 打 `turn_id + segment + offset`，`message.interim` 打 `turn_id + segment`（`segment-identity.ts:1-45`）。无 stamp 的旧后端/非 prompt 事件直通（`:11-12`）。
- `admitSegmentDelta(cursor, stamp, text)`（`:47-66`）：
  - 无 cursor / 新 turn / `stamp.segment > cursor.segment`：接收全文，cursor 指向新 segment 的 `end=offset+len`。
  - `stamp.segment < cursor.segment` 或 `end <= cursor.end`：重复，返回空。
  - 同 segment 且 `end > cursor.end`：只保留未应用尾 `text.slice(max(0, cursor.end-offset))`；即使中间丢帧（gap）也应用整段（`:64-65` 注释）。
- `admitSegmentSeal`（`:68-81`）：`message.interim` 封 segment 后 cursor 变为 `segment+1,end=0`；已封过的旧 segment 的 seal 返回 `fresh:false`，不重复建 bubble。
- `message.start` 去重：若 `payload.turn_id` 等于该 session 当前 `streamTurnId`，视为重发，不重置 stream（`message-stream.ts:313-330`）；turn 已不 live 时先 `dropQueuedDeltas`，防止旧 delta 落入新 turn（`:332-342`）。
- delta 缓冲与 flush：按 `assistant`/`reasoning` 队列、按 offset 连续才合并；timer/rAF 自适应 flush；`visibilitychange/focus` 强制 flush；`tool.start/complete` 前先 flush，保证工具卡不会跑到文字前面（`use-message-stream/index.ts:651-728`、`:786-796`）。
- `message.interim`：先 flush，再 seal 成独立 bubble，标记 `interim`（无 action footer）；若没有 live stream bubble，则复用相同文本的已封 interim（重复投递）或新建，不画两遍（`message-stream.ts:470-485`；`index.ts:866-989`）。
- completion 去重：
  - `collapseDuplicateFinalAfterToolInterim`：最终文本与工具前 interim 相同，折叠为一个 bubble，把 live 的非文本 parts 合入保留的 interim（`collapse-duplicate-final.ts:9-67`）。
  - `identicalInterimSiblingIndex`：在本次 occurrence 内找与 final 文本相同的已封 interim；只取最近一个、有 tool-call parts 的排除；仅当前 occurrence（`interimBoundaryPending`）有效（`:69-129`）。
  - `collapseDuplicateFinalOntoIdenticalInterim` 合并（`:131-148`）；无匹配则正常结算。
- 流式 `message.complete` 会 `clearAllPrompts(sessionId,'turn-end')`、`clearSettledClarifyRequest`、清 todo、`setSessionCompacting(false)`、flush deltas、sound、标记 settled，再用 final text（或 rendered）完成 assistant（`message-stream.ts:599-642`）。**M3 的“完成”必须同时收尾 prompt/todo/compacting，不能只改气泡。**

## 6. 工具调用状态归并

- `tool.generating`：只表示模型在生成 call 的 JSON，有 name 无 id/args；**不建工具行**，只设 `draftingTool` 状态；任何其他输出（`error/message.*/reasoning.*/tool.start/complete`）会清掉该状态（`tools.ts:193-214`；`gateway-event/index.ts:48-57`、`:288-290`）。
- `tool.start`：先 flush deltas，再 `upsertToolCall(...,'running')`（`tools.ts:216-229`）；`upsertToolPart` 用稳定 `toolId` 查找并创建/更新 `tool-call` part，`args` 从 payload/prev 合并；`tool.start` 不写 `result`（`tool-parts.ts:347-406`）。
- `tool.progress`：只写 `tool-progress` store（`message`/`percent` 的 annotation），不改 transcript；`tool.complete` 清该 tool 的 progress；turn 结束/`message.complete`/`error` 清整个 session 的 progress（`tools.ts:74-102`、`:119-125`）。
- `tool.complete`：先 flush；`upsertToolCall(...,'complete')` 写 `result`/`completedAt`/`isError`；`toTodoPayload` 先转 todo；`delegate_task` 转 subagent 行；`toolMayAffectBackgroundProcesses` 时刷新后台进程；`toolMayMutateFiles` 时通知 workspace（`tools.ts:231-287`；`use-message-stream/index.ts:786-864`）。
- **归属**：`toolEventOwnerMessageId` 按 `tool_id` 在整段 transcript 里找未完成 part，默认 newest-first；`interim`/`mid-turn user` 会把 bubble 封掉但长工具仍在跑，completion 必须按 id 找回原 bubble，而不是在新 bubble 里再画一行；同 id 在不同 turn 可能复用（llama.cpp 等），已带 result 的 part 只作为历史，不当新 call 的 owner（`tool-parts.ts:422-505`、`:533-554`）。
- **重投/重复**：`isRedeliveredToolEvent` 在最新 user turn 内找“同 id+同名+同 args（start）或同 result（complete）”的已完成 part；找到就 skip，避免重复 `delegate_task`/重放 start/complete 画两遍（`tool-parts.ts:587-652`）。start 与 complete 都走这个检查；`queuedPromptAwaitsNextTurn` 决定是否跨过 queued row（`:559-585`）。
- `tool.complete` 的第一个 `tool.complete` 在 clarify 阻塞后到达时清 `needsInput`（`tools.ts:262-266`）；子 agent 完成即使父 turn 被 Stop 也接受（`tools.ts:143-177`），因为 Stop 只停父 turn，不停子 agent（见 03）。
- 未知/旧后端：没有 `tool_id` 时用 `nextLiveToolId(name)` 生成临时 id；`tool.complete` 可以是重连后第一个 tool 事件，仍可建行（`tool-parts.ts:353-369`、`:355-357` 注释）。

## 7. 错误 / 通知事件

- `notification.show`：`showAgentNotice` + 若 urgent（access paused/restored）且后台则 native notification；`credits.*` 触发 billing query invalidate；`notification.clear` 按 key + scope（session/account）撤下，只有所有 claim 都结束时共享 toast 才消失（`status.ts:386-425`）。
- `error`：先 `recoverGatewayErrorSurface`（`error_surface` 或从 SESSION_NOT_OWNED/disk_full 文本恢复），生成 error card/toast；`clearAllPrompts` + `clearSettledClarifyRequest` + 清 todo/compacting；native `turnError`；provider setup error 走 onboarding；最后 `failAssistantMessage`（`status.ts:427-495`）。
- 错误分级：`ErrorSurface` 有 `layer`（provider/endpoint/streaming/auth/billing/gateway/runtime/disk）、`code`、`retryable`、`provider/model`、`authKind`、`resetsAt`、`toolsMayHaveRun` 等（`lib/error-surface.ts:9-75`）；`errorCardText` 按 code 给专属文案，否则按 layer 通用文案（`status.ts:448-449`）。
- 错误 toast 去重：`id: gateway-error:<message>` 合并相同错误；`disk_full` 按 backend key 合并并设 TTL（`status.ts:64-127`）；`notifyError` 走 `readableError` 并写 desktop log（`store/notifications.ts:574-640`）。
- `request.cancel`：按 id 清对应 clarify/approval/sudo/secret/vault 卡；clarify 被取消时用 `settlePendingClarifyToolCall` 投影结果；approval timeout 追加一条 system 行并 toast 引导到安全设置（`input-requests.ts:135-308`）。

## 8. M3 实现检查表

- [ ] `lastSeenSeq` 每 session；`seq <= prev` 丢弃；重放帧 `replayed:true`；无 seq 事件直通。
- [ ] 重连 hold 住 live 帧，replay 后按 seq 合并；`client.hello` 折叠与 `session.events.since` fan-out 都支持；`-32601` 不重拨。
- [ ] `snapshot_required` 清 cursor + `replay_gap` → 权威 resume；`truncated` 跳过窗口并推水位；`not_found` 清 cursor。
- [ ] `session.resume`/`activate` 合并 `messages` + `inflight` + `queued` + `open_requests` + `pending_approval`；不重复 inflight.user；corrections 按 offset；`messages_omitted` 不覆盖缓存。
- [ ] 乐观行用 `submission_id`；receipt `user_row_id` 绑定；journal/幂等重试；同文本重复发送不误删。
- [ ] `message.start` 按 `turn_id` 去重；`message.delta` 按 `turn_id/segment/offset` 去重；`message.interim` seal 不重复；final 与 interim 相同折叠。
- [ ] tool `start/complete/progress/generating` 归并；`tool_id` 归属；重投检测；tool.complete 清 progress；turn end 清 session progress。
- [ ] `notification.show/clear`、`error` 清理 prompts/todo/compacting；错误分层与 retryable。
