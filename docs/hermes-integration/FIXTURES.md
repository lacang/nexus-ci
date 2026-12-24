# M2/M3 Hermes 协议模拟网关与测试夹具（FIXTURES）

- 任务：`tsk_b281d6ef2d`（M2/M3 协议模拟网关与测试夹具）
- 分支：`feat/hermeskit-fixtures`，基线 `905c1c3`（`origin/feat/hermes-official-ios-integration`，2026-12-25）
- 位置：`tests/hermes-compatibility/**`（实现 + 自测 + 使用说明）与本文件
- 协议依据：M1 审计 §3（`/opt/data/nexus-hermeskit-research/upstream/M1-官方源码许可证与协议审计.md`）、`M1-route-index.md`、上游 `hermes-agent@50deabc` 契约源码（`tui_gateway/contracts/*.py`、`tui_gateway/ws.py`、`gateway/session_events.py`、`hermes_cli/web_routers/*.py`、connector `push/pairing.py`/`dashboard/pair_api.py`）
- 边界：只改 `tests/hermes-compatibility/**` 与 `docs/hermes-integration/FIXTURES.md`；不碰 `ios/`、`project.yml`、workflow、其他 worker 文件；不连接生产或隔离实例 19419；不含任何真实凭据

---

## 0. 结论先行

- 已交付 **纯 Python 标准库**实现的 Hermes gateway 模拟器：同端口提供 `WS /api/ws`（`hermes-gateway-v1` + NDJSON JSON-RPC 2.0）与 REST `/api/*`，以及 15 个确定性场景、启动/停止脚本、参考客户端 `FixtureClient` 和 30 项 unittest 自测。
- 覆盖 M1 审计中移动端主链路：token/ticket 鉴权（失败 4401）、`gateway.ready`（含 `resumed_handshake` 开关）、`session.create/resume/detach/list/transcript/events.since/interrupt/steer/redirect/mutate`、`prompt.submit` 流式（start/delta/complete，可配分片/延迟/中断）、工具调用与失败、`prompt.cancel`、`events.since` 重放与 `snapshot_required`/`replay_gap`、`client.hello`/`client.capabilities`、`runtime.describe`、`approval`/`clarify` 服务端请求与 `request.cancel`/`approval.cancelled`/`approval.respond`/`clarify.respond`/`clarify.lock`、未知方法 `-32601`、多会话并发互不串帧、服务端断开 1011 与 epoch 轮换。
- REST 最小集：`/api/health`、`/api/status`、`/api/auth/ws-ticket`、`/api/auth/me`、`/api/model/info`、`/api/model/options`、`/api/skills`、`/api/cron/jobs`（含单条/创建/删除/runs 空）、`/api/plugins/hermes-mobile-app-connector/pair`（GET/POST/DELETE）、`/api/sessions`（列表/详情/PATCH）。Bearer 校验 401；`PATCH /api/sessions/{id}` 支持 `409 client_upgrade_required` / `revision_conflict` 开关。
- 最近一次真实自测（2026-12-25，Linux，Python 3.14.9）：`Ran 30 tests ... OK`，随后 `start_fixture.sh`/`stop_fixture.sh` 冒烟与真实 WS turn 通过，`ALL SELFTESTS PASSED`。
- 默认监听 `127.0.0.1:19501`（回环，避开 19419）；冒烟用 `19511`。夹具 token 为公开测试值（默认 `fixture-token`），不是凭据；真实 OAuth/Portal 凭据与夹具无关。

---

## 1. 启动、端口与配置

```bash
# 后台
bash tests/hermes-compatibility/start_fixture.sh                 # 127.0.0.1:19501, scenario=normal
FIXTURE_PORT=19501 FIXTURE_SCENARIO=approval_hold bash tests/hermes-compatibility/start_fixture.sh
bash tests/hermes-compatibility/stop_fixture.sh

# 前台
python3 tests/hermes-compatibility/gateway_fixture.py serve --port 19501 --scenario slow_stream
python3 tests/hermes-compatibility/gateway_fixture.py serve --scenario-file my-scenarios.json
python3 tests/hermes-compatibility/gateway_fixture.py scenarios
python3 tests/hermes-compatibility/gateway_fixture.py version

# 自测
bash tests/hermes-compatibility/run_selftest.sh
```

环境变量（`start_fixture.sh`）：

| 变量 | 默认 | 说明 |
|---|---|---|
| `FIXTURE_HOST` | `127.0.0.1` | 绑定地址；控制端点无鉴权，只建议回环 |
| `FIXTURE_PORT` | `19501` | 端口；避开 19419 |
| `FIXTURE_SCENARIO` | `normal` | 场景名；也可作为脚本 `$1` 传入 |
| `FIXTURE_SCENARIO_FILE` | 空 | 自定义场景 JSON |
| `FIXTURE_STATE_DIR` | `tests/hermes-compatibility/.run` | pid/log/url 目录（已 gitignore） |
| `FIXTURE_TOKEN_FILE` | 空 | token 文件路径；只传路径，不回显/不写日志 |
| `HERMES_FIXTURE_TOKEN` | 未设 | 环境变量注入 token（推荐；CLI `--token-env` 默认读它） |
| `FIXTURE_NO_AUTH` | `0` | `1` 关闭鉴权（调试） |
| `FIXTURE_NO_CONTROL` | `0` | `1` 关闭 `/__fixture/*` |

Token 解析顺序（CLI）：`--token` > `$HERMES_FIXTURE_TOKEN` > `--token-file` > 默认 `fixture-token`。CLI 日志只打印监听地址/场景/auth 开关，不打印 token。

控制端点（`--no-control` 可关；仅回环使用）：

| 方法 | 路径 | 作用 |
|---|---|---|
| GET | `/__fixture/scenario` | `{name, config}` |
| POST | `/__fixture/scenario` | body `{name?, overrides?}`；切换场景并返回配置；非法名/字段 400 |
| POST | `/__fixture/reset` | body `{scenario?, overrides?}`；断开连接（1001）、取消任务、清空会话/pairing/cron，轮换 epoch |
| POST | `/__fixture/disconnect` | body `{code?=1011, reason?, bump_epoch?=true}`；所有 WS 按指定码断开，可选轮换 epoch |
| GET | `/__fixture/state` | 会话/连接/epoch 摘要（无 token/密钥） |

