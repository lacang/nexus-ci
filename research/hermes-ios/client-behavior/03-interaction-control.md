# 03 · 交互：发送/停止/引导/排队、审批与追问、会话、管理、通知

- 证据：`apps/desktop/src/app/session/hooks/use-prompt-actions/*`、`use-session-actions/*`、`apps/desktop/src/api/{client,sessions,models,skills,mcp,cron,system}.ts`、`apps/desktop/src/store/{prompts,clarify,composer-queue,notifications,native-notifications}.ts`、`apps/desktop/src/app/session/hooks/use-message-stream/gateway-event/{server-requests,input-requests,status,message-stream}.ts`。

## 1. 发送：`prompt.submit` 与忙碌路径

### 1.1 正常发送

- 发送参数（canonical/legacy 共有部分）：`session_id`、`text`、`submission_id`（幂等 UUID）、`attachments?`、`interrupted?`、`queued?`、`interrupt_admission_id?`、`clarity_batch?`、`surface?`、`voice_turn?`、`voice_aside?`、`display_kind?`（hidden）、`reply_to?`、`title_preview?`、`goal_resume?` 等（`use-prompt-actions/submit.ts:1423-1452`；canonical 参数全集见 `gateway-contract.generated.ts:6025-6075`）。
- `submission_id`：`randomUuid()`，`prompt.submit` 缺失时 canonical 协议会自动补（`canonical-protocol.ts:226`）；重试必须复用（`submit.ts:862`）。
- `session_id` 必须是当前 runtime id；`transcript` 已有 stored id 时 `withSessionNotFoundResume` 会 resume 后重试（`submit.ts:1483-1500`；`client.ts:929-959`）。
- `prompt.submit` 的返回 `SubmitReceipt`：`status` 可为 `queued`/`started`/`terminal`/`unknown` 等，带 `submission_id`/`admission_id`/`user_row_id`/`ref`。前端用 `submission_id` 校验回执（`submit.ts:1579-1608`），不是只凭 RPC 返回。
- 回合完成不是 `prompt.submit` 返回：完成由 `message.complete` / 流事件驱动，所以 `PROMPT_SUBMIT_REQUEST_TIMEOUT_MS=30min`（`client.ts:59-67`）；M3 不要用短超时判断 turn 失败。
- 发送前会 `flushPresenceForSubmit`（存在上报）；若 `displayKind='hidden'` 则服务端不渲染用户气泡（`submit.ts:1430-1432`）。
- 附件：`attachments: [{path, mime}]` 是 canonical 的 admission payload；legacy 需要先把图片/文件通过 `image.attach`/`image.attach_bytes`/`file.attach` 放进 session 再发给模型（`submit.ts:1419-1428`；`use-prompt-actions/index.ts:132-299`）。

### 1.2 忙碌模式（queue / steer / redirect）

- `display.busy_input_mode` 由 `useBusyInputMode` 读 `config.get {key:'busy', session_id}`；读失败重试 3 次（1s、2s、3s），仍失败回落 `'queue'`，不丢字、不打断（`use-busy-input-mode.ts:50-108`）。
- `submissionRoute`（`submit.ts:497-528`）：
  - `serverQueue = serverOwnsComposerQueue(storedSessionId ?? sessionId)`：canonical wire（或本地 native dial）时服务端拥有队列；legacy 时队列在 renderer（`store/composer-queue.ts:16-33`）。
  - 目标 busy 时，`queueAdmission=true`；`delivery = {queued:true}`（或 `{interrupt_admission_id}` 用于“立刻插入”）。
  - legacy 非服务端队列且 busy 且不是 fromQueue → `blocked=true`（不直接提交）。
