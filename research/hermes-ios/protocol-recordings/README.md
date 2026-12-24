# 隔离 Hermes 1.1.0 `/api/ws` 协议实测录制（M2）

日期：2026-12-25
任务：tsk_015a1a1bd7（M2 交叉验证）
对象：**仅隔离测试实例** `http://127.0.0.1:19419`（Hermes 1.1.0，commit `064c0c9`）
运行标识：`m2-1798141879`
生产 `9119/8642` 未被连接或修改。

## 文件

| 文件 | 说明 |
| --- | --- |
| `probe_ws.py` | 可复现探测脚本（Python + `websockets` 15.0.1）；只连 `127.0.0.1:19419/19420`；凭据从 600 文件读取，不打印/不落盘 |
| `frames.jsonl` | 434 条脱敏真实帧（`n, ts, label, dir, frame`）；`dir` 为 `to_server`/`from_server`/`from_server_request`/`rest_response`；`label` 为 `main`/`handshake_ticket`/`reconnect`/`epoch` 或 REST 测试名 |
| `summary.json` | 结构化摘录：握手、runtime、会话、各 mock 场景 turn 事件序列、控制、审批/追问、重放、REST、重启 epoch 变化 |

复现（会重启隔离实例一次用于 epoch 测试；不触碰生产）：

```bash
cd /opt/data/nexus-hermeskit-research/protocol-recordings
/opt/hermes/.venv/bin/python probe_ws.py --restart
# 不测重启：去掉 --restart
```

脱敏规则：脚本从 `secrets/` 与 `home/webapp/session-token` 读取测试凭据只用于请求，不写入录制；所有敏感键（token/ticket/password/secret/cookie/authorization/api_key…）替换为 `[REDACTED]`，字符串超过 1800 字符截断；`gateway.ready` 的 skin 调色板省略。扫描结果：`frames.jsonl`/`summary.json` 中测试凭据值命中 0 次，无 `Authorization`/`Bearer`/`Cookie` 原文，`ticket` 只有 `[REDACTED]` 或长度元数据。

## 0. 结论先行

- 隔离实例为 **canonical session authority 模式**：`gateway.ready.resumed_handshake=true`、`session_authority=true`；`client.hello`、`session.mutate`、`session.interrupt`、`session.steer`、`prompt.cancel`、`clarify.respond`、`approval.respond`、`session.events.since` 均可用。
- **鉴权失败不是 WS close 4401**：本实例 loopback 下缺少/错误 token、错误/复用 ticket 都在升级前被拒，握手返回 **HTTP 403**（M1 的 4401 可能是 gated 模式或旧实现；待验证）。
- **子协议协商**：`?token=` 或 `?ticket=` 查询参数连接时，服务端不回选子协议（`ws.subprotocol=None`）；把 ticket 放进子协议 `hermes-gateway-ticket.<ticket>`（同时提供 `hermes-gateway-v1`）时，服务端回选 **`hermes-gateway-v1`**。
- **标题事件**：未观察到 `session.title` 事件；自动标题通过 `session.info.payload.title` 更新（`session.usage` 单独发出）。Swift 不能只等 `session.title`。
- **turn 终态**：`message.complete.payload` 实际为 `status: "complete"` + `outcome: "completed"`（不是 `status:"completed"`）；失败/中断分别为 `status:"error"/"interrupted"`（`outcome:"failed"/"interrupted"`）。
- **`session.resume` 不返回 `inflight` 字段**（空闲与运行中都实测）：返回 `running`、`pending`（运行中含 `status:"started"` 的 admission）、`prompts`、`open_requests` 等；Swift 需从 `pending`/事件重建在途状态，不要依赖 `inflight`。
- **`session.interrupt` 返回 canonical handle**（`{ref, instance_id, authority_epoch, revision, execution_generation, execution_state:"running"}`），不是 `{status:"interrupted"}`；中断结果看 `message.complete.status="interrupted"`。
- **`session.interrupt`/`session.steer` 必须带 `execution_generation`**（整数）；缺失或过期分别返回 JSON-RPC `4001 invalid_params` / `4001 stale_generation`。
- **`session.events.since` 必须带 `replay_epoch`**（每会话的 `session.replay_epoch`，不是 `gateway.ready.replay_epoch`）；缺失或不匹配会返回 `truncated:true, snapshot_required:true, events:[]`。
- **审批/追问在 canonical 模式下是事件 + RPC 应答**，不是 server→client 请求帧：
  - `approval.request` 事件 → `approval.respond`（`session_id, execution_generation, prompt_id, choice`）→ `approval.settled`；
  - `clarify.request` 事件 → `clarify.respond`（`session_id, execution_generation, prompt_id, answer:string`）→ `clarify.settled`。
  - `client.capabilities` 仍会列出 `approval`/`clarify` 等 server_requests，Swift 仍应同时处理 server→client 请求帧（兼容旧后端/其他 socket）。
