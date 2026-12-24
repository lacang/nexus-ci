# tests/hermes-compatibility — Hermes 兼容性测试与协议夹具

本目录承载 M2/M3 的 **Hermes gateway 协议模拟器**与自动化测试：

- 模拟 `WS /api/ws`（`hermes-gateway-v1`、NDJSON JSON-RPC）与最小 REST `/api/*`；
- 供 NexusHermesKit / UI 做确定性测试：正常流、慢流、长输出、工具失败、审批/追问（保持/超时/取消）、断线重连、事件重放、`replay_gap`、并发会话、服务端断开（1011/epoch）、`409 client_upgrade_required`；
- **零外部依赖**：Python 3.8+ 标准库（自带最小 RFC6455 WebSocket 实现，不需要 `websockets`/`aiohttp`/`fastapi`/`pytest`）；
- **只监听回环**，默认 `127.0.0.1:19501`（避开隔离实例 19419），不连接生产或任何真实 Hermes；
- 全部为合成数据；不包含、不需要任何真实凭据。

协议能力矩阵、帧字段、与真实 Hermes 的差异与局限见
[`docs/hermes-integration/FIXTURES.md`](../../docs/hermes-integration/FIXTURES.md)。

## 端口

| 用途 | 地址 | 说明 |
|---|---|---|
| 夹具默认监听 | `127.0.0.1:19501` | HTTP REST + WS `/api/ws` 同端口；回环绑定 |
| 自测脚本冒烟端口 | `127.0.0.1:19511` | `run_selftest.sh` 里的 start/stop 冒烟，避开 19501 与 19419 |
| 禁止/不触碰 | `127.0.0.1:19419` | 隔离 Hermes 实例；夹具不会连接或占用 |

`--host` 可改绑定地址，但控制端点 `/__fixture/*` **无鉴权**，仅可在回环/受信测试网络使用；不需要时用 `--no-control` 关闭。

## 快速开始

```bash
# 1) 启动/停止（默认 127.0.0.1:19501, scenario=normal）
bash tests/hermes-compatibility/start_fixture.sh
bash tests/hermes-compatibility/stop_fixture.sh

# 指定场景 / 端口 / 状态目录（pid、日志在 .run/，已被 .gitignore 忽略）
FIXTURE_PORT=19501 FIXTURE_SCENARIO=approval_hold \
  bash tests/hermes-compatibility/start_fixture.sh
bash tests/hermes-compatibility/start_fixture.sh slow_stream   # 位置参数也是场景名

# 2) 自测（unittest 30 项 + start/stop + 真实 WS 冒烟）
bash tests/hermes-compatibility/run_selftest.sh

# 3) 前台直接运行 / 查看场景 / 查看版本
python3 tests/hermes-compatibility/gateway_fixture.py serve --port 19501 --scenario normal
python3 tests/hermes-compatibility/gateway_fixture.py scenarios
python3 tests/hermes-compatibility/gateway_fixture.py version

# 4) 存活探针（公开，无需鉴权）
curl -s http://127.0.0.1:19501/api/health
```

### 鉴权 token（夹具自身，不是真实凭据）

- 默认值 `fixture-token`（公开夹具值，仅本地测试用）；
- 推荐用环境变量注入：`export HERMES_FIXTURE_TOKEN=...`（不进入 argv/log）；
- 或 `FIXTURE_TOKEN_FILE=/path/to/file bash start_fixture.sh`（脚本只把文件路径传给子进程，CLI 读取后不回显、不写日志）；
- 关闭鉴权仅用于调试：`FIXTURE_NO_AUTH=1` / `--no-auth`；
- 真实 Hermes 的 OAuth/Portal 凭据与夹具无关，**不要**把真实 token 填给夹具。

### 控制端点（场景切换，仅回环默认开放）

```bash
# 当前场景
curl -s http://127.0.0.1:19501/__fixture/scenario
# 运行期切换（支持 overrides）
curl -s -X POST http://127.0.0.1:19501/__fixture/scenario \
  -H 'Content-Type: application/json' \
  -d '{"name":"slow_stream","overrides":{"chunk_delay_ms":80}}'
# 强制所有 WS 以 1011 断开并轮换 epoch
curl -s -X POST http://127.0.0.1:19501/__fixture/disconnect -d '{"code":1011}'
# 清空会话/连接并重置场景
curl -s -X POST http://127.0.0.1:19501/__fixture/reset -d '{"scenario":"normal"}'
# 调试状态（不含任何 token）
curl -s http://127.0.0.1:19501/__fixture/state
```

也可用 `--scenario-file` 加载自定义场景（JSON）：

```json
{
  "default_scenario": "custom",
  "scenarios": {
    "custom": {
      "reply_text": "自定义场景输出。",
      "chunk_size": 3,
      "chunk_delay_ms": 1,
      "tool_use": true,
      "approval_mode": "hold"
    }
  }
}
```

也接受单场景 `{"name":"custom","chunk_delay_ms":120}` 或 flat override `{"chunk_delay_ms":120}`（覆盖 `normal`）。

## 场景一览（15 个内建）