- 忙碌时发送的三种语义：
  1. **排队**：`prompt.submit` 带 `queued:true`；服务端 FIFO 接收；客户端可显示 `user-queued-*`，下一条 `message.start` 时变为当前 prompt（`queue-if-busy.ts:25-63`；`utils.ts:1143-1149`；`tool-parts.ts:570-585`）。
  2. **引导（steer）**：`session.steer {session_id,text}`；返回 `redirected`/`queued`；visible correction 会先加乐观 user 行，收到 `redirected` 后 `sealAcceptedCorrection`；`queued` 时若 mode=steer 保 running tools、若是 redirect 移到队尾（`use-prompt-actions/index.ts:961-1116`）。
  3. **打断重定向（redirect）**：`session.redirect` 类似，但 `status=redirected` 时 `sealAcceptedCorrection` 封当前流；`session.steer` 的隐藏版本（`injectHiddenPrompt`）不写 transcript、注入下一次工具结果（`index.ts:1118-1165`）。
- 发送动作的拒绝：`isUndeliveredCorrectionRefusal`（`execution_not_ready`/`stale_generation`/`unsupported_control`）表示“你 believed 的 busy turn 已经不在”，不进错误 toast，而是把文本重新排队为下一 turn（`index.ts:1076-1083`；`json-rpc-channel.ts:95-104`）。
- busy 错误码：`4009 session busy` 6s 内 150ms 重试（`utils.ts:280-290`）；`4090 SESSION_NOT_OWNED`/`SESSION_OWNER_BUSY`、`SESSION_OWNER_UNCONFIRMED` 有专门 surface（`utils.ts:322-360`）；`4094`/legacy `4000 submission_id` 是 pre-admission refusal（`submit.ts:530-538`）。
- 服务端队列的额外动词（canonical）：
  - `prompt.resume_queue {session_id}`：释放 Stop 的 `hold_queue`，FIFO 继续（`discard-lost-prompt.ts:22-46`）。
  - `prompt.steer_queued {session_id, admission_id}`：把排队项送进当前 turn 作为 steer；拒绝 `admission_started`/`session_idle` 时仍排队（`discard-lost-prompt.ts:63-76`）。
  - `prompt.replace_queued {session_id, admission_id, submission_id, text}`：取消旧 admission 并在 FIFO 尾部以新 `submission_id` 重新 admit；未确认的保存重试复用 `submission_id`（`discard-lost-prompt.ts:78-98`）。
  - `prompt.cancel {session_id, admission_id}`：撤销排队；若已开始则在同一个 RPC 里停掉（`discard-lost-prompt.ts:48-61`）。
- `prompt.submit` 的 `interrupt_admission_id`：用于“发送并打断当前 admission”的入口；`submit.ts:506-515`。`prompt.submit` 的 `clarify_batch` 只在 `client.capabilities` 的 `canonical_clarify_batch=true` 时附带（`client.ts:899-904`）。

## 2. 停止 / 取消 / 队列 hold