- REST：`/api/auth/ws-ticket` 在 loopback 测试 token 下 **401**；loopback 应用 `POST /api/webapp/socket-ticket?socket=gateway` 铸造一次性 30s ticket。`/api/webapp/socket-ticket`、`/api/auth/me`、`/api/model/options` 等接受 `X-Hermes-Session-Token` 或 `Authorization: Bearer <session-token>`。

## 1. 握手与 gateway.ready

| 测试 | 结果 |
| --- | --- |
| 无 token 连接 | `HTTP 403`（不是 WS 4401） |
| 错误 token (`?token=invalid-synthetic-token`) | `HTTP 403` |
| 错误 ticket (`?ticket=invalid-synthetic-ticket`) | `HTTP 403` |
| 有效 loopback token `?token=<webapp/session-token>` | 连接成功，`ws.subprotocol=None` |
| `POST /api/webapp/socket-ticket?socket=gateway`（带 session token） | 200，`{"ticket":..., "ttl_seconds":30}`（ticket 43 字符，录制中已脱敏） |
| ticket 作为子协议 `hermes-gateway-ticket.<ticket>` | 连接成功，回选 `hermes-gateway-v1` |
| 同一一次性 ticket 复用（query 形式） | `HTTP 403` |
| `gateway.ping` | `{"jsonrpc":"2.0","id":N,"result":{"ok":true}}` |

首帧是事件帧（无 `id`、无 `session_id`、无 `seq`）：

```json
{"jsonrpc":"2.0","method":"event","params":{
  "type":"gateway.ready",
  "payload":{
    "change_events":true, "heartbeat":true,
    "resumed_handshake":true, "session_authority":true, "reply_surface":true,
    "replay_epoch":"<32hex>", "skin_etag":"dcc9a804ec4ee775", "skin_profile":"default",
    "skin":{"name":"default","..." :"..."}, "profile_skins":{}
  }}}
```

实际 `payload` 键：`change_events, heartbeat, replay_epoch, resumed_handshake, session_authority, reply_surface, skin, skin_etag, skin_profile, profile_skins`。
注意：**`gateway.ready.payload.replay_epoch` 与每个会话的 `replay_epoch` 不同**（每个 session 有独立 epoch；重启后两者都会变化）。

## 2. runtime / capabilities / hello

- `runtime.describe` 结果：

| 字段 | 实际值/形态 |
| --- | --- |
| `instance_id` | 32 位 hex 进程实例 id |
| `profile_id` | `/opt/data/hermes-test-instance/home`（**绝对路径**，不是 `"default"`） |
| `authority_epoch` | 11（本次运行；重启后递增） |
| `capabilities` | `durable-admission-v1, event-replay-v1, local-cli-create-v1, acp-editor-policy-v1, acp-session-mcp-v1, clarify-batch-v1, plugin-rpc-v1, session-client-v1, session-transcript-v1, session-list-picker-v1, session-list-cursor-v1, client-identity-v1, client-activity-v1, slash-exec-attachments-v1` |
| `session_create.sources` | `["acp","cli","gui","oneshot","tool","tui"]`（**不含 `webui`/`desktop`**，但两者别名可用；见下） |
| `session_create.parameters` | `accept_hooks, api_key, base_url, checkpoints, client, client_env, cwd, cwd_explicit, editor, follow_profile_config, ignore_rules, ignore_user_config, max_turns, model, pass_session_id, project_id, provider, reasoning, request_id, row_cwd, run_budget, safe_mode, service_tier, skills, source, title, toolsets, verbose, yolo` |
| `skin` | 完整调色板（录制中省略） |

- `client.capabilities`（`{"server_requests":true,"client":{"name":"nexus-probe","version":"m2","kind":"webapp"}}`）返回：
  - `server_requests`: 21 项 `approval, clarify, device.authorize, device.cancel, device.exec, device.release, display.install.sudo, plugin.request, preview.act, preview.read, secret, setup_beat, sudo, terminal.read, theme.apply, theme.pick, tour, vault.code, vault.save_login, vault.unlock_prompt, window.read`
  - 额外布尔：`declines_not_shown, canonical_clarify_batch, client_activity, client_activity_connection, project_sessions_paging, device_bridge, device_bridge_profiles, device_bridge_connections, device_bridge_allowlist`。