`/__fixture/state` 示例：`{scenario, authority_epoch, replay_epoch, connections, sessions:[{session_id, running, last_sequence, discarded_through, open_requests:[{id, method, prompt_id}]}]}`。

---

## 2. 场景矩阵（15 个）

| 场景 | 关键配置 | 预期行为 |
|---|---|---|
| `normal` | `chunk_size=4`, 无延迟 | `message.start` → 若干 `message.delta` → `message.complete(status=complete)`；文本 `你好，我是 Nexus Hermes 协议夹具。` |
| `slow_stream` | `chunk_size=2`, `chunk_delay_ms=60` | 慢流；用于中断/取消/hold_queue/引导重定向 |
| `long_output` | `reply_text` 约 2029 字符, `chunk_size=80`, `chunk_delay_ms=2` | 26 个 delta；用于长输出滚动/性能 |
| `tool_failure` | `tool_use=true`, `tool_fail=true` | `tool.start` → `tool.complete(result.ok=false, error="fixture tool failed")` → 正常文本完成 |
| `approval_hold` | `tool_use=true`, `approval_mode=hold` | `tool.start` → 服务端 `approval` 请求；等待回答/中断；批准后流式完成，拒绝后 `审批被拒绝，未执行命令。` |
| `approval_timeout` | `approval_mode=timeout`, `approval_timeout_ms=300` | 300ms 后 `request.cancel` → `approval.cancelled(reason=timeout)` → `tool.complete(cancelled)` → `message.complete(status=interrupted, error=approval_timeout, partial=true, text="")` |
| `approval_cancel` | `approval_mode=cancel`, `approval_cancel_ms=150` | 同上，`reason=cancelled`、`error=approval_cancelled` |
| `clarify_hold` | `tool_use=true`, `clarify_mode=hold` | `tool.start(name=clarify)` → 服务端 `clarify` 请求（1 题 `q1`，选项 `staging/production`）；`clarify.lock` 或 `clarify.respond` 回答；`tool.complete(result.answers)` → 文本完成 |
| `clarify_timeout` | `clarify_mode=timeout`, `clarify_timeout_ms=300` | 仅 `request.cancel(method=clarify, reason=timeout)`（**不发** `approval.cancelled`）→ `tool.complete(cancelled)` → interrupted，`error=clarify_timeout` |
| `clarify_cancel` | `clarify_mode=cancel`, `clarify_cancel_ms=150` | 同上，`reason=cancelled`、`error=clarify_cancelled` |
| `reconnect_replay` | `tool_use=true`, `chunk_size=3`, `chunk_delay_ms=25`, `replay_limit=64` | 断线后执行继续、事件入环；重连用 `session.events.since` 补齐尾部并得到 `message.complete` |
| `replay_gap` | `replay_limit=4`, `chunk_size=3` | 事件数超过 4 后，`events.since` 返回 `snapshot_required=true, truncated=true, events=[]`；`session.resume` 拉快照 |
| `concurrent_sessions` | `chunk_size=3`, `chunk_delay_ms=15` | 同一连接/不同连接的多个会话交错流式、事件按 `session_id` 隔离、每会话 seq 独立连续 |
| `server_disconnect` | `disconnect_after_events=2`, `disconnect_code=1011`, `bump_epoch_on_disconnect=true` | 会话第 2 条事件发出后，所有 WS 以 1011 关闭，`authority_epoch+1`、每会话 `replay_epoch` 轮换、回放环清空、`last_sequence=0`；**每次激活场景只触发一次**（`POST /__fixture/scenario` 或 `reset` 重置一次性标记） |
| `client_upgrade_required` | `client_upgrade_required=true` | REST `PATCH /api/sessions/{id}` 缺 `request_id`/`expected_revision` → `409 {"detail":"client_upgrade_required"}`；带全则应用并递增 `revision` |

覆盖/临时修改：`POST /__fixture/scenario {"name": "...", "overrides": {...}}`；可用字段：`reply_text, chunk_size, chunk_delay_ms, start_delay_ms, tool_use, tool_fail, tool_name, tool_command, approval_mode, approval_timeout_ms, approval_cancel_ms, clarify_mode, clarify_timeout_ms, clarify_cancel_ms, clarify_questions, replay_limit, disconnect_after_events, disconnect_code, disconnect_reason, bump_epoch_on_disconnect, resumed_handshake, client_upgrade_required, background_delay_ms`。未知字段/非法值返回 400 并保持原场景。

场景文件（`--scenario-file` / `FIXTURE_SCENARIO_FILE`）支持三种形态：

```json
{"default_scenario": "custom", "scenarios": {"custom": {"reply_text": "…", "tool_use": true, "approval_mode": "hold"}}}
```
```json
{"name": "custom", "chunk_size": 5}
```
```json
{"chunk_size": 7}        // 覆盖 normal
```

---

## 3. 支持能力

### 3.1 传输与鉴权（WS）

| 能力 | 状态 | 细节 |
|---|---|---|
| 端点 | 支持 | `/api/ws`（同端口 HTTP/1.1 升级）；不实现 `/api/event`、`/api/pub`、`/api/pty` 等 |
| 子协议 | 支持 | 客户端提供 `hermes-gateway-v1` 时回选；`hermes-gateway-ticket.<ticket>` 仅用于取票不回声 |
| 分帧 | 支持 | NDJSON：一行一个 JSON-RPC 对象；一个 WS 文本帧可含多行，也接受分片帧 |
| token 鉴权 | 支持 | `?token=`、`Authorization: Bearer`、`X-Hermes-Session-Token` |
| ticket 鉴权 | 支持 | `POST /api/auth/ws-ticket` 发 30s 一次性 ticket；`?ticket=`、子协议 `hermes-gateway-ticket.<t>`、`X-Hermes-Gateway-Ticket` 头；重复/过期/未知 → 4401 |
| 鉴权失败 | 支持 | 先完成 101 升级，再发 WS Close **4401** `unauthorized`（与官方关闭码一致） |
| `gateway.ready` | 支持 | 首帧事件，无 `session_id`/`seq`；`payload: {skin, skin_etag, change_events:true, heartbeat:true, replay_epoch, resumed_handshake, session_authority:true, reply_surface:true}` |
| 心跳 | 支持 | 客户端 `gateway.ping` → `{"jsonrpc":"2.0","result":{"ok":true},"id":<id>}`（无 id 时 `id:null`），读循环立即回，不排队；`ping` → `{pong:true}` |
| 关闭码 | 支持 | 正常 1000、重置 1001、协议错误 1002、过大 1009、服务端断开 1011、鉴权失败 4401 |
| TLS | 不支持 | 仅明文 `ws://`/`http://`；回环测试不需要 TLS |