- **Stop 只停当前 turn**：`stop-turn.ts:14-23` 明确“Stop ends the TURN. Background work is not the turn: terminal(background=true) processes keep running ... background subagents keep their rows. Only explicit `/stop`, rewind or session close/reset ends them.” M3 必须把“停止生成”和“停止后台进程/子 agent”分成两个动作/说明。
- Stop 发送 `session.interrupt`，参数 `{session_id, hold_queue?: true, execution_generation?}`（canonical 由 `CanonicalDesktopProtocol` 加 `execution_generation`，`canonical-protocol.ts:493-499`）；`hold_queue` 仅对支持队列持有的 owner 发，且 `/stop` slash 不 park 队列（`stop-turn.ts:162-191`）。`USER_STOP` 是客户端 Symbol，不上线（`api/pending-stops.ts:1-15`），只用于绑定点击时的 run、重试同一 run。
- Stop 的乐观状态：`beginStop` 把 `busy/awaitingResponse/streamId/needsInput/turnStartedAt/turnLive` 清掉，消息 finalize，`interrupted=true`（`stop-turn.ts:24-37`、`:56-72`）；`markSessionRecentlyInterrupted` 避免快速 edit/resend 撞 4009（`use-prompt-actions/index.ts:862-864`）。
- 成功后 `clearStoppedTurnPanels` 清 todo、子 agent 完成行、drafting tool、compacting、prompts、clarify（`stop-turn.ts:149-160`）；**不**清后台进程。
- 失败：把状态回滚为 `before`，只对同一 turn 提供 Retry（`offerStopRetry`/`claimStopRetry`）；`finishStop` 防止旧 Stop 影响新 turn（`stop-turn.ts:81-147`）。失败 toast 有 retry action（`use-prompt-actions/index.ts:903-927`）。
- 队列 hold 释放：Stop 后队列显示 paused；用户点 Resume → `resumeParkedQueue` → `prompt.resume_queue`（若 owner 持有）→ `unparkQueuedPrompts`（`discard-lost-prompt.ts:34-46`）；`prompt.resume_queue` 还会在 `client.request` 里释放 `PendingStopBuffer` 的 hold（`client.ts:808-810`）。
- `prompt.cancel` 与 Stop 的区别：cancel 是撤掉一个排队 admission；若它已开始，`prompt.cancel` 自身负责停（`discard-lost-prompt.ts:48-61`）。Stop 是停当前 turn 并 hold 队列。M3 不要把两者混用。
- 后台进程/子 agent：`terminal/background`、`delegate_task`、`process_manage` 的完成走 `background.complete`/`subagent.complete` 事件；Stop 不会取消它们；`/stop` slash 会清理（`stop-turn.ts:17-19`、`message-stream.ts:648-650` 注释；`status.ts:367-384` 的 `background.complete` 持久行）。

## 3. 审批（approval）与追问（clarify）

### 3.1 两套传输

| 形态 | 触发 | 回答 | 证据 |
|---|---|---|---|
| legacy server→client request | `approval`/`clarify`/`sudo`/`secret`/`vault.*`/`plugin.request` 等 JSON-RPC request | 对 request id 发 JSON-RPC result/error；`respond` 幂等，socket 丢则卡保留 | `json-rpc-channel.ts:590-667`；`gateway-event/server-requests.ts:925-1031` |
| canonical prompt 事件 | `approval.request`/`clarify.request` 事件，`prompt_id`+`execution_generation` | `approval.respond`/`clarify.respond`（`prompt_id`、`execution_generation`）；多端 `approval.settled`/`clarify.settled` | `client.ts:218-320`；`canonical-protocol.ts:701-744`、`:877-895`；`gateway-events.ts:19-40` |

- `approval.request`/`clarify.request` 的 `prompt_id` 是稳定 key；`deliveredPrompts` 防止同一 prompt 重复投递（`client.ts:234-238`）；`.settled` 或 `.respond` 成功/失败后清 dedupe（`client.ts:1345-1357`、`:277-289`）。
- canonical prompt 回答前必须校验：`prompt_id` 存在、`session_id`/profile 匹配、`execution_generation` 等于当前 generation；否则抛 “Prompt is stale or unavailable; reconnect before responding”（`canonical-protocol.ts:630-646`）。M3 必须做同样的 stale 校验，不能盲发 `approval.respond`。
- canonical 回答参数：`approval.respond` 为 `{session_id, profile?, execution_generation, prompt_id, choice, include?}`；`clarify.respond` 为 `{..., prompt_id, answer}`（`gateway-contract.generated.ts:6058-6070`、`:8009-8016`；`canonical-protocol.ts:640-645`）。`include` 只在 `prompt.jobs` 存在时随 allow 发（`:641-643`）。
- 若 `approval.respond`/`clarify.respond` 请求失败，`deliverCanonicalPrompt` 的 `.catch` 调 `recoverCanonicalPrompt`：删 dedupe 并 `session.resume` 重新取 snapshot，只有权威 snapshot 仍在列时才重开卡；**不重发缓存里的旧审批**（`client.ts:269-319`）。
- legacy/canonical 的窗口所有权：`preview.act`/`preview.read`/`terminal.read`/`theme.apply`/`window.read`/`tour` 是 window-owned，非宿主窗口会 `decline`（4404 仅在 `declines_not_shown` 时）；审批/追问是全局 broadcast，不 decline（`server-requests.ts:122-138`、`:967-1020`）。