- `client.hello`（带 capabilities、`watermarks:{}`）成功，返回 `{capabilities_result, skin_etag, per_session_replay, open_requests}`；带 watermark 与 `session_epochs` 时 `per_session_replay` 每项含 `{session_id, events, latest_seq, last_sequence, epoch, replay_epoch, truncated, snapshot_required, count, open_requests, error}`，`open_requests` 为空数组。
- 未知方法 `m2.no_such_method` → `{"error":{"code":-32601,"message":"unknown method: ... — not available on this Hermes backend","data":{"reason":"unknown_method"}}}`。

## 3. 会话：create / list / resume / mutate

### session.create

请求示例（实际）：

```json
{"jsonrpc":"2.0","id":N,"method":"session.create","params":{
  "request_id":"m2-turn-normal-1-<run>","source":"webui",
  "client":{"name":"nexus-probe","version":"m2","kind":"webapp"}}}
```

- `source:"webui"` 被接受，结果 `info.source` 实际为 `"gui"`；`source:"gui"` 同样成功。`runtime.describe.session_create.sources` 不含别名，客户端不要按该列表拒绝 `webui`/`desktop`。
- 同一 `request_id` 重复调用返回**同一个 `session_id`**（幂等）。
- 结果（CanonicalSnapshot）实际键：`session_id, stored_session_id, messages, message_count, todo_state, running, authority_epoch, replay_epoch, last_sequence, subscription_id, revision, execution_generation, pending, queue_held, pending_connection, prompts, info, open_requests`。
  - 额外/此前未列字段：`queue_held`, `pending_connection`；`messages` 初始 `[]`；`session_id`/`stored_session_id` 以 `local-<64hex>` 形式。
  - `info` 含 `tools, skills, mcp_servers, version, release_date, provider, enabled_toolsets, tool_availability, source, model, profile_name, profile_id, cwd, terminal_backend, approval_mode, yolo, ...`。

### session.list

- `session.list {scope:"live",limit:50}` → `{scope:"live", sessions:[{session_id,id,title,source,started_at,message_count,model,running}]}`
- `session.list {scope:"stored",limit:20}` → `{scope:"stored", sessions:[], next_cursor:null}`（尚无持久化消息时为空）

### session.resume

- `session.resume {session_id}` → 与 create 相同的 snapshot 键（含 `messages`、`message_count`、`open_requests`、`pending`、`prompts`、`running`、`execution_generation`、`replay_epoch`、`last_sequence`）。
- **没有 `inflight` 字段**：空闲时没有；运行中 resume（`running:true`）也没有，此时 `pending` 中含 `status:"started"` 的 admission（字段含 `admission_id, ref, sequence, status, outcome, authority_epoch, execution_generation, input_id, text, controls, steering, client, automation, display_kind, detached_hold`），`open_requests:[]`、`prompts:[]`。
- M1 中的 `inflight` 应视为旧/契约差异；Swift 请用 `running` + `pending` + `prompts` + `open_requests` + 事件重建。

### session.mutate 与 409

- WS `session.mutate` 缺 `request_id`/`expected_revision`：
  `{"error":{"code":4001,"message":"invalid_params","data":{"reason":"invalid_params","fields":["request_id","expected_revision"]}}}`
- 只带 `request_id` 缺 `expected_revision`：`fields:["expected_revision"]`。
- 正确带 `request_id + expected_revision + expected_generation` 的 `sidebar` 更新成功：result `{session_id, operation:"sidebar", revision:1, pinned:true, execution_generation:0}`，并发出 `session.updated` 事件。
- REST `PATCH /api/sessions/{id}`（无 fence 字段）返回 **HTTP 409**，`detail` 为
  `"client_upgrade_required: this app is out of sync (different versions) with the Hermes backend; update the app to edit sessions"`。
  即：WS 侧是 JSON-RPC `4001 invalid_params + data.fields`，REST 侧才是 `409 client_upgrade_required`。

## 4. 对话流（mock 场景实测）

### 事件信封（实际）

```json
{"jsonrpc":"2.0","method":"event","params":{
  "authority_epoch":11, "execution_generation":1, "admission_id":"<32hex>",
  "type":"message.delta", "session_id":"local-<64hex>", "payload":{...},
  "replay_epoch":"<32hex>", "seq":8
}}
```

- 会话级事件在 `params` 顶层额外带 `authority_epoch, execution_generation, admission_id, replay_epoch, seq`；`seq` 每会话单调递增。
- 全局事件（`sessions.changed`、`platforms.changed`）没有 `seq`，也可能没有 `session_id`。
- `gateway.ready` 是唯一没有 `seq`/`session_id` 的会话外事件之一。

### prompt.submit 返回（canonical admission）

```json
{"admission_id":"<32hex>","ref":{"profile_id":"/opt/data/hermes-test-instance/home","session_id":"local-..."},
 "sequence":58,"status":"queued","outcome":null,"authority_epoch":11,"execution_generation":null}
```

