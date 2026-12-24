# M2/M3 Hermes 协议模拟网关与测试夹具（FIXTURES）

- 任务：`tsk_b281d6ef2d`（初版）→ `tsk_03d2be94d3`（canonical 审批事件与折叠握手增强）
- 分支：`feat/hermeskit-fixtures`（基线 `905c1c3`；初版提交 `9e72190`；本次增强提交 SHA 见分支 HEAD/交付报告）
- 位置：`tests/hermes-compatibility/**`（实现 + 自测 + 使用说明）与本文件
- 协议依据（优先级从高到低）：
  1. **真实录制**：`/opt/data/nexus-hermeskit-research/protocol-recordings/`（2026-12-25，run `m2-1798141879`，隔离 Hermes 1.1.0 @`064c0c9`，对象仅 `127.0.0.1:19419`，434 帧；`frames.jsonl` 为主证据，`README.md`/`summary.json` 为摘录。若 README 摘要与 frames 冲突，以 frames 为准——例如中断的 `message.complete`：frames 为 `status:"interrupted"` + `outcome:"cancelled"`，README §9 概写 `outcome:"interrupted"`）；
  2. **client-behavior 文档**：`/opt/data/nexus-hermeskit-research/client-behavior/01-connection-lifecycle.md`、`02-event-processing.md`、`03-interaction-control.md`、`05-state-machines-and-sequences.md`、`06-m1-diff.md`；
  3. **M1 审计**：`/opt/data/nexus-hermeskit-research/upstream/M1-官方源码许可证与协议审计.md` §3 与上游 `hermes-agent@50deabc` 契约源码。
- 边界：只改 `tests/hermes-compatibility/**` 与 `docs/hermes-integration/FIXTURES.md`；不碰 `ios/`、`project.yml`、workflow、其他 worktree/worker 文件；不连接生产或隔离实例 19419；不含任何真实凭据；纯 Python 标准库。

---

## 0. 结论先行

- 夹具同时提供 **legacy** 与 **canonical** 两条 `session_authority` 线，运行期可切换：
  - legacy（默认）：`gateway.ready` 无 `session_authority`；`approval`/`clarify` 走服务端→客户端 JSON-RPC 请求帧，取消/超时发 `request.cancel` + `approval.cancelled`；
  - canonical：`gateway.ready` 携带 `session_authority:true`、`resumed_handshake:true`、`reply_surface:true`（与 1.1.0 录制键集一致）；审批/追问走 **`approval.request`/`clarify.request` 事件** → **`approval.respond`/`clarify.respond` RPC** → **`approval.settled`/`clarify.settled` 事件**，不发 server→client JSON-RPC 请求帧；多端同时打开时任一端回答后所有 viewer 都收到 `.settled`。
- 真实 1.1.0 对齐的 10 项均已落地并由测试覆盖：① ready 键集；② canonical 审批/追问事件 + RPC + settled；③ `session.resume` 无 `inflight`（`running`/`pending`/`prompts`/`open_requests`，`pending` 含 `started` admission）；④ 无 `session.title`，标题走 `session.info.payload.title`（另有 `session.updated`）；⑤ `message.complete` `status:"complete"` + `outcome:"completed"`（error/failed；interrupted/cancelled）；⑥ 事件信封顶层 `authority_epoch/execution_generation/admission_id/replay_epoch/seq`，全局事件无 `seq`；⑦ `session.interrupt/steer/redirect` 必带整数 `execution_generation`（缺失 `4001 invalid_params` + `data.fields:["execution_generation"]`，过期 `4001 stale_generation`）；⑧ `session.events.since`/`client.hello` 必带每会话 `replay_epoch`（缺失/错误 → `truncated:true`+`snapshot_required:true`+`events:[]`）；⑨ WS 鉴权失败默认握手前 `HTTP 403`，`hermes-gateway-ticket.<ticket>` 子协议才回选 `hermes-gateway-v1`；⑩ `session.mutate` 缺栅栏返回 `4001 invalid_params` + `data.fields`。
- `client.hello` 折叠握手：`session_authority:true` 且 `resumed_handshake:true` 时返回 `capabilities_result`/`skin_etag`/`per_session_replay`/`open_requests`；`client.hello` 不可用（legacy 线或 `resumed_handshake:false` 开关）时回 `-32601`，客户端在同 socket 回退 `client.capabilities` + 逐会话 `session.events.since`（不重拨）。
- 场景从 15 增至 **26**（新增 `gated_auth_4401` 与 10 个 `canonical_*`）；自测从 30 项增至 **44 项**，`bash tests/hermes-compatibility/run_selftest.sh` 真实全绿（见 §8）。
- 默认监听 `127.0.0.1:19501`（回环，避开 19419）；冒烟用 `19511`。

---

## 1. 启动、端口与配置

```bash
bash tests/hermes-compatibility/start_fixture.sh                  # 127.0.0.1:19501, legacy normal
bash tests/hermes-compatibility/start_fixture.sh canonical_normal # 位置参数=场景名
FIXTURE_PORT=19501 FIXTURE_SCENARIO=canonical_approval_hold \
  FIXTURE_TOKEN_FILE=/path/to/token bash tests/hermes-compatibility/start_fixture.sh
bash tests/hermes-compatibility/stop_fixture.sh

python3 tests/hermes-compatibility/gateway_fixture.py serve --port 19501 --scenario canonical_normal
python3 tests/hermes-compatibility/gateway_fixture.py serve --scenario-file my-scenarios.json
python3 tests/hermes-compatibility/gateway_fixture.py scenarios
python3 tests/hermes-compatibility/gateway_fixture.py version

bash tests/hermes-compatibility/run_selftest.sh
```

| 变量 | 默认 | 说明 |
|---|---|---|
| `FIXTURE_HOST` | `127.0.0.1` | 绑定地址；控制端点无鉴权，仅建议回环 |
| `FIXTURE_PORT` | `19501` | 端口；避开 19419 |
| `FIXTURE_SCENARIO` | `normal` | 场景名；也可作为脚本 `$1` |
| `FIXTURE_SCENARIO_FILE` | 空 | 自定义场景 JSON |
| `FIXTURE_STATE_DIR` | `tests/hermes-compatibility/.run` | pid/log/url 目录（gitignore） |
| `FIXTURE_TOKEN_FILE` | 空 | token 文件路径；只传路径，不回显/不落日志 |
| `HERMES_FIXTURE_TOKEN` | 未设 | 环境变量注入 token（推荐；CLI 默认读它） |
| `FIXTURE_NO_AUTH` | `0` | `1` 关闭鉴权（调试） |
| `FIXTURE_NO_CONTROL` | `0` | `1` 关闭 `/__fixture/*` |

Token 解析顺序：`--token` > `$HERMES_FIXTURE_TOKEN` > `--token-file` > 默认 `fixture-token`（公开夹具值，不是凭据）。日志只打印地址/场景/auth/control，不打印 token。

控制端点（`--no-control` 可关；仅回环）：

| 方法 | 路径 | 作用 |
|---|---|---|
| GET | `/__fixture/scenario` | `{name, config}` |
| POST | `/__fixture/scenario` | body `{name?, overrides?}`；切换场景并返回配置；非法名/字段 400 |
| POST | `/__fixture/reset` | body `{scenario?, overrides?}`；断开连接（1001）、取消任务、清空会话/pairing/cron，轮换 epoch |
| POST | `/__fixture/disconnect` | body `{code?=1011, reason?, bump_epoch?=true}`；所有 WS 按指定码断开，可选轮换 epoch |
| GET | `/__fixture/state` | 会话/连接/epoch 摘要（无 token/密钥） |

---

## 2. 双 `session_authority` 模式（legacy vs canonical）