### 3.2 审批状态与超时

- 审批按 session 排队：`$approvalQueues`，`approval.set` 按 `requestId` 更新/追加；`approval.$all` 取每 session 队首；`clear` 可删一条/按 predicate/全部（`store/prompts.ts:443-519`）。
- 审批卡字段：`allowPermanent`（后端 `allow_permanent !== false`）、`choices`、`command`、`description`、`requestId`（队列 id）、`serverRequestId`（server request id）、`smartDenied`、`why`、`kind`/`jobs` 等（`store/prompts.ts:86-118`；`approval-request.ts:44-59`）；`approvalNamesNothing` 对 access/network 缺 path/host 的请求直接拒绝，不显示卡（`approval-request.ts:36-42`；`prompts.ts:553-557`）。
- `receiveApprovalRequest` 在 park 后（若 gateway 可用且 `requestId`/`sessionId`）调 `approval.received`；`replayPendingApproval` 在 `gateway.ready`/`session.info` 时调 `approval.pending`，用返回的 approvals 更新/清理本地队列，并避免 replay 期间的删除/回答被旧列表复活（`store/prompts.ts:553-660`；`gateway-event/index.ts:271-278`；`lib/gateway-events.ts:97-125`）。
- 回答：`answerApproval(gateway, request, choice, all?, reason?, include?)`：
  - 若 `serverRequestId` 对应的活 server request 还在，`respondToServerRequest` 直接发响应帧；
  - 否则走 `approval.respond` RPC，参数 `{all, choice, ...why, request_id, session_id}`，超时 330s；超时只重试一次（`resolved:0` 幂等）。（`prompts.ts:662-745`）
  - 对 native notification action：`approve → choice:'once'`、`reject → choice:'deny'`；失败保留卡，让用户在 App 内回答（`native-notifications.ts:538-580`）。
- 超时：后端 `approvals.timeout` 默认 300s；客户端 `approval.respond` 330s（`prompts.ts:670-679`）。服务端会发 `request.cancel {id, reason:'timeout'}`；客户端清卡、追加 system 行、toast 提示去 Settings→Safety 调整 `approvals.timeout`（`input-requests.ts:244-270`；`approvalTimeoutNotice` 在 `:111-133`）。`approval` 若被本次 turn 的 `message.complete`/`error` 结束，会 `clearAllPrompts`（`message-stream.ts:599-615`；`status.ts:451-460`）。
- 多端：canonical `approval.settled {prompt_id}` 由任一 viewer 回答/超时/turn 结束发出；客户端按 `serverRequestId`/`requestId` 清卡（`input-requests.ts:66-105`）。legacy 的 `answerApproval` 在活 server request 上发响应，跨窗口时走 `approval.respond` RPC；重复 resolve 服务端幂等（`prompts.ts:662-679`）。`approval.received` 用来告诉后端“本端看到了”，不是回答。
- `approval.pending` 的列表是“card 是否仍存活”的权威；卡超出 turn 后，只有仍列在 pending 里才保留（`gateway-contract.generated.ts:6385` 的字段注释；`prompts.ts:592-660`）。

### 3.3 追问（clarify）