不是 `{status:"streaming"}`；Swift 需保存 `admission_id` 以关联 `message.complete.payload.admission_id` / `pending` / `prompt.cancel`。

### normal 场景事件序列

`session.info, message.start, session.info, session.info, agent.step, thinking.delta, [sessions.changed], thinking.delta, message.delta ×3, thinking.delta, session.info, session.usage, session.info, message.complete, session.info, platforms.changed`

- `message.start.payload` 仅 `{turn_id}`。
- `message.delta.payload`: `{text, turn_id, segment:0, offset}`；normal 3 个 chunk（offset 0/28/56），`sse_multi` 6 个 chunk（offset 0/14/28/42/56/70），`sse_long` 16 个 chunk（offset 0/100/.../1500，文本 1514 字符）。
- `thinking.delta.payload`: `{text}`（即使 mock 未返回 reasoning，也观察到占位/分片文本，如 `"( ͡° ͜ʖ ͡°) reasoning..."` 与空串）。
- `session.info.payload`：出现多个形态——轻量（`stored_session_id,pending,authority_epoch,queue_held,desktop_protocol,running,execution_generation,revision`）与完整（`tools, system_prompt, model, provider, source, profile_id, profile_name, cwd, title, last_active_at, ...`）。**自动标题通过 `payload.title` 更新，未出现 `session.title` 事件**。
- `session.usage.payload` 含 `usage:{model,input,output,reasoning,prompt,completion,total,calls,context_used,context_max,context_percent,context_source,context_estimated,compressions,avg_latency_s,avg_tps,active_subagents}` 及顶层同名字段；`message.complete` 的 `usage` 相同。
- `agent.step.payload`: `{iteration}`（非 M1 核心事件表；Swift 可展示/忽略）。
- `message.complete.payload` 实际键：`text, content, admission_id, outcome, status, usage, persisted_turn`；成功时 `status:"complete", outcome:"completed"`，`persisted_turn` 含 `row_ids, complete, user_row_id, user_row_ids, final_assistant_row_id, submission_id`（`content` 与 `text` 相同，`persisted_turn` 中 row id 均非 secret）。
- 场景摘要：`sse_multi` rc/完成正常；`sse_long` 1514 字符；`slow` 约 5.1s（mock 3.5s + Hermes 开销）；`tool_call` 见下。

### tool_call（`read_file` 合成夹具）

事件顺序：`tool.generating` → `tool.start` → `tool.complete` → `agent.step` → ... → `message.delta ×N` → `message.complete`。

- `tool.start.payload`：`{tool_id, name, context, tool_call_id, tool_name, args}`；实际 `tool_id` 来自模型 `call_mock_<ts>`，`args` 对象。
- `tool.complete.payload`：`{tool_id, name, context, tool_call_id, tool_name, args, is_error:false, result:"<JSON 字符串>", duration_s, inline_diff:null, image_path:null}`；`result` 为**字符串化 JSON**（`read_file` 内容含合成夹具文本），没有 M1 示例中的 `summary` 字段。
- 真实读取夹具：`result` 含 `Synthetic test data for the isolated Hermes instance...`（5 行合成数据），随后 mock 返回 followup 文本并完成。

### stream_abort 场景

- 触发 Hermes 4 次重试（`message.delta` 每次 2 个 chunk，共 4 段重复部分文本；`agent.print` 提示 `Response truncated — ...` 与 `Response still truncated after 4 continuation attempts`）。
- 最终 `message.complete`：`status:"error"`, `outcome:"failed"`, `failure_reason:"truncated"`, `error_surface:{layer:"provider", code:"truncated", retryable:true, provider:"custom", model:"hermes-mock-1", provider_label:"custom"}`, `text` 为四段重复 `MOCK_ABORT_STREAM: s\n...`；`usage.calls:4`。
- Swift 需区分 `status:"error"` + `error_surface`、保留部分文本并避免重复拼接。

## 5. 控制方法

