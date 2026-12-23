# 20 · Zero（天枢掌上终端）事件总线接入

> 日期：2026-12-24（CST）。范围：Zero `taskd` 真实任务/事件 → Nexus 统一事件总线（`prototype/.state/events.db`）与任务视图。新增 `prototype/adapters/zero_bus.py`、`prototype/tests/test_zero_bus.py`、`results/zero_bus_v031.txt`；**未修改 `prototype/server.py`，未重启任何服务，未改生产配置/凭据，未 git commit/push**。

## 1. 真实数据源与在线探测（实测，2026-12-24 02:44 CST 左右）

### 1.1 Zero 设备在线
- Tailscale peer：`cardputer-zero`，`Online=true`，IP `100.92.67.38`，OS `linux`（从生产云服务器 `tailscale status --json` 读取）。
- 设备 SSH：`admin@100.92.67.38` 可达，主机名 `GrayX`，内核 `Linux 6.18.39+rpt-rpi-v8 aarch64`。
- 设备实装：`tianshu-zero-next 0.4.22-7 arm64`，主程序 `/usr/bin/tianshu-next`（151423 字节）。
- 云桥心跳：生产云服务器 `/opt/hermes-agent/data/state.db` 的 `gateway_heartbeats.max(last_heartbeat)=1798051465.21`，探测时约 55 秒前，未过期。
- 结论：**Zero 在线，taskd 生产服务在线**。

### 1.2 taskd 部署与访问
- 生产云服务器：systemd `tianshu-taskd` 为 `active`；`/opt/tianshu/taskd.py`（65943 字节，与 `/opt/data/plugins/tianshu-voice/taskd.py` 同一实现）；Unix socket `/run/tianshu-task.sock`（600）；SQLite `/var/lib/tianshu/tasks.db`（600，另有 WAL/SHM）。
- Nexus 容器内可直接访问该 socket 的挂载/共享路径：**`/opt/data/tianshu-task.sock`**；实测 `{"op":"ping"}` → `{"ok":true,"pong":true}`，`stats` 返回 `{"states":{"cancelled":2,"done":19},"max_event_seq":104}`。适配器默认走此 Unix socket（JSON-lines 只读 RPC：`ping/list_tasks/events/stats`），无需 SSH、无需凭据。
- 回退：只读 SQLite 文件（`NEXUS_ZERO_TASKD_DB`，默认 `/var/lib/tianshu/tasks.db`，本容器默认路径不存在；可通过 SSH 通道或挂载文件使用）。实测经既有 SSH 只读打开生产 DB 与本地 socket 统计一致。

### 1.3 真实表结构 / 事件字段
`tasks`（23 列）：`id, origin, device_id, conversation_session_id, hermes_run_id, title, level, state, progress, result_text, error, created_at, updated_at, heartbeat_at, cancel_requested, delivered, speak_pending, idempotency_key, origin_utterance_id, attempt, session_id, prompt, context_snapshot`。

`task_events`（6 列）：`seq INTEGER PRIMARY KEY AUTOINCREMENT, task_id, type, payload_json, created_at REAL, delivered_at`。RPC 返回事件时把 `payload_json` 解析为 `payload` 对象，并保留 `seq/task_id/type/created_at/delivered_at`。

### 1.4 真实样本摘要（实测计数与字段；标题/正文/凭据不落盘）
- 任务：**21 条**；状态 `done=19, cancelled=2`；来源全部 `voice`；时间范围 `created_at 1797912163.78` ~ `updated_at 1797999388.64`。
- 事件：**104 条**，`seq` 范围 `1..104`（无空洞，1 条/递增）；类型分布：
  - `task.created` 21
  - `task.started` 20
  - `task.progress` 39
  - `task.completed` 19
  - `task.cancelled` 2
  - `task.cancel_requested` 2
  - `task.stopping` 1
- 最新任务样本（脱敏）：`id=task_2eaf1a4d10af49bd`，`state=done`，`origin=voice`，`level=C`，`created_at=1797998488.6134863`，`updated_at=1797999388.643893`，`prompt` 长 144 字符，`result_text` 长 2299 字符。
- 最新事件样本（脱敏）：`seq=104`，`task_id=task_2eaf1a4d10af49bd`，`type=task.completed`，`created_at=1797999388.6462657`，payload 含 `result_text`/`error`/`state=done` 等字段。
- 实测事件 payload 键集合：
  - `task.created`: `id, level, origin, state, task_id, title, utterance_id`
  - `task.started`: `run_id, state, task_id`
  - `task.progress`: `progress, state, task_id`
  - `task.completed`: `error, result_text, state, task_id`
  - `task.cancelled`: `conversation_session_id, device_id, error, origin, result_text, session_id, state, task_id`
  - `task.cancel_requested`: `task_id, state, origin, device_id, conversation_session_id, session_id`
  - `task.stopping`: `cancel_requested, conversation_session_id, device_id, origin, session_id, state, task_id`