| 维度 | legacy（默认，旧传输/M1 兼容） | canonical（真实 1.1.0 录制对齐） |
|---|---|---|
| 切换 | 默认；或 `authority_mode:"legacy"` | 场景 `canonical_*`；或 overrides `{"authority_mode":"canonical"}` |
| `gateway.ready` | `skin, skin_etag, change_events, heartbeat, replay_epoch, skin_profile, profile_skins`（**无** `session_authority`/`resumed_handshake`/`reply_surface`） | 上述 7 键 + `resumed_handshake, session_authority:true, reply_surface:true`（与录制键集完全一致） |
| `client.hello` | `-32601`（未宣告折叠 → 客户端走 legacy 序列） | `resumed_handshake:true` 时可用；`resumed_handshake:false` 时 `-32601`（同 socket 回退测试） |
| 审批下发 | 服务端→客户端 JSON-RPC 请求 `{"id":"srq-N","method":"approval","params":{...}}`（`choices` 顺序 `once,session,always,deny`） | 事件 `approval.request`（`choices` 顺序 `once,deny,session,always`）；`open_requests` 为空 |
| 追问下发 | 服务端请求 `{"id":"srq-N","method":"clarify","params":{"questions":[{qid,question,choices,multi_select}]}}` | 事件 `clarify.request`（扁平单题 `question/choices/multi_select`）；`open_requests` 为空 |
| 回答 | 同 `id` 的 JSON-RPC 响应帧，或 `approval.respond`/`clarify.respond`/`clarify.lock`/`request.answer` | `approval.respond` / `clarify.respond`（`session_id, execution_generation, prompt_id, choice|answer`）/ `clarify.lock` |
| 结束/取消事件 | `approval.settled` 无；超时/取消/中断发 `request.cancel{id,method,reason}` +（approval）`approval.cancelled{...}` | 回答、超时、取消、中断均发 `approval.settled`/`clarify.settled {prompt_id, execution_generation}`；**不**发 `request.cancel`/`approval.cancelled` |
| 工具完成结果 | approval：`{ok,choice,denied,approval}`；clarify：`{answers:{qid:answer}}` | 同 approval 形状；clarify：`{responses:[{question,choices_offered,status,user_response}], outcome}`（录制形状） |
| 快照兼容字段 | 默认含 `inflight` / `queued` / `pending_approval`（M1 旧客户端；brief ③） | 默认**不含**（真实 1.1.0 录制）；可用 `compat_resume_fields:true` 叠加 |
| 持久化提示 | 无 | 无 |

`compat_resume_fields`：`null`（默认）= 自动（legacy 加、canonical 不加）；`true` 强制加；`false` 强制不加。聚合到快照的内容：`inflight`（运行中 `{assistant, streaming, user, display_kind, corrections, correction_offsets, error, status, error_surface}`，空闲 `null`）、`queued:[{user}]`、`pending_approval:[<prompt>]`。

---

## 3. 场景矩阵（26 个）

**legacy 线（16）**

| 场景 | 关键配置 | 预期行为 |
|---|---|---|
| `normal` | `chunk_size=4` | 正常一轮：`message.start` → `message.delta*` → `message.complete(status=complete, outcome=completed)`；文本 `你好，我是 Nexus Hermes 协议夹具。` |
| `slow_stream` | `chunk_size=2`, `chunk_delay_ms=60` | 慢流；中断/取消/hold_queue/引导重定向 |
| `long_output` | 约 2029 字符, `chunk_size=80`, `chunk_delay_ms=2` | 26 个 delta |
| `tool_failure` | `tool_use`, `tool_fail` | `tool.start` → `tool.complete(is_error=true, result.error="fixture tool failed")` → 文本完成 |
| `approval_hold` | `tool_use`, `approval_mode=hold` | 服务端 `approval` 请求（`choices` legacy 顺序）；批准 → 流式完成；拒绝 → `审批被拒绝，未执行命令。` |
| `approval_timeout` | `approval_timeout_ms=300` | `request.cancel(reason=timeout)` → `approval.cancelled` → `tool.complete(cancelled)` → `message.complete(status=interrupted, outcome=cancelled, error=approval_timeout)` |
| `approval_cancel` | `approval_cancel_ms=150` | 同上，`reason/error` 为 cancelled / approval_cancelled |
| `clarify_hold` | `tool_use`, `clarify_mode=hold` | 服务端 `clarify` 请求（`questions[]`）；`clarify.lock`/`clarify.respond` 回答；`tool.complete.result.answers` |
| `clarify_timeout` | `clarify_timeout_ms=300` | 仅 `request.cancel(method=clarify, reason=timeout)` → `tool.complete(cancelled)` → interrupted，`error=clarify_timeout` |
| `clarify_cancel` | `clarify_cancel_ms=150` | 同上，`reason=cancelled`、`error=clarify_cancelled` |
| `reconnect_replay` | `tool_use`, `chunk_size=3`, `chunk_delay_ms=25`, `replay_limit=64` | 断线后 turn 继续、事件入环；重连 `events.since` 补齐尾部 |
| `replay_gap` | `replay_limit=4`, `chunk_size=3` | 事件超过 4 条后旧游标 → `snapshot_required:true, truncated:true, events:[]`；`session.resume` 拉快照 |
| `concurrent_sessions` | `chunk_size=3`, `chunk_delay_ms=15` | 多会话/多连接交错、按 `session_id` 隔离、每会话 seq 独立连续 |
| `server_disconnect` | `disconnect_after_events=2`, `disconnect_code=1011`, `bump_epoch=true` | 第 2 条事件后所有 WS 1011 关闭；`authority_epoch+1`、每会话 `replay_epoch` 换新、回放环清空、`last_sequence=0`；在途 turn 丢弃（不补发 `message.complete`，保留 user 行）；每次激活只触发一次 |
| `client_upgrade_required` | `client_upgrade_required=true` | legacy 下 REST `PATCH /api/sessions/{id}` 缺 fence → 409 |
| `gated_auth_4401` | `authority_mode=canonical`, `auth_failure_mode=close_4401` | 鉴权失败先接受升级再以 4401 关闭（M1 gated 备选路径；对比默认 HTTP 403） |

**canonical 线（10）**

| 场景 | 关键配置 | 预期行为 |
|---|---|---|
| `canonical_normal` | canonical | 真实形状一轮（见 §4/§5） |
| `canonical_slow_stream` | canonical + 慢流 | 运行中 resume（`pending` 含 `started`）、interrupt/steer/并发 |
| `canonical_hello_fallback` | canonical, `resumed_handshake=false` | `client.hello` `-32601`；同 socket `client.capabilities` + `events.since` 可用 |
| `canonical_segment_boundary` | canonical, `tool_use`, `emit_segment_boundary=true`, `chunk_size=4` | `message.delta{text:null,turn_id,segment:0,offset:0}` 段边界 → 工具 → 回复在 `segment:1` 流式输出 |
| `canonical_approval_hold` | canonical, `tool_use`, `approval_mode=hold` | `approval.request` → `approval.respond` → `approval.settled` → `tool.complete` → 流式完成；多端 settled |
| `canonical_approval_timeout` | `approval_timeout_ms=300` | `approval.request` → `approval.settled`（超时撤回，推演）→ `tool.complete(cancelled)` → interrupted，`error=approval_timeout` |
| `canonical_approval_cancel` | `approval_cancel_ms=150` | 同上，`error=approval_cancelled` |
| `canonical_clarify_hold` | canonical, `tool_use`, `clarify_mode=hold` | `clarify.request`（扁平单题）→ `clarify.respond`/`clarify.lock` → `clarify.settled` → `tool.complete(responses/outcome)` → 文本完成 |
| `canonical_clarify_timeout` | `clarify_timeout_ms=300` | `clarify.request` → `clarify.settled` → cancelled → interrupted，`error=clarify_timeout` |
| `canonical_clarify_cancel` | `clarify_cancel_ms=150` | 同上，`error=clarify_cancelled` |

覆盖字段：`reply_text, chunk_size, chunk_delay_ms, start_delay_ms, tool_use, tool_fail, tool_name, tool_command, approval_mode, approval_timeout_ms, approval_cancel_ms, clarify_mode, clarify_timeout_ms, clarify_cancel_ms, clarify_questions, replay_limit, disconnect_after_events, disconnect_code, disconnect_reason, bump_epoch_on_disconnect, authority_mode, auth_failure_mode, require_replay_epoch, message_start_verbose, emit_segment_boundary, compat_resume_fields, resumed_handshake, client_upgrade_required, background_delay_ms`。未知字段/非法值 400 且不改原场景。

场景文件（`--scenario-file`）支持 `{"default_scenario":"custom","scenarios":{...}}`、单场景 `{"name":"custom",...}`、flat override `{"chunk_size":7}`（覆盖 `normal`）三种形态。

---

## 4. 支持能力（与真实 1.1.0 对齐后的口径）

### 4.1 传输、鉴权与握手

