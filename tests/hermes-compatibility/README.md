# tests/hermes-compatibility — Hermes 兼容性测试与协议夹具

本目录承载 M2/M3 的 **Hermes gateway 协议模拟器**与自动化测试：

- 同端口模拟 `WS /api/ws`（NDJSON JSON-RPC 2.0）与最小 REST `/api/*`；
- **双 `session_authority` 模式**（2026-12-25 与隔离 Hermes 1.1.0 真实录制对齐，录制在
  `/opt/data/nexus-hermeskit-research/protocol-recordings/`）：
  - `legacy`：`gateway.ready` 无 `session_authority`；审批/追问走服务端→客户端 JSON-RPC 请求
    （`approval`/`clarify` + `request.cancel`/`approval.cancelled`）；
  - `canonical`：`gateway.ready` 携带 `session_authority:true`/`resumed_handshake:true`；审批/追问走
    `approval.request`/`clarify.request` 事件 + `approval.respond`/`clarify.respond` RPC +
    `approval.settled`/`clarify.settled` 事件（不发 server→client 请求帧）；
- 供 NexusHermesKit / UI 做确定性测试：正常流、慢流、长输出、工具失败、审批/追问（保持/超时/取消/多端 settled/断线重放）、断线重连、事件重放、`replay_gap`、并发会话、服务端断开（1011/epoch）、`409 client_upgrade_required`、`client.hello` 折叠与 `-32601` 回退、`message.delta` 段边界；
- **零外部依赖**：Python 3.8+ 标准库（自带最小 RFC6455 WebSocket 实现，不需要 `websockets`/`aiohttp`/`fastapi`/`pytest`）；
- **只监听回环**，默认 `127.0.0.1:19501`（避开隔离实例 19419），不连接生产或任何真实 Hermes；
- 全部为合成数据；不包含、不需要任何真实凭据。

完整协议矩阵、真实录制对照、帧示例、差异与局限见
[`docs/hermes-integration/FIXTURES.md`](../../docs/hermes-integration/FIXTURES.md)。

## 端口

| 用途 | 地址 | 说明 |
|---|---|---|
| 夹具默认监听 | `127.0.0.1:19501` | REST + WS `/api/ws` 同端口；回环绑定 |
| 自测脚本冒烟端口 | `127.0.0.1:19511` | `run_selftest.sh` 里的 start/stop/WS 冒烟（场景 `canonical_normal`） |
| 禁止/不触碰 | `127.0.0.1:19419` | 隔离 Hermes 实例；夹具不会连接或占用 |

`--host` 可改绑定地址，但控制端点 `/__fixture/*` **无鉴权**，仅可在回环/受信测试网络使用；不需要时用 `--no-control` 关闭。

## 快速开始

```bash
# 1) 启动/停止（默认 127.0.0.1:19501, scenario=normal 即 legacy 线）
bash tests/hermes-compatibility/start_fixture.sh
bash tests/hermes-compatibility/stop_fixture.sh

# 指定场景 / 端口 / 状态目录（pid、日志在 .run/，已 gitignore）
FIXTURE_PORT=19501 FIXTURE_SCENARIO=canonical_normal \
  bash tests/hermes-compatibility/start_fixture.sh
bash tests/hermes-compatibility/start_fixture.sh canonical_approval_hold

# 2) 自测（44 项 unittest + start/stop + 真实 WS 冒烟）
bash tests/hermes-compatibility/run_selftest.sh

# 3) 前台直接运行 / 查看场景 / 版本
python3 tests/hermes-compatibility/gateway_fixture.py serve --port 19501 --scenario canonical_normal
python3 tests/hermes-compatibility/gateway_fixture.py scenarios
python3 tests/hermes-compatibility/gateway_fixture.py version

# 4) 存活探针（公开，无需鉴权）
curl -s http://127.0.0.1:19501/api/health
```

### 鉴权（夹具自身，不是真实凭据）

- 默认 token `fixture-token`（公开夹具值，仅本地测试用）；推荐环境变量 `HERMES_FIXTURE_TOKEN` 或 `FIXTURE_TOKEN_FILE` 注入，不进 argv/日志；
- 真实 Hermes 的 OAuth/Portal 凭据与夹具无关，**不要**把真实 token 填给夹具；
- **WS 鉴权失败默认 `HTTP 403`（升级前拒绝）**，与 1.1.0 真实录制一致；M1 gated 模式的 `4401` 关闭保留为开关：场景 `gated_auth_4401`，或 `overrides {"auth_failure_mode":"close_4401"}`；
- **子协议协商**：`?token=` / `?ticket=` 查询参数连接时服务端不回选子协议（`selected=None`）；ticket 放进 `hermes-gateway-ticket.<ticket>` 子协议（同时提供 `hermes-gateway-v1`）时回选 `hermes-gateway-v1`（真实 1.1.0 行为）；
- ticket：一次性、30s、内存态；`POST /api/auth/ws-ticket` 与 `POST /api/webapp/socket-ticket?socket=gateway` 都可铸造（真实 loopback 下前者 401、后者 200；夹具两者都可用，属记录在案的差异）。