## 2. 适配器实现（`prototype/adapters/zero_bus.py`）

### 2.1 数据源抽象
- `TaskdSocketSource(socket_path)`：Unix socket JSON-lines RPC（只读：`ping/list_tasks/events/stats`），**默认源**。
- `SqliteZeroSource(db_path)`：`file:...?mode=ro` 只读 SQLite，读取真实 `tasks`/`task_events` 或离线同构夹具。
- `FixtureSource(tasks, events)`：测试用离线夹具。
- `resolve_source()`：显式参数 > 环境变量 `NEXUS_ZERO_SOURCE=socket|sqlite|auto`；auto 先探 socket（`ping`），不可用再回退 SQLite，最后返回 socket 源以便 `status/probe` 给出精确错误。

### 2.2 任务归一化（`normalize_task`）
`agent="zero"`，`kind="task"`，`id/task_id` 沿用 taskd 原 ID。时间戳转为毫秒（`created_at/started_at/updated_at/heartbeat_at`）。保留 `state` 原值并映射 `status`：
`queued→queued, running→running, waiting_approval→waiting_approval, stopping/cancel_pending→stopping, done→completed, failed→failed, cancelled→cancelled, interrupted→interrupted, cancel_failed→failed`。
`stage` 映射为中文阶段；列表返回 `result_preview`（≤500 字）/`prompt_preview`（≤160 字）/`result_length`/`has_result`；详情接口返回完整 `result_text`/`prompt`，**不返回 `context_snapshot`**。`can_stop=false`（本适配器只读，不提供取消/审批写操作）。

### 2.3 事件归一化映射（`normalize_event`）
统一事件形状：`{seq, ts, type, agent:"zero", task_id, data}`；`ts = round(created_at*1000)`；`task_id` 保持 Zero 原 ID。`data` 固定带 `source:"zero.taskd"`, `zero_type`, `zero_seq`, `zero_task_id`, `zero_created_at`，并按类型附带 `title/stage/status/progress/run_id/reason/error/...`。

| taskd 事件 | Nexus 统一事件 | 说明 |
|---|---|---|
| `task.created` | `task.created` | `stage=排队中`, `status=queued`, `title/level/origin/utterance_id` |
| `task.started` | `task.stage` | `stage=执行中`, `previous_stage=排队中`, `status=running`, `run_id` |
| `task.progress` | `task.stage` | `queued→排队中`、`running→执行中`，其他保留原值；带 `progress` |
| `task.needs_approval` | `task.stage` | `stage=等待确认`, `status=waiting_approval`, `prompt_id` |
| `task.approval_resolved` | `task.stage` | `stage=确认完成/已拒绝`, `decision/approval_state` |
| `task.steer_requested` | `task.stage` | `stage=收到追加指令`, `text`（≤500 字） |
| `task.cancel_requested` / `task.stopping` / `task.cancel_pending` | `task.stage` | 分别 `已请求取消` / `取消中` / `取消待确认` |
| `task.completed` | `task.completed`（无结果时仅 1 条；有 `result_text` 时先 `task.deliverable` 再 `task.completed`） | deliverable：`name=回复`, `text`（≤4000 字，带 `text_length/truncated`）；completed：`stage=已完成`, `status=completed`, `result_length` |
| `task.failed` | `task.failed` | `reason/error`, `evidence=Zero taskd task.failed` |
| `task.cancelled` | `task.cancelled` | `reason=error 或 cancelled` |
| `task.interrupted` | `task.failed` | `status=interrupted`, `reason/evidence` |
| 未知类型 | `task.stage` | `unmapped=true`，原始 payload 截断后放入 `zero_payload`，不丢事件 |

真实 104 条事件中 19 条 `task.completed` 带 `result_text`，因此单测/实测归一化后为 **123 条 Nexus 事件**。