### 3.2 JSON-RPC 方法

| 方法 | 状态 | 说明 |
|---|---|---|
| `session.create` | 支持 | `source`（`cli/tui/gui/acp/tool/oneshot`，别名 `desktop/webui→gui`）、`title/cwd/model/provider/hidden/client/request_id` 等；`request_id` 幂等；返回 CanonicalSnapshot 字段；创建即附加当前连接并广播 `sessions.changed` |
| `session.resume` | 支持 | 附加当前连接、返回快照（`messages/running/pending/prompts/open_requests/queue_held/...`）；每连接独立 `subscription_id` |
| `session.detach` | 支持 | 按本连接 `subscription_id` 解除订阅；不匹配返回 `detached:false`；不杀运行中的 turn |
| `session.list` | 支持（简化） | `scope=live|stored`、`limit`、`query`、`workspace`、`picker`、`include_hidden`；`stored` 支持 `cursor="offset:N"` 与 `next_cursor`；排序为 `created_at` 倒序 |
| `session.transcript` | 支持（简化） | `limit`、`order=oldest|latest`、`cursor="offset:N"`；行含 `row_kind:"message"`；无压缩链/无子代理/无轮询游标语义 |
| `session.events.since` | 支持 | `last_sequence`（优先）或 `last_seen`、`replay_epoch`；返回 `{events, latest_seq, last_sequence, epoch, replay_epoch, truncated, snapshot_required, count, open_requests}` |
| `session.interrupt` | 支持 | `execution_generation` 校验（不匹配 → 4001 `execution_generation_mismatch`；省略则宽松接受）、`hold_queue`、`resume`；返回 handle（`hold_stored`、`execution_state`） |
| `session.steer` | 支持（简化） | 运行中 → `{status:"queued", text, execution_generation, authority_epoch, submission_id}` 并记录到当前 turn；空闲 → `{status:"rejected", delivered:false}` |
| `session.redirect` | 支持 | 入队下一轮（当前空闲则立即开始），返回 `{status:"redirected", ...}`；按 FIFO 在下一 turn 产生 `message.start(user_text=...)` |
| `session.mutate` | 支持 | `request_id` 幂等、`expected_revision` 栅栏（不匹配 → 4001 `revision_conflict`）、`expected_generation` 可选（不匹配 `generation_conflict`）；`rename/archive/sidebar/model/reasoning/workspace/edit_policy/delete/branch` 生效；`rewind/reset/compress/import` 仅 ack + revision+1；未知 operation → 4001 `unknown_operation` |
| `prompt.submit` | 支持 | `text`、`submission_id`/`input_id` 幂等、`queued` 行为（忙时排队）、`interrupt_admission_id`；返回 AdmissionStatus；`execution_generation` 在已被 pump 启动时填入，排队时 `null` |
| `prompt.cancel` | 支持 | `admission_id/input_id/admission_ids/input_ids`；未开始直接 cancelled；已开始触发 interrupt 并等待至多 2s 返回 terminal receipt；无 id 时取消全部排队并中断当前 turn |
| `prompt.receipt` | 支持 | `admission_id`、`include_result` → terminal 时附 `result`/`usage` |
| `prompt.resume_queue` | 支持 | 释放 `hold_queue` 并继续 FIFO；无 hold 时无副作用 |
| `prompt.steer_queued` | 支持 | 仅 queued 可转，返回 terminal `outcome:"steered"`；非 queued → 4001 `admission_started` |
| `prompt.replace_queued` | 支持 | 旧 admission `outcome:"replaced"`，新 admission 入队尾；`submission_id` 可查幂等 |
| `prompt.background` / `prompt.btw` | 支持（简化） | 返回 `{task_id}`，短延迟后发 `background.complete` / `btw.complete`（`{task_id, text, question?}`） |
| `approval.respond` | 支持 | `session_id`、`prompt_id`（或 `request_id`）、`choice∈once/session/always/deny`、可选 `execution_generation`、`include/all/reason`；成功 `{status:"resolved", prompt_id}`；已决 `already_resolved`；未知 `not_found` |
| `approval.pending` | 支持 | 返回该会话未决 approval 列表（`request_id/prompt_id/command/description/choices/tool_name/kind/session_id/execution_generation/timeout_s`） |
| `approval.received` | 支持 | `{acknowledged: bool}` |
| `approval.save_rule` | 支持（桩） | `{ok:true, saved:true}` |
| `clarify.respond` | 支持 | `prompt_id`、`execution_generation`、`answer`（映射首题）或 `answers` 字典；成功 `resolved`，已决 `already_resolved` |
| `clarify.lock` | 支持 | `request_id`（server request id 或 prompt_id）、`question_id`、`answer`；返回 `{status:"ok", remaining:[...]}`；全部锁完自动解决请求；请求已结束 → `{status:"expired"}` |
| `request.answer` | 支持 | `{id, result}` 回答任意未决服务端请求；返回 `ok`/`expired` |
| `runtime.describe` | 支持 | 14 项上游能力（`durable-admission-v1`、`event-replay-v1`、`session-list-cursor-v1`、`client-identity-v1`、`client-activity-v1` 等）、`session_create.sources/parameters`、`profile_id=default`、`instance_id=fixture-instance`、`skin` |
| `client.capabilities` | 支持 | `server_requests` 布尔（记录在连接上）、`client` 标签（`name/version/kind`）；返回 `server_requests:["approval","clarify","sudo","secret"]`、`canonical_clarify_batch:true`、`client_activity:true` 等 |
| `client.hello` | 支持 | `resumed_handshake:false` 时返回 `-32601`；支持 `capabilities`、`watermarks`（≤256）、`session_epochs`；返回 `capabilities_result`、`skin_etag`、`per_session_replay`（逐会话 events.since 窗口，未知会话 `error:"not_found"`）、去重 `open_requests` |
| `client.activity` | 支持（桩） | 校验 `sessions` 类型/上限 16，返回 `{}` |
| `gateway.capabilities` | 支持 | `{server_requests, resumed_handshake, change_events, skin_etag}` |
| `config.get` | 支持（桩） | 返回模型配置最小形状 |
| 未知方法 | 支持 | `-32601 Method not found`（`data.method`） |
| **未实现** | — | `session.info/stats/account_usage/automation/worktrees/export/prune/activate/close/...`、`session.mutate` 之外的旧会话方法、`prompt.history.*`、`command.dispatch/slash.exec`、`file.attach`、`image.attach_bytes`、`subagent.*`、`cron.*`（WS）、`kanban.*`、`groups.*`、`a2a.*`、`inbox.*`、`billing.*`、`free_tier.*`、`voice.*`、`wake.*`、`mcp.*`、`plugins.*`、`provider.auth.*`、`model.options`（WS，REST 有 `/api/model/options`）、`skills.*`（WS）、`setup.*`、`tour`、`device.*` 等 |