| 能力 | 状态 | 细节 |
|---|---|---|
| 端点 | 支持 | `/api/ws`（同端口 HTTP/1.1 升级）；不做 `/api/event`、`/api/pty` 等 |
| 鉴权失败（默认） | **HTTP 403** | 升级前拒绝，响应 `{"detail":"Forbidden"}`；无 token / 错 token / 错 ticket / 复用 ticket（真实 1.1.0 录制） |
| 鉴权失败（开关） | 4401 | `auth_failure_mode="close_4401"`（场景 `gated_auth_4401`）：先 101 再 Close 4401 `unauthorized`（M1 gated） |
| 子协议 | 支持 | `?token=`/`?ticket=` 查询参数不回声子协议（`selected=None`）；`hermes-gateway-ticket.<ticket>` 子协议（native dial，同时提供 `hermes-gateway-v1`）→ 回选 `hermes-gateway-v1`；ticket 子协议仅用于取票不回声 |
| token 鉴权 | 支持 | `?token=`、`Authorization: Bearer`、`X-Hermes-Session-Token` |
| ticket 鉴权 | 支持 | 30s、一次性、内存态；`?ticket=`、子协议 `hermes-gateway-ticket.<t>`、`X-Hermes-Gateway-Ticket` 头；铸造：`POST /api/auth/ws-ticket` 与 `POST /api/webapp/socket-ticket?socket=gateway`（均需认证） |
| 心跳 | 支持 | `gateway.ping` → `{"jsonrpc":"2.0","result":{"ok":true},"id":<id>}`（读循环直回，不排队）；`ping` → `{pong:true}` |
| 关闭码 | 支持 | 正常 1000、重置 1001、协议错误 1002、过大 1009、服务端断开 1011、gated 鉴权失败 4401 |
| `gateway.ready` | 支持 | legacy 7 键；canonical 10 键（见 §2/§5）；无 `session_id`/`seq` |
| TLS | 不支持 | 仅明文 loopback `ws://`/`http://` |

### 4.2 发现、能力与 `client.hello`

- `runtime.describe`：`instance_id:"fixture-instance"`、`profile_id:"default"`、`authority_epoch`、14 项 canonical 能力（`durable-admission-v1`、`event-replay-v1`、`session-transcript-v1`、`session-list-cursor-v1`、`client-identity-v1`、`client-activity-v1` 等）、`session_create.sources:["acp","cli","gui","oneshot","tool","tui"]`、`session_create.parameters` 与录制一致（29 项：`accept_hooks, api_key, base_url, checkpoints, client, client_env, cwd, cwd_explicit, editor, follow_profile_config, ignore_rules, ignore_user_config, max_turns, model, pass_session_id, project_id, provider, reasoning, request_id, row_cwd, run_budget, safe_mode, service_tier, skills, source, title, toolsets, verbose, yolo`）、`skin`。
- `client.capabilities`：返回录制中的 21 项 `server_requests`（`approval, clarify, device.authorize, device.cancel, device.exec, device.release, display.install.sudo, plugin.request, preview.act, preview.read, secret, setup_beat, sudo, terminal.read, theme.apply, theme.pick, tour, vault.code, vault.save_login, vault.unlock_prompt, window.read`）与全 `true` 布尔（`declines_not_shown, canonical_clarify_batch, client_activity, client_activity_connection, project_sessions_paging, device_bridge, device_bridge_profiles, device_bridge_connections, device_bridge_allowlist`）。夹具实际只会下发 `approval`/`clarify`（legacy）；其余仅声明。
- 未知方法：`-32601`，message `"unknown method: <m> — not available on this Hermes backend"`，`data:{"reason":"unknown_method"}`（录制原文）。
- `client.hello`：`params` 支持 `capabilities{server_requests,client}`、`watermarks{sid:seq}`（≤256）、`session_epochs{sid:epoch}`、`replay_epoch`（忽略）、`session_profiles`；返回 `{capabilities_result, skin_etag, per_session_replay, open_requests}`；`per_session_replay` 每项含 `{session_id, events, latest_seq, last_sequence, epoch, replay_epoch, truncated, snapshot_required, count, open_requests:null, error}`，未知会话 `error:"not_found"`；`open_requests` 仅 legacy 服务端请求（canonical 恒 `[]`）。
- 可用性：`is_canonical() and scenario.resumed_handshake` 为真才服务 `client.hello`；否则 `-32601`。legacy 线 ready 不宣告 `resumed_handshake`；`canonical_hello_fallback` / overrides `resumed_handshake:false` 测试同 socket 回退序列：`client.hello` 失败 → `client.capabilities{server_requests:true}` → 逐会话 `session.events.since`（无需重连、无需重新 create）。
- `gateway.capabilities`：`{server_requests, resumed_handshake, change_events, skin_etag}`（`resumed_handshake` 取有效值）。
- `client.activity`：校验 `sessions` 列表/≤16 后返回 `{}`（桩）。

### 4.3 会话方法

| 方法 | 状态 | 与录制对齐后的行为 |
|---|---|---|
| `session.create` | 支持 | `source` 接受 `cli/tui/gui/acp/tool/oneshot` 及别名 `desktop/webui→gui`（录制：`sources` 不含别名但别名可用）；`request_id` 幂等；`title/cwd/model/provider/hidden/client` 等；返回快照；创建即附加当前连接；广播 `sessions.changed` |
| `session.resume` | 支持 | 附加连接并返回快照：`session_id, stored_session_id, messages, message_count, todo_state, running, authority_epoch, replay_epoch, last_sequence, subscription_id, revision, execution_generation, pending, queue_held, prompts, info, pending_connection, open_requests`；**真实 1.1.0 无 `inflight`/`queued`/`pending_approval`**（canonical 默认不返回；legacy 默认带 compat 三字段，可覆盖）。运行中 `pending` 首项为 `started` admission（`controls:[]`），队列项 `status:"queued"`、`controls:["steer","replace"]`；`messages` 行同时含 `text` 与 `content`（真实为 `content`） |
| `session.detach` | 支持 | 按本连接 `subscription_id` 解除订阅；不匹配 `detached:false`；不杀运行中 turn |
| `session.list` | 支持（简化） | `scope=live|stored`、`limit`、`query`、`workspace`、`picker`、`include_hidden`；`stored` 支持 `cursor="offset:N"` / `next_cursor`；`created_at` 倒序；`live` 排除已归档 |
| `session.transcript` | 支持（简化） | `limit`、`order=oldest|latest`、`cursor="offset:N"`；行 `row_kind:"message"`；无压缩链/无子代理 |
| `session.events.since` | 支持 | `last_sequence`（优先）或 `last_seen`、**必须 `replay_epoch`**（默认 `require_replay_epoch:true`；缺失/错误/游标超前/环溢出 → `truncated:true, snapshot_required:true, events:[], latest_seq, last_sequence=latest`）；正常返回 `seq` 大于游标的保留事件（事件 params 原样，含 `authority_epoch`/`execution_generation`/`admission_id`/`replay_epoch`/`seq`）、`epoch`/`replay_epoch`=会话当前 epoch、`open_requests` |
| `session.interrupt` | 支持 | **必须整数 `execution_generation`**：缺失/非整数 → `4001 invalid_params` `data:{reason:"invalid_params", fields:["execution_generation"]}`；不等于当前值 → `4001 stale_generation` `data:{reason:"stale_generation", execution_generation, got}`；返回 canonical handle `{ref, instance_id, authority_epoch, revision, execution_generation, execution_state}`（不返回 `status`）；`hold_queue` 置 `queue_held` 并返回 `hold_stored:true`；`resume:true` 令 `message.complete.paused=true`；中断的 `message.complete` 为 `status:"interrupted", outcome:"cancelled"` |
| `session.steer` | 支持 | **必须 `execution_generation`**（同上错误码）；运行中 → `{status:"queued", text, execution_generation, authority_epoch}`（录制无 `submission_id`），文本记录到当前 turn（不注入模型回复）；空闲（generation 匹配）→ `{status:"rejected", text, execution_generation, authority_epoch, delivered:false}`（推演） |
| `session.redirect` | 支持 | **必须 `execution_generation`**；入队下一 turn（空闲则立即开始），返回 `{status:"redirected", text, execution_generation, authority_epoch, submission_id}`（`submission_id` 为契约可选字段，推演） |
| `session.mutate` | 支持 | 缺 `request_id`/`expected_revision` → `4001 invalid_params` + `data:{reason:"invalid_params", fields:[...]}`（录制：`["request_id","expected_revision"]` / 仅缺时 `["expected_revision"]`）；`request_id` 幂等；`expected_revision` 不匹配 → `4001 revision_conflict`；`expected_generation` 可选；结果含 `execution_generation`；**成功发 `session.updated` 事件（payload==回执）**；带 `title` 的变更另发 `session.info`（`payload.title`）；**不发 `session.title`**；支持 `rename/archive/sidebar/model/reasoning/workspace/edit_policy/delete/branch`；`rewind/reset/compress/import` 仅 ack + revision+1；未知 operation → `4001 unknown_operation` |