| 场景 | 行为要点 |
|---|---|
| `normal` | 默认：4 字符分片立即送达，无工具/审批，一轮对话正常完成 |
| `slow_stream` | 2 字符分片、60ms 间隔；用于流式 UI、取消、引导/重定向、hold_queue |
| `long_output` | 约 2000 字符、26 个分片（80 字符/片、2ms）；滚动/性能测试 |
| `tool_failure` | `tool.start` → `tool.complete(ok=false,error)` → 正常文本收尾 |
| `approval_hold` | 工具调用停在 `approval` 服务端请求，直到客户端回答或中断 |
| `approval_timeout` | 300ms 后 `request.cancel` → `approval.cancelled` → interrupted 收尾 |
| `approval_cancel` | 150ms 后以 `reason=cancelled` 撤回审批卡（非用户拒绝） |
| `clarify_hold` | 停在 `clarify` 服务端请求，支持 `clarify.lock` 逐题锁定 / `clarify.respond` |
| `clarify_timeout` | 300ms 后仅发 `request.cancel`（不发 `approval.cancelled`） |
| `clarify_cancel` | 150ms 后 `request.cancel`，`reason=cancelled` |
| `reconnect_replay` | 慢速流 + 工具事件 + 回放环 64；断线后 `session.events.since` 补齐尾部 |
| `replay_gap` | 回放环只保留 4 条；溢出后 `events.since` 返回 `snapshot_required:true` |
| `concurrent_sessions` | 3 字符分片、15ms 间隔；两会话/多连接交错验证不串帧 |
| `server_disconnect` | 第 2 条会话事件后所有 WS 以 1011 断开并轮换 epoch（每次激活场景只触发一次） |
| `client_upgrade_required` | REST `PATCH /api/sessions/{id}` 强制要求 `request_id` + `expected_revision`，否则 409 |

任何场景都可用 `overrides` 临时改字段（`chunk_size`、`chunk_delay_ms`、`reply_text`、`approval_mode`、`approval_timeout_ms`、`replay_limit`、`resumed_handshake`、`client_upgrade_required` 等，完整字段见 `hermes_gateway_fixture/scenarios.py`）。

## 目录结构

```text
tests/hermes-compatibility/
  README.md                       本文件
  gateway_fixture.py              可执行入口（serve / scenarios / version）
  start_fixture.sh                后台启动（pid/log 在 .run/）
  stop_fixture.sh                 停止后台进程
  run_selftest.sh                 unittest + start/stop + WS 冒烟
  hermes_gateway_fixture/
    wsproto.py                    最小 RFC6455 服务端/测试客户端（std 库）
    client.py                     参考客户端：HTTP + FixtureClient（事件/服务端请求路由）
    scenarios.py                  15 个场景 + JSON 场景文件加载
    server.py                     GatewaySimulator：WS JSON-RPC + REST + 控制端点
    cli.py                        argparse 入口
  tests/
    fixture_base.py               测试基类/辅助（std 库 unittest）
    test_protocol.py              WS/JSON-RPC/会话/流式/审批/追问/重放/断线/并发
    test_rest_and_cli.py          REST/pair/409/场景控制/场景文件/CLI 冒烟
  .gitignore                      忽略 .run/ 与 __pycache__/
```

## 参考客户端（给核心包/UI 测试用）

```python
from hermes_gateway_fixture import FixtureClient, http_request

client = await FixtureClient.connect(19501, token="fixture-token")
ready = await client.wait_event(type="gateway.ready")
session = await client.call("session.create", {"source": "gui", "title": "demo"})
sid = session["session_id"]
await client.call("prompt.submit", {"session_id": sid, "text": "你好", "submission_id": "sub-1"})
events = await client.wait_event_seq("message.complete", sid)
print(events[-1].payload["text"])
await client.close()
```

`FixtureClient` 的后台读循环把三类帧分开：普通 JSON-RPC 响应（`call` 等待）、`event` 通知（`client.events`，`wait_event` / `collect_until`）、服务端→客户端请求（`client.server_requests`，`wait_server_request`，可用 `answer_request(id, result)` 或 `approval.respond` / `clarify.respond` 回答）。

## 自测

```bash
bash tests/hermes-compatibility/run_selftest.sh
```

- 30 个 unittest 用例（进程内模拟器，绑定临时端口 0，互不干扰）；
- `start_fixture.sh` 在 `127.0.0.1:19511` 启动真实子进程 → `/api/health` → 一次完整 WS turn → `stop_fixture.sh` → 确认端口不可达；
- CLI 子进程测试还会校验 stdout 不包含 token、SIGTERM 优雅退出（退出码 0）。

最近一次真实结果见 [`docs/hermes-integration/FIXTURES.md`](../../docs/hermes-integration/FIXTURES.md) 的“自测证据”一节（2026-12-25，Linux，Python 3.14.9：`Ran 30 tests ... OK` + `ALL SELFTESTS PASSED`）。

## 边界

- 夹具只做协议行为仿真，**不运行真实模型/agent**，不写磁盘状态（除 pid/log），不连接网络；
- 不触碰 `ios/`、`project.yml`、workflow、其他 worker 文件；本目录与 `docs/hermes-integration/FIXTURES.md` 外无改动；
- 不支持 OAuth/PKCE、Portal `hmb_/hdk_`、push relay、设备队列、完整 dashboard API 等，清单与后续计划见 FIXTURES.md。