### 3.3 事件（`method:"event"`）

会话事件信封：`params = {type, session_id, payload, seq, replay_epoch, authority_epoch, execution_generation}`。`seq` 每会话从 1 单调递增；按场景 `replay_limit` 保留（默认 512），溢出丢弃最旧并记录 `discarded_through`。全局事件（`gateway.ready`、`sessions.changed`）无 `session_id`/`seq`。

| 事件 | 状态 | payload 关键字段 |
|---|---|---|
| `gateway.ready` | 支持 | 见 3.1 |
| `message.start` | 支持 | `turn_id, user_text, text, display_kind:"message", display_text, user_submission_id` |
| `message.delta` | 支持 | `text, turn_id, segment:0, offset`（`offset` 为该段已发送的 UTF-16 码元数） |
| `message.complete` | 支持 | `text, usage{model,input,output,reasoning,prompt,completion,total,calls}, status∈complete/interrupted/error, partial, paused?, error?, persisted_turn{turn_id}` |
| `tool.start` | 支持 | `tool_id, name, args, preview` |
| `tool.complete` | 支持 | `tool_id, name, args, duration_s, result, summary, result_text`；失败/拒绝/取消在 `result` 表达（`ok:false` + `error`/`denied`/`cancelled`/`reason`） |
| `request.cancel` | 支持 | `{id, method, reason}`；撤回服务端→客户端请求 |
| `approval.cancelled` | 支持 | `{session_id, stored_session_id, reason, cancelled_count, request_ids}`；仅 approval（clarify 只发 `request.cancel`） |
| `session.title` | 支持 | `{session_id, stored_session_id, title}`（`session.mutate rename` 后） |
| `background.complete` / `btw.complete` | 支持 | `{task_id, text, question?}` |
| `sessions.changed` | 支持（全局） | `{profile_id:"default", session_id, change}`（全局，无 seq） |
| `session.replay_gap` | 不在实时流发送 | 夹具用 `events.since` 的 `snapshot_required`/`truncated` 表达；`replay_gap` 场景触发该结果。真实网关在 fanout 溢出时会推该事件（见 M1 §3.6），夹具未模拟实时推送 |
| 其他（`reasoning.*`、`thinking.*`、`message.interim`、`todo.updated`、`session.usage`、`status.update`、`error`、`notification.*`、`subagent.*`、`cron.changed`、`skills.changed`、`pairing.changed`、`model_catalog.changed` 等） | 未实现 | 客户端应容忍未知/未出现事件 |

### 3.4 服务端→客户端请求

| 请求 | 状态 | 说明 |
|---|---|---|
| `approval` | 支持 | `id="srq-N"`；`params:{session_id, execution_generation, prompt_id, request_id, command, description, choices:["once","session","always","deny"], kind:"command", tool_name, tool_id, timeout_s}` |
| `clarify` | 支持 | `id="srq-N"`；`params:{session_id, execution_generation, prompt_id, request_id, questions:[{qid, question, choices?, multi_select}], tool_id, timeout_s}` |
| 回答方式 | 支持 | ① 同 `id` 的 JSON-RPC 响应：`{"jsonrpc":"2.0","id":"srq-N","result":{"choice":"once"}}` / `{"answers":{"q1":"staging"}}`；② RPC：`approval.respond` / `clarify.respond` / `clarify.lock` / `request.answer`；响应带 `error` 时 approval 按 `deny` 处理、clarify 按取消处理 |
| 断线保留 | 支持 | 所有 viewer 断开后 turn 与未决请求保留；重连 `session.resume`/`events.since`/`client.hello` 的 `open_requests` 返回 `[{id, method, params}]`，`prompts` 返回卡片摘要；`approval.pending` 可主动重放 approval |
| 能力门控 | 宽松 | 夹具不要求客户端先发 `client.capabilities{server_requests:true}` 才下发请求（真实网关会快速失败）；测试建议仍发送以贴近真实链路 |
| 其他（`sudo/secret/vault.*/connection/terminal.read/window.read/preview.*/tour/device.*/plugin.request/setup_beat`） | 未实现 | `client.capabilities` 返回的 `server_requests` 仅列夹具会发的 4 项（approval/clarify/sudo/secret；后两者仅声明，不会主动发） |

### 3.5 REST（最小可用）