### 4.4 事件与流式

**信封**：`params = {type, session_id, payload, seq, replay_epoch, authority_epoch, execution_generation}`；turn/prompt 事件顶层另有 `admission_id`（录制）。全局事件（`gateway.ready`、`sessions.changed`）无 `session_id`/`seq`。会话事件 `seq` 从 1 单调递增；按 `replay_limit` 保留（默认 512），溢出记录 `discarded_through`。

| 事件 | 状态 | payload 关键字段（对齐后） |
|---|---|---|
| `gateway.ready` | 支持 | 见 §2/§4.1 |
| `message.start` | 支持 | 单 viewer 提交者只有 `{turn_id}`（录制）；存在其他 viewer 或 `message_start_verbose:true` 时附加 `user_text,text,display_kind:"message",display_text,user_submission_id` |
| `message.delta` | 支持 | `{text, turn_id, segment, offset}`；`text:null` 为段边界（`canonical_segment_boundary` / `emit_segment_boundary:true` 时在工具前发 `segment:0, offset:0` 边界，之后回复从 `segment:1, offset:0` 起）；`offset` 为段内已发送 UTF-16 码元 |
| `message.complete` | 支持 | 成功：`{text, content, admission_id, outcome:"completed", status:"complete", usage, persisted_turn:{row_ids, complete:true, user_row_id, user_row_ids, final_assistant_row_id, submission_id}}`；中断：`{text, content, admission_id, outcome:"cancelled", status:"interrupted", usage, persisted_turn:{row_ids:[user_row_id], complete:false, ...}}`（录制；无 `partial`/`error` 键；`paused:true` 仅在 `resume:true`；approval/clarify 超时/取消额外带 `error: approval_timeout|approval_cancelled|clarify_timeout|clarify_cancelled`，属夹具推演字段）；错误：`{text, content, admission_id, outcome:"failed", status:"error", error, failure_reason:"internal", error_surface, usage, persisted_turn:{...complete:false}}` |
| `tool.start` | 支持 | `{tool_id, name, context, tool_call_id, tool_name, args}` |
| `tool.complete` | 支持 | `{tool_id, name, context, tool_call_id, tool_name, args, is_error, result, duration_s, inline_diff:null, image_path:null}`（无 `summary`/`result_text`）；`result` 为 JSON 值对象（真实录制中 terminal/read_file/clarify 为 JSON 字符串，客户端需两种都兼容——见 §7） |
| `approval.request` / `clarify.request` | 支持（canonical） | 见 §4.5 |
| `approval.settled` / `clarify.settled` | 支持（canonical） | `{prompt_id, execution_generation}` |
| `request.cancel` | 支持（legacy） | `{id, method, reason}`（超时/取消/中断） |
| `approval.cancelled` | 支持（legacy） | `{session_id, stored_session_id, reason, cancelled_count:1, request_ids:[prompt_id]}` |
| `session.updated` | 支持 | payload==`session.mutate` 回执（`session_id, operation, revision, execution_generation, ...`） |
| `session.info` | 支持（局部） | `session.mutate rename/title` 后发（`stored_session_id, pending, authority_epoch, queue_held, desktop_protocol, running, execution_generation, revision, title, archived, model, source, last_active_at, profile_id, profile_name, cwd`）；正常 turn 中间不额外发（真实录制有，见 §7） |
| `background.complete` / `btw.complete` | 支持 | `{task_id:"bg_<6hex>"/"btw_<6hex>", text, question?}`；session 级事件（带 seq/replay_epoch） |
| `sessions.changed` | 支持（全局） | `{profile_id, session_id, change}`（无 seq） |
| `session.replay_gap` | 不在实时流发送 | 夹具用 `events.since` 的 `snapshot_required`/`truncated` 表达缺口；真实网关环溢出时另发该事件（未模拟实时推送） |
| 其他（`session.title`、`reasoning.*`、`thinking.delta`、`message.interim`、`todo.updated`、`session.usage`、`status.update`、`agent.step`、`error`、`notification.*`、`subagent.*`、`cron.changed`、`skills.changed`、`pairing.changed`、`model_catalog.changed`、`platforms.changed` 等） | 未实现 | 客户端应容忍未知/未出现事件 |

### 4.5 审批与追问（双传输）

**legacy（server→client 请求）**

| 请求 | 说明 |
|---|---|
| `approval` | `id:"srq-N"`；`params:{session_id, execution_generation, prompt_id:"req-N", request_id, command, description, choices:["once","session","always","deny"], kind:"command", tool_name, tool_id, timeout_s}` |
| `clarify` | `id:"srq-N"`；`params:{session_id, execution_generation, prompt_id:"req-N", request_id, questions:[{qid,question,choices?,multi_select}], tool_id, timeout_s}` |
| 回答 | 同 `id` 响应帧 `{"result":{"choice":"once"}}` / `{"result":{"answers":{"q1":"…"}}}`；或 RPC `approval.respond`/`clarify.respond`/`clarify.lock`/`request.answer`；响应带 `error` 时 approval 按 deny、clarify 按取消 |
| 取消/超时 | `request.cancel` →（approval）`approval.cancelled` → `tool.complete(is_error=true, result.cancelled)` → `message.complete(status=interrupted, outcome=cancelled, error=…)`；clarify 不发 `approval.cancelled` |
| 断线 | turn 与未决请求保留；重连 `session.resume`/`events.since`/`client.hello` 的 `open_requests:[{id,method,params}]` 与 `prompts` 还原；`approval.pending` 可重放 |

**canonical（事件 + RPC + settled；无 server→client 请求帧）**

| 环节 | 录制/文档依据 | 夹具行为 |
|---|---|---|
| 下发审批 | `approval.request` 事件，payload 键精确为 `kind:"approval", prompt_id(32hex), execution_generation, command, description, choices:["once","deny","session","always"], runs_on:"local", boundary, why, timeout_s, created_at, deadline_at` | 同录制；`boundary:{host:"tool_host", availability:"verified", mounts:{scope:"host",source:"configured"}, network:{policy:"unrestricted",source:"configured"}}`；`why` 为录制同款长句；`open_requests` 保持 `[]` |
| 回答 | `approval.respond {session_id, execution_generation, prompt_id, choice}`（可选 `include/all/reason`）→ `{status:"resolved"|"already_resolved", prompt_id}` | 支持；`execution_generation` 不匹配 → `4001 execution_generation_mismatch`（推演，录制未覆盖错误分支）；非法 choice → `4001 invalid_choice`；未知 prompt → `4001 not_found` |
| 结算 | `approval.settled {prompt_id, execution_generation}` 事件（录制：任一 viewer 回答后） | 回答后广播给该会话全部 viewer；`execution_generation` 为 DTO 字段（录制有） |
| 多端 | 文档 03：任一 viewer 回答/超时/turn 结束发 `.settled`，其他端清卡；重复 resolve 服务端幂等 | viewer A 回答 → A、B 都收到同一 `prompt_id` 的 `approval.settled`（同 seq）+ `tool.complete` + `message.complete`；B 再答返回 `already_resolved`；`approval.pending`/快照 `prompts` 清空 |
| 超时/取消/中断 | 录制未覆盖；文档 03 明确 `.settled` 也由超时/turn 结束发出 | 发 `approval.settled {prompt_id, execution_generation}` → `tool.complete(is_error=true, result.cancelled)` → `message.complete(status:"interrupted", outcome:"cancelled", error: approval_timeout|approval_cancelled|省略)`；**不**发 `request.cancel`/`approval.cancelled`（推演） |
| 追问下发 | `clarify.request` 事件，payload `kind:"clarify", prompt_id(10hex), execution_generation, question, choices, multi_select, timeout_s, created_at, deadline_at` | 同录制（场景默认 `question:"选择部署环境", choices:["staging","production"], multi_select:false, timeout_s:90`） |
| 追问回答 | `clarify.respond {session_id, execution_generation, prompt_id, answer:string}` → `{status, prompt_id}`；`clarify.lock` 批量（`request_id`=prompt_id 或 srq id、`question_id`、`answer`） | 支持；单题 flat 映射 `qid="q1"`；全部锁定自动解决；已决 `expired`/`already_resolved` |
| 追问结果 | 录制 `tool.complete.result = {responses:[{question, choices_offered, status:"answered", user_response}], outcome:"submitted"}` | 同形状（对象；真实为 JSON 字符串）；`tool.start.args = {"questions":[{question,choices}]}`（录制） |
| 断线重放 | 录制无“待答审批时断开”样本；文档 02/03：canonical `snapshotResult` 把 `prompts` 投影为 `approval.request`/`clarify.request`，`open_requests` 不承载 canonical prompt | 断开后 turn 继续等待；重连 `session.events.since`/`client.hello` 回放 `approval.request` 事件；`session.resume` 的 `prompts` 还原卡；`open_requests:[]`；`approval.pending` 列出待答 approval（canonical 形状为推演）；`approval.respond` 可在新连接回答 |
| `approval.pending` | 文档 03：作为卡是否存活的权威；canonical 非空重放录制未覆盖 | 返回当前 `prompts` 中 approval（legacy 与 canonical 都支持）；canonical 条目含 `request_id=prompt_id, prompt_id, command, description, choices, kind:"approval", session_id, execution_generation, timeout_s, runs_on, boundary, why`（推演） |