- 数据：`ClarifyRequest {requestId, sessionId, questions:[{qid,question,choices,multiSelect}], lockedAnswers?}`（`store/clarify.ts:12-27`）；`questions` 来自 payload 的 `questions` 数组（canonical 单问题时由 `prompt_id`/`question`/`choices`/`multi_select` 合成，`canonical-protocol.ts:44-49`）。
- 多问题用 `clarify.lock` **按顺序**逐题锁定；`finalizeClarify` 先锁服务端已有的题目，再锁未答的；最后一个 lock 完成整批；`status:'expired'` 表示等待已结束（`clarify.ts:304-335`；`lockTypedAnswer` 串行链 `:337-418`）。`clarify.respond` 用于 canonical prompt 的整单回答（`client.ts:1109-1145`；`canonical-protocol.ts:630-646`）。
- 跳过：`skipClarify` 先清卡、`respondToServerRequest(requestId,{})`，并把未锁定题目标成 `unanswered`/`cancelled`；锁定过的答案保留（`clarify.ts:226-261`）。`skipClarifyRequest(sessionId)` 供 composer 在不能作为回答的输入（slash/附件）时使用（`:251-261`）。
- 重连恢复：`open_requests` 重投会 park clarify；`restorePendingClarifyFromSnapshot` 用权威 snapshot 判断旧卡是否还有效；`request.cancel` 时用 `settlePendingClarifyToolCall` 把结果投影到 tool 行（`restore-pending-clarify.ts:11-53`；`input-requests.ts:218-239`）。
- 超时：clarify 阻塞的后端等待上限按通道注释是 3600s（`json-rpc-channel.ts:151`、`:646`）；客户端没有 300s 的短超时，靠 `request.cancel`/`clarify.settled`/turn end 清卡。M3 不要把 clarify 当作 300s 审批超时处理。
- 多端：canonical `clarify.settled {prompt_id}` 任一 viewer 回答后清其他端；legacy 用 response id 与 `clarify.lock` 状态。`server-requests.ts:190-194` 注释明确：答案通过 tool 自己的 completion 进 transcript，不额外画 “skipped” 投影。

### 3.4 桌面已实现、iOS 未确认的“通知内操作”

- Desktop `approval-request.ts:73-93` 给 native notification 设置 `actions: [approve, reject]`；`native-notifications.ts:538-580` 的 `respondToApprovalAction` 把 `approve`→`once`、`reject`→`deny`，调 `answerApproval`，失败保留卡。`input`/ask 类也走 `kind:'input'` + `dispatchNativeNotification`（`input-requests.ts:163-168`；`server-requests.ts:297-306`）。
- iOS 公开 Issue #172427 请求“无需打开 App 回答审批/提问”，#174503 报审批推送未到；因此 **M3 可以把通知内审批作为 iOS 功能实现**（canonical 支持、桌面已验证），但 iOS 是否已实现需真机确认。M1 的“App Store 文案 vs issue 冲突”应记录为“桌面支持，iOS 仍缺/待确认”。

## 4. 会话列表、切换、新建、搜索

### 4.1 列表

- `listSessions(limit=40, minMessages=0, archived='exclude', order='recent')` → `GET /api/sessions?limit&offset=0&min_messages&archived&order`；`listAllProfileSessions` → `GET /api/profiles/sessions?limit&offset&min_messages&archived&order&profile=&source=&exclude_sources=`（`api/sessions.ts:144-208`）。
- **cron 淹没问题在客户端已显式处理**：`listAllProfileSessions` 的 `source`/`excludeSources` 让 recents 传 `excludeSources:['cron']`、cron 区传 `source:'cron'`；注释说否则 cron 会占满 recents 页、饿死真实对话（`api/sessions.ts:167-208`）。
- 批量 sidebar 接口 `GET /api/profiles/sessions/sidebar?recents_profile&recents_limit&cron_limit&messaging_limit&recents_exclude&messaging_exclude`，一次取 recents/cron/messaging 三片；旧后端 404 时回落 legacy（`api/sessions.ts:370-432`）。
- 分页：`getSessionMessages` 支持 `limit/offset/before_cursor/order/include_compacted/tool_preview_chars`；初始 hydration 取最近 `LATEST_SESSION_MESSAGES_LIMIT=120` 行，向上滚动再取 older；tool output 默认 preview 2048 字符，展开时单独 `getSessionMessage` 取全文（`api/sessions.ts:692-785`；`TOOL_OUTPUT_PREVIEW_CHARS` 在 `:776`）。
- **搜索**：`searchSessions(query, profile?)` → `GET /api/sessions/search?q=&profile=`（全文检索，按 profile 作用域；`api/sessions.ts:657-669`）。M1 的“移动端无搜索证据”应补充“服务端/桌面 REST 搜索存在”，移动端是否暴露 UI 仍待真机。