| 方法 | 必需参数 | 成功结果 | 事件/备注 |
| --- | --- | --- | --- |
| `session.interrupt` | `session_id`, `execution_generation`（int） | canonical handle：`{ref, instance_id, authority_epoch, revision, execution_generation, execution_state:"running"}`（**无 `status:"interrupted"`**） | 缺失 generation → `4001 invalid_params`；过期 → `4001 stale_generation`；成功后 `message.complete.status:"interrupted"`（`usage.calls:0`，可带 `partial` 文本，视时机） |
| `session.steer` | `session_id`, `execution_generation`, `text` | `{status:"queued", text, execution_generation, authority_epoch}` | 缺失/过期 → `4001 invalid_params`/`stale_generation`；成功会触发 `message.interim` 与额外 `agent.step`，随后正常 `message.complete`（`status:"complete"`） |
| `prompt.cancel` | `session_id`, `admission_id`（来自 queued submit） | AdmissionStatus：`{admission_id, ref, sequence, status:"terminal", outcome:"cancelled", authority_epoch, execution_generation:null}` | 主 turn 继续，排队 turn 被取消；完成后发出 `message.complete` |
| `prompt.background` | `session_id`, `text` | `{task_id:"bg_<6hex>"}` | 完成事件 `background.complete`：`{task_id, text}`（带 `replay_epoch`,`seq`，无 `session_id` 在 payload） |
| `prompt.btw` | 同 background | `{task_id}` | 未单独测（逻辑同 background；未验证项） |

## 6. 重连 / 重放 / epoch

### 正常重连

- 断开后新连接 `gateway.ready.replay_epoch` 同进程不变；`session.resume` 返回完整 snapshot（含历史 `messages`、`open_requests:[]`、`pending:[]`、`prompts:[]`）。
- `session.events.since` 正确用法：

```json
{"session_id":"local-...","last_sequence":14,"last_seen":14,"replay_epoch":"<session.replay_epoch>"}
```

返回 `{events, latest_seq, last_sequence, epoch, replay_epoch, truncated:false, snapshot_required:false, count, open_requests}`。本次正常会话 `latest_seq=16`，`last_sequence=14` 返回后 2 个事件 `message.complete(seq=15)`、`session.info(seq=16)`；`last_sequence=0` 重放全部 16 个事件。
- **不带 `replay_epoch`**：`truncated:true, snapshot_required:true, events:[]`（即使 sequence 合法）；必须带每会话 epoch。
- `client.hello` 带 `watermarks:{sid:14}`, `session_epochs:{sid:"<session.replay_epoch>"}`, `replay_epoch:<getaway.ready epoch>`：返回 `per_session_replay` 与 `open_requests`，`events` 为同样后 2 个；`open_requests:[]`。

### 隔离实例重启后（`--restart`）

- `gateway.ready.replay_epoch` 变化；`runtime.describe.authority_epoch` 递增（本次 11 → 12）；会话 `session.resume` 的 `replay_epoch` 变化，`last_sequence` 重置为 0，历史 `message_count=2` 保留，`running:false`，`open_requests:[]`。
- `session.events.since`：
  - 旧 `replay_epoch`（无论 sequence=16 或 0）→ `truncated:true, snapshot_required:true`；
  - 新 `replay_epoch` + `last_sequence=0` → `truncated:false, snapshot_required:false, count:0`（新进程 ring 为空；应改用 `session.resume` 快照）；
  - 新 `replay_epoch` + 旧 `last_sequence=16`（大于 latest_seq=0）→ `snapshot_required:true`。
- 结论：重启检测应结合 `gateway.ready.replay_epoch` 与每会话 epoch；epoch 变化/水位超过 latest 时丢弃水位并 `session.resume`。

## 7. 审批与追问（实测均触发）

### approval

- 用 mock `tool_call` → `terminal` `python3 -c "print('NHK-APPROVAL-SYNTHETIC')"`（无害合成命令）。smart 模式调用辅助分类（mock 返回非 APPROVE/DENY/ESCALATE → escalate），产生审批卡片：
  - 事件 `approval.request`，`payload`：`kind:"approval", prompt_id, execution_generation, command, description:"script execution via -e/-c flag", choices:["once","deny","session","always"], runs_on:"local", boundary:{host,tool_host,availability,mounts,network}, why:"Asked because smart review could not clear this on its own...", timeout_s:300, created_at, deadline_at`。
  - 客户端发送 RPC `approval.respond`：

```json
{"jsonrpc":"2.0","id":N,"method":"approval.respond","params":{
  "session_id":"local-...","execution_generation":1,"prompt_id":"<id>","choice":"once"}}
```

  - 事件 `approval.settled`（payload `{prompt_id, execution_generation}`）；随后 `tool.complete` 执行成功，`result` 内含 `"approval":"Command required approval ... and was approved by the user."`；turn `message.complete.status="complete"`。
- **未观察到** server→client `approval` 请求帧（canonical owner 走事件 + RPC；`client.capabilities` 仍列出 `approval` 供兼容/其他传输）。

### clarify

- mock `tool_call` → `clarify`（`questions:[{question:"NHK-M2 synthetic clarify question: choose A or B", choices:["A","B"]}]`）：
  - 事件 `clarify.request`，`payload`：`kind:"clarify", prompt_id, execution_generation, question, choices:["A (Recommended)","B"], multi_select:false, timeout_s:90, created_at, deadline_at`。
  - 客户端 RPC `clarify.respond`：