### 4.6 REST（最小可用）

| 方法 | 路径 | 鉴权 | 响应/说明 |
|---|---|---|---|
| GET | `/api/health` | 公开 | `{ok:true, version:"0.0.0-hermes-fixture", displayVersion, commit:"fixture", auth_required}` |
| GET | `/api/status` | 公开 | `version, release_date, gateway_running, gateway_state, active_agents, gateway_busy, active_sessions, auth_required, auth_providers:["session-token"], auth_flows, peer_access, install_id, ...` |
| GET | `/api/config/defaults`、`/api/model/info`、`/api/dashboard/themes`、`/api/dashboard/plugins`、`/api/auth/providers` | 公开 | 最小桩；`model/info` 为 `{model:"fixture-model", provider:"fixture", ...}` |
| POST | `/api/auth/ws-ticket`、`/api/webapp/socket-ticket?socket=gateway` | 需 Bearer | `{ticket:"wst_…", ttl_seconds:30}`；一次性 30s 内存态（真实 loopback 下 `/api/auth/ws-ticket` 为 401，见 §7） |
| GET | `/api/auth/me` | 需 Bearer | `{user_id:"fixture-user", provider:"session-token", ...}` |
| GET | `/api/model/options` | 需 Bearer | `{providers:[{slug:"fixture", ..., models:[{id:"fixture-model",...},{id:"fixture-model-fast",...}]}], model, provider}` |
| GET | `/api/skills` | 需 Bearer | 顶层 JSON 数组（与上游路由返回一致）：`fixture-skill` 一条 |
| GET/POST/DELETE | `/api/cron/jobs`、`/api/cron/jobs/{id}`、`/api/cron/jobs/{id}/runs` | 需 Bearer | `fixture-job-1` 默认一条；POST 创建内存 job；runs 空 |
| GET/POST/DELETE | `/api/plugins/hermes-mobile-app-connector/pair` | 需 Bearer | GET 不返回任何密钥；POST 必须 JSON（否则 415），400 只报字段名不回显值；已配对且 key 不同 409；成功含 `install_key/install_id=sha256(key)/preview_key`；省略 key 自动生成；DELETE 清除；内存态 |
| GET | `/api/sessions`、`/api/sessions/{id}` | 需 Bearer | `{sessions:[row]}` / `{session, messages}`；未知 404 |
| PATCH | `/api/sessions/{id}` | 需 Bearer | body `{title?, archived?, request_id?, expected_revision?}`；**canonical 线始终要求 fence**（真实 1.1.0），legacy 仅在 `client_upgrade_required` 开关时要求；缺 fence → **409 `{"detail":"client_upgrade_required: this app is out of sync (different versions) with the Hermes backend; update the app to edit sessions"}`**；revision 不匹配 → 409 `revision_conflict`；同 `request_id` 幂等 |
| 404/405 | 其他 | 认证优先 | 未实现路径 404 `{"detail":"Not Found"}` |

鉴权：`Authorization: Bearer <token>` 或 `X-Hermes-Session-Token`；REST 不接受 query `?token=`。公开白名单：`/api/health`、`/api/status`、`/api/config/defaults`、`/api/config/schema`、`/api/model/info`、`/api/dashboard/themes`、`/api/dashboard/plugins`、`/api/cron/fire`、`/api/auth/providers`（`config/schema` 与 `cron/fire` 仅放行未实现 → 404；`auth/providers` 为夹具桩）。其余 `/api/*` 未认证 → 401 `{"detail":"Unauthorized"}` + `WWW-Authenticate: Bearer`。

### 4.7 错误码

- JSON-RPC 标准：`-32700` parse error（`id:null`）、`-32600` invalid request、`-32601` Method not found（未知方法/未宣告 hello 的录制文案 + `data.reason:"unknown_method"`）、`-32602` invalid params（非对象 params）、`-32603` internal error。
- 域错误 `code:4001` + `message` = reason + `data.reason`：`invalid_params`（含 `fields`）、`not_found`、`revision_conflict`、`stale_generation`、`execution_generation_mismatch`、`admission_started`、`unknown_operation`、`invalid_choice`、`prompt_not_found`、`generation_conflict` 等。
- 缺失必填参数：`session.interrupt/steer/redirect` 的 `execution_generation` → `4001 invalid_params` + `data.fields:["execution_generation"]`；`session.mutate` 缺 `request_id`/`expected_revision` → `4001 invalid_params` + `data.fields`；`session_id` 缺失 → `4001 invalid_params` + `data.field`。
- 未实现 `4009 session busy`（忙时排队）、`4090/4094` 等；HTTP 未实现 422/413/429/503。

---

## 5. 关键帧示例（夹具实际输出，对齐录制）