### 4.2 切换/激活/恢复

- 暖切换：先设 `selectedStoredSessionId`/`activeSessionId` 与暖缓存视图，等待 replay barrier，再 `session.activate {session_id, cols:96, omit_messages:true}`；返回后用 `applyRuntimeInfo`、`reconcileAuthoritativeMessages`、`restorePendingApproval`、`restorePendingClarifyFromSnapshot` 合并；若 `session.activate` 缺 RPC（旧后端）则降级：取 usage、发布降级 warm cache（`use-session-actions/index.ts:1300-1559`）。
- 冷 resume：并发 REST prefetch + `session.resume`；`messages_omitted` 时保留缓存并补 live projection；`session.resume` 返回后 `rereadPageAfterResumeBarrier` 再读一页；`running`/`inflight`/`queued` 恢复（`index.ts:1800-1970`；`resume-barrier-reread.ts`）。
- 切换时不能让旧会话的 tail 落入新会话：`resolveGatewayEventSessionId` 的 pin 与 late-straggler 丢弃（见 02）；`activeSessionIdRef` 是路由权威，不能用 render closure 的旧 id（`use-prompt-actions/index.ts:935-945` 注释）。
- 新建：`session.create` 参数由 `desktopSessionCreateParams` 生成：`cwd`、`model/provider`（仅 manual 选择时）、`reasoning`/`effort`、`service_tier`/`fast`、`toolsets`、`profile`、`project_id`、`cwd_explicit`、`title`/`hidden`、`follow_profile_config` 等；canonical `prepareCreate` 只允许固定字段集合，未知字段直接抛错（`canonical-protocol.ts:592-628`）。旧后端拒绝 `cwd_explicit`/`service_tier`/`project_id` 时逐字段去掉重发；`reasoning_effort:'persistent'` 被拒时回落到 gateway 建议的 level（`session-create-request.ts:26-145`）。
- 新建后 `submitTextToNewSession` 会添加 optimistic session/首条 user 消息，再 `prompt.submit`，失败则移除 bubble/busy；`session.create` 返回 `session_id`（runtime）与 `stored_session_id`（durable）（`use-session-actions/index.ts:710-800`）。
- 旧 issue #173266 说 canonical `session.create` 拒绝 `source=mobile`；当前客户端 canonical `prepareCreate` 里 `source` 是允许字段但结果固定为 `'gui'`（`canonical-protocol.ts:613-627`）。M3 发送 `source` 前要确认服务端对 `mobile` 的接受度；不要假定 `source=mobile` 可用。

## 5. 管理面：模型/技能/MCP/插件/定时任务/语音/附件

### 5.1 REST / RPC 端点（按客户端实际调用）