```json
{"jsonrpc":"2.0","id":N,"method":"clarify.respond","params":{
  "session_id":"local-...","execution_generation":1,"prompt_id":"<id>","answer":"A"}}
```

  - 事件 `clarify.settled`；`tool.complete` 结果含 `{responses:[{question, choices_offered:["A","B"], status:"answered", user_response:"A"}], outcome:"submitted"}`；turn 正常完成。
- 仍应兼容 server→client `clarify` 请求帧（`client.capabilities.server_requests` 中包含 `clarify`；旧 socket 路径可能使用）。

## 8. REST 抽检（loopback 测试实例）

| 端点 | 无鉴权 | 带 `X-Hermes-Session-Token: <test token>` |
| --- | --- | --- |
| `GET /api/health` | 200 `{"ok":true,"version":"1.1.0",...,"auth_required":false}` | — |
| `GET /api/status` | 200；含 `version, auth_required:false, auth_providers:["basic"], bound_host:"127.0.0.1", hermes_home:"/opt/data/hermes-test-instance/home", config_path, env_path, gateway_running:true, gateway_mode:"single", ...` | 同（公开） |
| `GET /api/model/info` | 200 `{model:"hermes-mock-1", provider:"custom", auto_context_length:256000, config_context_length:131072, effective_context_length:131072, capabilities:{}}` | — |
| `GET /api/model/options` | 401 `{"detail":"Unauthorized"}` | 200 `{providers:[{slug:"custom", name:"Custom endpoint", is_current:true, models:["hermes-mock-1"], api_url:"http://127.0.0.1:19420/v1", ...}], model, provider, ...}` |
| `GET /api/auth/providers` | 401 | 200 `{"providers":[]}`（loopback 下为空；`/api/status.auth_providers` 显示 `["basic"]`） |
| `GET /api/auth/me` | — | 200 `{user_id:"local", email:"", display_name:"Local", org_id:"", provider:"loopback", expires_at:0}` |
| `POST /api/auth/ws-ticket` | 401 | **401**（loopback 没有 gated session/cookie；请用 `/api/webapp/socket-ticket?socket=gateway`） |
| `POST /api/webapp/socket-ticket?socket=gateway` | 401 | 200 `{"ticket":"...","ttl_seconds":30}` |
| `GET /api/sessions/{id}` | — | 404（不存在时）；存在时返回会话详情 |
| `PATCH /api/sessions/{id}`（无 `request_id`/`expected_revision`） | 401 | **409**，`detail` 为 `client_upgrade_required: this app is out of sync ...` |

## 9. 与 M1 审计的一致项 / 差异 / Swift 核心修正

### 一致

- `/api/ws` newline-delimited JSON-RPC 2.0；首帧 `gateway.ready`；`hermes-gateway-v1` 子协议；`resumed_handshake:true` 可用 `client.hello` 折叠握手；`gateway.ping` → `{ok:true}`。
- 事件信封 `method:"event"` + `params.type/session_id/payload/seq`；`session.create`/`resume` 返回 canonical snapshot；`session.list`；`session.interrupt/steer`、`prompt.cancel/background`；`session.events.since` 重放；`approval.request/clarify.request` 概念；`session.mutate` 栅栏；`client.capabilities` 声明 server_requests；`REST` 公开路径与鉴权边界。

### 差异 / 额外字段