| 方法 | 路径 | 鉴权 | 响应/说明 |
|---|---|---|---|
| GET | `/api/health` | 公开 | `{ok:true, version:"0.0.0-hermes-fixture", displayVersion, commit:"fixture", auth_required}` |
| GET | `/api/status` | 公开 | `version, gateway_running:true, gateway_state:"running", active_agents, gateway_busy, active_sessions, auth_required, auth_providers:["session-token"], auth_flows, peer_access:0, install_id:"fixture-install", ...` |
| GET | `/api/config/defaults` | 公开 | `{model, provider}` |
| GET | `/api/model/info` | 公开 | `{model:"fixture-model", provider:"fixture", auto_context_length:128000, effective_context_length:128000, capabilities}` |
| GET | `/api/dashboard/themes`、`/api/dashboard/plugins`、`/api/auth/providers` | 公开 | 最小桩 |
| POST | `/api/auth/ws-ticket` | 需 Bearer | `{ticket:"wst_…", ttl_seconds:30}`；一次性、30s、内存态 |
| GET | `/api/auth/me` | 需 Bearer | `{user_id:"fixture-user", provider:"session-token", ...}` |
| GET | `/api/model/options` | 需 Bearer | `{providers:[{slug:"fixture", name, is_current, is_user_defined, authenticated, models:[{id:"fixture-model",name,context_length}, {id:"fixture-model-fast",...}]}], model:"fixture-model", provider:"fixture"}` |
| GET | `/api/skills` | 需 Bearer | 顶层 **JSON 数组**（与上游 `get_skills` 返回列表一致）：`[{name:"fixture-skill", description, category, path, locked, enabled, usage, provenance}]` |
| GET | `/api/cron/jobs` | 需 Bearer | JSON 数组；默认一条 `fixture-job-1` |
| POST | `/api/cron/jobs` | 需 Bearer | body `{name?, schedule?, prompt?, deliver?}` → 创建内存 job（200） |
| GET | `/api/cron/jobs/{id}` | 需 Bearer | job 或 404 |
| GET | `/api/cron/jobs/{id}/runs` | 需 Bearer | `{runs:[]}`（job 不存在 404） |
| DELETE | `/api/cron/jobs/{id}` | 需 Bearer | `{ok:true, deleted}` |
| GET | `/api/plugins/hermes-mobile-app-connector/pair` | 需 Bearer | `{paired, install_id, relay_url, source, notifications_ready}`；**永不返回** `install_key`/`preview_key` |
| POST | `.../pair` | 需 Bearer | 必须 `Content-Type: application/json`（或 `application/*+json`）否则 415；body `{relay_url, install_key?}`；`relay_url` 必须 `https://`（仅 localhost/127.0.0.1/[::1] 可 `http://`）、无 userinfo/query/fragment、端口 1-65535；`install_key` 32-256 位 `[A-Za-z0-9_-]`；非法 → 400 `{"detail":"Invalid <field>. <rule>"}` 不回显值；已配对且 key 不同 → 409；成功 `{install_key, install_id=sha256(install_key) hex, preview_key(base64 32 字节), relay_url, source:"plugin", notifications_ready:true}`；省略 key 自动生成；同 key 可更新 relay_url；内存态不落盘 |
| DELETE | `.../pair` | 需 Bearer | 清除配对，返回未配对状态 |
| GET | `/api/sessions`、`/api/sessions/{id}` | 需 Bearer | 列表 `{sessions:[row...]}`；详情 `{session: row, messages:[...]}`；未知 404 |
| PATCH | `/api/sessions/{id}` | 需 Bearer | body `{title?, archived?, request_id?, expected_revision?}`；`client_upgrade_required` 开启时缺 `request_id`/`expected_revision` → 409 `client_upgrade_required`；revision 不匹配 → 409 `revision_conflict`；成功 `{ok:true, session_id, revision, title, archived}`；同 `request_id` 幂等 |
| 404/405 | 其他路径/方法 | 401 优先 | 未实现的 `/api/*` 返回 404 `{"detail":"Not Found"}`；方法不符 405 |

鉴权：`Authorization: Bearer <token>` 或 `X-Hermes-Session-Token: <token>`；REST **不接受** query `?token=`。公开白名单：`/api/health`、`/api/status`、`/api/config/defaults`、`/api/config/schema`、`/api/model/info`、`/api/dashboard/themes`、`/api/dashboard/plugins`、`/api/cron/fire`、`/api/auth/providers`（其中 `/api/config/schema` 与 `/api/cron/fire` 仅放行、未实现 handler，返回 404；`/api/auth/providers` 为夹具补充的公开桩）。其余 `/api/*` 未认证 → 401 `{"detail":"Unauthorized"}` + `WWW-Authenticate: Bearer`。

### 3.6 错误码

- JSON-RPC 标准：`-32700` parse error（`id:null`）、`-32600` invalid request、`-32601` Method not found、`-32602` invalid params（非对象 params 等）、`-32603` internal error。
- 域错误沿用上游 authority 风格：`code:4001`，`message` 为 reason（`invalid_params`/`not_found`/`revision_conflict`/`execution_generation_mismatch`/`admission_started`/`unknown_operation`/`invalid_choice`/…），`data.reason` 给出机器可读原因；`data` 可能带 `field`、`execution_generation`、`got`、`prompt_id`、`admission_id`。
- 参数缺失（如 `session_id`、`text`）在部分路径返回 `4001 invalid_params`（与上游 `4001 invalid_params` 一致），非对象 params 返回 `-32602`。
- 未实现 `4009 session busy`：夹具忙时按 queued 排队而非拒绝；`prompt.submit` 带 `interrupt_admission_id` 可抢占。

---

## 4. 关键帧示例（夹具实际输出形状）