| 能力 | 客户端调用 | 证据 |
|---|---|---|
| 模型信息/选择 | `GET /api/model/info`、`/api/model/options`、`/api/model/recommended-default`、`POST /api/model/set`、`/api/model/auxiliary`、`/api/model/moa` | `api/models.ts:14-135` |
| 模型/推理设置 | `POST /api/config` 或 `config.set`；`/api/env`、`/api/env/reveal`、`/api/providers/validate`、`/api/providers/custom-endpoints` | `api/config.ts:137-299` |
| 技能 | `GET /api/skills`、`/api/skills/content`、`PUT /api/skills/toggle`、`/api/skills/lock`、`/api/skills/hub/*`（official/search/preview/scan/install/uninstall/update） | `api/skills.ts:11-204` |
| MCP | `GET /api/mcp/servers`、`POST /api/mcp/servers`、`POST .../{name}/test`、`PUT .../{name}/enabled`、`PUT .../{name}/tools` | `api/mcp.ts:42-125` |
| 插件 | `plugins.manage` RPC：`list/toggle/install/inspect/update/update_all/remove/settings` 等；不是单一 REST | `store/agent-plugins.ts:19-24`、`:199`、`:270`、`:477`、`:744`、`:858` |
| 定时任务 | `GET/POST /api/cron/jobs`、`GET/PUT/DELETE /api/cron/jobs/{id}`、`/pause`、`/resume`、`/trigger`、`/cancel`、`/runs`、`/api/cron/delivery-targets`、`/api/cron/blueprints*` | `api/cron.ts:57-265` |
| 会话 | `GET /api/sessions`、`/api/profiles/sessions`、`/api/profiles/sessions/sidebar`、`/api/sessions/search`、`/api/sessions/{id}/messages`、`/api/sessions/{id}/messages/{messageId}` | `api/sessions.ts:144-785` |
| 记忆 | `GET /api/memory`、`/api/memory/reset`、`/api/memory/providers/{provider}/config?surface=declared`、`/api/curator`、`/api/curator/run` | `api/system.ts:63-148` |
| 配置/状态/日志 | `GET /api/status`、`/api/logs`、`/api/config`、`/api/config/defaults`、`/api/config/schema`、`/api/config/issues` | `api/config.ts:90-195` |
| Profiles | `GET/POST /api/profiles`、`PATCH/DELETE /api/profiles/{name}`、`/soul`、`/export`、`/import`、`/setup-command` | `api/profiles.ts:14-162` |
| 语音 | `POST /api/audio/transcribe`、`/api/audio/speak`、`/api/audio/tts-lease`、`/api/audio/stt-lease`、`GET /api/audio/voice-config`、`GET /api/audio/voice-live/status`、`POST /api/audio/voice-live/session`、`/release`；流式 WS `/api/audio/transcribe-stream`、`/api/audio/speak-stream` | `api/system.ts:266-367`；`lib/voice-live.ts:340-370`、`:755-790`、`:1135-1160`；`lib/voice-stream.ts:1-80`；`lib/voice-client-direct.ts:1-80` |
| 附件 | RPC `image.attach`/`image.attach_bytes`/`file.attach`（canonical `prompt.submit.attachments`）；媒体代理 `/api/media/proxy` | `use-prompt-actions/index.ts:120-299`；`lib/media.ts:558-577` |
| 设备桥（Desktop only） | `client.capabilities {desktop_local}` + `userDevice()` 声明；`device.*` server requests | `channel.ts:444-449`；`client.ts:585-590`；`server-requests.ts` 的 DEVICE handlers |

- 端点都带 profile/connection scope：`profileScoped`/`capabilityScoped`/`ownerScoped`；M3 必须把请求显式绑定到会话/实例的 owner，不能只发到“当前连接”（`api/client.ts:1373-1435`、`:1703+`；`api/sessions.ts:671-745` 的 owner pin 注释）。
- 长操作超时：cron trigger 24h（`api/cron.ts:44-49`）；MCP test 60s（`api/mcp.ts:42-49`）；语音 lease 180s（`api/system.ts:303-355`）；模型/启动 60s（`api/client.ts:57`）。M3 要按操作设超时，不要全用 15/30s。
- `plugins.manage` 是 RPC，不是 REST；M3 不能只实现 REST 管理屏。`mcp` 是 REST 配置 + `routes`；`skills` 是 REST。

### 5.2 语音安全边界