```json
// gateway.ready（canonical；legacy 去掉 resumed_handshake/session_authority/reply_surface）
{"jsonrpc":"2.0","method":"event","params":{"type":"gateway.ready","payload":{
  "skin":{"name":"default", "...":"…"},"skin_etag":"fixture-skin-v1","change_events":true,"heartbeat":true,
  "replay_epoch":"<32hex>","skin_profile":"default","profile_skins":{},
  "resumed_handshake":true,"session_authority":true,"reply_surface":true}}}

// prompt.submit 回执（录制形状；execution_generation 为 null）
{"jsonrpc":"2.0","id":3,"result":{"admission_id":"adm-1","ref":{"profile_id":"default","session_id":"sess-…"},
  "sequence":1,"status":"queued","outcome":null,"authority_epoch":1,"execution_generation":null}}

// 信封（turn 事件；admission_id 在 params 顶层）
{"jsonrpc":"2.0","method":"event","params":{"type":"message.delta","session_id":"sess-…",
  "payload":{"text":"你好，","turn_id":"turn-…","segment":0,"offset":0},
  "seq":2,"replay_epoch":"<32hex>","authority_epoch":1,"execution_generation":1,"admission_id":"adm-1"}}

// 成功终态
{"jsonrpc":"2.0","method":"event","params":{"type":"message.complete","session_id":"sess-…","payload":{
  "text":"你好，我是 Nexus Hermes 协议夹具。","content":"你好，我是 Nexus Hermes 协议夹具。",
  "admission_id":"adm-1","outcome":"completed","status":"complete",
  "usage":{"model":"fixture-model","input":1,"output":3,"reasoning":0,"prompt":1,"completion":3,"total":4,"calls":1,
           "context_used":4,"context_max":131072,"context_percent":0,"context_source":"provider_usage",
           "context_estimated":false,"compressions":0,"avg_latency_s":0.02,"avg_tps":30.0,"active_subagents":0},
  "persisted_turn":{"row_ids":[1,2],"complete":true,"user_row_id":1,"user_row_ids":[1],
                    "final_assistant_row_id":2,"submission_id":"sub-1"}},
  "seq":8,"replay_epoch":"<32hex>","authority_epoch":1,"execution_generation":1,"admission_id":"adm-1"}}

// 中断（用户 interrupt）；录制：status interrupted + outcome cancelled，无 partial/error
{"payload":{"text":"…部分文本…","content":"…部分文本…","admission_id":"adm-1","outcome":"cancelled",
  "status":"interrupted","usage":{...},
  "persisted_turn":{"row_ids":[1],"complete":false,"user_row_id":1,"user_row_ids":[1],"final_assistant_row_id":null,"submission_id":"sub-1"}}}

// canonical 审批请求（事件；无 server request 帧）
{"jsonrpc":"2.0","method":"event","params":{"type":"approval.request","session_id":"sess-…","payload":{
  "kind":"approval","prompt_id":"<32hex>","execution_generation":1,"command":"rm -rf build",
  "description":"fixture approval request: rm -rf build","choices":["once","deny","session","always"],
  "runs_on":"local","boundary":{"host":"tool_host","availability":"verified",
    "mounts":{"scope":"host","source":"configured"},"network":{"policy":"unrestricted","source":"configured"}},
  "why":"Asked because smart review could not clear this on its own and no saved approval for this chat or profile covers it. A session approval covers only the chat it was given in.",
  "timeout_s":300,"created_at":1798142404.98,"deadline_at":1798142704.98},
  "seq":3,"replay_epoch":"<32hex>","authority_epoch":1,"execution_generation":1,"admission_id":"adm-1"}}

// 客户端回答 -> 结算事件（广播给所有 viewer）
{"jsonrpc":"2.0","id":7,"method":"approval.respond","params":{
  "session_id":"sess-…","execution_generation":1,"prompt_id":"<32hex>","choice":"once"}}
{"jsonrpc":"2.0","method":"event","params":{"type":"approval.settled","session_id":"sess-…",
  "payload":{"prompt_id":"<32hex>","execution_generation":1},"seq":4,"replay_epoch":"<32hex>",
  "authority_epoch":1,"execution_generation":1,"admission_id":"adm-1"}}

// canonical 追问请求（扁平单题）
{"jsonrpc":"2.0","method":"event","params":{"type":"clarify.request","session_id":"sess-…","payload":{
  "kind":"clarify","prompt_id":"<10hex>","execution_generation":1,"question":"选择部署环境",
  "choices":["staging","production"],"multi_select":false,"timeout_s":90,
  "created_at":1798142404.98,"deadline_at":1798142494.98},
  "seq":3,"replay_epoch":"<32hex>","authority_epoch":1,"execution_generation":1,"admission_id":"adm-1"}}
// clarify 工具结果（录制形状）
{"tool_id":"tool-…","name":"clarify","tool_call_id":"tool-…","tool_name":"clarify",
 "args":{"questions":[{"qid":"q1","question":"选择部署环境","choices":["staging","production"],"multi_select":false}]},
 "is_error":false,"result":{"responses":[{"question":"选择部署环境","choices_offered":["staging","production"],
   "status":"answered","user_response":"staging"}],"outcome":"submitted"},
 "duration_s":0.02,"inline_diff":null,"image_path":null}

// session.mutate 缺栅栏（录制）
{"jsonrpc":"2.0","id":9,"error":{"code":4001,"message":"invalid_params",
  "data":{"reason":"invalid_params","fields":["request_id","expected_revision"]}}}
// session.mutate 成功（sidebar） -> 同时发 session.updated 事件（payload==result）
{"jsonrpc":"2.0","id":10,"result":{"session_id":"sess-…","operation":"sidebar","revision":1,
  "execution_generation":0,"pinned":true}}
{"jsonrpc":"2.0","method":"event","params":{"type":"session.updated","session_id":"sess-…","payload":{
  "session_id":"sess-…","operation":"sidebar","revision":1,"execution_generation":0,"pinned":true},
  "seq":1,"replay_epoch":"<32hex>","authority_epoch":1,"execution_generation":0}}

// session.interrupt 缺/过期 generation（录制）
{"jsonrpc":"2.0","id":11,"error":{"code":4001,"message":"invalid_params",
  "data":{"reason":"invalid_params","fields":["execution_generation"]}}}
{"jsonrpc":"2.0","id":12,"error":{"code":4001,"message":"stale_generation",
  "data":{"reason":"stale_generation","execution_generation":1,"got":99}}}

// session.events.since 缺 replay_epoch（录制）
{"jsonrpc":"2.0","id":13,"result":{"events":[],"latest_seq":8,"last_sequence":8,
  "epoch":"<32hex>","replay_epoch":"<32hex>","truncated":true,"snapshot_required":true,
  "count":0,"open_requests":[]}}
// 正常重放
{"jsonrpc":"2.0","id":14,"result":{"events":[{"type":"…","session_id":"…","payload":{...},"seq":7,
  "replay_epoch":"<32hex>","authority_epoch":1,"execution_generation":1,"admission_id":"adm-1"}],
  "latest_seq":8,"last_sequence":8,"epoch":"<32hex>","replay_epoch":"<32hex>",
  "truncated":false,"snapshot_required":false,"count":1,"open_requests":[]}}
```

（`server_disconnect` / 重启后：`events.since` 新 epoch + `last_sequence:0` → `truncated:false, snapshot_required:false, count:0`；旧 epoch 或 `last_sequence>latest` → `snapshot_required:true`；这与录制 §6 一致。）

---

## 6. 重连、重放与 epoch 语义

- 每会话独立 `replay_epoch`（与 `gateway.ready.replay_epoch` 不同层，录制明确）；`gateway.ready.replay_epoch` 为进程级。`session.create/resume` 与每个会话事件携带该会话 `replay_epoch`。
- 正常断线：turn 继续执行、事件继续入环、`seq` 不回退；重连后可走折叠握手（`client.hello` 带 `watermarks` + `session_epochs`）或 legacy 逐会话 `session.events.since`（`last_sequence`/`last_seen` + `replay_epoch`）；随后 `session.resume` 拿权威快照（内含 `prompts` 待答卡、`pending`、`open_requests`）。
- `events.since` 判定（`require_replay_epoch:true` 默认）：`replay_epoch` 缺失或 ≠ 会话当前值，或 `last_sequence > latest`，或 `last_sequence < discarded_through` → `truncated:true, snapshot_required:true, events:[], latest_seq, last_sequence=latest`；否则返回 `seq > last_sequence` 的保留事件，`last_sequence` 字段=当前最新（与上游/录制一致）。
- 模拟重启（`server_disconnect` 场景或 `POST /__fixture/disconnect`）：所有 WS 以 `disconnect_code`（默认 1011）关闭；`authority_epoch+1`；全局与每会话 `replay_epoch` 换新；事件环清空、`last_sequence=0`、`discarded_through=0`；待答 prompts/open_requests 清除（`prompts:[]`）；运行中 turn 被丢弃：不补发 `message.complete`、不落 assistant 消息、已写入 user 行保留；排队未开始 admission 保留并在新 epoch 继续。旧 epoch/旧水位 → `snapshot_required`；`session.resume` 返回快照（历史 messages 保留）。`server_disconnect` 场景每次激活只触发一次。
- `replay_gap` 场景：`replay_limit=4`，溢出后旧游标要求快照；`resume` 返回权威快照。
- 重连顺序（与 client-behavior 01/02 一致）：`gateway.ready` →（`resumed_handshake:true` 时）`client.hello`；`-32601`/未宣告则同 socket 发 `client.capabilities{server_requests:true}` + 逐会话 `events.since` → `session.resume` → 重新声明能力 → 重投 `open_requests`/从 `prompts` 重画审批追问卡。

---

## 7. 与真实录制/文档的对照

### 7.1 已按真实 1.1.0 录制对齐（并由自测覆盖）