```json
// 首帧（无 session_id/seq）
{"jsonrpc":"2.0","method":"event","params":{"type":"gateway.ready","payload":{
  "skin":{"name":"fixture","description":"Deterministic fixture skin","colors":{"accent":"#7c5cff","background":"#101014","foreground":"#f5f5f7"},"light_colors":{},"dark_colors":{},"branding":{},"banner_logo":"","banner_hero":"","tool_prefix":"","help_header":""},
  "skin_etag":"fixture-skin-v1","change_events":true,"heartbeat":true,
  "replay_epoch":"<uuid-hex>","resumed_handshake":true,"session_authority":true,"reply_surface":true}}}

// prompt.submit 响应（刚被 pump 启动时 execution_generation 已填，status 仍为 queued）
{"jsonrpc":"2.0","id":3,"result":{
  "admission_id":"adm-1","ref":{"profile_id":"default","session_id":"sess-…"},"sequence":1,
  "status":"queued","outcome":null,"authority_epoch":1,"execution_generation":1}}

// 流式事件
{"jsonrpc":"2.0","method":"event","params":{"type":"message.start","session_id":"sess-…","payload":{
  "turn_id":"turn-…","user_text":"你好","text":"你好","display_kind":"message","display_text":"你好","user_submission_id":"sub-1"},
  "seq":1,"replay_epoch":"<uuid>","authority_epoch":1,"execution_generation":1}}
{"jsonrpc":"2.0","method":"event","params":{"type":"message.delta","session_id":"sess-…","payload":{
  "text":"你好，","turn_id":"turn-…","segment":0,"offset":0},
  "seq":2,"replay_epoch":"<uuid>","authority_epoch":1,"execution_generation":1}}
{"jsonrpc":"2.0","method":"event","params":{"type":"message.complete","session_id":"sess-…","payload":{
  "text":"你好，我是 Nexus Hermes 协议夹具。",
  "usage":{"model":"fixture-model","input":1,"output":5,"reasoning":0,"prompt":1,"completion":5,"total":6,"calls":1},
  "status":"complete","partial":false,"error":null,"persisted_turn":{"turn_id":"turn-…"}},
  "seq":8,"replay_epoch":"<uuid>","authority_epoch":1,"execution_generation":1}}

// 审批请求（服务端→客户端，需同 id 响应或 approval.respond）
{"jsonrpc":"2.0","id":"srq-1","method":"approval","params":{
  "session_id":"sess-…","execution_generation":1,"prompt_id":"req-1","request_id":"req-1",
  "command":"rm -rf build","description":"Fixture approval request: rm -rf build",
  "choices":["once","session","always","deny"],"kind":"command","tool_name":"terminal","tool_id":"tool-…","timeout_s":300}}

// approval 超时：request.cancel -> approval.cancelled -> tool.complete(cancelled) -> message.complete(interrupted)
{"jsonrpc":"2.0","method":"event","params":{"type":"request.cancel","session_id":"sess-…","payload":{
  "id":"srq-1","method":"approval","reason":"timeout"},"seq":3,...}}
{"jsonrpc":"2.0","method":"event","params":{"type":"approval.cancelled","session_id":"sess-…","payload":{
  "session_id":"sess-…","stored_session_id":"sess-…","reason":"timeout","cancelled_count":1,"request_ids":["req-1"]},"seq":4,...}}
{"jsonrpc":"2.0","method":"event","params":{"type":"tool.complete","session_id":"sess-…","payload":{
  "tool_id":"tool-…","name":"terminal","duration_s":0.01,
  "result":{"ok":false,"cancelled":true,"reason":"timeout"},"summary":"timeout","result_text":"timeout"},"seq":5,...}}
{"jsonrpc":"2.0","method":"event","params":{"type":"message.complete","session_id":"sess-…","payload":{
  "text":"","usage":{...},"status":"interrupted","partial":true,"error":"approval_timeout"},"seq":6,...}}

// events.since 正常重放
{"jsonrpc":"2.0","id":5,"result":{"events":[{...}],"latest_seq":8,"last_sequence":8,
  "epoch":"<uuid>","replay_epoch":"<uuid>","truncated":false,"snapshot_required":false,"count":3,"open_requests":[]}}

// events.since 缺口（回放环溢出 / epoch 不符 / 游标超前）
{"jsonrpc":"2.0","id":6,"result":{"events":[],"latest_seq":8,"last_sequence":8,
  "epoch":"<uuid>","replay_epoch":"<uuid>","truncated":true,"snapshot_required":true,"count":0,"open_requests":[]}}
```

`events.since` 判定：`replay_epoch != 会话当前 replay_epoch` 或 `last_sequence > latest_seq` 或 `last_sequence < discarded_through` → `snapshot_required=true, truncated=true, events=[]`，`latest_seq`/`last_sequence` 均返回当前最新序号，`epoch`/`replay_epoch` 为当前会话 epoch；否则返回 `seq > last_sequence` 的保留事件，`last_sequence` 字段等于 `latest_seq`（与上游 `session_events.since` 一致）。

---

## 5. 重连、重放与 epoch 语义（夹具）

- **每会话** `replay_epoch`（新建会话随机 uuid）与 `authority_epoch`（= 全局，初始 1）；**全局** `gateway.ready.replay_epoch` 在每次重置/断开轮换时更新。
- 正常断线：turn 继续执行、事件继续写环形缓冲、`seq` 不回退；重连后 `session.events.since(last_sequence=本地水位, replay_epoch=本地 epoch)` 补齐；`session.resume` 给完整快照并重新附加 viewer（之后的新事件实时送达）。
- 重连顺序（与 M1 §3.6 一致）：`gateway.ready` → 校验 `replay_epoch` → 逐会话 `events.since`（或 `client.hello` 折叠）→ `session.resume`（拿 `inflight` 等价字段：`running` + `messages` + `last_sequence`）→ `client.capabilities{server_requests:true}`。
- `client.hello`：`watermarks` 中的会话逐个返回 `events.since` 窗口（`open_requests:null`），顶层 `open_requests` 去重；未知会话 `error:"not_found"`；`resumed_handshake:false` 时 `-32601`（用于测试旧后端回退，不重连）。
- 模拟重启（`server_disconnect` 场景或 `/__fixture/disconnect`）：
  - 所有 WS 以 `disconnect_code`（默认 1011）关闭；`authority_epoch += 1`；全局与每会话 `replay_epoch` 换新；会话事件环清空、`last_sequence = 0`、`discarded_through = 0`；
  - 运行中的 turn 被丢弃：**不会**补发 `message.complete`，不落 assistant 消息；已写入的 user 消息保留；队列中未开始的 admission 保留并在新 epoch 继续；
  - 旧 `events.since`（旧 epoch 或旧水位 > 0）→ `snapshot_required:true`；`session.resume` 返回当前快照（`last_sequence` 0、`running:false`、messages 仅已落库行）；
  - `server_disconnect` 场景每次激活只断开一次；`/__fixture/disconnect` 可重复调用。