### 控制端点（场景切换，仅回环默认开放）

```bash
curl -s http://127.0.0.1:19501/__fixture/scenario
curl -s -X POST http://127.0.0.1:19501/__fixture/scenario \
  -H 'Content-Type: application/json' -d '{"name":"canonical_approval_hold"}'
curl -s -X POST http://127.0.0.1:19501/__fixture/scenario \
  -H 'Content-Type: application/json' \
  -d '{"name":"normal","overrides":{"auth_failure_mode":"close_4401"}}'
curl -s -X POST http://127.0.0.1:19501/__fixture/disconnect -d '{"code":1011}'
curl -s -X POST http://127.0.0.1:19501/__fixture/reset -d '{"scenario":"canonical_normal"}'
curl -s http://127.0.0.1:19501/__fixture/state
```

`--scenario-file` 自定义场景（JSON）：

```json
{
  "default_scenario": "custom",
  "scenarios": {
    "custom": {
      "reply_text": "自定义场景输出。",
      "chunk_size": 3,
      "chunk_delay_ms": 1,
      "authority_mode": "canonical",
      "tool_use": true,
      "approval_mode": "hold"
    }
  }
}
```
也接受单场景 `{"name":"custom","chunk_delay_ms":120}` 或 flat override `{"chunk_delay_ms":120}`（覆盖 `normal`）。

## 场景一览（26 个内建）

**legacy 线（默认；审批/追问走 server→client 请求帧）**

| 场景 | 行为要点 |
|---|---|
| `normal` | 默认：4 字符分片立即送达，无工具/审批，一轮对话正常完成 |
| `slow_stream` | 2 字符分片、60ms 间隔；流式 UI、取消、引导/重定向、hold_queue |
| `long_output` | 约 2000 字符、26 个分片（80 字符/片、2ms） |
| `tool_failure` | `tool.start` → `tool.complete(is_error=true)` → 正常文本收尾 |
| `approval_hold` | 停在服务端 `approval` 请求，直到响应帧/`approval.respond`/中断 |
| `approval_timeout` | 300ms 后 `request.cancel` → `approval.cancelled` → interrupted 收尾 |
| `approval_cancel` | 150ms 后以 `reason=cancelled` 撤回审批卡 |
| `clarify_hold` | 停在服务端 `clarify` 请求（`questions[]`），支持 `clarify.lock`/`clarify.respond` |
| `clarify_timeout` | 300ms 后仅发 `request.cancel`（不发 `approval.cancelled`） |
| `clarify_cancel` | 150ms 后 `request.cancel`，`reason=cancelled` |
| `reconnect_replay` | 慢速流 + 工具事件 + 回放环 64；断线后 `session.events.since` 补齐尾部 |
| `replay_gap` | 回放环只保留 4 条；溢出后 `events.since` 返回 `snapshot_required:true` |
| `concurrent_sessions` | 3 字符分片、15ms；两会话/多连接交错不串帧 |
| `server_disconnect` | 第 2 条会话事件后所有 WS 1011 断开并轮换 epoch（每次激活只触发一次） |
| `client_upgrade_required` | legacy 下强制 REST `PATCH /api/sessions/{id}` 要求 fence，否则 409 |
| `gated_auth_4401` | M1 gated 鉴权失败路径：升级后关闭 4401（对比默认 HTTP 403） |

**canonical 线（`authority_mode=canonical`，真实 1.1.0 录制对齐）**

| 场景 | 行为要点 |
|---|---|
| `canonical_normal` | 真实形状一轮：ready 含 `session_authority/resumed_handshake`，`message.start` 仅 `{turn_id}`，`message.complete` 带 `content/outcome/admission_id/usage/persisted_turn` |
| `canonical_slow_stream` | 慢流；运行中 resume（`pending` 含 `started` admission）、interrupt/steer |
| `canonical_hello_fallback` | `resumed_handshake:false`：`client.hello` 回 -32601，同 socket 回退 `client.capabilities` + 逐会话 `events.since` |
| `canonical_segment_boundary` | 工具流：`message.delta{text:null,segment:0,offset:0}` 段边界，工具后回复在 `segment:1` 流式输出 |
| `canonical_approval_hold` | `approval.request` 事件 + `approval.respond` + `approval.settled`（支持多端） |
| `canonical_approval_timeout` | `approval.request` → `approval.settled` → `tool.complete(cancelled)` → interrupted（`error=approval_timeout`） |
| `canonical_approval_cancel` | 同上，150ms 后 `error=approval_cancelled` |
| `canonical_clarify_hold` | `clarify.request`（扁平单题） + `clarify.respond`/`clarify.lock` + `clarify.settled` + recorded `responses/outcome` 结果 |
| `canonical_clarify_timeout` | `clarify.request` → `clarify.settled` → `tool.complete(cancelled)` → interrupted（`error=clarify_timeout`） |
| `canonical_clarify_cancel` | 同上，150ms 后 `error=clarify_cancelled` |