1. `gateway.ready` 键集（canonical 10 键；`skin.name:"default"`、`skin_profile:"default"`、`profile_skins:{}`）。
2. WS 鉴权失败 `HTTP 403`（升级前）；ticket 子协议 `hermes-gateway-ticket.<ticket>` → 回选 `hermes-gateway-v1`；token/ticket 查询参数不回声子协议；ticket 一次性（复用 403）。
3. `prompt.submit` 回执 7 键、`status:"queued"`、`execution_generation:null`。
4. 事件信封顶层 8 字段（turn 事件含 `admission_id`）；全局事件无 `seq`。
5. `message.start` 单 viewer 仅 `{turn_id}`；`message.delta` 带 `turn_id/segment/offset`；`message.complete` 成功/中断/失败三种形状（`status` + `outcome` + `content` + `admission_id` + 扩展 `usage` + `persisted_turn` 6 键；中断 `outcome:"cancelled"` 无 `partial`/`error`）。
6. `tool.start/tool.complete` 字段：`tool_id, name, context, tool_call_id, tool_name, args, is_error, result, duration_s, inline_diff, image_path`；无 `summary`。
7. `session.resume` 运行中 `pending` 含 `status:"started"` admission（`controls:[]`、`steering:false`、`client`、`automation:false`、`display_kind:null`、`detached_hold:null`）；无 `inflight`（canonical）；`queue_held`/`pending_connection`/`todo_state` 存在。
8. canonical 审批：`approval.request` 事件（payload 12 键、`choices` 顺序、boundary/why/`timeout_s`/`created_at`/`deadline_at`）→ `approval.respond` → `approval.settled {prompt_id, execution_generation}`；实测无 server→client 请求帧。
9. canonical 追问：`clarify.request` 扁平单题（9 键）→ `clarify.respond{answer}` → `clarify.settled`；`tool.complete.result` 为 `{responses:[{question,choices_offered,status,user_response}], outcome:"submitted"}`。
10. `session.mutate` 缺栅栏 `4001 invalid_params` + `data.fields`；成功发 `session.updated`（payload==回执）；无 `session.title`。
11. `session.interrupt/steer` 必填 `execution_generation`、错误 `invalid_params`/`stale_generation`；interrupt 返回 handle；steer 回执 `{status:"queued", text, execution_generation, authority_epoch}`。
12. `session.events.since` 必带每会话 `replay_epoch`；`last_seen`/`last_sequence` 均接受；缺失/错误 → `snapshot_required`。
13. 重启后 epoch 轮换、`last_sequence` 归零、历史消息保留、`prompts:[]`；新 epoch + 0 非缺口、旧 epoch/超前游标为缺口。
14. `client.capabilities` 21 项 `server_requests` + 全 `true` 标志；未知方法 `-32601` 录制文案 + `data.reason:"unknown_method"`；`runtime.describe.session_create.parameters` 录制 29 项。
15. REST `PATCH /api/sessions/{id}` 缺 fence 的 `409 client_upgrade_required: this app is out of sync ...` 文案；`/api/webapp/socket-ticket?socket=gateway` 铸造票据。
16. 多端 settled、canonical 超时/取消/中断收尾、审批待答时断线重放由自测覆盖（推演语义见 7.2）。

### 7.2 推演项（录制未覆盖，依据 client-behavior 文档或契约；已在代码/测试中标注）

- canonical 审批**超时/取消/中断**的 `approval.settled`：文档 03 明确 `.settled` 由“任一 viewer 回答/超时/turn 结束”发出；录制只覆盖回答路径。夹具对超时/取消/中断发 `.settled {prompt_id, execution_generation}`（不编造 `reason` 字段），不发 `request.cancel`/`approval.cancelled`；原因由 `message.complete.error`（`approval_timeout`/`approval_cancelled`，中断时省略）表达。clarify 同构（`clarify.settled`，错误 `clarify_timeout`/`clarify_cancelled`）。
- canonical 待答审批时**断线重放**：录制未覆盖非空重放。依据文档 02/03：`client.hello`/`events.since` 回放 `approval.request` 事件，`open_requests` 仍为 `[]`，`session.resume.prompts` 还原卡，`approval.pending` 作为存活权威返回 canonical prompt 形状（含 `runs_on/boundary/why`），`approval.respond` 可在新连接回答。
- canonical `clarify.lock` 用 `prompt_id` 作为 `request_id`、单题 `question_id:"q1"`；多问题 canonical 批处理未模拟（legacy `questions[]` 支持多题）。
- `message.delta{text:null}` 段边界：依据契约与客户端文档 02（`segment-identity`），录制 mock 场景未出现；夹具以 `emit_segment_boundary`/`canonical_segment_boundary` 显式提供，默认为关。
- `message.start` peer viewer 字段（`user_text/user_submission_id/...`）：依据文档 02；录制单端只看到 `{turn_id}`；夹具在 >1 viewer 或 `message_start_verbose:true` 时附加。
- `session.steer` 空闲返回 `rejected/delivered:false`、`session.redirect` 返回 `submission_id`、`approval.respond`/`clarify.respond` 的 `execution_generation` 不匹配错误（`execution_generation_mismatch`）均为推演（录制未覆盖错误分支）。
- `session.mutate` 的 `revision_conflict`/`generation_conflict`/`unknown_operation` 具体 data 形状为夹具约定（录制只覆盖缺栅栏 `invalid_params` + `fields` 与成功 sidebar）。
- approval/clarify 超时/取消的 `message.complete` 带 `error` 字段（真实录制中断样本无 `error`）；用户主动 interrupt 不发 `error`。
- `compat_resume_fields` 的 `inflight/queued/pending_approval` 为 M1 旧契约叠加字段（真实 1.1.0 录制无）；默认仅 legacy 线提供。

### 7.3 与真实 1.1.0 的已知差异 / 简化（均记录在案）

1. `runtime.describe.profile_id` 夹具为 `"default"`（录制为绝对路径 `/opt/data/hermes-test-instance/home`）；`ref.profile_id` 同理；`instance_id` 为 `"fixture-instance"`（录制 32hex）。
2. `/api/auth/ws-ticket` 在夹具对 session token 返回 200（M1 gated 路径）；真实 loopback 录制返回 401、改用 `/api/webapp/socket-ticket?socket=gateway`。夹具两者都实现。
3. `/api/auth/me` 夹具返回 `{user_id:"fixture-user", provider:"session-token"}`；真实 loopback 为 `{user_id:"local", display_name:"Local", provider:"loopback"}`。夹具 `auth_required` 默认 `true`（录制实例 `auth_required:false`，但 WS 仍需 token/ticket）。
4. `tool.complete.result`：夹具为 JSON 对象；真实 terminal/read_file/clarify 的 `result` 为 JSON 字符串（`ToolCompletePayload.result` 本身是 `JsonValue`，两种都可能；客户端需 `typeof === "string"` 时二次 `JSON.parse`）。`tool_id` 夹具为 `tool-<hex>`，真实为 `call_mock_<ts>`；`duration_s` 为固定 0.01/0.02。
5. 正常流只保留核心事件（`message.start/delta/complete`、`tool.*`、审批/追问、`session.updated/info`）；**不**发真实录制中伴随的 `session.info`（turn 内多次）、`session.usage`、`agent.step`、`thinking.delta`、`agent.print`、`platforms.changed`；`session.info` 仅在 `session.mutate` 标题变更时发。`sessions.changed` 夹具 payload 为 `{profile_id, session_id, change}`（真实为 `{profiles, changes:[...], broadcast_id}`）。
6. 审批/追问的内容为夹具常量：`command:"rm -rf build"`、`description:"fixture approval request: rm -rf build"`、`why` 录制同款长句、`clarify` 题面/选项为场景配置（`选择部署环境` / `staging,production`，真实为 `A (Recommended),B` 等）；`prompt_id` 随机（approval 32hex、clarify 10hex 与录制长度一致，legacy 为 `req-N`）；`tool_id` 不同。真实 `clarify.request.choices` 会带 “(Recommended)” 展示后缀、工具参数用原始选项，夹具未模拟该装饰。
7. 错误终态：夹具防御分支用 `failure_reason:"internal"`/`error_surface:{layer:"runtime",...}`；真实录制的 `stream_abort`（provider/truncated/retryable、`calls:4`、四段重复文本）未复现（`tool_failure` 是工具失败但 turn 正常完成）。
8. 中断时 `persisted_turn.row_ids` 夹具为 `[user_row_id]`；真实录制在“等待模型响应”中断样本中为 `[user_row_id, partial_assistant_row]` 且 `final_assistant_row_id` 键缺省；夹具 `final_assistant_row_id:null` 且不落部分 assistant 行。
9. admission 回执的 `outcome`：夹具中断/取消为 `"interrupted"`（`prompt.cancel` 运行中返回 terminal `outcome:"interrupted"`、`prompt.receipt` 同）；真实录制未覆盖运行中 interrupt 的 admission 回执（只覆盖 `prompt.cancel` 排队项 `outcome:"cancelled"`）；`message.complete.outcome` 按 frames 为 `"cancelled"`。客户端应以 `message.complete.status/outcome` 为 turn 终态权威。
10. `session.list` 的 `live` 夹具列出所有未归档会话（含空闲）；`session.transcript` 游标为明文 `offset:N`、追平后 `next_cursor:null`（真实保留非空轮询游标）、无压缩链/子代理；`session.mutate` 的 `rewind/reset/compress/import` 仅 ack；`branch` 复制消息。
11. 会话消息行同时给 `text` 与 `content`（真实用 `content`）；`message_id`/`_db_persisted`/`message_uid`/`finish_reason` 为夹具合成值。
12. 无会话内 `session.info` 周期推送、无 `session.usage`、无 `approval.received` 驱动的超时计时（`approval.received` 仅返回 acknowledged）；`approval.pending` 的 canonical 形状与 `session.settled` 超时路径为推演。
13. REST：`/api/skills`、`/api/cron/jobs`、`/api/model/options` 等为最小桩；`/api/status` 字段为子集；不实现 config/env/files/uploads/media/plugins/MCP/profiles/providers/gateway restart、API server `/v1/*`、SSE、push relay、设备队列、AES-GCM 预览加密、OAuth/PKCE、Portal `hmb_/hdk_`。
14. 无持久化（进程退出丢全部会话/pairing/cron）；无多 profile（仅 `default`）；单进程单事件循环；WS 仅 `/api/ws`、无 TLS、无压缩扩展（permessage-deflate 未协商）。