- `replay_gap` 场景：`replay_limit=4`，发满超过 4 条后旧游标落入 `discarded_through` 之前 → 要求快照。

---

## 6. 与真实 Hermes 的差异 / 夹具语义（使用注意事项）

1. **`message.complete.status`**：夹具使用上游 `TurnStatus` 枚举 `complete | interrupted | error`（`tui_gateway/contracts/events.py:235-240`）。M1 审计 §3.5.1 的示例写成 `"completed"`；以源码枚举为准。客户端 reducer 建议同时接受 `complete` 与 `completed`，本夹具固定输出 `complete`。
2. **审批/追问取消的收尾**：approval 超时/取消 → `request.cancel` → `approval.cancelled` → `tool.complete(cancelled)` → `message.complete(status=interrupted, partial=true, text="", error=approval_timeout|approval_cancelled)`；clarify 同理但**不**发 `approval.cancelled`，`error=clarify_timeout|clarify_cancelled`；用户 `session.interrupt` 中断等待中的审批/追问 → `request.cancel(reason=interrupt)`、approval 另发 `approval.cancelled(reason=interrupt)`、`tool.complete(cancelled, reason=interrupt)`、`message.complete(status=interrupted, partial=true, error=null)`。
3. **审批拒绝**：`approval.respond` / 响应 `choice="deny"` → `tool.complete(result.ok=false, denied=true, choice="deny")` → 文本 `审批被拒绝，未执行命令。` → `message.complete(status=complete)`（turn 正常结束，不是 error）。
4. **`session.interrupt` 运行中语义**：`execution_generation` 省略时宽松接受；提供且不等于当前值 → 4001 `execution_generation_mismatch`。`hold_queue:true` 置 `queue_held=true` 并返回 `hold_stored:true`；`prompt.resume_queue` 或下一次 `prompt.submit` 释放（与上游一致）；`resume:true` 令 `message.complete.paused=true`。中断后 `message.complete.text` 为已流式发送的前缀，`partial:true`，不落 assistant 消息（重连只看到 user 消息）。
5. **`prompt.cancel`**：排队中直接 terminal `outcome=cancelled`；运行中触发 interrupt 并最多等待 2s 让 turn 收尾后返回 terminal receipt（真实网关可能立即返回 started 状态，由事件收敛；夹具为确定性做了等待）。
6. **`prompt.submit` receipt**：`status` 始终为 `queued`（即使已立即 pump 启动），已启动时 `execution_generation` 有值、排队时为 `null`；真实网关可能返回 `started`。
7. **`session.steer`**：fixture 仅记录到当前 turn 并返回 `{status:"queued", submission_id}`，不会把文本注入回复；空闲返回 `rejected/delivered:false`。`session.redirect` 入队下一 turn 并返回 `redirected`。`prompt.steer_queued` 把排队 admissions 标为 terminal `outcome:"steered"`（不注入）；`prompt.replace_queued` 旧项 `outcome:"replaced"`。
8. **`session.list(scope="live")`**：夹具列出所有未归档会话（含空闲），`running` 只表示当前是否在执行；真实 `live` 为 live 行子集。判断运行态请用 `session.resume().running` 或事件。
9. **`session.create` 自动附加**：创建即把当前连接加为 viewer；真实网关先 create 再 resume 附加。对客户端无额外帧差异（返回同一 snapshot 形状）。
10. **`session.transcript`**：游标为明文 `offset:N`，`oldest` 模式追平后 `next_cursor:null`（真实网关保留非空轮询游标）；无压缩链/子代理行；`reset` 恒 `false`。
11. **`session.mutate`**：`rename/archive/sidebar/model/reasoning/workspace/edit_policy/delete/branch` 生效；`rewind/reset/compress/import` 仅接受并递增 revision；`branch` 复制当前 messages 到新会话；`delete` 后会话不可 resume/list；`expected_generation` 与当前不一致报 `generation_conflict`；`request_id` 重放返回首次结果（即使 revision 已变）。
12. **REST `PATCH /api/sessions/{id}` 409 开关**：仅当 `client_upgrade_required=true`（场景 `client_upgrade_required` 或 `POST /__fixture/scenario`/`reset` 开启）时强制要求 `request_id`+`expected_revision`；关闭时按旧服务端行为接受无栅栏写入（仍递增 revision）。错误体为 `{"detail":"client_upgrade_required"}` / `{"detail":"revision_conflict"}`。认证 401 先于 409。
13. **Pairing**：内存态；`install_id=sha256(install_key)` hex；`preview_key` 随机 32 字节 base64；`source` 恒 `"plugin"`；不做 config/env 优先级、不落 `pairing.json`、不校验 relay 可达性；GET/DELETE 不含任何秘密。
14. **`/api/skills`、`/api/cron/jobs` 顶层为数组**（与上游路由返回一致）；`/api/model/options` 为 `{providers, model, provider}` 形状（简化：单 provider 两个模型）；`/api/status` 仅含移动端所需字段（非完整 dashboard 状态）。
15. **错误码**：域错误用 `4001` + `data.reason`（上游 authority 风格）；未模拟 `4009 session busy`、`4018` 等；HTTP 侧未实现 `422`（用 400）、`413`、`429`、`503`。
16. **审批/追问请求送达**：不要求客户端先声明 `client.capabilities.server_requests`；发送给该会话所有已附加连接（多端可见同一 `srq-N`）；先应答者生效，其余 `already_resolved`/`expired`。
17. **`runtime.describe` 与上游一致**：14 项能力对应 `hermes-agent@50deabc`（v1.1.0 同样具备）；`session_create.sources` 为 `acp,cli,gui,oneshot,tool,tui`（别名 `desktop/webui→gui` 已归一）。
18. **场景切换即时生效**：流式参数/tool/approval 在 turn 开始时读取；`replay_limit` 在每次发事件时按当前值裁剪；`client_upgrade_required` 每次 REST 请求读取；`resumed_handshake` 在 WS 连接 `gateway.ready` 时读取。切换场景不重置已有会话。
19. **无持久化**：进程退出即丢全部会话/pairing/cron；CLI 重启后 epoch 重新生成（不复用旧值）。
20. **WS 控制帧**：只支持文本帧承载 JSON（二进制帧解码为 UTF-8 文本）；服务端每帧写回换行结尾 JSON。