### 2.4 写入 events.db、去重、seq、回放
- 主表完全兼容 `server.py` 的 `_insert_event_sync`：`task_events(seq INTEGER PRIMARY KEY AUTOINCREMENT, ts, type, agent, task_id, data)` + `idx_events_ts`；SQLite WAL + `busy_timeout=5000`。
- 私有表（不改变主表结构）：
  - `zero_bus_seen(source_key, zero_seq, part, nexus_seq, created_at)` 主键 `(source_key, zero_seq, part)`：**去重键**；`part=event/deliverable/completed`（一条 completed 拆分时区分）。
  - `zero_bus_state(source_key, last_seq, updated_at, last_result)`：**增量游标**与最近一次同步摘要。
- `seq` 由 `AUTOINCREMENT` 单调递增；同页处理在 `BEGIN IMMEDIATE` 事务内完成，事件与去重/游标原子提交。
- `sync_once(source, db_path, source_key, since_seq, full, event_sink, insert_event)`：
  - 默认从游标增量拉取；`full=True` 从 0 扫、由去重表拦截；`since_seq` 显式指定起点。
  - 支持注入 `insert_event(etype, agent, task_id, data, ts)->seq` 替代默认写表；支持 `event_sink(nexus_event)` 在提交后通知（供主会话推现有 SSE 队列）。
- `replay_events(db_path, after, limit, agent="zero", task_id)`：与 `/api/events/history` 一致按 `seq > after` 升序返回 `{events, max_seq, after, limit}`。
- `run_sync_loop(service, interval=15, stop_event=None, max_iterations=None, on_result=None)`：独立异步循环，单次失败不退出；可 cancel。`.sync()` 通过 `asyncio.to_thread` 执行，不阻塞事件循环。

### 2.5 FastAPI APIRouter（供主会话 include_router）
模块导出 `router`（默认服务）与 `make_router(service, auth_dependency=None)`。端点：

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/api/zero/status` | taskd 探测、总线事件数/游标/最近同步 |
| GET | `/api/zero/tasks?limit=&state=` | Zero 任务视图：`tasks/active/history/scheduled/states/total`（与 `/api/tasks` 的 active/history 形状兼容） |
| GET | `/api/zero/tasks/{task_id}` | 单任务详情（完整 `result_text/prompt` + 归一化事件时间线） |
| POST | `/api/zero/sync?full=&since_seq=` | 执行一次同步并写入 events.db |
| GET | `/api/zero/events?after=&limit=&task_id=` | 回放 events.db 中 `agent=zero` 的事件 |

路由默认**不带鉴权**，主会话必须传入 `auth_dependency=require_auth` 或用 `include_router(..., dependencies=[Depends(require_auth)])`：

```python
from fastapi import Depends
from adapters.zero_bus import default_service, make_router, run_sync_loop

def _zero_notify(ev):
    # 可选：把新事件推给现有 SSE 订阅者（server.EVENT_SUBS）
    for q in EVENT_SUBS:
        try:
            q.put_nowait(ev)
        except Exception:
            pass

default_service.event_sink = _zero_notify

# 在 app 创建后：
app.include_router(make_router(default_service, auth_dependency=require_auth))

# 在 lifespan 中（可选，独立同步循环）：
zero_sync_task = asyncio.create_task(run_sync_loop(default_service, 15))
# 退出时：zero_sync_task.cancel()
```

> 也可不启动循环，仅由主会话在现有 8 秒巡检里调用 `default_service.sync()` 或 `POST /api/zero/sync`。默认 DB 为 `prototype/.state/events.db`（遵循 `NEXUS_STATE_DIR`/`NEXUS_EVENTS_DB`）。

## 3. 实测结果（2026-12-24）

### 3.1 单元/集成测试
命令：`/opt/hermes/.venv/bin/python -m unittest prototype/tests/test_zero_bus.py -v`
结果：**7 tests OK**（约 0.25 秒）。覆盖：
- 归一化（事件映射/types/data/timestamps、completed 拆分、未知类型、任务视图）；
- 去重（二次全量扫描 `inserted=0, skipped=123`）、`seq` 严格递增、增量新事件只写一次；
- 回放（`after/limit/task_id/agent`）；
- 真实 taskd SQLite schema 读取；
- FastAPI 路由（tasks/detail/status/sync/events/404/鉴权 401）；
- `run_sync_loop` 两轮迭代；
- **真实生产 Unix socket**：`tasks=21, source_events=104, normalized_inserted=123, cursor=104, seq_range=1..123`。

### 3.2 真实数据 CLI 实测（写入临时 DB，未动生产 events.db）
```
python prototype/adapters/zero_bus.py status --db /tmp/zero_bus_evidence.db
  ok=true, source.taskd_socket.online=true, stats={cancelled:2, done:19}, max_event_seq=104