| 项 | 实际 1.1.0 | M1 摘要/示例 |
| --- | --- | --- |
| 无效 token/ticket | 升级前 **HTTP 403** | 关闭码 4401 |
| `?token=`/`?ticket=` 子协议协商 | 服务端不回选（`None`）；ticket 放子协议才回选 `hermes-gateway-v1` | 只说子协议 `hermes-gateway-v1` |
| `gateway.ready.payload.replay_epoch` vs 会话 `replay_epoch` | 不同层级；每会话独立 | 未区分；Swift 易误用 |
| `session.resume` 的 `inflight` | **不存在**；用 `running`/`pending`/`prompts`/`open_requests` | 写有 `inflight` |
| `session.create/resume` 快照字段 | 多 `queue_held`, `pending_connection` | 列表未列 |
| `prompt.submit` 返回 | canonical admission（`admission_id,ref,sequence,status:"queued",outcome,authority_epoch,execution_generation:null`） | 示例偏简/可能旧版 |
| 事件信封顶层 | 多 `authority_epoch, execution_generation, admission_id, replay_epoch` | 只列 `type/session_id/payload/seq` |
| `message.start` | 仅 `{turn_id}` | 列有 `display_kind/display_text/text/user_text...` |
| `message.complete` 终态 | `status:"complete"` + `outcome:"completed"`；失败 `status:"error", outcome:"failed", failure_reason, error_surface`；中断 `status:"interrupted"` | 示例 `status:"completed"` |
| 标题事件 | 未观察到 `session.title`；标题在 `session.info.payload.title` | 列 `session.title` |
| 额外事件 | `session.info, agent.step, sessions.changed, platforms.changed, agent.print, message.interim, approval.request/settled, clarify.request/settled, background.complete, session.updated` | 核心表未全列 |
| `tool.start/complete` | 多 `context, tool_call_id, tool_name`；complete 多 `is_error, args, image_path`；`result` 常为 JSON 字符串；无 `summary` | 列 `tool_id,name,args,summary,result` |
| `session.interrupt` 返回 | canonical handle（`execution_state:"running"` 等）；无 `status:"interrupted"` | 表写 `{status:"interrupted"}` |
| `session.interrupt/steer` 参数 | 必须 `execution_generation`；错误 `4001 invalid_params`/`stale_generation` | 表描述提到 generation，但未写错误码/必填报错 |
| `session.mutate` 缺栅栏 | WS 返回 `4001 invalid_params + data.fields`；REST `PATCH` 返回 `409 client_upgrade_required` | 只写 REST 409 |
| `session.events.since` | 必须 `replay_epoch`；缺失/错误 `snapshot_required:true`；返回 `epoch` 与 `replay_epoch` 同值 | 参数写 `replay_epoch?` 可选；未强调必带 |
| 审批/追问 canonical 流程 | 事件 `approval.request/clarify.request` + RPC `approval.respond/clarify.respond`；无 server request 帧（本次） | 写 server→client 请求帧 |
| `clarify.request` 字段 | 单个 `question`, `choices`；`clarify.respond.answer` 为字符串 | 写 `questions[]`/`answers{}`（server request 形态） |
| REST `/api/auth/ws-ticket` | loopback test token 下 401；用 `/api/webapp/socket-ticket?socket=gateway` | 记 `/api/auth/ws-ticket` 需认证；未区分 loopback |
| `runtime.describe.profile_id` | 绝对路径 `/opt/data/hermes-test-instance/home` | 示例/UI 可能期望 `"default"` |
| `session_create.sources` | 不含 `webui`/`desktop`，但别名接受并归一为 `gui` | 提到别名服务端接受 |

### 需 Swift 核心修正的具体点

1. **握手错误处理**：对 WS upgrade 失败按 HTTP 403 处理（不仅监听 close 4401）；区别 loopback token/query-ticket 与 `hermes-gateway-ticket.<ticket>` 子协议；若需要服务端回选子协议，使用 ticket 子协议；`/api/auth/ws-ticket` 在 loopback token 下不可用，改用 `/api/webapp/socket-ticket?socket=gateway`（或 gated 登录后的 ticket）。
2. **会话 ID 与快照**：`session_id` 允许 `local-<64hex>`；`profile_id` 允许绝对路径；不要要求 `inflight`；解析 `pending`（含运行中 started admission）、`prompts`、`open_requests`、`queue_held`、`pending_connection`；`session.resume`/create 必须有 `request_id` 幂等键。
3. **事件解析**：从 `params` 顶层读取 `authority_epoch/execution_generation/admission_id/replay_epoch/seq`；允许无 `seq`/无 `session_id` 的全局事件（`sessions.changed`、`platforms.changed`）；`session.title` 缺失时用 `session.info.payload.title`；新增事件类型白名单（`session.info`, `agent.step`, `agent.print`, `message.interim`, `approval.request/settled`, `clarify.request/settled`, `background.complete`, `session.updated` 等）。
4. **message.complete 映射**：主状态用 `status`（`complete|error|interrupted|paused` 等）+ `outcome`（`completed|failed|interrupted|cancelled`）；成功兼容 `complete`（不要只匹配 `completed`）；失败处理 `failure_reason` 与 `error_surface`（如 provider/truncated/retryable）并保留 `text` 部分内容；`content` 与 `text` 重复时只取一次；`usage` 结构含 `calls/context_used/...`。
5. **工具事件**：解析 `tool_call_id/tool_name/context`；`tool.complete.result` 可能是 JSON 字符串（`read_file`/`terminal`/`clarify`），需二次 `JSON.parse`；检查 `is_error`；`args` 对象；无 `summary` 时从 result 生成摘要。
6. **控制参数与错误**：`session.interrupt`/`session.steer` 必须携带当前 `execution_generation`（从 snapshot 或最新 `session.info` 顶层获取；每次 turn 递增）；处理 `4001 stale_generation`（刷新快照/重试）和 `invalid_params`；不要用 `session.interrupt` 返回的 `execution_state` 当最终状态，等待 `message.complete`；`session.steer` 兼容 `message.interim`；`prompt.cancel` 发送 `session_id + admission_id`；`prompt.background` 监听 `background.complete`（payload `task_id,text`）。
7. **重放**：记录每会话 `replay_epoch`（来自 `session.create/resume`，不是 `gateway.ready`）；`session.events.since` 与 `client.hello.session_epochs` 同时传该 epoch + last_sequence；收到 `snapshot_required/truncated` 或 `gateway.ready.replay_epoch` 变化时丢水位并 `session.resume`；注意重启后 `last_sequence` 归零、历史仍可从 `messages` 恢复。
8. **审批/追问**：除 server→client `approval`/`clarify` 请求帧处理外，必须处理事件形式：`approval.request` → `approval.respond`（`prompt_id, execution_generation, choice`）+ 等 `approval.settled`；`clarify.request` → `clarify.respond`（`prompt_id, execution_generation, answer`）+ 等 `clarify.settled`；保留 `boundary/why/choices/timeout_s/deadline_at` 字段；`choices` 顺序是服务端提供的。
9. **REST 鉴权**：`X-Hermes-Session-Token` 或 Bearer；`/api/status` 公开但含 `auth_required/auth_providers/bound_host`；`/api/auth/providers` 在 loopback 可能为空；`PATCH /api/sessions/{id}` 需 `request_id+expected_revision` 否则 409 `client_upgrade_required`；WS mutate 缺栅栏为 `4001 invalid_params + data.fields`。
10. **`session.mutate` 栅栏**：同时发送 `request_id`, `expected_revision`（及按需 `expected_generation`）；处理 `session.updated` 事件更新 pinned/title 等。