任何场景都可用 `overrides` 临时改字段：`authority_mode`、`auth_failure_mode`、`require_replay_epoch`、`message_start_verbose`、`emit_segment_boundary`、`compat_resume_fields`、`chunk_size`、`chunk_delay_ms`、`reply_text`、`approval_mode`、`replay_limit`、`resumed_handshake` 等（完整字段见 `hermes_gateway_fixture/scenarios.py`）。

## 目录结构

```text
tests/hermes-compatibility/
  README.md                       本文件
  gateway_fixture.py              可执行入口（serve / scenarios / version）
  start_fixture.sh                后台启动（pid/log 在 .run/）
  stop_fixture.sh                 停止后台进程
  run_selftest.sh                 44 项 unittest + start/stop + canonical WS 冒烟
  hermes_gateway_fixture/
    wsproto.py                    最小 RFC6455 服务端/测试客户端（std 库）
    client.py                     参考客户端：HTTP + FixtureClient（事件/服务端请求路由）
    scenarios.py                  26 个场景（legacy/canonical）+ JSON 场景文件加载
    server.py                     GatewaySimulator：WS JSON-RPC + REST + 控制端点
    cli.py                        argparse 入口
  tests/
    fixture_base.py               测试基类/辅助（std 库 unittest）
    test_protocol.py              24 项：WS/鉴权/hello 回退/会话/流式/legacy 审批/追问/重放/断线/并发
    test_canonical.py             13 项：canonical 审批/追问/多端 settled/重连/段边界/resume/events.since
    test_rest_and_cli.py           7 项：REST/pair/409/场景控制/场景文件/CLI 冒烟
  .gitignore                      忽略 .run/ 与 __pycache__/
```

## 参考客户端（给核心包/UI 测试用）

```python
from hermes_gateway_fixture import FixtureClient, http_request

client = await FixtureClient.connect(19501, token="fixture-token",
                                     subprotocols=["hermes-gateway-v1"])
ready = await client.wait_event(type="gateway.ready")
canonical = ready.payload.get("session_authority") is True
session = await client.call("session.create", {"source": "gui", "title": "demo"})
sid = session["session_id"]
await client.call("prompt.submit", {"session_id": sid, "text": "你好", "submission_id": "sub-1"})
events = await client.wait_event_seq("message.complete", sid)
print(events[-1].payload["text"])
await client.close()
```

`FixtureClient` 的后台读循环把三类帧分开：普通 JSON-RPC 响应（`call` 等待）、`event` 通知（`client.events`，`wait_event` / `collect_until` / `wait_event_seq`）、服务端→客户端请求（`client.server_requests`，`wait_server_request`，可用 `answer_request(id, result)` 或 `approval.respond` / `clarify.respond` 回答）。canonical 线审批/追问只走事件（`approval.request`/`clarify.request`），`server_requests` 保持为空。

## 自测

```bash
bash tests/hermes-compatibility/run_selftest.sh
```

- 44 个 unittest 用例（进程内模拟器，绑定临时端口 0，互不干扰）；
- `start_fixture.sh` 在 `127.0.0.1:19511` 启动真实子进程（场景 `canonical_normal`）→ `/api/health` → 一次完整 WS turn → `stop_fixture.sh` → 确认端口不可达；
- CLI 子进程测试校验 stdout 不包含 token、SIGTERM 优雅退出（退出码 0）、`version`/`scenarios`。

最近一次真实结果见 [`docs/hermes-integration/FIXTURES.md`](../../docs/hermes-integration/FIXTURES.md) 的“自测与证据”一节（2026-12-25，Linux，Python 3.14.9：`Ran 44 tests ... OK` + `ALL SELFTESTS PASSED`）。

## 边界

- 夹具只做协议行为仿真，**不运行真实模型/agent**，不写磁盘状态（除 pid/log），不连接网络；
- 不触碰 `ios/`、`project.yml`、workflow、其他 worker 文件；本目录与 `docs/hermes-integration/FIXTURES.md` 外无改动；
- 不支持 OAuth/PKCE、Portal `hmb_/hdk_`、push relay、设备队列、完整 dashboard API 等；与真实 1.1.0 录制的逐项对照与差异见 FIXTURES.md。