- `voice-client-direct.ts` 的注释明确：client-direct 是“Desktop 直接调 provider，绕开 gateway relay”，provider 配置/凭据 `GET /api/audio/voice-config` 会返回**API key 到 renderer memory**，`keys live in renderer MEMORY only — never persisted, never logged`（`lib/voice-client-direct.ts:1-16`、`:60-118`）。**M3 不要照抄到 iOS**：移动设备不应持有 provider key；应走 host relay `/api/audio/transcribe`、`/api/audio/speak`、流式 WS、`/api/audio/voice-live/session`，由主机持有 key。
- Live voice：`POST /api/audio/voice-live/session` 带 `engine:'gpt-live'`、`history`、`sdp`，返回 `release_id`、`session`、`transport.sdp`；结束 `POST /api/audio/voice-live/release`；超时 45s/25s；`gpt-live` 在 Nous credit 上按秒计费，必须 release（`lib/voice-live.ts:755-790`、`:1135-1160`）。
- 语音消息/听写：REST `/api/audio/transcribe`（`data_url` + `mime_type`，超时随音频长度），流式 WS `/api/audio/transcribe-stream` 发 `sample_rate` + s16le PCM + `{eos:true}`，收 `partial`/`final`/`error`（`api/system.ts:266-286`；`lib/voice-stream.ts:1-80`）。无 live wire 时回落到录完再 `transcribe`（`voice-stream.ts:16-24`）。
- 语音消息的“未自动转写”问题：M1 的 #171603 与社区插件 `hermes-mobile-voice` 描述相互印证；M3 应把“发送语音消息→音频作为附件/STT 结果”和“Live voice”分开设计，并确保 STT provider 选择/语言独立（M1 `03` 已有术语）。

## 6. 通知与错误（客户端行为摘要）

- 原生通知类型（Desktop）：`approval`、`input`、`turnDone`、`turnError`、`backgroundDone`、`inbox`、`credits`、`plugin`（`store/native-notifications.ts:26-46`）。
- `shouldFire`：`approval`/`input` 在“后台或非当前 session”时穿透；`turnDone/turnError` 只在后台且 session 是本窗口 track 的 interactive chat；其他完成类只在后台且是 active session；全局类只在后台（`native-notifications.ts:192-220`）。
- 去重：同 `kind:session` 1s 内只发一次；approval/input 的 native title 带 session 名，避免多个待审批分不清（`native-notifications.ts:156-175`、`:226-241`）。
- `notification.show`/`clear`：agent notice（credits usage/grant/depleted/restored）以 key 作 toast id，升级替换不堆叠；urgent pair（access paused/restored）在后台发 native；`clear` 按 key/scope 清，只有所有 claim 都结束才清共享 toast（`status.ts:386-425`）。
- 错误：`error` 事件会先做 `ErrorSurface` 分类、清 prompt/todo/compacting、发 native `turnError`、显示 card/toast、`failAssistantMessage`（`status.ts:427-495`）；错误卡按 `layer` + `code` + `retryable` 呈现，`SESSION_NOT_OWNED`/`disk_full` 等有专门文案（`lib/error-surface.ts:9-75`；`zh_error_codes.ts`）。
- 错误 toast 默认：error/warning 不自动消失（`durationMs=0`），info/success 5s；`notify` 以 id 去重、替换（`store/notifications.ts:73-80`、`:512-570`）。M1 的“错误分级”建议按此加上 `ErrorSurface` 的 layer/code/retryable。
- 移动端通知类别（M1 文档）与 Desktop native kinds 是两套 taxonomy；M3 需要映射，不能直接复用 Desktop `NativeNotificationKind` 名称（详见 `06-m1-diff.md`）。

## 7. M3 交互实现优先级

1. `prompt.submit` + `submission_id` + ack/queue/stop 状态机（含 4009 重试、4090 分类）。
2. 审批/追问双传输（legacy request + canonical prompt event）+ `prompt_id`/`execution_generation` 校验 + 多端 settled。
3. 会话列表/搜索/新建/切换：REST + `session.activate`/`resume` + replay barrier。
4. 模型/技能/MCP/插件/定时/配置管理：按上表端点/RPC；profile/connection scope 必须显式。
5. 语音/附件：先走 host relay；语音消息与 Live voice 分开；不要复制 client-direct 的 key 下发。
6. 通知：先实现 in-app + push；审批/追问的 actionable notification 作为可选增量（桌面已有实现可参照，iOS 公开反馈缺失）。