## 10. 未验证项（待确认）

- **gated 模式**（`auth_required:true`、登录 cookie/native token）：WS 是否实际发 4401 关闭码、`/api/auth/ws-ticket` 成功响应、`?token=`（native token）与 `/api/webapp/socket-ticket` 在 gated 下的差异；本次 loopback 测试未开启 gate。
- `open_requests` 非空重放（待答审批/追问时断开重连）、`request.cancel`/`approval.cancelled` 事件；多问题 clarify 的 `clarify.lock` 批量流程；`approval.respond` 的 `session/always/deny` 分支与 `include`/schedule 类型。
- `session.redirect`、`prompt.steer_queued`、`prompt.replace_queued`、`prompt.resume_queue`、`prompt.resolve_unknown`、`session.detach`、`session.activate`、`session.transcript` 分页、压缩/重命名/分支/删除的完整结果。
- 运行中重启（turn 未完成）后的 unknown 输入结算、`prompt.resolve_unknown`；多 viewer/跨端同步；`client.activity`；server→client 的 sudo/secret/vault/device/window 等。
- 文件/媒体 attach、TTS/ASR、cron/kanban/subagent、WebSocket 消息分片/大 payload、代理 Host/Origin 白名单与 TLS。
- 官方 App 真机对以上帧的兼容性（登录门禁、Basic vs Nous OAuth、ticket 方式等）；本次仅隔离 WebSocket 协议实测。
- 生产 `/api/ws` 未测试（未连接 9119/8642）。

## 11. 隔离实例与生产未变证据（录制完成后）

- 隔离实例：`bin/status.sh` rc=0；gateway `127.0.0.1:19419`、mock `127.0.0.1:19420`，health `ok:true`、`auth_required:false`；`HERMES_HOME=/opt/data/hermes-test-instance/home`；cwd 测试实例目录；无生产数据 fd；场景已复位 `normal`。
- 测试实例在 `--restart` 测试中按计划停止并重启（仅隔离实例，未触碰生产）；重启后 health 通过，令牌文件仍为 600。
- 生产：PID 270 / 17490 存活且未重启；`/opt/data/config.yaml`（mtime `1798139159`, size `126862`）与 `/opt/data/.env`（mtime `1797611859`, size `28033`）未变；生产 `/api/health` 200（`auth_required:true`）。
- 本录制脚本仅发起与 `127.0.0.1:19419/19420` 的连接，未请求 9119/8642，未抓取其他流量，未修改 `/opt/data/nexus` 或其他生产文件；未提交 git。

## 12. 参考

- `/opt/data/nexus-hermeskit-research/upstream/M1-官方源码许可证与协议审计.md` §3
- `/opt/data/nexus-hermeskit-research/upstream/M1-route-index.md`
- `/opt/data/hermes-test-instance/README.md`
- 运行实例源码：`/opt/hermes/tui_gateway/`、`/opt/hermes/gateway/session_*.py`（只读核对方法/字段）