python prototype/adapters/zero_bus.py sync --db /tmp/zero_bus_evidence.db --full
  ok=true, fetched_tasks=21, fetched_events=104, inserted=123, skipped=0, cursor=104, seq_range=1..123
再次 --full：
  inserted=0, skipped=123, cursor=104
replay --after 120 --limit 10：
  max_seq=123；返回 121 task.completed(task_5b5...), 122 task.deliverable(task_2eaf...), 123 task.completed(task_2eaf...)
```
证据文件：`results/zero_bus_v031.txt`。

## 4. 限制与诚实缺口
1. **只读接入**：适配器不调用 taskd 的 `create_task/cancel/steer/approval`，不提供 Zero 任务取消/审批写操作；任务视图 `can_stop=false`。
2. **任务视图尚未合并进 `/api/tasks`**：因约束不改 `server.py`，Zero 任务目前通过 `/api/zero/tasks` 独立暴露；主会话 include_router 后可按需合并到总任务视图。Zero 任务/事件进入 `events.db` 使用 `agent="zero"`，现有 `/api/events/stream?agent=zero` 可直接订阅（前提是运行了同步）。
3. **实时 SSE 需要主会话挂 event_sink**：直接写 DB 不会自动唤醒 `server.EVENT_SUBS`；主会话按 2.5 示例注入回调即可即时推送，否则只能靠下一次 `/api/events/history`/SSE 重连回放看到。
4. **`task.completed` 结果截断**：总线里的 `task.deliverable.text` 最多 4000 字（与 Hermes `final_text[:4000]` 对齐），超出部分在总线不可见；`/api/zero/tasks/{id}` 返回源 `result_text` 全文。
5. **敏感内容边界**：`context_snapshot` 永不输出；`prompt/result_text` 仅存于源库与任务详情接口，事件总线只带标题/阶段/错误/结果摘要（deliverable 正文除外）。真实样本文件未落盘任何任务的完整正文或凭据。
6. **数据源身份与重置**：`source_key` 是逻辑身份（默认 `zero-taskd`），同一 taskd 库切换 socket/SQLite 不会重复入总线；若生产 taskd 清库重置 `seq`，需先清理 `zero_bus_seen`/`zero_bus_state` 中该 `source_key` 再同步，否则旧 `seq` 会被去重拦截。
7. **生产 events.db 保留策略**：`server.py` 每 100 条插入裁剪到最近 5000 条；裁剪掉旧 Zero 事件不会导致重复入库（`zero_bus_seen` 持久保留），但超过 5000 条的更早历史需从 taskd 源库/详情重建。
8. **真实事件仅覆盖历史归档**：当前 21 任务全部终态（19 done / 2 cancelled），实测未包含运行中 `queued/running/waiting_approval` 的真实样本；这些分支由 taskd 源码 schema 与离线夹具覆盖（`task.needs_approval/approval_resolved/steer_requested` 等当前真实库中 0 条，映射按 taskd.py 实现编写，待真实触发后再验）。
9. **未改 docs/14、docs/17 的旧缺口描述**（避免触碰其他成员文件）；本文件为新增接入说明，主会话可据此更新总台账。
10. **未重启/未部署**：当前运行中的 Nexus 服务未加载本路由；需主会话在下次正常发布窗口集成 `include_router`/同步循环后生效。

## 5. 复现与证据
```bash
# 测试（全离线夹具 + 真实 socket 可用时自动验证）
/opt/hermes/.venv/bin/python -m unittest prototype/tests/test_zero_bus.py -v
# 真实只读探测（不写生产 events.db）
/opt/hermes/.venv/bin/python prototype/adapters/zero_bus.py status --db /tmp/zero_bus_evidence.db
/opt/hermes/.venv/bin/python prototype/adapters/zero_bus.py sync --db /tmp/zero_bus_evidence.db --full
# 产物
results/zero_bus_v031.txt
docs/20-zero事件总线.md
prototype/adapters/zero_bus.py
prototype/tests/test_zero_bus.py
```