---

## 8. 自测与证据

命令（仓库根）：`bash tests/hermes-compatibility/run_selftest.sh`

2026-12-25 真实运行（Linux，Python 3.14.9，纯标准库）：

```text
Ran 44 tests in 9.412s
OK
== smoke: start_fixture.sh on 127.0.0.1:19511 ==
fixture started pid=69437 url=http://127.0.0.1:19511/api/ws scenario=canonical_normal
WS smoke OK: gateway.ready -> session.create -> prompt.submit -> message.complete
== smoke: stop_fixture.sh ==
fixture stopped pid=69437
fixture stopped: health endpoint unreachable
ALL SELFTESTS PASSED
```

用例分布（`tests/test_protocol.py` 24 + `tests/test_canonical.py` 13 + `tests/test_rest_and_cli.py` 7）：

- **test_protocol（24）**：legacy ready 形状；canonical ready 10 键；默认 HTTP 403 鉴权失败 + `gated_auth_4401` 4401 关闭；`/api/auth/ws-ticket`、`/api/webapp/socket-ticket`、一次性 ticket 复用 403、查询参数不回选子协议、ticket 子协议回选 `hermes-gateway-v1`；JSON-RPC 标准错误 + 未知方法录制文案、`runtime.describe` 参数/能力、`client.capabilities` 21 项/全 true、`gateway.capabilities`；hello 折叠（canonical、水印、`session_epochs`、未知会话、缺/错 epoch）；hello 未宣告时 `-32601` 同 socket 回退；会话 create 幂等/快照/别名、submit 幂等、delta 重组/offset、complete 录制形状（content/outcome/persisted_turn/信封 8 字段）、transcript（text+content）、resume（legacy compat 三字段 + 无 inflight 严格模式）、mutate（fields 错误、幂等、冲突、`session.updated`+`session.info`、无 `session.title`）、detach；events.since（epoch 必填、`last_seen` 别名、缺失/过期/超前/环溢出）、reconnect 断线重放、replay_gap；慢流中断（generation 必填/stale/部分文本/中断 complete 形状/admission 回执）；排队取消、运行中 cancel、hold_queue+resume_queue（pending started+queued）；steer/redirect/queued replace/steer_queued（steer 回执无 submission_id、stale_generation）；tool_failure 字段、long_output 26 分片；并发同连接/跨连接不串帧；legacy 审批 hold（响应帧/`approval.respond`/deny/generation/choice/already_resolved/断线保留/重连回答/interrupt）、legacy clarify lock/respond/timeout/cancel；`server_disconnect` 1011+epoch 轮换（新 epoch+0 非缺口、旧 epoch/超前缺口）、强制断开、reset。
- **test_canonical（13）**：canonical ready+submit ack+消息/信封/complete/persisted_turn/usage/resume 无 inflight；events.since 必带 epoch；mutate `session.updated`+`session.info.title`+无 `session.title`+fields 错误+冲突；canonical approval：`approval.request` 12 键/choices/boundary/why/timeout、无 server request 帧、快照 prompts/pending started/open_requests []、approval.pending/received、generation/choice 错误、respond→settled→tool.complete→complete、already_resolved；deny；timeout/cancel（settled→tool.complete(cancelled)→interrupted，无 request.cancel/approval.cancelled）；多端 A 回答 → B 同时收 settled/complete、B 再答 already_resolved、卡清理；断线重连 hello/events.since 回放 `approval.request` + resume prompts + open_requests [] + approval.pending + 新连接回答；待答时 interrupt（settled+cancelled+interrupted，无 legacy 事件）；canonical clarify：`clarify.request` 9 键、props、`clarify.respond{answer}`→settled→recorded `responses/outcome`、`clarify.lock` 带 prompt_id、expired/already_resolved；clarify timeout/cancel；段边界 `text:null` + segment 1 offset 连续性 + (turn_id,segment,offset) 去重；运行中 resume pending started 15 键、无 inflight、interrupt；canonical+`compat_resume_fields:true` 叠加三字段。
- **test_rest_and_cli（7）**：公开探针、Bearer/`X-Hermes-Session-Token`/401、query token 拒绝、model options/skills/cron；pair（415/400/409/GET 不泄密/删除/生成 key/loopback http）；REST PATCH 409 开关 + canonical 默认强制 + 录制 detail 文案 + 幂等/冲突/鉴权优先/404；场景控制端点（切换/覆盖/非法/重置/运行期生效）；场景文件（多场景/flat/非法/approval hold）；CLI 子进程（token 不在 stdout、SIGTERM 退出码 0、`version`/`scenarios`）。

未运行/未验证：iOS/Xcode 端到端（本机无 Swift/macOS）、真机/官方 App 抓包、TLS 反代、生产/隔离 19419、真实 gated 登录模式（cookie/native token 下的 4401/`/api/auth/ws-ticket`）。本轮未触碰生产与 19419。

---

## 9. 局限与下一步

**局限**

- 夹具是协议行为仿真：不运行真实模型/agent，工具结果与回复文本由场景决定；无真实工具执行、文件系统、终端或权限策略。
- 未模拟：OAuth/PKCE `/auth/native/*`、Portal `hmb_/hdk_`、完整 dashboard REST、API server `/v1/*` 与 SSE、push relay（`/notify` `/activity` `/devices/{id}/wake`）、AES-GCM 预览加密、设备队列 claim/lease/result、真实 `session.replay_gap` 实时事件、`session.usage`/`agent.step`/`thinking.delta`/`message.interim` 等伴随事件、压缩/分支链/子代理、`approval` 的 `access/network/schedule` 类型与 `include` 批处理、`request.cancel` 的 canonical 等价物（按文档用 settled）。
- 仅内存态；单 profile（`default`），`profile_id` 为短名而非绝对路径；无并发持久化。
- 控制端点无鉴权，仅限回环/受信网络；`--host` 非回环时请 `--no-control` 或加隔离。
- 与真实 1.1.0 的逐项差异/推演项见 §7.2/§7.3；其中 `tool.complete.result` 类型、`profile_id`、`/api/auth/ws-ticket`、伴随事件缺失是最可能影响客户端兼容测试的点。

**下一步**

1. NexusHermesKit 的单元/契约测试直接连接本夹具：canonical 线用 `canonical_*` 场景；legacy/M1 兼容用默认场景并可按需 `compat_resume_fields:true`；CI 增加 Linux job 跑 `run_selftest.sh`（仅需 python3 标准库）。
2. 按 client-behavior 01/02 补客户端的折叠握手/回退、seq 去重、replay barrier、open_requests 重投与 `pending`/`prompts` 合并的 conformance 测试（夹具已提供 `canonical_hello_fallback`、`replay_gap`、多端 settled、段边界场景）。
3. 如真实录制后续补充超时/取消/断线重放/`approval` 类型/`clarify` 多题样本，按新 frames 更新 canonical 推演项（§7.2）与场景，保持 frames.jsonl 优先于 README 摘要。
4. 视 UI 需要增补 `session.usage`/`session.info` 周期事件、`message.interim`、`error` 事件、`notification.show/clear`、`request.cancel` 实时推送等；继续遵守零外部依赖与“不碰生产/19419”。