---

## 7. 自测与证据

命令（在仓库根）：

```bash
bash tests/hermes-compatibility/run_selftest.sh
```

2026-12-25 在 Linux（Python 3.14.9，标准库，无 pytest/websockets 依赖）真实运行结果：

```text
Ran 30 tests in 7.690s
OK
== smoke: start_fixture.sh on 127.0.0.1:19511 ==
fixture started pid=48854 url=http://127.0.0.1:19511/api/ws scenario=normal
WS smoke OK: gateway.ready -> session.create -> prompt.submit -> message.complete
== smoke: stop_fixture.sh ==
fixture stopped pid=48854
fixture stopped: health endpoint unreachable
ALL SELFTESTS PASSED
```

用例覆盖（`tests/test_protocol.py` 23 项 + `tests/test_rest_and_cli.py` 7 项）：

- WS：子协议/ready 形状、无 token/错 token/错 ticket → 4401、ticket 一次性与子协议形式、`gateway.ping`/`ping`、未知方法 `-32601`、parse/invalid/params 错误（`-32700/-32600/-32602`）、`runtime.describe`、`client.capabilities`、`gateway.capabilities`、`client.hello`（水印重放、未知会话、epoch 过期、`resumed_handshake:false` 回退）。
- 会话：create 幂等/别名/snapshot 字段、list live/stored/游标/查询、transcript 分页（oldest/latest）、submit 幂等、delta 重组/offset/seq 连续、message.complete、receipt、resume、detach（含陈旧 subscription）、mutate rename（幂等/冲突/缺字段）、archive/delete、REST 可见性、未知会话/未知 operation。
- 重放/断线：events.since 窗口/空窗口/`last_seen` 别名/epoch 不符/游标超前、`replay_gap` 快照要求、流中断线重连补尾部、`server_disconnect` 1011 + epoch 轮换 + 旧游标 gap + 重启后继续、强制断开、reset。
- 流式/控制：慢流中断（generation 栅栏、部分文本、终态）、排队取消、运行中 cancel、`hold_queue` + `resume_queue`、steer/redirect/queued replace/steer_queued/被 steered 文本不产生 turn、工具失败、长输出 26 分片。
- 审批/追问：approval hold（响应帧回答、pending/received/快照 open_requests、已决 already_resolved）、approval.respond（deny、generation/choice 校验、拒绝文本）、approval timeout/cancel（事件顺序与 error）、断线后审批保留 + 重连回答、interrupt 撤回审批、clarify lock（逐题锁定、expired）、clarify.respond（单答案、generation 校验、already_resolved）、clarify timeout/cancel 只发 request.cancel。
- 并发：同连接两会话 + 两连接各自会话，交错流式、各自文本/seq 完整、无跨会话帧泄漏。
- REST/控制：公开探针、Bearer 与 `X-Hermes-Session-Token`、401、query token 拒绝、model options/skills/cron、pair（415/400/409/GET 不泄密/删除/生成 key）、PATCH 409 开关/幂等/冲突/鉴权优先、场景控制端点与运行期生效、场景文件（多场景/flat/非法/approval hold）、CLI 子进程（token 不出现在 stdout、SIGTERM 退出码 0、version/scenarios）。

未运行/未验证：iOS/Xcode 端到端（本机无 Swift/macOS）、真机/官方 App 抓包、TLS 反代、生产/隔离实例 19419。本轮未触碰生产与 19419。

---

## 8. 局限与下一步

**局限**

- 夹具是协议行为仿真：不运行真实模型/agent，工具结果与回复文本由场景决定；无真实工具执行、文件系统、终端或权限策略。
- 未模拟：OAuth/PKCE `/auth/native/*`、Portal `hmb_/hdk_` token 规则、Dashboard 完整 REST（config/env/files/uploads/media/plugins/MCP/profiles/providers/gateway restart 等）、API server `/v1/*` 与 SSE、push relay（`/notify` `/activity` `/devices/{id}/wake`）、AES-256-GCM 预览加密、设备队列 claim/lease/result、真实 `session.replay_gap` 实时事件、`error`/`reasoning.*`/`todo.updated` 等事件、压缩/分支链/子代理。
- 仅内存态；无并发 SQLite/持久化、无多 profile（`profile_id` 固定 `default`）。
- `session.steer` 不注入模型文本；`session.mutate` 的 rewind/reset/compress/import 仅 ack；`session.transcript` 为简化 offset 游标。
- 控制端点无鉴权，仅限回环/受信测试网络；`--host` 非回环时请关闭 `--no-control` 或加网络隔离。

**下一步**

1. NexusHermesKit 的单元/契约测试直接连接本夹具（`tests/hermes-compatibility/run_selftest.sh` 可作本地/CI 前置；Linux 上仅需 python3 标准库）；Swift 侧可参照 `FixtureClient` 的帧路由（响应/事件/服务端请求分流）与 `tests` 的断言序列。
2. CI 增加 Linux job 跑 `run_selftest.sh`（或单独 `python3 -m unittest discover -s tests`），并把端口固定为 19511/临时端口的 smoke 与真实设备测试解耦。
3. 按 M1 §3.6 待确认项补双路径开关已就绪（`resumed_handshake:false`、`client_upgrade_required` 开/关、`ticket`/token），待真机/官方 App 抓包确定实际路径后固化默认场景。
4. 如 UI 需要更多事件/场景（`error`、`reasoning.delta`、`message.interim`、`todo.updated`、`notification.show`、多问 clarify、审批 `include` 批处理、`session.replay_gap` 实时推送），在 `scenarios.py`/`server.py` 增补并同步本文件与用例；保持零外部依赖。
5. 需要端到端联调时再由具备网络/凭据的单元另起 TLS 反代或隔离实例（仍不碰 19419/生产），本夹具不承载真实凭据。
